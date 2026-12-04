-- Tests for main.lua's preset consoles (docs/spec.md section 5.7): main.lua is loaded against a
-- fake mp, so its handlers can be driven directly. The real modules are put back after each load.
local real_utils = require("mp.utils")

local function make_mp(o)
    local mp = {
        props = {},
        shaders = o.shaders or {},
        observers = {},
        messages = {},
        bindings = {},
        forced = {},
        events = {},
        timers = {},
        osd = {},
        dims = { w = 1280, h = 720 },
        msg = {},
    }
    local function ignore() end
    mp.msg.warn, mp.msg.info, mp.msg.error, mp.msg.verbose, mp.msg.debug = ignore, ignore, ignore, ignore, ignore
    function mp.get_time()
        return 0
    end
    mp.enable_messages = ignore
    mp.commandv = ignore
    function mp.register_event(name, fn)
        mp.events[name] = fn
    end
    function mp.observe_property(name, _, fn)
        mp.observers[name] = fn
    end
    mp.unobserve_property = ignore
    function mp.add_key_binding(key, name, fn)
        mp.bindings[name] = { key = key, fn = fn }
    end
    function mp.add_forced_key_binding(key, name, fn, flags)
        mp.forced[name] = { key = key, fn = fn, flags = flags }
    end
    function mp.remove_key_binding(name)
        mp.forced[name], mp.bindings[name] = nil, nil
    end
    function mp.register_script_message(name, fn)
        mp.messages[name] = fn
    end
    function mp.set_property(name, v)
        mp.props[name] = v
    end
    mp.set_property_native = mp.set_property
    function mp.del_property(name)
        mp.props[name] = nil
    end
    function mp.get_property(name, def)
        local v = mp.props[name]
        if v == nil then
            return def
        end
        return v
    end
    function mp.get_property_native(name)
        if name == "glsl-shaders" then
            return mp.shaders
        end
        if name == "osd-dimensions" then
            return mp.dims
        end
        return mp.props[name]
    end
    local function timer()
        return { kill = ignore }
    end
    mp.add_timeout, mp.add_periodic_timer = timer, timer
    function mp.command_native(a)
        if type(a) == "table" and a[1] == "expand-path" then
            return o.expand(a[2])
        end
        if type(a) == "table" and a.name == "subprocess" then
            return { status = 0 }
        end
        return nil
    end
    function mp.create_osd_overlay(fmt)
        mp.overlay = { format = fmt, data = "", res_x = 0, res_y = 0, update = ignore, remove = ignore }
        return mp.overlay
    end
    function mp.osd_message(s)
        mp.osd[#mp.osd + 1] = s
    end
    function mp.get_script_directory()
        return nil
    end
    return mp
end

local function make_utils()
    local u = {}
    function u.getpid()
        return 4242
    end
    u.parse_json, u.format_json, u.join_path = real_utils.parse_json, real_utils.format_json, real_utils.join_path
    function u.getcwd()
        return "C:/work"
    end
    function u.readdir()
        return nil
    end
    u.file_info = real_utils.file_info
    return u
end

local function make_input()
    local inp = { gets = {}, selects = {} }
    function inp.get(o)
        inp.gets[#inp.gets + 1] = o
    end
    function inp.select(o)
        inp.selects[#inp.selects + 1] = o
    end
    function inp.terminate() end
    return inp
end

return function(t)
    local store = t.root .. "/tests/tmp/presets-main-test.json"

    local function fixture(name)
        return real_utils.join_path(t.root, "tests/fixtures/shaders/" .. name .. ".glsl")
    end

    local function seed(text)
        local f = assert(io.open(store, "wb"))
        f:write(text)
        f:close()
    end

    local function stored()
        local f = io.open(store, "rb")
        local text = f and f:read("*a")
        if f then
            f:close()
        end
        return text and real_utils.parse_json(text)
    end

    -- main.lua with two shaders, watch on (so a list change rebuilds), the menu open and the
    -- second shader selected.
    local function second_selected(names)
        local shaders = {}
        for i, n in ipairs(names) do
            shaders[i] = fixture(n)
        end
        local mp = make_mp({
            shaders = shaders,
            expand = function(p)
                return p:find("hookdial%-presets", 1) and store or p
            end,
        })
        local input = make_input()
        local saved = {}
        for _, k in ipairs({ "mp", "mp.utils", "mp.input", "mp.options", "main" }) do
            saved[k] = package.loaded[k]
        end
        package.loaded["mp"], package.loaded["mp.utils"], package.loaded["mp.input"] = mp, make_utils(), input
        package.loaded["mp.options"] = { read_options = function() end }
        package.loaded["main"] = nil
        local ok, err = pcall(require, "main")
        for k, v in pairs(saved) do
            package.loaded[k] = v
        end
        assert(ok, "main.lua failed to load: " .. tostring(err))
        mp.messages["watch"]("on")
        mp.messages["open"]()
        mp.forced["hookdial-end"].fn()
        return mp, input
    end

    local function change_list(mp, names)
        mp.shaders = {}
        for i, n in ipairs(names) do
            mp.shaders[i] = fixture(n)
        end
        mp.observers["glsl-shaders"]("glsl-shaders", mp.shaders)
    end

    local WARM = '{"version":1,"presets":{"param_enum_int":{"warm":{"params":{"curve":"SOFT"},"defines":{}}}}}'

    t.test("preset save goes to the right shader after the list was reordered", function()
        seed('{"version":1,"presets":{}}')
        local mp, input = second_selected({ "params_mixed", "param_enum_int" })
        mp.forced["hookdial-preset-save"].fn()
        change_list(mp, { "param_enum_int", "params_mixed" })
        input.gets[1].submit("only")
        local s = stored()
        t.ok(s and s.presets["param_enum_int"] and s.presets["param_enum_int"]["only"], "saved for param_enum_int")
        t.eq(s.presets["params_mixed"], nil, "not for the shader now at its old place")
    end)

    t.test("preset consoles say so when their shader was removed meanwhile", function()
        for _, action in ipairs({ "save", "load", "delete" }) do
            seed(WARM)
            local mp, input = second_selected({ "params_mixed", "param_enum_int" })
            mp.forced["hookdial-preset-" .. action].fn()
            change_list(mp, { "params_mixed" })
            local ok, err
            if action == "save" then
                ok, err = pcall(input.gets[1].submit, "warm")
            else
                ok, err = pcall(input.selects[1].submit, 1)
            end
            t.ok(ok, action .. " must not raise: " .. tostring(err))
            t.eq(mp.osd[#mp.osd], "hookdial: param_enum_int is no longer loaded", action)
            t.eq(stored().presets["param_enum_int"]["warm"].params.curve, "SOFT", action .. " left the store alone")
        end
    end)

    t.test("preset load and delete still work when nothing moved", function()
        seed(WARM)
        local mp, input = second_selected({ "params_mixed", "param_enum_int" })
        mp.forced["hookdial-preset-delete"].fn()
        input.selects[1].submit(1)
        t.eq(mp.osd[#mp.osd], "hookdial: deleted preset warm")
        t.eq(stored().presets["param_enum_int"], nil)
    end)

    -- mpv's OSD message and the menu are both at the top left: with the menu open, a message
    -- goes in the menu's footer instead of being drawn over its title.
    t.test("a message while the menu is open goes in its footer, not over the panel", function()
        seed(WARM)
        local mp = second_selected({ "params_mixed", "param_enum_int" })
        local shown = #mp.osd
        mp.messages["watch"]("off")
        t.eq(#mp.osd, shown, "no OSD message while the menu is open")
        t.ok(mp.overlay.data:find("hot reload off", 1, true), "the footer says it")
    end)

    t.test("a menu reopening after a console takes over the console's message", function()
        seed(WARM)
        local mp, input = second_selected({ "params_mixed", "param_enum_int" })
        mp.forced["hookdial-preset-delete"].fn()
        input.selects[1].submit(1)
        t.eq(mp.osd[#mp.osd], "hookdial: deleted preset warm", "said while the menu is closed")
        input.selects[1].closed()
        t.eq(mp.osd[#mp.osd], "", "the OSD line is cleared once the menu is back")
        t.ok(mp.overlay.data:find("deleted preset warm", 1, true), "the footer says it instead")
    end)
end
