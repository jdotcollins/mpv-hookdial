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
        ["gpu.broken_glsl"] = { kind = "compile", line = 12,
            message = "syntax error, unexpected RETURN, expecting COMMA or SEMICOLON" },
        ["gpu-next.broken_glsl"] = { kind = "compile", line = 12,
            message = "syntax error, unexpected RETURN, expecting COMMA or SEMICOLON" },
        ["gpu.broken_param"] = { kind = "parse", message = "Unrecognized PARAM TYPE: 'double'!" },
        ["gpu-next.broken_param"] = { kind = "parse", message = "Unrecognized GLSL type 'double'!" },
        ["gpu.broken_inline_directive"] = { kind = "parse",
            message = "Missing type for param 'in the file, even inside a comment.'" },
        ["gpu-next.broken_inline_directive"] = { kind = "parse", message = "Missing variable type!" },
        ["gpu.broken_param_many"] = { kind = "parse",
            message = "Value of 1.500000 for option 'a' out of range [0.000000, 1.000000]" },
        ["gpu-next.broken_param_many"] = { kind = "parse",
            message = "Initial value 1.500000 above declared maximum 1.000000!" },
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

    t.test("format", function()
        t.eq(errors.format({ kind = "compile", shader = "param_float", line = 12, message = "boom" }),
            "param_float: line 12: boom")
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

    t.test("an unconfirmed gpu-next candidate is emitted by flush with no shader", function()
        local c = errors.new({ shader("param_float") })
        local events = c:feed({ prefix = "vo/gpu-next/libplacebo", level = "error",
            text = "Failed parsing variable data: 1.0\n" })
        t.eq(events, {})
        t.eq(c:flush(), { { kind = "parse", shader = nil, source = nil, line = nil,
            message = "Failed parsing variable data: 1.0" } })
    end)

    t.test("a compile error is mapped through the fragment section, not the vertex one", function()
        local c = errors.new({ shader("broken_glsl") })
        local events = feed_all(c, messages("gpu-next.broken_glsl"))
        t.eq(events[1].line, 12)
    end)
end
