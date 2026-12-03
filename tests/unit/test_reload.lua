-- Tests for hookdial/reload.lua (docs/spec.md section 5.6). Uses the real mp inside mpv and
-- writes files only under tests/tmp.
local reload = require("reload")
local opts = require("opts")
local mp = require("mp")
local utils = require("mp.utils")

return function(t)
    local dir = t.root .. "/tests/tmp"

    local function write(path, text)
        local f = assert(io.open(path, "wb"))
        f:write(text)
        f:close()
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

    local function new(extra)
        local cfg = { mp = mp, utils = utils, dir = dir, session = 4242 }
        for k, v in pairs(extra or {}) do
            cfg[k] = v
        end
        return reload.new(cfg)
    end

    t.test("temp_dir has no trailing separator", function()
        local d = reload.temp_dir()
        t.ok(d ~= "" and not d:find("[/\\]$"), d)
    end)

    t.test("copy keeps every byte and the shader name mpv scopes by", function()
        local r = new()
        local text = t.fixture("shaders/param_float_crlf.glsl")
        local path = r:copy("C:/shaders/param_float_crlf.glsl", text)
        t.ok(path:find("/param_float_crlf%.hd4242x%x+$") ~= nil and #path:match("x(%x+)$") == 16, path)
        t.eq(read(path), text)
        for _, src in ipairs({
            "a/param_float.glsl",
            "a/b.c.glsl",
            "a/noext",
            "a/.hidden",
            "a/.hidden.glsl",
            "a\\win.hook",
        }) do
            local p = r:copy(src, "")
            t.eq(opts.shader_name(p), opts.shader_name(src), src)
        end
        r:cleanup()
    end)

    t.test("a copy is named by its source and text: the same values give the same file", function()
        local r = new()
        local a = r:copy("s/tint.glsl", "#define RED 1.0")
        os.remove(a)
        t.eq(r:copy("s/tint.glsl", "#define RED 1.0"), a, "same source and text: same path")
        t.eq(read(a), "#define RED 1.0", "written again, so a copy deleted from outside comes back")
        local b = r:copy("s/tint.glsl", "#define RED 0.5")
        t.ok(b ~= a, "other text: other path")
        t.eq(read(b), "#define RED 0.5")
        local c = r:copy("t/tint.glsl", "#define RED 1.0")
        t.ok(c ~= a, "same text from another source: other path")
        t.eq(r:source_of(c), "t/tint.glsl")
        r:cleanup()
    end)

    t.test("hash is 16 hex digits and stays exact past 2^31", function()
        local h = reload.hash(string.rep("\255", 5000))
        t.ok(h:match("^%x+$") and #h == 16, h)
        t.eq(reload.hash("abc"), reload.hash("abc"))
        t.ok(reload.hash("abc") ~= reload.hash("abd"))
        t.ok(reload.hash("") ~= reload.hash("\0"))
    end)

    t.test("list_shaders lists .glsl and .hook files one folder deep, sorted without case", function()
        local r = new()
        -- A new folder each run: Lua can't remove a folder on Windows, and tests/tmp is ignored.
        local base = string.format("%s/shaders_%d_%d", dir, os.time(), math.random(1e6))
        t.eq(r:list_shaders(base), {}, "a missing folder lists nothing")
        t.eq(r:ensure_dir(base .. "/Anime4K"), true)
        t.eq(r:ensure_dir(base .. "/.git"), true)
        for _, name in ipairs({
            "b.glsl",
            "A.GLSL",
            "c.hook",
            "notes.txt",
            "glsl",
            ".hidden.glsl",
            "Anime4K/Restore.glsl",
            "Anime4K/readme.md",
            ".git/x.glsl",
        }) do
            write(base .. "/" .. name, "x")
        end
        t.eq(r:list_shaders(base), { "A.GLSL", "Anime4K/Restore.glsl", "b.glsl", "c.hook" })
        t.eq(r:list_shaders(base .. "/"), r:list_shaders(base), "a trailing slash is fine")
    end)

    t.test("source_of and is_ours", function()
        local r = new()
        local p = r:copy("~~/shaders/k.glsl", "x")
        t.eq(r:source_of(p), "~~/shaders/k.glsl")
        t.eq(r:is_ours(p), true)
        t.eq(r:source_of("other.glsl"), "other.glsl")
        t.eq(r:is_ours("other.glsl"), false)
        r:cleanup()
    end)

    t.test("swap replaces one entry, records it and deletes the copy it replaces", function()
        local r = new()
        mp.set_property_native("glsl-shaders", { "a.glsl", "b.glsl" })
        local p1 = r:copy("b.glsl", "one")
        t.eq(r:swap(2, p1), true)
        t.eq(mp.get_property_native("glsl-shaders"), { "a.glsl", p1 })
        t.eq(r:caused({ "a.glsl", p1 }), true)
        t.eq(r:caused({ "a.glsl", "b.glsl" }), false)
        local p2 = r:copy("b.glsl", "two")
        r:swap(2, p2, p1)
        t.eq(read(p1), nil, "replaced copy deleted")
        t.eq(r:is_ours(p1), false)
        t.eq(read(p2), "two")
        mp.set_property_native("glsl-shaders", {})
        r:cleanup()
    end)

    t.test("prune deletes copies that are not in the list, and keeps the rest", function()
        local r = new()
        mp.set_property_native("glsl-shaders", { "a.glsl", "b.glsl" })
        local kept = r:copy("b.glsl", "kept")
        r:swap(2, kept)
        local orphan = r:copy("a.glsl", "never swapped in")
        local dropped = r:copy("a.glsl", "dropped")
        r:swap(1, dropped)
        -- an outside change takes the copy out again
        mp.set_property_native("glsl-shaders", { "a.glsl", kept })
        t.eq(r:prune(), 2)
        t.eq(read(orphan), nil)
        t.eq(read(dropped), nil)
        t.eq(r:is_ours(dropped), false)
        t.eq(read(kept), "kept")
        t.eq(r:is_ours(kept), true)
        t.eq(r:prune(), 0)
        mp.set_property_native("glsl-shaders", {})
        r:cleanup()
    end)

    t.test("is_absolute", function()
        for _, p in ipairs({ "/home/x", "C:\\x", "c:/x", "\\\\server\\share" }) do
            t.eq(reload.is_absolute(p), true, p)
        end
        for _, p in ipairs({ "script-opts/x.json", "x", "C:x", "" }) do
            t.eq(reload.is_absolute(p), false, p)
        end
    end)

    t.test("ensure_dir creates missing folders with their parents, and accepts existing ones", function()
        local r = new()
        -- A new name each run: Lua can't remove a folder on Windows, and tests/tmp is ignored.
        local base = string.format("%s/ensure_%d_%d", dir, os.time(), math.random(1e6))
        local nested = base .. "/with space/script-opts"
        t.eq(utils.file_info(nested), nil)
        t.eq(r:ensure_dir(nested), true)
        t.eq(utils.file_info(nested).is_dir, true)
        write(nested .. "/x.json", "{}")
        t.eq(read(nested .. "/x.json"), "{}")
        t.eq(r:ensure_dir(nested), true, "an existing folder is fine")
        local ok, err = r:ensure_dir(nested .. "/x.json")
        t.eq(ok, false, "a file is not a folder")
        t.ok(err and err:find("is a file", 1, true), err)
        os.remove(nested .. "/x.json")
    end)

    t.test("swap follows old when the list moved, and fails when old is gone", function()
        local r = new()
        mp.set_property_native("glsl-shaders", { "new.glsl", "a.glsl", "b.glsl" })
        local p = r:copy("b.glsl", "x")
        t.eq(r:swap(2, p, "b.glsl"), true)
        t.eq(mp.get_property_native("glsl-shaders"), { "new.glsl", "a.glsl", p })
        t.eq(r:swap(1, p, "gone.glsl"), false)
        t.eq(r:swap(9, p), false)
        mp.set_property_native("glsl-shaders", {})
        r:cleanup()
    end)

    t.test("poll waits for one stable poll, then reports changed text once", function()
        local r = new()
        local src = dir .. "/watched.glsl"
        write(src, "v1")
        local calls = {}
        r:watch({ { source = src, text = "v1" } }, function(i, text)
            calls[#calls + 1] = { i, text }
        end)
        t.eq(r:is_watching(), true)
        r:poll()
        t.eq(calls, {}, "nothing changed")
        write(src, "v2 longer")
        r:poll()
        t.eq(calls, {}, "first poll after a change only notes it")
        r:poll()
        t.eq(calls, { { 1, "v2 longer" } })
        r:poll()
        t.eq(#calls, 1, "reported once")
        os.remove(src)
        r:poll()
        t.eq(#calls, 1, "a missing file is skipped")
        write(src, "v2 longer")
        r:poll()
        r:poll()
        t.eq(#calls, 1, "same text as last loaded is not reported")
        r:unwatch()
        t.eq(r:is_watching(), false)
        os.remove(src)
    end)

    t.test("poll never reports an empty file (an editor mid-save)", function()
        local r = new()
        local src = dir .. "/emptied.glsl"
        write(src, "v1")
        local calls = {}
        r:watch({ { source = src, text = "v1" } }, function(i, text)
            calls[#calls + 1] = { i, text }
        end)
        write(src, "") -- truncated, and still empty a poll later
        r:poll()
        r:poll()
        t.eq(calls, {}, "an empty file is not loaded")
        write(src, "v2 now")
        r:poll()
        r:poll()
        t.eq(calls, { { 1, "v2 now" } }, "the write that follows is")
        r:unwatch()
        os.remove(src)
    end)

    t.test("on_change may unwatch during a poll", function()
        local r = new()
        local a, b = dir .. "/wa.glsl", dir .. "/wb.glsl"
        write(a, "a")
        write(b, "b")
        local n = 0
        r:watch({ { source = a, text = "a" }, { source = b, text = "b" } }, function()
            n = n + 1
            r:unwatch()
        end)
        write(a, "a2!")
        write(b, "b2!")
        r:poll()
        r:poll()
        t.eq(n, 1)
        os.remove(a)
        os.remove(b)
    end)

    t.test("loaded updates the text a poll compares with", function()
        local r = new()
        local src = dir .. "/loaded.glsl"
        write(src, "v1")
        local n = 0
        r:watch({ { source = src, text = "v1" } }, function()
            n = n + 1
        end)
        write(src, "v2!")
        r:loaded(1, "v2!")
        r:poll()
        r:poll()
        t.eq(n, 0)
        r:unwatch()
        os.remove(src)
    end)

    t.test("cleanup removes this session's copies and stale ones, nothing else", function()
        local r = new({
            now = function()
                return os.time() + 2 * 24 * 3600
            end,
        })
        local mine = r:copy("s.glsl", "x")
        write(dir .. "/old.hd99x3", "x") -- another session, stale by the fake clock (old naming)
        write(dir .. "/older.hd99x0123456789abcdef", "x") -- the same, content-named
        write(dir .. "/keep.glsl", "x")
        write(dir .. "/keep.hd99", "x")
        r:cleanup()
        t.eq(read(mine), nil)
        t.eq(read(dir .. "/old.hd99x3"), nil)
        t.eq(read(dir .. "/older.hd99x0123456789abcdef"), nil)
        t.eq(read(dir .. "/keep.glsl"), "x")
        t.eq(read(dir .. "/keep.hd99"), "x")
        os.remove(dir .. "/keep.glsl")
        os.remove(dir .. "/keep.hd99")
        local fresh = new()
        write(dir .. "/young.hd99x1", "x")
        fresh:cleanup()
        t.eq(read(dir .. "/young.hd99x1"), "x", "another live session's fresh copy is kept")
        os.remove(dir .. "/young.hd99x1")
    end)

    t.test("caused consumes a match and older lists, so a recreated list counts as outside", function()
        local r = new()
        mp.set_property_native("glsl-shaders", { "a.glsl", "b.glsl" })
        local p1 = r:copy("b.glsl", "one")
        r:swap(2, p1)
        local p2 = r:copy("a.glsl", "two")
        r:swap(1, p2)
        t.eq(r:caused({ p2, p1 }), true)
        t.eq(r:caused({ "a.glsl", p1 }), false, "older than the match: consumed")
        t.eq(r:caused({ p2, p1 }), false, "consumed")
        mp.set_property_native("glsl-shaders", {})
        r:cleanup()
    end)
end
