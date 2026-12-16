-- Night City Callouts :: courier job
-- A runner nearby hands the player a package to take across town. Meet the runner, then deliver to
-- the recipient at the marker. Sometimes a gang waits at the drop. Pays by the distance covered.

local Core = require("modules/core")
local World = require("modules/world")
local Districts = require("modules/districts")

local Courier = {
    id = "courier",
    title = "Courier job",
    configKey = "eventCourier",
    baseMoney = 600,
    baseCred = 200,
}

local PICKUP_RADIUS = 4       -- metres from the runner to take the package
local HANDOFF_RADIUS = 5      -- metres from the recipient to hand it over
local DROP_FALLBACK = 12      -- metres from the drop point when no recipient could be spawned
local RECIPIENT_STREAM = 150  -- metres: the recipient is only spawned once the player is this close
local MIN_TRIP, MAX_TRIP = 350, 800
local AMBUSH_CHANCE = 0.3
local PAY_PER_METRE = 1.5

local function Flat(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

local function Pin(ev, pos, variant)
    if not ev.pinsOn then return end
    if ev.pin then
        World.RemovePin(ev.pin)
        for i = #ev.pins, 1, -1 do if ev.pins[i] == ev.pin then table.remove(ev.pins, i) end end
    end
    ev.pin = World.AddPin(pos, variant)
    if ev.pin then table.insert(ev.pins, ev.pin) end
end

function Courier.Start(ev, ctx)
    -- The runner stands close: a courier job is offered, not stumbled into across the street.
    local spot = World.FindSpot(ctx.player, math.min(ctx.distance, 25))
    if not spot then return false, "no walkable ground found nearby" end
    ev.anchor = spot
    ev.pinsOn = ctx.pins
    ev.district = ctx.district
    ev.runner = World.Spawn(Core.Pick(Districts.CIVILIANS), spot)
    if not ev.runner then return false, "the game refused to spawn the runner" end
    table.insert(ev.ids, ev.runner)
    Pin(ev, spot, "CourierVariant")
    ev.phase, ev.stage = "setup", "runner arriving"
    Core.Notify("A runner needs a courier. Meet them at the marker.", "info")
    return true
end

local function PickDrop(from)
    local a = math.random() * math.pi * 2
    local d = MIN_TRIP + math.random() * (MAX_TRIP - MIN_TRIP)
    return { x = from.x + math.cos(a) * d, y = from.y + math.sin(a) * d, z = from.z }, d
end

local function Ambush(ev)
    local gang = Districts.PickGang(ev.district)
    ev.ambushers = {}
    for _ = 1, 2 do
        local id = World.Spawn(Districts.GangRecord(gang), World.Around(ev.drop, 12))
        if id then table.insert(ev.ambushers, id) table.insert(ev.ids, id) end
    end
    ev.ambushAt = Core.time
    ev.ambushGang = gang
end

function Courier.Update(ev)
    local pos = World.PlayerPos()
    if not pos then return end

    if ev.phase == "setup" then
        if not World.AllReady(ev.ids) then return end
        if not World.Resolve(ev.runner) then return "failed", "the runner never showed up." end
        ev.phase, ev.stage = "pickup", "meet the runner"
        return
    end

    if ev.phase == "pickup" then
        if World.IsDown(ev.runner, false) then return "failed", "your contact got flatlined." end
        local runnerPos = World.Position(ev.runner) or ev.anchor
        if Core.Distance(pos, runnerPos) < PICKUP_RADIUS then
            ev.drop, ev.trip = PickDrop(pos)
            -- The trip may take the player well away from where it started: no "left the area" check.
            ev.anchor = nil
            ev.deadline = Core.time + math.max(ev.deadline - Core.time, 0) + ev.trip / 6 + 60
            World.MoveTo(ev.runner, World.Around(runnerPos, 15), "Walk")
            Pin(ev, ev.drop, "CourierVariant")
            ev.phase = "deliver"
            Core.Notify(string.format("Package picked up. Deliver it %d m away, at the marker.", math.floor(ev.trip)), "info")
        end
        return
    end

    if ev.phase == "deliver" then
        local dist = Flat(pos, ev.drop)
        ev.stage = string.format("deliver (%d m)", math.floor(dist))

        -- Near the drop: find real ground there now that it is streamed in, and spawn the recipient.
        -- Tried once only: a refused spawn must not be retried (and re-rolled for an ambush) every tick.
        if not ev.recipientTried and dist < RECIPIENT_STREAM then
            ev.recipientTried = true
            local ground = World.GroundAt({ x = ev.drop.x, y = ev.drop.y, z = pos.z }, 40)
            if ground then ev.drop = ground Pin(ev, ground, "CourierVariant") end
            ev.recipient = World.Spawn(Core.Pick(Districts.CIVILIANS), ev.drop)
            if ev.recipient then table.insert(ev.ids, ev.recipient) end
            ev.recipientAt = Core.time
            if math.random() < AMBUSH_CHANCE then Ambush(ev) end
        end

        if ev.ambushers and ev.ambushAt and World.AllReady(ev.ambushers) then
            for _, id in ipairs(World.Present(ev.ambushers)) do World.Attack(id, "player") end
            Core.Notify(string.format("%s were waiting at the drop.", Districts.GangName(ev.ambushGang)), "warn")
            ev.ambushAt = nil
        end

        if ev.recipient and World.IsDown(ev.recipient, false) then return "failed", "the recipient got flatlined." end
        local recipientPos = ev.recipient and World.Position(ev.recipient)
        if recipientPos and Core.Distance(pos, recipientPos) < HANDOFF_RADIUS then
            return "completed", "package delivered."
        end
        -- No recipient (refused, or not spawned after a while): reaching the drop point is enough.
        if not recipientPos and ev.recipientAt and Core.time - ev.recipientAt > 10 and dist < DROP_FALLBACK then
            return "completed", "package dropped off."
        end
    end
end

function Courier.Payout(ev)
    return Courier.baseMoney + math.floor((ev.trip or 0) * PAY_PER_METRE), Courier.baseCred
end

---The tracker's objective line.
function Courier.Objective(ev)
    if ev.phase == "deliver" then return "Deliver the package", ev.drop end
    if ev.phase == "pickup" then return "Meet the runner", World.Position(ev.runner) or ev.anchor end
    return "Runner on the way", ev.anchor
end

return Courier
