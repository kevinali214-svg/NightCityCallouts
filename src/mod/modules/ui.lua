-- Street Events :: settings window
-- Drawn only while the CET overlay is open. Nothing here touches the world directly: buttons that
-- start or cancel events go through Core.Defer, so the change happens on the next game update.

local Core = require("modules/core")
local Config = require("modules/config")
local Director = require("modules/director")

local UI = {}

local KIND_COLOR = { info = { 0.8, 0.8, 0.8, 1 }, ok = { 0.4, 0.9, 0.5, 1 }, warn = { 1, 0.8, 0.3, 1 }, error = { 1, 0.4, 0.4, 1 } }

local function Checkbox(label, key, tip)
    local v, pressed = ImGui.Checkbox(label, Config.data[key] == true)
    if pressed then Config.data[key] = v == true Config.Touch() end
    if tip and ImGui.IsItemHovered() then ImGui.SetTooltip(tip) end
end

local function SliderFloat(label, key, fmt, tip)
    local spec = Config.SCHEMA[key]
    local v, changed = ImGui.SliderFloat(label, Config.data[key], spec[2], spec[3], fmt or "%.2f")
    if changed and type(v) == "number" then Config.data[key] = v Config.Touch() end
    if tip and ImGui.IsItemHovered() then ImGui.SetTooltip(tip) end
end

local function SliderInt(label, key, fmt, tip)
    local spec = Config.SCHEMA[key]
    local v, changed = ImGui.SliderInt(label, math.floor(Config.data[key]), spec[2], spec[3], fmt or "%d")
    if changed and type(v) == "number" then Config.data[key] = math.floor(v) Config.Touch() end
    if tip and ImGui.IsItemHovered() then ImGui.SetTooltip(tip) end
end

local function Status()
    local s = Director.Status()
    ImGui.Text("District: " .. tostring(s.district or "unknown"))
    if not Core.inGame then
        ImGui.TextColored(1, 0.8, 0.3, 1, "Load a save to start events.")
    elseif s.blocked then
        ImGui.TextColored(1, 0.8, 0.3, 1, "Paused: " .. s.blocked)
    elseif s.nextIn then
        ImGui.Text(string.format("Next event check in %d s", math.max(0, math.floor(s.nextIn))))
    end
    if #s.active == 0 then
        ImGui.TextDisabled("No event running.")
    else
        for _, ev in ipairs(s.active) do
            ImGui.BulletText(string.format("%s - %s (%d s left)", ev.title, ev.stage, math.max(0, math.floor(ev.left))))
        end
    end
    ImGui.Text(string.format("This session: %d completed, %d failed, %d eddies earned", s.stats.completed, s.stats.failed, s.stats.money))
end

local function General()
    Checkbox("Street events enabled", "enabled", "Turn the whole mod off without uninstalling it. Running events are cleaned up.")
    Checkbox("HUD messages", "notifications", "Show event messages in the game's HUD.")
    Checkbox("Map pins", "mapPins", "Mark events on the map and minimap.")
    Checkbox("No new events while in combat", "suppressInCombat")
end

local function EventTypes()
    Checkbox("Robbery in progress", "eventRobbery", "Thugs are robbing a civilian. Take them down before they get away.")
    Checkbox("Gang fight", "eventGangFight", "Two local gangs shoot it out. Clear the street once the dust settles.")
    Checkbox("Courier job", "eventCourier", "A fixer's runner needs a package delivered across the district.")
end

local function Tuning()
    SliderFloat("Frequency", "frequency", "%.2fx", "How often events start. 1x is roughly one every 4-6 minutes.")
    SliderInt("Cooldown (s)", "cooldown", "%d s", "Minimum quiet time after an event ends.")
    SliderInt("Max active events", "maxActive")
    SliderInt("Time limit (s)", "timeLimit", "%d s", "An event not finished in this time fails and is cleaned up.")
    SliderInt("Spawn distance (m)", "spawnDistance", "%d m")
    SliderFloat("Eddies payout", "moneyMultiplier", "%.2fx")
    SliderFloat("Street cred payout", "credMultiplier", "%.2fx")
end

local function Debug()
    Checkbox("Verbose log", "debugLog", "Write every scheduler decision to live.log.")
    if ImGui.Button("Start robbery now") then Core.Defer("Start robbery", function() Director.ForceStart("robbery") end) end
    ImGui.SameLine()
    if ImGui.Button("Start gang fight now") then Core.Defer("Start gang fight", function() Director.ForceStart("gangfight") end) end
    ImGui.SameLine()
    if ImGui.Button("Start courier now") then Core.Defer("Start courier", function() Director.ForceStart("courier") end) end
    if ImGui.Button("Cancel all events") then Core.Defer("Cancel events", function() Director.CancelAll("cancelled") end) end
    ImGui.SameLine()
    if ImGui.Button("Reset settings") then Config.Reset() end
    ImGui.Separator()
    ImGui.BeginChild("StreetEventsLog", 0, 140, true)
    -- Protected by itself so EndChild always runs.
    local ok, err = pcall(function()
        for i = #Core.log, math.max(1, #Core.log - 40), -1 do
            local line = Core.log[i]
            local c = KIND_COLOR[line.kind] or KIND_COLOR.info
            ImGui.TextColored(c[1], c[2], c[3], c[4], line.t .. "  " .. line.text)
        end
    end)
    ImGui.EndChild()
    if not ok then Core.LogOnce("UI log: " .. tostring(err)) end
end

-- Sections open no ImGui scope of their own (a collapsing header has no End), so a protected call around
-- the header and its contents cannot leave anything open. Children inside protect themselves.
local function Section(title, fn, open)
    local ok, err = pcall(function()
        local flags = open and ImGuiTreeNodeFlags.DefaultOpen or 0
        if ImGui.CollapsingHeader(title, flags) then fn() end
    end)
    if not ok then Core.LogOnce("UI " .. title .. ": " .. tostring(err)) end
end

function UI.Draw()
    pcall(function() ImGui.SetNextWindowSize(420, 0, ImGuiCond.FirstUseEver) end)
    local visible = ImGui.Begin("Street Events " .. Core.version)
    if visible then
        -- Each section is protected by itself, so ImGui.End below always runs.
        Section("Status", Status, true)
        Section("General", General, true)
        Section("Event types", EventTypes, true)
        Section("Frequency and payouts", Tuning, true)
        Section("Debug", Debug, false)
    end
    ImGui.End()
end

return UI
