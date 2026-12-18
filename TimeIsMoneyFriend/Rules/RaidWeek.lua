-- Rules/RaidWeek.lua: raid consumables follow the weekly raid cycle.
-- Buy when the price sits under its 7-day average (ideally on the cheapest
-- weekday seen so far), sell when it climbs above it (raid nights).

local _, ns = ...
local U = ns.U

local DAY_NAMES = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function resetIn()
    if C_DateAndTime and C_DateAndTime.GetSecondsUntilWeeklyReset then
        return C_DateAndTime.GetSecondsUntilWeeklyReset()
    end
    return nil
end

--- Lowest and highest weekday ratios with at least some data.
local function extremes(profile)
    if not profile then return nil end
    local lowDay, highDay
    for d = 1, 7 do
        local r = profile[d]
        if r then
            if not lowDay or r < profile[lowDay] then lowDay = d end
            if not highDay or r > profile[highDay] then highDay = d end
        end
    end
    return lowDay, highDay
end

ns.Opportunities:Register({
    id = "raid",
    name = "Raid week",
    description = "Buy raid consumables at the week's low, sell on raid nights.",
    Run = function(_, ctx)
        local out = {}
        local reset = resetIn()
        local resetText = reset and ("weekly reset in " .. U.Duration(reset)) or "weekly reset soon"
        local today = ctx.clock.weekday

        for _, e in ipairs(ns.Items.raid) do
            local itemID = e.id
            local r = ns.PriceDB:Get(itemID)
            local last = r and r.last
            local ref = ns.PriceDB:Avg(itemID, 7, true)
            if last and ref then
                local profile = ns.PriceDB:WeekdayProfile(itemID)
                local lowDay, highDay = extremes(profile)
                local highRatio = highDay and profile[highDay] or 1.0
                local expectedSell = ref * math.max(1.0, highRatio)

                if last.min <= ref * 0.95 then
                    local note = lowDay and string.format(" Cheapest day so far: %s, priciest: %s.", DAY_NAMES[lowDay], DAY_NAMES[highDay]) or ""
                    out[#out + 1] = {
                        itemID = itemID, action = "buy",
                        price = U.Round(ref * 0.95),
                        unitProfit = expectedSell * (1 - ctx.cut) - last.min,
                        reason = string.format("Raid stock %d%% under its 7-day price, %s.%s",
                            U.Round((1 - last.min / ref) * 100), resetText, note),
                    }
                end

                local owned = ns.Inventory:Owned(itemID)
                local goodDay = highDay and today == highDay
                if owned > 0 and (last.mkt >= ref * 1.05 or goodDay) then
                    local cost = ns.Ledger:CostBasis(itemID)
                    local price = math.max(1, last.min - 1)
                    out[#out + 1] = {
                        itemID = itemID, action = "sell", price = price, qty = owned,
                        profit = cost and U.Round((price * (1 - ctx.cut) - cost) * owned) or nil,
                        reason = goodDay and "Raid night prices: today is usually the priciest day."
                            or string.format("Raiders are paying %d%% over the 7-day price.", U.Round((last.mkt / ref - 1) * 100)),
                    }
                end
            end
        end
        return out
    end,
})
