-- Engine/QuickScan.lua: "Quick peek", a browse-based scan with no 15-minute limit.
--
-- Sends an empty browse query (what the default UI does when you press
-- Search with nothing typed) and pages through every result with
-- RequestMoreBrowseResults. Each result gives the lowest price and total
-- quantity per item, but not the price tiers, so:
--   * min and qty are exact,
--   * market price is estimated from the last full scan's market/min ratio,
--   * the hour/weekday profiles are not updated (they stay full-scan only).
-- Slower than a full scan and less detailed, but you can run it any time.

local _, ns = ...
local U = ns.U

local Q = {}
ns.QuickScan = Q

local FIRST_TIMEOUT = 30   -- seconds to wait for the first page
local PAGE_TIMEOUT = 15    -- seconds without a new page before finishing
local MAX_TIME = 600       -- hard stop

Q.state = "idle"           -- idle | throttled | waiting | reading

function Q:IsBusy()
    return self.state ~= "idle"
end

function Q:Available()
    return C_AuctionHouse and C_AuctionHouse.SendBrowseQuery and C_AuctionHouse.GetBrowseResults
end

function Q:Start()
    if self:IsBusy() or ns.Scanner:IsBusy() then
        ns.Goblin:Print("scanBusy")
        return false, "busy"
    end
    if not ns.Scanner.ahOpen then
        ns.Goblin:Print("notAtAH")
        return false, "closed"
    end
    if not self:Available() then
        ns.Log:Error("QuickScan", "Browse API (C_AuctionHouse.SendBrowseQuery) is missing on this client")
        return false, "api"
    end
    self.startedAt = U.Now()
    self.lastPageAt = self.startedAt
    self.pages = 0
    self.token = (self.token or 0) + 1
    ns.Goblin:Print("quickStart")
    if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        self.state = "throttled"
        ns.Log:Debug("QuickScan", "Auction house busy; waiting for the throttle to clear")
    else
        self:Send()
    end
    ns:Fire("SCAN_STATE", self.state)
    self:Watchdog(self.token)
    return true
end

function Q:Send()
    self.state = "waiting"
    local sortOrder = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0
    local query = {
        searchString = "",
        sorts = { { sortOrder = sortOrder, reverseSort = false } },
        filters = {},
        itemClassFilters = {},
    }
    ns.Log:Info("QuickScan", "Sending empty browse query")
    C_AuctionHouse.SendBrowseQuery(query)
end

function Q:Watchdog(token)
    C_Timer.After(1, function()
        if self.token ~= token or not self:IsBusy() then return end
        local now = U.Now()
        if self.state == "waiting" and now - self.startedAt > FIRST_TIMEOUT then
            ns.Log:Warn("QuickScan", "No browse results after %ds; giving up", FIRST_TIMEOUT)
            self:Stop()
            return
        end
        if self.state == "reading" and now - self.lastPageAt > PAGE_TIMEOUT then
            ns.Log:Info("QuickScan", "No new page for %ds; finishing with what we have", PAGE_TIMEOUT)
            self:Finish()
            return
        end
        if now - self.startedAt > MAX_TIME then
            ns.Log:Warn("QuickScan", "Quick peek took over %ds; finishing with what we have", MAX_TIME)
            self:Finish()
            return
        end
        self:Watchdog(token)
    end)
end

function Q:Stop()
    self.state = "idle"
    self.token = (self.token or 0) + 1
    ns:Fire("SCAN_STATE", self.state)
end

function Q:Count()
    local results = C_AuctionHouse.GetBrowseResults() or {}
    return #results
end

function Q:Next()
    self.pages = self.pages + 1
    self.lastPageAt = U.Now()
    local n = self:Count()
    ns:Fire("SCAN_PROGRESS", n, 0)
    ns.Log:Trace("QuickScan", "Page %d, %d results so far", self.pages, n)
    if C_AuctionHouse.HasFullBrowseResults and C_AuctionHouse.HasFullBrowseResults() then
        self:Finish()
    elseif C_AuctionHouse.RequestMoreBrowseResults then
        C_AuctionHouse.RequestMoreBrowseResults()
    else
        self:Finish()
    end
end

function Q:Finish()
    local results = C_AuctionHouse.GetBrowseResults() or {}
    local items, groups = {}, 0
    for _, r in ipairs(results) do
        local id = r.itemKey and r.itemKey.itemID
        if id and r.minPrice and r.minPrice > 0 then
            groups = groups + 1
            local e = items[id]
            if not e then
                e = { stats = { min = r.minPrice, qty = 0 } }
                items[id] = e
            end
            e.stats.min = math.min(e.stats.min, r.minPrice)
            e.stats.qty = e.stats.qty + (r.totalQuantity or 0)
        end
    end
    -- Market estimate: scale min by the item's last full-scan market/min ratio.
    for id, e in pairs(items) do
        local last = ns.PriceDB:Get(id) and ns.PriceDB:Get(id).last
        local ratio = 1
        if last and last.min and last.min > 0 and last.mkt and not last.quick then
            ratio = U.Clamp(last.mkt / last.min, 1, 1.5)
        elseif last and last.ratio then
            ratio = last.ratio
        end
        e.stats.mkt = U.Round(e.stats.min * ratio)
        e.stats.ratio = ratio
    end
    ns.Log:Info("QuickScan", "Browse finished: %d pages, %d results, %d items", self.pages, #results, U.Count(items))
    self.state = "idle"
    self.token = (self.token or 0) + 1
    if U.Count(items) == 0 then
        ns.Log:Warn("QuickScan", "Quick peek found nothing to record")
        ns:Fire("SCAN_STATE", self.state)
        return
    end
    ns.Scanner.readStart = nil
    ns.Scanner:ComputeStats({ items = items, auctions = groups, skipped = 0, seconds = U.Now() - self.startedAt }, "quick")
end

ns:On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "QuickScan", function()
    if Q.state == "throttled" then Q:Send() end
end)

ns:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "QuickScan", function()
    if Q.state == "waiting" then
        Q.state = "reading"
        ns:Fire("SCAN_STATE", Q.state)
        Q:Next()
    end
end)

ns:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "QuickScan", function()
    if Q.state == "reading" then Q:Next() end
end)

ns:On("AUCTION_HOUSE_CLOSED", "QuickScan", function()
    if Q:IsBusy() then
        ns.Log:Warn("QuickScan", "Auction house closed during a quick peek")
        Q:Stop()
    end
end)
