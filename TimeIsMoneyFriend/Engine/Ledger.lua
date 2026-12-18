-- Engine/Ledger.lua: every AH purchase and sale, read from auction house mail.
--
-- The game sends an invoice with each "Auction successful" and "Auction won"
-- mail. Opening your mailbox lets us read them (GetInboxInvoiceInfo), which
-- catches both item and commodity trades in one place.
--
-- ledger.entries[] = { t, kind = "buy"|"sell", itemID, name, qty,
--                      gross, fee, net, unit, house, char }
--   buy : gross = price paid, fee = 0, net = -gross
--   sell: gross = sale price, fee = AH cut, net = gross - fee
-- ledger.seen[key] = time, so re-reading the same mail never double counts.

local _, ns = ...
local U = ns.U

local L = {}
ns.Ledger = L

local MAIL_DAYS = 30
local SEEN_KEEP = 40 * 86400

local nameIndex      -- lazy name -> itemID map built from price data

local function findItemID(name)
    if not name then return nil end
    if C_Item and C_Item.GetItemInfoInstant then
        local id = C_Item.GetItemInfoInstant(name)
        if id then return id end
    elseif GetItemInfoInstant then
        local id = GetItemInfoInstant(name)
        if id then return id end
    end
    if not nameIndex then
        nameIndex = {}
        for _, house in pairs(ns.db.houses) do
            for id, r in pairs(house.prices) do
                if r.name then nameIndex[r.name] = id end
            end
        end
    end
    return nameIndex[name]
end

local function keyFor(kind, name, qty, amount, bucket)
    return string.format("%s|%s|%d|%d|%d", kind, name or "?", qty or 0, amount or 0, bucket)
end

local function alreadySeen(kind, name, qty, amount, bucket)
    local seen = ns.db.ledger.seen
    for b = bucket - 1, bucket + 1 do
        if seen[keyFor(kind, name, qty, amount, b)] then return true end
    end
    return false
end

function L:Add(entry)
    local entries = ns.db.ledger.entries
    entries[#entries + 1] = entry
    ns.Log:Info("Ledger", "%s %dx %s for %s", entry.kind, entry.qty, entry.name or "?", U.Money(entry.gross, true))
    -- Cheer only for fresh sales, so a first mailbox read isn't a chat flood.
    if entry.kind == "sell" and U.Now() - entry.t < 6 * 3600 then
        ns.Goblin:Print("sold", (entry.qty > 1 and (entry.qty .. "x ") or "") .. (entry.name or "?"), U.Money(entry.net))
    end
    ns:Fire("LEDGER_CHANGED", entry)
end

--- Read every AH invoice in the open mailbox.
function L:ScanInbox()
    if not GetInboxNumItems then return end
    local now = U.Now()
    local n = GetInboxNumItems()
    local added = 0
    for i = 1, n do
        local invoiceType, itemName, _, bid, buyout, _, consignment, _, _, _, count = GetInboxInvoiceInfo(i)
        if invoiceType == "seller" or invoiceType == "buyer" then
            local _, _, _, _, _, _, daysLeft = GetInboxHeaderInfo(i)
            daysLeft = daysLeft or MAIL_DAYS
            local sentAt = now - (MAIL_DAYS - daysLeft) * 86400
            local bucket = math.floor(sentAt / 600)
            local kind = invoiceType == "seller" and "sell" or "buy"
            local price = (bid and bid > 0) and bid or (buyout or 0)
            count = (count and count > 0) and count or 1

            if not alreadySeen(kind, itemName, count, price, bucket) then
                ns.db.ledger.seen[keyFor(kind, itemName, count, price, bucket)] = now
                local fee = kind == "sell" and (consignment or 0) or 0
                local entry = {
                    t = math.floor(sentAt),
                    kind = kind,
                    itemID = findItemID(itemName),
                    name = itemName,
                    qty = count,
                    gross = price,
                    fee = fee,
                    net = kind == "sell" and (price - fee) or -price,
                    unit = math.floor(price / count + 0.5),
                    house = ns.houseName,
                    char = ns.charName,
                }
                if not entry.itemID then
                    ns.Log:Debug("Ledger", "No item ID yet for '%s'; stats will group it by name", tostring(itemName))
                end
                self:Add(entry)
                added = added + 1
            end
        end
    end
    if added > 0 then
        ns.Log:Info("Ledger", "Recorded %d new AH mails", added)
    end
    self:PruneSeen(now)
end

function L:PruneSeen(now)
    local seen = ns.db.ledger.seen
    for k, t in pairs(seen) do
        if now - t > SEEN_KEEP then seen[k] = nil end
    end
end

--- Average price paid per unit for itemID over the last `days` days.
function L:CostBasis(itemID, days)
    local since = U.Now() - (days or 60) * 86400
    local qty, paid = 0, 0
    for _, e in ipairs(ns.db.ledger.entries) do
        if e.kind == "buy" and e.itemID == itemID and e.t >= since then
            qty = qty + e.qty
            paid = paid + e.gross
        end
    end
    if qty == 0 then return nil end
    return paid / qty, qty
end

function L:HasItem(itemID)
    for _, e in ipairs(ns.db.ledger.entries) do
        if e.itemID == itemID then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local pending = false
ns:On("MAIL_INBOX_UPDATE", "Ledger", function()
    if pending then return end
    pending = true
    C_Timer.After(0.5, function()
        pending = false
        ns:SafeCall("Ledger:ScanInbox", L.ScanInbox, L)
    end)
end)
