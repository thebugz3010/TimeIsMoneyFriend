-- UI/MainFrame.lua: Gizmo's counting house. Tabs: Shopping, Selling, Ledger, Stats.

local _, ns = ...
local T, W, U = ns.Theme, ns.Widgets, ns.U

local M = {}
ns.MainFrame = M

local TABS = { "Shopping", "Selling", "Ledger", "Stats" }
local WIDTH, HEIGHT = 820, 500

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function itemTooltip(tip, item)
    if item.itemID then
        tip:SetItemByID(item.itemID)
    else
        tip:SetText(item.name or "?")
    end
    local P = ns.PriceDB
    local id = item.itemID
    if id and P:Get(id) then
        tip:AddLine(" ")
        tip:AddLine(T.Color("Gizmo's notes", "gold"))
        local avg = P:Avg(id, 7)
        tip:AddDoubleLine("Lowest now", U.Money(P:Min(id)), 1, 1, 1, 1, 1, 1)
        tip:AddDoubleLine("Market now", U.Money(P:Market(id)), 1, 1, 1, 1, 1, 1)
        tip:AddDoubleLine("7-day market", U.Money(avg), 1, 1, 1, 1, 1, 1)
        tip:AddDoubleLine("Listed", tostring(P:Qty(id)), 1, 1, 1, 1, 1, 1)
        tip:AddDoubleLine("Sells per day (est.)", string.format("%.1f", (P:DailySales(id, 7))), 1, 1, 1, 1, 1, 1)
        local cost = ns.Ledger:CostBasis(id)
        if cost then tip:AddDoubleLine("You paid (avg)", U.Money(cost), 1, 1, 1, 1, 1, 1) end
    end
    if item.reasons then
        tip:AddLine(" ")
        for _, r in ipairs(item.reasons) do tip:AddLine(r, 1, 0.82, 0, true) end
    elseif item.note then
        tip:AddLine(" ")
        tip:AddLine(item.note, 1, 0.82, 0, true)
    end
    tip:AddLine(" ")
    if item.kind == nil then
        tip:AddLine("Click: search it in the Auction House", 0.6, 0.6, 0.6)
        tip:AddLine("Right-click: ignore this item (right-click again to undo)", 0.6, 0.6, 0.6)
    end
end

--- Put the item in the default Auction House search box and search.
function M.SearchAH(item)
    if not item.itemID then return end
    if not ns.Scanner.ahOpen then
        ns.Goblin:Print("notAtAH")
        return
    end
    local name = U.ItemName(item.itemID)
    local ok = pcall(function()
        local ahf = AuctionHouseFrame
        if AuctionHouseFrameDisplayMode and ahf.SetDisplayMode then
            ahf:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
        end
        ahf.SearchBar.SearchBox:SetText(name)
        ahf.SearchBar:StartSearch()
    end)
    if not ok then
        ns.Log:Debug("MainFrame", "Could not drive the AH search box; searching by API for %s", name)
        if C_AuctionHouse.MakeItemKey and C_AuctionHouse.SendSearchQuery then
            C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(item.itemID), {}, false)
        end
    end
end

---------------------------------------------------------------------------
-- Tab renderers
---------------------------------------------------------------------------

local renderers = {}

renderers.Shopping = function(f)
    local list = ns.Opportunities.shopping
    f.table:SetRows(list, function(s)
        local why = s.reasons and s.reasons[1] or s.reason or ""
        if s.rules and #s.rules > 1 then why = "(" .. #s.rules .. " rules) " .. why end
        return {
            U.ItemName(s.itemID),
            tostring(s.qty or "?"),
            U.Money(s.price),
            U.MoneyDelta(s.profit),
            why,
        }, U.ItemIcon(s.itemID), (s.score or 0) > 100000
    end, ns.PriceDB and next(ns.house.prices) and ns.Goblin:Say("emptyShopping") or ns.Goblin:Say("noData"))
end

renderers.Selling = function(f)
    local list = ns.Opportunities.selling
    local main = M.frame
    if main and main.showAll then
        local hidden = ns.Opportunities.sellHidden or 0
        main.showAll:SetText(ns.db.settings.sellShowAll and "Hide small fry" or ("Show everything (+" .. hidden .. ")"))
    end
    f.table:SetRows(list, function(e)
        local where = string.format("%d / %d", e.bags, e.bank)
        if e.listed and e.listed > 0 then where = where .. " (+" .. e.listed .. " listed)" end
        local tip = e.note or ""
        if e.hot then tip = T.Color("HOT! ", "green") .. tip end
        return {
            U.ItemName(e.itemID),
            where,
            e.vendorBetter and T.Color("vendor", "grey") or U.Money(e.price),
            U.Money(e.value),
            tip,
        }, U.ItemIcon(e.itemID), e.hot
    end, ns.Goblin:Say("emptySelling"))
