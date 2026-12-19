-- Data/Items.lua: curated item lists the opportunity rules use.
-- Item IDs are the original 1.x IDs. If Forever changed one, the logger
-- warns "unknown item" when the rule runs, and you can fix it here.

local _, ns = ...

local Items = {}
ns.Items = Items

-- Darkmoon Faire ticket turn-ins. qty = items per turn-in.
-- Source: Warcraft Tavern Forever Darkmoon Faire guide.
Items.darkmoon = {
    -- Blacksmithing (Kerri Hicks)
    { id = 3240,  qty = 10, note = "Coarse Weightstone" },
    { id = 3486,  qty = 7,  note = "Heavy Grinding Stone" },
    { id = 3835,  qty = 3,  note = "Green Iron Bracers" },
    { id = 7945,  qty = 3,  note = "Big Black Mace" },
    { id = 12644, qty = 8,  note = "Dense Grinding Stone" },
    -- Engineering (Rinling)
    { id = 4363,  qty = 3,  note = "Copper Modulator" },
    { id = 4375,  qty = 7,  note = "Whirring Bronze Gizmo" },
    { id = 9313,  qty = 36, note = "Green Firework" },
    { id = 11590, qty = 6,  note = "Mechanical Repair Kit" },
    { id = 15994, qty = 6,  note = "Thorium Widget" },
    -- Leatherworking (Chronos)
    { id = 2309,  qty = 3,  note = "Embossed Leather Boots" },
    { id = 2314,  qty = 3,  note = "Toughened Leather Armor" },
    { id = 5739,  qty = 3,  note = "Barbaric Harness" },
    { id = 8185,  qty = 1,  note = "Turtle Scale Leggings" },
    { id = 15564, qty = 8,  note = "Rugged Armor Kit" },
}

-- Raid consumables, bought again every raid week.
Items.raid = {
    -- Flasks
    { id = 13510, note = "Flask of the Titans" },
    { id = 13511, note = "Flask of Distilled Wisdom" },
    { id = 13512, note = "Flask of Supreme Power" },
    { id = 13513, note = "Flask of Chromatic Resistance" },
    -- Potions
    { id = 13446, note = "Major Healing Potion" },
    { id = 13444, note = "Major Mana Potion" },
    { id = 18253, note = "Major Rejuvenation Potion" },
    { id = 5634,  note = "Free Action Potion" },
    { id = 3387,  note = "Limited Invulnerability Potion" },
    { id = 13455, note = "Greater Stoneshield Potion" },
    { id = 13457, note = "Greater Fire Protection Potion" },
    { id = 13456, note = "Greater Frost Protection Potion" },
    { id = 13458, note = "Greater Nature Protection Potion" },
    { id = 13459, note = "Greater Shadow Protection Potion" },
    { id = 13461, note = "Greater Arcane Protection Potion" },
    { id = 20007, note = "Mageblood Potion" },
    -- Elixirs
    { id = 13452, note = "Elixir of the Mongoose" },
    { id = 9206,  note = "Elixir of Giants" },
    { id = 13454, note = "Greater Arcane Elixir" },
    { id = 13445, note = "Elixir of Superior Defense" },
    { id = 3825,  note = "Elixir of Fortitude" },
    -- Food and other buffs
    { id = 21023, note = "Dirge's Kickin' Chimaerok Chops" },
    { id = 20452, note = "Smoked Desert Dumplings" },
    { id = 18254, note = "Runn Tum Tuber Surprise" },
    { id = 13928, note = "Grilled Squid" },
    { id = 13931, note = "Nightfin Soup" },
    { id = 12451, note = "Juju Power" },
    { id = 12460, note = "Juju Might" },
    { id = 12820, note = "Winterfall Firewater" },
    -- Weapon buffs, runes, bandages
    { id = 12404, note = "Dense Sharpening Stone" },
    { id = 12643, note = "Dense Weightstone" },
    { id = 18262, note = "Elemental Sharpening Stone" },
    { id = 20749, note = "Brilliant Wizard Oil" },
    { id = 20748, note = "Brilliant Mana Oil" },
    { id = 12662, note = "Demonic Rune" },
    { id = 20520, note = "Dark Rune" },
    { id = 14530, note = "Heavy Runecloth Bandage" },
}

-- Items a merchant won't buy even though they have a vendor price in the
-- item data. The vendor-flip rule skips them. Add more as you find them.
Items.noVendor = {
    [5530] = "Blinding Powder",
}

-- Fast lookups: Items.isRaid[itemID], Items.isDarkmoon[itemID]
Items.isRaid, Items.isDarkmoon = {}, {}
for _, e in ipairs(Items.raid) do Items.isRaid[e.id] = e end
for _, e in ipairs(Items.darkmoon) do Items.isDarkmoon[e.id] = e end
