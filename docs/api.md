# hookdial API (draft for v1.0, task 20)

Status: proposal for review. Nothing here is implemented except `user-data/hookdial/open`.
Once agreed, it becomes section 10 of the spec and is versioned: a breaking change bumps
`api_version` and is listed in the changelog.

Other scripts, and programs that drive mpv over JSON IPC (`--input-ipc-server`), use the
same two channels: they **read state from `user-data/hookdial/...` properties**, which they
can also observe for changes, and they **send commands as script messages**. No reply
messages are needed: a command's effect shows up in the properties.

## State: `user-data/hookdial/...`

| Property | Type | Meaning |
|---|---|---|
| `api_version` | number | `1`. Set when the script starts; absent means hookdial isn't loaded. |
| `open` | bool | The menu holds the keyboard. (Exists today.) |
| `watching` | bool | Hot reload is on. |
| `shaders` | array | One entry per `glsl-shaders` entry, in order (below). Published only while someone has asked for it; see `publish`. |
| `last_error` | map | The most recent error event: `{ shader, line, message }`, or absent. |

A `shaders` entry:

```json
{ "name": "crt-lottes", "path": "C:/.../crt-lottes.glsl", "source": "C:/.../crt-lottes.glsl",
  "status": null, "message": null,
  "values": [
    { "kind": "param", "name": "hardScan", "type": "float", "value": -8.0, "default": -8.0,
      "min": -20.0, "max": 0.0, "desc": "Scanline hardness", "changed": false },
    { "kind": "param", "name": "mask", "type": "int", "enum": ["none", "aperture", "slot"],
      "value": "slot", "default": "aperture", "changed": true },
    { "kind": "define", "name": "SHARPNESS", "value": 0.5, "default": 0.5, "min": 0, "max": 1 }
  ] }
```

`path` is what is in `glsl-shaders` (a hookdial copy after a `#define` change or reload);
`source` is the user's file. `status` is `null`, `"failed"`, `"unsupported"` or
`"ambiguous"`, with `message`. ENUM values are names. Numbers are JSON numbers.

## Commands: `script-message-to hookdial <command> ...`

| Command | Does |
|---|---|
| `open`, `close`, `toggle` | The menu (exist today). |
| `watch on\|off\|toggle`, `reload` | Hot reload (exist today). |
| `publish on\|off` | Keep `user-data/hookdial/shaders` up to date (reads the shader files, like opening the menu does). Off by default so hookdial reads nothing while nobody needs it. |
| `set <shader> <name> <value>` | Set a value. `<shader>` is the shader name as in `shaders[].name` (or its index, 1-based); `<value>` is a number or an ENUM name/index. Clamped like the sliders. |
| `step <shader> <name> <-1\|1> [fine\|normal\|coarse]` | One slider step. |
| `reset <shader> [<name>]` | Reset one value, or all values of a shader. |
| `preset-save <shader> <preset>`, `preset-load <shader> <preset>`, `preset-delete <shader> <preset>` | Presets, as in the menu. |

Invalid commands are logged as warnings (`mp.msg.warn`) and change nothing.

## Open questions

- Should `shaders` always be published (simpler for clients) at the cost of reading shader
  files at startup? The proposal keeps v0.1's "read nothing while closed" rule behind
  `publish`.
- Two shaders with the same name are `ambiguous`; addressing by index covers them, but
  indices shift when the list changes. Is that acceptable, or should commands take the path?
- Tessera Wall's needs: which of these does it actually use (list and set, presets)? The
  first consumer should shape the details before v1.0 freezes them.
