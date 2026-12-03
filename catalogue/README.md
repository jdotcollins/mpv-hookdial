# Shader catalogue

A small, curated list of third-party mpv shaders, with what we know about each one: where to
download it (a pinned upstream URL with its sha256 and size), its licence, whether it runs on
each mpv renderer, how many sliders hookdial shows for it, and what it costs the GPU. The
catalogue hosts no shader files; every entry links to the author's own file.

The result is `shader-catalogue.json` (format: [`schema.json`](schema.json), JSON Schema 2020-12).
It is published as a release file on its own tag series, `catalogue-YYYY.MM.DD`, separate from
hookdial's script releases. Tessera Wall bundles it for its "Get more shaders" dialog; anything
else that reads JSON can use it too.

## Previews

Each picture shows the same part of a frame without the shader (left) and with it (right), enlarged as in
a 1280x720 window; upscalers start from 240p. Click it to download the entry's 6 s preview clip: a 3x3
video wall with the shader on every tile, whose centre tile grows at 3 s. Under each: category · GPU cost
class.

<!-- gallery:start -->
<table>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/Anime4K_Upscale_CNN_x2_M.wall.mp4"><img src="previews/Anime4K_Upscale_CNN_x2_M.jpg" width="400" alt="Anime4K_Upscale_CNN_x2_M"></a><br><b>Anime4K_Upscale_CNN_x2_M</b><br>upscale · light</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/FSRCNNX_x2_16-0-4-1.wall.mp4"><img src="previews/FSRCNNX_x2_16-0-4-1.jpg" width="400" alt="FSRCNNX_x2_16-0-4-1"></a><br><b>FSRCNNX_x2_16-0-4-1</b><br>upscale · medium</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/nnedi3-nns64-win8x6.wall.mp4"><img src="previews/nnedi3-nns64-win8x6.jpg" width="400" alt="nnedi3-nns64-win8x6"></a><br><b>nnedi3-nns64-win8x6</b><br>upscale · medium</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/ravu-lite-ar-r3.wall.mp4"><img src="previews/ravu-lite-ar-r3.jpg" width="400" alt="ravu-lite-ar-r3"></a><br><b>ravu-lite-ar-r3</b><br>upscale · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/ArtCNN_C4F16.wall.mp4"><img src="previews/ArtCNN_C4F16.jpg" width="400" alt="ArtCNN_C4F16"></a><br><b>ArtCNN_C4F16</b><br>upscale · medium</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/SSimSuperRes.wall.mp4"><img src="previews/SSimSuperRes.jpg" width="400" alt="SSimSuperRes"></a><br><b>SSimSuperRes</b><br>upscale · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/KrigBilateral.wall.mp4"><img src="previews/KrigBilateral.jpg" width="400" alt="KrigBilateral"></a><br><b>KrigBilateral</b><br>upscale · medium</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/adaptive-sharpen.wall.mp4"><img src="previews/adaptive-sharpen.jpg" width="400" alt="adaptive-sharpen"></a><br><b>adaptive-sharpen</b><br>sharpen · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/CAS.wall.mp4"><img src="previews/CAS.jpg" width="400" alt="CAS"></a><br><b>CAS</b><br>sharpen · light</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/Anime4K_Deblur_DoG.wall.mp4"><img src="previews/Anime4K_Deblur_DoG.jpg" width="400" alt="Anime4K_Deblur_DoG"></a><br><b>Anime4K_Deblur_DoG</b><br>sharpen · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/nlmeans_light_sharpen_only.wall.mp4"><img src="previews/nlmeans_light_sharpen_only.jpg" width="400" alt="nlmeans_light_sharpen_only"></a><br><b>nlmeans_light_sharpen_only</b><br>sharpen · medium</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/nlmeans_light.wall.mp4"><img src="previews/nlmeans_light.jpg" width="400" alt="nlmeans_light"></a><br><b>nlmeans_light</b><br>denoise · medium</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/Anime4K_Denoise_Bilateral_Mean.wall.mp4"><img src="previews/Anime4K_Denoise_Bilateral_Mean.jpg" width="400" alt="Anime4K_Denoise_Bilateral_Mean"></a><br><b>Anime4K_Denoise_Bilateral_Mean</b><br>denoise · medium</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/guided_s_fast.wall.mp4"><img src="previews/guided_s_fast.jpg" width="400" alt="guided_s_fast"></a><br><b>guided_s_fast</b><br>denoise · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/hdeband.wall.mp4"><img src="previews/hdeband.jpg" width="400" alt="hdeband"></a><br><b>hdeband</b><br>deband · medium</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/crt-lottes.wall.mp4"><img src="previews/crt-lottes.jpg" width="400" alt="crt-lottes"></a><br><b>crt-lottes</b><br>crt · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/crt-guest-advanced-ntsc.wall.mp4"><img src="previews/crt-guest-advanced-ntsc.jpg" width="400" alt="crt-guest-advanced-ntsc"></a><br><b>crt-guest-advanced-ntsc</b><br>crt · light</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/crt-royale-kurozumi.wall.mp4"><img src="previews/crt-royale-kurozumi.jpg" width="400" alt="crt-royale-kurozumi"></a><br><b>crt-royale-kurozumi</b><br>crt · medium</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/gba.wall.mp4"><img src="previews/gba.jpg" width="400" alt="gba"></a><br><b>gba</b><br>retro · light</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/vibrance-15.wall.mp4"><img src="previews/vibrance-15.jpg" width="400" alt="vibrance-15"></a><br><b>vibrance-15</b><br>colour · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/sCurve.hk.wall.mp4"><img src="previews/sCurve.hk.jpg" width="400" alt="sCurve.hk"></a><br><b>sCurve.hk</b><br>colour · light</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/bLift.wall.mp4"><img src="previews/bLift.jpg" width="400" alt="bLift"></a><br><b>bLift</b><br>colour · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/deContrast.wall.mp4"><img src="previews/deContrast.jpg" width="400" alt="deContrast"></a><br><b>deContrast</b><br>colour · light</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/grain.wall.mp4"><img src="previews/grain.jpg" width="400" alt="grain"></a><br><b>grain</b><br>effect · light</td></tr>
<tr><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/gSmooth.hook.wall.mp4"><img src="previews/gSmooth.hook.jpg" width="400" alt="gSmooth.hook"></a><br><b>gSmooth.hook</b><br>effect · light</td><td align="center"><a href="https://github.com/jdotcollins/mpv-hookdial/releases/download/catalogue-2026.12.02.2/SSimDownscaler.wall.mp4"><img src="previews/SSimDownscaler.jpg" width="400" alt="SSimDownscaler"></a><br><b>SSimDownscaler</b><br>other · light</td></tr>
</table>
<!-- gallery:end -->

