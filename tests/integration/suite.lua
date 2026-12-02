-- hookdial integration suite: drives the real script on a real renderer and checks pixels.
--
-- Run with tests/integration/run.ps1 or run.sh, which start mpv once per renderer:
--   mpv --no-config --vo=<gpu-next|gpu> --script=hookdial --script=tests/integration/suite.lua
--       av://lavfi:color=c=0x808080:size=320x240:rate=30
-- The source is a flat grey frame (128). Every test shader multiplies it by a value, so the
-- centre pixel of a `screenshot-raw video` (which includes glsl-shaders) shows what mpv
-- applied. Prints "[suite] PASS ..." / "FAIL ..." / "SKIP ..." lines and quits with 0 when
-- everything passed, 1 on a failure, 2 on a suite error, 3 when the watchdog fires.

local mp = require("mp")
local utils = require("mp.utils")

local WATCHDOG = 90
local GREY = 128

local source = debug.getinfo(1, "S").source:gsub("^@", "")
local root = utils.join_path(utils.getcwd(), source):gsub("\\", "/"):gsub("/tests/integration/suite%.lua$", "")
local tmp = root .. "/tests/tmp"
local shaders = root .. "/tests/integration/shaders"

local fails, passes, logs = 0, 0, {}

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
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

local function check(ok, what)
    if ok then
        passes = passes + 1
    else
        fails = fails + 1
    end
    print((ok and "PASS " or "FAIL ") .. what)
end

local function skip(what)
    print("SKIP " .. what)
end

-- The centre pixel's red value (the frame is grey, so one channel is enough), or nil.
local function pixel()
    local s = mp.command_native({ "screenshot-raw", "video", "bgra" })
    if not s or not s.data then
        return nil
    end
    local off = math.floor(s.h / 2) * s.stride + math.floor(s.w / 2) * 4
    return s.data:byte(off + 3)
end

