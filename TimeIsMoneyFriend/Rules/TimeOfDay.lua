-- Rules/TimeOfDay.lua: items whose price follows the clock.
-- Each scan records the market price relative to the 7-day average by server
-- hour. After settings.timeOfDayMinDays days of data, if an item's cheapest
-- hour and priciest hour differ by more than the AH cut plus
-- settings.timeOfDayMinSpread, buy near the cheap hour and sell near the
-- expensive one.

local _, ns = ...
local U = ns.U

local MIN_HOUR_SAMPLES = 2

local function countDays(r)
    local n = 0
    for _ in pairs(r.days) do n = n + 1 end
    return n
end

local function near(h, target)
    local d = math.abs(h - target)
    return math.min(d, 24 - d) <= 1
end

ns.Opportunities:Register({
    id = "clock",
    name = "Time-of-day flip",
    description = "Buy at the item's cheap hour, sell at its expensive hour.",
    Run = function(_, ctx)
        local out = {}
        local s = ctx.settings
        local hour = ctx.clock.hour
        for itemID, r in pairs(ns.house.prices) do
            if r.hrN and r.last and r.seen == ctx.today and countDays(r) >= s.timeOfDayMinDays then
                local lowH, highH, lowR, highR
                for h = 0, 23 do
                    local n = r.hrN[h + 1]
                    if n >= MIN_HOUR_SAMPLES then
                        local ratio = r.hrS[h + 1] / n
                        if not lowR or ratio < lowR then lowH, lowR = h, ratio end
                        if not highR or ratio > highR then highH, highR = h, ratio end
                    end
                end
                if lowR and highR and highR / lowR - 1 >= s.timeOfDayMinSpread + ctx.cut then
                    local ref = ns.PriceDB:Avg(itemID, 7, true)
                    local liquid = ns.PriceDB:IsLiquid(itemID, s.minDailySales)
                    if ref and liquid then
                        local when = string.format("cheapest around %02d:00, priciest around %02d:00 server time", lowH, highH)
                        if near(hour, lowH) and r.last.min <= ref * lowR * 1.03 then
                            out[#out + 1] = {
                                itemID = itemID, action = "buy",
                                price = U.Round(ref * lowR * 1.03),
                                unitProfit = ref * highR * (1 - ctx.cut) - r.last.min,
                                reason = "Clockwork prices: " .. when .. ". Buy now, post later.",
                            }
                        end
                        local owned = ns.Inventory:Owned(itemID)
                        if owned > 0 and near(hour, highH) then
                            out[#out + 1] = {
                                itemID = itemID, action = "sell",
                                price = math.max(1, r.last.min - 1), qty = owned,
                                reason = "Clockwork prices: " .. when .. ". Sell now.",
                            }
                        end
                    end
                end
            end
        end
        return out
    end,
})
