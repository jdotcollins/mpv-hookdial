-- Acceptance tests for the pure parts of hookdial/ui_osd.lua (docs/spec.md section 5.7,
-- task 10): window() and render(). Do not weaken or delete these; add more below.
local ui = require("ui_osd")

return function(t)
    local layout = { width = 1280, height = 720, font_size = 22, max_rows = 10 }

    local function rows(n)
        local out = {}
        for i = 1, n do
            out[i] = {
                id = "1/p/row" .. i, kind = "param", shader = 1, name = "row" .. i,
                label = string.format("row%02d", i), value_text = tostring(i), fraction = (i - 1) / math.max(1, n - 1),
                changed = false, pending = false, selectable = true,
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
            { id = "1/m/1", kind = "message", shader = 1, message = "needs vo=gpu-next", status = "unsupported",
              selectable = false },
            { id = "2", kind = "shader", shader = 2, label = "broken_glsl", status = "failed",
              message = "line 12: syntax error", selectable = true },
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
end
