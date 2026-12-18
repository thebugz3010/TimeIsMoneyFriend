-- UI/Widgets.lua: buttons and a simple scrolling table without depending on
-- Blizzard scroll templates (they change between client versions).

local _, ns = ...
local T = ns.Theme

local W = {}
ns.Widgets = W

function W.Button(parent, text, width, height, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 120, height or 22)
    b:SetText(text)
    b:SetScript("OnClick", function(self, ...)
        ns:SafeCall("Button " .. tostring(text), onClick, self, ...)
    end)
    return b
end

function W.Text(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

---------------------------------------------------------------------------
-- Table
-- columns = { { title = "Item", width = 200, justify = "LEFT", icon = true }, ... }
-- list:SetRows(data, render) where render(row, item) returns the column
-- texts (and optional icon texture as first return of `icon` columns).
---------------------------------------------------------------------------

local ROW_H = 20

function W.Table(parent, columns, opts)
    opts = opts or {}
    local t = CreateFrame("Frame", nil, parent)
    t.columns = columns
    t.offset = 0
    t.data = {}
    t.rows = {}

    -- Header
    local x = 4
    t.headers = {}
    for i, col in ipairs(columns) do
        local h = W.Text(t, "GameFontNormalSmall", col.justify)
        h:SetPoint("TOPLEFT", x, -2)
        h:SetWidth(col.width)
        h:SetText(col.title)
        t.headers[i] = h
        x = x + col.width + 6
    end

    local line = t:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(T.colors.gold[1], T.colors.gold[2], T.colors.gold[3], 0.4)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 2, -16)
    line:SetPoint("TOPRIGHT", -2, -16)

    t.footer = W.Text(t, "GameFontDisableSmall", "RIGHT")
    t.footer:SetPoint("BOTTOMRIGHT", -4, 2)

    t.empty = W.Text(t, "GameFontNormal", "CENTER")
    t.empty:SetPoint("CENTER")
    t.empty:SetWordWrap(true)
    t.empty:SetWidth(500)

    function t:NumVisible()
        local h = self:GetHeight() - 36
        return math.max(1, math.floor(h / ROW_H))
    end

    function t:EnsureRows()
        local need = self:NumVisible()
        for i = #self.rows + 1, need do
            local r = CreateFrame("Button", nil, self)
            r:SetHeight(ROW_H)
            r:SetPoint("TOPLEFT", 2, -18 - (i - 1) * ROW_H)
            r:SetPoint("RIGHT", self, "RIGHT", -2, 0)
            r.bg = r:CreateTexture(nil, "BACKGROUND")
            r.bg:SetAllPoints()
            r.cells = {}
            local cx = 2
            for c, col in ipairs(self.columns) do
                local fs = W.Text(r, "GameFontHighlightSmall", col.justify)
                local offset = 0
                if col.icon then
                    r.icon = r:CreateTexture(nil, "ARTWORK")
                    r.icon:SetSize(16, 16)
                    r.icon:SetPoint("LEFT", cx, 0)
                    offset = 20
                end
                fs:SetPoint("LEFT", cx + offset, 0)
                fs:SetWidth(col.width - offset)
                r.cells[c] = fs
                cx = cx + col.width + 6
            end
            r:SetScript("OnEnter", function(row)
                local hc = T.colors.rowHover
                row.bg:SetColorTexture(hc[1], hc[2], hc[3], hc[4])
                if row.item and opts.tooltip then
                    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
                    ns:SafeCall("Table tooltip", opts.tooltip, GameTooltip, row.item)
                    GameTooltip:Show()
                end
            end)
            r:SetScript("OnLeave", function(row)
                row:UpdateBg()
                GameTooltip:Hide()
            end)
            r:SetScript("OnClick", function(row, button)
                if row.item and opts.onClick then
                    ns:SafeCall("Table click", opts.onClick, row.item, button)
                end
            end)
            r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            function r:UpdateBg()
                local c = (self.hot and T.colors.hot) or (self.alt and T.colors.row) or nil
                if c then self.bg:SetColorTexture(c[1], c[2], c[3], c[4]) else self.bg:SetColorTexture(0, 0, 0, 0) end
            end
            self.rows[i] = r
        end
    end

    function t:SetRows(data, render, emptyText)
        self.data = data or {}
        self.render = render
        self.emptyText = emptyText
        local maxOffset = math.max(0, #self.data - self:NumVisible())
        if self.offset > maxOffset then self.offset = maxOffset end
        self:Refresh()
    end

    function t:Refresh()
        self:EnsureRows()
        local visible = self:NumVisible()
        for i, r in ipairs(self.rows) do
            local item = (i <= visible) and self.data[self.offset + i] or nil
            r.item = item
            if item and self.render then
                local texts, icon, hot = self.render(item)
                for c, fs in ipairs(r.cells) do fs:SetText(texts[c] or "") end
                if r.icon then
                    r.icon:SetTexture(icon)
                    r.icon:SetShown(icon ~= nil)
                end
                r.hot = hot
                r.alt = ((self.offset + i) % 2 == 0)
                r:UpdateBg()
                r:Show()
            else
                r:Hide()
            end
        end
        local n = #self.data
        if n == 0 then
            self.empty:SetText(self.emptyText or "")
            self.empty:Show()
            self.footer:SetText("")
        else
            self.empty:Hide()
            local last = math.min(n, self.offset + visible)
            self.footer:SetText(string.format("%d-%d of %d  (mouse wheel to scroll)", self.offset + 1, last, n))
        end
    end

    t:EnableMouseWheel(true)
    t:SetScript("OnMouseWheel", function(self, delta)
        local maxOffset = math.max(0, #self.data - self:NumVisible())
        local step = IsShiftKeyDown() and self:NumVisible() or 3
        self.offset = math.max(0, math.min(maxOffset, self.offset - delta * step))
        self:Refresh()
    end)
    t:SetScript("OnSizeChanged", function(self) self:Refresh() end)

    return t
end
