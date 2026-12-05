-- The shaders hookdial ships in shaders/: its own parser must read every one of them without an
-- error, with the parameters they declare, and know which renderer each needs.
local params = require("params")

return function(t)
    local function shader(name)
        local f = assert(io.open(t.root .. "/shaders/" .. name, "rb"))
        local text = f:read("*a")
        f:close()
        return params.parse(text)
    end

    local function names(parsed)
        local out = {}
        for i, p in ipairs(parsed.params) do
            out[i] = p.name
        end
        return out
    end

    t.test("auto-balance parses, with its parameters, and needs vo=gpu-next", function()
        local got = shader("auto-balance.glsl")
        t.eq(got.errors, {})
        t.eq(names(got), {
            "WB_STRENGTH",
            "WB_LIMIT",
            "WB_DEADZONE",
            "LEVELS_STRENGTH",
            "MAX_GAIN",
            "WHITE",
            "SMOOTH",
            "SPLIT",
        })
        t.eq(got.requires_gpu_next, true, "DYNAMIC parameters and a storage buffer")
        t.eq(got.defines, {}, "the buffer's hex data is not read as a #define")
        for _, p in ipairs(got.params) do
            t.eq(p.qualifier, "dynamic", p.name .. " changes without a recompile")
            t.ok(p.min ~= nil and p.max ~= nil, p.name .. " has a range")
            t.ok(p.default >= p.min and p.default <= p.max, p.name .. " default inside its range")
        end
    end)

    t.test("clarity parses, with its parameters, and runs on vo=gpu too", function()
        local got = shader("clarity.glsl")
        t.eq(got.errors, {})
        t.eq(names(got), { "STRENGTH", "RADIUS", "EDGE", "MIDTONES", "SPLIT" })
        t.eq(got.requires_gpu_next, false, "no DYNAMIC params and no gpu-next-only built-ins")
        for _, p in ipairs(got.params) do
            t.ok(p.min ~= nil and p.max ~= nil, p.name .. " has a range")
            t.ok(p.default >= p.min and p.default <= p.max, p.name .. " default inside its range")
        end
    end)
end
