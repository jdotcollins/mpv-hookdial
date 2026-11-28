# hookdial v0.1 specification

Status: draft for review, 2026-11-28. This document fixes the behaviour of v0.1 and the
interface of every module, so modules can be built and reviewed independently. Where a rule
here and an implementation disagree, the implementation is wrong, or this document gets a
reviewed change first.

`tests/fixtures/expected.lua` is part of this spec: it holds the exact `params.parse()`
output for every fixture shader and whether each one loads on `vo=gpu` and `vo=gpu-next`.

## 1. What v0.1 does

hookdial is an mpv user script. For every shader in `glsl-shaders` it shows an on-screen
list of sliders, one per tunable value, and applies changes live. It also reloads a shader
when its file changes on disk.

- `//!PARAM` values (float, int, uint, DEFINE, ENUM; DYNAMIC and CONSTANT qualifiers) are
  written to `glsl-shader-opts`, scoped `<shader name>/<param>`. No file is touched.
- Shaders without `//!PARAM` get sliders for their numeric `#define` lines. A change writes a
  modified copy of the shader and swaps the copy into `glsl-shaders`. The original file is
  never written.
- Hot reload: when switched on, edited shader files are copied and swapped in the same way.
- Presets: save and load the values of one shader by name.
- Errors: when a shader fails to parse or compile, the menu shows the shader name, the line in
  the user's file and the first line of the message.
- Keyboard only. No mouse, no uosc, no A/B toggle, no config export (all v0.2).

## 2. mpv behaviour this design relies on

All verified on mpv v0.42.0-38 + libplacebo 7.391, both renderers, by live probe and by
reading mpv at commit 50cc5c9d. Re-checked before every release by the integration suite.

| Fact | Evidence |
|---|---|
| `glsl-shader-opts` applies on the next frame, no reload, on both renderers. | Probe T2, T3 |
| Scoping `name/param=value`: name is the file's basename with only the last extension removed (`mp_strip_ext`). Case-sensitive. | `update_user_shader_opts` (gpu/video.c), `update_hook_opts` (gpu_next/video.c), `split_ext` (misc/path_utils.c) |
| Entries apply in list order and the last matching entry wins; scoped and unscoped entries are treated alike. | Same functions: one loop over all entries, each overwriting |
| An ENUM value may be given by name or by index. Out-of-range values are rejected with an error, not clamped. | `resolve_shader_enum_name`, `parse_shader_param_value`; gpu-next matches `hp->names` |
| mpv caches shader text by path string until the renderer is destroyed. Same path = old text, even after remove + re-add. | Probe T5, T6; `load_cached_file`, `load_hook` |
| A new path string is re-read. A copy with the same basename and a different last extension (`name.hd4242x9`) is re-read and still matches `name/param`. | Probe T7–T11 |
| Both parsers start a new block at every `//!` in the file, also mid-line inside a `//` comment. | `broken_inline_directive` fixture fails on both |
| vo=gpu accepts only `float`, `int`, `DEFINE` and `ENUM`; `CONSTANT`, `DYNAMIC` and `uint` make the whole shader fail. | `parse_param` in gpu/user_shaders.c; `param_constant`, `param_dynamic`, `param_uint` fixtures |
| Names mpv fills in itself: PTS, chroma_offset_x, chroma_offset_y, min_luma, max_luma, max_cll, max_fall, scene_max_r, scene_max_g, scene_max_b, scene_avg, max_pq_y, avg_pq_y. | `gpu_get_auto_param` (gpu/utils.c) |
| Compile errors arrive at level `error` as `input:N: error: ...`, followed by a dump of the generated source as `[ N] text` lines that includes the user's code verbatim. Parse errors on gpu-next arrive as a message, then `Failed to parse user shader:` and a dump of the user's file; on vo=gpu as one line with no file name. | `tests/fixtures/logs/*.jsonl` |

## 3. Package layout

