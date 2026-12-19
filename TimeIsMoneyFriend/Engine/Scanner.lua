-- Engine/Scanner.lua: full auction house snapshot via C_AuctionHouse.ReplicateItems.
--
-- What we know about full scans on WoW Forever (Dec 2026, from other add-on
-- authors' measurements):
--   * The server answers with REPLICATE_ITEM_LIST_UPDATE about 25 seconds
--     after the request, with 200k+ auctions.
--   * One answered full scan per ~15 minutes per account, shared by every
--     add-on. A request inside that window is silently ignored: no event.
--   * Right after login some rows are not loaded yet (hasAllInfo = false).
--
-- So this scanner:
--   * waits up to 2 minutes for the answer and shows the elapsed time,
--   * hooks ReplicateItems to notice requests made by other add-ons
--     (Auctionator, TSM...), and reads their answers instead of wasting ours,
--   * keeps rows that aren't loaded yet in a pending list and re-reads them,
--   * never charges a 15-minute cooldown when nothing came back: after a
--     failed request you can retry after RETRY_AFTER, or use a Quick peek.
--
-- Flow: Start() -> ReplicateItems() -> REPLICATE_ITEM_LIST_UPDATE
--   -> ReadBatch() over many frames -> DrainPending() -> ComputeStats()
--   -> PriceDB:Record() per item -> "SCAN_DONE"
-- Engine/QuickScan.lua feeds the same ComputeStats/Finish path.

local _, ns = ...
local U = ns.U

local S = {}
ns.Scanner = S

local COOLDOWN = 15 * 60       -- after an answered full scan (any add-on)
local RETRY_AFTER = 3 * 60     -- after our own request that got no answer
local READ_BATCH = 1000        -- rows per frame (the client handles ~2000 events per frame)
local STATS_BATCH = 400        -- items per frame when computing stats
local WAIT_TIMEOUT = 120       -- seconds to wait for the server's answer
local PENDING_IDLE = 10        -- stop re-reading unloaded rows after 10s without progress
local PENDING_MAX = 45         -- or after 45s in total
local ANSWER_DEDUPE = 60       -- ignore repeat answer events within 60s of a read

S.state = "idle"               -- idle | waiting | reading | pending | computing
S.ahOpen = false

local function fs()
    local f = ns.db.fullScan
    if not f then
        f = { lastAnswerAt = 0, lastRequestAt = 0, lastOwnRequestAt = 0, ownFailedAt = 0 }
        ns.db.fullScan = f
    end
    return f
end
S.FullScanState = fs

--- Seconds until a full scan request is worth sending, and why we wait.
function S:CooldownLeft()
    local f = fs()
    local now = U.Now()
    local left, why = 0, nil
    local a = COOLDOWN - (now - (f.lastAnswerAt or 0))
    if a > left then left, why = a, "answered" end
    local b = RETRY_AFTER - (now - (f.ownFailedAt or 0))
    if b > left then left, why = b, "failed" end
    -- Another add-on asked recently: its answer may still be on the way.
    if f.lastRequestBy == "other" then
        local c = WAIT_TIMEOUT - (now - (f.lastRequestAt or 0))
        if c > left then left, why = c, "other" end
    end
    return math.max(0, left), why
end

function S:IsBusy()
    return self.state ~= "idle"
end

--- Begin a full scan. Returns true if started, false and a reason otherwise.
function S:Start()
    if self:IsBusy() or (ns.QuickScan and ns.QuickScan:IsBusy()) then
        ns.Log:Info("Scanner", "A scan is already running (%s)", self.state)
        ns.Goblin:Print("scanBusy")
        return false, "busy"
    end
    if not self.ahOpen then
        ns.Goblin:Print("notAtAH")
        return false, "closed"
    end
    local left, why = self:CooldownLeft()
    if left > 0 then
        if why == "other" then
            ns.Goblin:Print("scanOther")
        else
            ns.Goblin:Print("scanCooldown", U.Duration(left))
        end
        ns.Log:Info("Scanner", "Full scan not sent: wait %s (%s)", U.Duration(left), why)
        return false, "cooldown"
    end
    if not (C_AuctionHouse and C_AuctionHouse.ReplicateItems) then
        ns.Log:Error("Scanner", "C_AuctionHouse.ReplicateItems is missing on this client")
        return false, "api"
    end

    ns.Goblin:Print("scanStart")
    self.state = "waiting"
    self.requestedAt = U.Now()
    self.ownRequest = true
    local f = fs()
    f.lastOwnRequestAt = self.requestedAt
    ns.Log:Info("Scanner", "Full scan requested. Last answered scan: %s ago.",
        f.lastAnswerAt > 0 and U.Duration(self.requestedAt - f.lastAnswerAt) or "never")
    C_AuctionHouse.ReplicateItems()
    self.ownRequest = false
    ns:Fire("SCAN_STATE", self.state)

    local token = self.requestedAt
    C_Timer.After(WAIT_TIMEOUT, function()
        if self.state == "waiting" and self.requestedAt == token then
            self.state = "idle"
            fs().ownFailedAt = U.Now()
            ns.Log:Warn("Scanner", "No answer from the auction house after %ds. The server allows one full scan per ~15 minutes for the whole account, shared with other add-ons. Retry in %s, or use Quick peek now.",
                WAIT_TIMEOUT, U.Duration(RETRY_AFTER))
            ns.Goblin:Print("scanNoAnswer")
            ns:Fire("SCAN_STATE", self.state)
        end
    end)
    return true
end

---------------------------------------------------------------------------
-- Reading the snapshot
---------------------------------------------------------------------------

function S:BeginRead(source)
    local total = C_AuctionHouse.GetNumReplicateItems() or 0
    local now = U.Now()
    if total == 0 then
        ns.Log:Debug("Scanner", "Answer event with 0 auctions (%s); still waiting", source)
        return false
    end
    local f = fs()
    f.lastAnswerAt = now
    f.requestSeen = false
    if self.requestedAt then
        ns.Log:Info("Scanner", "Server answered after %ds", now - self.requestedAt)
    end

    self.state = "reading"
    self.readStart = debugprofilestop and debugprofilestop() or 0
    self.readSource = source
    self.total = total
    self.index = 0
    self.agg = { items = {}, auctions = 0, skipped = 0 }
    self.pending = {}
    self.lastReadAt = now
    ns.Log:Info("Scanner", "Reading %d auctions (%s)", total, source)
    ns:Fire("SCAN_STATE", self.state)
    self:ReadBatch()
    return true
end

--- Read one row into the aggregate. Returns false if the row isn't loaded.
function S:ReadRow(i)
    local name, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID, hasAllInfo =
        C_AuctionHouse.GetReplicateItemInfo(i)
    if not itemID or not count or buyout == nil then
        return false, itemID
    end
    local agg = self.agg
    if count <= 0 or buyout <= 0 then
        agg.skipped = agg.skipped + 1   -- bid-only auction
        return true
    end
    local unit = math.ceil(buyout / count)
    local e = agg.items[itemID]
    if not e then
        e = { p = {}, c = {}, n = 0 }
        agg.items[itemID] = e
    end
    local k = e.n + 1
    e.n = k
    e.p[k] = unit
    e.c[k] = count
    if name and not e.name then e.name = name end
    agg.auctions = agg.auctions + 1
    return true
end

function S:ReadBatch()
    if self.state ~= "reading" then return end
    local last = math.min(self.index + READ_BATCH, self.total) - 1
    for i = self.index, last do
        local ok, itemID = self:ReadRow(i)
        if not ok then
            self.pending[#self.pending + 1] = i
            if itemID and C_Item and C_Item.RequestLoadItemDataByID then
                pcall(C_Item.RequestLoadItemDataByID, itemID)
            end
        end
    end
    self.index = last + 1
    ns:Fire("SCAN_PROGRESS", self.index, self.total)

    if self.index < self.total then
        C_Timer.After(0, function() ns:SafeCall("Scanner:ReadBatch", self.ReadBatch, self) end)
    elseif #self.pending > 0 then
        ns.Log:Info("Scanner", "%d rows not loaded yet; re-reading them", #self.pending)
        self.state = "pending"
        self.pendingStart = GetTime and GetTime() or U.Now()
        self.pendingProgress = self.pendingStart
        ns:Fire("SCAN_STATE", self.state)
        C_Timer.After(0.25, function() ns:SafeCall("Scanner:DrainPending", self.DrainPending, self) end)
    else
        self:ComputeStats(self.agg, self.readSource)
    end
end

function S:DrainPending()
    if self.state ~= "pending" then return end
    local still = {}
    for _, i in ipairs(self.pending) do
        if not self:ReadRow(i) then still[#still + 1] = i end
    end
    local now = GetTime and GetTime() or U.Now()
    if #still < #self.pending then self.pendingProgress = now end
    self.pending = still
    local idle = now - self.pendingProgress
    local total = now - self.pendingStart
    if #still == 0 or idle >= PENDING_IDLE or total >= PENDING_MAX then
        if #still > 0 then
            ns.Log:Warn("Scanner", "%d auctions never loaded and were left out", #still)
        end
        self.agg.unloaded = #still
        self:ComputeStats(self.agg, self.readSource)
    else
        C_Timer.After(0.25, function() ns:SafeCall("Scanner:DrainPending", self.DrainPending, self) end)
    end
end

--- Turn the raw rows of one item into summary stats.
--- Market price = average unit price of the cheapest share (15%) of units.
function S.Summarize(e, share)
    local order = {}
    for i = 1, e.n do order[i] = i end
    table.sort(order, function(a, b) return e.p[a] < e.p[b] end)

    local qty = 0
    for i = 1, e.n do qty = qty + e.c[i] end

    local want = math.max(1, math.ceil(qty * share))
    local taken, sum = 0, 0
    for _, i in ipairs(order) do
        local take = math.min(e.c[i], want - taken)
        sum = sum + take * e.p[i]
        taken = taken + take
        if taken >= want then break end
    end

    -- Price ladder: the cheapest 10 price levels as { price, count, ... }.
    local ladder = {}
    for _, i in ipairs(order) do
        local n = #ladder
        if n >= 2 and ladder[n - 1] == e.p[i] then
            ladder[n] = ladder[n] + e.c[i]
        elseif n < 20 then
            ladder[n + 1] = e.p[i]
            ladder[n + 2] = e.c[i]
        else
            break
        end
    end

    return {
        ladder = ladder,
        min = e.p[order[1]],
        mkt = math.floor(sum / taken + 0.5),
        qty = qty,
        auc = e.n,
        name = e.name,
    }
end

--- Shared by full scans and quick peeks.
--- agg.items[itemID] is either raw rows { p, c, n } (full scan) or ready
--- stats { stats = {...} } (quick peek).
function S:ComputeStats(agg, source)
    self.state = "computing"
    self.agg = agg
    self.readSource = source
    ns:Fire("SCAN_STATE", self.state)

    local ids = {}
    for itemID in pairs(agg.items) do ids[#ids + 1] = itemID end
    self.ids = ids
    self.newLadder = {}
    self.statIndex = 1
    self.clock = U.ServerClock()
    self.dayKey = U.DayKey(self.clock)
    self.now = U.Now()
    self:StatsBatch()
end

function S:StatsBatch()
    local share = ns.db.settings.marketCheapestShare or 0.15
    local ids, items = self.ids, self.agg.items
    local quick = self.readSource == "quick"
    local last = math.min(self.statIndex + STATS_BATCH - 1, #ids)
    for i = self.statIndex, last do
        local itemID = ids[i]
        local e = items[itemID]
        local stats = e.stats or S.Summarize(e, share)
        if stats.ladder then self.newLadder[itemID] = stats.ladder end
        ns.PriceDB:Record(itemID, stats, self.clock, self.now, self.dayKey, quick)
    end
    self.statIndex = last + 1
    if self.statIndex <= #ids then
        C_Timer.After(0, function() ns:SafeCall("Scanner:StatsBatch", self.StatsBatch, self) end)
    else
        self:Finish()
    end
end

function S:Finish()
    local seconds = self.agg.seconds or 0
    if debugprofilestop and self.readStart then
        seconds = (debugprofilestop() - self.readStart) / 1000
    end
    local summary = {
        t = self.now,
        day = self.dayKey,
        hour = self.clock.hour,
        wday = self.clock.weekday,
        auctions = self.agg.auctions,
        items = #self.ids,
        skipped = self.agg.skipped,
        unloaded = self.agg.unloaded,
        seconds = math.floor(seconds * 10 + 0.5) / 10,
        source = self.readSource,
        house = ns.houseName,
    }
    local scans = ns.house.scans
    scans[#scans + 1] = summary
    while #scans > 300 do table.remove(scans, 1) end

    -- Quick peeks have no price tiers; keep the full scan's ladder for items they cover.
    if self.readSource ~= "quick" or not self.ladder then
        self.ladder = self.newLadder
    end

    ns.Log:Info("Scanner", "Scan done (%s): %d auctions, %d items, %d bid-only, %.1fs",
        summary.source, summary.auctions, summary.items, summary.skipped, summary.seconds)
    ns.Goblin:Print(self.readSource == "quick" and "quickDone" or "scanDone", summary.auctions, summary.items)

    self.agg, self.ids, self.newLadder, self.pending = nil, nil, nil, nil
    self.state = "idle"
    self.requestedAt = nil
    ns.PriceDB:Prune()
    ns:Fire("SCAN_STATE", self.state)
    ns:Fire("SCAN_DONE", summary)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

-- Notice every full scan request, ours or another add-on's.
if C_AuctionHouse and C_AuctionHouse.ReplicateItems and hooksecurefunc then
    hooksecurefunc(C_AuctionHouse, "ReplicateItems", function()
        local f = fs()
        f.lastRequestAt = U.Now()
        f.requestSeen = true
        if S.ownRequest then
            f.lastRequestBy = "us"
        else
            f.lastRequestBy = "other"
            ns.Log:Info("Scanner", "Another add-on asked for a full scan; Gizmo will read its answer")
        end
    end)
end

ns:On("AUCTION_HOUSE_SHOW", "Scanner", function()
    S.ahOpen = true
    ns.Database:DetectHouse()
    ns:Fire("AH_OPEN")
end)

ns:On("AUCTION_HOUSE_CLOSED", "Scanner", function()
    S.ahOpen = false
    if S.state == "waiting" then
        S.state = "idle"
        fs().ownFailedAt = U.Now()
        ns.Log:Warn("Scanner", "Auction house closed before the full scan arrived")
        ns:Fire("SCAN_STATE", S.state)
    end
    ns:Fire("AH_CLOSED")
end)

ns:On("REPLICATE_ITEM_LIST_UPDATE", "Scanner", function()
    if S.state == "waiting" then
        S:BeginRead("full scan")
        return
    end
    if S.state ~= "idle" or not S.ahOpen then return end
    if ns.QuickScan and ns.QuickScan:IsBusy() then return end
    -- An answer we didn't wait for: another add-on's scan, or ours arriving
    -- late. Only read it if a request was seen since our last read, so
    -- item-cache events on an old snapshot are not mistaken for new data.
    local f = fs()
    if f.requestSeen and (U.Now() - (S.lastReadAt or 0)) > ANSWER_DEDUPE then
        local source = f.lastRequestBy == "other" and "another add-on's scan" or "late answer"
        S:BeginRead(source)
    end
end)
