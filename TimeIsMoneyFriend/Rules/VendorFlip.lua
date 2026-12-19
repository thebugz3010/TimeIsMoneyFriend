-- Rules/VendorFlip.lua: auctions priced under what a vendor pays.
-- No AH cut, no deposit, no waiting: buy and sell to any merchant.

local _, ns = ...
local U = ns.U

ns.Opportunities:Register({
    id = "vendor",
    name = "Vendor flip",
    description = "Buy below vendor price and sell to a merchant.",
    Run = function(_, ctx)
        local out = {}
        for itemID, r in pairs(ns.house.prices) do
            local last = r.last
            if last and r.seen == ctx.today and not ns.Items.noVendor[itemID] then
                if r.vendor == nil then
                    local _, _, _, sellPrice = U.ItemInfo(itemID)
                    if sellPrice then r.vendor = sellPrice end
                end
                local vendor = r.vendor
                if vendor and vendor > 0 and last.min < vendor then
                    local qty = ns.Opportunities:AvailableUnder(itemID, vendor - 1) or 1
                    out[#out + 1] = {
                        itemID = itemID, action = "buy",
                        price = vendor - 1, qty = qty,
                        unitProfit = vendor - last.min,
                        score = (vendor - last.min) * qty * 1.2,  -- risk free, bump it
                        reason = string.format("Vendor pays %s; listed at %s. Buy, then sell to a merchant.",
                            U.Money(vendor, true), U.Money(last.min, true)),
                    }
                end
            end
        end
        return out
    end,
})
