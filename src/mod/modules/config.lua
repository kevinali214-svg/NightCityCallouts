-- Night City Callouts :: config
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
    -- In-world HUD (ink widgets on the game's HUD layer)
    hudEnabled       = { true },
    hudBanner        = { true },         -- callout banner when an event starts
    hudTracker       = { true },         -- tracker under the quest tracker while an event runs
    hudToasts        = { true },         -- result toast with eddies and street cred
    hudSounds        = { true },
    hudScale         = { 1.0, 0.6, 1.6 },
    hudOffsetX       = { 0, -800, 800 },  -- pixels at 1080p, scaled with the screen
    hudOffsetY       = { 0, -500, 500 },
    debugLog         = { false },      -- verbose live.log (every scheduler decision); for bug reports
    configVersion    = { 0, 0, 1000 }, -- bumped by migrations below
}

-- One-time changes to a saved file, by version. 1: none any more (the 0.1.1 test build switched the
-- verbose log on here; a value saved since is kept as it is).
local CONFIG_VERSION = 1
local function Migrate(data)
    local changed = (data.configVersion or 0) < CONFIG_VERSION
    data.configVersion = CONFIG_VERSION
    return changed
end
Config.SCHEMA = SCHEMA

local function Sanitize(raw)
    local out = {}
    raw = type(raw) == "table" and raw or {}
    for key, spec in pairs(SCHEMA) do
        local default, lo, hi = spec[1], spec[2], spec[3]
        local v = raw[key]
        if type(default) == "boolean" then
            -- Not `type(v) == "boolean" and v or default`: that turns every false back into the default.
            if type(v) == "boolean" then out[key] = v else out[key] = default end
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
    local migrated = Migrate(Config.data)
    if migrated and exists and raw ~= nil then Core.Log("info", "Settings upgraded to version " .. CONFIG_VERSION .. " (verbose log turned on)") end
    -- Write a file on first run, to replace one that could not be read (its text was kept above), or
    -- after a migration.
    Config.dirty = not exists or raw == nil or migrated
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

---Puts only the given keys back to their defaults (a settings section's reset button).
function Config.ResetKeys(keys)
    for _, key in ipairs(keys) do
        local spec = SCHEMA[key]
        if spec then Config.data[key] = spec[1] end
    end
    Config.Touch()
end

function Config.Reset()
    Config.data = Config.Defaults()
    Config.data.configVersion = CONFIG_VERSION
    Config.Touch()
end

return Config