end

renderers.Ledger = function(f)
    local entries = ns.db.ledger.entries
    local rows = {}
    for i = #entries, math.max(1, #entries - 999), -1 do rows[#rows + 1] = entries[i] end
    f.table:SetRows(rows, function(e)
        local kind = e.kind == "sell" and T.Color("Sold", "green") or T.Color("Bought", "red")
        return {
            e.name or "?",
            kind,
            tostring(e.qty),
            U.MoneyDelta(e.net),
            date("%Y-%m-%d %H:%M", e.t),
        }, e.itemID and U.ItemIcon(e.itemID) or nil, false
    end, "No trades yet. Open your mailbox after buying or selling and Gizmo writes it all down.")
end

local function statLine(label, value)
    return T.Color(label, "gold") .. "  " .. value
end

local function topName(it, field)
    if not it then return T.Color("nobody yet", "grey") end
    return string.format("%s (%s)", it.name or "?", tostring(it[field]))
end

renderers.Stats = function(f)
    local all = ns.Stats:Summary()
    local week = ns.Stats:Summary(U.Now() - 7 * 86400)
    local b = all.best
    local left = {
        T.Color("All time", "white"),
        statLine("Spent on the AH:", U.Money(all.spent)),
        statLine("Earned on the AH:", U.Money(all.earned)),
        statLine("Net profit:", U.MoneyDelta(all.net)),
        statLine("AH cut paid:", U.Money(all.fees)),
        statLine("Trades:", string.format("%d buys, %d sales", all.buys, all.sells)),
        " ",
        T.Color("Last 7 days", "white"),
        statLine("Spent:", U.Money(week.spent)),
        statLine("Earned:", U.Money(week.earned)),
        statLine("Net:", U.MoneyDelta(week.net)),
    }
    local right = {
        T.Color("Hall of fame", "white"),
        statLine("Most sold:", topName(b.mostSold, "sold")),
        statLine("Most bought:", topName(b.mostBought, "bought")),
        statLine("Top earner:", b.bestEarner and (b.bestEarner.name .. " " .. U.Money(b.bestEarner.earned)) or "-"),
        statLine("Best flip:", b.bestFlip and (b.bestFlip.name .. " " .. U.MoneyDelta(b.bestFlip.flipProfit)) or "-"),
        statLine("Worst flip:", b.worstFlip and (b.worstFlip.name .. " " .. U.MoneyDelta(b.worstFlip.flipProfit)) or "-"),
        " ",
        T.Color("Net by day", "white"),
    }
    for _, d in ipairs(ns.Stats:Daily(7)) do
        right[#right + 1] = statLine(string.format("%04d-%02d-%02d", d.day / 10000, (d.day % 10000) / 100, d.day % 100), U.MoneyDelta(d.net))
    end
    local scans = #ns.house.scans
    local items = U.Count(ns.house.prices)
    left[#left + 1] = " "
    left[#left + 1] = T.Color("Market knowledge", "white")
    left[#left + 1] = statLine("Scans:", tostring(scans))
    left[#left + 1] = statLine("Items tracked:", tostring(items))
    f.statsLeft:SetText(table.concat(left, "\n"))
    f.statsRight:SetText(table.concat(right, "\n"))
end

local COLUMNS = {
    Shopping = {
        { title = "Item", width = 190, icon = true },
        { title = "Buy", width = 40, justify = "RIGHT" },
        { title = "Max price each", width = 110, justify = "RIGHT" },
        { title = "Expected profit", width = 110, justify = "RIGHT" },
        { title = "Why, friend?", width = 320 },
    },
    Selling = {
        { title = "Item", width = 190, icon = true },
        { title = "Bags / Bank", width = 110, justify = "CENTER" },
        { title = "Post at", width = 100, justify = "RIGHT" },
        { title = "Worth (after cut)", width = 110, justify = "RIGHT" },
        { title = "Gizmo says", width = 260 },
    },
    Ledger = {
        { title = "Item", width = 220, icon = true },
        { title = "Type", width = 70 },
        { title = "Qty", width = 50, justify = "RIGHT" },
        { title = "Amount", width = 130, justify = "RIGHT" },
        { title = "When", width = 140 },
    },
}

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------

local function create()
    local f = CreateFrame("Frame", "TimeIsMoneyFriendFrame", UIParent, "BackdropTemplate")
    f:SetSize(WIDTH, HEIGHT)
    local pos = ns.db.settings.window
    f:SetPoint(pos.point or "CENTER", UIParent, pos.point or "CENTER", pos.x or 0, pos.y or 0)
    f:SetFrameStrata("HIGH")
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, _, x, y = self:GetPoint()
        ns.db.settings.window = { point = point, x = x, y = y }
    end)
    T.ApplyBackdrop(f)
    tinsert(UISpecialFrames, "TimeIsMoneyFriendFrame")

    -- Header
    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(T.icon)
    icon:SetSize(40, 40)
    icon:SetPoint("TOPLEFT", 12, -12)

    local title = W.Text(f, "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -2)
    title:SetText("Time is money, friend!")

    f.quip = W.Text(f, "GameFontHighlightSmall")
    f.quip:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    f.quip:SetText(ns.Goblin:Say("welcome"))

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)

    f.scanButton = W.Button(f, "Shake down the AH!", 170, 26, function()
        ns.Scanner:Start()
    end)
    f.scanButton:SetPoint("TOPRIGHT", -36, -14)

    f.quickButton = W.Button(f, "Quick peek", 100, 26, function()
        ns.QuickScan:Start()
    end)
    f.quickButton:SetPoint("RIGHT", f.scanButton, "LEFT", -6, 0)
    f.quickButton:SetScript("OnEnter", function(btn)
        GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Quick peek")
        GameTooltip:AddLine("Pages through the auction house like an empty search. No 15-minute limit, but slower and only sees the lowest price per item.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    f.quickButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f.scanInfo = W.Text(f, "GameFontDisableSmall", "RIGHT")
    f.scanInfo:SetPoint("TOPRIGHT", f.scanButton, "BOTTOMRIGHT", 0, -4)

    f.money = W.Text(f, "GameFontHighlight", "RIGHT")
    f.money:SetPoint("RIGHT", f.quickButton, "LEFT", -16, 0)

    -- Tabs
    f.tabs = {}
    local prev
    for i, name in ipairs(TABS) do
        local b = W.Button(f, name, 110, 22, function() M:ShowTab(name) end)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 12, -64) end
        f.tabs[name] = b
        prev = b
    end

    -- Content area
    local content = CreateFrame("Frame", nil, f, "BackdropTemplate")
    content:SetPoint("TOPLEFT", 10, -92)
    content:SetPoint("BOTTOMRIGHT", -10, 40)
    T.ApplyBackdrop(content, { 0, 0, 0, 0.35 })
    f.content = content

    f.tables = {}
    for name, cols in pairs(COLUMNS) do
        local onClick = function(item, button)
            if button == "RightButton" and name ~= "Ledger" and item.itemID then
                ns.Opportunities:ToggleIgnore(item.itemID)
            else
                M.SearchAH(item)
            end
        end
        local t = W.Table(content, cols, { tooltip = itemTooltip, onClick = onClick })
        t:SetPoint("TOPLEFT", 6, -6)
        t:SetPoint("BOTTOMRIGHT", -6, 4)
        t:Hide()
        f.tables[name] = t
    end

    f.statsLeft = W.Text(content, "GameFontHighlight")
    f.statsLeft:SetPoint("TOPLEFT", 20, -16)
    f.statsLeft:SetWordWrap(true)
    f.statsLeft:SetJustifyV("TOP")
    f.statsLeft:SetSpacing(3)
    f.statsRight = W.Text(content, "GameFontHighlight")
    f.statsRight:SetPoint("TOPLEFT", 410, -16)
    f.statsRight:SetWordWrap(true)
    f.statsRight:SetJustifyV("TOP")
    f.statsRight:SetSpacing(3)

    -- Footer
    local log = W.Button(f, "Gizmo's log", 110, 22, function() ns.LogWindow:Toggle() end)
    log:SetPoint("BOTTOMLEFT", 12, 10)

    local save = W.Button(f, "Save data to disk", 140, 22, function() ns.Main:SaveToDisk() end)
    save:SetPoint("LEFT", log, "RIGHT", 6, 0)

    local refresh = W.Button(f, "Recount", 90, 22, function() ns.Opportunities:Run(false) end)
    refresh:SetPoint("LEFT", save, "RIGHT", 6, 0)

    f.showAll = W.Button(f, "Show everything", 130, 22, function()
        local s = ns.db.settings
        s.sellShowAll = not s.sellShowAll
        ns.Opportunities:Run(false)
    end)
    f.showAll:SetPoint("LEFT", refresh, "RIGHT", 6, 0)
    f.showAll:Hide()

    f.status = W.Text(f, "GameFontDisableSmall", "RIGHT")
    f.status:SetPoint("BOTTOMRIGHT", -14, 16)

    -- Live header updates, twice a second.
    local elapsed = 0
    f:SetScript("OnUpdate", function(self, dt)
        elapsed = elapsed + dt
        if elapsed < 0.5 then return end
        elapsed = 0
        M:UpdateHeader()
    end)

    return f
end

function M:UpdateHeader()
    local f = self.frame
    if not f then return end
    f.money:SetText(U.Money(GetMoney and GetMoney() or 0))

    local S, Q = ns.Scanner, ns.QuickScan
    local text
    if S.state == "waiting" then
        text = string.format("Waiting for the auctioneer... %ds (usually ~25s)", U.Now() - (S.requestedAt or U.Now()))
    elseif S.state == "reading" then
        text = string.format("Counting: %d / %d", S.index or 0, S.total or 0)
    elseif S.state == "pending" then
        text = string.format("Loading %d late items...", S.pending and #S.pending or 0)
    elseif S.state == "computing" then
        text = "Crunching numbers..."
    elseif Q.state == "throttled" or Q.state == "waiting" then
        text = "Quick peek: asking the auctioneer..."
    elseif Q.state == "reading" then
        text = string.format("Quick peek: page %d", Q.pages or 0)
    else
        local left, why = S:CooldownLeft()
        if not S.ahOpen then
            text = "Visit an auctioneer to scan"
        elseif left > 0 and why == "other" then
            text = "Another add-on is scanning; reading its answer"
        elseif left > 0 then
            text = "Full scan in " .. U.Duration(left) .. " (Quick peek works now)"
        else
            text = T.Color("Ready to scan!", "green")
        end
    end
    f.scanInfo:SetText(text)
    local idle = S.state == "idle" and Q.state == "idle"
    f.scanButton:SetEnabled(idle and S.ahOpen and S:CooldownLeft() == 0)
    f.quickButton:SetEnabled(idle and S.ahOpen)

    local scans = ns.house.scans
    local last = scans[#scans]
    if last then
        f.status:SetText(string.format("%s house. Last %s %s ago: %d items.",
            ns.houseName, last.source == "quick" and "quick peek" or "full scan",
            U.Duration(U.Now() - last.t), last.items))
    else
        f.status:SetText(ns.houseName .. " house. No scan yet.")
    end
end

function M:ShowTab(name)
    local f = self.frame
    self.current = name
    for tabName, b in pairs(f.tabs) do
        if tabName == name then b:LockHighlight() else b:UnlockHighlight() end
    end
    for tabName, t in pairs(f.tables) do t:SetShown(tabName == name) end
    f.showAll:SetShown(name == "Selling")
    f.statsLeft:SetShown(name == "Stats")
    f.statsRight:SetShown(name == "Stats")
    local t = f.tables[name]
    renderers[name](t and { table = t } or f)
end

function M:Refresh()
    if self.frame and self.frame:IsShown() and self.current then
        self:ShowTab(self.current)
    end
end

function M:Toggle()
    self.frame = self.frame or create()
    if self.frame:IsShown() then
        self.frame:Hide()
    else
        self:Open()
    end
end

function M:Open(tab)
    self.frame = self.frame or create()
    self.frame:Show()
    self.frame.quip:SetText(ns.Goblin:Say("welcome"))
    self:ShowTab(tab or self.current or "Shopping")
    self:UpdateHeader()
end

ns:Listen("LISTS_UPDATED", "MainFrame", function() M:Refresh() end)
ns:Listen("LEDGER_CHANGED", "MainFrame", function() M:Refresh() end)
ns:Listen("AH_OPEN", "MainFrame", function()
    if ns.db.settings.autoOpen ~= false then M:Open() end
end)
ns:Listen("AH_CLOSED", "MainFrame", function()
    if M.frame and ns.db.settings.autoOpen ~= false then M.frame:Hide() end
end)
