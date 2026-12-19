-- Core/Database.lua: saved variables, defaults and the current auction house.
--
-- TimeIsMoneyFriendDB layout (also what tools/export_csv.py reads):
--   schema            number, bumped when the layout changes
--   settings          user options and thresholds
--   fullScan          timestamps of full scan requests and answers (any add-on)
--   houses[house]     per auction house ("Alliance", "Horde", "Neutral")
--       prices[itemID]  see Engine/PriceDB.lua
--       scans[]         { t, day, hour, wday, auctions, items, seconds }
--   characters[name]  bags, bank, listed auctions, money
--   ledger            { entries = {}, seen = {} } see Engine/Ledger.lua
--   opportunities[]   what the rules suggested, for later analysis
--   log[]             logger ring buffer

local _, ns = ...

local DB = {}
ns.Database = DB

local SCHEMA = 1

DB.defaults = {
    logLevel = 4,          -- DEBUG kept in the buffer
    chatLevel = 2,         -- WARN and worse printed to chat
    minimap = true,
    sound = true,

    -- Market model
    historyDays = 30,          -- days of daily stats kept per item
    marketCheapestShare = 0.15, -- market price = average of the cheapest 15% of units
    ahCut = 0.05,              -- 5% house cut (Blackwater is 15%)
    neutralCut = 0.15,

    -- Shopping list filters
    minProfit = 2000,          -- 20s minimum expected profit per line
    maxSpendPerLine = 5000000, -- 500g cap per shopping line
    minDailySales = 3,         -- estimated units sold per day to call an item "fast"
    ignored = {},              -- [itemID] = name: never suggested (right-click a row)
    minSellValue = 5000,       -- Selling tab hides stacks worth less than 50s on the AH
    sellShowAll = false,       -- ...unless "Show everything" is on

    -- Rules
    dealDiscount = 0.20,       -- 20% under the 7-day price
    profitAlertMargin = 0.15,  -- sell owned items 15% above cost after cut
    alertInChat = true,
    dmfLeadDays = 10,          -- start buying Darkmoon turn-ins 10 days ahead
    timeOfDayMinSpread = 0.15, -- low hour vs high hour gap needed
    timeOfDayMinDays = 5,      -- days of hourly data needed before trusting it

    -- Window
    window = { point = "CENTER", x = 0, y = 0 },
}

local function copyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            copyDefaults(target[k], v)
        elseif target[k] == nil then
            target[k] = v
        end
    end
end

function DB:Init()
    TimeIsMoneyFriendDB = TimeIsMoneyFriendDB or {}
    local db = TimeIsMoneyFriendDB
    ns.db = db

    db.schema = db.schema or SCHEMA
    db.settings = db.settings or {}
    copyDefaults(db.settings, DB.defaults)
    db.houses = db.houses or {}
    db.characters = db.characters or {}
    db.ledger = db.ledger or {}
    db.ledger.entries = db.ledger.entries or {}
    db.ledger.seen = db.ledger.seen or {}
    db.opportunities = db.opportunities or {}
    db.log = db.log or {}
    db.lastReplicateAt = nil   -- replaced by db.fullScan in 0.2.0
    db.fullScan = db.fullScan or { lastAnswerAt = 0, lastRequestAt = 0, lastOwnRequestAt = 0, ownFailedAt = 0 }

    ns.Log:Attach()
    self:Migrate()

    ns.charName = UnitName("player") or "Unknown"
    db.characters[ns.charName] = db.characters[ns.charName] or {}
    ns.char = db.characters[ns.charName]
    ns.char.faction = UnitFactionGroup("player")

    self:SetHouse(ns.char.faction or "Alliance")
    ns.Log:Info("Database", "Loaded. Character %s, house %s, schema %d", ns.charName, ns.houseName, db.schema)
end

function DB:Migrate()
    local db = ns.db
    if db.schema < SCHEMA then
        -- Future layout changes go here, one step per schema number.
        db.schema = SCHEMA
    end
end

--- Select which auction house's data we read and write.
function DB:SetHouse(name)
    local db = ns.db
    db.houses[name] = db.houses[name] or {}
    local h = db.houses[name]
    h.prices = h.prices or {}
    h.scans = h.scans or {}
    ns.house = h
    ns.houseName = name
end

--- Neutral houses (Booty Bay, Gadgetzan, Everlook) by zone map ID. The IDs
--- are logged on every AH visit so we can correct this list if Forever
--- uses different maps.
DB.neutralMaps = {
    [1446] = true, -- Tanaris (Gadgetzan)
    [1434] = true, -- Stranglethorn Vale (Booty Bay)
    [1452] = true, -- Winterspring (Everlook)
    [210] = true,  -- Cape of Stranglethorn (modern map ID)
    [71] = true,   -- Tanaris (modern map ID)
    [83] = true,   -- Winterspring (modern map ID)
}

function DB:DetectHouse()
    local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local zone = GetZoneText and GetZoneText() or "?"
    local house = ns.char.faction or "Alliance"
    if mapID and self.neutralMaps[mapID] then house = "Neutral" end
    ns.Log:Debug("Database", "Auction house opened in %s (map %s): using %s house data", zone, tostring(mapID), house)
    if house ~= ns.houseName then self:SetHouse(house) end
    return house
end

function DB:Cut()
    if ns.houseName == "Neutral" then return ns.db.settings.neutralCut end
    return ns.db.settings.ahCut
end
