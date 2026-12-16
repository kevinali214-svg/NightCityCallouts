-- Night City Callouts :: world
-- Every game call the events make, in one place and protected. Events never hold entity handles:
-- they keep EntityIDs and look the handle up again with World.Resolve each time.
--
-- Game API names were checked against this patch (CET 1.38.1 + Codeware); where a call is only
-- inferred and not yet seen working in game, the comment says so.

local Core = require("modules/core")

local World = {
    hasCodeware = false,
    TAG = "NightCityCallouts",
    LEGACY_TAGS = { "StreetEvents" },   -- the mod's name up to 0.1.0: swept too, never used for new spawns
}

-- Basics -----------------------------------------------------------------------------------------------

---The EntityID behind a spawn slot (nil until it is created), or the value itself.
local function Id(x)
    if type(x) == "table" and x.slot then return x.id end
    return x
end
World.Id = Id

local function DES()
    local ok, sys = pcall(function() return Game.GetDynamicEntitySystem() end)
    if ok and sys ~= nil then return sys end
    return nil
end

function World.Init()
    World.hasCodeware = DES() ~= nil
    if not World.hasCodeware then Core.Log("warn", "Codeware's DynamicEntitySystem was not found: no events can spawn.") end
end

function World.Available()
    if not World.hasCodeware then World.hasCodeware = DES() ~= nil end
    return World.hasCodeware
end

function World.Resolve(id)
    id = Id(id)
    if id == nil then return nil end
    local ok, ent = pcall(function() return Game.FindEntityByID(id) end)
    if not ok or ent == nil then return nil end
    if IsDefined then
        local ok2, defined = pcall(IsDefined, ent)
        if ok2 and defined == false then return nil end
    end
    return ent
end

function World.PlayerPos()
    local player = Core.Player()
    if not player then return nil end
    local ok, p = pcall(function() return player:GetWorldPosition() end)
    if not ok or p == nil then return nil end
    return { x = p.x, y = p.y, z = p.z }
end

local function Vec(p) return Vector4.new(p.x, p.y, p.z, 1) end

-- Player state (used to hold events back) --------------------------------------------------------------

local pausedAt, pausedValue = -1, false
function World.Paused()
    local now = os.clock()
    if now - pausedAt < 0.1 then return pausedValue end
    pausedAt = now
    local paused = false
    pcall(function() paused = Game.GetTimeSystem():IsPausedState() == true end)
    if not paused then
        pcall(function()
            local defs = GetAllBlackboardDefs()
            paused = Game.GetBlackboardSystem():Get(defs.UI_System):GetBool(defs.UI_System.IsInMenu) == true
        end)
    end
    pausedValue = paused
    return paused
end

function World.InCombat()
    local player = Core.Player()
    if not player then return false end
    local ok, r = pcall(function() return player:IsInCombat() end)
    return ok and r == true
end

function World.InVehicle()
    local player = Core.Player()
    if not player then return false end
    local ok, v = pcall(function() return player:GetMountedVehicle() end)
    return ok and v ~= nil
end

function World.Heat()
    local ok, h = pcall(function() return Game.GetScriptableSystemsContainer():Get("PreventionSystem"):GetHeatStageAsInt() end)
    return (ok and type(h) == "number") and h or 0
end

---True during a dialogue / quest scene or a braindance (running events wait while this is true).
function World.InScene()
    local player = Core.Player()
    if not player then return false end
    -- Scene tier 1 is free play; higher tiers are dialogue / quest scenes (inferred from gamePSMHighLevel).
    local okT, tier = pcall(function()
        return player:GetPlayerStateMachineBlackboard():GetInt(GetAllBlackboardDefs().PlayerStateMachine.SceneTier)
    end)
    if okT and type(tier) == "number" and tier > 1 then return true end
    local okB, bd = pcall(function() return Game.GetScriptableSystemsContainer():Get("BraindanceSystem"):GetIsInBraindance() end)
    return okB and bd == true
end

---Why no event may start right now, or nil. Cheap enough for a few calls per second.
function World.BlockedReason(suppressInCombat)
    local player = Core.Player()
    if not player then return "no save loaded" end
    if World.Paused() then return "game paused" end
    if suppressInCombat and World.InCombat() then return "you are in combat" end
    if World.Heat() > 0 then return "the police are after you" end
    if World.InScene() then return "a scene or braindance is playing" end
    local okW, inWorkspot = pcall(function() return Game.GetWorkspotSystem():IsActorInWorkspot(player) end)
    if okW and inWorkspot == true then return "you are busy (sitting, using something)" end
    return nil
