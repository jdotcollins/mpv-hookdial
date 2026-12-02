"""Tuning previews for the shader catalogue: hookdial's menu on screen, one slider moved across its range.

A real mpv window runs hookdial from this repository (--no-config, so nothing of the user's is loaded) with one
catalogue shader on the centre clip of the wall previews, paused at the same frame (Game of Life for crt and
retro). Over JSON IPC the tool opens the menu, moves the selection to the value named in curation.json with the
menu's own keys, steps it to `to`, then to `from`, then back to its default, and screenshots the window, OSD
included, after every step. The frames become a short clip.

    python catalogue/tools/tuning.py describe --catalogue catalogue/shader-catalogue.json --corpus tests/tmp/corpus
    python catalogue/tools/tuning.py plan --catalogue catalogue/shader-catalogue.json --curation catalogue/curation.json \\
        --corpus tests/tmp/corpus
    python catalogue/tools/tuning.py capture --catalogue catalogue/shader-catalogue.json \\
        --curation catalogue/curation.json --corpus tests/tmp/corpus --footage tests/tmp/footage --out tests/tmp/tuning

`describe` and `plan` run mpv without a window (--vo=null): `describe` lists every value hookdial shows for each
entry, `plan` checks each curation `tuning` entry against them and prints the key presses `capture` would send.
`capture` opens a window and so needs someone at the computer who agreed to it. MPV= picks the mpv; FFMPEG= the
ffmpeg that joins the frames.

A curation entry's `tuning`: {"value": NAME, "from": X, "to": Y}, with an optional "size" (fine, normal or
coarse; by default the finest that crosses each leg in at most 25 presses). NAME must be a value the menu shows
(a shader's #defines are hidden when it has //!PARAM values). Entries without one get no tuning clip.
"""
import argparse
import json
import math
import os
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import previews  # noqa: E402  (footage choice, Game of Life source, the checked shader file)

MPV = os.environ.get("MPV", "mpv")
FFMPEG = os.environ.get("FFMPEG", "ffmpeg")
W, H = 1280, 720
FRAME_AT = previews.THUMB_AT       # the same moment as the thumbnails
HOLD = 0.12                        # seconds each step stays on screen in the clip
END_HOLD = 1.0                     # and the first and last frames
MAX_LEG = 25                       # presses per leg when the size is chosen for the curator
MAX_STEPS = 60                     # per leg with a size given; a range needing more is a curation mistake
SETTLE = 0.15                      # seconds after a value is published before the screenshot
SIZES = ("fine", "normal", "coarse")
SUFFIX = ".tuning.mp4"


class IPCError(RuntimeError):
    pass


class MPV_IPC:
    """A minimal mpv JSON IPC client: one request at a time, events skipped."""

    def __init__(self, path, timeout=20):
        deadline = time.monotonic() + timeout
        while True:
            try:
                if os.name == "nt":
                    self._f = open(path, "r+b", buffering=0)
                    self._write, self._readline = self._f.write, self._f.readline
                else:
                    s = socket.socket(socket.AF_UNIX)
                    s.connect(path)
                    self._f = s.makefile("rwb", buffering=0)
                    self._write, self._readline = s.sendall, self._f.readline
                break
            except OSError:
                if time.monotonic() > deadline:
                    raise IPCError(f"mpv did not open its IPC server at {path}")
                time.sleep(0.1)
        self._id = 0

    def command(self, *args):
        self._id += 1
        self._write((json.dumps({"command": list(args), "request_id": self._id}) + "\n").encode())
        while True:
            line = self._readline()
            if not line:
                raise IPCError("mpv closed the IPC connection")
            msg = json.loads(line)
            if msg.get("request_id") == self._id:
                if msg.get("error") != "success":
                    raise IPCError(f"{args[0]} {args[1:]}: {msg.get('error')}")
                return msg.get("data")

    def get(self, prop, default=None):
        try:
            return self.command("get_property", prop)
        except IPCError:
            return default

    def wait(self, check, what, timeout=20, every=0.05):
        deadline = time.monotonic() + timeout
        while True:
            value = check()
            if value:
                return value
            if time.monotonic() > deadline:
                raise IPCError(f"timed out waiting for {what}")
            time.sleep(every)

    def close(self):
        try:
            self._f.close()
        except OSError:
            pass


def ipc_path():
    name = f"hookdial-tuning-{os.getpid()}"
    return rf"\\.\pipe\{name}" if os.name == "nt" else os.path.join(tempfile.gettempdir(), name + ".sock")


