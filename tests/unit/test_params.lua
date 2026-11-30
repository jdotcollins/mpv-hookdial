-- Tests for hookdial/params.lua (docs/spec.md section 5.1). The fixture cases come from
-- tests/fixtures/expected.lua, which is part of the spec.
local params = require("params")

return function(t)
    local expected = dofile(t.fixture_path("expected.lua"))

    local function without_messages(errors)
        local out = {}
        for i, e in ipairs(errors) do
            t.eq(type(e.message), "string", "error " .. i .. " has a message")
            out[i] = { kind = e.kind, line = e.line }
        end
        return out
    end

    local names = {}
    for name in pairs(expected) do
        names[#names + 1] = name
    end
    table.sort(names)

    for _, name in ipairs(names) do
        t.test("parse matches expected.lua: " .. name, function()
            local got = params.parse(t.fixture("shaders/" .. name .. ".glsl"))
            got.errors = without_messages(got.errors)
            t.eq(got, expected[name].parse)
        end)
    end

    t.test("parse strips a UTF-8 BOM", function()
        local text = "\239\187\191" .. t.fixture("shaders/param_float.glsl")
        t.eq(params.parse(text).params, expected.param_float.parse.params)
    end)

    t.test("parse never raises on junk", function()
        for _, text in ipairs({ "", "//!", "//!PARAM", "//!PARAM x\n//!TYPE", "\0\0\0", "#define", "//!HOOK MAIN" }) do
            local r = params.parse(text)
            t.eq(type(r.params), "table", string.format("%q", text))
        end
    end)

    t.test("PARAM headers may be separated by blank lines, as in mpv", function()
        local r = params.parse("//!PARAM x\n\n//!TYPE float\n\n0.5\n")
        t.eq(r.errors, {})
        t.eq(r.params, { { name = "x", type = "float", default = 0.5, line = 1 } })
    end)

    t.test("ENUM at end of file with no names is missing_value", function()
        local r = params.parse("//!PARAM e\n//!TYPE ENUM int\n")
        t.eq(without_messages(r.errors), { { kind = "missing_value", line = 1 } })
    end)

    t.test("qualifiers and types parse", function()
        local r = params.parse("//!PARAM a\n//!TYPE DYNAMIC int\n3\n//!PARAM b\n//!TYPE CONSTANT uint\n4\n")
        t.eq(r.errors, {})
        t.eq(r.params[1].qualifier, "dynamic")
        t.eq(r.params[1].type, "int")
        t.eq(r.params[2].qualifier, "constant")
        t.eq(r.params[2].min, 0)
        t.eq(r.requires_gpu_next, true)
    end)

    t.test("calling linearize() or delinearize() needs gpu-next; comments and own definitions do not", function()
        local hook = "//!HOOK MAIN\n//!BIND HOOKED\n"
        local r = params.parse(hook .. "vec4 hook() { return linearize(HOOKED_tex(HOOKED_pos)); }\n")
        t.eq(r.requires_gpu_next, true)
        t.eq(r.gpu_next_reason, "builtin")
        t.eq(r.gpu_next_builtin, "linearize")
        r = params.parse(hook .. "vec4 hook() { vec4 c = HOOKED_tex(HOOKED_pos); return delinearize (c); }\n")
        t.eq(r.gpu_next_builtin, "delinearize")
        -- mentioned only in comments
        r = params.parse(
            "// uses libplacebo's linearize() builtin\n"
                .. hook
                .. "/* delinearize(x) */ vec4 hook() { return HOOKED_tex(HOOKED_pos); }\n"
        )
        t.eq(r.requires_gpu_next, false)
        t.eq(r.gpu_next_reason, nil)
        -- the shader defines its own
        r = params.parse(
            hook
                .. "vec4 linearize(vec4 c) { return c * c; }\n"
                .. "vec4 hook() { return linearize(HOOKED_tex(HOOKED_pos)); }\n"
        )
        t.eq(r.requires_gpu_next, false)
        -- another name that ends in linearize is not the builtin
        r = params.parse(hook .. "vec4 hook() { return my_linearize(HOOKED_tex(HOOKED_pos)); }\n")
        t.eq(r.requires_gpu_next, false)
    end)

    t.test("gpu-next params take precedence over a builtin as the reason", function()
        local r = params.parse(
            "//!PARAM a\n//!TYPE CONSTANT float\n1.0\n\n//!HOOK MAIN\n//!BIND HOOKED\n"
                .. "vec4 hook() { return linearize(HOOKED_tex(HOOKED_pos)) * a; }\n"
        )
        t.eq(r.gpu_next_reason, "params")
    end)

    t.test("a bad TYPE is bad_type", function()
        for _, ty in ipairs({ "double", "ENUM", "CONSTANT", "float int", "DYNAMIC DEFINE" }) do
            local r = params.parse("//!PARAM a\n//!TYPE " .. ty .. "\n1\n")
            t.eq(without_messages(r.errors), { { kind = "bad_type", line = 2 } }, ty)
        end
    end)

    t.test("rewrite_defines changes only the listed values and keeps everything else", function()
        local text = t.fixture("shaders/defines_only.glsl")
        local out =
            params.rewrite_defines(text, { curve_height = 0.5, taps = 3, shared_amount = 0.25, PI = 3, nope = 1 })
        local a, b = {}, {}
        for line in (text .. "\n"):gmatch("(.-)\n") do
            a[#a + 1] = line
        end
        for line in (out .. "\n"):gmatch("(.-)\n") do
            b[#b + 1] = line
        end
        t.eq(#b, #a, "line count")
        t.eq(b[9], "#define curve_height    0.5     // Main control of sharpening strength [>0]")
        t.eq(b[10], "#define taps 3                  // Tap count [1, 4]")
        t.eq(b[16], "#define shared_amount 0.25")
        t.eq(b[31], "#define shared_amount 0.25")
        t.eq(b[13], a[13], "constant PI is not a define and stays")
        for i = 1, #a do
            if i ~= 9 and i ~= 10 and i ~= 16 and i ~= 31 then
                t.eq(b[i], a[i], "line " .. i)
            end
        end
        local again = params.parse(out)
        t.eq(again.defines[1].default, 0.5)
        t.eq(again.defines[2].default, 3)
    end)

    t.test("rewrite_defines keeps CRLF line endings", function()
        local text = "//!HOOK MAIN\r\n//!BIND HOOKED\r\n\r\n#define k 1.0 // gain\r\n"
            .. "vec4 hook() { return HOOKED_tex(HOOKED_pos) * k; }\r\n"
        local out = params.rewrite_defines(text, { k = 2 })
        t.eq(out, (text:gsub("#define k 1%.0", "#define k 2.0")))
    end)

    t.test("rewrite_defines with nothing to change returns the text unchanged", function()
        local text = t.fixture("shaders/defines_only.glsl")
        t.eq(params.rewrite_defines(text, {}), text)
    end)

    t.test("format_number writes GLSL literals", function()
        t.eq(params.format_number(1, false), "1.0")
        t.eq(params.format_number(0.5, false), "0.5")
        t.eq(params.format_number(0.1 + 0.2, false), "0.3")
        t.eq(params.format_number(-0.25, false), "-0.25")
        t.eq(params.format_number(1e-7, false), "1e-07")
        t.eq(params.format_number(3, true), "3")
        t.eq(params.format_number(2.6, true), "3")
        t.eq(params.format_number(-2, true), "-2")
    end)

    t.test("AUTO_NAMES has mpv's thirteen auto-filled names", function()
        local n = 0
        for _ in pairs(params.AUTO_NAMES) do
            n = n + 1
        end
        t.eq(n, 13)
        t.ok(params.AUTO_NAMES.PTS and params.AUTO_NAMES.avg_pq_y and params.AUTO_NAMES.chroma_offset_y)
    end)

    t.test("rewrite_defines stops the value at a // comment written right after it", function()
        local text =
            "//!HOOK MAIN\n//!BIND HOOKED\n#define K 1.0// [0, 2]\nvec4 hook() { return HOOKED_tex(HOOKED_pos) * K; }\n"
        local out = params.rewrite_defines(text, { K = 1.5 })
        t.ok(out:find("#define K 1.5// [0, 2]", 1, true), out)
    end)
end
