-- tests/wow_stubs.lua: just enough of the WoW API to run the add-on outside
-- the game. Frames are permissive mocks; the auction house, bags and mail
-- are driven by the test script through the FAKE table.

FAKE = {
    now = 1797580800,          -- 2026-12-18 08:00 UTC
    timers = {},
    events = {},               -- registered events
    eventFrames = {},
    replicate = {},            -- rows: { itemID=, count=, buyout=, name=, loadAfter= }
    browse = {},               -- quick peek results: { itemKey = { itemID = }, minPrice=, totalQuantity= }
    bags = {},                 -- [bag] = { [slot] = { itemID=, stackCount= } }
    mail = {},                 -- { invoiceType, itemName, bid, consignment, count, daysLeft }
    chat = {},
    itemInfo = {},             -- [itemID] = { name, sellPrice }
}

unpack = unpack or table.unpack
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
tinsert = table.insert
strsplit = function(sep, s) local out = {} for p in string.gmatch(s, "[^" .. sep .. "]+") do out[#out + 1] = p end return unpack(out) end
date = function(fmt, t) return os.date(fmt, t or FAKE.now) end
time = function(t) if t then return os.time(t) end return FAKE.now end
debugstack = function() return "(stack)" end
debugprofilestop = function() return os.clock() * 1000 end
GetServerTime = function() return FAKE.now end
GetMoney = function() return 1234567 end
UnitName = function() return "Testgob" end
UnitFactionGroup = function() return "Alliance" end
GetZoneText = function() return "Stormwind City" end
IsShiftKeyDown = function() return false end
ReloadUI = function() FAKE.reloaded = true end
PlaySound = function() end
SOUNDKIT = { AUCTION_WINDOW_OPEN = 1 }
YES, NO = "Yes", "No"
NUM_BAG_SLOTS, NUM_BANKBAGSLOTS, BANK_CONTAINER = 4, 7, -1
StaticPopupDialogs = {}
StaticPopup_Show = function() end
SlashCmdList = {}
UISpecialFrames = {}
BackdropTemplateMixin = {}
Mixin = function(o, m) for k, v in pairs(m) do o[k] = v end return o end
print = function(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end FAKE.chat[#FAKE.chat + 1] = table.concat(t, " ") end
BreakUpLargeNumbers = function(n) return tostring(n) end

DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) FAKE.chat[#FAKE.chat + 1] = msg end }

C_AddOns = { GetAddOnMetadata = function() return "0.1.0-test" end }

-- Timers run on a fake clock (FAKE.gt, seconds). FAKE.advance(sec) runs
-- every timer due within that time, in order, moving FAKE.now along too.
FAKE.gt = 0
C_Timer = { After = function(sec, fn) FAKE.timers[#FAKE.timers + 1] = { due = FAKE.gt + (sec or 0), fn = fn } end }
GetTime = function() return FAKE.gt end
function FAKE.advance(sec)
    local target = FAKE.gt + (sec or 0)
    local guard = 0
    while true do
        local bestI, best
        for i, t in ipairs(FAKE.timers) do
            if t.due <= target and (not best or t.due < best.due) then bestI, best = i, t end
        end
        if not best then break end
        table.remove(FAKE.timers, bestI)
        if best.due > FAKE.gt then
            FAKE.now = FAKE.now + math.floor(best.due - FAKE.gt)
            FAKE.gt = best.due
        end
        best.fn()
        guard = guard + 1
        if guard > 200000 then error("timer loop") end
    end
    if target > FAKE.gt then
        FAKE.now = FAKE.now + math.floor(target - FAKE.gt)
        FAKE.gt = target
    end
end
function FAKE.runTimers() FAKE.advance(0) end

hooksecurefunc = function(tbl, name, hook)
    local orig = tbl[name]
    tbl[name] = function(...) local r = { orig(...) } hook(...) return unpack(r) end
end

C_DateAndTime = {
    GetCurrentCalendarTime = function()
        local t = os.date("!*t", FAKE.now + 3600) -- CET server
        return { year = t.year, month = t.month, monthDay = t.day, hour = t.hour, minute = t.min, weekday = t.wday }
    end,
    GetSecondsUntilWeeklyReset = function() return 3 * 86400 end,
}

C_Item = {
    GetItemInfo = function(id)
        local i = FAKE.itemInfo[id]
        if not i then return nil end
        return i.name, "|cffffffff|Hitem:" .. id .. "|h[" .. i.name .. "]|h|r", 1, nil, nil, nil, nil, nil, nil, nil, i.sellPrice
    end,
    GetItemInfoInstant = function(name)
        for id, i in pairs(FAKE.itemInfo) do if i.name == name then return id end end
        return nil
    end,
    GetItemIconByID = function() return 134400 end,
    RequestLoadItemDataByID = function() end,
}

C_Map = { GetBestMapForUnit = function() return 1453 end }

C_AuctionHouse = {
    ReplicateItems = function() FAKE.replicateRequested = true end,
    GetNumReplicateItems = function() return #FAKE.replicate end,
    GetReplicateItemInfo = function(i)
        local r = FAKE.replicate[i + 1]
        if r.loadAfter and r.loadAfter > 0 then
            r.loadAfter = r.loadAfter - 1
            return nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, false
        end
        return r.name, 1, r.count, 1, true, 1, nil, 0, 0, r.buyout, 0, nil, nil, nil, nil, 0, r.itemID, true
    end,
    SendBrowseQuery = function(q) FAKE.browseQuery = q FAKE.browsePage = 0 end,
    GetBrowseResults = function()
        local out = {}
        for i = 1, math.min(#FAKE.browse, (FAKE.browsePage or 0) * 2) do out[i] = FAKE.browse[i] end
        return out
    end,
    HasFullBrowseResults = function() return (FAKE.browsePage or 0) * 2 >= #FAKE.browse end,
    RequestMoreBrowseResults = function() FAKE.moreRequested = true end,
    IsThrottledMessageSystemReady = function() return true end,
    QueryOwnedAuctions = function() end,
    GetNumOwnedAuctions = function() return 0 end,
}

C_Container = {
    GetContainerNumSlots = function(bag) local b = FAKE.bags[bag] return b and #b or 0 end,
    GetContainerItemInfo = function(bag, slot) local b = FAKE.bags[bag] return b and b[slot] end,
}

GetInboxNumItems = function() return #FAKE.mail end
GetInboxHeaderInfo = function(i) local m = FAKE.mail[i] return nil, nil, "Auction House", "subject", 0, 0, m.daysLeft end
GetInboxInvoiceInfo = function(i)
    local m = FAKE.mail[i]
    return m.invoiceType, m.itemName, nil, m.bid, m.bid, 0, m.consignment or 0, 0, 0, 0, m.count
end

---------------------------------------------------------------------------
-- Permissive frame mock
---------------------------------------------------------------------------

local function newObject(kind)
    local o = { __kind = kind, __shown = true, __scripts = {}, __text = "" }
    return setmetatable(o, {
        __index = function(t, k)
            return function(self, ...)
                return nil
            end
        end,
    })
end

local frameMethods = {}
function frameMethods.RegisterEvent(self, ev) FAKE.events[ev] = FAKE.events[ev] or {} FAKE.events[ev][self] = true end
function frameMethods.UnregisterEvent(self, ev) if FAKE.events[ev] then FAKE.events[ev][self] = nil end end
function frameMethods.SetScript(self, name, fn) self.__scripts[name] = fn end
function frameMethods.GetScript(self, name) return self.__scripts[name] end
function frameMethods.Show(self) self.__shown = true end
function frameMethods.Hide(self) self.__shown = false end
function frameMethods.SetShown(self, v) self.__shown = v and true or false end
function frameMethods.IsShown(self) return self.__shown end
function frameMethods.GetHeight() return 400 end
function frameMethods.GetWidth() return 800 end
function frameMethods.GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
function frameMethods.SetText(self, t) self.__text = t end
function frameMethods.GetText(self) return self.__text end
function frameMethods.GetVerticalScrollRange() return 0 end
function frameMethods.CreateFontString(self) return makeFrame("FontString") end
function frameMethods.CreateTexture(self) return makeFrame("Texture") end

function makeFrame(kind)
    local o = newObject(kind)
    for k, fn in pairs(frameMethods) do o[k] = fn end
    return o
end

CreateFrame = function(kind, name)
    local f = makeFrame(kind)
    if name then _G[name] = f end
    return f
end

GameTooltip = makeFrame("GameTooltip")
UIParent = makeFrame("Frame")

function FAKE.fire(event, ...)
    local list = FAKE.events[event]
    if not list then return end
    for frame in pairs(list) do
        local fn = frame.__scripts.OnEvent
        if fn then fn(frame, event, ...) end
    end
end
