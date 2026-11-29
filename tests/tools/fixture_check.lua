-- Loads every fixture shader into a real mpv, one at a time, and checks that it loads (or
-- fails) on the current renderer exactly as tests/fixtures/expected.lua says. Needs a GPU
-- and opens a small window, so it is a local pre-release check, not part of CI.
--
--   mpv --no-config --vo=gpu-next --geometry=160x120 --keep-open=yes --osd-level=0 \
--       --msg-level=all=warn,fixture_check=info --script=tests/tools/fixture_check.lua \
--       "av://lavfi:color=c=0x808080:s=160x120:d=600"
--
-- With --script-opts=fixture_check-write_logs=yes it also saves the warn/error log messages
-- each fixture produced, exactly as a script receives them (prefix, level, text), to
-- tests/fixtures/logs/<vo>.<fixture>.jsonl. errors.lua is tested against those files.

local mp = require("mp")
local utils = require("mp.utils")
local options = require("mp.options")

local opts = { write_logs = false, settle = 1.0 }
options.read_options(opts, "fixture_check")

local function dirname(path)
    return (path:gsub("[/\\][^/\\]*$", ""))
end

local source = debug.getinfo(1, "S").source:gsub("^@", "")
local root = dirname(dirname(dirname(utils.join_path(utils.getcwd(), source)))):gsub("\\", "/")
local shader_dir = root .. "/tests/fixtures/shaders"
local expected = dofile(root .. "/tests/fixtures/expected.lua")

local names = {}
for name in pairs(expected) do
    names[#names + 1] = name
end
table.sort(names)

local capturing, buffer = false, {}
mp.enable_messages("warn")
mp.register_event("log-message", function(e)
    if capturing and e.prefix:find("^vo") then
        buffer[#buffer + 1] = {
            prefix = e.prefix,
            level = e.level,
            -- Keep fixtures machine-independent.
            text = (e.text:gsub(shader_dir:gsub("%p", "%%%0"), "<fixtures>")),
        }
    end
end)

local vo, index, failures, started = nil, 0, 0, false

local function write_log(name)
    local path = string.format("%s/tests/fixtures/logs/%s.%s.jsonl", root, vo, name)
    local f = assert(io.open(path, "wb"))
    for _, msg in ipairs(buffer) do
        f:write(utils.format_json(msg), "\n")
    end
    f:close()
end

local step
step = function()
    index = index + 1
    local name = names[index]
    if not name then
        mp.msg.info(string.format("%s: %d of %d fixtures as expected", vo, #names - failures, #names))
        mp.commandv("quit", failures > 0 and "1" or "0")
        return
    end
    buffer, capturing = {}, true
    mp.set_property_native("glsl-shaders", { shader_dir .. "/" .. name .. ".glsl" })
    mp.add_timeout(opts.settle, function()
        capturing = false
        local errors = 0
        for _, msg in ipairs(buffer) do
            if msg.level == "error" or msg.level == "fatal" then
                errors = errors + 1
            end
        end
        local loads, want = errors == 0, expected[name].loads[vo]
        if loads ~= want then
            failures = failures + 1
        end
        mp.msg.info(
            string.format(
                "%s %-9s %-18s loads=%-5s expected=%s",
                loads == want and "ok  " or "FAIL",
                vo,
                name,
                tostring(loads),
                tostring(want)
            )
        )
        if opts.write_logs and #buffer > 0 then
            write_log(name)
        end
        mp.set_property_native("glsl-shaders", {})
        mp.add_timeout(0.3, step)
    end)
end

mp.observe_property("vo-configured", "bool", function(_, configured)
    if configured and not started then
        started = true
        vo = mp.get_property("current-vo")
        mp.add_timeout(0.5, step)
    end
end)
