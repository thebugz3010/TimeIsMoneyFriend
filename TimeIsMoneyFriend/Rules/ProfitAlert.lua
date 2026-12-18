-- Rules/ProfitAlert.lua: things you own that would sell for a nice profit now.
--   * Bought on the AH: sell when price after the cut beats what you paid
--     by settings.profitAlertMargin (15%).
--   * Looted or crafted (no purchase record): sell on a spike, when the
--     market is 15% or more above its 7-day average.
-- Sell suggestions with a profit trigger a chat alert after each scan.

local _, ns = ...
local U = ns.U

ns.Opportunities:Register({
    id = "profit",
    name = "Profit alert",
    description = "Your items are worth a lot more than you paid, or prices just spiked.",
    Run = function(_, ctx)
        local out = {}
        local margin = ctx.settings.profitAlertMargin
        for itemID, own in pairs(ctx.owned) do
            local qty = own.bags + own.bank
            local r = ns.PriceDB:Get(itemID)
            local last = r and r.last
            if qty > 0 and last and r.seen == ctx.today then
                local price = math.max(1, last.min - 1)
                local net = price * (1 - ctx.cut)
                local cost = ns.Ledger:CostBasis(itemID)
                if cost then
                    local unit = net - cost
                    if unit >= cost * margin and unit * qty >= ctx.settings.minProfit then
                        out[#out + 1] = {
                            itemID = itemID, action = "sell", price = price, qty = qty,
                            profit = U.Round(unit * qty),
                            reason = string.format("You paid %s each; sells for %s after the cut (+%d%%).",
                                U.Money(cost, true), U.Money(net, true), U.Round(unit / cost * 100)),
                        }
                    end
                else
                    local ref = ns.PriceDB:Avg(itemID, 7, true)
                    if ref and last.mkt >= ref * (1 + margin) then
                        local extra = U.Round((price - ref) * (1 - ctx.cut) * qty)
                        if extra >= ctx.settings.minProfit then
                            out[#out + 1] = {
                                itemID = itemID, action = "sell", price = price, qty = qty,
                                profit = extra,
                                reason = string.format("Price spike: %d%% over the 7-day price (%s).",
                                    U.Round((last.mkt / ref - 1) * 100), U.Money(ref, true)),
                            }
                        end
                    end
                end
            end
        end
        return out
    end,
})
