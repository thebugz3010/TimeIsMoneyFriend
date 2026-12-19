-- Core/Goblin.lua: Gizmo Coinsprocket's voice. All the jokes live here so
-- the rest of the code stays readable, and so you can add your own.

local _, ns = ...

local G = {}
ns.Goblin = G

G.name = "Gizmo Coinsprocket"

G.lines = {
    welcome = {
        "Time is money, friend! Type /tmf and let's get rich.",
        "Gizmo Coinsprocket, certified accountant, at your service. Fees apply.",
        "Another day, another chance to sell sand to a Tauren.",
    },
    scanStart = {
        "Shaking down the Auction House...",
        "Counting every copper in the building. Don't touch anything.",
        "Sending the kobolds to read every price tag...",
    },
    scanDone = {
        "Done! %d auctions, %d items. Gizmo smells profit.",
        "Scan complete: %d auctions, %d items. Somebody's underpricing, heh heh.",
        "%d auctions across %d items. Time to make the gnomes jealous.",
    },
    scanCooldown = {
        "Easy, friend! The Auction House lets us peek once every 15 minutes. %s to go.",
        "The auctioneer is still glaring at us. Try again in %s.",
    },
    scanBusy = {
        "Hold your wolves, friend! Gizmo is already counting.",
    },
    scanOther = {
        "Another add-on just asked for a full scan. Gizmo will read its answer when it lands.",
    },
    scanNoAnswer = {
        "The auctioneer ignored us. Another add-on may have scanned in the last 15 minutes. Try 'Quick peek' meanwhile!",
        "No answer from the Auction House. Somebody used the account's full scan already. 'Quick peek' works any time.",
    },
    quickStart = {
        "Quick peek: flipping through the catalogue...",
    },
    quickDone = {
        "Quick peek done: %d listings across %d items.",
    },
    notAtAH = {
        "Gizmo can't scan from here. Go talk to an auctioneer first!",
        "No auctioneer, no scan. Even goblins have rules. Some.",
    },
    noData = {
        "No prices yet. Hit 'Shake down the AH' at an auction house.",
    },
    emptyShopping = {
        "Nothing worth buying right now. Gizmo's wallet stays shut.",
    },
    emptySelling = {
        "Nothing to sell at a good price. Hold, friend. Patience is profit.",
    },
    profitAlert = {
        "Psst! Your %s could fetch %s right now. That's %s profit!",
        "Ka-ching! %s is selling high: %s each, about %s profit.",
    },
    ignored = {
        "%s is dead to Gizmo. Right-click it again to forgive.",
    },
    unignored = {
        "Fine, %s is back on the books.",
    },
    sold = {
        "Sold %s for %s! Gizmo approves.",
    },
    bought = {
        "Bought %s for %s. Now make it worth more, friend.",
    },
}

function G:Say(key, ...)
    local list = self.lines[key]
    if not list then return tostring(key) end
    local line = list[math.random(#list)]
    if select("#", ...) > 0 then
        local ok, text = pcall(string.format, line, ...)
        if ok then return text end
    end
    return line
end

--- Print a goblin line to chat (always shown, independent of log level).
function G:Print(key, ...)
    local text = self:Say(key, ...)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Gizmo:|r " .. text)
    end
    return text
end
