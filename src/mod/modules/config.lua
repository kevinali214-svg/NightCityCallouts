-- Street Events :: config
-- Settings saved to config.json next to init.lua. Unknown keys are dropped, missing keys get their
-- default, and every number is clamped to its range, so a hand-edited or old file cannot break the mod.

local Core = require("modules/core")

local FILE = "config.json"

local Config = {
    data = {},
    dirty = false,
    savedAt = -math.huge,
}

-- { default, min, max } for numbers; booleans just have a default.
local SCHEMA = {
    enabled          = { true },
    notifications    = { true },
    mapPins          = { true },
    eventRobbery     = { true },
    eventGangFight   = { true },
    eventCourier     = { true },
    frequency        = { 1.0, 0.25, 3.0 },   -- 1 = an event roughly every 4-6 minutes
    cooldown         = { 120, 30, 900 },     -- seconds after an event ends before the next can start
    maxActive        = { 1, 1, 3 },
    timeLimit        = { 180, 60, 600 },     -- seconds an event lasts before it fails and cleans up
    moneyMultiplier  = { 1.0, 0.0, 5.0 },
    credMultiplier   = { 1.0, 0.0, 5.0 },
    spawnDistance    = { 45, 25, 80 },       -- metres from the player
    suppressInCombat = { true },
    debugLog         = { false },
}
Config.SCHEMA = SCHEMA

local function Sanitize(raw)
    local out = {}
    raw = type(raw) == "table" and raw or {}
    for key, spec in pairs(SCHEMA) do
        local default, lo, hi = spec[1], spec[2], spec[3]
        local v = raw[key]
        if type(default) == "boolean" then
            out[key] = (type(v) == "boolean") and v or default
        else
            v = tonumber(v)
            if v == nil or v ~= v then v = default end
            out[key] = Core.Clamp(v, lo, hi)
        end
    end
    out.maxActive = math.floor(out.maxActive)
    return out
end

function Config.Defaults()
    return Sanitize({})
end

function Config.Load()
    local raw, text, exists
    local ok, err = pcall(function()
        local f = io.open(FILE, "r")
        if not f then return end
        exists = true
        text = f:read("*a")
        f:close()
        if text and text ~= "" then raw = json.decode(text) end
    end)
    if not ok and text then
        -- A broken (hand-edited) file is kept as config.broken.json before defaults replace it.
        pcall(function()
            local b = io.open("config.broken.json", "w")
            if b then b:write(text) b:close() end
        end)
        Core.Log("warn", "config.json could not be read (" .. tostring(err) .. "); saved it as config.broken.json and using defaults")
    end
    Config.data = Sanitize(raw)
    -- Write a file on first run, or to replace one that could not be read (its text was kept above).
    Config.dirty = not exists or raw == nil
end

function Config.Save()
    Config.data = Sanitize(Config.data)
    local ok, err = pcall(function()
        local text = json.encode(Config.data)
        local f = assert(io.open(FILE, "w"))
        f:write(text)
        f:close()
    end)
    if ok then
        Config.dirty = false
        Config.savedAt = Core.time
    else
        Core.LogOnce("Saving config.json failed: " .. tostring(err))
    end
    return ok
end

---Marks the settings changed; they are written a moment later (not on every slider tick).
function Config.Touch()
    Config.dirty = true
    Config.changedAt = Core.time
end

---Called from onUpdate: saves changed settings once they have been still for a second.
function Config.Tick()
    if Config.dirty and Core.time - (Config.changedAt or -math.huge) > 1.0 then Config.Save() end
end

function Config.Reset()
    Config.data = Config.Defaults()
    Config.Touch()
end

return Config
