-- hookdial ui_demo — drives the real ui_osd.lua overlay with a fake shader list, so a
-- person can judge the look and try the keys without loading any shaders.
--
-- Run from the repo root:
--   C:\mpv\mpv.com --no-config --idle=yes --force-window=yes --script=tests/tools/ui_demo.lua
--
-- The menu opens by itself. Keys while it is open: Up/Down move, Left/Right adjust
-- (Shift coarse, Ctrl fine), PgUp/PgDn page, Home/End jump to first/last, r resets the
-- selected value, R resets the whole shader, Esc closes. Alt+h reopens. Enter, s, l and w
-- are stubs: main.lua (task 8) owns exact values, presets and hot reload; the demo only
-- reports them in the footer. Adjusting a #define row marks it pending for a moment, the
-- way a debounced recompile would look.

local mp = require("mp")

-- Locate hookdial/ next to tests/, however mpv was pointed at this file.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("\\", "/")
local dir = here:match("^(.*)/[^/]+$")
package.path = package.path .. ";" .. dir .. "/../../hookdial/?.lua"
local ui_osd = require("ui_osd")

-- One entry per Row, roughly what model:rows() would produce for four shaders.
local SPEC = {
    { kind = "shader", label = "film_grain" },
    {
        kind = "param",
        name = "strength",
        type = "float",
        default = 0.42,
        min = 0,
        max = 1,
        desc = "grain amount",
    },
    { kind = "param", name = "scale", type = "float", default = 1, min = 1, max = 4, start = 1.6 },
    { kind = "param", name = "seed", type = "int", default = 7, min = 0, max = 100 },
    { kind = "param", name = "pattern", type = "enum", default = 1, names = { "gauss", "uniform", "poisson" } },
    { kind = "param", name = "noise_amp", type = "float", default = 0.025 },
    { kind = "define", name = "BLUR_RADIUS", default = 3, min = 1, max = 9 },
    { kind = "shader", label = "adaptive_sharpen" },
    {
        kind = "param",
        name = "contrast",
        type = "float",
        default = 1,
        min = 0.5,
        max = 2,
        start = 1.15,
        pending = true,
    },
    { kind = "param", name = "iterations", type = "int", default = 2, min = 1, max = 8 },
    { kind = "param", name = "cutoff", type = "float", default = 0.5 },
    { kind = "param", name = "mode", type = "enum", default = 0, names = { "luma", "chroma", "both" } },
    { kind = "define", name = "USE_CACHE", default = 1, min = 0, max = 1 },
    { kind = "define", name = "TAPS", default = 5, min = 3, max = 15 },
    { kind = "shader", label = "vignette" },
    { kind = "param", name = "radius", type = "float", default = 0.85, min = 0.3, max = 1.5 },
    { kind = "param", name = "softness", type = "float", default = 0.5, min = 0, max = 1, desc = "edge falloff" },
    { kind = "define", name = "VIGN_SQR", default = 0, min = 0, max = 1 },
    { kind = "shader", label = "broken_glsl" },
    { kind = "message", message = "needs vo=gpu-next", status = "unsupported", selectable = false },
    { kind = "shader", label = "crt_royale" },
    { kind = "param", name = "curvature", type = "float", default = 1.5, min = 0, max = 4 },
    { kind = "param", name = "scanline", type = "float", default = 0.3, min = 0, max = 1 },
    { kind = "param", name = "mask_type", type = "enum", default = 2, names = { "aperture", "slot", "shadow" } },
    { kind = "param", name = "beam_width", type = "float", default = 0.7, min = 0.1, max = 2 },
}

local state = { selected = 2, footer = "hookdial ui demo — arrow keys move and adjust" }
local value, pending = {}, {}
local shader_of = {}
local shader_count = 0
local refresh -- forward declaration; defined after build_view
local ui -- the adapter; created below, used by refresh and on_action

for i, spec in ipairs(SPEC) do
    if spec.kind == "shader" then
        shader_count = shader_count + 1
        shader_of[i] = shader_count
    else
        shader_of[i] = shader_count
        value[i] = spec.start or spec.default
    end
    if spec.pending then
        pending[i] = true
    end
end

local pending_timer = mp.add_timeout(1.2, function()
    for i = 1, #SPEC do
        pending[i] = nil
    end
    refresh()
end)
pending_timer:kill()

local function selectable(i)
    return SPEC[i] and SPEC[i].kind ~= "message"
end

local function clamp_value(i, v)
    local spec = SPEC[i]
    if spec.min and v < spec.min then
        return spec.min
    end
    if spec.max and v > spec.max then
        return spec.max
    end
    return v
end

local function base_step(i)
    local spec = SPEC[i]
    if spec.type == "enum" then
        return 1
    end
    if spec.min and spec.max then
        return (spec.max - spec.min) / 100
    end
    local d = math.abs(value[i] ~= 0 and value[i] or spec.default)
    if d == 0 then
        return 0.01
    end
    return 10 ^ (math.floor(math.log10(d)) - 1)
