-- Keeps the fixture shaders, tests/fixtures/expected.lua and the captured logs in step, so a
-- fixture can't be added or renamed without its ground truth.
local utils = require("mp.utils")

return function(t)
    local expected = dofile(t.fixture_path("expected.lua"))

    local function list(dir, pattern)
        local out = {}
        for _, name in ipairs(utils.readdir(t.fixture_path(dir), "files") or {}) do
            local stem = name:match(pattern)
            if stem then
                out[#out + 1] = stem
            end
        end
        table.sort(out)
        return out
    end

    t.test("every fixture shader has an expected.lua entry and the reverse", function()
        local shaders = list("shaders", "^(.*)%.glsl$")
        local names = {}
        for name in pairs(expected) do
            names[#names + 1] = name
        end
        table.sort(names)
        t.eq(shaders, names)
    end)

    t.test("every entry states loads for both renderers and a parse result", function()
        for name, entry in pairs(expected) do
            t.eq(type(entry.loads.gpu), "boolean", name .. ".loads.gpu")
            t.eq(type(entry.loads["gpu-next"]), "boolean", name .. ".loads.gpu-next")
            for _, key in ipairs({ "params", "auto", "defines", "skipped_defines", "errors" }) do
                t.eq(type(entry.parse[key]), "table", name .. ".parse." .. key)
            end
            t.eq(type(entry.parse.requires_gpu_next), "boolean", name .. ".parse.requires_gpu_next")
        end
    end)

    t.test("a fixture that fails only on gpu-next has only trailing_text errors", function()
        for name, entry in pairs(expected) do
            if not entry.loads["gpu-next"] and entry.loads.gpu then
                t.ok(#entry.parse.errors > 0, name)
                for _, err in ipairs(entry.parse.errors) do
                    t.eq(err.kind, "trailing_text", name)
                end
            end
        end
    end)

    t.test("requires_gpu_next matches the measured vo=gpu result", function()
        for name, entry in pairs(expected) do
            if entry.loads["gpu-next"] and #entry.parse.errors == 0 then
                t.eq(entry.loads.gpu, not entry.parse.requires_gpu_next, name)
            end
        end
    end)

    t.test("every captured log belongs to a fixture that fails on that renderer", function()
        for _, stem in ipairs(list("logs", "^(.*)%.jsonl$")) do
            local vo, name = stem:match("^(.-)%.(.*)$")
            t.ok(expected[name], stem .. ": unknown fixture")
            t.eq(expected[name].loads[vo], false, stem .. ": logs are only kept for failures")
        end
    end)

    t.test("every fixture that fails on a renderer has a captured log for it", function()
        local have = {}
        for _, stem in ipairs(list("logs", "^(.*)%.jsonl$")) do
            have[stem] = true
        end
        for name, entry in pairs(expected) do
            for _, vo in ipairs({ "gpu", "gpu-next" }) do
                if not entry.loads[vo] then
                    t.ok(have[vo .. "." .. name], "missing logs/" .. vo .. "." .. name .. ".jsonl")
                end
            end
        end
    end)

    t.test("captured logs are JSON lines with prefix, level and text", function()
        for _, stem in ipairs(list("logs", "^(.*)%.jsonl$")) do
            local text = t.fixture("logs/" .. stem .. ".jsonl")
            local count = 0
            for line in text:gmatch("[^\n]+") do
                local msg = utils.parse_json(line)
                t.ok(msg and msg.prefix and msg.level and msg.text, stem .. ": bad line " .. line)
                count = count + 1
            end
            t.ok(count > 0, stem .. ": empty")
        end
    end)
end