```
hookdial/            the script folder users copy to ~~/scripts/ (mpv loads main.lua)
  main.lua           wiring: options, bindings, observers, timers; the only controller
  params.lua         pure: parse shader text; rewrite #define values
  opts.lua           pure: shader names, glsl-shader-opts keys and strings
  model.lua          pure: shaders, values, stepping, rows for the UI
  presets.lua        pure: preset store and fitting presets to a shader
  errors.lua         pure: turn mpv log messages into error events
  reload.lua         mpv: shader copies, glsl-shaders swaps, file polling
  ui_osd.lua         mpv: the built-in ASS overlay (its render function is pure)
tests/
  runner.lua         unit test runner, runs inside mpv (vo=null)
  unit/test_*.lua    unit tests, one file per module
  fixtures/          shaders, expected.lua, captured logs
  tools/             fixture_check.lua (real renderer, local only)
docs/spec.md         this file
```

"Pure" means the module never touches `mp`, `mp.utils`, `io` or `os`, and keeps no global
state. It takes strings and tables and returns strings and tables. Every pure module must be
fully testable under `tests/runner.lua` with `vo=null`.

The script name is `hookdial` (from the folder name). So the options file is
`script-opts/hookdial.conf`, bindings are `script-binding hookdial/<name>`, and messages go
to `script-message-to hookdial <name>`.

## 4. Data flow

```
glsl-shaders ──read files──> params.parse ──> model ──rows──> ui_osd ──actions──> main
                                                ^                                   │
glsl-shader-opts (user's) ──opts.parse_list─────┘                                   │
                                                                                    v
             model change ──> opts.build ──> set glsl-shader-opts      (//!PARAM values)
                         └──> params.rewrite_defines ──> reload.copy + reload.swap   (#defines)
file edited ──reload poll──> reload.copy + reload.swap ──> model:reload_shader
mpv log ──errors:feed──> event ──> model:set_status ──> rows
```

`main.lua` is the only module that calls side-effecting functions of other modules. Modules
do not require each other, except that `model` may require `params` and `opts`.

## 5. Module interfaces

Types used below:

- `Param`: one entry of `parse().params`, shape as in `expected.lua`.
- `Define`: one entry of `parse().defines`.
- `Entry`: `{ key = "name/param", value = "0.5" }`, one item of `glsl-shader-opts`.
- `Values`: `{ params = { [name] = number|string }, defines = { [name] = number } }`. ENUM
  params are stored by name (string); everything else as a number.

### 5.1 params (pure) — task 8, Claude

```lua
params.AUTO_NAMES                       -- set: { PTS = true, chroma_offset_x = true, ... }
params.parse(text) -> Result            -- never raises; problems go into Result.errors
params.rewrite_defines(text, values) -> text
params.format_number(value, is_int) -> string
```

`parse` rules:

1. Strip a leading UTF-8 BOM. Lines end at `\n`; a trailing `\r` is removed from each line.
   Line numbers are 1-based in the original file.
2. Like mpv, a `//!` anywhere on a line starts a directive; the rest of that line is the
   directive. Text before it on the line belongs to the previous block.
3. A PARAM block starts at `//!PARAM <name>` (name = the rest of the line, trimmed) and
   takes the directives that follow: `DESC <text>`, `TYPE <type>`, `MINIMUM <n>`,
   `MAXIMUM <n>`. Any other directive inside the block is error `unknown_directive`.
   Blank lines are skipped. The first other line is the default value. For an ENUM, every
   following non-blank line up to the next directive is an enum name.
4. `TYPE` grammar: `[ENUM] (DEFINE | [DYNAMIC | CONSTANT] (float | int | uint))`. Result
   `type` is `"float"`, `"int"`, `"uint"` or `"define"`; `qualifier` is `"dynamic"`,
   `"constant"` or nil. ENUM requires `int` or `DEFINE` (error `enum_type`) and at least one
   name (error `empty_enum`). An unknown type is `bad_type`; no TYPE before the value is
   `missing_type`.
