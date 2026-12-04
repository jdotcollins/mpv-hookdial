# hookdial manual

hookdial shows a slider for every tunable value in the shaders mpv is using, applies
changes live, and reloads a shader when you save it. This page is for people using it; the
design is in [spec.md](spec.md).

## Install

hookdial is a folder script. Download `hookdial-<version>.zip` from the
[releases page](https://github.com/jdotcollins/mpv-hookdial/releases) and unzip it into
mpv's `scripts` folder (or copy the `hookdial` folder from a clone there):

| System | Folder |
|---|---|
| Windows | `%APPDATA%\mpv\scripts\hookdial\` (or `portable_config\scripts\hookdial\` next to mpv.exe) |
| Linux, macOS | `~/.config/mpv/scripts/hookdial/` |

The folder must contain `main.lua` and the other `.lua` files directly. Needs mpv 0.39 or
newer (for `mp.input`), with `vo=gpu-next` (the default) or `vo=gpu`.

To follow development, link the folder instead of copying it, so a `git pull` updates it:

```
mklink /J "%APPDATA%\mpv\scripts\hookdial" "C:\path\to\mpv-hookdial\hookdial"   (Windows, cmd)
ln -s /path/to/mpv-hookdial/hookdial ~/.config/mpv/scripts/hookdial             (Linux, macOS)
```

hookdial works on the shaders mpv is using: those in `glsl-shaders` (from mpv.conf or a
keybinding), and those you pick from your shaders folder in its menu (see "Switching
shaders" below). For example, in mpv.conf:

```
glsl-shaders="~~/shaders/crt-lottes.glsl;~~/shaders/adaptive-sharpen.glsl"
```

## The menu

Press **Alt+h** to open the menu, and Alt+h or **Esc** to close it. While it is open it
takes over these keys:

| Key | Does |
|---|---|
| Up, Down | Select a row (message rows are skipped) |
| PgUp, PgDn, Home, End | Jump a page, or to the first or last row |
| Left, Right | Change the selected value by one step |
| Shift+Left, Shift+Right | Ten steps |
| Ctrl+Left, Ctrl+Right | A tenth of a step |
| Enter | Type an exact value |
| r | Reset the selected value (on a shader's name: every value of that shader) |
| R | Reset every value of the selected row's shader |
| s, l, d | Save, load or delete a preset for the selected row's shader |
| w | Hot reload on or off |
| c | Change the selected row's shader to another from your shaders folder |
| a | Add a shader from your shaders folder after the others |
| x | Remove the selected row's shader |
| Esc | Close |

Each shader in `glsl-shaders` gets a row with its name, followed by its values:

- A bar shows where the value sits between its minimum and maximum. Values without both
  bounds have no bar.
- A changed value is shown in the accent colour; a value waiting to be applied (see
  "recompiling values" below) is dimmed.
- A name or message too long for the panel is shortened with an ellipsis.
- The description of the selected value is shown under the list. For `#define` values that
  is the comment after the value.
- Problems are shown in the warning colour on the shader's row and under it:
  `cannot read <file>`, a parse or compile error with the line in your file, "needs
  vo=gpu-next", or "ambiguous" when two loaded shaders have the same file name.
- While the menu is open, hookdial's short messages (a preset saved, hot reload switched
  off) appear for a few seconds at the bottom of the panel, beside "hot reload on" when it
  is. With the menu closed they are ordinary OSD messages.

Step sizes: a value with both bounds steps by 1/100 of its range; one with a missing bound
by a tenth of its default's magnitude; integers by 1 (Shift: a tenth of the range); choices
(ENUM) by one name. Values stay inside their bounds.

**Enter** opens mpv's console with the current value. Type a number, or for a choice its
name or its number (0 for the first). Enter applies it, Esc cancels; the menu comes back
either way.

## Switching shaders

**c** in the menu lists the shader files in your shaders folder (`~~/shaders`, that is
`%APPDATA%\mpv\shaders` on Windows, or the `shader_dir` option) and one level of subfolders,
so packs like Anime4K that keep their files in a folder show up too. Type to filter, pick one
with Enter, and it replaces the selected row's shader in its place in the chain; Esc
cancels. Shaders already loaded are marked "(loaded)". A shader hookdial knows from its catalogue
shows its GPU cost (light, medium or heavy, measured on one graphics card, so compare shaders with each other
rather than take it as a promise) and, for curated ones, a one-line description; typing filters on those words
too. It is recognised by its contents, so a renamed copy is still known and an edited one is not. **a** adds the one you pick after the
others, and **x** removes the selected row's shader. The menu comes back on the new shader.

To switch without the menu, bind the picker to a key in input.conf:

```
Alt+p  script-binding hookdial/pick
```

It lists the same files plus "(no shader)" at the top. The one you pick replaces every
shader loaded, and "(no shader)" turns them all off.

Values you changed on a shader are not carried over to the one that replaces it; a preset
(below) brings them back when you switch to it again.

## What gets changed

- **`//!PARAM` values** are written to mpv's `glsl-shader-opts` as `<shader>/<param>=<value>`,
  where `<shader>` is the file name without its extension. mpv applies them on the next
  frame, also while paused. No file is touched.
- **Your own `glsl-shader-opts`** (from mpv.conf or another script) are kept. A value you set
  there is what hookdial shows as the default, and `r` goes back to it.
