-- Engine/Opportunities.lua: runs the opportunity rules and builds the
-- shopping list and sell list.
--
-- A rule is a table registered with Opportunities:Register(rule):
--   rule.id, rule.name, rule.description
--   rule:Run(ctx) -> list of suggestions
-- A suggestion:
--   { itemID, action = "buy" | "sell", price = max buy / target sell price per unit,
--     qty = suggested units, profit = expected copper profit, reason = text,
--     score = number used for sorting (defaults to profit) }
-- ctx gives rules what they need: now, clock, today, cut, settings, owned.
-- To add a rule, create Rules/YourRule.lua, register it and list it in the TOC.

local _, ns = ...
local U = ns.U

local O = {}
ns.Opportunities = O

O.rules = {}
O.shopping = {}
O.selling = {}
O.all = {}

function O:Register(rule)
    assert(rule.id and rule.Run, "rule needs id and Run")
    self.rules[#self.rules + 1] = rule
end

function O:IsIgnored(itemID)
    return ns.db.settings.ignored[itemID] ~= nil
end

function O:ToggleIgnore(itemID)
    local ignored = ns.db.settings.ignored
    if ignored[itemID] then
        ignored[itemID] = nil
        ns.Goblin:Print("unignored", ns.U.ItemName(itemID))
    else
        ignored[itemID] = ns.U.ItemName(itemID)
        ns.Goblin:Print("ignored", ns.U.ItemName(itemID))
    end
    self:Run(false)
end

function O:RuleEnabled(id)
    local off = ns.db.settings.disabledRules
    return not (off and off[id])
end

function O:Context()
    return {
        now = U.Now(),
        clock = U.ServerClock(),
        today = U.DayKey(),
        cut = ns.Database:Cut(),
        settings = ns.db.settings,
        owned = ns.Inventory:All(),
        P = ns.PriceDB,
    }
end

--- How many units are listed at or under maxPrice, from the last scan's
--- price ladder (kept in memory only). Falls back to nil when unknown.
function O:AvailableUnder(itemID, maxPrice)
    local ladder = ns.Scanner.ladder and ns.Scanner.ladder[itemID]
    if not ladder then return nil end
    local n = 0
    for i = 1, #ladder, 2 do
        if ladder[i] <= maxPrice then n = n + ladder[i + 1] else break end
    end
    return n
end

--- Clamp a buy suggestion's quantity to what is listed, what sells, and the
--- spending cap.
function O:SizeBuy(s, ctx)
    local sales = ns.PriceDB:DailySales(s.itemID, 7)
    local want = s.qty or math.max(1, math.floor(sales * 3))
    local available = self:AvailableUnder(s.itemID, s.price)
    if available then want = math.min(want, available) end
    local cap = math.floor(ctx.settings.maxSpendPerLine / math.max(1, s.price))
    want = math.max(0, math.min(want, cap))
    s.qty = want
    if s.unitProfit then s.profit = U.Round(s.unitProfit * want) end
    -- Score: expected profit, discounted when a rule is unsure.
    s.score = (s.score or s.profit or 0) * (s.confidence or 1)
    return want > 0
end

local function merge(into, s)
    local cur = into[s.itemID]
    if not cur then
        s.rules = { s.rule }
        s.reasons = { s.reason }
        into[s.itemID] = s
        return
    end
    -- Keep the strongest suggestion, remember every rule that fired.
    cur.rules[#cur.rules + 1] = s.rule
    cur.reasons[#cur.reasons + 1] = s.reason
    if (s.score or 0) > (cur.score or 0) then
        s.rules, s.reasons = cur.rules, cur.reasons
        into[s.itemID] = s
    end
end

function O:Run(record)
    local ctx = self:Context()
    local buys, sells = {}, {}
    local all = {}
    for _, rule in ipairs(self.rules) do
        if self:RuleEnabled(rule.id) then
            local ok, list = ns:SafeCall("Rule " .. rule.id, rule.Run, rule, ctx)
            if ok and type(list) == "table" then
                ns.Log:Debug("Opportunities", "Rule %s: %d suggestions", rule.id, #list)
                for _, s in ipairs(list) do
                    s.rule = rule.id
                    if self:IsIgnored(s.itemID) then
                        -- right-clicked away by the player
                    elseif s.action == "buy" then
                        if self:SizeBuy(s, ctx) and (s.profit or 0) >= ctx.settings.minProfit then
                            merge(buys, s)
                            all[#all + 1] = s
                        end
                    elseif s.action == "sell" then
                        s.score = s.score or s.profit or 0
                        merge(sells, s)
                        all[#all + 1] = s
                    end
                end
            end
        end
    end

    self.shopping = {}
    for _, s in pairs(buys) do self.shopping[#self.shopping + 1] = s end
    U.SortDesc(self.shopping, function(s) return s.score or 0 end)

    self.selling = self:BuildSellList(ctx, sells)
    self.all = all
    self.builtAt = ctx.now

    ns.Log:Info("Opportunities", "Shopping list: %d lines. Sell list: %d lines.", #self.shopping, #self.selling)
    if record then self:Record(ctx) end
    ns:Fire("LISTS_UPDATED")
    return self.shopping, self.selling
end

--- Sell list: everything you own that has a market price, with a suggested
--- post price, flagged when a rule says now is a good time.
function O:BuildSellList(ctx, flagged)
    local list = {}
    local hidden = 0
    local showAll = ctx.settings.sellShowAll
    for itemID, own in pairs(ctx.owned) do
        local free = own.bags + own.bank
        local mkt = ns.PriceDB:Market(itemID)
        if free > 0 and mkt and not self:IsIgnored(itemID) then
            local min = ns.PriceDB:Min(itemID) or mkt
            local ref = ns.PriceDB:Avg(itemID, 7) or mkt
            local price, note
            if min >= ref * 0.95 then
                price = math.max(1, min - 1)
                note = "Undercut the lowest by 1c"
            else
                price = U.Round(ref)
                note = "Market is low today; post at the 7-day price or hold"
            end
            local _, _, _, vendor = U.ItemInfo(itemID)
            local s = flagged[itemID]
            local e = {
                itemID = itemID,
                bags = own.bags, bank = own.bank, listed = own.listed,
                price = s and s.price or price,
                value = U.Round((s and s.price or price) * free * (1 - ctx.cut)),
                vendor = vendor,
                note = s and table.concat(s.reasons, " ") or note,
                hot = s ~= nil,
                rules = s and s.rules or nil,
                profit = s and s.profit or nil,
            }
            -- Selling below vendor price is a goblin crime.
            if vendor and vendor > 0 and e.price * (1 - ctx.cut) < vendor then
                e.note = "Vendor it instead: the vendor pays more"
                e.vendorBetter = true
                e.value = vendor * free
            end
            -- Keep the list to things worth the trip: rule picks always,
            -- otherwise AH stacks worth at least minSellValue that beat the vendor.
            if showAll or e.hot or (not e.vendorBetter and e.value >= ctx.settings.minSellValue) then
                list[#list + 1] = e
            else
                hidden = hidden + 1
            end
        end
    end
    self.sellHidden = hidden
    table.sort(list, function(a, b)
        if a.hot ~= b.hot then return a.hot end
        return a.value > b.value
    end)
    return list
end

--- Keep what the rules suggested, for offline analysis (last 30 days).
function O:Record(ctx)
    local hist = ns.db.opportunities
    for _, s in ipairs(self.all) do
        hist[#hist + 1] = {
            t = ctx.now, rule = s.rule, action = s.action, itemID = s.itemID,
            price = s.price, qty = s.qty, profit = s.profit, house = ns.houseName,
        }
    end
    local cutoff = ctx.now - 30 * 86400
    local first = 1
    while hist[first] and hist[first].t < cutoff do first = first + 1 end
    if first > 1 then
        local kept = {}
        for i = first, #hist do kept[#kept + 1] = hist[i] end
        ns.db.opportunities = kept
    end
    while #ns.db.opportunities > 5000 do table.remove(ns.db.opportunities, 1) end
end

---------------------------------------------------------------------------
-- Profit alerts in chat for sell suggestions marked alert = true
---------------------------------------------------------------------------

local alerted = {}
function O:Alerts()
    if not ns.db.settings.alertInChat then return end
    for _, e in ipairs(self.selling) do
        if e.hot and e.profit and e.profit > 0 and not alerted[e.itemID] then
            alerted[e.itemID] = true
            ns.Goblin:Print("profitAlert", U.ItemLink(e.itemID), U.Money(e.price), U.Money(e.profit))
            if ns.db.settings.sound and PlaySound and SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN then
                PlaySound(SOUNDKIT.AUCTION_WINDOW_OPEN)
            end
        end
    end
end

ns:Listen("SCAN_DONE", "Opportunities", function()
    O:Run(true)
    O:Alerts()
end)

ns:Listen("INVENTORY_CHANGED", "Opportunities", function()
    if O.builtAt then
        if O.pending then return end
        O.pending = true
        C_Timer.After(1, function()
            O.pending = false
            ns:SafeCall("Opportunities:Run", O.Run, O, false)
        end)
    end
end)
