-- Night City Callouts
-- Random encounters around the player in Night City: robberies, gang fights and courier jobs that pay
-- eddies and street cred. Cyber Engine Tweaks mod; spawning needs Codeware.
--
-- Layout:
--   modules/core.lua       shared state, logging, notifications, deferred actions
--   modules/config.lua     settings in config.json (sanitised on load)
--   modules/world.lua      every game call the events need, protected (spawn, despawn, pins, rewards)
--   modules/districts.lua  where the player is and which gangs live there
--   modules/director.lua   decides when and which event starts; runs and cleans up active events
--   modules/events/*.lua   one file per event type
--   modules/hud.lua        the in-world HUD: callout banner, tracker, result toasts (native ink widgets)
--   modules/theme.lua, widgets.lua   the settings window's look (Night City Menu style)
--   modules/ui.lua         the settings window (CET overlay)

local Core = require("modules/core")
local Config = require("modules/config")
local World = require("modules/world")
local Director = require("modules/director")
local Hud = require("modules/hud")
local UI = require("modules/ui")

Core.config = Config
math.randomseed(os.time())

registerForEvent("onInit", function()
    Config.Load()
    Core.Try("init", function()
        World.Init()
        -- A save is loaded / the player leaves to the main menu. Spawns are not persisted, so an event
        -- from before a load must never be carried over.
        ObserveAfter("PlayerPuppet", "OnGameAttached", function()
            Director.OnSessionStart()
        end)
        Observe("QuestTrackerGameController", "OnUninitialize", function()
            if not Core.Player() then Director.OnSessionEnd() end
        end)
    end)
    Core.inGame = Core.Player() ~= nil
    if Core.inGame then Director.OnSessionStart() end
    Core.Log("info", "Night City Callouts " .. Core.version .. " loaded" .. (World.hasCodeware and "" or " (Codeware not found: events are off)"))
end)

registerForEvent("onUpdate", function(dt)
    if type(dt) ~= "number" or dt < 0 or dt > 1 then dt = 0 end
    Core.time = Core.time + dt
    Core.Try("deferred", Core.RunDeferred)
    Core.Try("config", Config.Tick)
    Core.Try("spawns", World.Tick, dt)
    Core.Try("director", Director.Update, dt)
    Core.Try("hud", Hud.Update)
end)

registerForEvent("onOverlayOpen", function() Core.overlayOpen = true end)
registerForEvent("onOverlayClose", function() Core.overlayOpen = false end)

registerForEvent("onDraw", function()
    -- Only when the native HUD could not be set up: the same information in plain overlay windows.
    if Hud.failed then
        local ok, err = pcall(Hud.DrawFallback)
        if not ok then Core.LogOnce("HUD fallback: " .. tostring(err)) end
    end
    if not Core.overlayOpen then return end
    local ok, err = pcall(UI.Draw)
    if not ok then Core.LogOnce("draw: " .. tostring(err)) end
end)

registerForEvent("onShutdown", function()
    -- Reload All Mods / quitting: take everything we spawned with us.
    pcall(Director.CancelAll, "shutdown")
    pcall(Hud.Unload)
    if Config.dirty then pcall(Config.Save) end
end)

registerHotkey("NightCityCalloutsCancel", "Cancel active callouts", function()
    Core.Defer("Cancel events", function() Director.CancelAll("cancelled") end)
end)

return { version = Core.version }