def mpv_args(ipc, window, source):
    """mpv's command line: nothing of the user's config, hookdial from this repository."""
    args = [MPV, "--no-config", "--msg-level=all=warn", f"--input-ipc-server={ipc}", "--idle=yes", "--pause",
            "--ao=null", "--osc=no", "--keep-open=always", f"--script={os.path.join(REPO, 'hookdial')}",
            "--loop-file=inf"]
    if window:
        args += ["--vo=gpu-next", f"--geometry={W}x{H}", "--autofit-larger=100%x100%", "--no-border",
                 "--force-window=yes", "--keepaspect-window=no", "--screenshot-format=png"]
    else:
        args += ["--vo=null"]
    return args + [source] if source else args


def published(ipc, source):
    """hookdial's published shader entry for `source` once its values are known, else None."""
    for s in ipc.get("user-data/hookdial/shaders", []) or []:
        if os.path.normcase(os.path.abspath(s.get("source", ""))) == os.path.normcase(os.path.abspath(source)):
            return s if "values" in s else None
    return None


def load_shader(ipc, path, timeout=20):
    ipc.command("set_property", "glsl-shaders", [path])
    return ipc.wait(lambda: published(ipc, path), f"hookdial to publish {os.path.basename(path)}", timeout)


def start_hookdial(ipc):
    ipc.wait(lambda: ipc.get("user-data/hookdial/api_version"), "hookdial to start")
    ipc.command("script-message-to", "hookdial", "publish", "on")


def find_value(values, name):
    for i, v in enumerate(values):
        if v["name"] == name:
            return i, v
    raise ValueError(f"no value named {name!r}; there are: {', '.join(v['name'] for v in values)}")


def visible(values):
    """The values hookdial's menu shows, in order, with its default `defines=auto`: a shader's #defines only
    when it has no //!PARAM (model.lua, _visible)."""
    params = [v for v in values if v["kind"] == "param"]
    return params or list(values)


def step_sizes(v):
    """hookdial's fine, normal and coarse steps for a value (model.lua, make_value)."""
    if "enum" in v:
        return {"fine": 1, "normal": 1, "coarse": 1}
    lo, hi = v.get("min"), v.get("max")
    if v["type"] != "float":
        coarse = max(1, math.floor((hi - lo) / 10 + 0.5)) if lo is not None and hi is not None else 10
        return {"fine": 1, "normal": 1, "coarse": coarse}
    if lo is not None and hi is not None and hi > lo:
        normal = (hi - lo) / 100
    else:
        d = abs(v.get("default") or 0)
        normal = 10 ** (math.floor(math.log10(d) + 1e-9) - 1) if d > 0 else 0.01
    return {"fine": normal / 10, "normal": normal, "coarse": normal * 10}


def leg_steps(v, t, size):
    """Key presses for each leg of the sweep at `size`."""
    step, at, out = step_sizes(v)[size], position(v, v["default"]), []
    for target, _ in legs(v, t):
        p = position(v, target)
        out.append(math.ceil(abs(p - at) / step - 1e-9))
        at = p
    return out


def choose_size(v, t):
    """The curation's size, or the finest whose longest leg takes at most MAX_LEG presses."""
    if "size" in t:
        if t["size"] not in SIZES:
            raise ValueError(f"tuning size {t['size']!r} is not one of {', '.join(SIZES)}")
        if max(leg_steps(v, t, t["size"]) or [0]) > MAX_STEPS:
            raise ValueError(f"{t['value']}: more than {MAX_STEPS} {t['size']} steps in one leg")
        return t["size"]
    for size in SIZES:
        if max(leg_steps(v, t, size) or [0]) <= MAX_LEG:
            return size
    raise ValueError(f"{t['value']}: even coarse steps take more than {MAX_LEG} presses; narrow the range")


def recompiles(v):
    """Whether changing the value rewrites the shader (a #define, or a //!PARAM of type define)."""
    return v["kind"] == "define" or v["type"] == "define"


def check_tuning(t, values):
    """The curation `tuning` against the values the menu shows; returns (row among them, value record, size)."""
    for key in ("value", "from", "to"):
        if key not in t:
            raise ValueError(f"tuning needs {key!r}")
    shown = visible(values)
    if t["value"] not in {v["name"] for v in shown}:
        find_value(values, t["value"])          # names the shown values when there is no such value at all
        raise ValueError(f"{t['value']} is hidden in the menu (a #define of a shader with //!PARAM values)")
    i, v = find_value(shown, t["value"])
    if "enum" in v:
        names = v["enum"]
        for end in ("from", "to"):
            if t[end] not in names:
                raise ValueError(f"{t['value']}: {t[end]!r} is not one of {', '.join(names)}")
    else:
        for end in ("from", "to"):
            if not isinstance(t[end], (int, float)):
                raise ValueError(f"{t['value']}: {end} must be a number")
            lo, hi = v.get("min"), v.get("max")
            if (lo is not None and t[end] < lo) or (hi is not None and t[end] > hi):
                raise ValueError(f"{t['value']}: {end} {t[end]} is outside {lo}..{hi}")
    return i, v, choose_size(v, t)