end

-- Positions --------------------------------------------------------------------------------------------

---Walkable ground under (or just below) a point, or nil. Same lookup Night City Menu uses.
function World.GroundAt(pos, maxDrop)
    local ok, point = pcall(function()
        return Game.GetNavigationSystem():GetNearestNavmeshPointBelowOnlyHumanNavmesh(Vector4.new(pos.x, pos.y, pos.z + 1.0, 1), 1.0, 5)
    end)
    if not ok or point == nil then return nil end
    local okXyz, x, y, z = pcall(function() return point.x, point.y, point.z end)
    if not okXyz or type(x) ~= "number" or type(z) ~= "number" then return nil end
    if x == 0 and y == 0 and z == 0 then return nil end
    if math.abs(z - pos.z) > (maxDrop or 6) then return nil end
    return { x = x, y = y, z = z }
end

---A walkable point `distance` metres from `center` in a random direction, or nil after several tries.
---Prefers points the player is not looking straight at, so spawns pop in less visibly.
function World.FindSpot(center, distance, tries)
    local facing
    pcall(function()
        local f = Core.Player():GetWorldForward()
        facing = math.atan2(f.y, f.x)
    end)
    for _ = 1, (tries or 10) do
        local angle = math.random() * math.pi * 2
        if facing then
            -- Behind or to the side of where the player looks (within about 125 degrees of straight behind).
            angle = facing + math.pi + (math.random() - 0.5) * math.pi * 1.4
        end
        local d = distance * (0.8 + math.random() * 0.4)
        local probe = { x = center.x + math.cos(angle) * d, y = center.y + math.sin(angle) * d, z = center.z }
        local spot = World.GroundAt(probe)
        if spot then return spot end
    end
    return nil
end

---A point near `pos` (within `radius`), on the ground when possible.
function World.Around(pos, radius)
    for _ = 1, 4 do
        local a, d = math.random() * math.pi * 2, math.random() * radius
        local spot = World.GroundAt({ x = pos.x + math.cos(a) * d, y = pos.y + math.sin(a) * d, z = pos.z }, 3)
        if spot then return spot end
    end
    return { x = pos.x, y = pos.y, z = pos.z }
end

-- Spawning ---------------------------------------------------------------------------------------------
-- Spawns are queued. World.Spawn returns a slot at once and the entity is created later, from
-- World.Tick, one every SPAWN_GAP seconds (a burst of CreateEntity calls is how a crash looked in game).
-- Every World function takes a slot or an EntityID.
--
-- Codeware creates entities asynchronously, and what it reports in between is not certain: right after
-- CreateEntity an id may be "managed" (or nothing at all) without being "spawning" or "spawned" yet.
-- So, until a slot has once been seen spawned, anything short of "spawned" counts as still being created
-- for READY_TIMEOUT seconds. An entity is deleted only when it is spawned, or when it was spawned before
-- and has streamed out, or when it has been ours for DELETE_WAIT seconds without being "spawning".
-- Deleting one that is still being created is the likely cause of the crash seen in v0.1.0.

local SPAWN_GAP = 0.35      -- seconds between two CreateEntity calls
local READY_TIMEOUT = 12    -- seconds after creation a spawn may take before an event gives up on it
local DELETE_WAIT = 15      -- seconds after which a never-spawned (but not spawning) entity may be deleted

local GIVE_UP = 120         -- seconds a graveyard entry may wait (stuck "spawning") before it is left to the next sweep

-- Every age above is measured on this clock, which only runs while the game does (not paused, a save
-- loaded): a long look at the map must not make an entity still being created look old.
World.clock = 0

local queue = {}            -- slots waiting for CreateEntity, oldest first
local graveyard = {}        -- { id, created, seenReady } waiting to be deleted safely
local lastCreate = -math.huge
World.stats = { created = 0, failed = 0, deleted = 0 }

---Queues a spawn of `record` at `pos`. Returns a slot (an id comes later), or nil without Codeware.
function World.Spawn(record, pos, yawDeg)
    if not DES() or type(record) ~= "string" or type(pos) ~= "table" then return nil end
    local slot = { slot = true, record = record, pos = { x = pos.x, y = pos.y, z = pos.z }, yaw = yawDeg or math.random(0, 359) }
    table.insert(queue, slot)
    return slot
end

