-- Night City Callouts :: widgets
-- Settings-window building blocks in Night City Menu's style (cards with an accent bar and corner mark,
-- pill switches, tooltips). Every draw-list call is optional: on a CET without draw lists the controls
-- fall back to plain ImGui ones.

local Theme = require("modules/theme")

local W = {}

local function HasDrawList()
    return ImGui.GetWindowDrawList ~= nil and ImGui.ImDrawListAddRectFilled ~= nil
end

local caps = {}
---Calls an optional ImGui function. `key` names the way it is called (with or without rounding): a way
---CET refuses is not tried again, but one bad call never disables the other way. Every call is protected.
local function Draw(key, name, ...)
    if caps[key] == false then return false end
    local fn = ImGui[name]
    if not fn then caps[key] = false return false end
    local ok = pcall(fn, ...)
    if caps[key] == nil then caps[key] = ok end
    return ok
end

local function Fill(dl, x1, y1, x2, y2, col, rounding)
    if rounding and Draw("fillR", "ImDrawListAddRectFilled", dl, x1, y1, x2, y2, col, rounding) then return end
    Draw("fill", "ImDrawListAddRectFilled", dl, x1, y1, x2, y2, col)
end

local function Outline(dl, x1, y1, x2, y2, col, rounding)
    if rounding and Draw("lineR", "ImDrawListAddRect", dl, x1, y1, x2, y2, col, rounding) then return end
    Draw("line", "ImDrawListAddRect", dl, x1, y1, x2, y2, col)
end

local function GradientH(dl, x1, y1, x2, y2, c1, c2)
    if not Draw("grad", "ImDrawListAddRectFilledMultiColor", dl, x1, y1, x2, y2, c1, c2, c2, c1) then
        Fill(dl, x1, y1, x1 + (x2 - x1) * 0.5, y2, c1)
    end
end

---Corner mark (bottom right), HUD style.
local function Bracket(dl, x, y, col, len)
    Fill(dl, x - len, y - 1, x, y, col)
    Fill(dl, x - 1, y - len, x, y, col)
end

function W.Tooltip(text)
    if text and ImGui.IsItemHovered() then ImGui.SetTooltip(text) end
end

-- Cards ---------------------------------------------------------------------------------------------------
-- A card is drawn behind its content using the height measured on the previous frame.

local heights = {}

---Opens a card. Returns a handle for W.EndCard, and true when its reset button was clicked.
function W.BeginCard(key, title, subtitle, resetTip)
    local p = Theme.p
    local x, y = ImGui.GetCursorScreenPos()
    local w = ImGui.GetContentRegionAvail()
    local h = heights[key]
    if HasDrawList() and type(x) == "number" and type(w) == "number" and h and h > 4 then
        local dl = ImGui.GetWindowDrawList()
        Fill(dl, x, y, x + w, y + h, Theme.U32(p.panel), 6)
        Outline(dl, x, y, x + w, y + h, Theme.U32(p.border), 6)
        GradientH(dl, x + 8, y, x + 8 + math.min(w * 0.5, 240), y + 2, Theme.U32(p.accent, 0.95), Theme.U32(p.accent, 0))
        if h > 30 then Bracket(dl, x + w - 5, y + h - 5, Theme.U32(p.accent2, 0.55), 8) end
    end
    ImGui.Indent(12)
    -- From here on W.EndCard must run (it unindents), so the header is protected and the card always returned.
    local reset = false
    local ok, err = pcall(function()
    ImGui.Dummy(0, 4)
    if HasDrawList() then
        local tx, ty = ImGui.GetCursorScreenPos()
        if type(tx) == "number" then
            Fill(ImGui.GetWindowDrawList(), tx, ty + 2, tx + 3, ty + ImGui.GetTextLineHeight() - 2, Theme.U32(p.accent), 1.5)
        end
        ImGui.SetCursorPosX(ImGui.GetCursorPosX() + 10)
    end
    Theme.Text(p.text, string.upper(title))
    if subtitle then
        ImGui.SameLine()
        Theme.Text(p.dim, subtitle)
    end
    if resetTip then
        ImGui.SameLine()
        local avail = ImGui.GetContentRegionAvail()
        if type(avail) == "number" and avail > 70 then ImGui.SetCursorPosX(ImGui.GetCursorPosX() + avail - 64) end
        reset = ImGui.SmallButton("RESET##" .. key) == true
        W.Tooltip(resetTip)
    end
    end)
    return { key = key, y = y, err = (not ok) and tostring(err) or nil }, reset
end

function W.EndCard(card)
    ImGui.Dummy(0, 6)
    ImGui.Unindent(12)
    local _, cy = ImGui.GetCursorScreenPos()
    if card and type(cy) == "number" then heights[card.key] = cy - card.y end
    ImGui.Dummy(0, 4)
end

-- Controls ------------------------------------------------------------------------------------------------

local function mix(a, b, t)
    return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t, 1 }
end

local anim = {}

---Pill switch with a sliding knob and a label after it. Returns the new value and whether it changed.
function W.Switch(id, label, value, tip)
    local p = Theme.p
    if not HasDrawList() or not ImGui.InvisibleButton then
        local v, pressed = ImGui.Checkbox(label .. "##" .. id, value)
        W.Tooltip(tip)
        return v == true, pressed == true
    end
    local fh = ImGui.GetFrameHeight()
    local h = math.floor(fh * 0.72)
    local w = math.floor(h * 1.85)
    local x, y = ImGui.GetCursorScreenPos()
    local pressed = ImGui.InvisibleButton("##sw_" .. id, w, fh)
    local hovered = ImGui.IsItemHovered()
    if pressed then value = not value end
    W.Tooltip(tip)

    local target = value and 1 or 0
    local t = anim[id] or target
    t = t + (target - t) * 0.3
    if math.abs(target - t) < 0.02 then t = target end
    anim[id] = t

    if type(x) == "number" then
        local dl = ImGui.GetWindowDrawList()
        local top = y + (fh - h) / 2
        Fill(dl, x, top, x + w, top + h, Theme.U32(mix(p.raised, p.accent, t), hovered and 1 or 0.9), h / 2)
        if hovered then Outline(dl, x, top, x + w, top + h, Theme.U32(p.accent, 0.8), h / 2) end
        local r = h / 2 - 3
        local cx = x + 3 + r + t * (w - 2 * r - 6)
        Fill(dl, cx - r, top + 3, cx + r, top + h - 3, Theme.U32(mix(p.dim, p.onAccent, t)), r)
    end
    ImGui.SameLine()
    ImGui.AlignTextToFramePadding()
    ImGui.Text(label)
    W.Tooltip(tip)
    return value, pressed == true
end

function W.SliderFloat(label, value, lo, hi, fmt, tip)
    local v, changed = ImGui.SliderFloat(label, value, lo, hi, fmt or "%.2f")
    W.Tooltip(tip)
    return (type(v) == "number") and v or value, changed == true
end

function W.SliderInt(label, value, lo, hi, fmt, tip)
    local v, changed = ImGui.SliderInt(label, math.floor(value), lo, hi, fmt or "%d")
    W.Tooltip(tip)
    return (type(v) == "number") and math.floor(v) or value, changed == true
end

function W.Button(label, tip)
    local pressed = ImGui.Button(label)
    W.Tooltip(tip)
    return pressed == true
end

return W
