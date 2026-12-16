-- Night City Callouts :: settings window
-- Drawn only while the CET overlay is open, in Night City Menu's look (theme.lua, widgets.lua). Nothing
-- here touches the world directly: buttons that start or cancel events go through Core.Defer, so the
-- change happens on the next game update. While the window is open the HUD shows a live preview.

local Core = require("modules/core")
local Config = require("modules/config")
local Director = require("modules/director")
local Hud = require("modules/hud")
local Theme = require("modules/theme")
local W = require("modules/widgets")

local UI = {}

local KIND_COLOR = { info = { 0.8, 0.8, 0.8, 1 }, ok = { 0.4, 0.9, 0.5, 1 }, warn = { 1, 0.8, 0.3, 1 }, error = { 1, 0.4, 0.4, 1 } }

-- Controls bound to a config key --------------------------------------------------------------------------

local function Switch(label, key, tip)
    local v, changed = W.Switch(key, label, Config.data[key] == true, tip)
    if changed then Config.data[key] = v == true Config.Touch() end
end

local function SliderFloat(label, key, fmt, tip)
    local spec = Config.SCHEMA[key]
    local v, changed = W.SliderFloat(label .. "##" .. key, Config.data[key], spec[2], spec[3], fmt, tip)
    if changed then Config.data[key] = Core.Clamp(v, spec[2], spec[3]) Config.Touch() end
end

local function SliderInt(label, key, fmt, tip)
    local spec = Config.SCHEMA[key]
    local v, changed = W.SliderInt(label .. "##" .. key, Config.data[key], spec[2], spec[3], fmt, tip)
    if changed then Config.data[key] = Core.Clamp(v, spec[2], spec[3]) Config.Touch() end
end

-- Sections ------------------------------------------------------------------------------------------------

local function Status()
    local p = Theme.p
    local s = Director.Status()
    Theme.Text(p.dim, "DISTRICT")
    ImGui.SameLine()
    ImGui.Text(tostring(s.district or "unknown"))
    if not Core.inGame then
        Theme.Text(Theme.hud.amber, "Load a save to start callouts.")
    elseif s.blocked then
        Theme.Text(Theme.hud.amber, "On hold: " .. s.blocked)
    elseif s.nextIn then
        Theme.Text(p.dim, string.format("Next callout check in %d s", math.max(0, math.floor(s.nextIn))))
    end
    if #s.active == 0 then
        Theme.Text(p.dim, "No callout running.")
    else
        for _, ev in ipairs(s.active) do
            Theme.Text(p.accent, string.format("%s  -  %s  (%d s left)", ev.title, ev.stage, math.max(0, math.floor(ev.left))))
        end
    end
    Theme.Text(p.dim, string.format("This session: %d completed, %d failed, %s eddies earned",
        s.stats.completed, s.stats.failed, Director.Thousands(s.stats.money)))
    if Hud.failed then
        Theme.Text(Theme.hud.amber, "In-world HUD unavailable (Codeware?): using overlay windows instead.")
        W.Tooltip(tostring(Hud.reason))
    end
end

