-- Core/Util.lua: small helpers for money, time, items and tables.

local _, ns = ...

local U = {}
ns.U = U

local GOLD_ICON   = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

--- Format copper as "12g 34s 56c" (plain=true) or with coin icons.
function U.Money(copper, plain)
    if not copper then return "-" end
    local negative = copper < 0
    copper = math.floor(math.abs(copper) + 0.5)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if plain then
        if g > 0 then parts[#parts + 1] = g .. "g" end
        if s > 0 or g > 0 then parts[#parts + 1] = s .. "s" end
        parts[#parts + 1] = c .. "c"
    else
        if g > 0 then parts[#parts + 1] = (BreakUpLargeNumbers and BreakUpLargeNumbers(g) or g) .. GOLD_ICON end
        if s > 0 or g > 0 then parts[#parts + 1] = s .. SILVER_ICON end
        if g < 100 then parts[#parts + 1] = c .. COPPER_ICON end
    end
    return (negative and "-" or "") .. table.concat(parts, " ")
end

--- Colored money: green when positive, red when negative.
function U.MoneyDelta(copper)
    if not copper then return "-" end
    local color = copper >= 0 and "40ff40" or "ff5050"
    return "|cff" .. color .. U.Money(copper) .. "|r"
end

---------------------------------------------------------------------------
-- Time. GetServerTime() is a UTC epoch. For "what hour / weekday is it on
-- the server" we use the calendar time, which follows the realm's clock.
---------------------------------------------------------------------------

function U.Now()
    return GetServerTime and GetServerTime() or time()
end

--- Returns { year, month, day, hour, minute, weekday (1 = Sunday) } in server time.
function U.ServerClock()
    if C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime then
        local t = C_DateAndTime.GetCurrentCalendarTime()
        if t then
            return {
                year = t.year, month = t.month, day = t.monthDay,
                hour = t.hour, minute = t.minute, weekday = t.weekday,
            }
        end
    end
    local t = date("*t")
    return { year = t.year, month = t.month, day = t.day, hour = t.hour, minute = t.min, weekday = t.wday }
end

--- Day key like 20261218, readable in CSV exports and sortable.
function U.DayKey(clock)
    clock = clock or U.ServerClock()
    return clock.year * 10000 + clock.month * 100 + clock.day
end

--- Days between two day keys (b - a), using noon UTC to dodge DST.
function U.DayKeyToEpoch(key)
    local y = math.floor(key / 10000)
    local m = math.floor((key % 10000) / 100)
    local d = key % 100
    return time({ year = y, month = m, day = d, hour = 12 })
end

function U.DaysBetween(a, b)
    return math.floor((U.DayKeyToEpoch(b) - U.DayKeyToEpoch(a)) / 86400 + 0.5)
end

function U.AddDays(key, days)
    local t = date("*t", U.DayKeyToEpoch(key) + days * 86400)
    return t.year * 10000 + t.month * 100 + t.day
end

--- Weekday (1 = Sunday) of a day key.
function U.Weekday(key)
    return date("*t", U.DayKeyToEpoch(key)).wday
end

function U.Duration(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    if seconds >= 86400 then
        return string.format("%dd %dh", seconds / 86400, (seconds % 86400) / 3600)
    elseif seconds >= 3600 then
        return string.format("%dh %dm", seconds / 3600, (seconds % 3600) / 60)
    elseif seconds >= 60 then
        return string.format("%dm %ds", seconds / 60, seconds % 60)
    end
    return seconds .. "s"
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

--- Name, link, quality, vendor sell price. Any can be nil until cached.
function U.ItemInfo(itemID)
    if not itemID or not GetItemInfo then return nil end
    local name, link, quality, _, _, _, _, _, _, _, sellPrice = GetItemInfo(itemID)
    return name, link, quality, sellPrice
end

function U.ItemName(itemID)
    local name = U.ItemInfo(itemID)
    if name then return name end
    local p = ns.house and ns.house.prices[itemID]
    if p and p.name then return p.name end
    if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    return "item:" .. tostring(itemID)
end

function U.ItemLink(itemID)
    local _, link = U.ItemInfo(itemID)
    return link or U.ItemName(itemID)
end

function U.ItemIcon(itemID)
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(itemID)
    end
    return GetItemIcon and GetItemIcon(itemID) or 134400 -- question mark
end

function U.ItemIDFromLink(link)
    if not link then return nil end
    return tonumber(string.match(link, "item:(%d+)"))
end

---------------------------------------------------------------------------
-- Tables and numbers
---------------------------------------------------------------------------

function U.Count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function U.Median(list)
    local n = #list
    if n == 0 then return nil end
    local copy = {}
    for i = 1, n do copy[i] = list[i] end
    table.sort(copy)
    if n % 2 == 1 then return copy[(n + 1) / 2] end
    return (copy[n / 2] + copy[n / 2 + 1]) / 2
end

function U.Round(x)
    return math.floor(x + 0.5)
end

function U.Clamp(x, lo, hi)
    if x < lo then return lo elseif x > hi then return hi end
    return x
end

--- Sort a list by a key function, highest first.
function U.SortDesc(list, keyFn)
    table.sort(list, function(a, b) return keyFn(a) > keyFn(b) end)
    return list
end
