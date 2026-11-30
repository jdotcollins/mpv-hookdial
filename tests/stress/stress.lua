-- hookdial stress run: drives the real script with random input for a set time and checks
-- that it stays consistent. Not a feature suite (tests/integration does that); this looks
-- for crashes, Lua errors, leaked shader copies, a stuck menu or console, and drift between
-- glsl-shaders and the shaders hookdial knows about.
--
-- Started by tests/stress/run.ps1, which gives mpv an isolated --config-dir with copies of
-- the shaders (this script rewrites them) and samples mpv's memory from outside.
--
-- Script options (--script-opts=stress-<name>=<value>):
--   minutes  how long to run (default 30)
--   dir      folder holding the shader copies to use and rewrite (required)
--   out      folder for report.txt and mpv.pid (required)
--   seed     random seed (default: the time)
--
-- Actions, picked at random with weights, 40-250 ms apart: menu keys (move, adjust in
-- bursts, reset), the console flows (Enter a value, save, load and delete presets) with
-- valid and invalid input, hot reload on and off, rewriting shader files, writing a broken
-- version and fixing it, a file that vanishes for a moment, changes to glsl-shaders and
-- glsl-shader-opts from outside, reload, pause and frame step, window resizes.
--
-- Checks every 5 s and at the end (exit code 1 when any failed): no Lua error in the log;
-- every glsl-shaders entry is a known shader or an existing hookdial copy; copies stay
-- bounded; every minute the menu opens and closes on request; at the end a slider change
-- still reaches glsl-shader-opts.

local mp = require("mp")
local utils = require("mp.utils")

local MINUTES = tonumber(mp.get_opt("stress-minutes") or "") or 30
local DIR = assert(mp.get_opt("stress-dir"), "stress-dir is required"):gsub("\\", "/")
local OUT = assert(mp.get_opt("stress-out"), "stress-out is required"):gsub("\\", "/")
local SEED = tonumber(mp.get_opt("stress-seed") or "") or os.time()
math.randomseed(SEED)

local PID = mp.get_property_number("pid")
local TEMP = (os.getenv("TEMP") or os.getenv("TMP") or os.getenv("TMPDIR") or "/tmp"):gsub("\\", "/")
local started = mp.get_time()

local fails = {} -- text -> count
local actions = {} -- name -> count
local logs = {} -- "prefix level text" with digits as # -> count
local max_copies, checks = 0, 0

local function fail(what)
    fails[what] = (fails[what] or 0) + 1
    print("FAIL " .. what)
end

