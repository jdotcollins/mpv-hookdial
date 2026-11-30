-- hookdial: sliders for mpv shader parameters, and hot reload. See docs/spec.md section 5.8.
-- The only controller: it owns the state and is the only module that calls side effects.

local mp = require("mp")
local utils = require("mp.utils")
local input = require("mp.input")

local params = require("params")
local opts = require("opts")
local model = require("model")
local presets = require("presets")
local errors = require("errors")
local reload = require("reload")
local ui_osd = require("ui_osd")

local o = {
    watch = false,
    poll_interval = 0.5,
    recompile_delay = 0.15,
    defines = "auto",
    copy_dir = "",
    font_size = 22,
    max_rows = 18,
}
require("mp.options").read_options(o, "hookdial")
if o.defines ~= "auto" and o.defines ~= "always" and o.defines ~= "never" then
    mp.msg.warn("defines must be auto, always or never; using auto")
    o.defines = "auto"
end

local PRESETS_FILE = "~~/script-opts/hookdial-presets.json"

local r = reload.new({
    mp = mp,
    utils = utils,
    dir = o.copy_dir,
    session = utils.getpid(),
    interval = o.poll_interval,
})

local state = {
    m = nil, -- the model; nil until the first load
    shaders = {}, -- { path, source, text, loaded } per glsl-shaders entry; loaded = text mpv has
    baseline = {}, -- the user's own glsl-shader-opts entries
    written = nil, -- the glsl-shader-opts string hookdial last set
    ours = {}, -- hookdial's own entries in that string
    opts_seen = nil, -- the property value the baseline was last computed from
    status = {}, -- source -> { status, message }, survives rebuilds
    selected = 1,
    selected_id = nil,
    footer_error = nil,
    debounce = {}, -- shader index -> { timer, opts, rewrite, ids }
    store = nil, -- presets store, read on first use
    console = false, -- the console is asking something; the menu reopens when it closes
    early = {}, -- vo/ error messages logged before the first load; nil after it
}

local ui

-- Helpers ------------------------------------------------------------------------------------

local function current_vo()
    return mp.get_property("current-vo") == "gpu" and "gpu" or "gpu-next"
end

local function shader_list()
    return mp.get_property_native("glsl-shaders") or {}
end

