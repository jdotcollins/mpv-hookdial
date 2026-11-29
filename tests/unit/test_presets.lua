-- Acceptance tests for hookdial/presets.lua (docs/spec.md section 5.4, task 9).
-- Do not weaken or delete these; add more tests below them if useful.
local presets = require("presets")

return function(t)
    local schema = {
        params = {
            gain = { name = "gain", type = "float", min = 0.0, max = 2.0, default = 1.0 },
            levels = { name = "levels", type = "int", min = 2, max = 64, default = 16 },
            curve = {
                name = "curve",
                type = "int",
                enum = { "LINEAR", "SOFT", "HARD" },
                min = 0,
                max = 2,
                default = 0,
            },
        },
        defines = {
            curve_height = { name = "curve_height", is_int = false, default = 1.0, min = 0, min_exclusive = true },
            taps = { name = "taps", is_int = true, default = 2, min = 1, max = 4 },
        },
    }

    local function values(params, defines)
        return { params = params or {}, defines = defines or {} }
    end

    local function sorted_skips(skipped)
        table.sort(skipped, function(a, b)
            if a.kind ~= b.kind then
                return a.kind < b.kind
            end
            return a.name < b.name
        end)
        return skipped
    end

    t.test("a new store has no presets", function()
        local s = presets.new()
        t.eq(presets.names(s, "param_float"), {})
        t.eq(presets.get(s, "param_float", "x"), nil)
    end)

    t.test("put then get returns a deep copy", function()
        local s = presets.new()
        local v = values({ gain = 0.5 }, { taps = 3 })
        presets.put(s, "sh", "dim", v)
        v.params.gain = 9
        local got = presets.get(s, "sh", "dim")
        t.eq(got, values({ gain = 0.5 }, { taps = 3 }))
        got.params.gain = 7
        t.eq(presets.get(s, "sh", "dim").params.gain, 0.5)
    end)

    t.test("put overwrites an existing preset", function()
        local s = presets.new()
        presets.put(s, "sh", "dim", values({ gain = 0.5 }))
        presets.put(s, "sh", "dim", values({ gain = 0.25 }))
        t.eq(presets.names(s, "sh"), { "dim" })
        t.eq(presets.get(s, "sh", "dim").params.gain, 0.25)
    end)

    t.test("names are sorted case-insensitively", function()
        local s = presets.new()
        for _, name in ipairs({ "gamma", "beta", "Alpha" }) do
            presets.put(s, "sh", name, values())
        end
        t.eq(presets.names(s, "sh"), { "Alpha", "beta", "gamma" })
    end)

    t.test("names are trimmed; invalid names raise", function()
        local s = presets.new()
        presets.put(s, "sh", "  dim  ", values())
        t.eq(presets.names(s, "sh"), { "dim" })
        t.raises(function()
            presets.put(s, "sh", "", values())
        end, "invalid preset name")
        t.raises(function()
            presets.put(s, "sh", "   ", values())
        end, "invalid preset name")
        t.raises(function()
            presets.put(s, "sh", string.rep("x", 65), values())
        end, "invalid preset name")
        presets.put(s, "sh", string.rep("x", 64), values())
    end)

    t.test("remove reports whether something was removed", function()
        local s = presets.new()
        presets.put(s, "sh", "dim", values())
        t.eq(presets.remove(s, "sh", "dim"), true)
        t.eq(presets.remove(s, "sh", "dim"), false)
        t.eq(presets.names(s, "sh"), {})
    end)

    t.test("shaders are independent and names are case-sensitive keys", function()
        local s = presets.new()
        presets.put(s, "a", "p", values({ gain = 1 }))
        presets.put(s, "b", "p", values({ gain = 2 }))
        presets.put(s, "a", "P", values({ gain = 3 }))
        t.eq(presets.get(s, "a", "p").params.gain, 1)
        t.eq(presets.get(s, "b", "p").params.gain, 2)
        t.eq(presets.get(s, "a", "P").params.gain, 3)
    end)

    t.test("to_table writes version 1, numbers as %.9g strings, enum names as strings", function()
        local s = presets.new()
        presets.put(s, "sh", "p", values({ gain = 0.1 + 0.2, curve = "SOFT" }, { taps = 3 }))
        local tbl = presets.to_table(s)
        t.eq(tbl.version, 1)
        t.eq(tbl.presets.sh.p.params.gain, "0.3")
        t.eq(tbl.presets.sh.p.params.curve, "SOFT")
        t.eq(tbl.presets.sh.p.defines.taps, "3")
    end)

    t.test("tiny floats survive the round trip", function()
        local s = presets.new()
        presets.put(s, "sh", "p", values({ gain = 1e-7 }))
        local back = presets.from_table(presets.to_table(s))
        t.near(presets.fit(presets.get(back, "sh", "p"), schema).params.gain, 1e-7, 1e-15)
    end)

    t.test("from_table round-trips to_table", function()
        local s = presets.new()
        presets.put(s, "sh", "p", values({ gain = 0.5, curve = "HARD" }, { taps = 2, curve_height = 0.75 }))
        presets.put(s, "other", "q", values())
        local back, warnings = presets.from_table(presets.to_table(s))
        t.eq(warnings, {})
        t.eq(
            presets.fit(presets.get(back, "sh", "p"), schema),
            values({ gain = 0.5, curve = "HARD" }, { taps = 2, curve_height = 0.75 })
        )
        t.eq(presets.get(back, "other", "q"), values())
    end)

    t.test("from_table: a non-table input is an empty store without warnings", function()
        for _, input in ipairs({ false, "x", 5 }) do
            local s, warnings = presets.from_table(input)
            t.eq(presets.names(s, "sh"), {})
            t.eq(warnings, {})
        end
        local s, warnings = presets.from_table(nil)
        t.eq(presets.names(s, "sh"), {})
        t.eq(warnings, {})
    end)

    t.test("from_table: a wrong or missing version is an empty store with one warning", function()
        local s, w = presets.from_table({ version = 2, presets = { sh = { p = values() } } })
        t.eq(presets.names(s, "sh"), {})
        t.eq(#w, 1)
        t.ok(w[1]:find("unsupported presets version 2", 1, true), w[1])
        s, w = presets.from_table({ presets = { sh = { p = values() } } })
        t.eq(presets.names(s, "sh"), {})
        t.eq(#w, 1)
        t.ok(w[1]:find("unsupported presets version nil", 1, true), w[1])
    end)

    t.test("from_table: empty tables (JSON [] or {}) are empty maps", function()
        local s, w = presets.from_table({ version = 1, presets = { sh = { p = { params = {}, defines = {} } } } })
        t.eq(w, {})
        t.eq(presets.get(s, "sh", "p"), values())
    end)

    t.test("from_table drops malformed entries with one warning each", function()
        local s, w = presets.from_table({
            version = 1,
            presets = {
                good = { p = { params = { gain = "0.5" }, defines = {} } },
                bad_shader = "x",
                s2 = { bad_preset = 5, ok = { params = {}, defines = {} } },
            },
        })
        t.eq(presets.names(s, "good"), { "p" })
        t.eq(presets.names(s, "s2"), { "ok" })
        t.eq(presets.names(s, "bad_shader"), {})
        t.eq(#w, 2)
    end)

    t.test("from_table keeps strings as written; fit converts them where the schema is numeric", function()
        local s = presets.from_table({
            version = 1,
            presets = { sh = { p = { params = { gain = "0.5", curve = "SOFT", n = 3 }, defines = { taps = "2" } } } },
        })
        local v = presets.get(s, "sh", "p")
        t.eq(v.params, { gain = "0.5", curve = "SOFT", n = 3 })
        t.eq(v.defines.taps, "2")
        local fitted, skipped = presets.fit(values({ gain = "0.5", curve = "1" }, { taps = "2" }), schema)
        t.eq(fitted, values({ gain = 0.5, curve = "SOFT" }, { taps = 2 }))
        t.eq(skipped, {})
    end)

    t.test("from_table drops a single bad value, a bad name and non-string shader keys", function()
        local s, w = presets.from_table({
            version = 1,
            presets = {
                sh = {
                    p = { params = { gain = "0.5", on = true, t = {} }, defines = {} },
                    ["   "] = { params = {}, defines = {} },
                    q = { params = "x", defines = {} },
                },
                [1] = { p = { params = {}, defines = {} } },
            },
        })
        t.eq(presets.get(s, "sh", "p"), values({ gain = "0.5" }, {}))
        t.eq(presets.names(s, "sh"), { "p" })
        t.eq(#w, 5, table.concat(w, "; "))
    end)

    t.test("fit: an ENUM name that looks like a number is matched by name first", function()
        local sc = { params = { mode = { name = "mode", type = "int", enum = { "1", "2", "3" } } }, defines = {} }
        t.eq(presets.fit(values({ mode = "2" }, {}), sc), values({ mode = "2" }, {}))
        t.eq(presets.fit(values({ mode = 2 }, {}), sc), values({ mode = "3" }, {}))
    end)

    t.test("fit: NaN and infinity are bad values", function()
        for _, x in ipairs({ "nan", "inf", "-inf", 0 / 0, math.huge }) do
            local fitted, skipped = presets.fit(values({ gain = x }, {}), schema)
            t.eq(fitted.params.gain, nil, tostring(x))
            t.eq(skipped, { { kind = "param", name = "gain", reason = "bad_value" } })
        end
    end)

    t.test("get and remove trim the name like put; put raises without a position", function()
        local s = presets.new()
        presets.put(s, "sh", " dim ", values({}, {}))
        t.ok(presets.get(s, "sh", " dim "))
        t.eq(presets.remove(s, "sh", "dim  "), true)
        local ok, err = pcall(presets.put, s, "sh", "", values({}, {}))
        t.eq({ ok, err }, { false, "invalid preset name" })
    end)

    t.test("fit clamps numbers, rounds integer types, keeps valid values", function()
        local fitted, skipped =
            presets.fit(values({ gain = 5, levels = 10.6, curve = "HARD" }, { taps = 0, curve_height = 0.5 }), schema)
        t.eq(fitted, values({ gain = 2.0, levels = 11, curve = "HARD" }, { taps = 1, curve_height = 0.5 }))
        t.eq(skipped, {})
    end)

    t.test("fit drops unknown names and bad values", function()
        local fitted, skipped =
            presets.fit(values({ gone = 1, gain = "loud", curve = "NOPE" }, { missing = 2 }), schema)
        t.eq(fitted, values())
        t.eq(sorted_skips(skipped), {
            { kind = "define", name = "missing", reason = "unknown" },
            { kind = "param", name = "curve", reason = "bad_value" },
            { kind = "param", name = "gain", reason = "bad_value" },
            { kind = "param", name = "gone", reason = "unknown" },
        })
    end)

    t.test("fit converts an in-range integer for an ENUM to its name", function()
        local fitted, skipped = presets.fit(values({ curve = 1 }), schema)
        t.eq(fitted.params.curve, "SOFT")
        t.eq(skipped, {})
        fitted, skipped = presets.fit(values({ curve = 7 }), schema)
        t.eq(fitted.params.curve, nil)
        t.eq(skipped, { { kind = "param", name = "curve", reason = "bad_value" } })
    end)

    t.test("fit: a value on an exclusive bound is bad_value", function()
        for _, v in ipairs({ 0, -1 }) do
            local fitted, skipped = presets.fit(values({}, { curve_height = v }), schema)
            t.eq(fitted.defines.curve_height, nil, tostring(v))
            t.eq(skipped, { { kind = "define", name = "curve_height", reason = "bad_value" } })
        end
    end)

    t.test("fit does not modify its input", function()
        local v = values({ gain = 5 }, { taps = 0 })
        presets.fit(v, schema)
        t.eq(v, values({ gain = 5 }, { taps = 0 }))
    end)
end
