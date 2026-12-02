-- Real-world check: runs hookdial's parser, model and error collector over a folder of
-- third-party shaders and compares each prediction with what a real mpv does. Needs a GPU
-- and opens a small window; a local tool, not part of CI.
--
--   mpv --no-config --vo=gpu-next --geometry=160x120 --keep-open=yes --osd-level=0 \
--       --msg-level=all=warn,census=info --script=tests/tools/census.lua \
--       --script-opts=census-dir=C:/path/to/shader/packs "av://lavfi:color=c=0x808080:s=160x120:d=3600"
--
-- Prescalers and upscalers only run when the video is enlarged, so at 1x they show as
-- "notrun". To check them, enlarge the video 4x and scale chroma too:
--   --hidpi-window-scale=no --geometry=640x480 ... "av://lavfi:color=c=0x808080:s=160x120:d=3600,format=yuv420p"
--
-- For every *.glsl / *.hook file under census-dir (recursively):
--   * params.parse, model:load and model:rows must not raise;
--   * hookdial predicts "loads" when the parse has no errors (on vo=gpu also: no CONSTANT,
--     DYNAMIC or uint, and trailing_text is fine); mpv's own verdict is "no error-level vo
--     message within settle seconds". A shader none of whose passes ran (its hooks or WHEN
--     conditions don't apply to this small, unscaled video) was only parsed, not compiled or
--     run, so mpv's column says "notrun" instead of "true": it loaded, but nothing more is
--     known. A pass "ran" when vo-passes lists a pass the no-shader baseline does not have;
--     a shader whose only pass has the same name as a built-in one also shows as "notrun".
--     mpv compiles a shader while rendering the next frame, which can take many seconds for
--     large ones, so the passes are read only once a frame has been rendered after `settle`
--     (vo-passes changed between two looks); a shader that blocks rendering for `max_wait`
--     seconds gets "noframe". The baseline is taken once, at the start: don't resize the
--     window during a run, or mpv's own passes change and "notrun" is under-reported;
--   * every compile error mpv logs must map back to the shader (errors.lua).
-- Prints one line per mismatch and a summary, and writes census-<vo>.tsv to census-out
-- (default: the current folder). Exits 0 when nothing disagreed, 1 otherwise.

local mp = require("mp")
local utils = require("mp.utils")
local options = require("mp.options")

local opts = { dir = "", out = ".", settle = 0.8, max_wait = 90 }
options.read_options(opts, "census")

local source = debug.getinfo(1, "S").source:gsub("^@", "")
local root = utils.join_path(utils.getcwd(), source):gsub("\\", "/"):gsub("/tests/tools/census%.lua$", "")
package.path = root .. "/hookdial/?.lua;" .. package.path
local params = require("params")
local model = require("model")
local errors = require("errors")
local opts_mod = require("opts")

