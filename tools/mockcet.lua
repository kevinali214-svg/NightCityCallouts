-- Night City Callouts :: mock CET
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
ImGuiCond = { FirstUseEver = 4, Always = 1 }
local function enumTable() local n = 0 return setmetatable({}, { __index = function(t, k) n = n + 1 rawset(t, k, n) return n end }) end
ImGuiCol, ImGuiStyleVar, ImGuiWindowFlags = enumTable(), enumTable(), enumTable()
local styleColors, styleVars = 0, 0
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
    SmallButton = function(label) if press[label] then press[label] = nil return true end return false end,
    InvisibleButton = function(id) if press[id] then press[id] = nil return true end return false end,
    Indent = function() push("indent") end, Unindent = function() pop("indent") end,
    Dummy = function() end, AlignTextToFramePadding = function() end,
    GetCursorScreenPos = function() return 10, 10 end, GetContentRegionAvail = function() return 400, 300 end,
    GetCursorPosX = function() return 10 end, SetCursorPosX = function() end,
    GetTextLineHeight = function() return 16 end, GetFrameHeight = function() return 24 end,
    GetWindowDrawList = function() return {} end,
    ImDrawListAddRectFilled = function() end, ImDrawListAddRect = function() end, ImDrawListAddRectFilledMultiColor = function() end,
    GetColorU32 = function() return 0xFFFFFFFF end,
    PushStyleColor = function() styleColors = styleColors + 1 end,
    PopStyleColor = function(n) styleColors = styleColors - (n or 1) end,
    PushStyleVar = function() styleVars = styleVars + 1 end,
    PopStyleVar = function(n) styleVars = styleVars - (n or 1) end,
    SetNextWindowPos = function() end, SetNextWindowBgAlpha = function() end,
}
function GetDisplayResolution() return W_SCREEN[1], W_SCREEN[2] end
W_SCREEN = { 3440, 1440 }

-- Ink widgets on the HUD layer: every widget records what was set, the layer root keeps its children.
local function Widget(kind)
    local w = { kind = kind, opacity = 1, visible = true, text = "", margin = { 0, 0 }, size = { 0, 0 } }
    w.SetName = function(self, n) self.name = n end
    w.GetName = function(self) return self.name end
    w.SetAnchor = function() end
    w.SetOpacity = function(self, a) maybeThrow("ink") self.opacity = a end
    w.SetVisible = function(self, v) self.visible = v end
    w.SetMargin = function(self, l, t) self.margin = { l, t } end
    w.SetSize = function(self, a, b) self.size = { a, b } end
    w.SetTintColor = function(self, c) self.tint = c end
    w.SetText = function(self, t) self.text = t end
    w.SetFontSize = function(self, n) assert(n == math.floor(n), "font size must be whole") self.fontSize = n end
    w.SetFontFamily = function(self, f) self.font = f end
    w.SetFontStyle = function(self, st) self.style = st end
    w.SetLetterCase = function() end
    w.Reparent = function(self, root) table.insert(root.children, self) end
    return w
end
INK = { root = { children = {} } }
INK.root.RemoveChildByName = function(self, name)
    -- Like the game's: removes the first child of that name only.
    for i = 1, #self.children do if self.children[i].name == name then table.remove(self.children, i) return end end
end
inkText = { new = function() return Widget("text") end }
inkRectangle = { new = function() return Widget("rect") end }
HDRColor = { new = function(t) return t end }
inkEAnchor = { TopLeft = 0 }
textLetterCase = { UpperCase = 1 }
SOUNDS = {}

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
    return { UI_System = { IsInMenu = "IsInMenu" }, PlayerStateMachine = { SceneTier = "SceneTier" },
             PhotoMode = { IsActive = "PhotoActive" }, UIGameData = { Popup_IsShown = "Popup_IsShown" } }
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