local function Create(slot)
    local sys = DES()
    slot.createdAt = World.clock
    if not sys then slot.failed = true return end
    local ok, id = pcall(function()
        local spec = DynamicEntitySpec.new()
        spec.recordID = TweakDBID.new(slot.record)
        spec.position = Vec(slot.pos)
        spec.orientation = EulerAngles.ToQuat(EulerAngles.new(0, 0, slot.yaw))
        spec.tags = { World.TAG }
        spec.persistState = false   -- nothing of ours ends up in save files
        spec.persistSpawn = false
        spec.alwaysSpawned = false
        spec.spawnInView = true
        return sys:CreateEntity(spec)
    end)
    if not ok or id == nil then
        slot.failed = true
        World.stats.failed = World.stats.failed + 1
        Core.LogOnce("Spawn " .. tostring(slot.record) .. " refused: " .. tostring(ok and "no id" or id))
        return
    end
    slot.id = id
    World.stats.created = World.stats.created + 1
    if Core.config and Core.config.data.debugLog then Core.Log("info", "Spawned " .. slot.record) end
end

---Codeware's own view of an EntityID: "ready", "spawning", "streamed" (managed, not spawned) or "none".
local function RawState(id)
    local sys = DES()
    if not sys or id == nil then return "none" end
    local okS, spawned = pcall(function() return sys:IsSpawned(id) end)
    if okS and spawned == true then return "ready" end
    local okP, pending = pcall(function() return sys:IsSpawning(id) end)
    if okP and pending == true then return "spawning" end
    local okM, managed = pcall(function() return sys:IsManaged(id) end)
    if okM and managed == true then return "streamed" end
    return "none"
end

---"queued", "spawning", "ready", "streamed" (spawned before, now out of range) or "gone".
function World.SpawnState(x)
    if type(x) == "table" and x.slot then
        if x.failed or (x.cancelled and not x.id) then return "gone" end
        if not x.id then return "queued" end
        local st = RawState(x.id)
        if st == "ready" then x.seenReady = true return "ready" end
        if st == "spawning" then return "spawning" end
        -- Never seen spawned yet: still being created, whatever else Codeware says, for a while.
        if not x.seenReady and World.clock - (x.createdAt or 0) < READY_TIMEOUT then return "spawning" end
        return st == "none" and "gone" or st
    end
    local st = RawState(x)
    return st == "none" and "gone" or st
end

---Deletes an entity safely: a queued one is just dropped, a created one waits in the graveyard until
---it is safe to delete.
function World.Despawn(x)
    if x == nil then return end
    local entry = { created = World.clock, seenReady = false }
    if type(x) == "table" and x.slot then
        x.cancelled = true
        if not x.id then return end
        if x.id and RawState(x.id) == "ready" then x.seenReady = true end
        entry.id, entry.created, entry.seenReady = x.id, x.createdAt or World.clock, x.seenReady == true
    else
        entry.id = x
    end
    table.insert(graveyard, entry)
end

local function Delete(id)
    local sys = DES()
    if sys then pcall(function() sys:DeleteEntity(id) end) end
    World.stats.deleted = World.stats.deleted + 1
end

---"delete" now, "wait", or "drop" (nothing left to delete).
local function Verdict(g)
    local st = RawState(g.id)
    if st == "ready" then return "delete" end
    local age = World.clock - g.created
    if st == "spawning" then                     -- never while Codeware is creating it
        if age > GIVE_UP then return "drop" end  -- stuck: leave it to the next session / mod load sweep
        return "wait"
    end
    local old = age > DELETE_WAIT
    if st == "streamed" then
        if g.seenReady or old then return "delete" end
        return "wait"
    end
    if old then return "drop" end                -- "none" for a long time: nothing there to delete
    return "wait"
end

---Deletes everything this mod spawned (a save was loaded, or the mod is unloading). Queued spawns are
---dropped. Spawned entities go at once; anything that might still be being created is handed to the
---graveyard, or, when the mod is unloading (`unloading`), left alone: nothing is persisted, and the
---next sweep (the next session or mod load) takes it.
function World.DespawnAll(unloading)
    for _, slot in ipairs(queue) do slot.cancelled = true end
    queue = {}
    local sys = DES()
    if not sys then graveyard = {} return end
    -- Everything tagged as ours, including what an earlier load of the mod (before Reload All Mods) made.
    local ids, anyTagged = {}, false
    for _, tag in ipairs({ World.TAG, unpack(World.LEGACY_TAGS) }) do
        local okT, tagged = pcall(function() return sys:GetTaggedIDs(CName.new(tag)) end)
        if okT and type(tagged) == "table" then
            anyTagged = true
            if tag ~= World.TAG and #tagged > 0 then
                Core.LogOnce("Found NPCs from the old Street Events mod. If mods\\StreetEvents is still installed, delete it: the two must not run together.")
            end
            for _, id in ipairs(tagged) do table.insert(ids, { id = id, created = World.clock, seenReady = false }) end
        end
    end
    if not anyTagged then
        for _, g in ipairs(graveyard) do table.insert(ids, g) end
    end
    graveyard = {}
    for _, g in ipairs(ids) do
        if RawState(g.id) == "ready" then
            Delete(g.id)
        elseif not unloading then
            table.insert(graveyard, g)
        end
    end