5. Values: float parses as a decimal number; int, uint and define must be integers (`1.5` is
   `bad_value`, as in mpv). Bounds must parse (`bad_bound`). A default outside its bounds is
   `bad_value`. uint has an implicit minimum of 0. ENUM: `default = 0`, `min = 0`,
   `max = #enum - 1`; MINIMUM and MAXIMUM are ignored.
6. A second PARAM with an existing name is `duplicate` and is dropped.
7. Names in `AUTO_NAMES` go to `auto` (declaration order), not `params`.
8. On an error the param is dropped and parsing continues with the next block, so all
   errors are reported. Each error is `{ kind, line, message }`; `line` is the line of the
   offending directive or value (for `missing_type`, the `//!PARAM` line).
9. `requires_gpu_next` is true if any param has a qualifier or type `uint`.

`#define` rules (collected for every shader; the model decides whether to show them):

1. A line matching `^%s*#%s*define%s+NAME` where NAME is `[A-Za-z_][A-Za-z0-9_]*`.
2. NAME directly followed by `(` → skipped, reason `macro`.
3. The rest of the line is split at the first `//`: the text after it, trimmed, is `desc`
   (nil if empty); the text before it, trimmed, is the value.
4. The value must match `^[+-]?(%d+%.?%d*|%.%d+)([eE][+-]?%d+)?$`, otherwise reason
   `expression`. `is_int` is true when there is no `.` and no exponent.
5. NAME in this list (case-insensitive) → reason `constant`: PI, M_PI, TAU, TWO_PI,
   HALF_PI, E, EPS, EPSILON, FLT_EPSILON, FLT_MAX, FLT_MIN, INF, INFINITY, NAN.
6. The same NAME on several lines with the same numeric value → one Define with all line
   numbers in `lines`. Different values, or a number on one line and an expression on
   another → reason `conflict` (reported once, at the first line).
7. Bounds from `desc`: `[lo, hi]` gives min and max; `[>lo]` gives min with
   `min_exclusive = true`; `[>=lo]` gives min; `[<hi]` and `[<=hi]` give max. Anything else:
   no bounds.
8. `skipped_defines` entries are `{ name, reason, line }`, in file order.

`rewrite_defines(text, values)`: for each name in `values` that `parse(text)` lists as a
Define, replace the value on every line in `lines`, keeping everything else on the line
(spacing, comment) and the file's line endings. Unknown names are ignored.

`format_number(v, is_int)`: int → `string.format("%d", v)` after rounding. Float → `%.6g`;
if the result contains neither `.` nor `e`, append `.0` (GLSL needs a float literal; `1`
would be an int and can fail to compile).

### 5.2 opts (pure) — task 8, Claude

```lua
opts.shader_name(path) -> string            -- basename, last extension removed, mpv's rule
opts.key(shader_name, param_name) -> string -- "name/param"
opts.format_value(param, value) -> string   -- ENUM: the name; int/uint/define: "%d"; float: "%.6g"
opts.parse_list(str) -> { Entry }           -- from mp.get_property("glsl-shader-opts")
opts.build(baseline, ours) -> string        -- for mp.set_property("glsl-shader-opts", ...)
opts.effective(baseline, shader_name, param_name) -> string|nil
```