## The pipeline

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
| `../hookdial/shader-info.json` | What hookdial's shader picker shows: cost class and description, keyed by hookdial's own hash of each file's LF text | `tools/shader_info.py` |
| `curation.json` | Which files go in the catalogue, with a one-line description, a category and, optionally, the value its tuning preview moves | by hand (plan step 2.3) |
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
   Then `thumbs`, `showcase` and `gallery` refresh `previews/` and the table above (commands at the top of
   `tools/previews.py`; `showcase` needs a font file for the labels, e.g. DejaVu Sans Bold).
   **Tuning clips** (optional; mpv with a GPU): an entry whose curation has `"tuning": {"value", "from",
   "to"}` gets a clip of hookdial's menu moving that value. `tools/tuning.py plan` checks every `tuning`
   against hookdial without a window; `capture` opens an mpv window and drives the menu (commands at the top
   of `tools/tuning.py`). Pass both folders to `manifest` (`--previews <walls> --previews <tuning>`).
8. **Picker data**: `python catalogue/tools/shader_info.py --costs catalogue/shader-costs.json --catalogue catalogue/shader-catalogue.json --corpus tests/tmp/corpus --out hookdial/shader-info.json` (it refuses a corpus file that is not the measured one); it ships in the script's next release.
9. **Release**: tag `catalogue-<YYYY.MM.DD>` and attach `shader-catalogue.json` and the preview clips.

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
python catalogue/tests/test_shader_info.py
python catalogue/tests/test_previews.py
python catalogue/tests/test_tuning.py
```

They need neither mpv nor the network, and run in CI.