end

local graveTick = 0
---Called every update: creates the next queued spawn and deletes what is safe to delete.
function World.Tick(dt)
    -- Nothing is created or deleted, and no age grows, while paused or with no save loaded (main menu,
    -- loading): the next session's sweep picks up whatever is left.
    if World.Paused() or not Core.inGame or not Core.Player() then return end
    World.clock = World.clock + (dt or 0)
    if #queue > 0 and World.clock - lastCreate >= SPAWN_GAP then
        local slot = table.remove(queue, 1)
        if not slot.cancelled then
            lastCreate = World.clock
            Create(slot)
        end
    end
    graveTick = graveTick + (dt or 0)
    if #graveyard == 0 or graveTick < 0.25 then return end
    graveTick = 0
    for i = #graveyard, 1, -1 do
        local g = graveyard[i]
        local verdict = Verdict(g)
        if verdict == "delete" then
            Delete(g.id)
            table.remove(graveyard, i)
        elseif verdict == "drop" then
            table.remove(graveyard, i)
        end
    end
end

function World.Pending()
    return #queue, #graveyard
end
---True once no slot is queued or still being created (one that never comes is given up on after
---READY_TIMEOUT seconds). Whatever made it is then used.
function World.AllReady(ids)
    for _, x in ipairs(ids) do
        local st = World.SpawnState(x)
        if st == "queued" then return false end
        if st == "spawning" then
            local created = type(x) == "table" and x.createdAt or nil
            if not created or World.clock - created < READY_TIMEOUT then return false end
        end
    end
    return true
end

---Ids from `ids` whose entity exists and is loaded right now.
function World.Present(ids)
    local out = {}
    for _, id in ipairs(ids) do if World.Resolve(id) then table.insert(out, id) end end
    return out
end

---Like IsDown, but remembered per event: once seen down, an NPC stays down even after its body
---streams out or is cleaned up (a missing one that was never seen down still counts as standing).
function World.Downed(ev, id)
    ev.downed = ev.downed or {}
    local key = tostring(id)
    if ev.downed[key] then return true end
    if World.IsDown(id, false) then ev.downed[key] = true return true end
    return false
end
---True when the NPC is dead, defeated or unconscious. A missing (despawned) NPC counts as down only if
---`missingIsDown` is set.
function World.IsDown(id, missingIsDown)
    local npc = World.Resolve(id)
    if not npc then return missingIsDown == true end
    local ok, down = pcall(function()
        if npc:IsDead() then return true end
        if ScriptedPuppet.IsDefeated(npc) then return true end
        if ScriptedPuppet.IsUnconscious(npc) then return true end
        return false
    end)
    return ok and down == true
end

---True when the player killed or last hit this NPC (inferred: GetKiller / GetLastHitInstigator).
function World.PlayerGotThem(id)
    local npc, player = World.Resolve(id), Core.Player()
    if not npc or not player then return false end
    local ok, r = pcall(function()
        local mine = player:GetEntityID().hash
        for _, getter in ipairs({ "GetKiller", "GetLastHitInstigator" }) do
            local okG, who = pcall(function() return npc[getter](npc) end)
            if okG and who ~= nil then
                local okH, h = pcall(function() return who:GetEntityID().hash end)
                if okH and h == mine then return true end
            end
        end
        return false
    end)
    return ok and r == true
end

function World.Position(id)
    local ent = World.Resolve(id)
    if not ent then return nil end
    local ok, p = pcall(function() return ent:GetWorldPosition() end)
    if not ok or p == nil then return nil end
    return { x = p.x, y = p.y, z = p.z }
end

-- Attitudes and behaviour ------------------------------------------------------------------------------

local ATT = { friendly = "AIA_Friendly", neutral = "AIA_Neutral", hostile = "AIA_Hostile" }

---Sets how NPC `a` sees `b` (an EntityID or the string "player").
function World.SetAttitude(aId, bId, attitude)
    local a = World.Resolve(aId)
    local b = bId == "player" and Core.Player() or World.Resolve(bId)
    if not a or not b then return false end
    local ok = pcall(function()
        a:GetAttitudeAgent():SetAttitudeTowards(b:GetAttitudeAgent(), EAIAttitude[ATT[attitude]])
    end)
    return ok
