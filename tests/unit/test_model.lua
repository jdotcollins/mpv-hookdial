-- Tests for hookdial/model.lua (docs/spec.md section 5.3).
local model = require("model")

return function(t)
    local function shader(name)
        return {
            path = "C:/s/" .. name .. ".glsl",
            source = "C:/s/" .. name .. ".glsl",
            text = t.fixture("shaders/" .. name .. ".glsl"),
        }
    end

    local function load(names, config, baseline)
        local m = model.new(config or { defines = "auto", vo = "gpu-next" })
        local list = {}
        for i, n in ipairs(names) do
            list[i] = shader(n)
        end
        m:load(list, baseline or {})
        return m
    end

    local function row(m, id)
        for _, r in ipairs(m:rows()) do
            if r.id == id then
                return r
            end
        end
        error("no row " .. id)
    end

    local function ids(m)
        local out = {}
        for i, r in ipairs(m:rows()) do
            out[i] = r.id
        end
        return out
    end

    t.test("rows: shader row then param rows in declaration order", function()
        local m = load({ "params_mixed" })
        t.eq(ids(m), { "1", "1/p/gain", "1/p/steps" })
        local s = row(m, "1")
        t.eq(s.kind, "shader")
        t.eq(s.label, "params_mixed")
        local g = row(m, "1/p/gain")
        t.eq(
            { g.kind, g.shader, g.name, g.label, g.value_text, g.fraction, g.desc, g.changed, g.selectable },
            { "param", 1, "gain", "gain", "1.000", 0.5, "Output gain", false, true }
        )
    end)

    t.test("rows: enum and int values", function()
        local m = load({ "param_enum_int", "param_int" })
        local c = row(m, "1/p/curve")
        t.eq({ c.value_text, c.fraction }, { "LINEAR", 0 })
        local l = row(m, "2/p/levels")
        t.eq(l.value_text, "16")
        t.near(l.fraction, (16 - 2) / (64 - 2), 1e-12)
    end)

    t.test("rows: unbounded values have no fraction", function()
        local m = load({ "param_unbounded" })
        t.eq(row(m, "1/p/bias").fraction, nil)
        t.eq(row(m, "1/p/lift").fraction, nil)
    end)

    t.test("defines are shown for shaders without params, or always", function()
        t.eq(
            ids(load({ "defines_only" })),
            { "1", "1/d/curve_height", "1/d/taps", "1/d/bias", "1/d/tiny", "1/d/shared_amount" }
        )
        t.eq(ids(load({ "mixed" })), { "1", "1/p/gain" })
        t.eq(
            ids(load({ "mixed" }, { defines = "always", vo = "gpu-next" })),
            { "1", "1/p/gain", "1/d/strength", "1/d/lo_only", "1/d/hi_only", "1/d/hi_strict" }
        )
        t.eq(ids(load({ "defines_only" }, { defines = "never", vo = "gpu-next" }))[2], "1/m/1")
    end)

    t.test("parse errors give a failed shader with message rows and no values", function()
        local m = load({ "broken_param_many" })
        local s = row(m, "1")
        t.eq(s.status, "failed")
        local r = m:rows()
        t.eq(#r, 1 + 7)
        t.eq(r[2].kind, "message")
        t.eq(r[2].selectable, false)
        t.ok(r[2].message:find("line 5", 1, true), r[2].message)
    end)

    t.test("vo=gpu: gpu-next-only shaders are unsupported; trailing_text is fine there", function()
        local m = load({ "param_constant", "param_trailing_text" }, { defines = "auto", vo = "gpu" })
        t.eq(row(m, "1").status, "unsupported")
        t.ok(row(m, "1/m/1").message:find("gpu-next", 1, true))
        t.eq(row(m, "2").status, nil)
        t.eq(row(m, "2/p/gain").value_text ~= nil, true)
        local n = load({ "param_trailing_text" })
        t.eq(row(n, "1").status, "failed")
    end)

    t.test("vo=gpu: a shader calling linearize() is unsupported and says why", function()
        local text = "//!PARAM g\n//!TYPE float\n1.0\n\n//!HOOK MAIN\n//!BIND HOOKED\n"
            .. "vec4 hook() { return linearize(HOOKED_tex(HOOKED_pos)) * g; }\n"
        local m = model.new({ defines = "auto", vo = "gpu" })
        m:load({ { path = "s/crt.glsl", source = "s/crt.glsl", text = text } })
        t.eq(row(m, "1").status, "unsupported")
        t.ok(row(m, "1/m/1").message:find("linearize()", 1, true), row(m, "1/m/1").message)
        local n = model.new({ defines = "auto", vo = "gpu-next" })
        n:load({ { path = "s/crt.glsl", source = "s/crt.glsl", text = text } })
        t.eq(row(n, "1").status, nil)
        t.ok(row(n, "1/p/g") ~= nil)
    end)

    t.test("unreadable shaders and duplicate names", function()
        local m = model.new({ defines = "auto", vo = "gpu-next" })
        m:load({
            { path = "a/x.glsl", source = "a/x.glsl", text = nil },
            {
                path = "b/param_float.glsl",
                source = "b/param_float.glsl",
                text = t.fixture("shaders/param_float.glsl"),
            },
            {
                path = "c/param_float.glsl",
                source = "c/param_float.glsl",
                text = t.fixture("shaders/param_float.glsl"),
            },
        }, {})
        t.ok(row(m, "1/m/1").message:find("cannot read a/x.glsl", 1, true))
        t.eq(row(m, "2").status, "ambiguous")
        t.eq(row(m, "3").status, "ambiguous")
        t.ok(row(m, "2/p/gain"))
    end)

    t.test("step: bounded float uses (max-min)/100, Ctrl fine, Shift coarse", function()
        local m = load({ "param_float" })
        local ch = m:step("1/p/gain", 1, "normal")
        t.eq(ch, { opts = true, recompile = false })
        t.near(m:values(1).params.gain, 1.02, 1e-12)
        m:step("1/p/gain", 1, "fine")
        t.near(m:values(1).params.gain, 1.022, 1e-12)
        m:step("1/p/gain", -1, "coarse")
        t.near(m:values(1).params.gain, 0.822, 1e-12)
        t.eq(row(m, "1/p/gain").value_text, "0.822")
        t.eq(row(m, "1/p/gain").changed, true)
    end)

    t.test("step: clamps at bounds and returns nil when nothing changes", function()
        local m = load({ "param_float" })
        for _ = 1, 20 do
            m:step("1/p/gain", 1, "coarse")
        end
        t.eq(m:values(1).params.gain, 2.0)
        t.eq(m:step("1/p/gain", 1, "normal"), nil)
    end)

    t.test("step: no float drift", function()
        local m = load({ "param_float" })
        for _ = 1, 10 do
            m:step("1/p/gain", 1, "fine")
        end
        t.eq(m:values(1).params.gain, 1.02)
    end)

    t.test("step: unbounded float steps by a tenth of the default's magnitude", function()
        local m = load({ "param_unbounded" })
        m:step("1/p/lift", 1, "normal")
        t.near(m:values(1).params.lift, 0.11, 1e-12)
        m:step("1/p/bias", -1, "normal")
        t.near(m:values(1).params.bias, -0.01, 1e-12)
        for _ = 1, 50 do
            m:step("1/p/lift", -1, "coarse")
        end
        t.eq(m:values(1).params.lift, 0)
    end)

    t.test("step: ints by 1, coarse by a tenth of the range; enums by one name", function()
        local m = load({ "param_int", "param_enum_int" })
        m:step("1/p/levels", 1, "normal")
        t.eq(m:values(1).params.levels, 17)
        m:step("1/p/levels", 1, "coarse")
        t.eq(m:values(1).params.levels, 23)
        m:step("2/p/curve", 1, "coarse")
        t.eq(m:values(2).params.curve, "SOFT")
        m:step("2/p/curve", -1, "normal")
        t.eq(m:step("2/p/curve", -1, "normal"), nil)
    end)

    t.test("step: CONSTANT and DEFINE params recompile; #defines rewrite", function()
        local m = load({ "param_constant", "param_define", "defines_only" })
        t.eq(m:step("1/p/strength", 1, "normal"), { opts = true, recompile = true })
        t.eq(m:step("2/p/mode", 1, "normal"), { opts = true, recompile = true })
        t.eq(m:step("3/d/taps", 1, "normal"), { opts = false, rewrite = 3, recompile = true })
        t.eq(m:define_values(3), { taps = 3 })
        t.eq(m:define_values(1), nil)
    end)

    t.test("step: exclusive bounds stop one fine step short", function()
        local m = load({ "defines_only", "mixed" }, { defines = "always", vo = "gpu-next" })
        for _ = 1, 40 do
            m:step("1/d/curve_height", -1, "coarse")
        end
        t.ok(m:values(1).defines.curve_height > 0, "never reaches 0")
        for _ = 1, 40 do
            m:step("2/d/hi_strict", 1, "coarse")
        end
        t.ok(m:values(2).defines.hi_strict < 1, "never reaches 1")
    end)

    t.test("set and reset", function()
        local m = load({ "param_float", "param_enum_int" })
        m:set("1/p/gain", 5)
        t.eq(m:values(1).params.gain, 2.0)
        m:set("2/p/curve", "HARD")
        t.eq(m:values(2).params.curve, "HARD")
        t.eq(m:set("2/p/curve", "NOPE"), nil)
        m:reset("1/p/gain")
        t.eq(m:values(1).params.gain, 1.0)
        m:set("1/p/gain", 0.5)
        m:reset("1")
        t.eq(m:values(1).params.gain, 1.0)
        t.eq(m:reset("1"), nil)
    end)

    t.test("opts_entries lists only values that differ from their default", function()
        local m = load({ "param_float", "param_enum_int" })
        t.eq(m:opts_entries(), {})
        m:set("1/p/gain", 0.5)
        m:set("2/p/curve", "SOFT")
        t.eq(
            m:opts_entries(),
            { { key = "param_float/gain", value = "0.5" }, { key = "param_enum_int/curve", value = "SOFT" } }
        )
    end)

    t.test("the user's own glsl-shader-opts set the default", function()
        local m = load({ "param_float" }, nil, { { key = "param_float/gain", value = "0.5" } })
        t.eq(m:values(1).params.gain, 0.5)
        t.eq(row(m, "1/p/gain").changed, false)
        t.eq(m:opts_entries(), {})
        m:set("1/p/gain", 1.0)
        t.eq(m:opts_entries(), { { key = "param_float/gain", value = "1" } })
        m:reset("1/p/gain")
        t.eq(m:values(1).params.gain, 0.5)
        local bad = load({ "param_float" }, nil, { { key = "gain", value = "9" } })
        t.eq(bad:values(1).params.gain, 1.0, "out-of-range baseline is ignored")
    end)

    t.test("values, schema and apply", function()
        local m = load({ "param_enum_int" })
        t.eq(m:values(1), { params = { curve = "LINEAR" }, defines = {} })
        t.eq(m:schema(1).params.curve.enum, { "LINEAR", "SOFT", "HARD" })
        t.eq(m:apply(1, { params = { curve = "HARD" }, defines = {} }), { opts = true, recompile = false })
        t.eq(m:values(1).params.curve, "HARD")
        t.eq(m:apply(1, { params = { curve = "HARD" }, defines = {} }), nil)
    end)

    t.test("reload_shader keeps values whose name and type still exist", function()
        local m = load({ "param_float" })
        m:set("1/p/gain", 0.5)
        local text = t.fixture("shaders/param_float.glsl"):gsub("//!MINIMUM 0.0", "//!MINIMUM 0.8")
        m:reload_shader(1, text)
        t.eq(m:values(1).params.gain, 0.8, "clamped to the new bound")
        m:reload_shader(1, t.fixture("shaders/param_int.glsl"))
        t.eq(m:values(1).params, { levels = 16 })
    end)

    t.test("set_status and set_pending show on rows", function()
        local m = load({ "param_float" })
        m:set_status(1, "failed", "line 12: syntax error")
        t.eq(row(m, "1").status, "failed")
        t.ok(row(m, "1/m/1").message:find("syntax error", 1, true))
        t.ok(row(m, "1/p/gain"), "compile failures keep the sliders")
        m:set_status(1, nil)
        t.eq(row(m, "1").status, nil)
        m:set_pending("1/p/gain", true)
        t.eq(row(m, "1/p/gain").pending, true)
        m:set_pending("1/p/gain", false)
        t.eq(row(m, "1/p/gain").pending, false)
    end)

    t.test("next_selectable skips message rows and clamps at the ends", function()
        local rows = {
            { selectable = true },
            { selectable = false },
            { selectable = true },
            { selectable = true },
        }
        t.eq(model.next_selectable(rows, 1, 1), 3)
        t.eq(model.next_selectable(rows, 3, -1), 1)
        t.eq(model.next_selectable(rows, 4, 1), 4)
        t.eq(model.next_selectable(rows, 3, math.huge), 4)
        t.eq(model.next_selectable(rows, 4, -math.huge), 1)
        t.eq(model.next_selectable(rows, 1, 10), 4)
    end)

    t.test("a user ENUM entry given by index sets the default like a name", function()
        local m = load({ "param_enum_int" }, nil, { { key = "param_enum_int/curve", value = "1" } })
        t.eq(m:values(1).params.curve, "SOFT")
        t.eq(row(m, "1/p/curve").changed, false)
        m:set("1/p/curve", "LINEAR")
        t.eq(m:opts_entries(), { { key = "param_enum_int/curve", value = "LINEAR" } })
    end)

    t.test("a float with a wide range (fine step of 1 or more) has 0 decimals, not -0", function()
        local text = "//!PARAM wide\n//!TYPE float\n//!MINIMUM 0.0\n//!MAXIMUM 1000.0\n500.0\n\n"
            .. "//!HOOK MAIN\n//!BIND HOOKED\nvec4 hook() { return HOOKED_tex(HOOKED_pos) * wide; }\n"
        local m = model.new({ defines = "auto", vo = "gpu-next" })
        m:load({ { path = "w.glsl", source = "w.glsl", text = text } }, {})
        t.eq(row(m, "1/p/wide").value_text, "500")
        m:step("1/p/wide", 1, "fine")
        t.eq(row(m, "1/p/wide").value_text, "501")
    end)
end
