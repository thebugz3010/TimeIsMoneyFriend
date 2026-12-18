-- Engine/Stats.lua: progress numbers for the Stats tab, built from the ledger.

local _, ns = ...
local U = ns.U

local St = {}
ns.Stats = St

local function itemKey(e)
    return e.itemID or e.name or "?"
end

--- Summary over entries since `since` (server time, nil = all time).
function St:Summary(since)
    since = since or 0
    local s = {
        spent = 0, earned = 0, fees = 0, buys = 0, sells = 0,
        unitsBought = 0, unitsSold = 0,
        byItem = {},   -- key -> { name, itemID, bought, sold, spent, earned }
        byDay = {},    -- day key -> net
    }
    for _, e in ipairs(ns.db.ledger.entries) do
        if e.t >= since then
            local k = itemKey(e)
            local it = s.byItem[k]
            if not it then
                it = { name = e.name, itemID = e.itemID, bought = 0, sold = 0, spent = 0, earned = 0 }
                s.byItem[k] = it
            end
            local d = date("*t", e.t)
            local day = d.year * 10000 + d.month * 100 + d.day
            if e.kind == "buy" then
                s.spent = s.spent + e.gross
                s.buys = s.buys + 1
                s.unitsBought = s.unitsBought + e.qty
                it.bought = it.bought + e.qty
                it.spent = it.spent + e.gross
            else
                s.earned = s.earned + e.net
                s.fees = s.fees + (e.fee or 0)
                s.sells = s.sells + 1
                s.unitsSold = s.unitsSold + e.qty
                it.sold = it.sold + e.qty
                it.earned = it.earned + e.net
            end
            s.byDay[day] = (s.byDay[day] or 0) + e.net
        end
    end
    s.net = s.earned - s.spent

    local best = { mostSold = nil, mostBought = nil, bestEarner = nil, bestFlip = nil, worstFlip = nil }
    for _, it in pairs(s.byItem) do
        if it.sold > 0 and (not best.mostSold or it.sold > best.mostSold.sold) then best.mostSold = it end
        if it.bought > 0 and (not best.mostBought or it.bought > best.mostBought.bought) then best.mostBought = it end
        if it.earned > 0 and (not best.bestEarner or it.earned > best.bestEarner.earned) then best.bestEarner = it end
        -- A flip is an item you both bought and sold.
        if it.bought > 0 and it.sold > 0 then
            local unitBuy = it.spent / it.bought
            local flipProfit = it.earned - unitBuy * it.sold
            it.flipProfit = flipProfit
            if not best.bestFlip or flipProfit > best.bestFlip.flipProfit then best.bestFlip = it end
            if not best.worstFlip or flipProfit < best.worstFlip.flipProfit then best.worstFlip = it end
        end
    end
    s.best = best
    return s
end

--- Net per day for the last `days` days, oldest first: { {day, net}, ... }
function St:Daily(days)
    local s = self:Summary(U.Now() - days * 86400)
    local out = {}
    local t = date("*t")
    local today = t.year * 10000 + t.month * 100 + t.day   -- local date, like byDay
    for i = days - 1, 0, -1 do
        local key = U.AddDays(today, -i)
        out[#out + 1] = { day = key, net = s.byDay[key] or 0 }
    end
    return out
end