def position(v, value):
    """A comparable position of `value` on the slider (an ENUM's index, else the number)."""
    return v["enum"].index(value) if "enum" in v else value


def keys_to_select(row):
    """Menu keys that move the selection from the top to the row-th value of the first shader. The shader's own
    row comes first, so the n-th value is n Downs below Home."""
    return ["Home"] + ["Down"] * (row + 1)


def adjust_key(direction, size):
    base = "Right" if direction > 0 else "Left"
    return {"fine": "Ctrl+", "normal": "", "coarse": "Shift+"}[size] + base


def legs(v, t):
    """(target, direction) for each leg of the sweep: to `to`, to `from`, back to the default."""
    out, at = [], position(v, v["default"])
    for target in (t["to"], t["from"], v["default"]):
        p = position(v, target)
        if p != at:
            out.append((target, 1 if p > at else -1))
            at = p
    return out


def reached(v, current, target, direction):
    c, p = position(v, current), position(v, target)
    return c >= p if direction > 0 else c <= p


def current(ipc, source, name):
    """(value, path in glsl-shaders) as hookdial publishes them, or (None, None)."""
    s = published(ipc, source)
    return (find_value(s["values"], name)[1]["value"], s.get("path")) if s else (None, None)


def capture_entry(ipc, entry, t, shader, frames, log=print):
    """Drive the menu for one entry and write frames; returns the frame count."""
    s = load_shader(ipc, shader)
    if s.get("status"):
        raise ValueError(f"{entry['name']}: hookdial reports {s['status']}: {s.get('message')}")
    row, v, size = check_tuning(t, s["values"])
    ipc.command("script-message-to", "hookdial", "reset", s["name"])
    ipc.command("script-message-to", "hookdial", "open")
    ipc.wait(lambda: ipc.get("user-data/hookdial/open"), "the menu to open")
    for key in keys_to_select(row):
        ipc.command("keypress", key)
    time.sleep(SETTLE)
    n = 0

    def shot(hold):
        nonlocal n
        time.sleep(SETTLE)
        path = os.path.join(frames, f"f{n:04d}.png")
        ipc.command("screenshot-to-file", path, "window")
        with open(os.path.join(frames, "list.txt"), "a", encoding="utf-8") as f:
            f.write(f"file f{n:04d}.png\nduration {hold}\n")
        n += 1

    shot(END_HOLD)
    for target, direction in legs(v, t):
        for _ in range(MAX_STEPS):
            before, path = current(ipc, shader, t["value"])
            if reached(v, before, target, direction):
                break
            ipc.command("keypress", adjust_key(direction, size))
            ipc.wait(lambda: current(ipc, shader, t["value"])[0] != before,
                     f"{t['value']} to move from {before} (is the right row selected?)", timeout=10)
            if recompiles(v):
                # hookdial applies a #define after recompile_delay, by putting a rewritten copy in glsl-shaders.
                ipc.wait(lambda: current(ipc, shader, t["value"])[1] not in (None, path),
                         f"hookdial to apply {t['value']}", timeout=10)
            shot(HOLD)
        else:
            raise ValueError(f"{entry['name']}: {t['value']} did not reach {target} in {MAX_STEPS} {size} steps")
    shot(END_HOLD)
    ipc.command("script-message-to", "hookdial", "close")
    log(f"  {entry['name']}: {t['value']} {v['default']} -> {t['to']} -> {t['from']} -> back, {n} frames")
    return n


def source_for(category, footage):
    """What mpv plays for this category: the wall's centre clip, or its Game of Life tile."""
    if category in previews.GENERATED:
        return "av://lavfi:" + previews.life(5)
    clips = previews.clip_paths(footage, previews.footage_size(category))
    if len(clips) < 5:
        raise ValueError(f"need 5 {previews.footage_size(category)} clips, found {len(clips)}")
    return clips[4]


def tunings(doc, curation):
    """(catalogue entry, tuning) for each catalogue entry whose curation entry has one."""
    by_file = {c["file"]: c for c in curation["entries"]}
    return [(e, by_file[e["id"]]["tuning"]) for e in doc["shaders"] if "tuning" in by_file.get(e["id"], {})]


def run_mpv(window, source, body):
    path = ipc_path()
    proc = subprocess.Popen(mpv_args(path, window, source), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                            stderr=subprocess.PIPE, text=True)
    ipc = None
    try:
        ipc = MPV_IPC(path)
        start_hookdial(ipc)
        return body(ipc)
    finally:
        if ipc:
            try:
                ipc.command("quit")
            except (IPCError, OSError):
                pass
            ipc.close()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()


