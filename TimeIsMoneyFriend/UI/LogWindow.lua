-- UI/LogWindow.lua: /tmf log. Shows the logger buffer in a copyable box.
-- Click "Select all", then Ctrl+C, to paste the log into a bug report.

local _, ns = ...
local T, W = ns.Theme, ns.Widgets

local LW = {}
ns.LogWindow = LW

local SHOW_LINES = 400

local function create()
    local f = CreateFrame("Frame", "TimeIsMoneyFriendLog", UIParent, "BackdropTemplate")
    f:SetSize(720, 420)
    f:SetPoint("CENTER", 40, -40)
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    T.ApplyBackdrop(f)
    tinsert(UISpecialFrames, "TimeIsMoneyFriendLog")

    local title = W.Text(f, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("Gizmo's Very Serious Ledger of Problems")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)

    local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 14, -40)
    scroll:SetPoint("BOTTOMRIGHT", -34, 44)

    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontSmall or GameFontHighlightSmall)
    edit:SetWidth(660)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() f:Hide() end)
    scroll:SetScrollChild(edit)
    f.edit, f.scroll = edit, scroll

    local level = W.Button(f, "Level", 130, 22, function(btn)
        local s = ns.db.settings
        s.logLevel = (s.logLevel % 5) + 1
        LW:Refresh()
    end)
    level:SetPoint("BOTTOMLEFT", 14, 12)
    f.levelButton = level

    local chat = W.Button(f, "Chat", 130, 22, function()
        local s = ns.db.settings
        s.chatLevel = (s.chatLevel % 5) + 1
        LW:Refresh()
    end)
    chat:SetPoint("LEFT", level, "RIGHT", 6, 0)
    f.chatButton = chat

    local selectAll = W.Button(f, "Select all", 100, 22, function()
        edit:SetFocus()
        edit:HighlightText()
    end)
    selectAll:SetPoint("LEFT", chat, "RIGHT", 6, 0)

    local clear = W.Button(f, "Clear", 80, 22, function()
        ns.Log:Clear()
        LW:Refresh()
    end)
    clear:SetPoint("LEFT", selectAll, "RIGHT", 6, 0)

    local hint = W.Text(f, "GameFontDisableSmall", "RIGHT")
    hint:SetPoint("BOTTOMRIGHT", -14, 18)
    hint:SetText("Also saved in WTF\\...\\SavedVariables\\TimeIsMoneyFriend.lua")

    ns.Log:AddListener(function()
        if f:IsShown() then LW:Refresh() end
    end)
    return f
end

function LW:Refresh()
    local f = self.frame
    if not f then return end
    local lines = ns.Log:Lines()
    local first = math.max(1, #lines - SHOW_LINES + 1)
    local out = {}
    for i = first, #lines do out[#out + 1] = lines[i] end
    f.edit:SetText(table.concat(out, "\n"))
    local s = ns.db.settings
    f.levelButton:SetText("Keep: " .. (ns.Log.NAMES[s.logLevel] or "?"))
    f.chatButton:SetText("Chat: " .. (ns.Log.NAMES[s.chatLevel] or "?"))
    C_Timer.After(0, function() f.scroll:SetVerticalScroll(f.scroll:GetVerticalScrollRange()) end)
end

function LW:Toggle()
    self.frame = self.frame or create()
    if self.frame:IsShown() then
        self.frame:Hide()
    else
        self.frame:Show()
        self:Refresh()
    end
end
