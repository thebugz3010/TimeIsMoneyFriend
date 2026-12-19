-- Core/Main.lua: start-up and slash commands. Loaded last.
--
-- /tmf            open or close the window (also /goblin)
-- /tmf scan       full scan of the auction house (must be at an auctioneer)
-- /tmf quick      quick peek (browse scan, no 15-minute limit)
-- /tmf log        open the log window
-- /tmf loglevel N set what the log keeps: error, warn, info, debug, trace
-- /tmf chatlevel N set what the log prints to chat
-- /tmf save       reload the UI so data is written to disk for export
-- /tmf reset      wipe price history for the current house (asks first)
-- /tmf ignore     list ignored items; /tmf ignore <itemID|link> toggles; /tmf ignore clear
-- /tmf status     print a short status line

local ADDON_NAME, ns = ...
local U = ns.U

local Main = {}
ns.Main = Main

function Main:SaveToDisk()
    ns.Log:Info("Main", "Reloading UI to write saved data to disk")
    ReloadUI()
end

local function status()
    local scans = ns.house.scans
    local last = scans[#scans]
    ns.Goblin:Print("welcome")
    print(string.format("  House: %s. Items tracked: %d. Scans: %d. Last scan: %s.",
        ns.houseName, U.Count(ns.house.prices), #scans,
        last and (U.Duration(U.Now() - last.t) .. " ago") or "never"))
    print(string.format("  Ledger entries: %d. Log lines: %d. Next full scan possible in %s.",
        #ns.db.ledger.entries, #ns.db.log, U.Duration(ns.Scanner:CooldownLeft())))
end

StaticPopupDialogs["TIMF_RESET_PRICES"] = {
    text = "Wipe all price history for the %s auction house? Gizmo will weep.",
    button1 = YES or "Yes",
    button2 = NO or "No",
    OnAccept = function()
        wipe(ns.house.prices)
        wipe(ns.house.scans)
        ns.Log:Warn("Main", "Price history wiped for %s", ns.houseName)
        ns.Opportunities:Run(false)
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

local commands = {
    [""] = function() ns.MainFrame:Toggle() end,
    scan = function() ns.Scanner:Start() end,
    quick = function() ns.QuickScan:Start() end,
    peek = function() ns.QuickScan:Start() end,
    log = function() ns.LogWindow:Toggle() end,
    save = function() Main:SaveToDisk() end,
    export = function() Main:SaveToDisk() end,
    status = status,
    reset = function() StaticPopup_Show("TIMF_RESET_PRICES", ns.houseName) end,
    loglevel = function(arg)
        local lvl = ns.Log:ParseLevel(arg)
        if lvl then
            ns.db.settings.logLevel = lvl
            print("TIMF log keeps: " .. ns.Log.NAMES[lvl])
        else
            print("Usage: /tmf loglevel error|warn|info|debug|trace")
        end
    end,
    chatlevel = function(arg)
        local lvl = ns.Log:ParseLevel(arg)
        if lvl then
            ns.db.settings.chatLevel = lvl
            print("TIMF chat shows: " .. ns.Log.NAMES[lvl])
        else
            print("Usage: /tmf chatlevel error|warn|info|debug|trace")
        end
    end,
    ignore = function(arg)
        local ignored = ns.db.settings.ignored
        if arg == "clear" then
            wipe(ignored)
            print("TIMF: ignore list cleared")
            ns.Opportunities:Run(false)
            return
        end
        local id = tonumber(arg) or U.ItemIDFromLink(arg)
        if id then
            ns.Opportunities:ToggleIgnore(id)
            return
        end
        print("TIMF ignored items (right-click a row, or /tmf ignore <itemID or link>, /tmf ignore clear):")
        for itemID, name in pairs(ignored) do print("  " .. itemID .. "  " .. tostring(name)) end
    end,
    help = function()
        print("|cffffd100Time is money, friend!|r commands:")
        print("  /tmf - open the window   /tmf scan - full scan   /tmf quick - quick peek   /tmf log - log window")
        print("  /tmf status   /tmf save (write data to disk)   /tmf reset (wipe prices)")
        print("  /tmf ignore [itemID|link|clear]   /tmf loglevel <level>   /tmf chatlevel <level>")
    end,
}

SLASH_TIMEISMONEYFRIEND1 = "/tmf"
SLASH_TIMEISMONEYFRIEND2 = "/goblin"
SlashCmdList["TIMEISMONEYFRIEND"] = function(msg)
    local cmd, arg = string.match(msg or "", "^%s*(%S*)%s*(.-)%s*$")
    cmd = string.lower(cmd or "")
    local fn = commands[cmd] or commands.help
    ns.Log:Debug("Main", "Command: /tmf %s %s", cmd, arg or "")
    ns:SafeCall("/tmf " .. cmd, fn, arg)
end

---------------------------------------------------------------------------
-- Start-up
---------------------------------------------------------------------------

ns:On("ADDON_LOADED", "Main", function(_, name)
    if name ~= ADDON_NAME then return end
    ns.Database:Init()
    ns:Off("ADDON_LOADED", "Main")
end)

ns:On("PLAYER_LOGIN", "Main", function()
    ns.Log:Info("Main", "%s v%s ready", ns.title, ns.version)
    ns.Inventory:ScanBags()
    -- Build lists from saved prices so the window is useful before a scan.
    if next(ns.house.prices) then ns.Opportunities:Run(false) end
    ns.Goblin:Print("welcome")
end)
