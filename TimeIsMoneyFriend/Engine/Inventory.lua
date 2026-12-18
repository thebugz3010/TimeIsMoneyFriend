-- Engine/Inventory.lua: what this character owns.
--
-- char.bags     = { [itemID] = count }   refreshed whenever bags change
-- char.bank     = { [itemID] = count }   refreshed only while the bank is open
-- char.bankAt   = server time of the last bank read
-- char.listed   = { [itemID] = { qty=, buyout= } } your auctions, read at the AH
-- char.money    = copper on hand

local _, ns = ...
local U = ns.U

local I = {}
ns.Inventory = I

local NUM_BAGS = NUM_BAG_SLOTS or 4

local function bagIDs()
    local ids = {}
    for b = 0, NUM_BAGS do ids[#ids + 1] = b end
    -- Reagent bag (modern clients)
    if Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag then
        ids[#ids + 1] = Enum.BagIndex.ReagentBag
    end
    return ids
end

--- Bank container IDs. Covers the classic layout (-1 and bags after the
--- backpack) and the newer bank-tab layout if Forever uses it.
local function bankIDs()
    local seen, ids = {}, {}
    local function add(id)
        if id and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    add(BANK_CONTAINER or -1)
    local first = NUM_BAGS + 1
    local count = NUM_BANKBAGSLOTS or 7
    for b = first, first + count - 1 do add(b) end
    if Enum and Enum.BagIndex then
        for name, id in pairs(Enum.BagIndex) do
            if type(name) == "string" and string.find(name, "Bank") and not string.find(name, "Account") then
                add(id)
            end
        end
    end
    return ids
end

local function readContainers(ids, skip)
    local counts = {}
    local GetNumSlots = C_Container and C_Container.GetContainerNumSlots
    local GetInfo = C_Container and C_Container.GetContainerItemInfo
    if not GetNumSlots then return counts end
    for _, bag in ipairs(ids) do
        if not (skip and skip[bag]) then
            local ok, slots = pcall(GetNumSlots, bag)
            if ok and slots and slots > 0 then
                for slot = 1, slots do
                    local info = GetInfo(bag, slot)
                    if info and info.itemID and not info.isBound then
                        counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1)
                    end
                end
            end
        end
    end
    return counts
end

function I:ScanBags()
    ns.char.bags = readContainers(bagIDs())
    ns.char.money = GetMoney and GetMoney() or 0
    ns.Log:Trace("Inventory", "Bags: %d item types", U.Count(ns.char.bags))
    ns:Fire("INVENTORY_CHANGED")
end

function I:ScanBank()
    local bagSet = {}
    for _, b in ipairs(bagIDs()) do bagSet[b] = true end
    ns.char.bank = readContainers(bankIDs(), bagSet)
    ns.char.bankAt = U.Now()
    ns.Log:Debug("Inventory", "Bank: %d item types", U.Count(ns.char.bank))
    ns:Fire("INVENTORY_CHANGED")
end

function I:ScanOwnedAuctions()
    if not (C_AuctionHouse and C_AuctionHouse.GetNumOwnedAuctions) then return end
    local listed = {}
    local n = C_AuctionHouse.GetNumOwnedAuctions() or 0
    for i = 1, n do
        local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
        -- status 0 = active, 1 = sold (waiting in mail)
        if a and a.itemKey and a.itemKey.itemID and a.status == 0 then
            local id = a.itemKey.itemID
            local e = listed[id] or { qty = 0, buyout = a.buyoutAmount }
            e.qty = e.qty + (a.quantity or 1)
            listed[id] = e
        end
    end
    ns.char.listed = listed
    ns.char.listedAt = U.Now()
    ns.Log:Debug("Inventory", "Listed auctions: %d", n)
    ns:Fire("INVENTORY_CHANGED")
end

--- Total units of itemID this character owns: bags + bank (+ listed if asked).
function I:Owned(itemID, includeListed)
    local c = ns.char
    local n = (c.bags and c.bags[itemID] or 0) + (c.bank and c.bank[itemID] or 0)
    if includeListed and c.listed and c.listed[itemID] then n = n + c.listed[itemID].qty end
    return n
end

--- { [itemID] = { bags=, bank=, listed= } } for everything owned.
function I:All()
    local out = {}
    local function add(src, field)
        if not src then return end
        for id, n in pairs(src) do
            out[id] = out[id] or { bags = 0, bank = 0, listed = 0 }
            out[id][field] = out[id][field] + (type(n) == "table" and n.qty or n)
        end
    end
    add(ns.char.bags, "bags")
    add(ns.char.bank, "bank")
    add(ns.char.listed, "listed")
    return out
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local pendingBags = false
ns:On("BAG_UPDATE_DELAYED", "Inventory", function()
    if pendingBags then return end
    pendingBags = true
    C_Timer.After(0.5, function()
        pendingBags = false
        ns:SafeCall("Inventory:ScanBags", I.ScanBags, I)
    end)
end)

ns:On("PLAYER_MONEY", "Inventory", function()
    ns.char.money = GetMoney()
end)

ns:On("BANKFRAME_OPENED", "Inventory", function()
    I.bankOpen = true
    C_Timer.After(0.3, function() ns:SafeCall("Inventory:ScanBank", I.ScanBank, I) end)
end)

ns:On("BANKFRAME_CLOSED", "Inventory", function()
    I.bankOpen = false
end)

ns:On("PLAYERBANKSLOTS_CHANGED", "Inventory", function()
    if I.bankOpen then ns:SafeCall("Inventory:ScanBank", I.ScanBank, I) end
end)

ns:On("OWNED_AUCTIONS_UPDATED", "Inventory", function()
    I:ScanOwnedAuctions()
end)

ns:Listen("AH_OPEN", "Inventory", function()
    if C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then
        C_AuctionHouse.QueryOwnedAuctions({})
    end
end)