-- A signature of vo-passes that changes whenever a frame is rendered. `count` alone stops
-- at the sample buffer's size (256), so the last sample of each pass is included too.
local function rendered()
    local p = mp.get_property_native("vo-passes") or {}
    local parts = {}
    for _, kind in ipairs({ "fresh", "redraw" }) do
        for i, e in ipairs(p[kind] or {}) do
            parts[#parts + 1] = kind .. i .. ":" .. tostring(e.count) .. ":" .. tostring(e.last)
        end
    end
    return table.concat(parts, ",")
end

-- For a failure message: how many fresh and redraw passes, and their sample counts and last times.
local function passes_summary()
    local p = mp.get_property_native("vo-passes") or {}
    local out = {}
    for _, kind in ipairs({ "fresh", "redraw" }) do
        local list = p[kind] or {}
        local first = list[1] or {}
        out[#out + 1] =
            string.format("%s %d (first: count %s, last %s)", kind, #list, tostring(first.count), tostring(first.last))
    end
    return table.concat(out, "; ")
end

-- Coroutine helpers: the suite body runs as a coroutine resumed by timers.
local co

local function sleep(seconds)
    mp.add_timeout(seconds, function()
        local ok, err = coroutine.resume(co)
        if not ok then
            print("FAIL suite error: " .. tostring(err))
            mp.command("quit 2")
        end
    end)
    coroutine.yield()
end

-- Polls fn every 0.1 s until it returns a truthy value or timeout seconds pass.
local function wait_for(fn, timeout)
    local deadline = mp.get_time() + (timeout or 3)
    while true do
        local v = fn()
        if v or mp.get_time() > deadline then
            return v
        end
        sleep(0.1)
    end
end

local function near(a, b, tol)
    return a ~= nil and math.abs(a - b) <= (tol or 2)
end

local function expect_pixel(want, what, timeout)
    local got
    wait_for(function()
        got = pixel()
        return near(got, want)
    end, timeout)
    check(near(got, want), string.format("%s: pixel %s, want %d", what, tostring(got), want))
end

local function key(k)
    mp.command("keypress " .. k)
end

local function hookdial(...)
    mp.commandv("script-message-to", "hookdial", ...)
end

-- Opens the menu and waits until it holds the keyboard, so key presses can't reach mpv's
-- own bindings (seeks) first.
local function open_menu()
    hookdial("open")
    local ok = wait_for(function()
        return mp.get_property_native("user-data/hookdial/open") == true
    end, 3)
    if not ok then
        error("the menu did not open")
    end
end

local function opts()
    return mp.get_property("glsl-shader-opts", "")
end

local function shader_list()
    return mp.get_property_native("glsl-shaders") or {}
end

local function logged(pattern)
    for _, l in ipairs(logs) do
        if l:find(pattern) then
            return l
        end
    end
end

-- Puts working copies of the integration shaders under tests/tmp and loads one of them.
local function use(name)
    hookdial("close")
    local path = tmp .. "/" .. name .. ".glsl"
    write(path, read(shaders .. "/" .. name .. ".glsl"))
    mp.set_property_native("glsl-shaders", { path })
    sleep(0.3)
    return path
end

-- What is on screen, for the paused-redraw checks. screenshot-raw renders a frame of its own,
-- so it cannot show whether mpv redrew; vo-passes can, except on OpenGL, where a pass's GPU
-- timing is read back only 8 uses later (ra_gl.c, GL_QUERY_OBJECT_NUM), so one redraw while
-- paused leaves no trace. With HOOKDIAL_TEST_SCREEN=xwd (CI, under Xvfb) the suite reads its
-- own window back from the X server instead.
local SCREEN = os.getenv("HOOKDIAL_TEST_SCREEN")
local TITLE = "hookdial integration suite"

-- XWD header fields are 32-bit big-endian (xwd writes them in network order).
local function be32(s, i)
    local a, b, c, d = s:byte(i + 1, i + 4)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

-- The centre pixel of the suite's window as the X server has it (grey: one channel), or nil.
local function screen_pixel()
    local r = mp.command_native({
        name = "subprocess",
        args = { "xwd", "-silent", "-name", TITLE },
        capture_stdout = true,
        playback_only = false,
    })
    local s = r and r.stdout
    if type(s) ~= "string" or #s < 100 then
        return nil
    end
    local header, w, h = be32(s, 0), be32(s, 16), be32(s, 20)
    local bpp, bpl, ncolors = be32(s, 44), be32(s, 48), be32(s, 76)
    if bpp ~= 32 then
        return nil
    end
    local off = header + ncolors * 12 + math.floor(h / 2) * bpl + math.floor(w / 2) * 4
    return s:byte(off + 2)
end

-- Pauses and returns true once the renderer is idle (vo-passes stays the same for 0.5 s);
-- the signature is kept in idle_sig. Skips (returns false) when it keeps drawing.
local idle_sig
local function paused_idle()
    mp.set_property_bool("pause", true)
    sleep(1.0)
    local before = rendered()
    sleep(0.5)
    idle_sig = rendered()
    if idle_sig ~= before then
        skip("paused redraw: the renderer kept drawing while paused, so a redraw can't be told apart")
        return false
    end
    return true
end

-- With xwd: the screen shows `old` before the change, so the reading is known to be real.
local function screen_shows(old, what)
    if SCREEN == "xwd" then
        local got = screen_pixel()
        check(near(got, old), string.format("%s: screen pixel %s, want %d", what, tostring(got), old))
    end
end

-- After a change while paused: true once it has been drawn, and a description. With xwd the
-- screen shows `want`; otherwise vo-passes differs from idle_sig.
local function redrawn(want, timeout)
    if SCREEN == "xwd" then
        local got
        local ok = wait_for(function()
            got = screen_pixel()
            return near(got, want)
        end, timeout)
        return ok, string.format("screen pixel %s, want %d", tostring(got), want)
    end
    return wait_for(function()
        return rendered() ~= idle_sig
    end, timeout), passes_summary()
end

local function suite()
    local vo = mp.get_property("current-vo")
    print("renderer " .. tostring(vo) .. ", mpv " .. mp.get_property("mpv-version", "?"))
    mp.set_property("title", TITLE) -- screen_pixel finds the window by it
    write(tmp .. "/integration.pid", tostring(utils.getpid()))

    -- 1. //!PARAM values apply live through glsl-shader-opts.
    use("gain")
    expect_pixel(GREY, "the grey source passes through gain at 1.0")
    open_menu()
    key("Down")
    key("Shift+Right")
    expect_pixel(154, "Shift+Right steps gain to 1.2")
    check(opts() == "gain/gain=1.2", "glsl-shader-opts is " .. opts())

    -- 2. The user's own glsl-shader-opts entry becomes the default; r goes back to it.
    hookdial("close")
    mp.set_property("glsl-shader-opts", "gain/gain=0.5")
    sleep(0.2)
    open_menu()
    expect_pixel(64, "with the menu open, the user's gain/gain=0.5 still applies")
    key("Down")
    key("Shift+Right")
    expect_pixel(90, "stepping from the user's value")
    key("r")
    expect_pixel(64, "r resets to the user's value")
    check(opts() == "gain/gain=0.5", "the user's entry is all that is left: " .. opts())

    -- 3. Paused video redraws after a glsl-shader-opts change (spec section 9), so main needs
    -- no forced redraw. The menu is closed first: redrawing the overlay also renders a frame.
    -- A screenshot renders its own frame, so the check reads vo-passes, not pixels.
    hookdial("close")
    if paused_idle() then
        screen_shows(64, "the paused frame is on screen before the change")
        mp.set_property("glsl-shader-opts", "gain/gain=0.7")
        local ok, how = redrawn(90, 2)
        check(ok, "a glsl-shader-opts change while paused renders a frame (" .. how .. ")")
        expect_pixel(90, "the paused frame shows the new value")
    end
    mp.set_property_bool("pause", false)
    sleep(0.2)
    mp.set_property("glsl-shader-opts", "")
    sleep(0.2)

    -- 4. A #define change swaps in a copy; the original file is not touched.
    local define = use("gain_define")
    local original = read(define)
    open_menu()
    key("Down")
    key("Shift+Right")
    expect_pixel(154, "#define amount stepped to 1.2", 4)
    local list = shader_list()
    check(
        list[1] and list[1]:find("gain_define%.hd%d+x%x+$") ~= nil,
        "a copy is in glsl-shaders: " .. tostring(list[1])
    )
    check(read(define) == original, "the user's file is unchanged")

    -- 5. Hot reload keeps the #define value and picks up the edit. It runs paused with the
    -- menu closed, so it also shows that a glsl-shaders swap redraws a paused frame.
    hookdial("close")
    hookdial("watch", "on")
    sleep(0.3)
    local idle = paused_idle()
    if idle then
        screen_shows(154, "the paused frame is on screen before the reload")
    end
    write(define, (original:gsub("c%.rgb %* amount", "c.rgb * amount * 0.5")))
    if idle then
        local ok, how = redrawn(77, 5)
        check(ok, "a hot reload while paused renders a frame (" .. how .. ")")
    end
    expect_pixel(77, "an edit is reloaded with amount still 1.2", 5)
    mp.set_property_bool("pause", false)

    -- 6. A compile error names the shader and the line in the user's file.
    -- A different length than the original, so the poller sees the restore below even when
    -- both writes land in the same second (mtime has whole seconds).
    local broken = original:gsub("return vec4", "retrun  vec4")
    local line = 0
    for l in (broken .. "\n"):gmatch("(.-)\n") do
        line = line + 1
        if l:find("retrun", 1, true) then
            break
        end
    end
    write(define, broken)
    local msg = wait_for(function()
        return logged("gain_define: line %d+:")
    end, 5)
    check(
        msg ~= nil and msg:find("line " .. line .. ":", 1, true) ~= nil,
        "compile error reported at line " .. line .. ": " .. tostring(msg)
    )
    write(define, original)
    expect_pixel(154, "fixing the file recovers", 5)

    -- 6b. The same broken text again: libplacebo stays silent about a text it has already
    -- rejected, so hookdial must remember the failure itself rather than show the shader as fine.
    -- Publishing rebuilds from the files, so it starts (and settles) before the file changes.
    hookdial("publish", "on")
    local function status()
        local published = mp.get_property_native("user-data/hookdial/shaders") or {}
        return published[1] and published[1].status
    end
    wait_for(function()
        return mp.get_property_native("user-data/hookdial/shaders")
    end, 3)
    write(define, broken)
    check(wait_for(function()
        return status() == "failed" or nil
    end, 5) ~= nil, "the same error again still shows as failed: " .. tostring(status()))
    write(define, original)
    expect_pixel(154, "fixing it again recovers", 5)
    -- The status follows the reload a moment after the picture on a slow renderer.
    wait_for(function()
        return status() ~= "failed" or nil
    end, 3)
    check(status() ~= "failed", "the failure clears once the text compiles: " .. tostring(status()))
    hookdial("publish", "off")
    hookdial("watch", "off")

    -- 7. CONSTANT params recompile (gpu-next only).
    if vo == "gpu-next" then
        use("gain_constant")
        open_menu()
        key("Down")
        key("Shift+Right")
        expect_pixel(154, "CONSTANT gain recompiled at 1.2", 4)
    else
        skip("CONSTANT params need gpu-next")
    end

    -- 8. The API for other scripts (docs/api.md), with the menu closed throughout.
    check(mp.get_property_native("user-data/hookdial/api_version") == 1, "api_version is 1")
    use("gain")
    local function published()
        local l = mp.get_property_native("user-data/hookdial/shaders")
        return l and l[1] and l[1].values and l[1].values[1]
    end
    hookdial("publish", "on")
    local v = wait_for(published, 3)
    check(
        v ~= nil and v.name == "gain" and v.value == 1 and v.min == 0 and v.max == 2,
        "publish on lists the shader and its values: " .. utils.format_json(v or {})
    )
    hookdial("set", "gain", "gain", "1.5")
    expect_pixel(192, "set gain gain 1.5")
    check(
        wait_for(function()
            local p = published()
            return p and p.value == 1.5 and p.changed
        end, 2),
        "the published value follows a set"
    )
    hookdial("step", "1", "gain", "-1", "coarse")
    expect_pixel(166, "step 1 gain -1 coarse goes to 1.3")
    hookdial("reset", "gain")
    expect_pixel(GREY, "reset gain goes back to the default")
    hookdial("set", "gain", "nope", "1")
    check(wait_for(function()
        return logged("set: gain has no value named nope")
    end, 2) ~= nil, "an invalid command logs a warning")
    hookdial("watch", "on")
    check(
        wait_for(function()
            return mp.get_property_native("user-data/hookdial/watching") == true
        end, 2),
        "watching is true while hot reload is on"
    )
    hookdial("watch", "off")
    hookdial("publish", "off")
    check(
        wait_for(function()
            return mp.get_property_native("user-data/hookdial/shaders") == nil
                and mp.get_property_native("user-data/hookdial/watching") == false
        end, 2),
        "publish off removes shaders; watching is false again"
    )

    -- 9. The shader picker. The runners set shader_dir to tests/integration/shaders, which
    -- lists gain, gain_constant and gain_define in that order. mpv's console takes the keys.
    local function ends(shaders_now, ...)
        local want = { ... }
        if #shaders_now ~= #want then
            return false
        end
        for i, name in ipairs(want) do
            if not tostring(shaders_now[i]):find("/" .. name .. ".glsl", 1, true) then
                return false
            end
        end
        return true
    end
    local function console_open()
        return wait_for(function()
            return mp.get_property_native("user-data/mpv/console/open") == true
        end, 3)
    end
    local function menu_back()
        return wait_for(function()
            return mp.get_property_native("user-data/hookdial/open") == true
        end, 3)
    end
    use("gain")
    open_menu()
    key("c")
    check(console_open(), "c opens the picker in the console")
    key("Down")
    key("Down")
    key("ENTER")
    check(
        wait_for(function()
            return ends(shader_list(), "gain_define")
        end, 3),
        "c replaces the selected shader: " .. utils.format_json(shader_list())
    )
    check(menu_back(), "the menu comes back after a pick")
    expect_pixel(GREY, "the picked shader runs")
    key("a")
    console_open()
    key("ENTER")
    check(
        wait_for(function()
            return ends(shader_list(), "gain_define", "gain")
        end, 3),
        "a adds a shader after the others: " .. utils.format_json(shader_list())
    )
    menu_back()
    hookdial("set", "gain", "gain", "0.5")
    expect_pixel(64, "the added shader runs after the first")
    key("x")
    check(
        wait_for(function()
            return ends(shader_list(), "gain_define")
        end, 3),
        "x removes the selected (added) shader: " .. utils.format_json(shader_list())
    )
    expect_pixel(GREY, "the removed shader no longer runs")
    -- A value still waiting to apply when x is pressed: applying it swaps in a new copy and
    -- deletes the old one, so the list must be read after that, not before.
    hookdial("close")
    mp.set_property_native("glsl-shaders", { shaders .. "/gain_define.glsl", shaders .. "/gain.glsl" })
    sleep(0.3)
    open_menu()
    key("Down")
    key("Shift+Right")
    expect_pixel(154, "#define amount at 1.2 before removing the other shader")
    key("Shift+Right")
    key("Down")
    key("x")
    local left
    check(
        wait_for(function()
            local l = shader_list()
            left = l[1]
            return #l == 1 and left:find("gain_define.hd", 1, true) and read(left) ~= nil
        end, 3),
        "x with a value pending keeps a copy that exists: " .. tostring(left)
    )
    expect_pixel(179, "and the pending value (1.4) applied")
    hookdial("close")
    mp.command("script-binding hookdial/pick")
    console_open()
    -- The current shader (gain_define, 4th after "(no shader)") is preselected.
    key("Up")
    key("Up")
    key("Up")
    key("ENTER")
    check(
        wait_for(function()
            return #shader_list() == 0
        end, 3),
        "pick with (no shader) turns every shader off"
    )
    sleep(0.3)
    check(mp.get_property_native("user-data/hookdial/open") == false, "pick does not open the menu")

    hookdial("close")
    mp.set_property_native("glsl-shaders", {})
    print(string.format("RESULT %d passed, %d failed", passes, fails))
    mp.command("quit " .. (fails == 0 and 0 or 1))
end

mp.enable_messages("warn")
mp.register_event("log-message", function(m)
    if m.prefix == "hookdial" then
        logs[#logs + 1] = (m.text:gsub("%s+$", ""))
    end
end)

mp.add_timeout(WATCHDOG, function()
    print("FAIL watchdog: the suite did not finish in " .. WATCHDOG .. " s")
    mp.command("quit 3")
end)

local started = false
mp.register_event("file-loaded", function()
    if started then
        return
    end
    started = true
    co = coroutine.create(suite)
    mp.add_timeout(0.5, function()
        local ok, err = coroutine.resume(co)
        if not ok then
            print("FAIL suite error: " .. tostring(err))
            mp.command("quit 2")
        end
    end)
end)
