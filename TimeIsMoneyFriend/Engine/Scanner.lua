-- Engine/Scanner.lua: full auction house snapshot via C_AuctionHouse.ReplicateItems.
--
-- Flow:
--   Scanner:Start()  -> ReplicateItems() (15 min account-wide cooldown)
--   REPLICATE_ITEM_LIST_UPDATE -> read every row in batches over several frames
--   -> group by itemID -> min price, market price (cheapest 15% of units),
--      quantity, number of auctions -> PriceDB:Record() -> "SCAN_DONE"
--
-- If another add-on (Auctionator, for example) triggers a full scan, we
-- piggyback on its results instead of wasting our own cooldown.

local _, ns = ...
local U = ns.U

local S = {}
ns.Scanner = S

local COOLDOWN = 15 * 60
local READ_BATCH = 1000        -- rows per frame (the client handles ~2000 events per frame)
local STATS_BATCH = 400        -- items per frame when computing stats
local WAIT_TIMEOUT = 45        -- seconds to wait for the AH to answer
local PIGGYBACK_GAP = 10 * 60  -- don't re-read a snapshot more often than this

S.state = "idle"               -- idle | waiting | reading | computing
S.ahOpen = false

function S:CooldownLeft()
    local left = COOLDOWN - (U.Now() - (ns.db.lastReplicateAt or 0))
    return left > 0 and left or 0
end

function S:IsBusy()
    return self.state ~= "idle"
end

--- Begin a scan. Returns true if started, false and a reason otherwise.
function S:Start()
    if self:IsBusy() then
        ns.Log:Info("Scanner", "Scan already running (%s)", self.state)
        return false, "busy"
    end
    if not self.ahOpen then
        ns.Goblin:Print("notAtAH")
        return false, "closed"
    end
    local left = self:CooldownLeft()
    if left > 0 then
        ns.Goblin:Print("scanCooldown", U.Duration(left))
        return false, "cooldown"
    end
    if not (C_AuctionHouse and C_AuctionHouse.ReplicateItems) then
        ns.Log:Error("Scanner", "C_AuctionHouse.ReplicateItems is missing on this client")
        return false, "api"
    end

    ns.Goblin:Print("scanStart")
    ns.Log:Info("Scanner", "Requesting full auction house snapshot")
    self.state = "waiting"
    self.requestedAt = U.Now()
    ns.db.lastReplicateAt = self.requestedAt
    C_AuctionHouse.ReplicateItems()
    ns:Fire("SCAN_STATE", self.state)

    local token = self.requestedAt
    C_Timer.After(WAIT_TIMEOUT, function()
        if self.state == "waiting" and self.requestedAt == token then
            self.state = "idle"
            ns.Log:Warn("Scanner", "The auction house did not answer in %ds. Another add-on may have used the scan cooldown; try again later.", WAIT_TIMEOUT)
            ns:Fire("SCAN_STATE", self.state)
        end
    end)
    return true
end

---------------------------------------------------------------------------
-- Reading the snapshot
---------------------------------------------------------------------------

local function newAgg()
    return { items = {}, auctions = 0, skipped = 0 }
end

function S:BeginRead(source)
    local total = C_AuctionHouse.GetNumReplicateItems() or 0
    self.state = "reading"
    self.readStart = debugprofilestop and debugprofilestop() or 0
    self.readSource = source
    self.total = total
    self.index = 0
    self.agg = newAgg()
    self.lastReadAt = U.Now()
    ns.Log:Info("Scanner", "Reading %d auctions (%s)", total, source)
    ns:Fire("SCAN_STATE", self.state)
    if total == 0 then
        ns.Log:Warn("Scanner", "Snapshot is empty; the auction house may still be loading")
        self.state = "idle"
        ns:Fire("SCAN_STATE", self.state)
        return
    end
    self:ReadBatch()
end