- `shader_name`: leading dots of the basename are skipped before looking for the last dot;
  a name with no extension is returned unchanged. Both `/` and `\` separate directories.
- `build` returns the baseline entries in their original order followed by `ours`, joined as
  `k=v,k=v`. Because mpv's last match wins, our scoped values override the user's own
  entries while the menu has changed them, and resetting a value (removing it from `ours`)
  brings the user's value back.
- `effective` returns the value mpv would use from the baseline alone: the last entry whose
  key is `name/param` or bare `param`.
- The string form is used, not the native map, because a Lua table would lose the order.

The baseline is the user's own `glsl-shader-opts`. `main` reads it at startup. When the
property changes and the new string is not the one hookdial last wrote, the new baseline is
the new list minus every entry whose key hookdial currently owns.

### 5.3 model (pure) — task 8, Claude

```lua
local m = model.new(config)        -- config: { defines = "auto"|"always"|"never", vo = "gpu"|"gpu-next" }
m:load(shaders, baseline)          -- shaders: { { path, source, text } }, baseline: { Entry }
m:reload_shader(i, text)           -- after hot reload; keeps values whose name and type still exist
m:rows() -> { Row }
m:step(row, direction, size) -> Change|nil    -- direction -1|1; size "fine"|"normal"|"coarse"
m:set(row, value) -> Change|nil               -- typed value (number, or enum name)
m:reset(row) -> Change|nil                    -- a param row resets one value, a shader row all of them
m:values(i) -> Values                         -- current values of shader i (for presets)
m:apply(i, values) -> Change|nil              -- values already fitted by presets.fit
m:schema(i) -> { params = { [name] = Param }, defines = { [name] = Define } }
m:opts_entries() -> { Entry }                 -- every //!PARAM value that differs from its default
m:define_values(i) -> { [name] = number }|nil -- nil when shader i has no changed #define
m:set_status(i, status, message)              -- status nil | "failed" | "reloading"
model.next_selectable(rows, from, delta) -> index
```

`path` is the string in `glsl-shaders` (it may be a hookdial copy), `source` is the real file
(see `reload.source_of`), `text` is its content or nil when it can't be read.

`Change = { opts = bool, rewrite = shader index|nil, recompile = bool }`. `opts` means
`glsl-shader-opts` must be rebuilt; `rewrite` means that shader needs a new copy made with
`params.rewrite_defines`; `recompile` means the change makes mpv recompile (CONSTANT and
DEFINE params, all #defines), so `main` debounces it by `recompile_delay`.

`Row`, the contract every UI adapter renders:

```lua
{
  kind = "shader" | "param" | "define" | "message",
  shader = 1,                 -- index into the loaded shader list
  label = "gain",             -- shader rows: the shader name
  value_text = "1.00",        -- nil for shader and message rows
  fraction = 0.5,             -- 0..1 position for a bar; nil when unbounded or not a value
  desc = "Output gain",       -- may be nil
  changed = false,            -- value differs from the default
  pending = false,            -- a debounced change is waiting to be applied
  status = nil,               -- nil | "failed" | "unsupported" | "reloading" | "ambiguous"
  message = nil,              -- text for status and message rows
  selectable = true,
}
```

Rows come in shader order: a shader row, then its param rows (declaration order), then its
define rows. Defines are shown when `config.defines` is `"always"`, or `"auto"` and the
shader has no params. A shader with parse errors, or one that needs gpu-next while `vo` is
`gpu` (status `"unsupported"`), shows a message row instead of value rows. Two loaded
shaders with the same name get status `"ambiguous"` (their sliders would change both). A
shader whose `text` is nil shows a message row "cannot read <source>".

The "default" of a param, for `changed` and `reset`, is `opts.effective(baseline, ...)` when
the user's own `glsl-shader-opts` sets it, else the shader's declared default.

Stepping:

- Float with both bounds: normal step (max − min) / 100; fine = normal / 10; coarse = normal × 10.
- Float with one or no bound: base = 10^(floor(log10(|default|)) − 1), or 0.01 when the
  default is 0; normal = base, fine = base / 10, coarse = base × 10.
- int, uint, define, int #define: normal and fine 1; coarse max(1, round((max − min) / 10))
  with both bounds, else 10.
- ENUM: one name per step, any size.
- After a step, round to the fine step's decimal places (avoids 0.30000000000000004), then
  clamp to the bounds. With `min_exclusive`, the lowest value is min + fine step.
- `value_text`: floats with as many decimals as the fine step (at most 6), ints as integers,
  ENUMs as their name. `fraction` is (value − min) / (max − min), or ENUM index / (#enum − 1).

### 5.4 presets (pure) — task 9, Mistral agent

```lua
presets.new() -> Store
presets.from_table(tbl) -> Store, { warning }    -- from utils.parse_json output; never raises
presets.to_table(store) -> tbl                   -- ready for utils.format_json
presets.names(store, shader_name) -> { name }    -- sorted, case-insensitive
presets.get(store, shader_name, name) -> Values|nil   -- a deep copy
presets.put(store, shader_name, name, values)    -- raises on an invalid name
presets.remove(store, shader_name, name) -> bool
presets.fit(values, schema) -> Values, { skipped }
```

File (read and written by `main` at `~~/script-opts/hookdial-presets.json`):

```json
{ "version": 1,
  "presets": { "param_float": { "dim": { "params": { "gain": 0.6 }, "defines": {} } } } }
