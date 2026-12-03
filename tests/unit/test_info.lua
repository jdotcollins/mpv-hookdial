-- Tests for hookdial/info.lua (docs/spec.md section 5.10) and the shader-info.json beside main.lua.
local info = require("info")
local reload = require("reload")
local utils = require("mp.utils")

return function(t)
    t.test("hash matches catalogue/tools/shader_info.py", function()
        -- The same three values are asserted in catalogue/tests/test_shader_info.py.
        t.eq(reload.hash("abc"), "0b885c8b6c793cb3")
        t.eq(reload.hash(""), "0000150500001eef")
        t.eq(reload.hash(string.rep("\255", 5000)), "cee742fd6cf2afef")
    end)

    t.test("key ignores CRLF line endings", function()
        t.eq(info.key("a\r\nb\r\n", reload.hash), info.key("a\nb\n", reload.hash))
        t.ok(info.key("a\nb", reload.hash) ~= info.key("a\nc", reload.hash))
    end)

    t.test("suffix shows the cost class and a short description", function()
        t.eq(info.suffix(nil), "")
        t.eq(info.suffix({}), "")
        t.eq(info.suffix({ cost = "light" }), "  ·  light")
        t.eq(info.suffix({ cost = "none" }), "  ·  no GPU cost")
        t.eq(info.suffix({ cost = "weird" }), "")
        t.eq(info.suffix({ cost = "heavy", desc = "Upscales" }), "  ·  heavy  ·  Upscales")
        local long = info.suffix({ desc = string.rep("é", 100) })
        t.eq(long, "  ·  " .. string.rep("é", info.DESC_CHARS - 1) .. "…")
    end)

    t.test("load accepts schema 1 only", function()
        t.eq(info.load(nil, utils.parse_json), nil)
        t.eq(info.load("not json", utils.parse_json), nil)
        t.eq(info.load('{"schema": 2, "shaders": {}}', utils.parse_json), nil)
        local s = info.load('{"schema": 1, "shaders": {"0b885c8b6c793cb3": {"cost": "light"}}}', utils.parse_json)
        t.eq(s["0b885c8b6c793cb3"].cost, "light")
    end)

    t.test("the shipped shader-info.json loads", function()
        local f = assert(io.open(t.root .. "/hookdial/shader-info.json", "rb"))
        local shaders = info.load(f:read("*a"), utils.parse_json)
        f:close()
        t.ok(shaders ~= nil, "shader-info.json did not load")
        local n, described = 0, 0
        for key, entry in pairs(shaders) do
            n = n + 1
            t.ok(key:match("^%x+$") and #key == 16, "bad key " .. key)
            t.ok(info.suffix(entry) ~= "", "empty entry " .. key)
            described = described + (entry.desc and 1 or 0)
        end
        t.ok(n > 100 and described > 0, "only " .. n .. " shaders, " .. described .. " described")
    end)
end