function S:ReadBatch()
    local agg = self.agg
    local items = agg.items
    local last = math.min(self.index + READ_BATCH, self.total) - 1
    local GetInfo = C_AuctionHouse.GetReplicateItemInfo

    for i = self.index, last do
        local name, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = GetInfo(i)
        if itemID and count and count > 0 and buyout and buyout > 0 then
            local unit = math.ceil(buyout / count)
            local e = items[itemID]
            if not e then
                e = { p = {}, c = {}, n = 0 }
                items[itemID] = e
            end
            local k = e.n + 1
            e.n = k
            e.p[k] = unit
            e.c[k] = count
            if name and not e.name then e.name = name end
            agg.auctions = agg.auctions + 1
        else
            agg.skipped = agg.skipped + 1   -- bid-only auctions or rows not loaded
        end
    end

    self.index = last + 1
    ns:Fire("SCAN_PROGRESS", self.index, self.total)

    if self.index < self.total then
        C_Timer.After(0, function() ns:SafeCall("Scanner:ReadBatch", self.ReadBatch, self) end)
    else
        self:ComputeStats()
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

function S:ComputeStats()
    self.state = "computing"
    ns:Fire("SCAN_STATE", self.state)

    local ids = {}
    for itemID in pairs(self.agg.items) do ids[#ids + 1] = itemID end
    self.ids = ids
    self.ladder = {}   -- in memory only, not saved
    self.statIndex = 1
    self.clock = U.ServerClock()
    self.dayKey = U.DayKey(self.clock)
    self.now = U.Now()
    self:StatsBatch()
end

function S:StatsBatch()
    local share = ns.db.settings.marketCheapestShare or 0.15
    local ids, items = self.ids, self.agg.items
    local last = math.min(self.statIndex + STATS_BATCH - 1, #ids)
    for i = self.statIndex, last do
        local itemID = ids[i]
        local stats = S.Summarize(items[itemID], share)
        self.ladder[itemID] = stats.ladder
        ns.PriceDB:Record(itemID, stats, self.clock, self.now, self.dayKey)
    end
    self.statIndex = last + 1
    if self.statIndex <= #ids then
        C_Timer.After(0, function() ns:SafeCall("Scanner:StatsBatch", self.StatsBatch, self) end)
    else
        self:Finish()
    end
end

function S:Finish()
    local seconds = 0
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
        seconds = math.floor(seconds * 10 + 0.5) / 10,
        source = self.readSource,
        house = ns.houseName,
    }
    local scans = ns.house.scans
    scans[#scans + 1] = summary
    while #scans > 200 do table.remove(scans, 1) end

    ns.Log:Info("Scanner", "Scan done: %d auctions, %d items, %d skipped, %.1fs",
        summary.auctions, summary.items, summary.skipped, summary.seconds)
    ns.Goblin:Print("scanDone", summary.auctions, summary.items)

    self.agg, self.ids = nil, nil
    self.state = "idle"
    ns.PriceDB:Prune()
    ns:Fire("SCAN_STATE", self.state)
    ns:Fire("SCAN_DONE", summary)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

ns:On("AUCTION_HOUSE_SHOW", "Scanner", function()
    S.ahOpen = true
    ns.Database:DetectHouse()
    ns:Fire("AH_OPEN")
end)

ns:On("AUCTION_HOUSE_CLOSED", "Scanner", function()
    S.ahOpen = false
    if S.state == "waiting" then
        S.state = "idle"
        ns.Log:Warn("Scanner", "Auction house closed before the scan arrived")
        ns:Fire("SCAN_STATE", S.state)
    end
    ns:Fire("AH_CLOSED")
end)

ns:On("REPLICATE_ITEM_LIST_UPDATE", "Scanner", function()
    if S.state == "waiting" then
        S:BeginRead("own scan")
    elseif S.state == "idle" and S.ahOpen and (U.Now() - (S.lastReadAt or 0)) > PIGGYBACK_GAP then
        -- Someone else asked for a snapshot; use it.
        ns.db.lastReplicateAt = U.Now()
        S:BeginRead("piggyback")
    end
end)
