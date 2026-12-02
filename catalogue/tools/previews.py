"""Wall previews for the shader catalogue: a short clip per entry showing a 3x3 video wall with the shader on.

Every tile is rendered through the shader with ffmpeg's libplacebo filter, which runs mpv user shaders, at the
size mpv would draw it in a 640x360 tile; no mpv and no window are involved. From the 3 s mark the centre tile
grows to 1280x720, re-rendered at that size. For subtle shaders (upscale, sharpen, denoise, deband, other) the
grown tile shows the original on the left and the shader on the right; looks (crt, retro, colour, effect) show
it fully shaded. Upscalers get 240p footage, so the tiles enlarge it; crt and retro get Conway's Game of Life.

The footage is short cuts of the Blender Foundation's open films (CC BY 3.0, credits in footage.json), from
Wikimedia Commons. Run from the repository root (ffmpeg with libplacebo and Vulkan; FFMPEG= to pick one):

    python catalogue/tools/previews.py fetch --footage tests/tmp/footage      # the films, once, slowly
    python catalogue/tools/previews.py cut --footage tests/tmp/footage        # the 6 s clips
    python catalogue/tools/previews.py wall --catalogue catalogue/shader-catalogue.json \\
        --corpus tests/tmp/corpus --footage tests/tmp/footage --out tests/tmp/previews [--only NAME]
    python catalogue/tools/previews.py manifest --previews tests/tmp/previews \\
        --base-url https://github.com/jdotcollins/mpv-hookdial/releases/download/<tag> --out catalogue/previews.json

`manifest` lists each rendered clip's URL (the release it will be attached to), sha256 and size; catalogue.py
build --previews puts them into the catalogue.
"""
import argparse
import glob
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
FOOTAGE_JSON = os.path.join(os.path.dirname(HERE), "footage.json")
FFMPEG = os.environ.get("FFMPEG", "ffmpeg")
USER_AGENT = "shader-preview-fetch/1.0"
TW, TH = 640, 360                 # a tile; the wall is 3x3 tiles, 1920x1080
BW, BH = 1280, 720                # the grown centre tile
SECONDS = 6
GROW_AT, GROW_FOR = 3.0, 0.5
ENLARGE = {"upscale"}                                          # shown on 240p footage, so the tile enlarges it
GENERATED = {"crt", "retro"}                                   # shown on Game of Life
SPLIT = {"upscale", "sharpen", "denoise", "deband", "other"}   # subtle: before / after in the grown tile
SUFFIX = ".wall.mp4"


def footage_size(category):
    return "240p" if category in ENLARGE else "480p"


def life(seed):
    """A Game of Life source in a pixel-art size, different for each tile."""
    colours = ["#7CFC00:#FF7A1A:#140A2A", "#F2E85C:#3FA7D6:#101820", "#FF5DA2:#7DF9FF:#1B1035"]
    alive, dead, mold = colours[seed % len(colours)].split(":")
    return (f"life=s=160x90:r=24:ratio=0.{10 + seed % 7}:seed={seed}:mold=8:life_color={alive}:"
            f"death_color={dead}:mold_color={mold}")


def inputs(category, clips):
    """ffmpeg input arguments for the nine tiles: `clips` are the footage files for this category's size."""
    if category in GENERATED:
        return [a for i in range(9) for a in ("-f", "lavfi", "-t", str(SECONDS), "-i", life(i + 1))]
    if len(clips) < 9:
        raise ValueError(f"need 9 {footage_size(category)} clips, found {len(clips)}")
    return [a for c in clips[:9] for a in ("-t", str(SECONDS), "-i", c)]


def graph(category):
    """The filter graph for one wall clip; the shader is read from shader.glsl in the working folder (ffmpeg's
    filter syntax cannot take a path with a drive letter's colon)."""
    lp = "libplacebo=w={w}:h={h}:upscaler=bilinear:downscaler=bilinear"
    shaded = lp + ":custom_shader_path=shader.glsl"
    src = "format=yuv420p,setsar=1,fps=24"
    parts = [f"[{i}:v]{src},hwupload,{shaded.format(w=TW, h=TH)},hwdownload,format=yuv420p[t{i}]" for i in range(9)]
    ramp = f"min(1,max(0,(t-{GROW_AT})/{GROW_FOR}))"
    grow = f"scale=w='{TW}+{BW - TW}*{ramp}':h='{TH}+{BH - TH}*{ramp}':eval=frame[big]"
    big = f"hwupload,{shaded.format(w=BW, h=BH)},hwdownload,format=yuv420p"
    if category in SPLIT:
        parts += [f"[4:v]{src},split[a][b]",
                  f"[a]hwupload,{lp.format(w=BW, h=BH)},hwdownload,format=yuv420p,crop={BW // 2}:{BH}:0:0[left]",
                  f"[b]{big},crop={BW // 2}:{BH}:{BW // 2}:0[right]",
                  f"[left][right]hstack=inputs=2,drawbox=x={BW // 2 - 1}:y=0:w=3:h={BH}:color=white@0.9:t=fill,{grow}"]
    else:
        parts.append(f"[4:v]{src},{big},{grow}")
    layout = "|".join(f"{(i % 3) * TW}_{(i // 3) * TH}" for i in range(9))
    parts.append("".join(f"[t{i}]" for i in range(9)) + f"xstack=inputs=9:layout={layout}[wall]")
    parts.append(f"[wall][big]overlay=x='(W-w)/2':y='(H-h)/2':enable='gte(t,{GROW_AT})':eval=frame[out]")
    return ";".join(parts)


