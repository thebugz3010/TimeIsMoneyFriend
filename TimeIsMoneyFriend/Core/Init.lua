-- Time is money, friend!
-- Core/Init.lua: the add-on namespace, module registry and event dispatcher.
--
-- Every file receives (addonName, ns) from WoW. We keep everything on `ns`
-- so nothing leaks into the global namespace except the saved variable and
-- the TIMF debug handle.

local ADDON_NAME, ns = ...

ns.name = ADDON_NAME
ns.title = "Time is money, friend!"
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version"))
    or (GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "Version"))
    or "dev"

-- Handy for /dump TIMF.db in game while debugging.
_G.TIMF = ns

---------------------------------------------------------------------------
-- Event dispatcher
-- ns:On("EVENT", owner, handler) registers a handler; several modules can
-- listen to the same event. Handlers run inside a protected call so one
-- broken module never stops the others (errors go to the logger).
---------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local handlers = {}   -- event -> list of { owner = string, fn = function }

local function errorHandler(err)
    local trace = debugstack and debugstack(2, 8, 4) or ""
    return tostring(err) .. "\n" .. trace
end

--- Run fn safely. Returns ok, result. Errors are logged, never thrown.
function ns:SafeCall(where, fn, ...)
    local args = { ... }
    local n = select("#", ...)
    local ok, res = xpcall(function() return fn(unpack(args, 1, n)) end, errorHandler)
    if not ok then
        if ns.Log then
            ns.Log:Error("Core", "Error in %s: %s", where, res)
        else
            print("|cffff4040[TIMF]|r error in " .. where .. ": " .. tostring(res))
        end
    end
    return ok, res
end

function ns:On(event, owner, fn)
    if not handlers[event] then
        handlers[event] = {}
        eventFrame:RegisterEvent(event)
    end
    table.insert(handlers[event], { owner = owner, fn = fn })
end

function ns:Off(event, owner)
    local list = handlers[event]
    if not list then return end
    for i = #list, 1, -1 do
        if list[i].owner == owner then table.remove(list, i) end
    end
    if #list == 0 then
        handlers[event] = nil
        eventFrame:UnregisterEvent(event)
    end
end

--- Internal messages between modules (not WoW events), e.g. "SCAN_DONE".
local messageHandlers = {}

function ns:Listen(message, owner, fn)
    messageHandlers[message] = messageHandlers[message] or {}
    table.insert(messageHandlers[message], { owner = owner, fn = fn })
end

function ns:Fire(message, ...)
    if ns.Log then ns.Log:Trace("Core", "Message %s", message) end
    local list = messageHandlers[message]
    if not list then return end
    for _, h in ipairs(list) do
        ns:SafeCall(h.owner .. ":" .. message, h.fn, ...)
    end
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for _, h in ipairs(list) do
        ns:SafeCall(h.owner .. ":" .. event, h.fn, event, ...)
    end
end)

ns.eventFrame = eventFrame
