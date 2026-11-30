# hookdial

An mpv script that turns the tunable values in your shaders into on-screen sliders, and
reloads a shader the moment you save it.

**Status: in testing.** v0.1 is planned for the end of December 2026. It works, but expect
rough edges; [issues](https://github.com/jdotcollins/mpv-hookdial/issues) are welcome.

**[Manual](docs/manual.md)**: install, the menu and its keys, hot reload, presets, options.

## What v0.1 does

- Sliders for every `//!PARAM` in your active shaders (`glsl-shaders`), applied live through
  `glsl-shader-opts`, on both `vo=gpu-next` and `vo=gpu`.
- Sliders for numeric `#define` lines in shaders that have no `//!PARAM` (adaptive-sharpen,
  noise_static and similar). Your shader files are never modified; hookdial loads a tuned
  copy.
- Hot reload: edit a shader in your editor, save, see the result.
- Per-shader presets, and compile errors shown on screen with the line in your file.

Known limitations are listed in the [manual](docs/manual.md#limitations). The one most
likely to surprise you: an input.conf binding that toggles a shader by its path
(`change-list glsl-shaders toggle ~~/shaders/x.glsl`) stops working for that shader once
hookdial has loaded a tuned copy of it, after a `#define` change or a hot reload.

The design and every module interface are in [docs/spec.md](docs/spec.md).

## Development

Tests run inside mpv itself, so you only need mpv (0.39 or newer):

```sh
MPV=/path/to/mpv tests/run.sh           # Linux, macOS
tests/run.ps1 -Mpv C:\path\to\mpv.com   # Windows
```

The integration suite drives the real script on both GPU renderers and checks pixels. It
opens a small mpv window, so it needs a GPU and a desktop session:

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

Contributions arrive as pull requests against `main`. Read section 8 of the spec first.

## License

MIT, see [LICENSE](LICENSE).
