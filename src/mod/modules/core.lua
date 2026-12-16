-- Night City Callouts :: core
-- Shared state, safe calls, logging, notifications and player helpers.

local Core = {
    name = "NightCityCallouts",
    version = "0.2.0",
    time = 0,              -- seconds since the mod loaded (advanced in onUpdate)
    inGame = false,        -- a save is loaded and the player exists
    overlayOpen = false,
    log = {},              -- recent lines, newest last (shown in the settings window)
    deferred = {},         -- actions queued from the overlay, run on the next onUpdate
}

local MAX_LOG = 100

-- live.log is readable while playing (CET's own log is buffered). Start it afresh once it gets big.
pcall(function()
    local f = io.open("live.log", "r")
    if not f then return end
    local size = f:seek("end")
    f:close()
    if type(size) == "number" and size > 256 * 1024 then
        local fresh = io.open("live.log", "w")
        if fresh then fresh:close() end
    end
end)

---@param kind "info"|"ok"|"warn"|"error"
function Core.Log(kind, text)
    text = tostring(text)
    table.insert(Core.log, { t = os.date("%H:%M:%S"), kind = kind, text = text })
    if #Core.log > MAX_LOG then table.remove(Core.log, 1) end
    pcall(function()
        local f = io.open("live.log", "a")
        if f then f:write(os.date("%Y-%m-%d %H:%M:%S") .. " " .. kind .. " " .. text .. "\n") f:close() end
    end)
    pcall(function()
        if kind == "error" then spdlog.error("[NightCityCallouts] " .. text) else spdlog.info("[NightCityCallouts] " .. text) end
    end)
end

-- The same error is written once, however many frames it repeats for.
local seen, seenCount = {}, 0
function Core.LogOnce(msg)
    if seen[msg] then return end
    if seenCount >= 200 then seen, seenCount = {}, 0 end
    seen[msg], seenCount = true, seenCount + 1
    Core.Log("error", msg)
end

---Runs fn protected; an error is logged once instead of breaking the frame.
function Core.Try(label, fn, ...)
    local ok, result = pcall(fn, ...)
    if not ok then Core.LogOnce(label .. ": " .. tostring(result)) end
    return ok, result
end

---@return PlayerPuppet?
function Core.Player()
    local ok, player = pcall(Game.GetPlayer)
    if not ok or player == nil then return nil end
    if IsDefined then
        local okD, defined = pcall(IsDefined, player)
        if okD and defined == false then return nil end
    end
    return player
end

---Shows text in the game's HUD (the yellow warning line) and logs it.
function Core.Notify(text, kind)
    Core.Log(kind or "info", text)
    local cfg = Core.config
    if cfg and cfg.data.notifications == false then return end
    local player = Core.Player()
    if player then pcall(function() player:SetWarningMessage(text) end) end
end

---Queues a world-changing action from the overlay for the next game update.
function Core.Defer(label, fn)
    table.insert(Core.deferred, { label = label, fn = fn })
end

function Core.RunDeferred()
    local list = Core.deferred
    Core.deferred = {}
    for _, d in ipairs(list) do Core.Try(d.label, d.fn) end
end

function Core.Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function Core.Distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, (a.z or 0) - (b.z or 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---Picks a key from { key = weight } (weights <= 0 are skipped). nil when nothing has weight.
function Core.Weighted(weights)
    local total = 0
    for _, w in pairs(weights) do if w > 0 then total = total + w end end
    if total <= 0 then return nil end
    local r = math.random() * total
    local last
    for k, w in pairs(weights) do
        if w > 0 then
            last = k
            r = r - w
            if r <= 0 then return k end
        end
    end
    return last
end

function Core.Pick(list)
    if type(list) ~= "table" or #list == 0 then return nil end
    return list[math.random(1, #list)]
end

return Core
