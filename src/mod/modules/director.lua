-- Street Events :: director
-- Decides when an event starts and which one, runs the active events, pays out, and cleans up.
--
-- An event module (modules/events/*.lua) provides:
--   id, title, configKey, baseMoney, baseCred
--   Start(ev, ctx) -> true | false, reason   fills ev (anchor, ids, pins, stage); ctx has player pos and district
--   Update(ev, dt) -> nil | "completed" | "failed", message
--   Payout(ev) -> money, cred                before multipliers (optional; base values otherwise)
-- The director owns the deadline, the "player left the area" check, and the clean-up: every EntityID in
-- ev.ids is deleted and every pin in ev.pins removed, whatever way the event ends.

local Core = require("modules/core")
local Config = require("modules/config")
local World = require("modules/world")
local Districts = require("modules/districts")

local Director = {
    active = {},
    stats = { completed = 0, failed = 0, money = 0 },
    nextAt = math.huge,     -- Core.time when the next event may start
    lastEnd = -math.huge,
    blocked = nil,
}

local EVENTS = {
    robbery = require("modules/events/robbery"),
    gangfight = require("modules/events/gangfight"),
    courier = require("modules/events/courier"),
}
Director.EVENTS = EVENTS

local LEAVE_DISTANCE = 300   -- metres from an event's anchor before it is abandoned
local RETRY_BLOCKED = 15     -- seconds to wait when something holds events back
local RETRY_FAILED = 20      -- seconds to wait when no spot could be found

local function Debug(text)
    if Config.data.debugLog then Core.Log("info", text) end
end

local function ScheduleNext(extra)
    -- 1x frequency: one roughly every 4-6 minutes, never sooner than the cooldown after the last one.
    local f = math.max(0.25, Config.data.frequency or 1)
    local wait = (240 + math.random() * 120) / f
    local earliest = Director.lastEnd + (Config.data.cooldown or 120)
    Director.nextAt = math.max(Core.time + wait, earliest) + (extra or 0)
    Debug(string.format("Next event in %.0f s", Director.nextAt - Core.time))
end

-- Ending events ----------------------------------------------------------------------------------------

---`stale` = the save changed: pins and ids belong to the old session. Pins do not survive a load and an
---old id could now name someone else's pin, so they are only forgotten; entities go by tag (DespawnAll).
local function Cleanup(ev, stale)
    if not stale then
        for _, pin in ipairs(ev.pins or {}) do World.RemovePin(pin) end
        for _, id in ipairs(ev.ids or {}) do World.Despawn(id) end
    end
    ev.pins = {}
    ev.ids = {}
end

-- Event fields that hold a Core.time; all of them move forward while the event's clock is held.
local CLOCK_FIELDS = { "deadline", "started", "ambushAt", "recipientAt", "lastThreat" }

local function HoldClock(ev, dt)
    for _, k in ipairs(CLOCK_FIELDS) do
        if type(ev[k]) == "number" then ev[k] = ev[k] + dt end
    end
end

local function Finish(ev, outcome, message, stale)
    if ev.done then return end
    ev.done = true
    if outcome == "completed" then
        local def = EVENTS[ev.type]
        local money, cred = def.baseMoney, def.baseCred
        if def.Payout then
            local ok, m, c = pcall(def.Payout, ev)
            if ok then money, cred = m or money, c or cred end
        end
        money = math.floor(money * Config.data.moneyMultiplier + 0.5)
        cred = math.floor(cred * Config.data.credMultiplier + 0.5)
        World.GiveMoney(money)
        World.GiveStreetCred(cred)
        Director.stats.completed = Director.stats.completed + 1
        Director.stats.money = Director.stats.money + money
        Core.Notify(string.format("%s - %s +%d eddies, +%d street cred", ev.title, message or "done.", money, cred), "ok")
    elseif outcome == "failed" then
        Director.stats.failed = Director.stats.failed + 1
        Core.Notify(ev.title .. " - " .. (message or "failed."), "warn")
    else
        Core.Log("info", ev.title .. " ended (" .. tostring(outcome) .. ")")
    end
    -- NPCs that are down stay as bodies for a moment in the world; ours go now to keep things tidy.
    Cleanup(ev, stale)
    Director.lastEnd = Core.time
end

---Ends every active event without reward and deletes everything the mod spawned. The next event is
---scheduled by Update (it reschedules whenever nothing is pending and there is room).
function Director.CancelAll(reason)
    local stale = reason == "session"
    for _, ev in ipairs(Director.active) do
        Finish(ev, reason == "cancelled" and "failed" or reason, reason == "cancelled" and "cancelled." or nil, stale)
    end
    Director.active = {}
    World.DespawnAll()
end

-- Starting events --------------------------------------------------------------------------------------

local function Enabled(def)
    return Config.data[def.configKey] == true
end

local function Start(typeId)
    local def = EVENTS[typeId]
    if not def then return false, "unknown event" end
    local pos = World.PlayerPos()
    if not pos then return false, "no player" end
    local district = Districts.Current()
    local ev = {
        type = typeId, title = def.title, stage = "starting", ids = {}, pins = {},
        started = Core.time, deadline = Core.time + Config.data.timeLimit,
    }
    local ctx = { player = pos, district = district, distance = Config.data.spawnDistance, pins = Config.data.mapPins }
    local ok, started, why = pcall(def.Start, ev, ctx)
    if not ok then
        Core.LogOnce(def.title .. " start: " .. tostring(started))
        Cleanup(ev)
        return false, "error"
    end
    if not started then
        Cleanup(ev)
        Debug(def.title .. " could not start: " .. tostring(why))
        return false, why
    end
    table.insert(Director.active, ev)
    Core.Log("info", string.format("%s started in %s", def.title, Districts.Info(district).name))
    return true
end

local function PickType()
    local weights = {}
    local info = Districts.Info()
    for id, def in pairs(EVENTS) do
        if Enabled(def) then
            local busy = false
            for _, ev in ipairs(Director.active) do if ev.type == id then busy = true end end
            if not busy then weights[id] = info.events[id] or 1 end
        end
    end
    return Core.Weighted(weights)
end

---Starts an event now, ignoring the timer (debug buttons). Still needs a loaded save and Codeware.
function Director.ForceStart(typeId)
    if not Config.data.enabled then Core.Notify("Street Events is turned off in its settings.", "warn") return end
    if not World.Available() then Core.Notify("Street Events needs Codeware to spawn anything.", "warn") return end
    if not Core.Player() then Core.Notify("Load a save first.", "warn") return end
    local ok, why = Start(typeId)
    if not ok then Core.Notify("Could not start " .. EVENTS[typeId].title .. ": " .. tostring(why), "warn") end
end

-- Sessions ---------------------------------------------------------------------------------------------

function Director.OnSessionStart()
    -- Anything from before a load is meaningless now (and Codeware may still hold tagged entities).
    Director.CancelAll("session")
    Core.inGame = true
    Director.lastEnd = Core.time
    ScheduleNext(60)
end

function Director.OnSessionEnd()
    Director.CancelAll("session")
    Core.inGame = false
    Director.nextAt = math.huge
end

-- Update -----------------------------------------------------------------------------------------------

local function UpdateEvent(ev, dt, playerPos)
    if Core.time > ev.deadline then
        Finish(ev, "failed", "out of time.")
        return
    end
    if ev.anchor and playerPos and Core.Distance(ev.anchor, playerPos) > LEAVE_DISTANCE then
        Finish(ev, "failed", "you left the area.")
        return
    end
    local ok, outcome, message = pcall(EVENTS[ev.type].Update, ev, dt)
    if not ok then
        Core.LogOnce(ev.title .. " update: " .. tostring(outcome))
        ev.errors = (ev.errors or 0) + 1
        if ev.errors > 30 then Finish(ev, "failed", "something went wrong (see live.log).") end
        return
    end
    if outcome == "completed" or outcome == "failed" then Finish(ev, outcome, message) end
end

local tick = 0
function Director.Update(dt)
    local player = Core.Player()
    if not player then
        if Core.inGame then Director.OnSessionEnd() end
        return
    end
    if not Core.inGame then Director.OnSessionStart() end
    if World.Paused() then
        -- Hold every clock while paused: deadlines and the schedule move with the pause.
        for _, ev in ipairs(Director.active) do HoldClock(ev, dt) end
        if Director.nextAt < math.huge then Director.nextAt = Director.nextAt + dt end
        Director.lastEnd = Director.lastEnd + dt
        return
    end

    if not Config.data.enabled then
        if #Director.active > 0 then Director.CancelAll("disabled") end
        Director.blocked = "turned off in settings"
        return
    end

    -- Nothing pending (an event filled the last slot and was then cancelled, or max active was raised).
    if Director.nextAt == math.huge and #Director.active < math.floor(Config.data.maxActive) then ScheduleNext() end

    -- Events run a few times a second, not every frame.
    tick = tick + dt
    if tick < 0.25 then return end
    local step = tick
    tick = 0

    -- A dialogue / quest scene or braindance holds running events: their timers wait, nothing is judged.
    if #Director.active > 0 and World.InScene() then
        for _, ev in ipairs(Director.active) do HoldClock(ev, step) end
        Director.blocked = "a scene is playing"
        return
    end

    local playerPos = World.PlayerPos()
    for i = #Director.active, 1, -1 do
        local ev = Director.active[i]
        UpdateEvent(ev, step, playerPos)
        if ev.done then
            table.remove(Director.active, i)
            if Director.nextAt == math.huge then ScheduleNext() end
        end
    end

    Director.blocked = nil
    if not World.Available() then Director.blocked = "Codeware not found" return end
    if Core.time < Director.nextAt then return end
    if #Director.active >= math.floor(Config.data.maxActive) then return end
    if Core.time < Director.lastEnd + Config.data.cooldown then return end

    local why = World.BlockedReason(Config.data.suppressInCombat)
    if why then
        Director.blocked = why
        Director.nextAt = Core.time + RETRY_BLOCKED
        Debug("Event held back: " .. why)
        return
    end
    local typeId = PickType()
    if not typeId then
        Director.blocked = "no event type is enabled"
        Director.nextAt = Core.time + RETRY_BLOCKED
        return
    end
    local ok = Start(typeId)
    if ok and #Director.active < math.floor(Config.data.maxActive) then
        ScheduleNext()
    elseif ok then
        Director.nextAt = math.huge   -- rescheduled when an event ends
    else
        Director.nextAt = Core.time + RETRY_FAILED
    end
end

function Director.Status()
    local active = {}
    for _, ev in ipairs(Director.active) do
        table.insert(active, { title = ev.title, stage = ev.stage or "", left = ev.deadline - Core.time })
    end
    local nextIn
    if Director.nextAt < math.huge then nextIn = Director.nextAt - Core.time end
    return {
        district = Districts.Info(Districts.Cached()).name,
        blocked = Director.blocked,
        nextIn = nextIn,
        active = active,
        stats = Director.stats,
    }
end

return Director
