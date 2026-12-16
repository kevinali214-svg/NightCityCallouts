-- Night City Callouts :: in-world HUD
-- Native ink widgets on the game's HUD layer (through Codeware), so they render with the game and stay up
-- while the CET overlay is closed:
--   * a callout banner when an event starts, and the result toast when it ends (one "notice" slot);
--   * a compact tracker on the right, under the game's quest tracker, while an event runs.
-- Look and motion follow the shared spec of the Night City mods (see theme.lua for the colours).
--
-- Rules carried over from Night City Menu's picture module (measured there in game):
--   * the HUD layer's window is laid out in screen pixels, so everything is placed with margins in pixels
--     and sized by the screen height (1080p design units x screen/1080 x the HUD scale setting);
--   * widgets are only touched from the game update, never while the overlay is drawing;
--   * every widget has a fixed name, and old ones of that name are removed before building, so a
--     Reload All Mods never leaves a second copy on screen.
-- Animation is tweened here (opacity, position, bar fill): Lua cannot get callbacks from the game's own
-- animation proxies, and per-frame tweening is the pattern known to work.
-- If ink cannot be set up, a plain ImGui fallback draws the same information (Hud.DrawFallback).

local Core = require("modules/core")
local Config = require("modules/config")
local World = require("modules/world")
local Theme = require("modules/theme")

local Hud = {
    failed = false,     -- ink could not be set up: the ImGui fallback is used
    reason = nil,
    built = false,
}

local FONT = "base\\gameplay\\gui\\fonts\\raj\\raj.inkfontfamily"
local FADE = 0.2                -- seconds for fade / slide in and out
local NOTICE_TIME = 4.5         -- seconds a banner or toast stays up
local SEGMENTS = 20             -- countdown bar segments

local C = Theme.hud
local BLACK = { 0, 0, 0, 1 }

-- State ---------------------------------------------------------------------------------------------------

local root = nil
local E = {}                    -- widgets by name: { w = widget, kind, cache = {} }
local ORDER = {}                -- names in creation order (for removal)

local notices = {}              -- queued notices: { kind, label, title, sub, color }
local notice = nil              -- the one showing: + born, alpha
local tracker = nil             -- model from the director, or nil
local trackerShown = { alpha = 0, frac = 1, slide = 1, pulseAt = -math.huge, key = nil }
local noticeAlpha = 0
local previewUntil = -math.huge
local lastVisible = nil

local function Now() return os.clock() end

-- Widget helpers ------------------------------------------------------------------------------------------

local function Color(c, a)
    return HDRColor.new({ Red = c[1], Green = c[2], Blue = c[3], Alpha = 1.0 * (a or 1) })
end

local function Layer()
    local system = nil
    pcall(function() system = Game.GetInkSystem() end)
    if system == nil then error("the game's UI system is not available (Codeware missing?)") end
    local r = system:GetLayer(CName.new("inkHUDLayer")):GetVirtualWindow()
    if r == nil then error("the HUD layer has no window") end
    return r
end

local function Make(kind, name)
    local w
    if kind == "text" then
        w = inkText.new()
        w:SetFontFamily(FONT)
        pcall(function() w:SetLetterCase(textLetterCase.UpperCase) end)
    else
        w = inkRectangle.new()
    end
    w:SetName(CName.new(name))
    pcall(function() w:SetAnchor(inkEAnchor.TopLeft) end)
    w:SetOpacity(0)
    w:SetVisible(false)
    w:Reparent(root, -1)
    E[name] = { w = w, kind = kind, cache = {} }
    table.insert(ORDER, name)
end

-- Cached setters: a value is only sent to the game when it changed.
local function Place(name, x, y, wdt, hgt)
    local e = E[name]
    if not e then return end
    local c = e.cache
    x, y, wdt, hgt = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(wdt + 0.5), math.floor(hgt + 0.5)
    if c.x ~= x or c.y ~= y then e.w:SetMargin(x, y, 0, 0) c.x, c.y = x, y end
    if c.wd ~= wdt or c.ht ~= hgt then e.w:SetSize(wdt, hgt) c.wd, c.ht = wdt, hgt end
