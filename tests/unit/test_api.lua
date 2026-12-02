-- Tests for hookdial/api.lua and model:describe (docs/api.md, docs/spec.md section 10).
local api = require("api")
local model = require("model")

return function(t)
    local function load(names)
        local m = model.new({ defines = "auto", vo = "gpu-next" })
        local list = {}
        for i, n in ipairs(names) do
            local path = "C:/s/" .. n .. ".glsl"
            list[i] = { path = path, source = path, text = t.fixture("shaders/" .. n .. ".glsl") }
        end
        m:load(list, {})
        return m
    end

    t.test("parse: commands and their arguments", function()
        t.eq(api.parse("set", { "crt", "gain", "1.5" }), { op = "set", shader = "crt", name = "gain", value = "1.5" })
        t.eq(
            api.parse("step", { "1", "gain", "-1" }),
            { op = "step", shader = "1", name = "gain", direction = -1, size = "normal" }
        )
        t.eq(api.parse("step", { "1", "gain", "1", "coarse" }).size, "coarse")
        t.eq(api.parse("reset", { "crt" }), { op = "reset", shader = "crt" })
        t.eq(api.parse("reset", { "crt", "gain" }).name, "gain")
        t.eq(api.parse("preset-load", { "crt", "warm" }), { op = "preset-load", shader = "crt", preset = "warm" })
        t.eq(api.parse("publish", { "on" }), { op = "publish", state = "on" })
    end)

    t.test("parse: invalid commands give a message", function()
        local cases = {
            { "nope", {}, "unknown command nope" },
            { "set", { "crt", "gain" }, "set: missing value" },
            { "set", { "crt", "", "1" }, "set: missing name" },
            { "step", { "crt", "gain", "2" }, "step: direction must be 1 or -1, got 2" },
            { "step", { "crt", "gain", "1", "huge" }, "step: size must be fine, normal or coarse, got huge" },
            { "publish", { "maybe" }, "publish: expected on or off, got maybe" },
            { "preset-save", { "crt" }, "preset-save: missing preset" },
        }
        for _, c in ipairs(cases) do
            local cmd, err = api.parse(c[1], c[2])
            t.eq({ cmd, err }, { nil, c[3] })
        end
    end)

    t.test("find_shader: by name or 1-based index", function()
        local m = load({ "params_mixed", "param_enum_int" })
        t.eq(api.find_shader(m, "param_enum_int"), 2)
        t.eq(api.find_shader(m, "1"), 1)
        t.eq({ api.find_shader(m, "3") }, { nil, "no shader at index 3" })
        t.eq({ api.find_shader(m, "1.5") }, { nil, "no shader at index 1.5" })
        t.eq({ api.find_shader(m, "crt") }, { nil, "no loaded shader named crt" })
    end)

    t.test("find_shader: a name two shaders share needs the index", function()
        local m = load({ "params_mixed", "params_mixed" })
        t.eq({ api.find_shader(m, "params_mixed") }, { nil, "2 loaded shaders are named params_mixed; use its index" })
        t.eq(api.find_shader(m, "2"), 2)
    end)

    t.test("value_id: params first, #defines too, prefixes pick", function()
        local m = load({ "mixed" })
        t.eq(api.value_id(m, 1, "gain"), "1/p/gain")
        t.eq(api.value_id(m, 1, "strength"), "1/d/strength")
        t.eq(api.value_id(m, 1, "d/strength"), "1/d/strength")
        t.eq({ api.value_id(m, 1, "p/strength") }, { nil, "mixed has no value named p/strength" })
        t.eq({ api.value_id(m, 1, "nope") }, { nil, "mixed has no value named nope" })
    end)

    t.test("snapshot: shaders with their values, enums by name", function()
        local m = load({ "params_mixed", "param_enum_int" })
        m:set("1/p/gain", 1.5)
        m:set("2/p/curve", "HARD")
        local s = api.snapshot(m, { { path = "C:/t/copy", source = "C:/s/params_mixed.glsl" } })
        t.eq(#s, 2)
        t.eq({ s[1].name, s[1].path, s[1].source }, { "params_mixed", "C:/t/copy", "C:/s/params_mixed.glsl" })
        t.eq(s[2].path, "C:/s/param_enum_int.glsl") -- falls back to the model's path
        t.eq(s[1].values[1], {
            kind = "param",
            name = "gain",
            type = "float",
            value = 1.5,
            default = 1.0,
            changed = true,
            min = 0.0,
            max = 2.0,
            desc = "Output gain",
        })
        t.eq(s[1].values[2].name, "steps")
        t.eq(s[1].values[2].changed, false)
        local c = s[2].values[1]
        t.eq({ c.value, c.default, c.enum, c.min, c.max }, { "HARD", "LINEAR", { "LINEAR", "SOFT", "HARD" }, nil, nil })
    end)

    t.test("snapshot: #defines are listed even when the menu hides them", function()
        local s = api.snapshot(load({ "mixed" }), {})
        local kinds = {}
        for _, v in ipairs(s[1].values) do
            kinds[v.kind] = (kinds[v.kind] or 0) + 1
        end
        t.ok(kinds.param == 1 and (kinds.define or 0) > 0, "params and defines")
    end)

    t.test("snapshot: a #define's type is int for whole numbers, float otherwise", function()
        local types = {}
        for _, v in ipairs(api.snapshot(load({ "defines_only" }), {})[1].values) do
            types[v.name] = v.type
        end
        t.eq(types, { curve_height = "float", taps = "int", bias = "float", tiny = "float", shared_amount = "float" })
    end)

    t.test("snapshot: status and message come from the shader row", function()
        local m = load({ "params_mixed", "params_mixed" })
        local s = api.snapshot(m, {})
        t.eq(s[1].status, "ambiguous")
        t.ok(s[1].message:find("also named params_mixed", 1, true) ~= nil, s[1].message)
        m:set_status(1, "failed", "line 3: boom")
        t.eq({ api.snapshot(m, {})[1].status, api.snapshot(m, {})[1].message }, { "failed", "line 3: boom" })
        local n = model.new({ defines = "auto", vo = "gpu-next" })
        n:load({ { path = "C:/s/missing.glsl" } }, {})
        t.eq(api.snapshot(n, {})[1].status, "failed")
        t.eq(api.snapshot(n, {})[1].values, {})
    end)
end