local function read(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local s = f:read("*a")
    f:close()
    return s
end

local function write(path, text)
    local f = io.open(path, "wb")
    if not f then
        return false
    end
    f:write(text)
    f:close()
    return true
end

-- Shaders -----------------------------------------------------------------------------------

local shaders = {} -- { path, name, text (pristine), small (cheap to rewrite often) }
for _, name in ipairs(utils.readdir(DIR, "files") or {}) do
    if name:match("%.glsl$") then
        local path = DIR .. "/" .. name
        local text = read(path)
        if text then
            shaders[#shaders + 1] = { path = path, name = name, text = text, small = #text < 2000 }
        end
    end
end
table.sort(shaders, function(a, b)
    return a.name < b.name
end)
assert(#shaders > 0, "no .glsl files in " .. DIR)

local known = {}
for _, s in ipairs(shaders) do
    known[s.path] = s
end

local function pick(list)
    return list[math.random(#list)]
end

local function by_name(name)
    for _, s in ipairs(shaders) do
        if s.name == name then
            return s
        end
    end
end

-- Log capture -------------------------------------------------------------------------------

mp.enable_messages("warn")
mp.register_event("log-message", function(e)
    local text = (e.text or ""):gsub("%s+$", "")
    local norm = text:gsub("%d+", "#"):gsub("[A-Za-z]:[/\\][^%s:']*", "<path>"):sub(1, 140)
    local bucket = string.format("%s %s %s", e.prefix or "?", e.level or "?", norm)
    logs[bucket] = (logs[bucket] or 0) + 1
    if text:find("stack traceback", 1, true) or text:find("Lua error", 1, true) then
        fail("Lua error from " .. tostring(e.prefix) .. ": " .. norm)
    elseif (e.prefix == "hookdial" or e.prefix == "console") and text:find("attempt to ", 1, true) then
        fail("script error from " .. e.prefix .. ": " .. norm)
    end
end)

-- Coroutine plumbing ------------------------------------------------------------------------

local co
local function sleep(s)
    mp.add_timeout(s, function()
        local ok, err = coroutine.resume(co)
        if not ok then
            fail("stress script error: " .. tostring(err))
            mp.command("quit 2")
        end
    end)
    coroutine.yield()
end

local function wait_for(fn, timeout)
    local t0 = mp.get_time()
    while mp.get_time() - t0 < timeout do
        if fn() then
            return true
        end
        sleep(0.05)
    end
    return fn()
end

local function key(k)
    mp.command("keypress " .. k)
end

local KEYNAME = { [" "] = "SPACE", ["#"] = "SHARP" }
local function type_text(s)
    for ch in s:gmatch(".") do
        key(KEYNAME[ch] or ch)
        sleep(0.015)
    end
end

local function menu_open()
    return mp.get_property_native("user-data/hookdial/open") == true
end

local function console_open()
    return mp.get_property_native("user-data/mpv/console/open") == true
end

local function close_console()
    if console_open() then
        key("ESC")
        wait_for(function()
            return not console_open()
        end, 2)
    end
end

local function ensure_menu()
    close_console()
    if not menu_open() then
        mp.commandv("script-message-to", "hookdial", "open")
        wait_for(menu_open, 1)
    end
    return menu_open()
end

local function shader_list()
    return mp.get_property_native("glsl-shaders") or {}
end

-- Actions -----------------------------------------------------------------------------------

local VALUES = { "0.5", "1", "0", "2", "-1", "1e30", "abc", "", "0.333333333", "3", "1.5.2", "nan" }
local PRESETS = { "a", "b", "c", "long preset name 01" }

-- A console flow: press `k` in the menu, type, then submit or cancel.
local function console_flow(k, text)
    if not ensure_menu() then
        return
    end
    key(k)
    if not wait_for(console_open, 1.5) then
        actions["  console not opened by " .. k] = (actions["  console not opened by " .. k] or 0) + 1
        -- Enter on a shader row, l or d with no presets for that shader: no console.
        return
    end
    actions["  console opened by " .. k] = (actions["  console opened by " .. k] or 0) + 1
    sleep(0.1)
    if text then
        type_text(text)
    end
    key(math.random() < 0.8 and "ENTER" or "ESC")
    if not wait_for(function()
        return not console_open()
    end, 3) then
        fail("console stayed open after " .. k)
        key("ESC")
    end
    -- hookdial reopens the menu when the console closes
    if not wait_for(menu_open, 2) then
        fail("menu did not come back after the console (" .. k .. ")")
    end
end

local rev = 0
local broken = {} -- path -> true while a broken or missing version is on disk

local function rewrite(s, text)
    if not broken[s.path] then
        write(s.path, text)
    end
end

local function hookdial(...)
    mp.commandv("script-message-to", "hookdial", ...)
end

local ACTIONS = {
    {
        "move",
        12,
        function()
            if ensure_menu() then
                key(pick({ "Up", "Down", "Down", "Up", "PGUP", "PGDWN", "Home", "End" }))
            end
        end,
    },
    {
        "adjust",
        14,
        function()
            if not ensure_menu() then
                return
            end
            local k = pick({ "Left", "Right", "Shift+Left", "Shift+Right", "Ctrl+Left", "Ctrl+Right" })
            for _ = 1, math.random(15) do
                key(k)
                sleep(0.02 + math.random() * 0.05)
            end
        end,
    },
    {
        "reset",
        3,
        function()
            if ensure_menu() then
                key(pick({ "r", "R" }))
            end
        end,
    },
    {
        "enter_value",
        5,
        function()
            console_flow("ENTER", pick(VALUES))
        end,
    },
    {
        "preset_save",
        3,
        function()
            console_flow("s", pick(PRESETS))
        end,
    },
    {
        "preset_load",
        3,
        function()
            console_flow("l", nil)
        end,
    },
    {
        "preset_delete",
        2,
        function()
            console_flow("d", nil)
        end,
    },
    {
        "watch_toggle",
        1,
        function()
            hookdial("watch", "toggle")
        end,
    },
    {
        "watch_on",
        2,
        function()
            hookdial("watch", "on")
        end,
    },
    {
        "rewrite_small",
        6,
        function()
            local small = {}
            for _, s in ipairs(shaders) do
                if s.small then
                    small[#small + 1] = s
                end
            end
            if #small > 0 then
                local s = pick(small)
                rev = rev + 1
                rewrite(s, s.text .. string.rep("\n", rev % 5) .. "// rev " .. rev .. "\n")
            end
        end,
    },
    {
        "rewrite_large",
        1,
        function()
            local s = pick(shaders)
            rev = rev + 1
            rewrite(s, s.text .. "\n// rev " .. rev .. "\n")
        end,
    },
    {
        "break_and_fix",
        1,
        function()
            local s = pick(shaders)
            if broken[s.path] then
                return
            end
            write(s.path, s.text .. "\nvec4 broken_by_stress( {\n")
            broken[s.path] = true
            mp.add_timeout(1 + math.random() * 2.5, function()
                write(s.path, s.text)
                broken[s.path] = nil
            end)
        end,
    },
    {
        "vanish",
        1,
        function()
            local s = pick(shaders)
            if broken[s.path] then
                return
            end
            os.remove(s.path)
            broken[s.path] = true
            mp.add_timeout(0.5 + math.random() * 1.5, function()
                write(s.path, s.text)
                broken[s.path] = nil
            end)
        end,
    },
    {
        "list_toggle",
        3,
        function()
            mp.commandv("change-list", "glsl-shaders", "toggle", pick(shaders).path)
        end,
    },
    {
        "list_set",
        2,
        function()
            local list, used = {}, {}
            for _ = 1, math.random(0, 4) do
                local s = pick(shaders)
                if not used[s] then
                    used[s] = true
                    list[#list + 1] = s.path
                end
            end
            mp.set_property_native("glsl-shaders", list)
        end,
    },
    {
        "external_opts",
        2,
        function()
            mp.set_property(
                "glsl-shader-opts",
                pick({
                    "",
                    "gain/gain=" .. string.format("%.2f", math.random() * 2),
                    "gain/gain=0.5,gain_constant/gain=1.5",
                    "nonexistent/x=1",
                })
            )
        end,
    },
    {
        "reload",
        1,
        function()
            hookdial("reload")
        end,
    },
    {
        "playback",
        3,
        function()
            mp.command(pick({ "cycle pause", "frame-step", "set pause no", "set pause no", "set speed 1.5" }))
        end,
    },
    {
        "close_menu",
        2,
        function()
            if menu_open() then
                key(pick({ "ESC", "Alt+h" }))
            end
        end,
    },
    {
        "resize",
        1,
        function()
            mp.set_property_number("window-scale", pick({ 0.25, 0.375, 0.5 }))
        end,
    },
}

local total_weight = 0
for _, a in ipairs(ACTIONS) do
    total_weight = total_weight + a[2]
end

local function random_action()
    local x = math.random() * total_weight
    for _, a in ipairs(ACTIONS) do
        x = x - a[2]
        if x <= 0 then
            return a
        end
    end
    return ACTIONS[#ACTIONS]
end

-- Checks ------------------------------------------------------------------------------------

local COPY = "%.hd" .. PID .. "x%d+$"

local function copies()
    local out = {}
    for _, name in ipairs(utils.readdir(TEMP, "files") or {}) do
        if name:find(COPY) then
            out[#out + 1] = name
        end
    end
    return out
end

local function check_state()
    checks = checks + 1
    local n = #copies()
    max_copies = math.max(max_copies, n)
    -- At most one live copy per shader in the list, plus a few just replaced; more is a leak.
    if n > #shaders + 6 then
        fail(string.format("more than %d shader copies in the temp folder", #shaders + 6))
    end
    for _, path in ipairs(shader_list()) do
        local p = path:gsub("\\", "/")
        if not known[p] then
            if not p:find(COPY) then
                fail("glsl-shaders has an unknown entry: " .. p:gsub("^.*/", ""))
            elseif not read(p) then
                -- A copy can be deleted just as the list changes: look again a bit later.
                sleep(1)
                for _, again in ipairs(shader_list()) do
                    if again == path and not read(p) then
                        fail("glsl-shaders keeps a copy that no longer exists")
                    end
                end
            end
        end
    end
end

local function check_menu()
    close_console()
    hookdial("close")
    if not wait_for(function()
        return not menu_open()
    end, 1.5) then
        fail("menu did not close on request")
        return
    end
    hookdial("open")
    if not wait_for(menu_open, 1.5) then
        fail("menu did not open on request")
    end
end

local function sorted_keys(t, cmp)
    local keys = {}
    for k in pairs(t) do
        keys[#keys + 1] = k
    end
    table.sort(keys, cmp)
    return keys
end

local function report(status)
    local lines = {
        "status " .. status,
        string.format(
            "seed %d, %.1f of %d minutes, %d checks, vo %s",
            SEED,
            (mp.get_time() - started) / 60,
            MINUTES,
            checks,
            tostring(mp.get_property("current-vo"))
        ),
        string.format("shaders %d, most copies at once %d", #shaders, max_copies),
        "presets file: "
            .. tostring(read(mp.command_native({ "expand-path", "~~/script-opts/hookdial-presets.json" }))),
        "",
        "failures:",
    }
    local keys = sorted_keys(fails)
    for _, k in ipairs(keys) do
        lines[#lines + 1] = string.format("  %5d  %s", fails[k], k)
    end
    if #keys == 0 then
        lines[#lines + 1] = "  none"
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "actions:"
    for _, k in ipairs(sorted_keys(actions)) do
        lines[#lines + 1] = string.format("  %6d  %s", actions[k], k)
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "log messages at warn and above (digits as #):"
    keys = sorted_keys(logs, function(a, b)
        return logs[a] > logs[b]
    end)
    for i = 1, math.min(#keys, 60) do
        lines[#lines + 1] = string.format("  %6d  %s", logs[keys[i]], keys[i])
    end
    write(OUT .. "/report.txt", table.concat(lines, "\n") .. "\n")
end

-- The end check: restore every file, load one known shader, change its slider once, and the
-- value must reach glsl-shader-opts.
local function final_check()
    for _, s in ipairs(shaders) do
        write(s.path, s.text)
    end
    local gain = by_name("gain.glsl")
    if not gain then
        return
    end
    mp.set_property("glsl-shader-opts", "")
    mp.set_property_native("glsl-shaders", { gain.path })
    sleep(1.5)
    if not ensure_menu() then
        fail("final: the menu does not open")
        return
    end
    key("Home")
    sleep(0.2)
    key("Down") -- the gain row under the shader row
    sleep(0.2)
    key("Right")
    if
        not wait_for(function()
            return (mp.get_property("glsl-shader-opts") or ""):find("gain/gain=", 1, true) ~= nil
        end, 3)
    then
        fail("final: a slider change did not reach glsl-shader-opts")
    end
end

-- Main --------------------------------------------------------------------------------------

local function main()
    write(OUT .. "/mpv.pid", tostring(PID))
    print(string.format("stress: seed %d, %d minutes, %d shaders", SEED, MINUTES, #shaders))
    local start = {}
    for _, name in ipairs({ "gain.glsl", "gain_define.glsl", "gain_constant.glsl" }) do
        if by_name(name) then
            start[#start + 1] = by_name(name).path
        end
    end
    for _, s in ipairs(shaders) do
        if not s.small and #start < 5 then
            start[#start + 1] = s.path
        end
    end
    mp.set_property_native("glsl-shaders", start)
    sleep(2)
    hookdial("watch", "on")

    local deadline = started + MINUTES * 60
    local now = mp.get_time()
    local next_check, next_menu, next_report = now + 5, now + 60, now + 30
    while mp.get_time() < deadline do
        local a = random_action()
        actions[a[1]] = (actions[a[1]] or 0) + 1
        a[3]()
        sleep(0.04 + math.random() * 0.21)
        now = mp.get_time()
        if now >= next_check then
            check_state()
            next_check = now + 5
        end
        if now >= next_menu then
            check_menu()
            next_menu = now + 60
        end
        if now >= next_report then
            report("running")
            next_report = now + 30
        end
    end

    print("stress: final check")
    final_check()
    sleep(3) -- let pending reload timers and copy deletions finish
    check_state()
    local failed = next(fails) ~= nil
    report(failed and "FAILED" or "passed")
    print("stress: " .. (failed and "FAILED" or "passed"))
    mp.command(failed and "quit 1" or "quit 0")
end

mp.register_event("file-loaded", function()
    if co then
        return
    end
    co = coroutine.create(main)
    local ok, err = coroutine.resume(co)
    if not ok then
        fail("stress script error: " .. tostring(err))
        report("error")
        mp.command("quit 2")
    end
end)

-- Watchdog: the run plus five minutes.
mp.add_timeout(MINUTES * 60 + 300, function()
    fail("watchdog: the run did not finish")
    report("watchdog")
    mp.command("quit 3")
end)
