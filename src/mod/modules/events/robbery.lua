-- Night City Callouts :: robbery in progress
-- Two or three gangers from the district's gangs corner a civilian. When the player comes close the
-- robbers turn on them and the victim runs. Done when every robber is down; the victim surviving pays more.

local Core = require("modules/core")
local World = require("modules/world")
local Districts = require("modules/districts")

local Robbery = {
    id = "robbery",
    title = "Robbery in progress",
    configKey = "eventRobbery",
    baseMoney = 900,
    baseCred = 150,
}

local ENGAGE_DISTANCE = 25   -- metres: the robbers notice the player

function Robbery.Start(ev, ctx)
    local spot = World.FindSpot(ctx.player, ctx.distance)
    if not spot then return false, "no walkable ground found nearby" end
    ev.anchor = spot
    ev.gang = Districts.PickGang(ctx.district)
    ev.robbers = {}

    ev.victim = World.Spawn(Core.Pick(Districts.CIVILIANS), spot)
    if ev.victim then table.insert(ev.ids, ev.victim) end
    for _ = 1, math.random(2, 3) do
        local id = World.Spawn(Districts.GangRecord(ev.gang), World.Around(spot, 3))
        if id then table.insert(ev.robbers, id) table.insert(ev.ids, id) end
    end
    if #ev.robbers == 0 then return false, "the game refused to spawn the robbers" end

    if ctx.pins then
        local pin = World.AddPin(spot, "ClientInDistressVariant")
        if pin then table.insert(ev.pins, pin) end
    end
    ev.phase, ev.stage = "setup", "setting up"
    Core.Notify(string.format("Robbery in progress nearby: %s are mugging someone.", Districts.GangName(ev.gang)), "info")
    return true
end

local function RobbersLeft(ev)
    local n = 0
    for _, id in ipairs(ev.robbers) do
        -- Once seen down it stays down; one never seen down that is not loaded right now still stands.
        if not World.Downed(ev, id) then n = n + 1 end
    end
    return n
end

local function TurnOnPlayer(ev)
    for _, id in ipairs(ev.robbers) do World.Attack(id, "player") end
    if ev.victim then World.Scare(ev.victim, ev.anchor) end
    ev.phase = "fight"
end

function Robbery.Update(ev)
    if ev.phase == "setup" then
        if not World.AllReady(ev.ids) then return end
        -- Keep only those that really appeared; a record the game refused would otherwise never go down.
        ev.robbers = World.Present(ev.robbers)
        if ev.victim and not World.Resolve(ev.victim) then ev.victim = nil end
        if #ev.robbers == 0 then return "failed", "the robbers never showed up." end
        -- The robbers crowd the victim; nobody shoots yet.
        for _, id in ipairs(ev.robbers) do
            if ev.victim then World.SetAttitude(id, ev.victim, "neutral") end
            World.MoveTo(id, World.Around(ev.anchor, 1.5), "Walk")
        end
        ev.phase, ev.stage = "robbing", "robbing"
        return
    end

    local left = RobbersLeft(ev)
    if ev.phase == "robbing" then
        local pos = World.PlayerPos()
        if pos and Core.Distance(pos, ev.anchor) < ENGAGE_DISTANCE then
            TurnOnPlayer(ev)
            Core.Notify("The robbers spotted you.", "info")
        elseif left < #ev.robbers then
            -- Shot from range: the rest fight back.
            TurnOnPlayer(ev)
        end
    end
    if left == 0 then
        ev.victimSaved = ev.victim ~= nil and not World.IsDown(ev.victim, false)
        return "completed", ev.victimSaved and "victim saved." or "robbers down."
    end
    ev.left = left
    if ev.phase == "fight" then ev.stage = string.format("fight (%d left)", left) end
end

---The tracker's objective line.
function Robbery.Objective(ev)
    if ev.phase == "fight" then return string.format("Take down the robbers  %d left", ev.left or 0), nil end
    if ev.phase == "robbing" then return ev.victim and "Save the victim" or "Stop the robbers", ev.anchor end
    return "Reach the robbery", ev.anchor
end
function Robbery.Payout(ev)
    local money = Robbery.baseMoney + #ev.robbers * 150
    local cred = Robbery.baseCred
    if ev.victimSaved then money, cred = math.floor(money * 1.5), cred + 75 end
    return money, cred
end

return Robbery