end

local function Alpha(name, a)
    local e = E[name]
    if not e then return end
    a = math.floor(a * 100 + 0.5) / 100
    if e.cache.a ~= a then
        e.w:SetOpacity(a)
        local vis = a > 0.005
        if e.cache.vis ~= vis then e.w:SetVisible(vis) e.cache.vis = vis end
        e.cache.a = a
    end
end

local function Tint(name, c, a)
    local e = E[name]
    if not e then return end
    local key = string.format("%.3f%.3f%.3f%.2f", c[1], c[2], c[3], (c[4] or 1) * (a or 1))
    if e.cache.tint ~= key then e.w:SetTintColor(Color(c, (c[4] or 1) * (a or 1))) e.cache.tint = key end
end

local function Text(name, s, size, style)
    local e = E[name]
    if not e then return end
    local c = e.cache
    if c.s ~= s then e.w:SetText(s) c.s = s end
    size = math.max(8, math.floor(size + 0.5))
    if c.size ~= size then e.w:SetFontSize(size) c.size = size end
    if style and c.style ~= style then
        pcall(function() e.w:SetFontStyle(CName.new(style)) end)
        c.style = style
    end
end

-- Building ------------------------------------------------------------------------------------------------

local SPEC = {
    -- banner / toast
    { "rect", "ncc_b_bg" }, { "rect", "ncc_b_line" }, { "rect", "ncc_b_bar" },
    { "rect", "ncc_b_brk1" }, { "rect", "ncc_b_brk2" },
    { "text", "ncc_b_label" }, { "text", "ncc_b_title" }, { "text", "ncc_b_sub" },
    -- tracker
    { "rect", "ncc_t_bg" }, { "rect", "ncc_t_line" }, { "rect", "ncc_t_brk1" }, { "rect", "ncc_t_brk2" },
    { "text", "ncc_t_label" }, { "text", "ncc_t_title" }, { "text", "ncc_t_obj" },
    { "text", "ncc_t_time" }, { "text", "ncc_t_reward" }, { "text", "ncc_t_more" },
}
for i = 1, SEGMENTS do table.insert(SPEC, { "rect", "ncc_t_seg" .. i }) end

---Removes every widget of ours from the HUD layer, including ones left by an earlier load of the mod.
local function RemoveAll(r)
    if not r then return end
    for _, s in ipairs(SPEC) do
        -- Removes one child per call; a few tries also clear copies from several earlier loads.
        for _ = 1, 3 do pcall(function() r:RemoveChildByName(CName.new(s[2])) end) end
    end
end

