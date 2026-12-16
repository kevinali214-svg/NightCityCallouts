-- Street Events :: mock CET
-- Runs the mod outside the game: a fake CET (events, ImGui, json, spdlog) and a fake world (player,
-- Codeware spawns, navmesh, pins, money, street cred). Plays each event through to the end and checks
-- payouts, clean-up and ImGui balance.
--   luajit mockcet.lua <staged mod dir> [chaos seed]
-- With a chaos seed, 10% of all game calls throw: nothing may escape to CET, ImGui must stay balanced.
-- Exit code 0 = pass.

local MOD = assert(arg[1], "usage: mockcet.lua <mod dir> [chaos seed]")
local CHAOS = tonumber(arg[2])
package.path = MOD .. "/?.lua;" .. package.path

local failures = 0
local function check(cond, msg)
    if not cond then failures = failures + 1 print("FAIL " .. msg) end
end

if CHAOS then math.randomseed(CHAOS) end
local function maybeThrow(where)
    if CHAOS and math.random() < 0.10 then error("chaos: " .. where, 2) end
end

-- CET ------------------------------------------------------------------------------------------------

local handlers, hotkeys = {}, {}
function registerForEvent(name, fn) handlers[name] = fn end
function registerHotkey(id, label, fn) hotkeys[id] = fn end
function Observe() end
function ObserveAfter() end
spdlog = { info = function() end, error = function(s) if not CHAOS then print("spdlog.error " .. s) end end }

