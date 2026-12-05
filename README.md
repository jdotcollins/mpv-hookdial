# hookdial

An mpv script that turns the tunable values in your shaders into on-screen sliders, and
reloads a shader the moment you save it.

**Status: v0.1.5.** Tested on Windows with mpv 0.42 and a GPU, and on Linux in CI (current
mpv on Mesa's software renderers); on macOS the unit tests run in CI, but it has not been tried on a real Mac. [Issues](https://github.com/jdotcollins/mpv-hookdial/issues) are welcome.

**Install:** download `hookdial-<version>.zip` from
[Releases](https://github.com/jdotcollins/mpv-hookdial/releases) and unzip it into mpv's
`scripts` folder, so you get `scripts/hookdial/main.lua`. Press **Alt+h** in mpv.

**[Manual](docs/manual.md)**: install, the menu and its keys, hot reload, presets, options.
**[API](docs/api.md)**: control hookdial from other scripts, input.conf or JSON IPC.

## What it does

- Sliders for every `//!PARAM` in your active shaders (`glsl-shaders`), applied live through
  `glsl-shader-opts`, on both `vo=gpu-next` and `vo=gpu`.
- Sliders for numeric `#define` lines in shaders that have no `//!PARAM` (adaptive-sharpen,
  noise_static and similar). Your shader files are never modified; hookdial loads a tuned
  copy.
- A shader picker in the menu: swap, add or remove shaders from your shaders folder
  without input.conf bindings, or bind `script-binding hookdial/pick` to switch without
  the menu. Shaders from hookdial's catalogue show their GPU cost and a short description.
- Hot reload: edit a shader in your editor, save, see the result.
- Per-shader presets, and compile errors shown on screen with the line in your file.
- An API for other scripts: read every shader's values, and set, step, reset or load
  presets through script messages ([docs/api.md](docs/api.md)).

Known limitations are listed in the [manual](docs/manual.md#limitations). The one most
likely to surprise you: an input.conf binding that toggles a shader by its path
(`change-list glsl-shaders toggle ~~/shaders/x.glsl`) stops working for that shader once
hookdial has loaded a tuned copy of it, after a `#define` change or a hot reload.

The design and every module interface are in [docs/spec.md](docs/spec.md).

## Shaders

hookdial also ships two shaders of its own, in [`shaders/`](shaders/) (MIT). Copy them into
your shaders folder (`~~/shaders`, e.g. `%APPDATA%\mpv\shaders` on Windows) and add them from
the menu (**a**). Each has a `SPLIT` slider: set it to 1 to see the original on the left half.

- **auto-balance.glsl**: automatic levels, and white balance for obvious colour casts. It
  measures each frame, eases its correction over time so it does not flicker, and snaps on a
  scene cut. A single frame cannot tell a warm scene from a warm cast, so ordinary scene colour
  is left alone (`WB_DEADZONE`); the levels are the dependable part. Needs `vo=gpu-next`.
- **clarity.glsl**: local contrast. Brings out texture by boosting each pixel's difference from
  its neighbourhood, on brightness only, sparing shadows and highlights and backing off at
  strong edges so no halos form. Looks the same at any resolution or window size. Works on
  `vo=gpu` and `vo=gpu-next`.

## Development

Tests run inside mpv itself, so you only need mpv (0.39 or newer):

```sh
MPV=/path/to/mpv tests/run.sh           # Linux, macOS
tests/run.ps1 -Mpv C:\path\to\mpv.com   # Windows
```

The integration suite drives the real script on both GPU renderers and checks pixels. It
opens a small mpv window, so it needs a renderer and a desktop session. CI runs it on Linux
with Mesa's software renderers (lavapipe, llvmpipe) under Xvfb; see the `integration-linux`
job in `.github/workflows/test.yml`, which also shows the `--gpu-sw=yes` mpv needs for them:

```sh
MPV=/path/to/mpv tests/integration/run.sh                 # Linux, macOS
tests/integration/run.ps1 -Mpv C:\path\to\mpv.com          # Windows
```

`tests/stress/run.ps1` (Windows) runs hookdial under random input for a set time on both
renderers, in its own mpv with an isolated config folder, and checks for script errors,
leaked shader copies, a stuck menu and memory growth; see the comment at the top of
`tests/stress/stress.lua`.

`tests/tools/fixture_check.lua` checks the fixture shaders against a real GPU renderer; see
the comment at its top.

`tests/tools/cost.ps1 -Dir <folder of shaders>` measures what each shader costs the GPU per
frame, from mpv's own pass timers, with a 1080p video shrunk into a 640x360 window and a 360p
video enlarged to 1280x720. It writes `tests/tmp/cost/cost-<scenario>-<vo>.tsv`; see the
comment at the top of `tests/tools/cost.lua`.

[`catalogue/`](catalogue/README.md) is the shader catalogue: a curated list of third-party shaders with their
licence, renderer support, slider count and GPU cost, built from the census and cost tools above. Its README has
a preview of every shader and the whole pipeline.

[![A second of each catalogue shader's preview, one after another](catalogue/previews/showcase.webp)](catalogue/README.md#previews)

Contributions arrive as pull requests against `main`. Read section 8 of the spec first.

## How it's made

Written with an AI coding assistant (Claude, in Claude Code). I review and test every change, make the decisions and answer for the result.

## License

MIT, see [LICENSE](LICENSE).