local SECTIONS = {
    {
        key = "general", title = "General",
        keys = { "enabled", "notifications", "mapPins", "suppressInCombat" },
        draw = function()
            Switch("Callouts enabled", "enabled", "Turn the whole mod off without uninstalling it. Running callouts are cleaned up.")
            Switch("Messages", "notifications", "Show callout banners and results. Off: the mod stays silent (the tracker still shows).")
            Switch("Map pins", "mapPins", "Mark callouts on the map and minimap with the game's own gig-style pins.")
            Switch("No new callouts in combat", "suppressInCombat", "Hold new callouts back while you are fighting.")
        end,
    },
    {
        key = "hud", title = "In-world HUD", subtitle = "preview while this window is open",
        keys = { "hudEnabled", "hudBanner", "hudTracker", "hudToasts", "hudSounds", "hudScale", "hudOffsetX", "hudOffsetY" },
        draw = function()
            Hud.Preview()   -- only while this section is actually on screen
            Switch("Show the HUD", "hudEnabled", "Banner, tracker and result toasts drawn in the game's own HUD style. Off: plain game messages instead.")
            Switch("Callout banner", "hudBanner", "A banner at the top of the screen when a callout starts: type, district and reward.")
            Switch("Tracker", "hudTracker", "A compact panel under the quest tracker while a callout runs: objective, distance, time left and reward.")
            Switch("Result toasts", "hudToasts", "Shows the eddies and street cred earned, or why a callout failed.")
            Switch("Sounds", "hudSounds", "Play a short game sound with the banner and the result.")
            SliderFloat("Scale", "hudScale", "%.2fx", "Size of the HUD panels. 1x matches the game's own HUD at your resolution.")
            SliderInt("Offset X", "hudOffsetX", "%d", "Moves the panels left (negative) or right, in 1080p pixels (scaled to your screen).")
            SliderInt("Offset Y", "hudOffsetY", "%d", "Moves the panels up (negative) or down, in 1080p pixels (scaled to your screen).")
        end,
    },
    {
        key = "events", title = "Callout types",
        keys = { "eventRobbery", "eventGangFight", "eventCourier" },
        draw = function()
            Switch("Robbery in progress", "eventRobbery", "Thugs are robbing a civilian. Take them down; saving the victim pays more.")
            Switch("Gang fight", "eventGangFight", "Two local gangs shoot it out. Be there and clear the street once the dust settles.")
            Switch("Courier job", "eventCourier", "A fixer's runner needs a package delivered across the district.")
        end,
    },
    {
        key = "tuning", title = "Frequency and payouts",
        keys = { "frequency", "cooldown", "maxActive", "timeLimit", "spawnDistance", "moneyMultiplier", "credMultiplier" },
        draw = function()
            SliderFloat("Frequency", "frequency", "%.2fx", "How often callouts start. 1x is roughly one every 4-6 minutes.")
            SliderInt("Cooldown", "cooldown", "%d s", "Minimum quiet time after a callout starts or ends before the next one.")
            SliderInt("Max active", "maxActive", "%d", "How many callouts may run at the same time.")
            SliderInt("Time limit", "timeLimit", "%d s", "A callout not finished in this time fails and is cleaned up.")
            SliderInt("Spawn distance", "spawnDistance", "%d m", "How far from you a callout is set up.")
            SliderFloat("Eddies payout", "moneyMultiplier", "%.2fx", "Multiplies the eddies every callout pays.")
            SliderFloat("Street cred payout", "credMultiplier", "%.2fx", "Multiplies the street cred every callout pays.")
        end,
    },
}

local function Debug()
    Switch("Verbose log", "debugLog", "Write every scheduler decision to live.log.")
    if W.Button("Start robbery", "Start a robbery near you now, ignoring the timer.") then Core.Defer("Start robbery", function() Director.ForceStart("robbery") end) end
    ImGui.SameLine()
    if W.Button("Start gang fight", "Start a gang fight near you now, ignoring the timer.") then Core.Defer("Start gang fight", function() Director.ForceStart("gangfight") end) end
    ImGui.SameLine()
    if W.Button("Start courier", "Start a courier job near you now, ignoring the timer.") then Core.Defer("Start courier", function() Director.ForceStart("courier") end) end
    if W.Button("Cancel all callouts", "End every running callout without reward and clean up.") then Core.Defer("Cancel events", function() Director.CancelAll("cancelled") end) end
    ImGui.SameLine()
    if W.Button("Reset all settings", "Put every setting back to its default.") then Config.Reset() end
    ImGui.BeginChild("NightCityCalloutsLog", 0, 140, true)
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

-- A card opens no ImGui scope of its own (only Indent/Unindent, balanced in W.EndCard), so a protected
-- call around a card cannot leave anything open; children inside protect themselves.
local function Card(key, title, subtitle, fn, keys)
    local card, reset
    local ok, err = pcall(function()
        card, reset = W.BeginCard(key, title, subtitle, keys and ("Put the " .. string.lower(title) .. " settings back to their defaults.") or nil)
    end)
    if not ok then
        Core.LogOnce("UI " .. title .. ": " .. tostring(err))   -- failed before it indented: nothing to close
        return
    end
    if card and card.err then Core.LogOnce("UI " .. title .. " header: " .. card.err) end
    local ok2, err2 = pcall(fn)
    pcall(W.EndCard, card)
    if reset then Config.ResetKeys(keys) end
    if not ok2 then Core.LogOnce("UI " .. title .. ": " .. tostring(err2)) end
end

function UI.Draw()
    Theme.Push()
    pcall(function() ImGui.SetNextWindowSize(460, 0, ImGuiCond.FirstUseEver) end)
    local visible = ImGui.Begin("Night City Callouts " .. Core.version)
    if visible then
        -- Each card is protected by itself, so ImGui.End below always runs.
        Card("status", "Status", nil, Status, nil)
        for _, s in ipairs(SECTIONS) do Card(s.key, s.title, s.subtitle, s.draw, s.keys) end
        local okH, open = pcall(function() return ImGui.CollapsingHeader("Debug") == true end)
        if okH and open then Card("debug", "Debug", nil, Debug, nil) end
    end
    ImGui.End()
    Theme.Pop()
end

return UI