-- Codeware spawns asynchronously. Like the real thing, an entity is first in limbo (neither spawned nor
-- spawning nor managed), then spawning, then spawned. Deleting it before it has spawned is treated as
-- the crash seen in game, and so is a burst of CreateEntity calls.
W.clock = 0
local LIMBO, SPAWNING = 0.6, 1.2   -- limbo: managed, but neither spawning nor spawned
-- Streaming stands still while the game is paused: creation progresses on the game clock only.
W.gameClock = 0
local function Phase(e)
    local age = W.gameClock - e.born
    if age < LIMBO then return "limbo" elseif age < SPAWNING then return "spawning" end
    return "spawned"
end
local lastCreateAt = -math.huge
local DES = {
    CreateEntity = function(_, spec)
        maybeThrow("CreateEntity")
        assert(spec.recordID and spec.position, "spec incomplete")
        if W.refuse and W.refuse(spec.recordID.name) then return nil end
        check(W.gameClock - lastCreateAt >= 0.3 - 1e-6, "CreateEntity burst: two spawns " .. string.format("%.2f", W.clock - lastCreateAt) .. " s apart")
        lastCreateAt = W.gameClock
        local h = W.nextHash
        W.nextHash = h + 1
        W.ents[h] = { pos = { x = spec.position.x, y = spec.position.y, z = spec.position.z }, record = spec.recordID.name, born = W.gameClock }
        return { hash = h }
    end,
    DeleteEntity = function(_, id)
        local e = W.ents[id.hash]
        if e and Phase(e) ~= "spawned" then
            check(false, "CRASH: deleted " .. e.record .. " while it was still being created (" .. Phase(e) .. ")")
        end
        W.ents[id.hash] = nil
        return e ~= nil
    end,
    DeleteTagged = function()
        for _, e in pairs(W.ents) do
            if Phase(e) ~= "spawned" then check(false, "CRASH: DeleteTagged hit " .. e.record .. " while it was being created") end
        end
        W.ents = {}
    end,
    GetTaggedIDs = function()
        local out = {}
        for h in pairs(W.ents) do out[#out + 1] = { hash = h } end
        return out
    end,
    IsSpawned = function(_, id) local e = W.ents[id.hash] return e ~= nil and Phase(e) == "spawned" end,
    IsSpawning = function(_, id) local e = W.ents[id.hash] return e ~= nil and Phase(e) == "spawning" end,
    IsManaged = function(_, id) return W.ents[id.hash] ~= nil end,
}

Game = {
    GetInkSystem = function()
        return { GetLayer = function(_, name) assert(name == "inkHUDLayer") return { GetVirtualWindow = function() return INK.root end } end }
    end,
    GetAudioSystem = function() return { Play = function(_, name) table.insert(SOUNDS, name) end } end,
    GetPlayer = function() if W.noPlayer then return nil end return W.playerEnt end,
    GetDynamicEntitySystem = function() return DES end,
    FindEntityByID = function(id)
        maybeThrow("FindEntityByID")
        local e = id and W.ents[id.hash]
        if e and Phase(e) == "spawned" then return Npc(id.hash) end
        return nil
    end,
    GetTimeSystem = function() return { IsPausedState = function() return W.paused end } end,
    GetBlackboardSystem = function() return { Get = function() return { GetBool = function(_, key) return key == "PhotoActive" and W.photo == true end } end } end,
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
    W.clock = clock
    if not W.paused then W.gameClock = W.gameClock + (dt or 0.1) end
    call("onUpdate", dt or 0.1)
    if draw ~= false then
        call("onDraw")
        check(#stack == 0, "ImGui left " .. #stack .. " scopes open")
        check(styleColors == 0 and styleVars == 0, "ImGui style pushes balanced (" .. styleColors .. " colours, " .. styleVars .. " vars)")
        stack, styleColors, styleVars = {}, 0, 0
    end
end

local function frames(n, dt) for _ = 1, n do frame(dt) end end

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
-- The fake entity behind a spawn slot (or EntityID).
local function E(x)
    local id = type(x) == "table" and x.slot and x.id or x
    return id and W.ents[id.hash]
end

-- Load ------------------------------------------------------------------------------------------------
local ok, err = pcall(dofile, MOD .. "/init.lua")
check(ok, "init.lua failed to load: " .. tostring(err))
if not ok then print("FAILED") os.exit(1) end
call("onInit")
call("onOverlayOpen")
frames(20)

local Director = require("modules/director")
local World = require("modules/world")
local Config = require("modules/config")
check(Config.data.enabled == true, "config defaults loaded")
if not CHAOS then
    check(#Director.active == 0 and Director.Status().district == "Watson", "status shows the district before any event (" .. tostring(Director.Status().district) .. ")")
end

if CHAOS then
    -- Random failures everywhere: just run a lot of frames with every event forced, and press every button.
    for round = 1, 30 do
        for _, b in ipairs({ "Start robbery", "Start gang fight", "Start courier", "Cancel all callouts", "Reset all settings" }) do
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
press["Start robbery"] = true
frames(30)   -- spawns are queued: one every 0.35 s, then half a second to appear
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
    for _, id in ipairs(ev.robbers) do E(id).dead = true end
    frames(5)
    check(#Director.active == 0, "robbery finished")
    check(Director.stats.completed == 1, "robbery counted as completed")
    check(W.money > 0 and W.cred > 0, "robbery paid out")
    check(count(W.ents) == 0, "robbery cleaned up its NPCs")
    check(count(W.pins) == 0, "robbery removed its pin")
end

-- Gang fight -----------------------------------------------------------------------------------------
local money0 = W.money
press["Start gang fight"] = true
frames(50)
ev = Director.active[1]
check(ev and ev.type == "gangfight", "gang fight started")
if ev then
    check(ev.gangA ~= ev.gangB, "two different gangs")
    check(ev.phase == "fighting", "gang fight reached fighting (is " .. tostring(ev.phase) .. ")")
    for _, id in ipairs(ev.sideB) do E(id).dead = true end
    frames(5)
    check(ev.phase == "mop up", "winners turn on the player")
    for _, id in ipairs(ev.sideA) do E(id).dead = true end
    W.player.x, W.player.y = ev.anchor.x, ev.anchor.y
    frames(5)
    check(#Director.active == 0 and W.money > money0, "gang fight completed and paid")
    check(count(W.ents) == 0 and count(W.pins) == 0, "gang fight cleaned up")
end

-- Courier ---------------------------------------------------------------------------------------------
money0 = W.money
press["Start courier"] = true
frames(30)
ev = Director.active[1]
check(ev and ev.type == "courier" and ev.phase == "pickup", "courier waiting for pickup")
if ev then
    local r = E(ev.runner).pos
    W.player.x, W.player.y, W.player.z = r.x + 1, r.y, r.z
    frames(3)
    check(ev.phase == "deliver" and ev.drop ~= nil, "package picked up")
    W.player.x, W.player.y = ev.drop.x + 40, ev.drop.y
    frames(25)
    check(ev.recipient ~= nil and E(ev.recipient) ~= nil, "recipient spawned near the drop")
    -- Ambushers (if any) go down; walk to the recipient.
    for _, id in ipairs(ev.ambushers or {}) do if E(id) then E(id).dead = true end end
    local rp = E(ev.recipient).pos
    W.player.x, W.player.y, W.player.z = rp.x + 1, rp.y, rp.z
    frames(5)
    check(#Director.active == 0 and W.money > money0, "courier delivered and paid")
    check(count(W.ents) == 0 and count(W.pins) == 0, "courier cleaned up")
end

-- Timeout ---------------------------------------------------------------------------------------------
local failed0 = Director.stats.failed
press["Start robbery"] = true
frames(5)
check(#Director.active == 1, "robbery for timeout started")
frames(Config.data.timeLimit * 10 + 20)
check(#Director.active == 0 and Director.stats.failed == failed0 + 1, "event times out")
check(count(W.ents) == 0 and count(W.pins) == 0, "timed-out event cleaned up")

-- Pause holds the clock ----------------------------------------------------------------------------------
press["Start courier"] = true
frames(5)
ev = Director.active[1]
if ev then
    W.paused = true
    frames(Config.data.timeLimit * 10 + 50)
    check(#Director.active == 1, "event survives a long pause")
    W.paused = false
end
press["Cancel all callouts"] = true
frames(40)   -- whatever was still being created is deleted once it has spawned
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
press["Cancel all callouts"] = true
frames(3)
press["Start robbery"] = true
frames(30)
ev = Director.active[1]
if ev then
    W.player.x, W.player.y = ev.anchor.x + 5, ev.anchor.y
    frames(3)
    local first = ev.robbers[1]
    E(first).dead = true
    frames(3)
    W.ents[first.id.hash] = nil   -- body streamed out
    for i = 2, #ev.robbers do E(ev.robbers[i]).dead = true end
    frames(5)
    check(#Director.active == 0 and Director.stats.completed >= 4, "robbery completes after a body streamed out")
end

-- A recipient the game refuses: one try, no spawn spam, and reaching the drop still completes.
press["Start courier"] = true
frames(30)
ev = Director.active[1]
if ev and ev.type == "courier" then
    local r = E(ev.runner).pos
    W.player.x, W.player.y, W.player.z = r.x + 1, r.y, r.z
    frames(3)
    local civ = {}
    for _, c in ipairs(require("modules/districts").CIVILIANS) do civ[c] = true end
    W.refuse = function(name) return civ[name] end
    W.player.x, W.player.y = ev.drop.x + 40, ev.drop.y
    local before = W.nextHash
    frames(40)
    check(W.nextHash - before <= 2, "refused recipient is not retried every tick (" .. (W.nextHash - before) .. " spawns)")
    for _, id in ipairs(ev.ambushers or {}) do if E(id) then E(id).dead = true end end
    W.player.x, W.player.y, W.player.z = ev.drop.x + 2, ev.drop.y, ev.drop.z
    frames(130)
    check(#Director.active == 0 and ev.done, "courier completes at the drop when no recipient could spawn")
    W.refuse = nil
else
    check(false, "courier for refused-recipient test started")
end

-- Turning the mod off and on while an event fills the only slot: the scheduler must come back.
Config.data.cooldown = 30
press["Start robbery"] = true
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
press["Cancel all callouts"] = true
frames(3)

-- Disabling cleans up; save gone cleans up ---------------------------------------------------------------
Config.data.enabled = false
frames(5)
check(#Director.active == 0, "turning the mod off ends events")
frames(30)   -- NPCs still being created are deleted once they have spawned
check(count(W.ents) == 0, "turning the mod off cleans up")
Config.data.enabled = true
press["Start robbery"] = true
frames(5)
W.noPlayer = true
frames(5)
check(#Director.active == 0, "leaving to the main menu ends events")
W.noPlayer = false
frames(5)

-- The Status line knows the district before any event, and while the mod is turned off (v0.1.0 showed
-- the fallback until an event started).
do
    press["Cancel all callouts"] = true
    Config.data.enabled = false
    frames(60)
    check(Director.Status().district == "Watson", "status shows the district while turned off (" .. tostring(Director.Status().district) .. ")")
    Config.data.enabled = true
end

-- The v0.1.0 crash ---------------------------------------------------------------------------------------
-- (The asynchronous DES above flags deleting an entity that is still being created, and CreateEntity
-- bursts, as failures; these scenarios are what happened in game.)
press["Cancel all callouts"] = true
frames(10)

-- A courier's runner is still in limbo on the first ticks: the event must wait, not fail and delete it.
local failedBefore = Director.stats.failed
press["Start courier"] = true
frames(4)
check(#Director.active == 1 and Director.stats.failed == failedBefore, "courier waits for a runner that is still spawning")

-- Three debug starts in a row (what the user did): spawns stay spaced, and a fourth is refused.
Config.data.maxActive = 3
press["Start robbery"] = true
frame()
press["Start gang fight"] = true
frame()
frame()   -- a button press runs on the next update
check(#Director.active == 3, "three events running (" .. #Director.active .. ")")
press["Start robbery"] = true
frame()
check(#Director.active == 3, "a start past max active is refused")
-- Cancel while most of those NPCs are queued or still being created.
press["Cancel all callouts"] = true
frames(2)
frames(200)
check(count(W.ents) == 0, "everything cancelled mid-spawn is deleted once safe (" .. count(W.ents) .. " left)")
local q, g = World.Pending()
check(q == 0 and g == 0, "spawn queue and graveyard empty")

-- Reload All Mods (shutdown, then a fresh init) while a gang fight is still spawning.
press["Start gang fight"] = true
frames(8)
call("onShutdown")
call("onInit")
frames(400)
check(count(W.ents) == 0, "reload mid-spawn: everything deleted once safe (" .. count(W.ents) .. " left)")

-- Cancel right after a start, then sit in the pause menu: nothing is deleted while being created.
press["Start robbery"] = true
frames(6)
press["Cancel all callouts"] = true
frames(2)
W.paused = true
frames(300)
W.paused = false
frames(300)
check(count(W.ents) == 0, "cancel then pause: everything deleted once safe (" .. count(W.ents) .. " left)")

-- A courier starts, then the player sits on the map for 30 s while the runner is still being created:
-- on return the event must still wait for the runner (not fail and delete it mid-creation).
press["Start courier"] = true
frames(6)   -- runner created, still in limbo
local failedBeforePause = Director.stats.failed
W.paused = true
frames(300)
W.paused = false
frames(40)
check(Director.stats.failed == failedBeforePause and #Director.active == 1, "courier survives a long pause during spawning")
press["Cancel all callouts"] = true
frames(40)

-- The user's settings, then 15 minutes of play: never two starts inside the cooldown.
Config.data.frequency, Config.data.cooldown, Config.data.timeLimit, Config.data.spawnDistance, Config.data.maxActive = 2, 120, 600, 48, 3
Config.Touch()
local starts, lastSeen = {}, Director.lastStart
for _ = 1, 9000 do
    frame(0.1, false)
    if Director.lastStart ~= lastSeen then lastSeen = Director.lastStart table.insert(starts, lastSeen) end
end
check(#starts >= 2, "events start with the user's settings (" .. #starts .. " in 15 min)")
for i = 2, #starts do
    check(starts[i] - starts[i - 1] >= 120 - 1e-6, string.format("starts %.0f s apart (cooldown 120)", starts[i] - starts[i - 1]))
end
press["Cancel all callouts"] = true
frames(200)
check(count(W.ents) == 0, "cleaned up after the long run")

-- In-world HUD ------------------------------------------------------------------------------------------
do
    local Hud = require("modules/hud")
    local Core = require("modules/core")
    local function Wd(name)
        local found, n = nil, 0
        for _, w in ipairs(INK.root.children) do if w.name == name then found, n = w, n + 1 end end
        return found or { visible = false, opacity = 0, text = "", margin = { 0, 0 }, size = { 0, 0 } }, n
    end
    local function shown(name) local w = Wd(name) return w.visible and w.opacity > 0.5 end

    press["Cancel all callouts"] = true
    frames(200)
    Config.data.maxActive = 3
    call("onOverlayClose")
    frames(80)   -- the settings preview and any old toast are gone
    check(not shown("ncc_t_title") and not shown("ncc_b_title"), "HUD empty with no callout and the overlay closed")

    -- A widget left behind by an earlier load of the mod is replaced, not doubled.
    Hud.Unload()
    local stale = inkText.new() stale:SetName("ncc_t_title") stale:Reparent(INK.root)
    local s0 = #SOUNDS
    Director.ForceStart("robbery")
    check(#Director.active == 1, "robbery for the HUD test started")
    frames(8)
    check(Hud.State().built and not Hud.failed, "HUD widgets built on the HUD layer")
    check(select(2, Wd("ncc_t_title")) == 1, "a leftover widget of ours was removed before building")
    check(shown("ncc_b_title") and Wd("ncc_b_title").text == "Robbery in progress", "callout banner shows the event (" .. Wd("ncc_b_title").text .. ")")
    check(Wd("ncc_b_label").text:find("NEW CALLOUT", 1, true) ~= nil and Wd("ncc_b_sub").text:find("street cred", 1, true) ~= nil, "banner shows district and reward")
    check(Wd("ncc_b_title").font and Wd("ncc_b_title").font:find("raj.inkfontfamily", 1, true), "HUD text uses the game's Rajdhani font")
    check(#SOUNDS > s0, "banner played a sound")
    check(Wd("ncc_b_bg").opacity <= 0.35, "banner backing stays faint (" .. Wd("ncc_b_bg").opacity .. ")")
    local b = Wd("ncc_b_bg")
    check(math.abs(b.margin[1] + b.size[1] / 2 - 1720) <= 2, "banner centred on a 3440 x 1440 screen")
    frames(20)
    check(shown("ncc_t_title") and Wd("ncc_t_obj").text ~= "", "tracker shows the objective (" .. Wd("ncc_t_obj").text .. ")")
    check(Wd("ncc_t_time").text:match("^%d%d:%d%d$") ~= nil, "tracker shows time left (" .. Wd("ncc_t_time").text .. ")")
    local t = Wd("ncc_t_bg")
    check(t.margin[1] + t.size[1] <= 3440 and t.margin[1] > 2400, "tracker sits on the right of a 21:9 screen (x " .. t.margin[1] .. ")")
    check(Wd("ncc_t_bg").opacity <= 0.35, "tracker backing stays faint")
    -- 16:9 too
    W_SCREEN = { 1920, 1080 }
    frames(2)
    t = Wd("ncc_t_bg")
    check(t.margin[1] + t.size[1] <= 1920 and t.margin[1] > 1200 and t.size[2] < 1080 / 4, "tracker placed and sized for 1920 x 1080")
    W_SCREEN = { 3440, 1440 }

    -- Hidden whenever the game's HUD is (menus, map, inventory, photo mode, scenes).
    W.paused = true
    frames(10)
    check(not shown("ncc_t_title") and not shown("ncc_b_title"), "HUD hidden while a menu is open")
    W.paused = false
    frames(10)
    check(shown("ncc_t_title"), "HUD back after the menu")
    W.photo = true
    frames(10)
    check(not shown("ncc_t_title"), "HUD hidden in photo mode")
    W.photo = false
    frames(10)
    Config.data.hudTracker = false
    frames(10)
    check(not shown("ncc_t_title"), "tracker switch hides the tracker")
    Config.data.hudTracker = true
    frames(10)

    -- Result toast.
    local ev = Director.active[1]
    check(ev ~= nil, "robbery still running for the toast test")
    if ev then
        local money0 = W.money
        W.player.x, W.player.y = ev.anchor.x + 5, ev.anchor.y
        frames(5)
        for _, id in ipairs(ev.robbers) do E(id).dead = true end
        frames(25)
        check(shown("ncc_b_title") and Wd("ncc_b_label").text == "CALLOUT COMPLETE", "completion toast shown (" .. Wd("ncc_b_label").text .. ")")
        check(Wd("ncc_b_sub").text:find("€$", 1, true) and Wd("ncc_b_sub").text:find("street cred", 1, true), "toast shows eddies and street cred (" .. Wd("ncc_b_sub").text .. ")")
        check(not shown("ncc_t_title"), "tracker gone once the callout ended")
        local paid = Director.Thousands(W.money - money0)
        check(Wd("ncc_b_sub").text:find("+€$ " .. paid, 1, true) ~= nil, "toast shows the eddies actually paid (" .. paid .. ")")
    end
    frames(80)
    check(not shown("ncc_b_title"), "toast fades out")

    -- A banner raised behind a menu is shown once the menu closes, not lost.
    W.paused = true
    Director.ForceStart("courier")
    frames(80)
    W.paused = false
    frames(5)
    check(shown("ncc_b_title") and Wd("ncc_b_title").text == "Courier job", "banner raised during a menu shows afterwards")
    -- Courier: the countdown bar starts again from full when pickup extends the deadline.
    local cev = Director.active[1]
    check(cev and cev.type == "courier", "courier for the bar test")
    if cev then
        frames(30)
        cev.deadline = Core.time + 20   -- almost out of time before pickup
        frames(5)
        check(Hud.State().tracker.frac < 0.2, "bar low before pickup")
        local r = E(cev.runner).pos
        W.player.x, W.player.y, W.player.z = r.x + 1, r.y, r.z
        frames(5)
        check(cev.phase == "deliver" and Hud.State().tracker.frac > 0.95, "bar full again after pickup (" .. tostring(Hud.State().tracker.frac) .. ")")
        check(Hud.State().tracker.objective:find("Deliver the package", 1, true) and Hud.State().tracker.objective:find(" M$"), "tracker objective with distance (" .. Hud.State().tracker.objective .. ")")
    end
    Director.CancelAll("cancelled")
    frames(80)

    -- HUD off: plain game messages instead, nothing drawn.
    Config.data.hudEnabled = false
    W.lastMessage = nil
    Director.ForceStart("gangfight")
    frames(30)
    check(not shown("ncc_t_title") and not shown("ncc_b_title"), "nothing drawn with the HUD off")
    Director.CancelAll("cancelled")
    frames(2)
    check(W.lastMessage and W.lastMessage:find("cancelled", 1, true), "HUD off: result goes to the game's warning line")
    Config.data.hudEnabled = true
    frames(40)

    -- Reload All Mods takes the widgets off the HUD.
    call("onShutdown")
    local ours = 0
    for _, w in ipairs(INK.root.children) do if tostring(w.name):sub(1, 4) == "ncc_" then ours = ours + 1 end end
    check(ours == 0, "unloading removes every HUD widget (" .. ours .. " left)")
    call("onInit")
    frames(10)

    -- No Codeware ink: ImGui fallback, logged, no errors.
    local savedText = inkText
    inkText = nil
    Hud.OnSession()
    local drawn0 = Hud.fallbackDrawn or 0
    Director.ForceStart("robbery")
    frames(30)
    check(Hud.failed, "without ink the HUD reports the fallback")
    check((Hud.fallbackDrawn or 0) > drawn0, "the overlay fallback draws the tracker")
    local left = 0
    for _, w in ipairs(INK.root.children) do if tostring(w.name):sub(1, 4) == "ncc_" then left = left + 1 end end
    check(left == 0, "a failed build leaves no half-made widgets (" .. left .. ")")
    inkText = savedText
    Director.CancelAll("cancelled")
    Hud.OnSession()
    frames(60)

    -- Settings window: live preview and a section reset.
    call("onOverlayOpen")
    frames(3)
    check(shown("ncc_t_title") and Wd("ncc_t_label").text:find("PREVIEW", 1, true), "settings window shows a HUD preview")
    Config.data.hudScale, Config.data.hudOffsetX, Config.data.frequency = 1.4, 120, 2
    press["RESET##hud"] = true
    frames(2)
    check(Config.data.hudScale == 1.0 and Config.data.hudOffsetX == 0 and Config.data.frequency == 2, "HUD section reset touches only its own settings")
    Config.data.frequency = 1
    call("onOverlayClose")
    frames(10)
end

-- Config: the verbose log is off for new players; a value an older build saved is kept.
do
    os.remove("config.json")
    Config.Load()
    check(Config.data.debugLog == false and Config.data.configVersion == 1, "a new install starts with the verbose log off")
    local f = io.open("config.json", "w") f:write('{"debugLog":true}') f:close()
    Config.Load()
    check(Config.data.debugLog == true and Config.data.configVersion == 1, "a 0.1.x config keeps its verbose log setting")
    f = io.open("config.json", "w") f:write('{"debugLog":false,"configVersion":1}') f:close()
    Config.Load()
    check(Config.data.debugLog == false, "a saved choice is kept")
end

-- Unticked settings survive a save (v0.1.0 turned every false back on).
Config.data.eventCourier, Config.data.mapPins = false, false
Config.Save()
Config.Load()
check(Config.data.eventCourier == false and Config.data.mapPins == false, "unticked settings stay unticked after save and load")
Config.data.eventCourier, Config.data.mapPins = true, true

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