-- Small JSON for flat tables of numbers and booleans (all the config holds).
json = {
    encode = function(t)
        local parts = {}
        for k, v in pairs(t) do parts[#parts + 1] = string.format("%q:%s", k, tostring(v)) end
        return "{" .. table.concat(parts, ",") .. "}"
    end,
    decode = function(s)
        local t = {}
        for k, v in s:gmatch('"([%w_]+)"%s*:%s*([^,}]+)') do
            if v == "true" then t[k] = true elseif v == "false" then t[k] = false else t[k] = tonumber(v) or v end
        end
        return t
    end,
}

-- ImGui: tracks open scopes, answers with "nothing changed", presses buttons named in `press`.
local stack, press = {}, {}
local function push(kind) stack[#stack + 1] = kind end
local function pop(kind)
    local top = table.remove(stack)
    if top ~= kind then failures = failures + 1 print("FAIL ImGui " .. kind .. " closed but " .. tostring(top) .. " was open") end
end
ImGuiCond = { FirstUseEver = 4 }
ImGuiTreeNodeFlags = { DefaultOpen = 32 }
ImGui = {
    Begin = function() push("window") return true end,
    End = function() pop("window") end,
    BeginChild = function() push("child") return true end,
    EndChild = function() pop("child") end,
    SetNextWindowSize = function() end,
    CollapsingHeader = function() return true end,
    Checkbox = function(_, v) return v, false end,
    SliderFloat = function(_, v) return v, false end,
    SliderInt = function(_, v) return v, false end,
    Button = function(label) if press[label] then press[label] = nil return true end return false end,
    SameLine = function() end, Separator = function() end,
    Text = function() end, TextDisabled = function() end, TextColored = function() end, BulletText = function() end,
    IsItemHovered = function() return false end, SetTooltip = function() end,
}

-- Game types -------------------------------------------------------------------------------------------

Vector4 = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
EulerAngles = { new = function(r, p, y) return { yaw = y } end, ToQuat = function(e) return e end }
TweakDBID = { new = function(s) assert(type(s) == "string", "TweakDBID.new needs a string") return { name = s } end }
ItemID = { FromTDBID = function(t) return t end }
CName = { new = function(s) return s end }
DynamicEntitySpec = { new = function() return {} end }
MappinData = { new = function() return {} end }
EAIAttitude = { AIA_Friendly = 0, AIA_Neutral = 1, AIA_Hostile = 2 }
gamedataMappinVariant = setmetatable({}, { __index = function(_, k) return k end })
gamedataProficiencyType = { StreetCred = "StreetCred", Level = "Level" }
telemetryLevelGainReason = { Gameplay = 1 }
gamedataStimType = { Terror = 54 }
function IsDefined(x) return x ~= nil end
function GetAllBlackboardDefs()
    return { UI_System = { IsInMenu = "IsInMenu" }, PlayerStateMachine = { SceneTier = "SceneTier" } }
end

-- The fake world --------------------------------------------------------------------------------------

local W = {
    player = { x = 100, y = 200, z = 10 },
    ents = {},          -- [hash] = { pos, record, dead, attacks = {} }
    nextHash = 1,
    pins = {}, pinCount = 0,
    money = 0, cred = 0,
    paused = false,
}

local function Npc(hash)
    local e = W.ents[hash]
    local self = { hash = hash }
    function self:GetWorldPosition() maybeThrow("GetWorldPosition") return Vector4.new(e.pos.x, e.pos.y, e.pos.z, 1) end
    function self:IsDead() return e.dead == true end
    function self:GetEntityID() return { hash = hash } end
    function self:GetKiller() return e.dead and W.playerEnt or nil end
    function self:GetLastHitInstigator() return nil end
    function self:GetAttitudeAgent()
        return { SetAttitudeTowards = function(_, other, att) e.attitudes = (e.attitudes or 0) + 1 end,
                 SetAttitudeGroup = function() end, owner = hash }
    end
    function self:GetStimBroadcasterComponent() return { TriggerSingleBroadcast = function() end } end
    function self:GetAIControllerComponent() return { SendCommand = function() e.commands = (e.commands or 0) + 1 end } end
    return self
end

W.playerEnt = {
    GetWorldPosition = function() maybeThrow("player pos") local p = W.player return Vector4.new(p.x, p.y, p.z, 1) end,
    GetWorldForward = function() return Vector4.new(0, 1, 0, 0) end,
    GetWorldYaw = function() return 0 end,
    GetEntityID = function() return { hash = 0 } end,
    IsInCombat = function() return false end,
    GetMountedVehicle = function() return nil end,
    GetAttitudeAgent = function() return {} end,
    SetWarningMessage = function(_, text) W.lastMessage = text end,
    GetPlayerStateMachineBlackboard = function() return { GetInt = function() return 1 end } end,
}

local DES = {
    CreateEntity = function(_, spec)
        maybeThrow("CreateEntity")
        assert(spec.recordID and spec.position, "spec incomplete")
        if W.refuse and W.refuse(spec.recordID.name) then return nil end
        local h = W.nextHash
        W.nextHash = h + 1
        W.ents[h] = { pos = { x = spec.position.x, y = spec.position.y, z = spec.position.z }, record = spec.recordID.name }
        return { hash = h }
    end,
    DeleteEntity = function(_, id) W.ents[id.hash] = nil return true end,
    DeleteTagged = function() W.ents = {} end,
    IsSpawned = function(_, id) return W.ents[id.hash] ~= nil end,
    IsSpawning = function() return false end,
    IsManaged = function(_, id) return W.ents[id.hash] ~= nil end,
}

Game = {
    GetPlayer = function() if W.noPlayer then return nil end return W.playerEnt end,
    GetDynamicEntitySystem = function() return DES end,
    FindEntityByID = function(id) maybeThrow("FindEntityByID") if id and W.ents[id.hash] then return Npc(id.hash) end return nil end,
    GetTimeSystem = function() return { IsPausedState = function() return W.paused end } end,
    GetBlackboardSystem = function() return { Get = function() return { GetBool = function() return false end } end } end,
    GetScriptableSystemsContainer = function()
        return { Get = function(_, name)
            if name == "PreventionSystem" then
                return {
                    GetHeatStageAsInt = function() return 0 end,
                    GetCurrentDistrict = function()
                        return { GetDistrictRecord = function()
                            return { EnumName = function() return "Kabuki" end, ParentDistrict = function() return nil end }
                        end }
                    end,
                }
            end
            return { GetIsInBraindance = function() return false end }
        end }
    end,
    GetWorkspotSystem = function() return { IsActorInWorkspot = function() return false end } end,
    GetNavigationSystem = function()
        return { GetNearestNavmeshPointBelowOnlyHumanNavmesh = function(_, p) maybeThrow("navmesh") return Vector4.new(p.x, p.y, p.z - 1, 1) end }
    end,
    GetMappinSystem = function()
        return {
            RegisterMappin = function(_, data, pos)
                assert(data.mappinType and data.variant, "pin data incomplete")
                W.pinCount = W.pinCount + 1
                W.pins[W.pinCount] = pos
                return W.pinCount
            end,
            UnregisterMappin = function(_, id) W.pins[id] = nil end,
            SetMappinPosition = function(_, id, pos) W.pins[id] = pos end,
        }
    end,
    GetTransactionSystem = function()
        return { GiveItem = function(_, _, item, n) assert(item.name == "Items.money") W.money = W.money + n return true end }
    end,
}
PlayerDevelopmentSystem = {
    GetInstance = function()
        return { GetDevelopmentData = function()
            return { AddExperience = function(_, n, kind) assert(kind == "StreetCred") W.cred = W.cred + n end }
        end }
    end,
}
TargetTrackingExtension = { InjectThreat = function() end }
ScriptedPuppet = { IsDefeated = function() return false end, IsUnconscious = function() return false end }
function NewObject()
    return setmetatable({ SetVector4 = function() end, SetWorldPosition = function() end }, { __index = function() return nil end })
end

-- Driving the mod ---------------------------------------------------------------------------------------

local function call(name, ...)
    local fn = handlers[name]
    if not fn then return end
    local ok, err = pcall(fn, ...)
    check(ok, "event " .. name .. " threw: " .. tostring(err))
end

-- The game's clock: the mod caches some answers by os.clock, so it must move with the frames.
local clock = 0
os.clock = function() return clock end

local function frame(dt, draw)
    clock = clock + (dt or 0.1)
    call("onUpdate", dt or 0.1)
    if draw ~= false then
        call("onDraw")
        check(#stack == 0, "ImGui left " .. #stack .. " scopes open")
        stack = {}
    end
end

local function frames(n, dt) for _ = 1, n do frame(dt) end end

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- Load ------------------------------------------------------------------------------------------------
local ok, err = pcall(dofile, MOD .. "/init.lua")
check(ok, "init.lua failed to load: " .. tostring(err))
if not ok then print("FAILED") os.exit(1) end
call("onInit")
call("onOverlayOpen")
frames(20)

local Director = require("modules/director")
local Config = require("modules/config")
check(Config.data.enabled == true, "config defaults loaded")

if CHAOS then
    -- Random failures everywhere: just run a lot of frames with every event forced, and press every button.
    for round = 1, 30 do
        for _, b in ipairs({ "Start robbery now", "Start gang fight now", "Start courier now", "Cancel all events", "Reset settings" }) do
            if math.random() < 0.3 then press[b] = true end
        end
        for h, e in pairs(W.ents) do if math.random() < 0.2 then e.dead = true end end
        W.player.x = W.player.x + math.random(-30, 30)
        frames(10, 1.0)
    end
    call("onShutdown")
    print(failures == 0 and "PASS chaos " .. CHAOS or ("FAILED chaos " .. CHAOS .. ": " .. failures))
    os.exit(failures == 0 and 0 or 1)
end

-- Robbery ---------------------------------------------------------------------------------------------
press["Start robbery now"] = true
frames(5)
check(#Director.active == 1 and Director.active[1].type == "robbery", "robbery started")
local ev = Director.active[1]
if ev then
    check(count(W.ents) >= 3, "robbery spawned victim and robbers")
    check(count(W.pins) == 1, "robbery pin placed")
    frames(10)
    check(ev.phase == "robbing", "robbery reached robbing (is " .. tostring(ev.phase) .. ")")
    W.player.x, W.player.y = ev.anchor.x + 5, ev.anchor.y
    frames(5)
    check(ev.phase == "fight", "robbers engage when the player comes close")
    for _, id in ipairs(ev.robbers) do W.ents[id.hash].dead = true end
    frames(5)
    check(#Director.active == 0, "robbery finished")
    check(Director.stats.completed == 1, "robbery counted as completed")
    check(W.money > 0 and W.cred > 0, "robbery paid out")
    check(count(W.ents) == 0, "robbery cleaned up its NPCs")
    check(count(W.pins) == 0, "robbery removed its pin")
end

-- Gang fight -----------------------------------------------------------------------------------------
local money0 = W.money
press["Start gang fight now"] = true
frames(15)
ev = Director.active[1]
check(ev and ev.type == "gangfight", "gang fight started")
if ev then
    check(ev.gangA ~= ev.gangB, "two different gangs")
    check(ev.phase == "fighting", "gang fight reached fighting (is " .. tostring(ev.phase) .. ")")
    for _, id in ipairs(ev.sideB) do W.ents[id.hash].dead = true end
    frames(5)
    check(ev.phase == "mop up", "winners turn on the player")
    for _, id in ipairs(ev.sideA) do W.ents[id.hash].dead = true end
    W.player.x, W.player.y = ev.anchor.x, ev.anchor.y
    frames(5)
    check(#Director.active == 0 and W.money > money0, "gang fight completed and paid")
    check(count(W.ents) == 0 and count(W.pins) == 0, "gang fight cleaned up")
end

-- Courier ---------------------------------------------------------------------------------------------
money0 = W.money
press["Start courier now"] = true
frames(15)
ev = Director.active[1]
check(ev and ev.type == "courier" and ev.phase == "pickup", "courier waiting for pickup")
if ev then
    local r = W.ents[ev.runner.hash].pos
    W.player.x, W.player.y, W.player.z = r.x + 1, r.y, r.z
    frames(3)
    check(ev.phase == "deliver" and ev.drop ~= nil, "package picked up")
    W.player.x, W.player.y = ev.drop.x + 40, ev.drop.y
    frames(5)
    check(ev.recipient ~= nil, "recipient spawned near the drop")
    -- Ambushers (if any) go down; walk to the recipient.
    for _, id in ipairs(ev.ambushers or {}) do if W.ents[id.hash] then W.ents[id.hash].dead = true end end
    local rp = W.ents[ev.recipient.hash].pos
    W.player.x, W.player.y, W.player.z = rp.x + 1, rp.y, rp.z
    frames(5)
    check(#Director.active == 0 and W.money > money0, "courier delivered and paid")
    check(count(W.ents) == 0 and count(W.pins) == 0, "courier cleaned up")
end

-- Timeout ---------------------------------------------------------------------------------------------
local failed0 = Director.stats.failed
press["Start robbery now"] = true
frames(5)
check(#Director.active == 1, "robbery for timeout started")
frames(Config.data.timeLimit * 10 + 20)
check(#Director.active == 0 and Director.stats.failed == failed0 + 1, "event times out")
check(count(W.ents) == 0 and count(W.pins) == 0, "timed-out event cleaned up")

-- Pause holds the clock ----------------------------------------------------------------------------------
press["Start courier now"] = true
frames(5)
ev = Director.active[1]
if ev then
    W.paused = true
    frames(Config.data.timeLimit * 10 + 50)
    check(#Director.active == 1, "event survives a long pause")
    W.paused = false
end
press["Cancel all events"] = true
frames(3)
check(#Director.active == 0 and count(W.ents) == 0, "cancel all clears everything")

-- Scheduler: with defaults an event starts on its own within ~8 minutes of play --------------------------
local started = false
for _ = 1, 5000 do
    frame(0.1, false)
    if #Director.active > 0 then started = true break end
end
check(started, "the scheduler starts an event by itself")

-- Review findings ---------------------------------------------------------------------------------------
-- A dead robber whose body streams out still counts as down.
press["Cancel all events"] = true
frames(3)
press["Start robbery now"] = true
frames(15)
ev = Director.active[1]
if ev then
    W.player.x, W.player.y = ev.anchor.x + 5, ev.anchor.y
    frames(3)
    local first = ev.robbers[1]
    W.ents[first.hash].dead = true
    frames(3)
    W.ents[first.hash] = nil   -- body streamed out
    for i = 2, #ev.robbers do W.ents[ev.robbers[i].hash].dead = true end
    frames(5)
    check(#Director.active == 0 and Director.stats.completed >= 4, "robbery completes after a body streamed out")
end

-- A recipient the game refuses: one try, no spawn spam, and reaching the drop still completes.
press["Start courier now"] = true
frames(15)
ev = Director.active[1]
if ev and ev.type == "courier" then
    local r = W.ents[ev.runner.hash].pos
    W.player.x, W.player.y, W.player.z = r.x + 1, r.y, r.z
    frames(3)
    local civ = {}
    for _, c in ipairs(require("modules/districts").CIVILIANS) do civ[c] = true end
    W.refuse = function(name) return civ[name] end
    W.player.x, W.player.y = ev.drop.x + 40, ev.drop.y
    local before = W.nextHash
    frames(40)
    check(W.nextHash - before <= 2, "refused recipient is not retried every tick (" .. (W.nextHash - before) .. " spawns)")
    for _, id in ipairs(ev.ambushers or {}) do if W.ents[id.hash] then W.ents[id.hash].dead = true end end
    W.player.x, W.player.y, W.player.z = ev.drop.x + 2, ev.drop.y, ev.drop.z
    frames(130)
    check(#Director.active == 0 and ev.done, "courier completes at the drop when no recipient could spawn")
    W.refuse = nil
else
    check(false, "courier for refused-recipient test started")
end

-- Turning the mod off and on while an event fills the only slot: the scheduler must come back.
Config.data.cooldown = 30
press["Start robbery now"] = true
frames(5)
Director.nextAt = math.huge   -- as after the scheduler filled the last slot
Config.data.enabled = false
frames(5)
Config.data.enabled = true
local restarted = false
for _ = 1, 5000 do
    frame(0.1, false)
    if #Director.active > 0 then restarted = true break end
end
check(restarted, "events start again after turning the mod off and on")
press["Cancel all events"] = true
frames(3)

-- Disabling cleans up; save gone cleans up ---------------------------------------------------------------
Config.data.enabled = false
frames(5)
check(#Director.active == 0 and count(W.ents) == 0, "turning the mod off cleans up")
Config.data.enabled = true
press["Start robbery now"] = true
frames(5)
W.noPlayer = true
frames(5)
check(#Director.active == 0, "leaving to the main menu ends events")
W.noPlayer = false
frames(5)

-- Config round trip -------------------------------------------------------------------------------------
Config.data.frequency = 99
Config.Touch()
frames(20)
local f = io.open("config.json", "r")
local saved = f and json.decode(f:read("*a"))
if f then f:close() end
check(saved and saved.frequency == 3.0, "config saved and clamped (frequency " .. tostring(saved and saved.frequency) .. ")")

-- A broken config.json is kept aside, not silently lost.
do
    local f = io.open("config.json", "w") f:write("{ broken") f:close()
    json.decode = function(s) if s:find("broken") then error("bad json") end return {} end
    Config.Load()
    local b = io.open("config.broken.json", "r")
    check(b ~= nil, "broken config kept as config.broken.json")
    if b then b:close() end
    check(Config.data.enabled == true, "defaults used after a broken config")
end

call("onShutdown")
print(failures == 0 and "PASS full" or ("FAILED: " .. failures))
os.exit(failures == 0 and 0 or 1)