end

local function is_int(i)
    return SPEC[i].type == "int" or SPEC[i].kind == "define"
end

local function value_text(i)
    local spec = SPEC[i]
    if spec.type == "enum" then
        return spec.names[value[i] + 1]
    end
    if is_int(i) then
        return string.format("%d", value[i])
    end
    local s = string.format("%.3f", value[i]):gsub("(%.%d-)0+$", "%1"):gsub("%.$", ".0")
    return s
end

local function fraction(i)
    local spec = SPEC[i]
    if spec.type == "enum" then
        local n = #spec.names
        if n < 2 then
            return nil
        end
        return value[i] / (n - 1)
    end
    if not spec.min or not spec.max or spec.max == spec.min then
        return nil
    end
    return (value[i] - spec.min) / (spec.max - spec.min)
end

local function build_view()
    local rows = {}
    for i, spec in ipairs(SPEC) do
        local changed = value[i] ~= nil and value[i] ~= spec.default
        local row = {
            kind = spec.kind,
            shader = shader_of[i],
            name = spec.name,
            label = spec.label or spec.name,
            changed = changed,
            pending = pending[i] == true,
            status = spec.status,
            message = spec.message,
            selectable = selectable(i),
        }
        if spec.kind == "param" or spec.kind == "define" then
            row.value_text = value_text(i)
            row.fraction = fraction(i)
            row.desc = spec.desc
            row.id = shader_of[i] .. "/" .. (spec.kind == "param" and "p/" or "d/") .. spec.name
        elseif spec.kind == "shader" then
            row.id = tostring(shader_of[i])
        else
            row.id = shader_of[i] .. "/m/1"
        end
        rows[#rows + 1] = row
    end
    return { title = "hookdial", rows = rows, selected = state.selected, footer = state.footer }
end

function refresh()
    if ui:is_open() then
        ui:update(build_view())
    end
end

local function move(delta)
    local n = #SPEC
    local i = state.selected
    local step_dir = delta > 0 and 1 or -1
    if delta == math.huge then
        i = n
    elseif delta == -math.huge then
        i = 1
    else
        for _ = 1, math.min(math.abs(delta), n) do
            local j = i + step_dir
            if j < 1 or j > n then
                break
            end
            i = j
        end
    end
    -- never rest on a non-selectable row
    for _ = 1, n do
        if selectable(i) then
            break
        end
        local j = i + step_dir
        if j < 1 or j > n then
            break
        end
        i = j
    end
    if selectable(i) then
        state.selected = i
    end
end

local function adjust(direction, size)
    local i = state.selected
    local spec = SPEC[i]
    if not spec or (spec.kind ~= "param" and spec.kind ~= "define") then
        return
    end
    if spec.type == "enum" then
        value[i] = math.max(0, math.min(#spec.names - 1, value[i] + direction))
    else
        local mult = size == "coarse" and 10 or size == "fine" and 0.1 or 1
        local step = base_step(i) * mult
        if is_int(i) then
            step = math.max(1, step)
        end
        value[i] = clamp_value(i, value[i] + direction * step)
    end
    if spec.kind == "define" then
        pending[i] = true
        pending_timer:kill()
        pending_timer:resume()
    end
    refresh()
end

local function on_action(action)
    if action.type == "move" then
        move(action.delta)
    elseif action.type == "adjust" then
        adjust(action.direction, action.size)
    elseif action.type == "reset" then
        local i = state.selected
        if value[i] ~= nil then
            value[i] = SPEC[i].default
            pending[i] = nil
        end
    elseif action.type == "reset_shader" then
        local s = shader_of[state.selected]
        for i, spec in ipairs(SPEC) do
            if shader_of[i] == s and value[i] ~= nil then
                value[i] = spec.default
                pending[i] = nil
            end
        end
    elseif action.type == "close" then
        ui:close()
        mp.osd_message("hookdial demo closed — Alt+h reopens", 2)
        return
    else
        -- enter_value, preset_save, preset_load, preset_delete, toggle_watch: main's job in the real
        -- script (task 8); the demo only says so.
        state.footer = action.type .. ": handled by main.lua (task 8) — this is a stub"
    end
    refresh()
end

ui = ui_osd.new({
    mp = mp,
    options = { font_size = 22, max_rows = 18 },
    on_action = on_action,
})

local function open()
    state.footer = "hookdial ui demo — arrow keys move and adjust"
    ui:open(build_view())
end

mp.add_key_binding("Alt+h", "demo-open", function()
    if ui:is_open() then
        ui:close()
        mp.osd_message("hookdial demo closed — Alt+h reopens", 2)
    else
        open()
    end
end)

mp.add_timeout(0.5, open)
