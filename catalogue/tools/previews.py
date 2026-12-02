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

For the READMEs (GitHub plays no video from a release, but shows images), after the catalogue is built:

    python catalogue/tools/previews.py thumbs --catalogue catalogue/shader-catalogue.json \\
        --corpus tests/tmp/corpus --footage tests/tmp/footage --out catalogue/previews
    python catalogue/tools/previews.py showcase --catalogue catalogue/shader-catalogue.json \\
        --corpus tests/tmp/corpus --footage tests/tmp/footage --font DejaVuSans-Bold.ttf \\
        --out catalogue/previews/showcase.webp
    python catalogue/tools/previews.py gallery --catalogue catalogue/shader-catalogue.json --readme catalogue/README.md

`thumbs` renders each entry's grown centre tile once more as a still, `showcase` a second of it each, joined
into one animated WebP labelled with the shader's names. Both show every look on footage split, the original
on the left and the shader on the right (colour and effect looks too, which the wall clips show whole), so the
change is visible without a clip. `gallery` rewrites the table of thumbnails in the README, between the gallery
markers, each linking to its clip.
"""
import argparse
import glob
import hashlib
import html
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse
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
THUMB_AT, THUMB_W = 4.5, 640
THUMB_REGION = "320:360:560:90"   # w:h:x:y of the grown tile shown before and after: the centre clip's subject
SHOW_FROM, SHOW_FOR, SHOW_W, SHOW_FPS = 4.0, 1.2, 640, 12
GALLERY_START, GALLERY_END = "<!-- gallery:start -->", "<!-- gallery:end -->"
GALLERY_COLUMNS, GALLERY_IMG_W = 2, 400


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


# The shader is read from shader.glsl in the working folder: ffmpeg's filter syntax cannot take a path with a
# drive letter's colon.
SRC = "format=yuv420p,setsar=1,fps=24"
LP = "libplacebo=w={w}:h={h}:upscaler=bilinear:downscaler=bilinear"
SHADED = LP + ":custom_shader_path=shader.glsl"
BIG = f"hwupload,{SHADED.format(w=BW, h=BH)},hwdownload,format=yuv420p"


def split_parts(head, out, left=f"{BW // 2}:{BH}:0:0", right=f"{BW // 2}:{BH}:{BW // 2}:0"):
    """Graph parts drawing the grown tile as the original (left) and the shader (right), both through libplacebo
    so they differ only by the shader. `head` labels and filters the source; `out` labels the result. `left` and
    `right` are the crop of each (w:h:x:y, the same w and h): by default the two halves, a wipe."""
    w, h = left.split(":")[:2]
    return [f"{head},split[a][b]",
            f"[a]hwupload,{LP.format(w=BW, h=BH)},hwdownload,format=yuv420p,crop={left}[left]",
            f"[b]{BIG},crop={right}[right]",
            f"[left][right]hstack=inputs=2,drawbox=x={int(w) - 1}:y=0:w=3:h={h}:color=white@0.9:t=fill[{out}]"]


def graph(category):
    """The filter graph for one wall clip."""
    parts = [f"[{i}:v]{SRC},hwupload,{SHADED.format(w=TW, h=TH)},hwdownload,format=yuv420p[t{i}]" for i in range(9)]
    ramp = f"min(1,max(0,(t-{GROW_AT})/{GROW_FOR}))"
    grow = f"scale=w='{TW}+{BW - TW}*{ramp}':h='{TH}+{BH - TH}*{ramp}':eval=frame[big]"
    if category in SPLIT:
        parts += split_parts(f"[4:v]{SRC}", "split") + [f"[split]{grow}"]
    else:
        parts.append(f"[4:v]{SRC},{BIG},{grow}")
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


def shader_file(entry, corpus):
    """The entry's file in the corpus, checked against the catalogue's sha256."""
    path = os.path.abspath(os.path.join(corpus, *entry["id"].split("/")))
    with open(path, "rb") as f:
        if hashlib.sha256(f.read()).hexdigest() != entry["download"]["sha256"]:
            raise ValueError(f"{entry['name']}: the corpus file differs from the catalogue")
    return path


def wall(doc, corpus, footage, out, only=None):
    # Paths are resolved here: each render runs in its own working folder.
    corpus, footage, out = os.path.abspath(corpus), os.path.abspath(footage), os.path.abspath(out)
    os.makedirs(out, exist_ok=True)
    done = failed = 0
    for entry in doc["shaders"]:
        if only and entry["name"] != only:
            continue
        try:
            path = shader_file(entry, corpus)
        except ValueError as e:
            print(f"SKIP {e}", file=sys.stderr)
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


KINDS = {"wall": SUFFIX, "tuning": ".tuning.mp4"}   # tools/tuning.py writes the tuning clips


def manifest(previews, base_url):
    """{name: {"wall"|"tuning": {url, sha256, size}}} for every clip in the folder or folders `previews`."""
    out = {}
    for folder in [previews] if isinstance(previews, str) else previews:
        for kind, suffix in KINDS.items():
            for path in sorted(glob.glob(os.path.join(folder, "*" + suffix))):
                file = os.path.basename(path)
                data = open(path, "rb").read()
                out.setdefault(file[: -len(suffix)], {})[kind] = {
                    "url": f"{base_url.rstrip('/')}/{file}", "sha256": hashlib.sha256(data).hexdigest(),
                    "size": len(data)}
    return out


def grown_source(category, footage):
    """ffmpeg input arguments for the centre tile's source: the wall's fifth tile."""
    if category in GENERATED:
        return ["-f", "lavfi", "-i", life(5)]
    clips = clip_paths(footage, footage_size(category))
    if len(clips) < 5:
        raise ValueError(f"need 5 {footage_size(category)} clips, found {len(clips)}")
    return ["-i", clips[4]]


def grown_graph(category, start, seconds, after, region=None):
    """The grown centre tile alone, from `start` for `seconds`, then the filters `after`. Unlike the wall clip,
    every look on footage (colour and effect too) is shown as a wipe, original left and shader right. With
    `region` (w:h:x:y), every category instead shows that region twice, before and after, side by side."""
    head = f"[0:v]{SRC},trim=start={start}:duration={seconds},setpts=PTS-STARTPTS"
    if region:
        return ";".join(split_parts(head, "g", left=region, right=region) + [f"[g]{after}[out]"])
    if category in GENERATED:
        return f"{head},{BIG},{after}[out]"
    return ";".join(split_parts(head, "g") + [f"[g]{after}[out]"])


def previewed(doc):
    return [e for e in doc["shaders"] if "wall" in e.get("previews", {})]


def _render_each(entries, corpus, work, each):
    """Copy each entry's checked shader into `work` as shader.glsl and call each(i, entry) there."""
    for i, entry in enumerate(entries):
        shutil.copyfile(shader_file(entry, corpus), os.path.join(work, "shader.glsl"))
        each(i, entry)