local function read(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local s = f:read("*a")
    f:close()
    return s
end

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

local vo, index, buffer, capturing = nil, 0, {}, false
local rows, problems = {}, 0
local totals = {
    files = 0,
    with_params = 0,
    params = 0,
    with_defines = 0,
    defines = 0,
    mismatch = 0,
    crash = 0,
    unmapped = 0,
    runtime = 0,
    notrun = 0,
}

-- The descriptions of the fresh passes mpv rendered for the last frame, with their counts.
local function pass_counts()
    local counts = {}
    for _, e in ipairs((mp.get_property_native("vo-passes") or {}).fresh or {}) do
        counts[e.desc or ""] = (counts[e.desc or ""] or 0) + 1
    end
    return counts
end

-- Changes whenever mpv renders a frame: every fresh pass's last GPU time.
local function frame_signature()
    local parts = {}
    for _, e in ipairs((mp.get_property_native("vo-passes") or {}).fresh or {}) do
        parts[#parts + 1] = (e.desc or "") .. "=" .. tostring(e.last) .. "/" .. tostring(e.count)
    end
    return table.concat(parts, ";")
end

-- Calls done(true) once a frame has been rendered since the call, or done(false) after
-- max_wait seconds without one.
local function after_next_frame(done)
    local first, waited = frame_signature(), 0
    local function look()
        if frame_signature() ~= first then
            done(true)
        elseif waited >= opts.max_wait then
            done(false)
        else
            waited = waited + 0.1
            mp.add_timeout(0.1, look)
        end
    end
    mp.add_timeout(0.1, look)
end

-- Whether the last frame had a pass the no-shader baseline does not.
local baseline = {}
local function own_pass_ran()
    for desc, n in pairs(pass_counts()) do
        if n > (baseline[desc] or 0) then
            return true
        end
    end
    return false
end

mp.enable_messages("warn")
mp.register_event("log-message", function(e)
    if capturing and e.prefix:find("^vo/") then
        buffer[#buffer + 1] = { prefix = e.prefix, level = e.level, text = e.text }
    end
end)

local function problem(path, what)
    problems = problems + 1
    mp.msg.info(string.format("MISMATCH %s: %s", path:sub(#opts.dir + 2), what))
end

-- Everything hookdial does with the text, without mpv: the parse, whether it predicts a
-- load, and the number of sliders. pcall'd: a Lua error here is a bug.
local function predict(path, text)
    return pcall(function()
        local p = params.parse(text)
        local m = model.new({ defines = "auto", vo = vo })
        m:load({ { path = path, source = path, text = text } }, {})
        local sliders = 0
        for _, r in ipairs(m:rows()) do
            if r.kind == "param" or r.kind == "define" then
                sliders = sliders + 1
            end
        end
        local fatal = false
        for _, e in ipairs(p.errors) do
            if not (vo == "gpu" and e.kind == "trailing_text") then
                fatal = true
            end
        end
        if vo == "gpu" and p.requires_gpu_next then
            fatal = true
        end
        return p, not fatal, sliders
    end)
end

local function finish()
    local f = io.open(opts.out .. "/census-" .. vo .. ".tsv", "wb")
    f:write("file\tparams\tdefines\tsliders\tpredicted\tmpv\tcompile_errors\tmapped\n")
    for _, r in ipairs(rows) do
        f:write(table.concat(r, "\t"), "\n")
    end
    f:close()
    mp.msg.info(
        string.format(
            "%s: %d files, %d with //!PARAM (%d params), %d with tunable #defines (%d), "
                .. "%d parse mismatches, %d Lua errors, %d unmapped compile errors, "
                .. "%d parsed but failed to compile or run, %d loaded but never ran",
            vo,
            totals.files,
            totals.with_params,
            totals.params,
            totals.with_defines,
            totals.defines,
            totals.mismatch,
            totals.crash,
            totals.unmapped,
            totals.runtime,
            totals.notrun
        )
    )
    mp.commandv("quit", problems > 0 and "1" or "0")
end

local step
step = function()
    index = index + 1
    local path = files[index]
    if not path then
        finish()
        return
    end
    totals.files = totals.files + 1
    if index % 25 == 0 then
        mp.msg.info(string.format("%s: %d of %d", vo, index, #files))
    end
    local text = read(path) or ""
    local ok, p, predicted, sliders = predict(path, text)
    if not ok then
        totals.crash = totals.crash + 1
        problem(path, "Lua error: " .. tostring(p))
        p, predicted, sliders = { params = {}, defines = {}, errors = {} }, nil, 0
    end
    if #p.params > 0 then
        totals.with_params, totals.params = totals.with_params + 1, totals.params + #p.params
    end
    if #p.defines > 0 then
        totals.with_defines, totals.defines = totals.with_defines + 1, totals.defines + #p.defines
    end

    buffer, capturing = {}, true
    mp.set_property_native("glsl-shaders", { path })
    mp.add_timeout(opts.settle, function()
        after_next_frame(function(rendered)
            capturing = false
            local ran = rendered and own_pass_ran()
            mp.set_property_native("glsl-shaders", {})
            local errs, compile, first = 0, 0, nil
            for _, msg in ipairs(buffer) do
                if msg.level == "error" or msg.level == "fatal" then
                    errs = errs + 1
                    first = first or msg.text:gsub("%s+$", "")
                    if msg.text:find("^input:%d+: error") or msg.text:find("^0[:(]%d+") then
                        compile = compile + 1
                    end
                end
            end
            -- Only a parse-stage rejection counts against hookdial's prediction; a shader that
            -- parses but fails to compile or run is mpv's (or the shader's) business, recorded in
            -- the "mpv" column as "runtime-error".
            local parse_failed = false
            for _, msg in ipairs(buffer) do
                local t = msg.text
                if
                    (msg.level == "error" or msg.level == "fatal")
                    and (
                        t:find("Failed to parse user shader", 1, true)
                        or t:find("^Error while parsing")
                        or t:find("^Unrecognized")
                        or t:find("^Missing")
                        or t:find("^Expected PARAM header")
                        or t:find("^ENUM parameter")
                        or t:find("too many parameters", 1, true)
                    )
                then
                    parse_failed = true
                end
            end
            local loads = not parse_failed
            if loads and errs > 0 then
                totals.runtime = totals.runtime + 1
            elseif loads and rendered and not ran then
                totals.notrun = totals.notrun + 1
            end
            if predicted ~= nil and predicted ~= loads then
                totals.mismatch = totals.mismatch + 1
                local kinds = {}
                for _, e in ipairs(p.errors) do
                    kinds[#kinds + 1] = e.kind .. "@" .. tostring(e.line)
                end
                problem(
                    path,
                    string.format(
                        "hookdial predicts loads=%s, mpv says %s (parse errors: %s; mpv: %s)",
                        tostring(predicted),
                        tostring(loads),
                        table.concat(kinds, ","),
                        tostring(first)
                    )
                )
            end
            local mapped = "-"
            if compile > 0 then
                local c = errors.new({ { name = opts_mod.shader_name(path), source = path, text = text, parse = p } })
                local events = {}
                for _, msg in ipairs(buffer) do
                    for _, e in ipairs(c:feed(msg)) do
                        events[#events + 1] = e
                    end
                end
                for _, e in ipairs(c:flush()) do
                    events[#events + 1] = e
                end
                mapped = "no"
                for _, e in ipairs(events) do
                    if e.kind == "compile" and e.source == path then
                        mapped = "line " .. tostring(e.line)
                    end
                end
                if mapped == "no" then
                    totals.unmapped = totals.unmapped + 1
                    problem(path, "compile error not mapped to the shader")
                end
            end
            rows[#rows + 1] = {
                path:sub(#opts.dir + 2),
                #p.params,
                #p.defines,
                sliders,
                tostring(predicted),
                (loads and errs > 0) and "runtime-error"
                    or not loads and "false"
                    or not rendered and "noframe"
                    or (loads and not ran) and "notrun"
                    or tostring(loads),
                compile,
                mapped,
            }
            mp.add_timeout(0.2, step)
        end)
    end)
end

mp.observe_property("vo-configured", "bool", function(_, configured)
    if configured and vo == nil then
        vo = mp.get_property("current-vo")
        opts.dir = opts.dir:gsub("\\", "/"):gsub("/$", "")
        walk(opts.dir)
        table.sort(files)
        mp.msg.info(string.format("%s: %d shader files under %s", vo, #files, opts.dir))
        mp.add_timeout(opts.settle, function()
            baseline = pass_counts()
            step()
        end)
    end
end)
