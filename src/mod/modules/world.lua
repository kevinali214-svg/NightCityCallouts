-- Street Events :: world
-- Every game call the events make, in one place and protected. Events never hold entity handles:
-- they keep EntityIDs and look the handle up again with World.Resolve each time.
--
-- Game API names were checked against this patch (CET 1.38.1 + Codeware); where a call is only
-- inferred and not yet seen working in game, the comment says so.

local Core = require("modules/core")

local World = {
    hasCodeware = false,
    TAG = "StreetEvents",
}

-- Basics -----------------------------------------------------------------------------------------------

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

---Asks Codeware to spawn a record. Returns the EntityID (the entity appears a moment later) or nil.
function World.Spawn(record, pos, yawDeg)
    local sys = DES()
    if not sys then return nil end
    local ok, id = pcall(function()
        local spec = DynamicEntitySpec.new()
        spec.recordID = TweakDBID.new(record)
        spec.position = Vec(pos)
        spec.orientation = EulerAngles.ToQuat(EulerAngles.new(0, 0, yawDeg or math.random(0, 359)))
        spec.tags = { World.TAG }
        spec.persistState = false   -- nothing of ours ends up in save files
        spec.persistSpawn = false
        spec.alwaysSpawned = false
        spec.spawnInView = true
        return sys:CreateEntity(spec)
    end)
    if not ok then Core.LogOnce("Spawn " .. tostring(record) .. " failed: " .. tostring(id)) return nil end
    return id
end

function World.Despawn(id)
    local sys = DES()
    if not sys or id == nil then return end
    pcall(function() sys:DeleteEntity(id) end)
end

---Deletes everything this mod ever spawned (session start, shutdown, "cancel all").
function World.DespawnAll()
    local sys = DES()
    if not sys then return end
    pcall(function() sys:DeleteTagged(CName.new(World.TAG)) end)
end

---"spawning" while Codeware is still creating it, "ready" when it exists, "gone" when it never will.
function World.SpawnState(id)
    local sys = DES()
    if not sys or id == nil then return "gone" end
    local okS, spawned = pcall(function() return sys:IsSpawned(id) end)
    if okS and spawned == true then return "ready" end
    local okP, pending = pcall(function() return sys:IsSpawning(id) end)
    if okP and pending == true then return "spawning" end
    -- Streamed out (player drove away) counts as still there: the director's distance check handles it.
    local okM, managed = pcall(function() return sys:IsManaged(id) end)
    if okM and managed == true then return "streamed" end
    return "gone"
end

---True once every id has spawned, or `timeout` seconds after `since` (whatever made it by then is used).
function World.AllReady(ids, since, timeout)
    if Core.time - since > (timeout or 10) then return true end
    for _, id in ipairs(ids) do
        if World.SpawnState(id) == "spawning" then return false end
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
    local key = tostring(id.hash or id)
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
        data.variant = gamedataMappinVariant[variant or "ExclamationMarkVariant"]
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