# ---- subcommands -----------------------------------------------------------------------------------------------

def describe(doc, corpus, out=sys.stdout):
    def body(ipc):
        for entry in doc["shaders"]:
            s = load_shader(ipc, previews.shader_file(entry, os.path.abspath(corpus)))
            print(f"{entry['name']} ({entry['category']}){' ' + s['status'] if s.get('status') else ''}", file=out)
            for v in s["values"]:
                rng = f"{v.get('min')}..{v.get('max')}" if "enum" not in v else "|".join(v["enum"])
                print(f"  {v['kind']:6} {v['name']:24} {v['type']:5} default {v['default']!s:8} {rng}"
                      f"{'  - ' + v['desc'] if v.get('desc') else ''}", file=out)
    run_mpv(False, "av://lavfi:testsrc=size=640x360:rate=24", body)


def plan(doc, curation, corpus, out=sys.stdout):
    """Check every tuning against hookdial's values; returns the number of problems."""
    problems = []

    def body(ipc):
        for entry, t in tunings(doc, curation):
            s = load_shader(ipc, previews.shader_file(entry, os.path.abspath(corpus)))
            try:
                row, v, size = check_tuning(t, s["values"])
            except ValueError as e:
                problems.append(f"{entry['name']}: {e}")
                continue
            steps = ", ".join(f"{n} x {adjust_key(d, size)} to {target}"
                              for n, (target, d) in zip(leg_steps(v, t, size), legs(v, t)))
            print(f"{entry['name']}: {t['value']} (default {v['default']}): row {row + 1}, {steps}", file=out)
    run_mpv(False, "av://lavfi:testsrc=size=640x360:rate=24", body)
    covered = {e["name"] for e, _ in tunings(doc, curation)}
    for entry in doc["shaders"]:
        if entry["name"] not in covered:
            print(f"{entry['name']}: no tuning (no clip)", file=out)
    for p in problems:
        print("PROBLEM " + p, file=out)
    return len(problems)


def capture(doc, curation, corpus, footage, out, only=None):
    corpus, footage, out = os.path.abspath(corpus), os.path.abspath(footage), os.path.abspath(out)
    os.makedirs(out, exist_ok=True)
    done = failed = 0
    for entry, t in tunings(doc, curation):
        if only and entry["name"] != only:
            continue
        with tempfile.TemporaryDirectory() as frames:
            try:
                shader = previews.shader_file(entry, corpus)
                source = source_for(entry["category"], footage)

                def body(ipc):
                    ipc.command("seek", FRAME_AT, "absolute+exact")
                    ipc.wait(lambda: (ipc.get("time-pos") or 0) >= FRAME_AT - 0.05, "the seek")
                    return capture_entry(ipc, entry, t, shader, frames)
                run_mpv(True, source, body)
                target = os.path.join(out, entry["name"] + SUFFIX)
                r = subprocess.run([FFMPEG, "-hide_banner", "-v", "error", "-y", "-f", "concat", "-safe", "0",
                                    "-i", os.path.join(frames, "list.txt"), "-vf", f"fps=24,scale={W}:{H},format=yuv420p",
                                    "-c:v", "libx264", "-preset", "slow", "-crf", "24", "-movflags", "+faststart", target],
                                   capture_output=True, text=True)
                if r.returncode:
                    raise RuntimeError(r.stderr.strip()[-2000:])
                done += 1
            except (ValueError, RuntimeError, IPCError, OSError) as e:
                print(f"FAILED {entry['name']}: {e}", file=sys.stderr)
                failed += 1
    return done, failed


def main(argv=None):
    ap = argparse.ArgumentParser(description="Tuning previews: hookdial moving one slider of each shader.")
    sub = ap.add_subparsers(dest="command", required=True)
    p = sub.add_parser("describe")
    for a in ("--catalogue", "--corpus"):
        p.add_argument(a, required=True)
    p = sub.add_parser("plan")
    for a in ("--catalogue", "--curation", "--corpus"):
        p.add_argument(a, required=True)
    p = sub.add_parser("capture")
    for a in ("--catalogue", "--curation", "--corpus", "--footage", "--out"):
        p.add_argument(a, required=True)
    p.add_argument("--only")
    args = ap.parse_args(argv)
    try:
        doc = json.load(open(args.catalogue, encoding="utf-8"))
        if args.command == "describe":
            describe(doc, args.corpus)
            return 0
        curation = json.load(open(args.curation, encoding="utf-8"))
        if args.command == "plan":
            return 1 if plan(doc, curation, args.corpus) else 0
        done, failed = capture(doc, curation, args.corpus, args.footage, args.out, args.only)
        print(f"captured {done}, failed {failed}")
        return 0 if done and not failed else 1
    except (OSError, ValueError, IPCError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