def run(args):
    r = subprocess.run([FFMPEG, "-hide_banner", "-v", "error", "-y"] + args, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stderr.strip()[-2000:])


def clip_paths(footage, size):
    return sorted(glob.glob(os.path.join(footage, f"clip*-{size}.mp4")),
                  key=lambda p: int(os.path.basename(p)[4:].split("-")[0]))


# ---- subcommands -----------------------------------------------------------------------------------------------

def fetch(footage, spec, pause=30):
    """Download each film's sources once (Wikimedia rate-limits quick or seeking requests)."""
    os.makedirs(os.path.join(footage, "src"), exist_ok=True)
    for name, film in spec["films"].items():
        for q, url in film["sources"].items():
            path = os.path.join(footage, "src", f"{name}-{q}.webm")
            if os.path.exists(path) and os.path.getsize(path):
                continue
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=120) as r, open(path + ".part", "wb") as f:
                shutil.copyfileobj(r, f)
            os.replace(path + ".part", path)
            print(f"fetched {name}-{q}")
            time.sleep(pause)


def cut(footage, spec):
    for n, clip in enumerate(spec["clips"], start=1):
        film = spec["films"][clip["film"]]
        vf = ",".join(x for x in (film.get("crop"), "setsar=1") if x)
        for q in film["sources"]:
            run(["-ss", str(clip["start"]), "-i", os.path.join(footage, "src", f"{clip['film']}-{q}.webm"),
                 "-t", str(spec["seconds"]), "-an", "-vf", vf, "-c:v", "libx264", "-crf", "12", "-preset", "fast",
                 "-pix_fmt", "yuv420p", os.path.join(footage, f"clip{n}-{clip['film']}-{q}.mp4")])
    print(f"cut {len(spec['clips'])} clips")


def wall(doc, corpus, footage, out, only=None):
    # Paths are resolved here: each render runs in its own working folder.
    corpus, footage, out = os.path.abspath(corpus), os.path.abspath(footage), os.path.abspath(out)
    os.makedirs(out, exist_ok=True)
    done = failed = 0
    for entry in doc["shaders"]:
        if only and entry["name"] != only:
            continue
        path = os.path.abspath(os.path.join(corpus, *entry["id"].split("/")))
        with open(path, "rb") as f:
            if hashlib.sha256(f.read()).hexdigest() != entry["download"]["sha256"]:
                print(f"SKIP {entry['name']}: the corpus file differs from the catalogue", file=sys.stderr)
                failed += 1
                continue
        target = os.path.abspath(os.path.join(out, entry["name"] + SUFFIX))
        cwd = os.getcwd()
        with tempfile.TemporaryDirectory() as work:
            shutil.copyfile(path, os.path.join(work, "shader.glsl"))
            os.chdir(work)
            try:
                run(["-init_hw_device", "vulkan"]
                    + inputs(entry["category"], clip_paths(footage, footage_size(entry["category"])))
                    + ["-filter_complex", graph(entry["category"]), "-map", "[out]", "-t", str(SECONDS),
                       "-c:v", "libx264", "-preset", "slow", "-crf", "28", "-pix_fmt", "yuv420p",
                       "-movflags", "+faststart", target])
                print(f"ok {entry['name']} ({os.path.getsize(target) // 1024} KB)")
                done += 1
            except (RuntimeError, ValueError) as e:
                print(f"FAILED {entry['name']}: {e}", file=sys.stderr)
                failed += 1
            finally:
                os.chdir(cwd)
    return done, failed


def manifest(previews, base_url):
    """{name: {"wall": {url, sha256, size}}} for every rendered clip."""
    out = {}
    for path in sorted(glob.glob(os.path.join(previews, "*" + SUFFIX))):
        name = os.path.basename(path)[: -len(SUFFIX)]
        data = open(path, "rb").read()
        out[name] = {"wall": {"url": f"{base_url.rstrip('/')}/{os.path.basename(path)}",
                              "sha256": hashlib.sha256(data).hexdigest(), "size": len(data)}}
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description="Wall previews for the shader catalogue.")
    sub = ap.add_subparsers(dest="command", required=True)
    p = sub.add_parser("fetch")
    p.add_argument("--footage", required=True)
    p = sub.add_parser("cut")
    p.add_argument("--footage", required=True)
    p = sub.add_parser("wall")
    for a in ("--catalogue", "--corpus", "--footage", "--out"):
        p.add_argument(a, required=True)
    p.add_argument("--only")
    p = sub.add_parser("manifest")
    for a in ("--previews", "--base-url", "--out"):
        p.add_argument(a, required=True)
    args = ap.parse_args(argv)
    try:
        if args.command in ("fetch", "cut"):
            spec = json.load(open(FOOTAGE_JSON, encoding="utf-8"))
            (fetch if args.command == "fetch" else cut)(args.footage, spec)
            return 0
        if args.command == "wall":
            doc = json.load(open(args.catalogue, encoding="utf-8"))
            done, failed = wall(doc, args.corpus, args.footage, args.out, args.only)
            print(f"rendered {done}, failed {failed}")
            return 0 if done and not failed else 1
        m = manifest(args.previews, args.base_url)
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps(m, indent=1) + "\n")
        print(f"wrote {len(m)} previews to {args.out}")
        return 0
    except (OSError, ValueError, RuntimeError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
