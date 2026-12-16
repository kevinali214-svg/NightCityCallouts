-- Night City Callouts :: director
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
local Hud = require("modules/hud")

local Director = {
    active = {},
    stats = { completed = 0, failed = 0, money = 0 },
    nextAt = math.huge,     -- Core.time when the next event may start
    lastEnd = -math.huge,
    lastStart = -math.huge, -- the global cooldown also applies between two starts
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

-- HUD ----------------------------------------------------------------------------------------------------

---"12,345"
local function Thousands(n)
    local s = tostring(math.floor(n + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end
Director.Thousands = Thousands

---The reward an event would pay now, after the multipliers.
local function Reward(ev)
    local def = EVENTS[ev.type]
    local money, cred = def.baseMoney, def.baseCred
    if def.Payout then
        local ok, m, c = pcall(def.Payout, ev)
        if ok then money, cred = m or money, c or cred end
    end
    money = math.floor(money * Config.data.moneyMultiplier + 0.5)
    cred = math.floor(cred * Config.data.credMultiplier + 0.5)
    return money, cred
end

---`kind`: "paid" for a result ("+€$ 1,200"), "from" for a reward that can still grow ("from €$ 900").
local function RewardText(money, cred, kind)
    local p = kind == "paid" and "+" or (kind == "from" and "from " or "")
    return string.format("%s€$ %s   +%d street cred", p, Thousands(money), cred)
end

---Shows a banner or toast on the in-world HUD; falls back to the game's warning line when the HUD is off.
local function Announce(kind, label, title, sub, plain, level)
    if Config.data.notifications == false then return end
    local hudWants = Config.data.hudEnabled and ((kind == "start" and Config.data.hudBanner) or (kind ~= "start" and Config.data.hudToasts))
    if hudWants then
        Hud.Notice(kind, label, title, sub)
    elseif plain then
        Core.Notify(plain, level)
    end
end

local uid = 0

---What the tracker shows: the running event with the least time left, and how many others run.
local function PublishTracker(playerPos)
    local best = nil
    for _, ev in ipairs(Director.active) do
        if not ev.done and (best == nil or ev.deadline < best.deadline) then best = ev end
    end
    if not best then Hud.SetTracker(nil) return end
    if type(best.title) ~= "string" then return end
    local def = EVENTS[best.type]
    local text, target = best.stage or "", nil
    if def.Objective then
        local ok, t, at = pcall(def.Objective, best)
        if ok and type(t) == "string" then text, target = t, at end
    end
    if type(target) == "table" and type(target.x) == "number" and type(target.y) == "number" and playerPos then
        local d = Core.Distance(target, playerPos)
        if d >= 10 then text = string.format("%s  %d M", text, math.floor(d)) end
    end
    local left = math.max(0, best.deadline - Core.time)
    -- The deadline was extended (courier pickup): the bar starts again from full for the new leg.
    if best.lastLeft and left > best.lastLeft + 1 then best.total = left end
    if left > (best.total or 0) then best.total = left end
    best.lastLeft = left
    local money, cred = Reward(best)
    Hud.SetTracker({
        key = best.uid,
        label = "CALLOUT // " .. string.upper(best.districtName or "Night City"),
        title = best.title,
        objective = text,
        left = left,
        frac = best.total and best.total > 0 and Core.Clamp(left / best.total, 0, 1) or 1,
        reward = RewardText(money, cred, "from"),
        more = #Director.active - 1,
    })
end
Director.PublishTracker = PublishTracker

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
        local money, cred = Reward(ev)
        World.GiveMoney(money)
        World.GiveStreetCred(cred)
        Director.stats.completed = Director.stats.completed + 1
        Director.stats.money = Director.stats.money + money
        Core.Log("info", string.format("%s completed: +%d eddies, +%d street cred", ev.title, money, cred))
        Announce("done", "CALLOUT COMPLETE", ev.title, RewardText(money, cred, "paid"),
            string.format("%s - %s +%d eddies, +%d street cred", ev.title, message or "done.", money, cred), "ok")
    elseif outcome == "failed" then
        Director.stats.failed = Director.stats.failed + 1
        Core.Log("info", ev.title .. " failed: " .. tostring(message))
        local why = tostring(message or "failed."):gsub("%.$", "")
        Announce("fail", "CALLOUT FAILED", ev.title, string.upper(why:sub(1, 1)) .. why:sub(2),
            ev.title .. " - " .. (message or "failed."), "warn")
    else
        Core.Log("info", ev.title .. " ended (" .. tostring(outcome) .. ")")
    end
    -- NPCs that are down stay as bodies for a moment in the world; ours go now to keep things tidy.
    Debug(string.format("%s clean-up: %d entities, %d pins%s", ev.title, #(ev.ids or {}), #(ev.pins or {}), stale and " (old session, forgotten)" or ""))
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
    Hud.SetTracker(nil)
    -- A new save or the mod unloading: delete everything by tag at once (the graveyard would not run).
    -- Otherwise each event's own clean-up above already handed its NPCs to the safe, deferred delete.
    if reason == "session" then World.DespawnAll() elseif reason == "shutdown" then World.DespawnAll(true) end
end

-- Starting events --------------------------------------------------------------------------------------

local function Enabled(def)
    return Config.data[def.configKey] == true
end

local function Start(typeId, source)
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
    uid = uid + 1
    ev.uid = uid
    ev.total = ev.deadline - Core.time
    ev.districtName = Districts.Cached() ~= "Unknown" and Districts.Info(district).name or "Night City"
    table.insert(Director.active, ev)
    Director.lastStart = Core.time
    -- The base pay is the least a callout pays (bonuses for kills, distance or a saved victim come on top).
    local money = math.floor(def.baseMoney * Config.data.moneyMultiplier + 0.5)
    local cred = math.floor(def.baseCred * Config.data.credMultiplier + 0.5)
    Announce("start", "NEW CALLOUT // " .. string.upper(ev.districtName), def.title, "Reward " .. RewardText(money, cred, "from"), nil)
    Core.Log("info", string.format("%s started in %s (%s; %d active)", def.title, Districts.Info(district).name, source or "scheduler", #Director.active))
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
    if not Config.data.enabled then Core.Notify("Night City Callouts is turned off in its settings.", "warn") return end
    if not World.Available() then Core.Notify("Night City Callouts needs Codeware to spawn anything.", "warn") return end
    if not Core.Player() then Core.Notify("Load a save first.", "warn") return end
    if #Director.active >= math.floor(Config.data.maxActive) then
        Core.Notify(string.format("Already %d events running (max active). Cancel one first.", #Director.active), "warn")
        return
    end
    local ok, why = Start(typeId, "debug button")
    if not ok then Core.Notify("Could not start " .. EVENTS[typeId].title .. ": " .. tostring(why), "warn") end
end

-- Sessions ---------------------------------------------------------------------------------------------

function Director.OnSessionStart()
    -- Anything from before a load is meaningless now (and Codeware may still hold tagged entities).
    Director.CancelAll("session")
    Hud.OnSession()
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
        Director.lastStart = Director.lastStart + dt
        return
    end

    -- Keep the district fresh for the Status line even while nothing runs (refreshes every 5 s by itself).
    Districts.Current()

    if not Config.data.enabled then
        if #Director.active > 0 then Director.CancelAll("disabled") end
        Hud.SetTracker(nil)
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

    Core.Try("tracker", PublishTracker, playerPos)

    Director.blocked = nil
    if not World.Available() then Director.blocked = "Codeware not found" return end
    if Core.time < Director.nextAt then return end
    if #Director.active >= math.floor(Config.data.maxActive) then return end
    if Core.time < Director.lastEnd + Config.data.cooldown then return end
    if Core.time < Director.lastStart + Config.data.cooldown then return end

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
    local ok = Start(typeId, "scheduler")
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
        district = Districts.Cached() == "Unknown" and "not detected (mixed gangs)" or Districts.Info(Districts.Cached()).name,
        blocked = Director.blocked,
        nextIn = nextIn,
        active = active,
        stats = Director.stats,
    }
end

return Director
