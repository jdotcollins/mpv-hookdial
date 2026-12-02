-- Acceptance tests for hookdial/errors.lua (docs/spec.md section 5.5, task 11).
-- Do not weaken or delete these; add more tests below them if useful.
local errors = require("errors")
local utils = require("mp.utils")

return function(t)
    local expected = dofile(t.fixture_path("expected.lua"))

    local function shader(name)
        return {
            name = name,
            source = "C:/shaders/" .. name .. ".glsl",
            text = t.fixture("shaders/" .. name .. ".glsl"),
            parse = expected[name].parse,
        }
    end

    local function messages(log_name)
        local out = {}
        for line in t.fixture("logs/" .. log_name .. ".jsonl"):gmatch("[^\n]+") do
            out[#out + 1] = utils.parse_json(line)
        end
        return out
    end

    local function feed_all(c, msgs)
        local events = {}
        for _, msg in ipairs(msgs) do
            for _, e in ipairs(c:feed(msg)) do
                events[#events + 1] = e
            end
        end
        for _, e in ipairs(c:flush()) do
            events[#events + 1] = e
        end
        return events
    end

    -- What each captured log must produce with its fixture as the only loaded shader.
    local cases = {
        ["gpu.broken_glsl"] = {
            kind = "compile",
            line = 12,
            message = "syntax error, unexpected RETURN, expecting COMMA or SEMICOLON",
        },
        ["gpu-next.broken_glsl"] = {
            kind = "compile",
            line = 12,
            message = "syntax error, unexpected RETURN, expecting COMMA or SEMICOLON",
        },
        ["gpu.broken_param"] = { kind = "parse", message = "Unrecognized PARAM TYPE: 'double'!" },
        ["gpu-next.broken_param"] = { kind = "parse", message = "Unrecognized GLSL type 'double'!" },
        ["gpu.broken_inline_directive"] = {
            kind = "parse",
            message = "Missing type for param 'in the file, even inside a comment.'",
        },
        ["gpu-next.broken_inline_directive"] = { kind = "parse", message = "Missing variable type!" },
        ["gpu.broken_param_many"] = {
            kind = "parse",
            message = "Value of 1.500000 for option 'a' out of range [0.000000, 1.000000]",
        },
        ["gpu-next.broken_param_many"] = {
            kind = "parse",
            message = "Initial value 1.500000 above declared maximum 1.000000!",
        },
        ["gpu-next.param_trailing_text"] = { kind = "parse", message = "Failed parsing variable data: 1.0" },
        ["gpu.param_constant"] = { kind = "parse", message = "Unrecognized PARAM TYPE: 'CONSTANT float'!" },
        ["gpu.param_dynamic"] = { kind = "parse", message = "Unrecognized PARAM TYPE: 'DYNAMIC float'!" },
        ["gpu.param_uint"] = { kind = "parse", message = "Unrecognized PARAM TYPE: 'uint'!" },
    }

    t.test("every captured log has a case in this file", function()
        for _, file in ipairs(utils.readdir(t.fixture_path("logs"), "files")) do
            local stem = file:match("^(.*)%.jsonl$")
            if stem then
                t.ok(cases[stem], "no case for logs/" .. file)
            end
        end
    end)

    local stems = {}
    for stem in pairs(cases) do
        stems[#stems + 1] = stem
    end
    table.sort(stems)
    for _, stem in ipairs(stems) do
        t.test("one event for logs/" .. stem, function()
            local want = cases[stem]
            local name = stem:match("^[^.]+%.(.*)$")
            local events = feed_all(errors.new({ shader(name) }), messages(stem))
            t.eq(#events, 1, "event count")
            local e = events[1]
            t.eq(e.kind, want.kind, "kind")
            t.eq(e.shader, name, "shader")
            t.eq(e.source, "C:/shaders/" .. name .. ".glsl", "source")
            t.eq(e.line, want.line, "line")
            t.eq(e.message, want.message, "message")
        end)
    end

    t.test("a compile error is matched to the right shader among several", function()
        for _, vo in ipairs({ "gpu", "gpu-next" }) do
            local c = errors.new({ shader("param_float"), shader("broken_glsl"), shader("defines_only") })
            local events = feed_all(c, messages(vo .. ".broken_glsl"))
            t.eq(#events, 1, vo)
            t.eq(events[1].shader, "broken_glsl", vo)
            t.eq(events[1].line, 12, vo)
        end
    end)

    t.test("a compile error with no matching shader keeps the message", function()
        local events = feed_all(errors.new({ shader("param_float") }), messages("gpu-next.broken_glsl"))
        t.eq(#events, 1)
        t.eq(events[1].shader, nil)
        t.eq(events[1].line, nil)
        t.eq(events[1].message, "syntax error, unexpected RETURN, expecting COMMA or SEMICOLON")
    end)

    t.test("set_shaders replaces the loaded shader list", function()
        local c = errors.new({ shader("param_float") })
        c:set_shaders({ shader("broken_glsl") })
        local events = feed_all(c, messages("gpu.broken_glsl"))
        t.eq(events[1].shader, "broken_glsl")
    end)

    t.test("other prefixes and levels below error are ignored", function()
        local c = errors.new({ shader("broken_param") })
        local events = feed_all(c, {
            { prefix = "cplayer", level = "error", text = "Unrecognized PARAM TYPE: 'double'!\n" },
            { prefix = "vo/gpu", level = "warn", text = "Unrecognized PARAM TYPE: 'double'!\n" },
            { prefix = "vo/gpu", level = "info", text = "Unrecognized PARAM TYPE: 'double'!\n" },
        })
        t.eq(events, {})
    end)

    t.test("unknown error lines are dropped", function()
        local c = errors.new({ shader("broken_param") })
        local events = feed_all(c, {
            { prefix = "vo/gpu", level = "error", text = "Something unrelated went wrong\n" },
            { prefix = "vo/gpu/d3d11", level = "error", text = "Failed to create swapchain\n" },
        })
        t.eq(events, {})
    end)

    t.test("the same error within 2 seconds is reported once", function()
        local now = 0
        local c = errors.new({ shader("broken_param") }, function()
            return now
        end)
        local msg = { prefix = "vo/gpu", level = "error", text = "Unrecognized PARAM TYPE: 'double'!\n" }
        local first = feed_all(c, { msg })
        now = 1.5
        local second = feed_all(c, { msg })
        now = 4
        local third = feed_all(c, { msg })
        t.eq(#first, 1)
        t.eq(#second, 0)
        t.eq(#third, 1)
    end)

    t.test("a vo=gpu one-line error goes to the shader that declares the named param", function()
        local c = errors.new({ shader("param_float"), shader("param_int") })
        local events = feed_all(c, {
            { prefix = "vo/gpu", level = "error", text = "Invalid value for option 'levels': 'x'\n" },
        })
        t.eq(#events, 1)
        t.eq(events[1].shader, "param_int")
    end)

    t.test("a vo=gpu one-line error with no single candidate has no shader", function()
        local c = errors.new({ shader("param_constant"), shader("param_dynamic") })
        local events = feed_all(c, {
            { prefix = "vo/gpu", level = "error", text = "Unrecognized PARAM TYPE: 'CONSTANT float'!\n" },
        })
        t.eq(#events, 1)
        t.eq(events[1].shader, nil)
    end)

    t.test("vo=gpu: errors from shaders known to need gpu-next are marked expected", function()
        local msg = { prefix = "vo/gpu", level = "error", text = "Unrecognized PARAM TYPE: 'CONSTANT float'!\n" }
        -- two candidates, both explained: no shader, but expected
        local events = feed_all(errors.new({ shader("param_constant"), shader("param_dynamic") }), { msg })
        t.eq(#events, 1)
        t.eq(events[1].shader, nil)
        t.eq(events[1].expected, true)
        -- one candidate: attributed and expected
        events = feed_all(errors.new({ shader("param_constant"), shader("param_float") }), { msg })
        t.eq(events[1].shader, "param_constant")
        t.eq(events[1].expected, true)
        -- a candidate with real parse errors is not explained
        events = feed_all(errors.new({ shader("param_constant"), shader("broken_param") }), { msg })
        t.eq(events[1].expected, nil)
    end)

    t.test("format", function()
        t.eq(
            errors.format({ kind = "compile", shader = "param_float", line = 12, message = "boom" }),
            "param_float: line 12: boom"
        )
        t.eq(errors.format({ kind = "parse", shader = "param_float", message = "boom" }), "param_float: boom")
        t.eq(errors.format({ kind = "parse", message = "boom" }), "unknown shader: boom")
        t.eq(errors.format({ kind = "compile", line = 3, message = "boom" }), "unknown shader: line 3: boom")
    end)

    t.test("a fatal-level message is treated like error", function()
        local c = errors.new({ shader("broken_param") })
        local events = feed_all(c, {
            { prefix = "vo/gpu", level = "fatal", text = "Unrecognized PARAM TYPE: 'double'!\n" },
        })
        t.eq(#events, 1)
        t.eq(events[1].shader, "broken_param")
    end)

    t.test("a libplacebo error with no parse dump after it is not a shader error", function()
        local c = errors.new({ shader("param_float") })
        t.eq(c:feed({ prefix = "vo/gpu-next/libplacebo", level = "error", text = "Failed mapping hwdec frame\n" }), {})
        t.eq(c:flush(), {})
    end)

    t.test("of two compile errors in a burst the first is kept", function()
        local c = errors.new({ shader("broken_glsl") })
        local msgs = messages("gpu-next.broken_glsl")
        for i, m in ipairs(msgs) do
            local n = m.text:match("^input:(%d+): error:")
            if n then
                table.insert(msgs, i + 1, {
                    prefix = m.prefix,
                    level = "error",
                    text = "input:" .. (n + 1) .. ": error: '' :  a later error\n",
                })
                break
            end
        end
        local events = feed_all(c, msgs)
        t.eq(#events, 1)
        t.eq(
            { events[1].line, events[1].message },
            { 12, "syntax error, unexpected RETURN, expecting COMMA or SEMICOLON" }
        )
    end)

    t.test("a compile error in a one-line body still maps to its shader", function()
        local text = "//!HOOK MAIN\n//!BIND HOOKED\nvec4 hook() { return HOOKED_tex(HOOKED_pos) * 2.0 }\n"
        local c =
            errors.new({ { name = "one", source = "C:/one.glsl", text = text, parse = { params = {}, errors = {} } } })
        local events = feed_all(c, {
            { prefix = "vo/gpu-next/libplacebo", level = "error", text = "input:40: error: '' :  syntax error\n" },
            { prefix = "vo/gpu-next/libplacebo", level = "error", text = "fragment shader source:\n" },
            { prefix = "vo/gpu-next/libplacebo", level = "error", text = "[ 39] #define HOOKED_tex texture\n" },
            {
                prefix = "vo/gpu-next/libplacebo",
                level = "error",
                text = "[ 40] vec4 hook() { return HOOKED_tex(HOOKED_pos) * 2.0 }\n",
            },
        })
        t.eq(#events, 1)
        t.eq({ events[1].shader, events[1].line }, { "one", 3 })
    end)

    t.test("vo=gpu: a quoted command or TYPE is not taken for a param name", function()
        local named = {
            name = "has_bind",
            source = "C:/a.glsl",
            text = "",
            parse = { params = { { name = "BIND" } }, errors = {} },
        }
        local broken = {
            name = "broken",
            source = "C:/b.glsl",
            text = "",
            parse = { params = {}, errors = { { kind = "bad_command" } } },
        }
        local c = errors.new({ named, broken })
        local events = feed_all(c, { { prefix = "vo/gpu", level = "error", text = "Unrecognized command 'BIND'!\n" } })
        t.eq(events[1].shader, "broken")
    end)

    t.test("OpenGL (Mesa) 0:N(c) gives line N, not the column", function()
        local text = "//!HOOK MAIN\n//!BIND HOOKED\nvec4 hook() { return HOOKED_texOff(0) }\n"
        local c =
            errors.new({ { name = "m", source = "C:/m.glsl", text = text, parse = { params = {}, errors = {} } } })
        local events = feed_all(c, {
            { prefix = "vo/gpu/opengl", level = "error", text = "0:7(32): error: syntax error\n" },
            { prefix = "vo/gpu/opengl", level = "error", text = "GLSL source:\n" },
            { prefix = "vo/gpu/opengl", level = "error", text = "[  7] vec4 hook() { return HOOKED_texOff(0) }\n" },
        })
        t.eq({ events[1].shader, events[1].line }, { "m", 3 })
    end)

    t.test("OpenGL (Mesa) prints the source before the error: still mapped (CI log, mpv 0.42)", function()
        local text = "//!HOOK MAIN\n//!BIND HOOKED\n#define amount 1.0\nvec4 hook() {\n"
            .. "    vec4 c = HOOKED_tex(HOOKED_pos);\n    retrun  vec4(c.rgb * amount, c.a);\n}\n"
        local c =
            errors.new({ { name = "g", source = "C:/g.glsl", text = text, parse = { params = {}, errors = {} } } })
        local msg = function(s)
            return { prefix = "vo/gpu/opengl", level = "error", text = s .. "\n" }
        end
        local events = feed_all(c, {
            msg("fragment shader source:"),
            msg("[ 40] #define MAIN_texOff(off) MAIN_tex(MAIN_pos + MAIN_pt * vec2(off))"),
            msg("[ 41] #define amount 1.0"),
            msg("[ 42] vec4 hook() {"),
            msg("[ 43]     vec4 c = HOOKED_tex(HOOKED_pos);"),
            msg("[ 44]     retrun  vec4(c.rgb * amount, c.a);"),
            msg("[ 45] }"),
            msg("[ 46] void main() {"),
            msg(
                "fragment shader compile log (status=0):\n"
                    .. "0:44(9): error: syntax error, unexpected BASIC_TYPE_TOK, expecting ',' or ';'\n"
                    .. "0:44(20): error: another error from the same compile"
            ),
            msg("shader link log (status=0): error: linking with uncompiled/unspecialized shader"),
        })
        t.eq(#events, 1)
        t.eq({ events[1].shader, events[1].line }, { "g", 6 })
        t.eq(events[1].message, "syntax error, unexpected BASIC_TYPE_TOK, expecting ',' or ';'")
    end)

    t.test("a source dump with no error after it is forgotten", function()
        local c = errors.new({ shader("broken_glsl") })
        local msg = function(s)
            return { prefix = "vo/gpu/opengl", level = "error", text = s .. "\n" }
        end
        local events = feed_all(c, {
            msg("fragment shader source:"),
            msg("[  1] #version 440"),
            msg("something else went wrong"),
            msg("0:1(1): error: x"),
        })
        t.eq({ events[1].shader, events[1].line }, { nil, nil })
    end)

    t.test("a source dump does not outlive a flush", function()
        local text = "//!HOOK MAIN\nvec4 hook() {\n    retrun  vec4(1.0);\n}\n"
        local c =
            errors.new({ { name = "g", source = "C:/g.glsl", text = text, parse = { params = {}, errors = {} } } })
        local msg = function(s)
            return { prefix = "vo/gpu/opengl", level = "error", text = s .. "\n" }
        end
        for _, m in ipairs({
            msg("fragment shader source:"),
            msg("[ 10] vec4 hook() {"),
            msg("[ 11]     retrun  vec4(1.0);"),
            msg("[ 12] }"),
        }) do
            c:feed(m)
        end
        t.eq(#c:flush(), 0)
        local events = feed_all(c, { msg("0:11(5): error: a later, unrelated error") })
        t.eq({ events[1].shader, events[1].line }, { nil, nil })
    end)

    t.test("a compile error is mapped through the fragment section, not the vertex one", function()
        local c = errors.new({ shader("broken_glsl") })
        local events = feed_all(c, messages("gpu-next.broken_glsl"))
        t.eq(events[1].line, 12)
    end)

    t.test("vo=gpu: hook and texture header errors are parse errors too", function()
        local lines = {
            "Error while parsing COMPUTE!",
            "Error while parsing WIDTH!",
            "Error while parsing TEXTURE body: must be a valid hexadecimal sequence!",
            "Passes may only hook up to 16 textures!",
            "Passes may only bind up to 16 textures!",
            "Invalid COMPONENTS: 7",
            "Unrecognized/unavailable FORMAT name: 'rgba16f'!",
            "Unrecognized FILTER: 'CUBIC'!",
            "Unrecognized BORDER: 'MIRROR'!",
            "No FORMAT specified.",
            "The specified texture format cannot be filtered!",
            "Shader TEXTURE size mismatch: got 12 bytes, expected 16!",
        }
        for _, line in ipairs(lines) do
            local c = errors.new({ shader("param_float") })
            local events = feed_all(c, { { prefix = "vo/gpu", level = "error", text = line .. "\n" } })
            t.eq(#events, 1, line)
            t.eq({ events[1].kind, events[1].message }, { "parse", line })
        end
    end)
end
