-- UI/Theme.lua: colors, fonts and textures for the goblin look.

local _, ns = ...

local T = {}
ns.Theme = T

T.colors = {
    gold     = { 1.00, 0.82, 0.00 },
    rust     = { 0.55, 0.27, 0.07 },
    green    = { 0.25, 1.00, 0.25 },
    red      = { 1.00, 0.31, 0.31 },
    grey     = { 0.60, 0.60, 0.60 },
    white    = { 1.00, 1.00, 1.00 },
    bg       = { 0.07, 0.05, 0.03, 0.95 },
    row      = { 1.00, 0.82, 0.00, 0.05 },
    rowHover = { 1.00, 0.82, 0.00, 0.18 },
    hot      = { 0.25, 1.00, 0.25, 0.10 },
    tab      = { 0.20, 0.12, 0.05, 1.00 },
    tabOn    = { 0.55, 0.35, 0.08, 1.00 },
}

T.backdrop = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = false, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

T.icon = "Interface\\Icons\\INV_Misc_Coin_02"
T.scanIcon = "Interface\\Icons\\INV_Misc_Spyglass_03"

function T.Hex(name)
    local c = T.colors[name] or T.colors.white
    return string.format("ff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255)
end

function T.Color(text, name)
    return "|c" .. T.Hex(name) .. tostring(text) .. "|r"
end

function T.ApplyBackdrop(frame, bgColor)
    if not frame.SetBackdrop then Mixin(frame, BackdropTemplateMixin) end
    frame:SetBackdrop(T.backdrop)
    local c = bgColor or T.colors.bg
    frame:SetBackdropColor(c[1], c[2], c[3], c[4] or 1)
    local g = T.colors.gold
    frame:SetBackdropBorderColor(g[1], g[2], g[3], 0.8)
end
