"""Unit tests for tools/previews.py (the wall previews). No ffmpeg, mpv or network needed."""
import hashlib
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.join(os.path.dirname(HERE), "tools")
sys.path.insert(0, TOOLS)
import previews as P  # noqa: E402


def test_subtle_shaders_get_a_before_after_split_and_looks_do_not():
    for cat in ("upscale", "sharpen", "denoise", "deband", "other"):
        g = P.graph(cat)
        assert "hstack=inputs=2" in g and "split[a][b]" in g, cat
        assert g.count("custom_shader_path=shader.glsl") == 10, cat      # nine tiles + the right half
    for cat in ("crt", "retro", "colour", "effect"):
        g = P.graph(cat)
        assert "hstack" not in g, cat
        assert g.count("custom_shader_path=shader.glsl") == 10, cat      # nine tiles + the grown tile


def test_the_wall_is_nine_tiles_and_the_centre_tile_grows():
    g = P.graph("colour")
    assert "xstack=inputs=9:layout=0_0|640_0|1280_0|0_360|640_360|1280_360|0_720|640_720|1280_720" in g
    assert "[4:v]" in g and "enable='gte(t,3.0)'" in g and "w=1280:h=720" in g


def test_inputs():
    life = P.inputs("crt", [])
    assert life.count("-i") == 9 and all(a.startswith("life=") for a in life[life.index("-i") + 1::6])
    clips = [f"clip{n}.mp4" for n in range(1, 10)]
    assert P.inputs("sharpen", clips)[-1] == "clip9.mp4"
    try:
        P.inputs("sharpen", clips[:8])
        raise AssertionError("expected ValueError")
    except ValueError as e:
        assert "need 9 480p clips" in str(e)


def test_footage_size_by_category():
    assert P.footage_size("upscale") == "240p"
    assert P.footage_size("sharpen") == P.footage_size("colour") == "480p"


def test_clip_paths_sort_numerically():
    with tempfile.TemporaryDirectory() as d:
        for n in (1, 2, 10, 9):
            open(os.path.join(d, f"clip{n}-bbb-480p.mp4"), "w").close()
        open(os.path.join(d, "clip3-bbb-240p.mp4"), "w").close()
        names = [os.path.basename(p) for p in P.clip_paths(d, "480p")]
        assert names == ["clip1-bbb-480p.mp4", "clip2-bbb-480p.mp4", "clip9-bbb-480p.mp4", "clip10-bbb-480p.mp4"]


def test_manifest():
    with tempfile.TemporaryDirectory() as d:
        for name, data in (("CAS", b"cas clip"), ("sCurve.hk", b"curve clip")):
            with open(os.path.join(d, name + P.SUFFIX), "wb") as f:
                f.write(data)
        m = P.manifest(d, "https://github.com/o/r/releases/download/catalogue-2026.12.03/")
        assert set(m) == {"CAS", "sCurve.hk"}
        assert m["sCurve.hk"]["wall"] == {
            "url": "https://github.com/o/r/releases/download/catalogue-2026.12.03/sCurve.hk.wall.mp4",
            "sha256": hashlib.sha256(b"curve clip").hexdigest(), "size": len(b"curve clip")}


def test_footage_json_is_complete():
    spec = json.load(open(P.FOOTAGE_JSON, encoding="utf-8"))
    assert len(spec["clips"]) >= 9
    for name, film in spec["films"].items():
        assert film["licence"] == "CC BY 3.0" and film["credit"] and film["page"].startswith("https://commons.")
        assert set(film["sources"]) == {"480p", "240p"}
    assert all(c["film"] in spec["films"] for c in spec["clips"])


def test_wall_finds_relative_footage_from_its_working_folder():
    # Each render runs in a temporary folder; a relative --footage must still find the clips.
    seen = []
    real_run = P.run
    P.run = lambda args: (seen.append(args), open(args[-1], "wb").close())   # ffmpeg's output: the last argument
    cwd = os.getcwd()
    try:
        with tempfile.TemporaryDirectory() as d:
            os.chdir(d)
            os.makedirs("footage")
            for n in range(1, 10):
                open(os.path.join("footage", f"clip{n}-bbb-480p.mp4"), "w").close()
            os.makedirs(os.path.join("corpus", "pack"))
            with open(os.path.join("corpus", "pack", "s.glsl"), "wb") as f:
                f.write(b"shader")
            doc = {"shaders": [{"name": "s", "id": "pack/s.glsl", "category": "sharpen",
                                "download": {"sha256": hashlib.sha256(b"shader").hexdigest()}}]}
            done, failed = P.wall(doc, "corpus", "footage", "out")
            assert (done, failed) == (1, 0)
            assert any(a.endswith("clip9-bbb-480p.mp4") for a in seen[0])
            os.chdir(cwd)
    finally:
        P.run = real_run
        os.chdir(cwd)


def test_runs_as_a_program():
    r = subprocess.run([sys.executable, os.path.join(TOOLS, "previews.py"), "--help"], capture_output=True, text=True)
    assert r.returncode == 0 and "manifest" in r.stdout


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
    print("ok")
