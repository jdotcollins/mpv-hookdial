-- hookdial unit test runner. Runs inside mpv, so no separate Lua install is needed.
--
--   mpv --no-config --idle=yes --vo=null --ao=null --msg-level=all=warn,runner=info \
--       --script=tests/runner.lua [--script-opts=runner-filter=params,runner-dir=tests/unit]
--
-- Or use tests/run.ps1 / tests/run.sh, which also check that a failing test exits non-zero.
--
-- Each tests/unit/test_*.lua file returns function(t), where t.test(name, fn) registers a
-- test and t.eq / t.ok / t.near / t.raises / t.fixture are the helpers. Exit codes: 0 all
-- passed, 1 at least one test failed, 2 the runner itself failed (no tests, load error).

local mp = require("mp")

-- Everything that can fail runs inside run(), under xpcall at the bottom, so any error ends
-- mpv with exit code 2 instead of leaving it idle. (A syntax error in this file still can't
-- be caught here; run.ps1 and run.sh kill mpv after a timeout for that case.)
local utils, root

local function dirname(path)
    return (path:gsub("[/\\][^/\\]*$", ""))
end

local function log(...)
    mp.msg.info(string.format(...))
end

-- Deep comparison --------------------------------------------------------------------------

local function describe(v)
    if type(v) == "string" then
        return string.format("%q", v)
    end
    return tostring(v)
end

local function deep_diff(actual, expected, path)
    if type(actual) ~= type(expected) then
        return string.format(
            "%s: expected %s %s, got %s %s",
            path,
            type(expected),
            describe(expected),
            type(actual),
            describe(actual)
        )
    end
    if type(expected) ~= "table" then
        if actual ~= expected then
            return string.format("%s: expected %s, got %s", path, describe(expected), describe(actual))
        end
        return nil
    end
    local keys, seen = {}, {}
    for k in pairs(expected) do
        keys[#keys + 1] = k
        seen[k] = true
    end
    for k in pairs(actual) do
        if not seen[k] then
            keys[#keys + 1] = k
        end
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    for _, k in ipairs(keys) do
        local sub = type(k) == "number" and string.format("%s[%d]", path, k) or (path .. "." .. tostring(k))
        local d = deep_diff(actual[k], expected[k], sub)
        if d then
            return d
        end
    end
    return nil
end

-- Test API -----------------------------------------------------------------------------------

local Failure = {}
Failure.__index = Failure

local function fail(msg, level)
    error(setmetatable({ msg = msg }, Failure), (level or 1) + 1)
end

local function make_api(file, registry)
    local t = {}

    function t.test(name, fn)
        assert(type(name) == "string" and type(fn) == "function", "t.test(name, fn)")
        registry[#registry + 1] = { file = file, name = name, fn = fn }
    end

    function t.eq(actual, expected, msg)
        local d = deep_diff(actual, expected, "value")
        if d then
            fail((msg and (msg .. ": ") or "") .. d, 2)
        end
    end

    function t.ok(v, msg)
        if not v then
            fail(msg or "expected a truthy value", 2)
        end
    end

    function t.near(actual, expected, eps, msg)
        eps = eps or 1e-9
        if type(actual) ~= "number" or math.abs(actual - expected) > eps then
            fail(
                string.format(
                    "%sexpected %s within %g, got %s",
                    msg and (msg .. ": ") or "",
                    describe(expected),
                    eps,
                    describe(actual)
                ),
                2
            )
        end
    end

    function t.raises(fn, pattern, msg)
        local okk, err = pcall(fn)
        if okk then
            fail(msg or "expected an error", 2)
        end
        local text = type(err) == "table" and err.msg or tostring(err)
        if pattern and not text:find(pattern) then
            fail(string.format("error %q does not match %q", text, pattern), 2)
        end
        return text
    end

    function t.fixture_path(name)
        return root .. "/tests/fixtures/" .. name
    end

    function t.fixture(name)
        local f = assert(io.open(t.fixture_path(name), "rb"))
        local text = f:read("*a")
        f:close()
        return text
    end

    t.root = root
    return t
end

-- Run ----------------------------------------------------------------------------------------

local function run()
    utils = require("mp.utils")
    local opts = {
        filter = "", -- only run tests whose "<file>: <name>" contains this text
        dir = "tests/unit", -- relative to the repo root
    }
    require("mp.options").read_options(opts, "runner")

    local source = debug.getinfo(1, "S").source:gsub("^@", "")
    root = dirname(dirname(utils.join_path(utils.getcwd(), source))):gsub("\\", "/")
    package.path = root .. "/hookdial/?.lua;" .. root .. "/tests/?.lua;" .. package.path

    log(
        "hookdial tests: %s%s, mpv %s",
        _VERSION,
        rawget(_G, "jit") and (" / " .. jit.version) or "",
        mp.get_property("mpv-version", "?")
    )

    local dir = root .. "/" .. opts.dir
    local files = utils.readdir(dir, "files")
    if not files then
        log("FAIL cannot read test directory %s", dir)
        return 2
    end
    table.sort(files)

    local registry, load_errors = {}, 0
    for _, name in ipairs(files) do
        if name:match("^test_.*%.lua$") then
            local chunk, err = loadfile(dir .. "/" .. name)
            local okk = chunk ~= nil
            if okk then
                local register
                okk, register = pcall(chunk)
                if okk and type(register) == "function" then
                    okk, err = pcall(register, make_api(name:gsub("%.lua$", ""), registry))
                elseif okk then
                    okk, err = false, "file must return function(t)"
                else
                    err = register
                end
            end
            if not okk then
                load_errors = load_errors + 1
                log("FAIL %s did not load: %s", name, tostring(err))
            end
        end
    end

    local passed, failed, skipped = 0, 0, 0
    for _, case in ipairs(registry) do
        local label = case.file .. ": " .. case.name
        if opts.filter ~= "" and not label:find(opts.filter, 1, true) then
            skipped = skipped + 1
        else
            local okk, err = xpcall(case.fn, function(e)
                if getmetatable(e) == Failure then
                    return e.msg
                end
                return debug.traceback(tostring(e), 2)
            end)
            if okk then
                passed = passed + 1
                log("ok   %s", label)
            else
                failed = failed + 1
                log("FAIL %s\n     %s", label, (tostring(err):gsub("\n", "\n     ")))
            end
        end
    end

    log("%d passed, %d failed, %d skipped, %d files failed to load", passed, failed, skipped, load_errors)
    if load_errors > 0 then
        return 2
    end
    if passed + failed == 0 then
        log("FAIL no tests ran")
        return 2
    end
    return failed > 0 and 1 or 0
end

local okk, code = xpcall(run, debug.traceback)
if not okk then
    log("FAIL runner crashed: %s", tostring(code))
    code = 2
end
mp.commandv("quit", tostring(code))
