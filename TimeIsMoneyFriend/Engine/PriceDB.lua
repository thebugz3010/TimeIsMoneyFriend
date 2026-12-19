-- Engine/PriceDB.lua: price history per item for the current auction house.
--
-- house.prices[itemID] = {
--   name   = "Runecloth",               -- cached when the scan knows it
--   seen   = 20261218,                  -- last day key the item was listed
--   last   = { t=, min=, mkt=, qty=, auc= }  -- latest scan
--   days   = { [20261218] = { mkt, min, qty, gone, scans, pairs } }  -- packed arrays
--            pairs = scans that had an earlier scan < 3h before (so "gone" is measurable)
--   hrS, hrN = 24 sums / counts of (mkt / 7-day average) by server hour (index hour+1)
--   wdS, wdN = 7 sums / counts of the same ratio by weekday (1 = Sunday)
-- }
-- "gone" estimates units sold: how much the listed quantity dropped since a
-- scan less than 3 hours earlier. Cancels and expiries count too, so treat it
-- as a rough sell-speed signal, not a sales record.
-- Day arrays are packed to keep the SavedVariables file small.

local _, ns = ...
local U = ns.U

local P = {}
ns.PriceDB = P

local D_MKT, D_MIN, D_QTY, D_GONE, D_SCANS, D_PAIRS = 1, 2, 3, 4, 5, 6
P.D_MKT, P.D_MIN, P.D_QTY, P.D_GONE, P.D_SCANS, P.D_PAIRS = D_MKT, D_MIN, D_QTY, D_GONE, D_SCANS, D_PAIRS

local GONE_WINDOW = 3 * 3600
local PRUNE_UNSEEN_DAYS = 21

function P:Get(itemID)
    return ns.house and ns.house.prices[itemID]
end

--- Latest market price (copper per unit) or nil.
function P:Market(itemID)
    local r = self:Get(itemID)
    return r and r.last and r.last.mkt
end

function P:Min(itemID)
    local r = self:Get(itemID)
    return r and r.last and r.last.min
end

function P:Qty(itemID)
    local r = self:Get(itemID)
    return r and r.last and r.last.qty or 0
end