```

- Keyed by shader name, so presets follow a shader that moves folders.
- Preset names are trimmed, 1–64 characters, any text. `put` raises `"invalid preset name"`.
- `from_table`: a missing or non-table input gives an empty store; another `version` gives
  an empty store and the warning `"unsupported presets version <v>"`; malformed shader or
  preset entries are dropped with one warning each. Numbers stay numbers; ENUM values must
  be strings.
- `fit(values, schema)` (schema as from `model:schema(i)`): drops names the shader no longer
  has (`reason = "unknown"`) and values of the wrong type (`"bad_value"`); clamps numbers to
  bounds; rounds integer types; converts an integer given for an ENUM to its name when in
  range. `skipped` entries are `{ kind = "param"|"define", name, reason }`.

### 5.5 errors (pure) — task 11, Mistral agent

```lua
local c = errors.new(shaders)   -- shaders: { { name, source, text, parse } } currently loaded
c:set_shaders(shaders)
c:feed(msg) -> { Event }        -- msg = { prefix, level, text } exactly as mpv's log-message event
c:flush() -> { Event }          -- close any open dump; main calls it 100 ms after the last message
errors.format(event) -> string  -- "param_float: line 12: syntax error, unexpected RETURN, ..."
```

`Event = { kind = "compile"|"parse", shader = name|nil, source = path|nil, line = n|nil, message }`.
`parse` in each shader entry is its `params.parse()` result.

- Only messages whose prefix starts with `vo` and whose level is `error` or `fatal` matter.
- Compile error: `input:N: error: <message>`. Collect the dump that follows (`[ N] text`
  lines; on gpu-next the section after `fragment shader source:`, else the only dump). Take
  dump line N, trim trailing space, and find the first shader whose text has a line equal to
  it (also trimmed). That gives `shader`, `source` and the user's `line`. If nothing
  matches, `shader` and `line` stay nil and the message is kept.
- gpu-next parse error: a message line, then `Failed to parse user shader:` and a dump of
  the user's file. The shader is the one whose lines match the dump; `message` is the line
  before `Failed to parse user shader:`.
- vo=gpu parse error: one line such as `Unrecognized PARAM TYPE: 'CONSTANT float'!` with no
  dump. `shader` is set only if exactly one loaded shader could have caused it (its `parse`
  has errors, or it requires gpu-next); otherwise nil.
- Ignore `Backtrace:` and the frame lines under it (`#n 0x...`), `shaderc output:`, and
  blank lines.
- The same `(shader, line, message)` within 2 seconds is reported once (vo=gpu logs parse
  errors twice).
- Tests: feeding each `tests/fixtures/logs/<vo>.<fixture>.jsonl`, with that fixture as the
  only loaded shader, must produce exactly one event naming it; for `broken_glsl` the line is
  12 on both renderers (`expected.lua`, `compile_error_line`).
- Only the shaderc format (`input:N:`) is verified (Windows, d3d11). OpenGL drivers print
  their own formats (`0:N(c): error`, `0(N) : error`); recognise those best effort, untested
  until someone sends a log.