def _in_work(fn, *copies):
    """Run fn(work) inside a fresh working folder holding `copies` ((source, name) pairs)."""
    cwd = os.getcwd()
    with tempfile.TemporaryDirectory() as work:
        for src, name in copies:
            shutil.copyfile(src, os.path.join(work, name))
        os.chdir(work)
        try:
            return fn(work)
        finally:
            os.chdir(cwd)


def thumbs(doc, corpus, footage, out):
    """One JPEG per previewed entry: the same region of the grown tile before (left) and after (right) the shader,
    close enough that sharpening and upscaling show at gallery size."""
    corpus, footage, out = os.path.abspath(corpus), os.path.abspath(footage), os.path.abspath(out)
    os.makedirs(out, exist_ok=True)
    entries = previewed(doc)

    def each(i, entry):
        run(["-init_hw_device", "vulkan"] + grown_source(entry["category"], footage)
            + ["-filter_complex", grown_graph(entry["category"], THUMB_AT, 0.5, f"scale={THUMB_W}:-2", THUMB_REGION),
               "-map", "[out]", "-frames:v", "1", "-q:v", "3", os.path.join(out, entry["name"] + ".jpg")])

    _in_work(lambda work: _render_each(entries, corpus, work, each))
    return len(entries)


def showcase(doc, corpus, footage, font, out):
    """A second of each previewed entry's grown tile, in catalogue order and labelled, as one looping animated WebP."""
    entries = previewed(doc)
    if not entries:
        raise ValueError("no previews to join")
    corpus, footage, out = os.path.abspath(corpus), os.path.abspath(footage), os.path.abspath(out)
    os.makedirs(os.path.dirname(out), exist_ok=True)

    def each(i, entry):
        with open(f"label{i}.txt", "w", encoding="utf-8") as f:
            f.write(entry["name"])
        label = (f"drawtext=textfile=label{i}.txt:fontfile=font.ttf:fontsize=22:fontcolor=white:"
                 "box=1:boxcolor=black@0.6:boxborderw=6:x=10:y=h-th-16")
        run(["-init_hw_device", "vulkan"] + grown_source(entry["category"], footage)
            + ["-filter_complex", grown_graph(entry["category"], SHOW_FROM, SHOW_FOR, f"scale={SHOW_W}:-2,{label}"),
               "-map", "[out]", "-an", "-c:v", "libx264", "-crf", "12", "-pix_fmt", "yuv420p", f"part{i}.mp4"])

    def render(work):
        _render_each(entries, corpus, work, each)
        with open("parts.txt", "w", encoding="utf-8") as f:
            f.writelines(f"file part{i}.mp4\n" for i in range(len(entries)))
        run(["-f", "concat", "-i", "parts.txt", "-vf", f"fps={SHOW_FPS}", "-c:v", "libwebp_anim", "-loop", "0",
             "-quality", "60", "-compression_level", "6", out])

    _in_work(render, (os.path.abspath(font), "font.ttf"))
    return len(entries)


