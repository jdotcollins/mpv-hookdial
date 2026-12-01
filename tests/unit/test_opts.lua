-- Tests for hookdial/opts.lua (docs/spec.md section 5.2).
local opts = require("opts")

return function(t)
    local function e(key, value)
        return { key = key, value = value }
    end

    t.test("shader_name follows mpv's last-extension rule", function()
        t.eq(opts.shader_name("C:/mpv/shaders/param_float.glsl"), "param_float")
        t.eq(opts.shader_name("C:\\mpv\\shaders\\FSRCNNX_x2_8-0-4-1.glsl"), "FSRCNNX_x2_8-0-4-1")
        t.eq(opts.shader_name("~~/shaders/a.b.hook"), "a.b")
        t.eq(opts.shader_name("/tmp/param_float.hd4242x7"), "param_float")
        t.eq(opts.shader_name("/tmp/param_float.hd4242x0123456789abcdef"), "param_float")
        t.eq(opts.shader_name("noext"), "noext")
        t.eq(opts.shader_name("dir/trailing."), "trailing.")
        t.eq(opts.shader_name("dir/.hidden"), ".hidden")
        t.eq(opts.shader_name("dir/.hidden.glsl"), ".hidden")
    end)

    t.test("key", function()
        t.eq(opts.key("param_float", "gain"), "param_float/gain")
    end)

    t.test("format_value per type", function()
        local enum = { name = "curve", type = "int", enum = { "LINEAR", "SOFT", "HARD" } }
        t.eq(opts.format_value(enum, "SOFT"), "SOFT")
        t.eq(opts.format_value(enum, 2), "HARD")
        t.eq(opts.format_value({ type = "int" }, 3), "3")
        t.eq(opts.format_value({ type = "uint" }, 2.6), "3")
        t.eq(opts.format_value({ type = "define" }, 1), "1")
        t.eq(opts.format_value({ type = "float" }, 0.1 + 0.2), "0.3")
        t.eq(opts.format_value({ type = "float" }, 1 / 3), "0.333333333")
        t.eq(opts.format_value({ type = "float" }, 6.2832), "6.2832")
    end)

    t.test("parse_list keeps order and splits on the first =", function()
        t.eq(opts.parse_list(""), {})
        t.eq(opts.parse_list(nil), {})
        t.eq(opts.parse_list("b/y=2,gain=0.5,a/x=1"), { e("b/y", "2"), e("gain", "0.5"), e("a/x", "1") })
        t.eq(opts.parse_list("k=a=b"), { e("k", "a=b") })
    end)

    t.test("normalize collapses repeated keys like mpv", function()
        t.eq(opts.normalize({ e("a/x", "1"), e("b/y", "2"), e("a/x", "3") }), { e("b/y", "2"), e("a/x", "3") })
        t.eq(opts.normalize({}), {})
    end)

    t.test("build puts the user's entries first and ours last, collapsed", function()
        local baseline = { e("gain", "0.5"), e("param_float/gain", "0.7"), e("other/x", "1") }
        local ours = { e("param_float/gain", "0.9") }
        t.eq(opts.build(baseline, ours), "gain=0.5,other/x=1,param_float/gain=0.9")
        t.eq(opts.build(baseline, {}), "gain=0.5,param_float/gain=0.7,other/x=1")
        t.eq(opts.build({}, {}), "")
    end)

    t.test("effective is the last matching baseline entry, scoped or not", function()
        local baseline = { e("param_float/gain", "0.7"), e("gain", "0.5") }
        t.eq(opts.effective(baseline, "param_float", "gain"), "0.5")
        t.eq(opts.effective({ e("gain", "0.5"), e("param_float/gain", "0.7") }, "param_float", "gain"), "0.7")
        t.eq(opts.effective(baseline, "other", "gain"), "0.5")
        t.eq(opts.effective(baseline, "param_float", "levels"), nil)
        t.eq(opts.effective({ e("other/gain", "1") }, "param_float", "gain"), nil)
    end)

    t.test("same compares after normalize", function()
        local wrote = { e("p/gain", "0.5"), e("o/x", "1"), e("p/gain", "0.8") }
        t.eq(opts.same(opts.parse_list("o/x=1,p/gain=0.8"), wrote), true)
        t.eq(opts.same(opts.parse_list("o/x=1,p/gain=0.5"), wrote), false)
        t.eq(opts.same({}, {}), true)
    end)
end