`main` subscribes with `mp.enable_messages("warn")` and the `log-message` event.

### 5.6 reload (mpv) — task 8, Claude

```lua
local r = reload.new({ mp = mp, utils = utils, dir = path, session = pid })
r:copy(source, text) -> path        -- writes <dir>/<basename without ext>.hd<session>x<gen>
r:swap(index, path)                 -- replaces entry index of glsl-shaders with path
r:source_of(path) -> path           -- the real file behind a hookdial copy; identity otherwise
r:is_ours(path) -> bool
r:watch(sources, on_change)         -- poll every poll_interval; on_change(i, text)
r:unwatch()
r:cleanup()                         -- delete this session's copies, and others older than 24 h
```

- Copies keep the shader's name: `param_float.glsl` becomes `<dir>/param_float.hd4242x7`
  (`4242` = mpv's pid, `7` = generation). mpv's scoping strips the last extension, so
  `param_float/gain` still applies (probe T9–T11).
- `dir` is the system temp folder (`TEMP`, `TMP` or `TMPDIR`, else `/tmp`), used flat, so no
  directory is created (mpv's Lua API has no mkdir). Option `copy_dir` overrides it with an
  existing folder. `cleanup` deletes only files matching `%.hd%d+x%d+$`.
- The copy keeps every other byte of the shader, so line numbers in errors still match the
  user's file.
- `swap` sets the whole list with `mp.set_property_native("glsl-shaders", list)` and
  records it, so `main` can ignore the property change it caused.
- Polling: compare `utils.file_info(source)` `mtime` and `size` with the last seen pair. On
  a change, wait for one more poll with the same pair (editors write in steps), then read
  the file; if the text equals the text last loaded, do nothing. A missing file (mid atomic
  save) is skipped for that poll.
- Limitations, documented in the README: two saves within one second with the same size
  are missed; mpv keeps every generation's text in memory until the renderer is destroyed
  (a few KB per reload); user keybindings that toggle a shader by its original path stop
  matching once hookdial has swapped in a copy.

### 5.7 UI adapter contract and ui_osd — task 10, Mistral agent

Every adapter (ui_osd now, ui_uosc in v0.2) has the same interface:

```lua
local ui = adapter.new({ mp = mp, options = opts, on_action = function(action) end })
ui:open(view)
ui:update(view)       -- full view; adapters may diff internally
ui:close()
ui:is_open() -> bool
```

`view = { title = "hookdial", rows = { Row }, selected = index, footer = "string" }`.

Actions sent to `on_action`:

```lua
{ type = "move", delta = 1 }      -- -1/1 arrows, ±max_rows PgUp/PgDn, ±math.huge Home/End
{ type = "adjust", direction = 1, size = "normal" }   -- Left/Right; Shift = coarse; Ctrl = fine
{ type = "reset" }                -- r
{ type = "reset_shader" }         -- R
{ type = "enter_value" }          -- Enter: main asks for an exact value with mp.input.get
{ type = "preset_save" }          -- s
{ type = "preset_load" }          -- l
{ type = "toggle_watch" }         -- w
{ type = "close" }                -- Esc
```

The adapter owns input while open: it adds these as forced, repeatable key bindings on open
and removes all of them on close. Selection is owned by `main`, which moves it with
`model.next_selectable` and calls `update`.

ui_osd specifics:

```lua
ui_osd.render(view, layout) -> string      -- pure: the ASS text; layout = { width, height, font_size, max_rows }
ui_osd.window(count, selected, max_rows) -> first, last   -- pure: visible row range
```

- One `mp.create_osd_overlay("ass-events")` overlay, with `res_x`/`res_y` from the
  `osd-dimensions` property, re-rendered on resize.
- Panel at the left edge, semi-transparent background, rows scrolled so the selection stays
  visible. Param and define rows: label, a bar showing `fraction` (no bar when nil), value
  text. Changed values in an accent colour, pending values dimmed, status rows in a warning
  colour. A footer with the key hints and `view.footer`.
- All text passes through an ASS escape (`\`, `{`, `}`, and newlines).

### 5.8 main — task 8, Claude

Bindings (remappable in input.conf):

| Binding | Default key | Does |
|---|---|---|
| `hookdial/toggle` | `Alt+h` | open or close the menu |
| `hookdial/watch` | none | switch hot reload on or off |
| `hookdial/reload` | none | reload all shaders now |

`Alt+h` is unbound in mpv's default input.conf and built-in scripts (checked at 50cc5c9d).

Script messages: `toggle`, `open`, `close`, `reload`, `watch on|off|toggle`. The full
documented API for other scripts is v1.0 (task 20).

Options (`script-opts/hookdial.conf`):

| Option | Default | Meaning |
|---|---|---|
| `watch` | `no` | start with hot reload on |
| `poll_interval` | `0.5` | seconds between file checks |
| `recompile_delay` | `0.15` | debounce for changes that recompile |
| `defines` | `auto` | `auto`, `always` or `never` show #define sliders |
| `copy_dir` | (empty) | existing folder for shader copies; empty = system temp |
| `font_size` | `22` | overlay font size at 720p |
| `max_rows` | `18` | rows visible before scrolling |

Behaviour:

- The menu reads shader files when it opens and when `glsl-shaders` changes from outside;
  nothing is read while the menu is closed and hot reload is off.
- `current-vo` is observed; a change rebuilds the model with the new `vo`.
- After any opts change, `glsl-shader-opts` is set once to
  `opts.build(baseline, m:opts_entries())`.
- Debounced changes are coalesced per shader: the last value wins.
- Presets file writes: write `<file>.tmp`, remove the old file, rename (Windows can't rename
  over an existing file).
- On `shutdown`: `r:cleanup()`. hookdial does not put original paths back into
  `glsl-shaders`, because mpv would serve their cached old text.

## 6. Files hookdial writes

| File | When |
|---|---|
| `<temp>/<name>.hd<pid>x<gen>` | each #define change and each hot reload; deleted on exit |
| `~~/script-opts/hookdial-presets.json` | on preset save or delete |

It never writes the user's shader files or mpv.conf.

## 7. Testing

- Unit tests: `tests/run.ps1` or `tests/run.sh` (both run mpv with `vo=null`, and first check
  that a failing test exits 1). One `tests/unit/test_<module>.lua` per module.
- Pure modules' tests use the fixtures through `t.fixture()`; params tests compare
  `params.parse()` with `expected.lua` for every fixture (errors compared by `kind` and
  `line`).
- `tests/tools/fixture_check.lua` re-checks the `loads` column against a real renderer and
  can re-capture the logs (`fixture_check-write_logs=yes`). Run it on both renderers before
  a release and after updating mpv.
- The pixel-probe integration suite (task 12) checks live values, reload and paused redraw
  on both renderers. It needs a GPU, so it runs locally, not in CI.

## 8. Rules for contributors and agents

- Lua 5.1 subset (mpv may be built with Lua 5.1 or LuaJIT): no `goto`, no integer division
  `//`, no bitwise operators, no `table.unpack` (use `unpack`).
- Every module is `local M = {} ... return M`; no globals. luacheck config is in the repo.
- Pure modules never require `mp`. Tests must not depend on a GPU.
- Only touch the files your task names. Open a pull request; never push to `main`.
- A change to an interface in section 5 updates this document in the same pull request.

## 9. Open questions

- Paused video: does a `glsl-shader-opts` change redraw the frame while paused? Checked in
  task 12; if not, `main` forces a redraw.
- Shaders that load on one renderer but not the other: v0.1 shows the error, plus "needs
  vo=gpu-next" from the model. A hint to switch renderer is a v0.2 idea.
- OpenGL driver error formats (section 5.5) need real logs from Linux or macOS users.
