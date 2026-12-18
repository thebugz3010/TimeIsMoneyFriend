-- Rules/Deals.lua: listings well under the usual price on items that sell fast.
-- Buy when the lowest listing is at least settings.dealDiscount (20%) under
-- the 7-day market price and the item sells settings.minDailySales a day.

local _, ns = ...
local U = ns.U

ns.Opportunities:Register({
    id = "deal",
    name = "Bargain bin",
    description = "Fast-selling items listed well under their 7-day price.",
    Run = function(_, ctx)
        local out = {}
        local P = ctx.P
        local discount = ctx.settings.dealDiscount
        for itemID, r in pairs(ns.house.prices) do
            local last = r.last
            if last and r.seen == ctx.today then
                local ref, days = P:Avg(itemID, 7, true)
                if ref and days >= 3 and last.min <= ref * (1 - discount) then
                    local liquid, sales, measured = P:IsLiquid(itemID, ctx.settings.minDailySales)
                    if liquid then
                        local maxPrice = math.floor(ref * (1 - discount))
                        local unitProfit = ref * (1 - ctx.cut) - last.min
                        if unitProfit > 0 then
                            local speed = measured and string.format("sells ~%d a day", U.Round(sales))
                                or string.format("%d listed, sell speed not measured yet", last.qty)
                            out[#out + 1] = {
                                itemID = itemID, action = "buy",
                                price = maxPrice, unitProfit = unitProfit,
                                qty = not measured and math.max(1, math.floor(last.qty / 10)) or nil,
                                confidence = measured and 1 or 0.5,
                                reason = string.format("%d%% under its 7-day price (%s), %s.",
                                    U.Round((1 - last.min / ref) * 100), U.Money(ref, true), speed),
                            }
                        end
                    end
                end
            end
        end
        return out
    end,
})
