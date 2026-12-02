-- Acceptance tests for the pure parts of hookdial/ui_osd.lua (docs/spec.md section 5.7,
-- task 10): window() and render(). Do not weaken or delete these; add more below.
local ui = require("ui_osd")

return function(t)
    local layout = { width = 1280, height = 720, font_size = 22, max_rows = 10 }

    local function rows(n)
        local out = {}
        for i = 1, n do
            out[i] = {
                id = "1/p/row" .. i,
                kind = "param",
                shader = 1,
                name = "row" .. i,
                label = string.format("row%02d", i),
                value_text = tostring(i),
                fraction = (i - 1) / math.max(1, n - 1),
                changed = false,
                pending = false,
                selectable = true,
            }
        end
        return out
    end

    local function view(r, selected)
        return { title = "hookdial", rows = r, selected = selected or 1, footer = "" }
    end

    local function with_layout(extra)
        local l = {}
        for k, v in pairs(layout) do
            l[k] = v
        end
        for k, v in pairs(extra or {}) do
            l[k] = v
        end
        return l
    end

    t.test("window shows everything when it fits", function()
        for selected = 1, 5 do
            local first, last = ui.window(5, selected, 18, nil)
            t.eq({ first, last }, { 1, 5 })
        end
    end)

    t.test("window on open puts the selection as high as the list allows", function()
        t.eq({ ui.window(30, 1, 10, nil) }, { 1, 10 })
        t.eq({ ui.window(30, 5, 10, nil) }, { 5, 14 })
        t.eq({ ui.window(30, 25, 10, nil) }, { 21, 30 })
        t.eq({ ui.window(30, 30, 10, nil) }, { 21, 30 })
    end)

    t.test("window keeps the previous position while the selection is visible", function()
        t.eq({ ui.window(30, 10, 10, 1) }, { 1, 10 })
        t.eq({ ui.window(30, 8, 10, 8) }, { 8, 17 })
        t.eq({ ui.window(30, 17, 10, 8) }, { 8, 17 })
    end)

    t.test("window scrolls by the smallest amount to show the selection", function()
        t.eq({ ui.window(30, 11, 10, 1) }, { 2, 11 })
        t.eq({ ui.window(30, 5, 10, 8) }, { 5, 14 })
        t.eq({ ui.window(30, 30, 10, 1) }, { 21, 30 })
    end)

    t.test("window clamps a stale first after the list shrinks", function()
        t.eq({ ui.window(12, 12, 10, 8) }, { 3, 12 })
    end)

    t.test("window with no rows", function()
        t.eq({ ui.window(0, 1, 10, nil) }, { 1, 0 })
    end)

    t.test("with no rows, 'no shaders loaded' sits above the key hints, not on them", function()
        local out = ui.render(view({}, 1), with_layout({}))
        local function y_of(s)
            for line in out:gmatch("[^\n]+") do
                if line:find(s, 1, true) then
                    return tonumber(line:match("\\pos%(%d+,(%d+)%)"))
                end
            end
        end
        local empty_y, hint_y = y_of("no shaders loaded"), y_of("Up/Down move")
        t.ok(empty_y and hint_y, "both lines are drawn")
        t.ok(hint_y - empty_y >= layout.font_size, string.format("empty at %s, hints at %s", empty_y, hint_y))
    end)

    t.test("render returns ASS text with the title, visible labels and values", function()
        local out = ui.render(view(rows(30), 1), with_layout({ first = 1 }))
        t.eq(type(out), "string")
        t.ok(out:find("hookdial", 1, true), "title")
        t.ok(out:find("row01", 1, true), "first visible row")
        t.ok(out:find("row10", 1, true), "last visible row")
        t.ok(not out:find("row11", 1, true), "row 11 is outside the window")
        t.ok(out:find("10", 1, true), "value text")
    end)

    t.test("render follows the window position", function()
        local out = ui.render(view(rows(30), 15), with_layout({ first = 8 }))
        t.ok(not out:find("row07", 1, true), "above the window")
        t.ok(out:find("row08", 1, true))
        t.ok(out:find("row17", 1, true))
        t.ok(not out:find("row18", 1, true), "below the window")
    end)

    t.test("render escapes ASS control characters in text", function()
        local r = rows(2)
        r[1].label = "a{\\b1}b"
        r[2].label = "line1\nline2"
        r[2].desc = "x}y"
        local out = ui.render(view(r, 1), with_layout({ first = 1 }))
        t.ok(not out:find("a{\\b1}b", 1, true), "an override block in a label must not reach libass")
        t.ok(not out:find("line1\nline2", 1, true), "a raw newline inside a label must not reach libass")
    end)

    t.test("render shows shader rows, message rows and status text", function()
        local r = {
            { id = "1", kind = "shader", shader = 1, label = "param_float", selectable = true },
            {
                id = "1/m/1",
                kind = "message",
                shader = 1,
                message = "needs vo=gpu-next",
                status = "unsupported",
                selectable = false,
            },
            {
                id = "2",
                kind = "shader",
                shader = 2,
                label = "broken_glsl",
                status = "failed",
                message = "line 12: syntax error",
                selectable = true,
            },
        }
        local out = ui.render(view(r, 1), with_layout({ first = 1 }))
        t.ok(out:find("param_float", 1, true))
        t.ok(out:find("needs vo=gpu-next", 1, true))
        t.ok(out:find("broken_glsl", 1, true))
        t.ok(out:find("syntax error", 1, true))
    end)

    t.test("render copes with unbounded values, pending and changed rows", function()
        local r = rows(3)
        r[1].fraction = nil
        r[2].pending = true
        r[3].changed = true
        local out = ui.render(view(r, 2), with_layout({ first = 1 }))
        t.ok(out:find("row01", 1, true) and out:find("row03", 1, true))
    end)

    t.test("render of an empty list still says something", function()
        local out = ui.render(view({}, 1), with_layout({ first = 1 }))
        t.ok(out:find("hookdial", 1, true))
    end)

    t.test("render is deterministic and has no side effects on the view", function()
        local v = view(rows(5), 3)
        local a = ui.render(v, with_layout({ first = 1 }))
        local b = ui.render(v, with_layout({ first = 1 }))
        t.eq(a, b)
        t.eq(v, view(rows(5), 3))
    end)

    -- Added tests -----------------------------------------------------------------------------

    t.test("window accepts a selection past either end of the list", function()
        t.eq({ ui.window(30, 0, 10, 1) }, { 1, 10 })
        t.eq({ ui.window(30, 99, 10, 1) }, { 21, 30 })
        t.eq({ ui.window(5, 99, 10, 99) }, { 1, 5 })
    end)

    t.test("window with one row", function()
        t.eq({ ui.window(1, 1, 18, nil) }, { 1, 1 })
        t.eq({ ui.window(1, 1, 18, 5) }, { 1, 1 })
    end)

    t.test("render includes the footer hints and view.footer", function()
        local v = view(rows(3), 1)
        v.footer = "watch is on"
        local out = ui.render(v, with_layout({ first = 1 }))
        t.ok(out:find("watch is on", 1, true), "view.footer")
        t.ok(out:find("Esc close", 1, true), "key hints")
    end)

    t.test("render draws a bar only for rows with a fraction", function()
        local r = rows(4)
        r[1].fraction = nil
        local with_bar = ui.render(view(r, 1), with_layout({ first = 1 }))
        local _, bars = with_bar:gsub("\\p1", "")
        t.ok(bars >= 7, "panel plus track and fill per bar row, expected >= 7 drawings, got " .. bars)
        local r2 = rows(2)
        for _, row in ipairs(r2) do
            row.fraction = nil
        end
        local no_bars = ui.render(view(r2, 1), with_layout({ first = 1 }))
        local _, drawings = no_bars:gsub("\\p1", "")
        t.eq(drawings, 2, "only the panel background and the selected-row highlight, no bars")
    end)

    -- The adapter, driven through a fake mp table (docs/spec.md section 5.7).

    local function fake_mp(dims)
        local m = { dims = dims, overlays = {}, bound = {}, unbound = {}, observer = nil }
        function m.create_osd_overlay(fmt)
            local o = { format = fmt, data = "", res_x = 0, res_y = 0, updates = 0, removed = false }
            function o:update()
                self.updates = self.updates + 1
            end
            function o:remove()
                self.removed = true
            end
            m.overlays[#m.overlays + 1] = o
            return o
        end
        function m.get_property_native(prop)
            if prop == "osd-dimensions" then
                return m.dims
            end
            return nil
        end
        function m.observe_property(name, typ, fn)
            m.observer = { name = name, type = typ, fn = fn }
        end
        function m.unobserve_property(fn)
            m.unobserved = fn
        end
        function m.add_forced_key_binding(key, name, fn, flags)
            m.bound[name] = { key = key, fn = fn, flags = flags }
        end
        function m.remove_key_binding(name)
            m.unbound[name] = true
            m.bound[name] = nil
        end
        return m
    end

    t.test("adapter opens one overlay with forced bindings and closes without any", function()
        local mp = fake_mp({ w = 1280, h = 720 })
        local actions = {}
        local adapter = ui.new({
            mp = mp,
            options = { font_size = 22, max_rows = 10 },
            on_action = function(a)
                actions[#actions + 1] = a
            end,
        })
        t.eq(adapter:is_open(), false)
        adapter:open(view(rows(5), 1))
        t.eq(adapter:is_open(), true)
        t.eq(#mp.overlays, 1)
        t.eq(mp.overlays[1].format, "ass-events")
        t.eq(mp.overlays[1].res_x, 1280)
        t.eq(mp.overlays[1].res_y, 720)
        t.ok(mp.overlays[1].updates >= 1, "open renders")
        t.ok(mp.overlays[1].data:find("row01", 1, true), "rendered the view")
        t.eq(mp.bound["hookdial-up"].key, "Up")
        t.eq(mp.bound["hookdial-up"].flags, { repeatable = true })
        t.eq(mp.bound["hookdial-down"].key, "Down")
        t.eq(mp.bound["hookdial-page-up"].flags, { repeatable = true })
        t.eq(mp.bound["hookdial-left"].flags, { repeatable = true })
        t.eq(mp.bound["hookdial-home"].flags, { repeatable = false })
        t.eq(mp.bound["hookdial-coarse-right"].key, "Shift+Right")
        t.eq(mp.bound["hookdial-fine-left"].key, "Ctrl+Left")
        t.eq(mp.bound["hookdial-close"].key, "ESC")
        local names = 0
        for _ in pairs(mp.bound) do
            names = names + 1
        end
        t.eq(names, 23)
        adapter:close()
        t.eq(adapter:is_open(), false)
        local unbound = 0
        for _ in pairs(mp.unbound) do
            unbound = unbound + 1
        end
        t.eq(unbound, 23)
        local left = 0
        for _ in pairs(mp.bound) do
            left = left + 1
        end
        t.eq(left, 0)
        t.eq(mp.overlays[1].removed, true)
        t.eq(mp.unobserved, mp.observer.fn)
    end)

    t.test("adapter sends the action tables from section 5.7", function()
        local mp = fake_mp({ w = 1280, h = 720 })
        local actions = {}
        local adapter = ui.new({
            mp = mp,
            options = { max_rows = 10 },
            on_action = function(a)
                actions[#actions + 1] = a
            end,
        })
        adapter:open(view(rows(5), 1))
        mp.bound["hookdial-up"].fn()
        mp.bound["hookdial-down"].fn()
        mp.bound["hookdial-page-up"].fn()
        mp.bound["hookdial-page-down"].fn()
        mp.bound["hookdial-home"].fn()
        mp.bound["hookdial-end"].fn()
        mp.bound["hookdial-left"].fn()
        mp.bound["hookdial-right"].fn()
        mp.bound["hookdial-coarse-left"].fn()
        mp.bound["hookdial-coarse-right"].fn()
        mp.bound["hookdial-fine-left"].fn()
        mp.bound["hookdial-fine-right"].fn()
        mp.bound["hookdial-reset"].fn()
        mp.bound["hookdial-reset-shader"].fn()
        mp.bound["hookdial-enter-value"].fn()
        mp.bound["hookdial-preset-save"].fn()
        mp.bound["hookdial-preset-load"].fn()
        mp.bound["hookdial-preset-delete"].fn()
        mp.bound["hookdial-toggle-watch"].fn()
        mp.bound["hookdial-change-shader"].fn()
        mp.bound["hookdial-add-shader"].fn()
        mp.bound["hookdial-remove-shader"].fn()
        mp.bound["hookdial-close"].fn()
        t.eq(actions, {
            { type = "move", delta = -1 },
            { type = "move", delta = 1 },
            { type = "move", delta = -10 },
            { type = "move", delta = 10 },
            { type = "move", delta = -math.huge },
            { type = "move", delta = math.huge },
            { type = "adjust", direction = -1, size = "normal" },
            { type = "adjust", direction = 1, size = "normal" },
            { type = "adjust", direction = -1, size = "coarse" },
            { type = "adjust", direction = 1, size = "coarse" },
            { type = "adjust", direction = -1, size = "fine" },
            { type = "adjust", direction = 1, size = "fine" },
            { type = "reset" },
            { type = "reset_shader" },
            { type = "enter_value" },
            { type = "preset_save" },
            { type = "preset_load" },
            { type = "preset_delete" },
            { type = "toggle_watch" },
            { type = "change_shader" },
            { type = "add_shader" },
            { type = "remove_shader" },
            { type = "close" },
        })
    end)

    t.test("adapter keeps the window across updates and re-renders on resize", function()
        local mp = fake_mp({ w = 1280, h = 720 })
        local adapter = ui.new({ mp = mp, options = { font_size = 22, max_rows = 10 }, on_action = function() end })
        adapter:open(view(rows(30), 1))
        t.ok(mp.overlays[1].data:find("row01", 1, true))
        adapter:update(view(rows(30), 15))
        local data = mp.overlays[1].data
        t.ok(not data:find("row05", 1, true), "scrolled off the top")
        t.ok(data:find("row06", 1, true) and data:find("row15", 1, true), "window 6..15")
        t.ok(not data:find("row16", 1, true))
        t.eq(mp.overlays[1].updates, 2)
        mp.dims = { w = 800, h = 600 }
        mp.observer.fn("osd-dimensions", mp.dims)
        t.eq(mp.overlays[1].res_x, 960, "laid out at 720 lines, so font_size is at 720p")
        t.eq(mp.overlays[1].res_y, 720)
        t.eq(mp.overlays[1].updates, 3)
        local before = mp.overlays[1].data
        mp.observer.fn("osd-dimensions", { w = 800, h = 600 })
        t.eq(mp.overlays[1].updates, 3, "same dimensions do not re-render")
        adapter:update(view(rows(30), 2))
        t.ok(mp.overlays[1].data ~= before, "update re-renders")
    end)

    t.test("adapter ignores update and close while closed and open is repeatable", function()
        local mp = fake_mp({ w = 1280, h = 720 })
        local adapter = ui.new({ mp = mp, options = { max_rows = 10 }, on_action = function() end })
        adapter:update(view(rows(5), 1))
        adapter:close()
        t.eq(adapter:is_open(), false)
        t.eq(#mp.overlays, 0)
        adapter:open(view(rows(5), 1))
        adapter:open(view(rows(5), 3))
        t.eq(#mp.overlays, 1, "one overlay even when open is called twice")
        local names = 0
        for _ in pairs(mp.bound) do
            names = names + 1
        end
        t.eq(names, 23, "bindings are not duplicated")
        adapter:close()
        local left = 0
        for _ in pairs(mp.bound) do
            left = left + 1
        end
        t.eq(left, 0)
    end)
    t.test("a backslash is followed by a word joiner, so a Windows path is not broken", function()
        local r = rows(1)
        r[1].label = "C:\\new"
        local out = ui.render(view(r, 1), with_layout({ first = 1 }))
        t.ok(out:find("C:\\\226\129\160new", 1, true), "escaped like mpv's escape-ass")
        t.ok(not out:find("C:\\new", 1, true))
    end)

    t.test("the selected row's description is shown once, under the list", function()
        local r = rows(3)
        r[1].desc = "first desc"
        r[2].desc = "second desc"
        local out = ui.render(view(r, 2), with_layout({ first = 1 }))
        t.ok(out:find("second desc", 1, true))
        t.ok(not out:find("first desc", 1, true))
    end)

    t.test("a shader row does not repeat the message of the message row under it", function()
        local r = {
            {
                id = "1",
                kind = "shader",
                shader = 1,
                label = "sh",
                status = "failed",
                message = "line 3: boom",
                selectable = true,
            },
            { id = "1/m/1", kind = "message", shader = 1, message = "line 3: boom", selectable = false },
        }
        local out = ui.render(view(r, 1), with_layout({ first = 1 }))
        local _, n = out:gsub("line 3: boom", "")
        t.eq(n, 1)
    end)

    t.test("fit leaves short text alone and shortens long text with an ellipsis", function()
        t.eq(ui.fit("gain", 200, 22), "gain")
        local long = string.rep("Sharpness of the luma edges ", 4)
        local s = ui.fit(long, 200, 22)
        t.ok(#s < #long)
        t.eq(s:sub(-3), "\226\128\166")
        t.ok(ui.measure(s, 22) <= 200, "the shortened text fits")
        t.ok(not s:find(" \226\128\166", 1, true), "no space before the ellipsis")
        t.eq(ui.fit(long, 5, 22), "", "nothing when not even the ellipsis fits")
    end)

    t.test("fit never splits a UTF-8 sequence", function()
        local s = ui.fit(string.rep("\195\169", 40), 100, 22) -- 40 x U+00E9
        t.ok(#s > 3)
        local body = s:sub(1, -4)
        t.eq(#body % 2, 0)
        t.eq(body, string.rep("\195\169", #body / 2))
    end)

    t.test("a long label is shortened to stop before the bar", function()
        local r = rows(2)
        r[1].label = "an extremely long parameter label that would run under the slider bar"
        local out = ui.render(view(r, 2), with_layout({ first = 1 }))
        t.ok(not out:find(r[1].label, 1, true))
        t.ok(out:find("an extremely", 1, true))
        t.ok(out:find("\226\128\166", 1, true))
    end)

    t.test("a long shader message is shortened to the panel", function()
        local r = {
            {
                id = "1",
                kind = "shader",
                shader = 1,
                label = "sh",
                status = "failed",
                message = string.rep("compile error detail ", 20),
                selectable = true,
            },
        }
        local out = ui.render(view(r, 1), with_layout({ first = 1 }))
        t.ok(out:find("compile error detail", 1, true))
        t.ok(not out:find(r[1].message, 1, true))
        t.ok(out:find("\226\128\166", 1, true))
    end)

    t.test("adapter falls back to 1280x720 when the OSD has no size yet", function()
        local mp = fake_mp({ w = 0, h = 0 })
        local adapter = ui.new({ mp = mp, options = {}, on_action = function() end })
        adapter:open(view(rows(2), 1))
        t.eq({ mp.overlays[1].res_x, mp.overlays[1].res_y }, { 1280, 720 })
        adapter:close()
    end)
end