local function view()
    local rows = state.m and state.m:rows() or {}
    if state.selected_id then
        for i, row in ipairs(rows) do
            if row.id == state.selected_id then
                state.selected = i
                break
            end
        end
    end
    if not rows[state.selected] or not rows[state.selected].selectable then
        state.selected = model.next_selectable(rows, math.max(1, math.min(state.selected, #rows)), 0)
    end
    state.selected_id = rows[state.selected] and rows[state.selected].id or nil
    local footer = {}
    if r:is_watching() then
        footer[#footer + 1] = "watching for changes"
    end
    if state.footer_error then
        footer[#footer + 1] = state.footer_error
    end
    return { title = "hookdial", rows = rows, selected = state.selected, footer = table.concat(footer, "  ·  ") }
end

local function refresh()
    if ui and ui:is_open() then
        ui:update(view())
    end
end

-- Recomputes the user's own entries when glsl-shader-opts changed from outside: the current
-- list minus the entries hookdial last wrote. Where one of those hides a user entry with the
-- same key (mpv keeps one entry per key), the user's entry is carried over from the old
-- baseline. Returns true when the baseline changed.
local function sync_baseline()
    local current = mp.get_property("glsl-shader-opts", "")
    if current == state.written or current == state.opts_seen then
        return false
    end
    local list = opts.parse_list(current)
    if state.written and opts.same(list, opts.parse_list(state.written)) then
        return false
    end
    local ours = {}
    for _, e in ipairs(state.ours) do
        ours[e.key] = e.value
    end
    local base = {}
    for _, e in ipairs(list) do
        if ours[e.key] ~= nil and ours[e.key] == e.value then
            for _, b in ipairs(state.baseline) do
                if b.key == e.key then
                    base[#base + 1] = b
                end
            end
        else
            base[#base + 1] = e
        end
    end
    state.baseline = base
    state.opts_seen = current
    return true
end

local function apply_opts()
    sync_baseline() -- never write over a change made from outside
    local ours = state.m:opts_entries()
    local s = opts.build(state.baseline, ours)
    state.ours = ours
    if s ~= state.written then
        state.written = s
        mp.set_property("glsl-shader-opts", s)
    end
end

local function error_shaders()
    local list = {}
    for i, sh in ipairs(state.shaders) do
        local text = sh.loaded or sh.text
        list[i] = {
            name = opts.shader_name(sh.path),
            source = sh.source,
            text = text,
            parse = text and params.parse(text) or { params = {}, defines = {}, errors = {} },
        }
    end
    return list
end

local collector = errors.new({}, mp.get_time)

local function restore_status()
    for i, sh in ipairs(state.shaders) do
        local st = state.status[sh.source]
        state.m:set_status(i, st and st.status or nil, st and st.message or nil)
    end
end

-- Writes a new copy of shader i with its current #define values and swaps it in.
local function write_copy(i)
    local sh = state.shaders[i]
    if not sh or not sh.text then
        return
    end
    local dv = state.m:define_values(i)
    local text = dv and params.rewrite_defines(sh.text, dv) or sh.text
    local path, err = r:copy(sh.source, text)
    if not path then
        mp.msg.error("cannot write a shader copy: " .. tostring(err))
        state.footer_error = "cannot write a shader copy (see copy_dir)"
        return
    end
    if r:swap(i, path, sh.path) then
        sh.path, sh.loaded = path, text
        state.status[sh.source] = nil
        state.m:set_status(i, nil)
        collector:set_shaders(error_shaders())
    else
        r:prune() -- the copy never made it into the list
    end
end

-- Debounced changes ----------------------------------------------------------------------------

local function flush_shader(i)
    local d = state.debounce[i]
    if not d then
        return
    end
    state.debounce[i] = nil
    if d.timer then
        d.timer:kill()
    end
    for id in pairs(d.ids) do
        state.m:set_pending(id, false)
    end
    if d.opts then
        apply_opts()
    end
    if d.rewrite then
        write_copy(i)
    end
    refresh()
end

local function flush_all()
    local list = {}
    for i in pairs(state.debounce) do
        list[#list + 1] = i
    end
    for _, i in ipairs(list) do
        flush_shader(i)
    end
end

-- Acts on a model Change for shader i caused by row id (nil for whole-shader changes).
local function handle(change, i, id)
    if not change then
        return
    end
    if not change.recompile then
        if change.opts then
            if state.debounce[i] then
                flush_shader(i) -- applies opts too, without writing a pending value early
            else
                apply_opts()
            end
        end
        return
    end
    local d = state.debounce[i] or { ids = {} }
    state.debounce[i] = d
    d.opts = d.opts or change.opts
    d.rewrite = d.rewrite or change.rewrite ~= nil
    if id then
        d.ids[id] = true
        state.m:set_pending(id, true)
    end
    if d.timer then
        d.timer:kill()
    end
    d.timer = mp.add_timeout(o.recompile_delay, function()
        flush_shader(i)
    end)
end

-- Loading --------------------------------------------------------------------------------------

local function start_watch()
    local sources = {}
    for i, sh in ipairs(state.shaders) do
        sources[i] = { source = sh.source, text = sh.text }
    end
    r:watch(sources, function(i, text)
        local sh = state.shaders[i]
        if not sh then
            return
        end
        flush_shader(i)
        sh.text = text
        state.m:reload_shader(i, text)
        write_copy(i)
        apply_opts()
        refresh()
    end)
end

-- Reads every shader file and rebuilds the model, keeping current values by source file.
local function rebuild()
    local old_baseline = state.baseline
    sync_baseline()
    flush_all()
    -- Keep the values the user changed (not ones sitting at a default), by source file.
    local keep = {}
    if state.m then
        for _, row in ipairs(state.m:rows()) do
            if row.changed and (row.kind == "param" or row.kind == "define") then
                local sh = state.shaders[row.shader]
                local k = keep[sh.source] or { name = opts.shader_name(sh.path), params = {}, defines = {} }
                keep[sh.source] = k
                local values = state.m:values(row.shader)
                if row.kind == "param" then
                    k.params[row.name] = values.params[row.name]
                else
                    k.defines[row.name] = values.defines[row.name]
                end
            end
        end
    end
    state.shaders = {}
    for i, path in ipairs(shader_list()) do
        local source = r:source_of(path)
        local text = r:read(source)
        local loaded = r:is_ours(path) and r:read(path) or text
        state.shaders[i] = { path = path, source = source, text = text, loaded = loaded }
    end
    state.m = model.new({ defines = o.defines, vo = current_vo() })
    state.m:load(state.shaders, state.baseline)
    for i, sh in ipairs(state.shaders) do
        local values = keep[sh.source]
        if values and sh.text then
            -- A param whose value the user set anew in glsl-shader-opts takes the user's value.
            for name in pairs(values.params) do
                if
                    opts.effective(state.baseline, values.name, name) ~= opts.effective(old_baseline, values.name, name)
                then
                    values.params[name] = nil
                end
            end
            local change = state.m:apply(i, (presets.fit(values, state.m:schema(i))))
            -- A hookdial copy in glsl-shaders already has these #defines; an original path
            -- (the list was replaced from outside) needs a new copy. opts are set below.
            if change and change.rewrite and not r:is_ours(sh.path) then
                write_copy(i)
            end
        end
    end
    restore_status()
    collector:set_shaders(error_shaders())
    if state.early then
        -- Errors logged before the first load: map them now that the texts are known.
        local early = state.early
        state.early = nil
        local events = {}
        for _, msg in ipairs(early) do
            for _, e in ipairs(collector:feed(msg)) do
                events[#events + 1] = e
            end
        end
        for _, e in ipairs(collector:flush()) do
            events[#events + 1] = e
        end
        state.on_error_events(events)
    end
    apply_opts()
    if r:is_watching() then
        start_watch()
    end
end

-- Errors ---------------------------------------------------------------------------------------

-- mpv logs a failing shader's error again on every rebuild; hookdial warns once per text
-- (the set is cleared when it gets large, so the log can't stay silent for good).
local warned, nwarned = {}, 0

local function on_error_events(events)
    local changed = false
    for _, e in ipairs(events) do
        -- expected: vo=gpu rejecting a shader the menu already marks "needs vo=gpu-next".
        if not e.expected then
            local text = errors.format(e)
            if not warned[text] then
                if nwarned >= 200 then
                    warned, nwarned = {}, 0
                end
                warned[text], nwarned = true, nwarned + 1
                mp.msg.warn(text)
            end
            if e.source then
                state.status[e.source] = { status = "failed", message = text }
                for i, sh in ipairs(state.shaders) do
                    if sh.source == e.source and state.m then
                        state.m:set_status(i, "failed", text)
                    end
                end
            else
                state.footer_error = text
            end
            changed = true
        end
    end
    if changed then
        refresh()
    end
end
state.on_error_events = on_error_events

local EARLY_MAX = 2000
local flush_timer
mp.enable_messages("error")
mp.register_event("log-message", function(msg)
    if msg.prefix:sub(1, 3) ~= "vo/" then
        return
    end
    if state.early then
        if #state.early < EARLY_MAX then
            state.early[#state.early + 1] = { prefix = msg.prefix, level = msg.level, text = msg.text }
        end
        return
    end
    on_error_events(collector:feed(msg))
    if flush_timer then
        flush_timer:kill()
    end
    flush_timer = mp.add_timeout(0.1, function()
        on_error_events(collector:flush())
    end)
end)

-- Presets file ---------------------------------------------------------------------------------

local function presets_path()
    return mp.command_native({ "expand-path", PRESETS_FILE })
end

local function load_store()
    if state.store then
        return state.store
    end
    local text = r:read(presets_path())
    local tbl = text and utils.parse_json(text) or nil
    local store, warnings = presets.from_table(tbl)
    for _, w in ipairs(warnings) do
        mp.msg.warn("presets: " .. w)
    end
    state.store = store
    return store
end

local function save_store()
    local path = presets_path()
    if not reload.is_absolute(path) then
        return false, "mpv has no config folder (started with --no-config?)"
    end
    -- ~~/script-opts does not exist in many installs.
    local dir_ok, derr = r:ensure_dir(path:match("^(.*)[/\\][^/\\]*$"))
    if not dir_ok then
        return false, derr
    end
    local json, err = utils.format_json(presets.to_table(state.store))
    if not json then
        return false, err
    end
    local tmp = path .. ".tmp"
    local f, ferr = io.open(tmp, "wb")
    if not f then
        return false, ferr
    end
    f:write(json)
    f:close()
    os.remove(path) -- Windows can't rename over an existing file
    local ok, rerr = os.rename(tmp, path)
    if not ok then
        return false, rerr
    end
    return true
end

-- Menu -------------------------------------------------------------------------------------------

local function selected_row()
    local rows = state.m and state.m:rows() or {}
    return rows[state.selected]
end

-- user-data/hookdial/open tells other scripts (and the integration suite) whether the menu
-- holds the keyboard.
local function publish_open()
    mp.set_property_native("user-data/hookdial/open", ui ~= nil and ui:is_open())
end

local function reopen()
    state.console = false
    if ui and state.m then
        ui:open(view())
    end
    publish_open()
end

local function open_menu()
    state.footer_error = nil
    rebuild()
    ui:open(view())
    publish_open()
end

local function close_menu()
    if ui and ui:is_open() then
        ui:close()
    end
    publish_open()
end

local function toggle_menu()
    if ui:is_open() then
        close_menu()
    elseif not state.console then
        open_menu()
    end
end

-- Parses what the user typed for row: a number, or an ENUM name or index.
local function parse_input(row, text)
    text = text:match("^%s*(.-)%s*$")
    local schema = state.m:schema(row.shader)
    local p = row.kind == "param" and schema.params[row.name] or nil
    if p and p.enum then
        for _, name in ipairs(p.enum) do
            if name == text then
                return name
            end
        end
        local n = tonumber(text)
        if n and n == math.floor(n) and p.enum[n + 1] then
            return p.enum[n + 1]
        end
        return nil
    end
    return tonumber(text)
end

local function enter_value()
    local row = selected_row()
    if not row or (row.kind ~= "param" and row.kind ~= "define") then
        return
    end
    local source = state.shaders[row.shader].source
    close_menu()
    state.console = true
    input.get({
        prompt = row.label .. " = ",
        default_text = row.value_text,
        submit = function(text)
            input.terminate()
            -- A rebuild while the console was open may have moved the shader: find it again.
            local now
            for _, rw in ipairs(state.m:rows()) do
                local sh = rw.shader and state.shaders[rw.shader]
                if sh and sh.source == source and rw.kind == row.kind and rw.name == row.name then
                    now = rw
                    break
                end
            end
            local value = now and parse_input(now, text)
            if value == nil then
                mp.osd_message("hookdial: not a valid value for " .. row.label)
            else
                handle(state.m:set(now.id, value), now.shader, now.id)
            end
        end,
        closed = reopen,
    })
end

local function preset_save()
    local row = selected_row()
    if not row or not row.shader then
        return
    end
    local i = row.shader
    local name = opts.shader_name(state.shaders[i].path)
    close_menu()
    state.console = true
    input.get({
        prompt = "Save preset for " .. name .. ": ",
        submit = function(text)
            local store = load_store()
            local ok, err = pcall(presets.put, store, name, text, state.m:values(i))
            if not ok then
                mp.osd_message("hookdial: " .. tostring(err):gsub("^.-:%d+: ", ""))
            else
                local saved, serr = save_store()
                mp.osd_message(
                    saved and ("hookdial: saved preset " .. text:match("^%s*(.-)%s*$"))
                        or ("hookdial: cannot write presets: " .. tostring(serr))
                )
            end
            input.terminate()
        end,
        closed = reopen,
    })
end

local function preset_load()
    local row = selected_row()
    if not row or not row.shader then
        return
    end
    local i = row.shader
    local name = opts.shader_name(state.shaders[i].path)
    local names = presets.names(load_store(), name)
    if #names == 0 then
        mp.osd_message("hookdial: no presets for " .. name)
        return
    end
    close_menu()
    state.console = true
    input.select({
        prompt = "Load preset for " .. name .. ":",
        items = names,
        submit = function(index)
            local values = presets.get(state.store, name, names[index])
            if values then
                local fitted, skipped = presets.fit(values, state.m:schema(i))
                handle(state.m:apply(i, fitted), i, nil)
                if #skipped > 0 then
                    mp.osd_message(string.format("hookdial: %d value(s) in the preset did not fit", #skipped))
                end
            end
        end,
        closed = reopen,
    })
end

local function preset_delete()
    local row = selected_row()
    if not row or not row.shader then
        return
    end
    local name = opts.shader_name(state.shaders[row.shader].path)
    local names = presets.names(load_store(), name)
    if #names == 0 then
        mp.osd_message("hookdial: no presets for " .. name)
        return
    end
    close_menu()
    state.console = true
    input.select({
        prompt = "Delete preset for " .. name .. ":",
        items = names,
        submit = function(index)
            if presets.remove(state.store, name, names[index]) then
                local saved, serr = save_store()
                mp.osd_message(
                    saved and ("hookdial: deleted preset " .. names[index])
                        or ("hookdial: cannot write presets: " .. tostring(serr))
                )
            end
        end,
        closed = reopen,
    })
end

-- True when glsl-shaders no longer matches what the model was built from.
local function stale()
    if not state.m then
        return true
    end
    local list = shader_list()
    if #list ~= #state.shaders then
        return true
    end
    for i, path in ipairs(list) do
        if state.shaders[i].path ~= path then
            return true
        end
    end
    return false
end

local function set_watch(on)
    if on and not r:is_watching() then
        if stale() then
            rebuild()
        end
        start_watch()
    elseif not on and r:is_watching() then
        r:unwatch()
    end
    mp.osd_message("hookdial: hot reload " .. (on and "on" or "off"))
    refresh()
end

local function reload_all()
    if stale() then
        rebuild()
    end
    for i, sh in ipairs(state.shaders) do
        local text = r:read(sh.source)
        if text then
            flush_shader(i)
            sh.text = text
            state.m:reload_shader(i, text)
            r:loaded(i, text)
            write_copy(i)
        end
    end
    apply_opts()
    refresh()
end

local actions = {
    move = function(a)
        local rows = state.m:rows()
        state.selected = model.next_selectable(rows, state.selected, a.delta)
        state.selected_id = rows[state.selected] and rows[state.selected].id
        refresh()
    end,
    adjust = function(a)
        local row = selected_row()
        if row and (row.kind == "param" or row.kind == "define") then
            handle(state.m:step(row.id, a.direction, a.size), row.shader, row.id)
            refresh()
        end
    end,
    reset = function()
        local row = selected_row()
        if row and row.kind ~= "message" then
            handle(state.m:reset(row.id), row.shader, row.kind ~= "shader" and row.id or nil)
            refresh()
        end
    end,
    reset_shader = function()
        local row = selected_row()
        if row and row.shader then
            handle(state.m:reset(tostring(row.shader)), row.shader, nil)
            refresh()
        end
    end,
    enter_value = enter_value,
    preset_save = preset_save,
    preset_load = preset_load,
    preset_delete = preset_delete,
    toggle_watch = function()
        set_watch(not r:is_watching())
    end,
    close = close_menu,
}

ui = ui_osd.new({
    mp = mp,
    options = { font_size = o.font_size, max_rows = o.max_rows },
    on_action = function(a)
        local fn = actions[a.type]
        if fn and state.m then
            fn(a)
        end
    end,
})

-- Observers ------------------------------------------------------------------------------------

mp.observe_property("glsl-shaders", "native", function(_, list)
    r:prune() -- copies that left the list, also through outside changes
    if not state.m or r:caused(list) then
        return
    end
    if ui:is_open() or r:is_watching() then
        rebuild()
        refresh()
    end
end)

mp.observe_property("current-vo", "string", function(_, vo)
    if not state.m or not vo or vo == "" then
        return
    end
    local want = vo == "gpu" and "gpu" or "gpu-next"
    if want ~= state.m.config.vo and (ui:is_open() or r:is_watching()) then
        rebuild()
        refresh()
    end
end)

mp.observe_property("glsl-shader-opts", "string", function()
    if not state.m or not ui:is_open() then
        return
    end
    local current = mp.get_property("glsl-shader-opts", "")
    if state.written and not opts.same(opts.parse_list(current), opts.parse_list(state.written)) then
        rebuild()
        refresh()
    end
end)

mp.register_event("shutdown", function()
    r:unwatch()
    r:cleanup()
end)

-- Bindings and messages ------------------------------------------------------------------------

mp.add_key_binding("Alt+h", "toggle", toggle_menu)
mp.add_key_binding(nil, "watch", function()
    set_watch(not r:is_watching())
end)
mp.add_key_binding(nil, "reload", reload_all)

mp.register_script_message("toggle", toggle_menu)
mp.register_script_message("open", function()
    if not ui:is_open() and not state.console then
        open_menu()
    end
end)
mp.register_script_message("close", close_menu)
mp.register_script_message("reload", reload_all)
mp.register_script_message("watch", function(arg)
    if arg == "on" then
        set_watch(true)
    elseif arg == "off" then
        set_watch(false)
    else
        set_watch(not r:is_watching())
    end
end)

publish_open()

if o.watch then
    -- Wait for the options from the command line and mpv.conf to settle.
    mp.add_timeout(0, function()
        set_watch(true)
    end)
end