--- Iterate day records newest first, up to `days` days back from today.
local function recentDays(r, days, today)
    local out = {}
    if not r or not r.days then return out end
    today = today or U.DayKey()
    local oldest = U.AddDays(today, -(days - 1))
    for key, d in pairs(r.days) do
        if key >= oldest and key <= today then out[#out + 1] = { key = key, d = d } end
    end
    table.sort(out, function(a, b) return a.key > b.key end)
    return out
end
P.RecentDays = recentDays

--- Average market price over the last `days` days (default 7).
--- excludeToday=true gives a reference that today's scans can't drag.
function P:Avg(itemID, days, excludeToday)
    local r = self:Get(itemID)
    local today = U.DayKey()
    local sum, n = 0, 0
    for _, e in ipairs(recentDays(r, days or 7, today)) do
        if not (excludeToday and e.key == today) then
            sum = sum + e.d[D_MKT]
            n = n + 1
        end
    end
    if n == 0 then return nil, 0 end
    return sum / n, n
end

function P:MedianMarket(itemID, days)
    local list = {}
    for _, e in ipairs(recentDays(self:Get(itemID), days or 14)) do list[#list + 1] = e.d[D_MKT] end
    return U.Median(list), #list
end

--- Estimated units sold per day, averaged over days where it could be
--- measured. Returns the estimate and how many days it is based on (0 means
--- unknown: we never had two scans less than 3 hours apart).
function P:DailySales(itemID, days)
    local sum, n = 0, 0
    for _, e in ipairs(recentDays(self:Get(itemID), days or 7)) do
        if (e.d[D_PAIRS] or 0) > 0 then
            sum = sum + (e.d[D_GONE] or 0)
            n = n + 1
        end
    end
    if n == 0 then return 0, 0 end
    return sum / n, n
end

--- Is this item liquid enough to flip? Uses measured sales when we have
--- them, otherwise falls back to how much is listed.
function P:IsLiquid(itemID, minDaily)
    local sales, days = self:DailySales(itemID, 7)
    if days > 0 then return sales >= minDaily, sales, true end
    return self:Qty(itemID) >= 20, nil, false
end

--- Hour profile: returns ratios[0..23] (nil where unknown) and days of data.
function P:HourProfile(itemID)
    local r = self:Get(itemID)
    if not r or not r.hrS then return nil end
    local ratios, samples = {}, 0
    for h = 0, 23 do
        local n = r.hrN[h + 1] or 0
        if n > 0 then
            ratios[h] = r.hrS[h + 1] / n
            samples = samples + n
        end
    end
    return ratios, samples
end

function P:WeekdayProfile(itemID)
    local r = self:Get(itemID)
    if not r or not r.wdS then return nil end
    local ratios = {}
    for d = 1, 7 do
        local n = r.wdN[d] or 0
        if n > 0 then ratios[d] = r.wdS[d] / n end
    end
    return ratios
end

---------------------------------------------------------------------------
-- Writing, called by the scanner
---------------------------------------------------------------------------

local function zeros(n)
    local t = {}
    for i = 1, n do t[i] = 0 end
    return t
end

--- Record one item's stats from a scan.
--- stats = { min=, mkt=, qty=, auc=, name= }, clock = U.ServerClock()
--- quick = true for Quick peek data (no price tiers): profiles are skipped.
function P:Record(itemID, stats, clock, now, dayKey, quick)
    local prices = ns.house.prices
    local r = prices[itemID]
    if not r then
        r = { days = {} }
        prices[itemID] = r
    end
    if stats.name then r.name = stats.name end
    r.seen = dayKey

    -- Sell-speed estimate from the drop in listed quantity.
    local gone, paired = 0, 0
    local prev = r.last
    if prev and prev.t and now - prev.t <= GONE_WINDOW then
        paired = 1
        if prev.qty > stats.qty then gone = prev.qty - stats.qty end
    end

    -- Profiles compare against the average of previous days, so a day's
    -- own swings don't cancel themselves out.
    local ref, refDays = self:Avg(itemID, 7, true)
    if not quick and ref and ref > 0 and refDays >= 2 then
        local ratio = stats.mkt / ref
        if not r.hrS then
            r.hrS, r.hrN, r.wdS, r.wdN = zeros(24), zeros(24), zeros(7), zeros(7)
        end
        local h = clock.hour + 1
        r.hrS[h] = r.hrS[h] + ratio
        r.hrN[h] = r.hrN[h] + 1
        local w = clock.weekday
        r.wdS[w] = r.wdS[w] + ratio
        r.wdN[w] = r.wdN[w] + 1
    end

    -- Day record: running average market, lowest min, latest qty.
    local d = r.days[dayKey]
    if not d then
        r.days[dayKey] = { stats.mkt, stats.min, stats.qty, gone, 1, paired }
    else
        local n = d[D_SCANS]
        d[D_MKT] = U.Round((d[D_MKT] * n + stats.mkt) / (n + 1))
        d[D_MIN] = math.min(d[D_MIN], stats.min)
        d[D_QTY] = stats.qty
        d[D_GONE] = (d[D_GONE] or 0) + gone
        d[D_SCANS] = n + 1
        d[D_PAIRS] = (d[D_PAIRS] or 0) + paired
    end

    r.last = { t = now, min = stats.min, mkt = stats.mkt, qty = stats.qty, auc = stats.auc,
               quick = quick or nil, ratio = stats.ratio }
end

--- Drop day records older than the history window, and items not seen for
--- three weeks (unless they're in the ledger or a curated list).
function P:Prune()
    local keep = ns.db.settings.historyDays or 30
    local today = U.DayKey()
    local oldest = U.AddDays(today, -(keep - 1))
    local unseenCutoff = U.AddDays(today, -PRUNE_UNSEEN_DAYS)
    local prices = ns.house.prices
    local removedDays, removedItems = 0, 0
    for itemID, r in pairs(prices) do
        for key in pairs(r.days) do
            if key < oldest then
                r.days[key] = nil
                removedDays = removedDays + 1
            end
        end
        local curated = ns.Items.isRaid[itemID] or ns.Items.isDarkmoon[itemID]
        if not curated and (r.seen or 0) < unseenCutoff and not ns.Ledger:HasItem(itemID) then
            prices[itemID] = nil
            removedItems = removedItems + 1
        end
    end
    ns.Log:Debug("PriceDB", "Pruned %d old day records and %d stale items", removedDays, removedItems)
end