def gallery_html(doc, thumbs_dir="previews"):
    """An HTML table of thumbnails, each linking to its clip, with name, category and cost class."""
    cells = []
    for entry in doc["shaders"]:
        wall = entry.get("previews", {}).get("wall")
        if not wall:
            continue
        name = html.escape(entry["name"])
        img = f"{thumbs_dir}/{urllib.parse.quote(entry['name'])}.jpg"
        cost = (entry.get("cost") or {}).get("class") or "not measured"
        cells.append(f'<td align="center"><a href="{html.escape(wall["url"])}"><img src="{img}" width="{GALLERY_IMG_W}" '
                     f'alt="{name}"></a><br><b>{name}</b><br>{html.escape(entry["category"])} · {html.escape(cost)}</td>')
    rows = ["<tr>" + "".join(cells[i:i + GALLERY_COLUMNS]) + "</tr>" for i in range(0, len(cells), GALLERY_COLUMNS)]
    return "<table>\n" + "\n".join(rows) + "\n</table>"


def replace_gallery(text, table):
    start, end = text.find(GALLERY_START), text.find(GALLERY_END)
    if start < 0 or end < start:
        raise ValueError(f"the README needs {GALLERY_START} and {GALLERY_END} lines")
    return text[: start + len(GALLERY_START)] + "\n" + table + "\n" + text[end:]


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
    p.add_argument("--previews", required=True, action="append", help="a folder of clips; repeat for several")
    for a in ("--base-url", "--out"):
        p.add_argument(a, required=True)
    p = sub.add_parser("thumbs")
    for a in ("--catalogue", "--corpus", "--footage", "--out"):
        p.add_argument(a, required=True)
    p = sub.add_parser("showcase")
    for a in ("--catalogue", "--corpus", "--footage", "--font", "--out"):
        p.add_argument(a, required=True)
    p = sub.add_parser("gallery")
    for a in ("--catalogue", "--readme"):
        p.add_argument(a, required=True)
    args = ap.parse_args(argv)
    try:
        if args.command in ("thumbs", "showcase", "gallery"):
            doc = json.load(open(args.catalogue, encoding="utf-8"))
            if args.command == "thumbs":
                print(f"wrote {thumbs(doc, args.corpus, args.footage, args.out)} thumbnails to {args.out}")
            elif args.command == "showcase":
                n = showcase(doc, args.corpus, args.footage, args.font, args.out)
                print(f"joined {n} previews into {args.out}")
            else:
                text = open(args.readme, encoding="utf-8").read()
                with open(args.readme, "w", encoding="utf-8", newline="\n") as f:
                    f.write(replace_gallery(text, gallery_html(doc)))
                print(f"updated the gallery in {args.readme}")
            return 0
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