end

---Makes NPC `a` go after `b` (an EntityID or "player"): hostile, and told about the threat.
function World.Attack(aId, bId)
    if not World.SetAttitude(aId, bId, "hostile") then return false end
    local a = World.Resolve(aId)
    local b = bId == "player" and Core.Player() or World.Resolve(bId)
    pcall(function() TargetTrackingExtension.InjectThreat(a, b) end)
    return true
end

---Puts an NPC into the given attitude group (so it is not friends with its own record's gang).
function World.SetGroup(id, group)
    local npc = World.Resolve(id)
    if not npc then return false end
    return pcall(function() npc:GetAttitudeAgent():SetAttitudeGroup(CName.new(group)) end)
end

---Scares an NPC: a Terror stim around it (unverified on Codeware spawns), then a sprint away from `from`.
function World.Scare(id, from)
    local npc = World.Resolve(id)
    if not npc then return end
    pcall(function() npc:GetStimBroadcasterComponent():TriggerSingleBroadcast(npc, gamedataStimType.Terror, 10.0) end)
    local here = World.Position(id)
    if here and from then
        local dx, dy = here.x - from.x, here.y - from.y
        local len = math.max(0.1, math.sqrt(dx * dx + dy * dy))
        World.MoveTo(id, World.Around({ x = here.x + dx / len * 30, y = here.y + dy / len * 30, z = here.z }, 4), "Sprint")
    end
end

---Walks / sprints an NPC to a position (AIMoveToCommand, as used in Night City Menu).
function World.MoveTo(id, pos, movement)
    local npc = World.Resolve(id)
    if not npc then return false end
    return pcall(function()
        local dest = NewObject("WorldPosition")
        dest:SetVector4(dest, Vec(pos))
        local spec = NewObject("AIPositionSpec")
        spec:SetWorldPosition(spec, dest)
        local cmd = NewObject("handle:AIMoveToCommand")
        cmd.movementTarget = spec
        cmd.rotateEntityTowardsFacingTarget = false
        cmd.ignoreNavigation = false
        cmd.desiredDistanceFromTarget = 1
        cmd.movementType = movement or "Walk"
        cmd.finishWhenDestinationReached = true
        npc:GetAIControllerComponent():SendCommand(cmd)
    end)
end

-- Map pins ---------------------------------------------------------------------------------------------

---Registers a map/minimap pin. Returns its id or nil. (MappinData from Lua: not yet seen in game.)
function World.AddPin(pos, variant)
    local ok, id = pcall(function()
        local data = MappinData.new()
        data.mappinType = TweakDBID.new("Mappins.DefaultStaticMappin")
        -- The game's own gig-style pins where this patch has them, the plain marker otherwise.
        data.variant = gamedataMappinVariant[variant or "ExclamationMarkVariant"] or gamedataMappinVariant.ExclamationMarkVariant
        data.visibleThroughWalls = true
        data.active = true
        return Game.GetMappinSystem():RegisterMappin(data, Vec(pos))
    end)
    if not ok then Core.LogOnce("Map pin failed: " .. tostring(id)) return nil end
    return id
end

function World.MovePin(pinId, pos)
    if pinId == nil then return end
    pcall(function() Game.GetMappinSystem():SetMappinPosition(pinId, Vec(pos)) end)
end

function World.RemovePin(pinId)
    if pinId == nil then return end
    pcall(function() Game.GetMappinSystem():UnregisterMappin(pinId) end)
end

-- Rewards ----------------------------------------------------------------------------------------------

function World.GiveMoney(amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    local player = Core.Player()
    if not player then return false end
    local ok, err = pcall(function()
        Game.GetTransactionSystem():GiveItem(player, ItemID.FromTDBID(TweakDBID.new("Items.money")), amount)
    end)
    if not ok then Core.LogOnce("Paying eddies failed: " .. tostring(err)) end
    return ok
end

---Street cred experience (PlayerDevelopmentData.AddExperience; inferred call shape, see README).
function World.GiveStreetCred(amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    local player = Core.Player()
    if not player then return false end
    local ok, err = pcall(function()
        local data = PlayerDevelopmentSystem.GetInstance(player):GetDevelopmentData(player)
        data:AddExperience(amount, gamedataProficiencyType.StreetCred, telemetryLevelGainReason.Gameplay)
    end)
    if not ok then Core.LogOnce("Giving street cred failed: " .. tostring(err)) end
    return ok
end

return World
