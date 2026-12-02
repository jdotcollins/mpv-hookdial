# Shader catalogue

A small, curated list of third-party mpv shaders, with what we know about each one: where to
download it (a pinned upstream URL with its sha256 and size), its licence, whether it runs on
each mpv renderer, how many sliders hookdial shows for it, and what it costs the GPU. The
catalogue hosts no shader files; every entry links to the author's own file.

The result is `shader-catalogue.json` (format: [`schema.json`](schema.json), JSON Schema 2020-12).
It is published as a release file on its own tag series, `catalogue-YYYY.MM.DD`, separate from
hookdial's script releases. Tessera Wall bundles it for its "Get more shaders" dialog; anything
else that reads JSON can use it too.

This folder is the whole pipeline: the inputs, the tools that turn measurements into data, and
their tests. The tools are Python 3.11+ with the standard library only.

## Files

| File | What it is | Made by |
|---|---|---|
| `sources.json` | Each corpus folder's upstream: repository and full commit, gist and revision, or release tag | by hand |
| `licences.tsv` | One row per corpus file: repository and file licence, copyright, author, `listed` or `left-out`, evidence links | by hand, reviewed (plan step 2.1) |
| `census.tsv` | Whether mpv loaded and ran each file, per renderer (`gpu-next`, `gpu`) and size (`1x`, `up`) | `tests/tools/census.lua`, four runs |
| `sliders.tsv` | How many sliders hookdial shows for each file | the census (`sliders` column) |
| `shader-costs.json` | GPU time per frame of each file, two scenarios, with a light / medium / heavy class | `tests/tools/cost.ps1`, then `tools/shader_costs.py` |
| `curation.json` | Which files go in the catalogue, with a one-line description and a category | by hand (plan step 2.3) |
| `footage.json` | The open-film clips the previews use: source files, cut points, credits | by hand |
| `previews.json` | Each preview clip's URL, sha256 and size, merged into the catalogue | `tools/previews.py manifest` |
| `shader-catalogue.json` | The catalogue | `tools/catalogue.py build` |

## The corpus

The measurements run on a local corpus in `tests/tmp/corpus` (ignored by git): one folder per
source in `sources.json`, holding the files **exactly as upstream serves them**. Git for Windows
converts line endings by default, which changes every file's bytes; clone with
`core.autocrlf=false`:

```sh
git -c core.autocrlf=false clone https://github.com/bloc97/Anime4K.git tests/tmp/corpus/Anime4K
git -C tests/tmp/corpus/Anime4K -c core.autocrlf=false checkout 7684e9586f8dcc738af08a1cdceb024cc184f426
```

and likewise for the other `github` sources (cloned into their `folder`; a source with a `root`
maps that subfolder only) and each gist (`https://gist.github.com/<id>.git`, checked out at its
`revision`). A `release` source's files are downloaded from the release page into the folder.
To fix an existing clone in place: `git -C <clone> config core.autocrlf false`, then
`git -C <clone> rm -q -r --cached . && git -C <clone> reset -q --hard`.

`shader-costs.json` is keyed by the sha256 of each file's text with CRLF line endings as LF, so
it matches a shader whichever line endings it arrives with. The catalogue's download sha256 is of
the exact bytes, because that is what a download is checked against.

## Updating the catalogue

From the repository root, with mpv and a GPU (the measurements are local, never CI):

1. **Census**, four runs: `vo=gpu-next` and `vo=gpu`, each at 1x
   (`--geometry=160x120`, a 160x120 video) and enlarged (`--geometry=640x480`, the same video
   with `,format=yuv420p`). The commands are at the top of `tests/tools/census.lua`. Merge the
   four `census-<vo>.tsv` files into `census.tsv` (`file`, `vo`, `scale`, `mpv`) and take
   `sliders.tsv` from the gpu-next 1x run.
2. **Cost**: `tests/tools/cost.ps1 -Dir tests/tmp/corpus`, then
   `python catalogue/tools/shader_costs.py --down tests/tmp/cost/cost-down-gpu-next.tsv --up tests/tmp/cost/cost-up-gpu-next.tsv --corpus tests/tmp/corpus --gpu "<GPU>" --driver <driver> --mpv "<mpv --version>" --date <YYYY-MM-DD> --out catalogue/shader-costs.json`.
3. **Licences**: a new file needs a row in `licences.tsv`, with evidence, before it can be
   curated. `build` refuses a curated file whose row says `left-out`.
4. **Curation**: edit `curation.json`.
5. **Build**:
   `python catalogue/tools/catalogue.py build --inputs catalogue --corpus tests/tmp/corpus --costs catalogue/shader-costs.json --version <YYYY.MM.DD> --out catalogue/shader-catalogue.json`
6. **Check** that every download still matches:
   `python catalogue/tools/catalogue.py check catalogue/shader-catalogue.json`
   (`DEAD` or `CHANGED` lines and exit code 1 mean an upstream file moved or changed).
7. **Previews** (optional; ffmpeg with libplacebo and Vulkan): `tools/previews.py fetch` and `cut` once
   for the footage, then `wall` renders one clip per entry into a folder, and `manifest --base-url
   https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-<YYYY.MM.DD>` writes
   `previews.json`; build again with `--previews catalogue/previews.json`. A wall clip is a 3x3 wall of
   the footage with the shader on every tile; from 3 s the centre tile grows, showing the original on the
   left and the shader on the right for subtle shaders (upscale, sharpen, denoise, deband, other).
8. **Release**: tag `catalogue-<YYYY.MM.DD>` and attach `shader-catalogue.json` and the preview clips.

## Footage credits

The previews use short excerpts of the Blender Foundation's open films, licensed
[CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), from Wikimedia Commons; CRT and retro previews
use Conway's Game of Life generated by ffmpeg.

- *Big Buck Bunny*: (c) copyright 2008, Blender Foundation / www.bigbuckbunny.org
- *Sintel* (trailer): (c) copyright Blender Foundation | durian.blender.org
- *Tears of Steel*: (CC) Blender Foundation | mango.blender.org

The clips are cut, cropped to 16:9 and rendered through each shader (changes: excerpts, crop, shader
applied, tiled).

## Tests

```sh
python catalogue/tests/test_catalogue.py
python catalogue/tests/test_shader_costs.py
```

They need neither mpv nor the network, and run in CI.
