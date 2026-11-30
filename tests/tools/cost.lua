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
-- status: "ok"; "notrun" (no pass of its own: its hooks or WHEN conditions did not apply here, e.g.
-- a prescaler while the video is being shrunk); "failed" (mpv logged an error for it).
-- Writes cost-<label>.tsv to cost-out and quits; exit 0, or 2 when the folder has no shaders.
-- Timings are for this GPU at its current clocks: compare shaders with each other, not across PCs.

local mp = require("mp")
local utils = require("mp.utils")
local options = require("mp.options")

local opts = { dir = "", out = ".", label = "run", settle = 3.0, rebase = 40 }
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
    if m.prefix:sub(1, 3) == "vo/" and m.level == "error" then
        errors_seen[#errors_seen + 1] = (m.text:gsub("%s+$", ""))
    end
end)

-- The fresh passes now: list of { desc, avg, peak } in microseconds.
local function passes()
    local p = mp.get_property_native("vo-passes") or {}
    local out = {}
    for _, e in ipairs(p.fresh or {}) do
        out[#out + 1] = { desc = e.desc or "", avg = (e.avg or 0) / 1000, peak = (e.peak or 0) / 1000 }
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
local function measure(file)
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
    local status = #errors_seen > 0 and "failed" or (n == 0 and "notrun" or "ok")
    local rel = file:sub(#opts.dir + 2)
    rows[#rows + 1] = {
        file = rel,
        status = status,
        passes = n,
        total = sum(list) - baseline.total,
        own = own,
        peak = peak,
        error = errors_seen[1] or "",
    }
    print(string.format("%-7s %8.1f us %3d passes  %s", status, rows[#rows].total, n, rel))
end

local function write_out()
    local path = utils.join_path(opts.out, "cost-" .. opts.label .. ".tsv")
    local f = assert(io.open(path, "wb"))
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
end

local i = 0
local function step()
    if i > 0 then
        measure(files[i])
    end
    i = i + 1
    if i > #files then
        mp.set_property_native("glsl-shaders", {})
        write_out()
        mp.command("quit 0")
        return
    end
    errors_seen = {}
    if i > 1 and (i - 1) % opts.rebase == 0 then
        -- GPU clocks drift over a long run: measure the empty pipeline again now and then.
        mp.set_property_native("glsl-shaders", {})
        mp.add_timeout(opts.settle, function()
            take_baseline()
            errors_seen = {}
            mp.set_property_native("glsl-shaders", { files[i] })
            mp.add_timeout(opts.settle, step)
        end)
        return
    end
    mp.set_property_native("glsl-shaders", { files[i] })
    mp.add_timeout(opts.settle, step)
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
