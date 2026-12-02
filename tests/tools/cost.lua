-- GPU cost of every shader in a folder, from mpv's own per-pass GPU timers (vo-passes). Needs a GPU
-- and opens a window; a local tool, not part of CI. Run it with tests/tools/cost.ps1, which runs
-- the scenarios below, or by hand:
--
--   mpv --no-config --vo=gpu-next --ao=null --hidpi-window-scale=no --geometry=640x360 \
--       --keep-open=yes --osd-level=0 --msg-level=all=warn,cost=info --script=tests/tools/cost.lua \
--       --script-opts=cost-dir=C:/shaders,cost-out=tests/tmp/cost,cost-label=down \
--       "av://lavfi:testsrc2=s=1920x1080:r=30,format=yuv420p"
--
-- For every *.glsl / *.hook file under cost-dir (recursively) it sets glsl-shaders to that file
-- alone, lets it render for `settle` seconds and reads vo-passes' fresh passes:
--   total_us  sum of the passes' average GPU time per frame, minus the same sum with no shader
--             (the baseline, measured at the start and again every `rebase` shaders): what the
--             shader adds, including built-in passes it changes (a prescaler replaces mpv's own
--             scaling, for one);
--   own_us    the average time of the passes the baseline does not have: the shader's own passes;
--   peak_us   the highest single-frame time among those passes.
-- Every number is the mean of each pass's last `window` frame samples, not vo-passes' own `avg`:
-- that averages up to 256 frames, which for mpv's built-in passes reach back into the previous
-- shader. `settle` must leave at least `window` new frames (3 s at 30 fps: 90 > 45). mpv compiles a
-- shader while rendering its first frame, which takes over 10 s for large ones (ArtCNN) and blocks
-- rendering, so `settle` is counted from the second frame rendered after the shader was set, not
-- from setting it, and only while frames keep coming: libplacebo can compile a further pass seconds
-- later, and a pause of more than 0.25 s restarts `settle`. A shader that renders no frame (or no
-- settled stretch) within `max_wait` seconds is "failed". A frame is detected by vo-passes changing
-- (each pass's last time and sample count), which would miss one only if every pass repeated its
-- last time exactly once the counts stopped growing at 256.
-- status: "ok"; "notrun" (no pass of its own and no measurable cost: its hooks or WHEN conditions
-- did not apply here, e.g. a prescaler while the video is being shrunk); "ambiguous" (no pass of
-- its own but a cost above `noise` us: it replaced or changed a built-in pass of the same name, so
-- own_us cannot be told apart and total_us is the figure to use); "failed" (mpv logged an error
-- or a fatal message for it).
-- Writes cost-<label>.tsv to cost-out (which must exist) and quits; exit 0, or 2 when the folder has
-- no shaders or the file cannot be written.
-- Known limit: an error mpv logs while unloading one shader lands on the next shader's row.
-- Timings are for this GPU at its current clocks: compare shaders with each other, not across PCs.

local mp = require("mp")
local utils = require("mp.utils")
local options = require("mp.options")

local opts = { dir = "", out = ".", label = "run", settle = 3.0, rebase = 40, window = 45, noise = 30, max_wait = 120 }
options.read_options(opts, "cost")

local files = {}
local function walk(dir)
    for _, name in ipairs(utils.readdir(dir, "dirs") or {}) do
        if name ~= ".git" then
            walk(dir .. "/" .. name)
        end
    end
    for _, name in ipairs(utils.readdir(dir, "files") or {}) do
        if name:match("%.glsl$") or name:match("%.hook$") then
            files[#files + 1] = dir .. "/" .. name
        end
    end
end

local errors_seen = {}
mp.enable_messages("error")
mp.register_event("log-message", function(m)
    if m.prefix:sub(1, 3) == "vo/" and (m.level == "error" or m.level == "fatal") then
        errors_seen[#errors_seen + 1] = (m.text:gsub("%s+$", ""))
    end
end)

-- The fresh passes now: list of { desc, avg, peak } in microseconds, over each pass's last
-- `window` samples (the newest are last in vo-passes' samples list).
local function passes()
    local p = mp.get_property_native("vo-passes") or {}
    local out = {}
    for _, e in ipairs(p.fresh or {}) do
        local s = e.samples or {}
        local first = math.max(1, #s - opts.window + 1)
        local total, peak, n = 0, 0, 0
        for k = first, #s do
            total, n = total + s[k], n + 1
            peak = math.max(peak, s[k])
        end
        local avg = n > 0 and total / n or (e.avg or 0)
        out[#out + 1] = { desc = e.desc or "", avg = avg / 1000, peak = (n > 0 and peak or (e.peak or 0)) / 1000 }
    end
    return out
end

local function sum(list)
    local s = 0
    for _, e in ipairs(list) do
        s = s + e.avg
    end
    return s
end

local baseline = { total = 0, descs = {} }
local function take_baseline()
    local list = passes()
    baseline.total = sum(list)
    baseline.descs = {}
    for _, e in ipairs(list) do
        baseline.descs[e.desc] = (baseline.descs[e.desc] or 0) + 1
    end
    print(string.format("baseline %.1f us in %d passes", baseline.total, #list))
end

local rows = {}
-- Changes whenever mpv renders a frame: every fresh pass's last GPU time and sample count.
local function frame_signature()
    local parts = {}
    for _, e in ipairs((mp.get_property_native("vo-passes") or {}).fresh or {}) do
        parts[#parts + 1] = (e.desc or "") .. "=" .. tostring(e.last) .. "/" .. tostring(e.count)
    end
    return table.concat(parts, ";")
end

-- Calls done(true) once `frames` frames have been rendered since the call, or done(false) after
-- max_wait seconds. Two frames, not one: the first change can be a frame that was already being
-- rendered with the old shaders when they were changed.
local function after_frames(frames, done)
    local last, seen, waited = frame_signature(), 0, 0
    local function look()
        local now = frame_signature()
        if now ~= last then
            last, seen = now, seen + 1
        end
        if seen >= frames then
            done(true)
        elseif waited >= opts.max_wait then
            done(false)
        else
            waited = waited + 0.05
            mp.add_timeout(0.05, look)
        end
    end
    mp.add_timeout(0.05, look)
end

-- Calls done(true) once frames have kept coming for `settle` seconds with no gap over 0.25 s (a
-- gap restarts the count), or done(false) after max_wait seconds.
local function after_steady_rendering(done)
    local t0 = mp.get_time()
    local last, last_change, start = frame_signature(), t0, t0
    local function look()
        local now, sig = mp.get_time(), frame_signature()
        if sig ~= last then
            last, last_change = sig, now
            start = start or now
        elseif now - last_change > 0.25 then
            start = nil
        end
        if start and now - start >= opts.settle then
            done(true)
        elseif now - t0 >= opts.max_wait then
            done(false)
        else
            mp.add_timeout(0.05, look)
        end
    end
    mp.add_timeout(0.05, look)
end

-- Sets glsl-shaders, then calls done once the new pipeline has rendered steadily for `settle`
-- seconds; `stalled` says whether it never got there.
local stalled = false
local function load_and_settle(list, done)
    mp.set_property_native("glsl-shaders", list)
    after_frames(2, function(rendered)
        if not rendered then
            stalled = true
            done()
            return
        end
        after_steady_rendering(function(steady)
            stalled = not steady
            done()
        end)
    end)
end

local function measure(file)
    if stalled then
        errors_seen[#errors_seen + 1] = string.format("no steady rendering within %g s", opts.max_wait)
    end
    local list = passes()
    local left = {}
    for k, v in pairs(baseline.descs) do
        left[k] = v
    end
    local own, peak, n = 0, 0, 0
    for _, e in ipairs(list) do
        if (left[e.desc] or 0) > 0 then
            left[e.desc] = left[e.desc] - 1
        else
            own, n = own + e.avg, n + 1
            peak = math.max(peak, e.peak)
        end
    end
    local total = sum(list) - baseline.total
    local status = "ok"
    if #errors_seen > 0 then
        status = "failed"
    elseif n == 0 then
        status = total > opts.noise and "ambiguous" or "notrun"
    end
    local rel = file:sub(#opts.dir + 2)
    rows[#rows + 1] = {
        file = rel,
        status = status,
        passes = n,
        total = total,
        own = own,
        peak = peak,
        error = errors_seen[1] or "",
    }
    print(string.format("%-7s %8.1f us %3d passes  %s", status, rows[#rows].total, n, rel))
end

local function write_out()
    local path = utils.join_path(opts.out, "cost-" .. opts.label .. ".tsv")
    local f, err = io.open(path, "wb")
    if not f then
        -- quit rather than raise: an error here would leave mpv playing the endless source
        print("cannot write " .. path .. ": " .. tostring(err) .. " (does cost-out exist?)")
        mp.command("quit 2")
        return false
    end
    f:write("file\tstatus\tpasses\ttotal_us\town_us\tpeak_us\terror\n")
    for _, r in ipairs(rows) do
        f:write(
            string.format(
                "%s\t%s\t%d\t%.1f\t%.1f\t%.1f\t%s\n",
                r.file,
                r.status,
                r.passes,
                r.total,
                r.own,
                r.peak,
                (r.error:gsub("[\t\n]", " "))
            )
        )
    end
    f:close()
    local ok = {}
    for _, r in ipairs(rows) do
        if r.status == "ok" then
            ok[#ok + 1] = r
        end
    end
    table.sort(ok, function(a, b)
        return a.total > b.total
    end)
    print(string.format("wrote %s: %d shaders", path, #rows))
    print("heaviest:")
    for k = 1, math.min(15, #ok) do
        print(string.format("  %9.1f us  %s", ok[k].total, ok[k].file))
    end
    return true
end

local i = 0
local function step()
    if i > 0 then
        measure(files[i])
    end
    i = i + 1
    if i > #files then
        mp.set_property_native("glsl-shaders", {})
        if write_out() then
            mp.command("quit 0")
        end
        return
    end
    errors_seen = {}
    if i > 1 and (i - 1) % opts.rebase == 0 then
        -- GPU clocks drift over a long run: measure the empty pipeline again now and then.
        load_and_settle({}, function()
            if stalled then
                print("empty pipeline did not render steadily; keeping the previous baseline")
            else
                take_baseline()
            end
            errors_seen = {}
            load_and_settle({ files[i] }, step)
        end)
        return
    end
    load_and_settle({ files[i] }, step)
end

mp.register_event("file-loaded", function()
    walk(opts.dir)
    table.sort(files)
    if #files == 0 then
        print("no shaders under " .. opts.dir)
        mp.command("quit 2")
        return
    end
    mp.add_timeout(opts.settle + 2, function() -- warm up, then the empty pipeline
        print(
            string.format(
                "%d shaders; video %dx%d in a %dx%d window; %s",
                #files,
                mp.get_property_number("width", 0),
                mp.get_property_number("height", 0),
                mp.get_property_number("osd-width", 0),
                mp.get_property_number("osd-height", 0),
                mp.get_property("current-vo", "?")
            )
        )
        take_baseline()
        step()
    end)
end)