local function Build()
    if Hud.built or Hud.failed then return Hud.built end
    local ok, err = pcall(function()
        root = Layer()
        RemoveAll(root)
        E, ORDER = {}, {}
        for _, s in ipairs(SPEC) do Make(s[1], s[2]) end
    end)
    if ok then
        Hud.built = true
        Core.Log("info", "HUD: " .. #ORDER .. " widgets added to the game's HUD layer")
    else
        Hud.failed = true
        Hud.reason = tostring(err)
        Core.Log("warn", "HUD: native widgets could not be set up (" .. tostring(err) .. "); using the overlay fallback")
        pcall(RemoveAll, root)
        E, ORDER, root = {}, {}, nil
    end
    return ok
end

---Takes our widgets off the HUD (mod unloading, save loaded). They are built again when needed.
function Hud.Unload()
    pcall(RemoveAll, root)
    E, ORDER, root = {}, {}, nil
    Hud.built = false
    notice, notices, noticeAlpha = nil, {}, 0
    trackerShown.alpha = 0
end

function Hud.OnSession()
    Hud.Unload()
    Hud.failed, Hud.reason = false, nil     -- a new session may have what the last one lacked
    tracker = nil
end

-- What to show --------------------------------------------------------------------------------------------

---Queues a banner (kind "start") or result toast ("done" / "fail").
function Hud.Notice(kind, label, title, sub)
    local color = (kind == "done" and C.cyan) or (kind == "fail" and C.amber) or C.red
    table.insert(notices, { kind = kind, label = label, title = title, sub = sub, color = color })
    if #notices > 4 then table.remove(notices, 1) end
end

---Whether the player's switches allow a notice of this kind to show.
local function Allowed(n)
    if n.kind == "start" then return Config.data.hudBanner == true end
    return Config.data.hudToasts == true
end

---The tracker model, or nil when no event runs. Set by the director a few times a second.
function Hud.SetTracker(model)
    tracker = model
end

---Asked for every frame by the settings window while it is open: shows sample widgets to tune against.
function Hud.Preview()
    previewUntil = Now() + 0.3
end

local SOUNDS = { start = "ui_phone_sms", done = "ui_loot_cash_picking", fail = "ui_hacking_access_denied" }

function Hud.PlaySound(kind)
    if not Config.data.hudSounds then return end
    local name = SOUNDS[kind]
    if not name then return end
    local ok = pcall(function() Game.GetAudioSystem():Play(CName.new(name)) end)
    if not ok then
        pcall(function() GameObject.PlaySoundEvent(Core.Player(), CName.new(name)) end)
    end
end

---Whether the game's HUD is up (no menu, map, photo mode, scene, braindance, popup or loading).
local visAt, visValue = -1, false
local function GameHudVisible()
    local now = Now()
    if now - visAt < 0.1 then return visValue end
    visAt = now
    local v = Core.Player() ~= nil and not World.Paused() and not World.InScene()
    if v then
        pcall(function()
            local defs = GetAllBlackboardDefs()
            local bbs = Game.GetBlackboardSystem()
            if bbs:Get(defs.PhotoMode):GetBool(defs.PhotoMode.IsActive) then v = false end
        end)
    end
    if v then
        pcall(function()
            local defs = GetAllBlackboardDefs()
            if Game.GetBlackboardSystem():Get(defs.UIGameData):GetBool(defs.UIGameData.Popup_IsShown) then v = false end
        end)
    end
    visValue = v
    return v
end
Hud.GameHudVisible = GameHudVisible

-- Layout --------------------------------------------------------------------------------------------------

local function Screen()
    local w, h = 1920, 1080
    pcall(function()
        local sw, sh = GetDisplayResolution()
        if tonumber(sw) and tonumber(sh) and sw > 100 and sh > 100 then w, h = sw, sh end
    end)
    return w, h
end

---Pixels per 1080p design unit, and the user's offset in pixels.
local function Scale()
    local sw, sh = Screen()
    local k = sh / 1080 * (Config.data.hudScale or 1)
    local u = sh / 1080
    return k, (Config.data.hudOffsetX or 0) * u, (Config.data.hudOffsetY or 0) * u, sw, sh
end

local function ease(t) t = Core.Clamp(t, 0, 1) return 1 - (1 - t) * (1 - t) end

local SAMPLE_TRACKER = {
    key = "preview", label = "CALLOUT // PREVIEW", title = "Robbery in progress", objective = "Save the victim  48 m",
    frac = 0.62, left = 112, reward = "€$ 1,350   +150 street cred", more = 0,
}
local SAMPLE_NOTICE = { kind = "start", label = "NEW CALLOUT // PREVIEW", title = "Gang fight", sub = "Reward  €$ 1,500   +250 street cred", color = C.red }

local function Bracket(prefix, x2, y2, k, color, a)
    local len, th = 14 * k, math.max(1, 2 * k)
    Place(prefix .. "1", x2 - len, y2 - th, len, th)
    Place(prefix .. "2", x2 - th, y2 - len, th, len)
    Tint(prefix .. "1", color) Tint(prefix .. "2", color)
    Alpha(prefix .. "1", a * 0.8) Alpha(prefix .. "2", a * 0.8)
end

local function LayoutNotice(n, a, slide, k, ox, oy, sw)
    local W_, H_ = 540 * k, 94 * k
    local x = (sw - W_) / 2 + ox
    local y = 150 * k + oy - (1 - slide) * 14 * k
    Place("ncc_b_bg", x, y, W_, H_) Tint("ncc_b_bg", BLACK) Alpha("ncc_b_bg", a * 0.30)
    Place("ncc_b_line", x, y, W_, math.max(1, 2 * k)) Tint("ncc_b_line", n.color) Alpha("ncc_b_line", a)
    Place("ncc_b_bar", x, y, math.max(2, 3 * k), H_) Tint("ncc_b_bar", n.color) Alpha("ncc_b_bar", a)
    Bracket("ncc_b_brk", x + W_, y + H_, k, n.color, a)
    Place("ncc_b_label", x + 18 * k, y + 9 * k, W_ - 30 * k, 20 * k)
    Text("ncc_b_label", n.label or "", 15 * k, "Semi-Bold") Tint("ncc_b_label", n.color) Alpha("ncc_b_label", a)
    Place("ncc_b_title", x + 18 * k, y + 27 * k, W_ - 30 * k, 36 * k)
    Text("ncc_b_title", n.title or "", 32 * k, "Semi-Bold") Tint("ncc_b_title", C.text) Alpha("ncc_b_title", a)
    Place("ncc_b_sub", x + 18 * k, y + 64 * k, W_ - 30 * k, 22 * k)
    Text("ncc_b_sub", n.sub or "", 17 * k, "Medium") Tint("ncc_b_sub", n.kind == "fail" and C.amber or C.cyan) Alpha("ncc_b_sub", a)
end

local function Clock(s)
    s = math.max(0, math.floor(s + 0.5))
    return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

local function LayoutTracker(m, a, slide, k, ox, oy, sw, now)
    local W_, H_ = 310 * k, 114 * k
    local x = sw - 56 * k - W_ + ox + (1 - slide) * 24 * k
    local y = 330 * k + oy
    -- A short flash of the frame when a new event begins.
    local pulse = 1 - Core.Clamp((now - trackerShown.pulseAt) / 0.6, 0, 1)
    Place("ncc_t_bg", x, y, W_, H_) Tint("ncc_t_bg", BLACK) Alpha("ncc_t_bg", a * (0.24 + 0.10 * pulse))
    Place("ncc_t_line", x, y, math.max(1, 2 * k), H_) Tint("ncc_t_line", C.red) Alpha("ncc_t_line", a)
    Bracket("ncc_t_brk", x + W_, y + H_, k, C.red, a)
    Place("ncc_t_label", x + 12 * k, y + 6 * k, W_ - 20 * k, 18 * k)
    Text("ncc_t_label", m.label or "CALLOUT", 13 * k, "Semi-Bold") Tint("ncc_t_label", C.red) Alpha("ncc_t_label", a)
    Place("ncc_t_title", x + 12 * k, y + 22 * k, W_ - 20 * k, 26 * k)
    Text("ncc_t_title", m.title or "", 21 * k, "Semi-Bold") Tint("ncc_t_title", C.text) Alpha("ncc_t_title", a)
    Place("ncc_t_obj", x + 12 * k, y + 48 * k, W_ - 20 * k, 20 * k)
    Text("ncc_t_obj", m.objective or "", 15 * k, "Medium") Tint("ncc_t_obj", C.cyan) Alpha("ncc_t_obj", a)

    -- Segmented countdown bar; the fill eases to its value. Amber under a quarter, red under a tenth
    -- (with a slow, smooth pulse).
    local frac = trackerShown.frac
    local barColor = C.cyan
    if frac < 0.10 then barColor = C.red elseif frac < 0.25 then barColor = C.amber end
    local lowPulse = frac < 0.10 and (0.65 + 0.35 * math.cos(now * 4)) or 1
    local segW, gap = 9 * k, 2 * k
    local lit = frac * SEGMENTS
    for i = 1, SEGMENTS do
        local name = "ncc_t_seg" .. i
        Place(name, x + 12 * k + (i - 1) * (segW + gap), y + 76 * k, segW, math.max(2, 4 * k))
        local fill = Core.Clamp(lit - (i - 1), 0, 1)
        if fill > 0.5 then
            Tint(name, barColor) Alpha(name, a * lowPulse)
        else
            Tint(name, C.text) Alpha(name, a * 0.18)
        end
    end
    Place("ncc_t_time", x + 12 * k + SEGMENTS * (segW + gap) + 8 * k, y + 68 * k, 60 * k, 20 * k)
    Text("ncc_t_time", Clock(m.left or 0), 16 * k, "Semi-Bold")
    Tint("ncc_t_time", frac < 0.25 and barColor or C.text) Alpha("ncc_t_time", a)
    Place("ncc_t_reward", x + 12 * k, y + 88 * k, W_ - 90 * k, 18 * k)
    Text("ncc_t_reward", m.reward or "", 14 * k, "Medium") Tint("ncc_t_reward", C.text) Alpha("ncc_t_reward", a * 0.85)
    Place("ncc_t_more", x + W_ - 80 * k, y + 88 * k, 70 * k, 18 * k)
    Text("ncc_t_more", (m.more or 0) > 0 and ("+" .. m.more .. " more") or "", 13 * k, "Medium")
    Tint("ncc_t_more", C.red) Alpha("ncc_t_more", a * 0.85)
end

local function HideGroup(prefix)
    for _, name in ipairs(ORDER) do
        if name:sub(1, #prefix) == prefix then Alpha(name, 0) end
    end
end

-- Update --------------------------------------------------------------------------------------------------

local lastNow = nil

---Game update: advances the motion and moves the widgets. Cheap when nothing changes.
function Hud.Update()
    local now = Now()
    local dt = lastNow and Core.Clamp(now - lastNow, 0, 0.1) or 0
    lastNow = now

    local preview = now < previewUntil
    local wanted = Config.data.hudEnabled and (GameHudVisible() or (preview and Core.Player() ~= nil))
    -- Pick the next notice (skipping kinds switched off). A notice only ages while it can be seen, so a
    -- banner raised behind the map or a menu is still shown afterwards; its sound plays when it appears.
    if notice and wanted then notice.age = notice.age + dt end
    if notice and (notice.age > NOTICE_TIME + FADE or not Allowed(notice)) then notice = nil end
    while not notice and #notices > 0 and wanted do
        local n = table.remove(notices, 1)
        if Allowed(n) then
            notice = n
            notice.age = 0
            Hud.PlaySound(n.kind)
        end
    end
    -- Every few seconds: is our widget still alive? (The game may rebuild its HUD layer.)
    if Hud.built and now - (Hud.checkedAt or 0) > 5 then
        Hud.checkedAt = now
        local e = E.ncc_t_bg
        if not e or not pcall(function() return e.w:GetName() end) then
            Core.Log("info", "HUD: widgets were lost (the game rebuilt its HUD); building them again")
            local keep, keepNotices = notice, notices
            Hud.Unload()
            notice, notices = keep, keepNotices
        end
    end

    local tm = tracker
    if not tm and preview then tm = SAMPLE_TRACKER end
    local nm = notice
    if not nm and preview then nm = SAMPLE_NOTICE end
    if not wanted then tm, nm = nil, nil end

    if lastVisible ~= (wanted == true) then lastVisible = wanted == true end
    if not Config.data.hudTracker then tm = nil end
    if not Config.data.hudBanner and nm and nm.kind == "start" then nm = nil end
    if not Config.data.hudToasts and nm and nm.kind ~= "start" then nm = nil end

    if (tm or nm) and not Hud.built and not Hud.failed then Build() end
    if Hud.failed or not Hud.built then return end

    local step = dt / FADE
    local k, ox, oy, sw = Scale()

    -- Notice: fade and slide in, hold, fade out.
    local target = 0
    if nm then
        target = (nm.age == nil or nm.age < NOTICE_TIME) and 1 or 0
    end
    noticeAlpha = Core.Clamp(noticeAlpha + (target > noticeAlpha and step or -step), 0, 1)
    if nm and noticeAlpha > 0 then
        local ok, err = pcall(LayoutNotice, nm, ease(noticeAlpha), ease(noticeAlpha), k, ox, oy, sw)
        if not ok then Core.LogOnce("HUD notice: " .. tostring(err)) end
    else
        HideGroup("ncc_b_")
    end

    -- Tracker.
    local ts = trackerShown
    if tm and tm.key ~= ts.key then
        ts.key, ts.pulseAt = tm.key, now
        ts.frac = tm.frac or 1
    end
    ts.alpha = Core.Clamp(ts.alpha + ((tm and 1 or 0) > ts.alpha and step or -step), 0, 1)
    if tm then
        ts.frac = ts.frac + ((tm.frac or 1) - ts.frac) * Core.Clamp(dt * 6, 0, 1)
        ts.model = tm
    end
    if ts.alpha > 0 and ts.model then
        local ok, err = pcall(LayoutTracker, ts.model, ease(ts.alpha), ease(ts.alpha), k, ox, oy, sw, now)
        if not ok then Core.LogOnce("HUD tracker: " .. tostring(err)) end
    else
        HideGroup("ncc_t_")
        ts.key = nil
    end
end

-- Fallback ------------------------------------------------------------------------------------------------

---CET's own font has no euro sign: "€$ 1,500" becomes "1,500 eddies".
local function Plain(s)
    s = tostring(s or "")
    return (s:gsub("€%$ ?([%d,]+)", "%1 eddies"))
end

---Draws the same information with ImGui when ink could not be set up. Called from onDraw every frame.
function Hud.DrawFallback()
    if not Hud.failed or not Config.data.hudEnabled then return end
    if not GameHudVisible() and Now() >= previewUntil then return end
    Hud.fallbackDrawn = (Hud.fallbackDrawn or 0) + 1
    local tm = tracker or (Now() < previewUntil and SAMPLE_TRACKER) or nil
    local nm = notice
    if not Config.data.hudTracker then tm = nil end
    if nm and not Allowed(nm) then nm = nil end
    if not tm and not nm then return end
    local sw, sh = Screen()
    local k = sh / 1080 * (Config.data.hudScale or 1)
    local u = sh / 1080
    local flags = ImGuiWindowFlags.NoDecoration + ImGuiWindowFlags.NoInputs + ImGuiWindowFlags.NoSavedSettings
        + ImGuiWindowFlags.NoFocusOnAppearing + ImGuiWindowFlags.NoNav
    if tm then
        ImGui.SetNextWindowPos(sw - 56 * k - 310 * k + (Config.data.hudOffsetX or 0) * u, 330 * k + (Config.data.hudOffsetY or 0) * u)
        ImGui.SetNextWindowBgAlpha(0.30)
        if ImGui.Begin("##ncc_tracker_fallback", flags) then
            ImGui.TextColored(C.red[1], C.red[2], C.red[3], 1, tm.label or "CALLOUT")
            ImGui.Text(string.upper(tm.title or ""))
            ImGui.TextColored(C.cyan[1], C.cyan[2], C.cyan[3], 1, string.upper(tm.objective or ""))
            ImGui.Text(string.format("%s   %s", Clock(tm.left or 0), Plain(tm.reward)))
        end
        ImGui.End()
    end
    if nm then
        ImGui.SetNextWindowPos((sw - 540 * k) / 2 + (Config.data.hudOffsetX or 0) * u, 150 * k + (Config.data.hudOffsetY or 0) * u)
        ImGui.SetNextWindowBgAlpha(0.30)
        if ImGui.Begin("##ncc_notice_fallback", flags) then
            ImGui.TextColored(nm.color[1], nm.color[2], nm.color[3], 1, nm.label or "")
            ImGui.Text(string.upper(nm.title or ""))
            ImGui.Text(Plain(nm.sub))
        end
        ImGui.End()
    end
end

---For tests.
function Hud.State()
    return { built = Hud.built, failed = Hud.failed, widgets = #ORDER, notice = notice, tracker = tracker,
             trackerAlpha = trackerShown.alpha, noticeAlpha = noticeAlpha, E = E }
end

return Hud
