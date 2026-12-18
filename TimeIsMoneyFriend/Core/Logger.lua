-- Core/Logger.lua: leveled logger with a ring buffer kept in saved data.
--
-- Usage:  ns.Log:Info("Scanner", "Read %d auctions", n)
-- Levels: ERROR=1, WARN=2, INFO=3, DEBUG=4, TRACE=5.
-- Two thresholds:
--   settings.logLevel  : what gets stored (and shown in /tmf log)
--   settings.chatLevel : what also gets printed to the chat frame
-- The buffer lives in TimeIsMoneyFriendDB.log so it survives /reload and
-- ends up in the SavedVariables file for offline debugging.

local _, ns = ...

local Log = {}
ns.Log = Log

Log.LEVELS = { ERROR = 1, WARN = 2, INFO = 3, DEBUG = 4, TRACE = 5 }
Log.NAMES = { "ERROR", "WARN", "INFO", "DEBUG", "TRACE" }
Log.COLORS = { "ff4040", "ffa500", "ffffff", "80c0ff", "909090" }

local MAX_LINES = 2000
local pending = {}          -- lines logged before the database is ready
local listeners = {}        -- UI callbacks for new lines

local function settings()
    local db = ns.db
    if db and db.settings then return db.settings end
    return { logLevel = 4, chatLevel = 2 }
end

local function buffer()
    if ns.db and ns.db.log then return ns.db.log end
    return pending
end

local function timestamp()
    if date then return date("%Y-%m-%d %H:%M:%S") end
    return tostring(os and os.time and os.time() or 0)
end

local function format(fmt, ...)
    if select("#", ...) == 0 then return tostring(fmt) end
    local args = { ... }
    for i = 1, select("#", ...) do
        local v = args[i]
        if type(v) ~= "number" and type(v) ~= "string" then args[i] = tostring(v) end
    end
    local ok, msg = pcall(string.format, tostring(fmt), unpack(args, 1, select("#", ...)))
    if ok then return msg end
    return tostring(fmt) .. " [format error: " .. tostring(msg) .. "]"
end

function Log:Write(level, module, fmt, ...)
    local s = settings()
    if level > (s.logLevel or 4) and level > (s.chatLevel or 2) then return end
    local msg = format(fmt, ...)
    local line = string.format("%s %-5s %s: %s", timestamp(), Log.NAMES[level] or "?", module or "?", msg)

    if level <= (s.logLevel or 4) then
        local buf = buffer()
        buf[#buf + 1] = line
        local overflow = #buf - MAX_LINES
        if overflow > 0 then
            -- Drop the oldest lines in one go.
            for i = 1, #buf - overflow do buf[i] = buf[i + overflow] end
            for i = #buf, #buf - overflow + 1, -1 do buf[i] = nil end
        end
        for _, fn in ipairs(listeners) do pcall(fn, line, level) end
    end

    if level <= (s.chatLevel or 2) and DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(string.format("|cffffd100[TIMF]|r |cff%s%s|r", Log.COLORS[level], msg))
    end
end

function Log:Error(m, f, ...) self:Write(1, m, f, ...) end
function Log:Warn(m, f, ...)  self:Write(2, m, f, ...) end
function Log:Info(m, f, ...)  self:Write(3, m, f, ...) end
function Log:Debug(m, f, ...) self:Write(4, m, f, ...) end
function Log:Trace(m, f, ...) self:Write(5, m, f, ...) end

--- Called by Database once saved variables are loaded.
function Log:Attach()
    local buf = ns.db.log
    for _, line in ipairs(pending) do buf[#buf + 1] = line end
    wipe(pending)
end

function Log:Clear()
    if ns.db and ns.db.log then wipe(ns.db.log) end
end

function Log:Lines()
    return buffer()
end

function Log:AddListener(fn)
    listeners[#listeners + 1] = fn
end

--- Parse "debug", "4", etc. into a level number.
function Log:ParseLevel(text)
    if not text then return nil end
    local n = tonumber(text)
    if n and Log.NAMES[n] then return n end
    return Log.LEVELS[string.upper(text)]
end
