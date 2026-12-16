-- Night City Callouts :: gang fight
-- Two gangs from the district shoot it out. They leave the player alone while they fight each other;
-- once one side is wiped out, the winners turn on the player. Done when every fighter is down and the
-- player was close enough to have been part of it.

local Core = require("modules/core")
local World = require("modules/world")
local Districts = require("modules/districts")

local GangFight = {
    id = "gangfight",
    title = "Gang fight",
    configKey = "eventGangFight",
    baseMoney = 1500,
    baseCred = 250,
}

local SIDE_GAP = 9          -- metres between the two crews
local PRESENT_DISTANCE = 90 -- the player must be this close when the last one drops
local RETHREAT_EVERY = 5    -- seconds: remind fighters who to shoot, so they do not stand around

local function SpawnSide(ev, gang, center, n)
    local side = {}
    for _ = 1, n do
        local id = World.Spawn(Districts.GangRecord(gang), World.Around(center, 3))
        if id then table.insert(side, id) table.insert(ev.ids, id) end
    end
    return side
end

function GangFight.Start(ev, ctx)
    local spot = World.FindSpot(ctx.player, ctx.distance)
    if not spot then return false, "no walkable ground found nearby" end
    ev.anchor = spot
    ev.gangA = Districts.PickGang(ctx.district)
    ev.gangB = Districts.PickGang(ctx.district, ev.gangA)
    if not ev.gangA or not ev.gangB then return false, "no gangs to pick" end

    local a = math.random() * math.pi * 2
    local ox, oy = math.cos(a) * SIDE_GAP / 2, math.sin(a) * SIDE_GAP / 2
    local posA = World.Around({ x = spot.x + ox, y = spot.y + oy, z = spot.z }, 1)
    local posB = World.Around({ x = spot.x - ox, y = spot.y - oy, z = spot.z }, 1)
    ev.sideA = SpawnSide(ev, ev.gangA, posA, 3)
    ev.sideB = SpawnSide(ev, ev.gangB, posB, 3)
    if #ev.sideA == 0 or #ev.sideB == 0 then return false, "the game refused to spawn one of the gangs" end

    if ctx.pins then
        local pin = World.AddPin(spot, "GangWatchVariant")
        if pin then table.insert(ev.pins, pin) end
    end
    ev.phase, ev.stage = "setup", "gangs arriving"
    ev.playerKills = 0
    Core.Notify(string.format("Gang fight nearby: %s vs %s.", Districts.GangName(ev.gangA), Districts.GangName(ev.gangB)), "info")
    return true
end

local function Standing(ev, list)
    local out = {}
    for _, id in ipairs(list) do if not World.Downed(ev, id) then table.insert(out, id) end end
    return out
end

local function Provoke(attackers, targets)
    if #targets == 0 then return end
    for _, id in ipairs(attackers) do World.Attack(id, Core.Pick(targets)) end
end

-- Kills the player made (counted once per fighter, when it goes down).
local function CountKills(ev)
    ev.counted = ev.counted or {}
    for _, list in ipairs({ ev.sideA, ev.sideB }) do
        for _, id in ipairs(list) do
            local key = tostring(id)
            if not ev.counted[key] and World.Downed(ev, id) then
                ev.counted[key] = true
                if World.PlayerGotThem(id) then ev.playerKills = ev.playerKills + 1 end
            end
        end
    end
end

function GangFight.Update(ev)
    if ev.phase == "setup" then
        if not World.AllReady(ev.ids) then return end
        ev.sideA, ev.sideB = World.Present(ev.sideA), World.Present(ev.sideB)
        if #ev.sideA == 0 or #ev.sideB == 0 then return "failed", "one of the gangs never showed up." end
        for _, a in ipairs(ev.sideA) do
            World.SetAttitude(a, "player", "neutral")
            for _, b in ipairs(ev.sideB) do
                World.SetAttitude(a, b, "hostile")
                World.SetAttitude(b, a, "hostile")
            end
        end
        for _, b in ipairs(ev.sideB) do World.SetAttitude(b, "player", "neutral") end
        Provoke(ev.sideA, ev.sideB)
        Provoke(ev.sideB, ev.sideA)
        ev.phase, ev.lastThreat = "fighting", Core.time
        return
    end

    CountKills(ev)
    local a, b = Standing(ev, ev.sideA), Standing(ev, ev.sideB)

    if ev.phase == "fighting" then
        if #a == 0 or #b == 0 then
            local winners = #a > 0 and a or b
            local gang = #a > 0 and ev.gangA or ev.gangB
            if #winners > 0 then
                for _, id in ipairs(winners) do World.Attack(id, "player") end
                Core.Notify(string.format("%s won the fight. Finish them.", Districts.GangName(gang)), "info")
            end
            ev.phase = "mop up"
        elseif Core.time - ev.lastThreat > RETHREAT_EVERY then
            ev.lastThreat = Core.time
            Provoke(a, b)
            Provoke(b, a)
        end
    end

    local left = #a + #b
    if left == 0 then
        local pos = World.PlayerPos()
        if not pos or Core.Distance(pos, ev.anchor) > PRESENT_DISTANCE then
            return "failed", "the fight ended without you."
        end
        return "completed", "street cleared."
    end
    ev.stage = ev.phase == "fighting" and string.format("%d vs %d", #a, #b) or string.format("%d left", left)
end

---The tracker's objective line.
function GangFight.Objective(ev)
    if ev.phase == "fighting" then return "Gangs fighting  " .. string.upper(ev.stage or ""), ev.anchor end
    if ev.phase == "mop up" then return "Finish the survivors  " .. string.upper(ev.stage or ""), nil end
    return "Reach the gang fight", ev.anchor
end

function GangFight.Payout(ev)
    return GangFight.baseMoney + ev.playerKills * 200, GangFight.baseCred + ev.playerKills * 25
end

return GangFight