- **Recompiling values**: CONSTANT and DEFINE params, and all `#define` values, make mpv
  rebuild the shader. hookdial waits until you stop pressing keys for a moment
  (`recompile_delay`) and applies the last value.
- **`#define` values** are shown for shaders that have no `//!PARAM` (Anime4K, FSRCNNX,
  adaptive-sharpen and similar). Only plain numbers can be tuned; a `#define` that is an
  expression or a macro is left alone. A comment like `// strength [0, 2]` after the value
  gives it bounds. To apply a change hookdial writes a modified copy of the shader to your
  temp folder (`<name>.hd<pid>x<hash>`) and puts the copy in `glsl-shaders`. **Your shader
  file is never written.** Copies are deleted when mpv quits. The name comes from the values,
  so going back to a setting reuses its copy: mpv keeps some memory for every shader text and
  file it has loaded until it quits, and reusing them keeps a long session of tuning from
  growing.

hookdial does not write mpv.conf. To keep values you like, save a preset, or copy them from
`glsl-shader-opts` (`print-text ${glsl-shader-opts}` in the console) into mpv.conf.

## Hot reload

Press **w** in the menu (or bind `script-binding hookdial/watch`) to switch hot reload on.
hookdial then checks your shader files twice a second; when one changes, it loads the new
version, keeping your slider values where the names still exist. A file is read once it has
stopped changing, so editors that save in steps are fine. If the new version doesn't
compile, the error and its line show in the menu; fix and save again.

`script-binding hookdial/reload` reloads every shader once, without watching.

## Presets

**s** saves the current values of the selected row's shader under a name you type; **l**
lists that shader's presets to load one; **d** lists them to delete one (there is no
undo). Presets are stored by shader file name in
`~~/script-opts/hookdial-presets.json` (hookdial creates the `script-opts` folder if it is
missing), so they follow a shader that moves to another folder. Presets can't be saved when
mpv runs with `--no-config`.
Values a newer version of the shader no longer has are skipped, and values outside new
bounds are clamped.

## Options

Put options in `~~/script-opts/hookdial.conf` (`%APPDATA%\mpv\script-opts\hookdial.conf` on
Windows), one per line:

```
watch=no
poll_interval=0.5
recompile_delay=0.15
defines=auto
copy_dir=
shader_dir=~~/shaders
picker_info=yes
font_size=22
max_rows=18
```

| Option | Default | Meaning |
|---|---|---|
| `watch` | `no` | start with hot reload on |
| `poll_interval` | `0.5` | seconds between file checks for hot reload |
| `recompile_delay` | `0.15` | pause after the last key press before a recompiling value is applied |
| `defines` | `auto` | `#define` sliders: `auto` (only for shaders without `//!PARAM`), `always`, `never` |
| `copy_dir` | (empty) | an existing folder for shader copies; empty = the system temp folder |
| `shader_dir` | `~~/shaders` | the folder the shader picker lists (with its direct subfolders) |
| `picker_info` | `yes` | show the GPU cost and description of shaders hookdial knows in the picker |
| `font_size` | `22` | menu text size at 720p; it scales with the window |
| `max_rows` | `18` | rows shown before the list scrolls |

## Keys and messages for input.conf and other scripts

```
Alt+h  script-binding hookdial/toggle
F5     script-binding hookdial/reload
F6     script-binding hookdial/watch
Alt+p  script-binding hookdial/pick
```

Only Alt+h is bound by default; the others are examples.

Script messages: `script-message-to hookdial toggle|open|close|reload`, and
`script-message-to hookdial watch on|off|toggle`. The property `user-data/hookdial/open`
is `yes` while the menu holds the keyboard.

Values can also be bound to keys directly, without the menu, for example:

```
Ctrl+Up    script-message-to hookdial step crt-hyllian HFILTER_SHARPNESS 1
Ctrl+w     script-message-to hookdial preset-load crt-hyllian warm
```

[api.md](api.md) lists every command (`set`, `step`, `reset`, `preset-save`,
`preset-load`, `preset-delete`, `publish`) and the properties other scripts can read.

## Limitations

- A keybinding that toggles a shader by its file path (`change-list glsl-shaders toggle
  ~~/shaders/x.glsl`) stops matching once hookdial has swapped in a copy of that shader
  (after a `#define` change or a hot reload).
- Two saves within one second that leave the file the same size can be missed by hot reload.
- mpv keeps the text of every reloaded version in memory until the video output restarts:
  a few KB per reload.
- Some shaders only run on `vo=gpu-next` (mpv's default): those with CONSTANT, DYNAMIC or
  `uint` params, and those that call libplacebo's `linearize()` or `delinearize()` (many
  CRT shaders do). On `vo=gpu` mpv cannot load them, so hookdial shows "needs vo=gpu-next"
  on their row and no sliders.
- Tested on Windows with a GPU, and on Linux in CI with Mesa's software renderers. Compile
  errors from other OpenGL drivers (NVIDIA's, macOS) are recognised on a best-effort basis;
  please send a log if they show without a line number.

## Reporting a problem

Open an issue at https://github.com/jdotcollins/mpv-hookdial/issues with your mpv version
(`mpv --version`), the renderer (`vo`), the shader (or a link to it) and a log:
`mpv --log-file=hookdial.log <your file>`, reproduce, quit, attach `hookdial.log`.
