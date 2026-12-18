-- Rules/DarkmoonFaire.lua: buy ticket turn-in items before the Faire, sell
-- them while it runs.
-- Schedule (Warcraft Tavern): one week a month, from the Monday after the
-- first Saturday through the following Sunday.

local _, ns = ...
local U = ns.U

local DMF = {}
ns.Darkmoon = DMF

local DEFAULT_UPLIFT = 1.3  -- expected Faire-week price vs normal until we have data

--- Start (Monday) and end (Sunday) day keys of the Faire in a given month.
function DMF.Window(year, month)
    local firstSat
    for day = 1, 7 do
        local key = year * 10000 + month * 100 + day
        if U.Weekday(key) == 7 then firstSat = key break end
    end
    local start = U.AddDays(firstSat, 2)
    return start, U.AddDays(start, 6)
end

--- The current or next Faire window as start, finish day keys.
function DMF.Next(today)
    local y = math.floor(today / 10000)
    local m = math.floor((today % 10000) / 100)
    for _ = 1, 2 do
        local start, finish = DMF.Window(y, m)
        if today <= finish then return start, finish end
        m = m + 1
        if m > 12 then m, y = 1, y + 1 end
    end
    return DMF.Window(y, m)
end

function DMF.IsFaireDay(key)
    local start, finish = DMF.Window(math.floor(key / 10000), math.floor((key % 10000) / 100))
    return key >= start and key <= finish
end

--- Average market price on past Faire days, if we've seen at least 2.
local function faireAverage(itemID)
    local r = ns.PriceDB:Get(itemID)
    if not r then return nil end
    local sum, n = 0, 0
    for key, d in pairs(r.days) do
        if DMF.IsFaireDay(key) then
            sum = sum + d[ns.PriceDB.D_MKT]
            n = n + 1
        end
    end
    if n >= 2 then return sum / n end
    return nil
end

ns.Opportunities:Register({
    id = "darkmoon",
    name = "Darkmoon Faire",
    description = "Stock up on ticket turn-ins before the Faire, sell during it.",
    Run = function(_, ctx)
        local out = {}
        local start, finish = DMF.Next(ctx.today)
        local daysTo = U.DaysBetween(ctx.today, start)
        local during = ctx.today >= start and ctx.today <= finish
        local lead = ctx.settings.dmfLeadDays

        if not during and daysTo > lead then return out end

        for _, e in ipairs(ns.Items.darkmoon) do
            local itemID = e.id
            local last = ns.PriceDB:Get(itemID) and ns.PriceDB:Get(itemID).last
            if last then
                local median = ns.PriceDB:MedianMarket(itemID, 14) or last.mkt
                local expected = faireAverage(itemID) or median * DEFAULT_UPLIFT
                if during then
                    local owned = ns.Inventory:Owned(itemID)
                    if owned > 0 then
                        local cost = ns.Ledger:CostBasis(itemID) or median
                        local price = math.max(last.min - 1, U.Round(median))
                        out[#out + 1] = {
                            itemID = itemID, action = "sell", price = price, qty = owned,
                            profit = U.Round((price * (1 - ctx.cut) - cost) * owned),
                            reason = string.format("Darkmoon Faire is on until %s. Turn-in crowd is buying.", tostring(finish)),
                        }
                    end
                elseif last.min <= median * 1.10 then
                    out[#out + 1] = {
                        itemID = itemID, action = "buy",
                        price = U.Round(median * 1.10),
                        qty = e.qty * 5,
                        unitProfit = expected * (1 - ctx.cut) - last.min,
                        reason = string.format("Darkmoon Faire in %d days. Turn-in needs %d; expect ~%s each during the Faire.",
                            daysTo, e.qty, U.Money(expected, true)),
                    }
                end
            end
        end
        return out
    end,
})
