"""Unit tests for tools/shader_info.py (the shader picker's data). No mpv or network needed."""
import hashlib
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
TOOLS = os.path.join(os.path.dirname(HERE), "tools")
sys.path.insert(0, TOOLS)
import shader_info as S  # noqa: E402


def test_hash_is_hookdials():
    # The same values are asserted in tests/unit/test_info.lua against hookdial/reload.lua's hash.
    assert S.hookdial_hash(b"abc") == "0b885c8b6c793cb3"
    assert S.hookdial_hash(b"") == "0000150500001eef"
    assert S.hookdial_hash(b"\xff" * 5000) == "cee742fd6cf2afef"


def corpus_with(files):
    d = tempfile.mkdtemp()
    for rel, data in files.items():
        path = os.path.join(d, *rel.split("/"))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)
    return d


def cost(rel, data, cls):
    return {"name": os.path.splitext(os.path.basename(rel))[0], "file": rel, "class": cls,
            "sha256": hashlib.sha256(data.replace(b"\r\n", b"\n")).hexdigest()}


def test_build_keys_by_lf_text_and_adds_catalogue_descriptions():
    a, b, c = b"//!HOOK MAIN\r\n// a\r\n", b"//!HOOK MAIN\n// b\n", b"//!HOOK MAIN\n// c\n"
    corpus = corpus_with({"p/a.glsl": a, "p/b.hook": b, "q/c.glsl": c})
    costs = {"measured": {"gpu": "Some GPU", "date": "2026-12-01", "scenarios": {}},
             "shaders": [cost("p/a.glsl", a, "light"), cost("p/b.hook", b, "failed"), cost("q/c.glsl", c, "none")]}
    catalogue = {"version": "2026.12.02.2", "shaders": [{"id": "p/a.glsl", "description": "Sharpens"}]}
    doc, problems = S.build(costs, catalogue, corpus)
    assert problems == []
    assert doc["schema"] == 1 and doc["catalogue"] == "2026.12.02.2" and doc["measured"] == {
        "gpu": "Some GPU", "date": "2026-12-01"}
    key_a = S.hookdial_hash(a.replace(b"\r\n", b"\n"))                 # CRLF counts as LF
    assert doc["shaders"][key_a] == {"cost": "light", "desc": "Sharpens"}
    assert doc["shaders"][S.hookdial_hash(c)] == {"cost": "none"}
    assert S.hookdial_hash(b) not in doc["shaders"]                   # failed to measure, no description


def test_build_refuses_a_changed_or_missing_corpus_file():
    a = b"//!HOOK MAIN\n"
    corpus = corpus_with({"p/a.glsl": a + b"// edited\n"})
    costs = {"shaders": [cost("p/a.glsl", a, "light"), cost("p/gone.glsl", a, "light")]}
    catalogue = {"shaders": [{"id": "p/new.glsl", "description": "Not measured"}]}
    _, problems = S.build(costs, catalogue, corpus)
    assert any("sha256 differs" in p for p in problems) and any("missing" in p for p in problems)
    assert any("not in shader-costs.json" in p for p in problems)


def test_shipped_file_covers_the_catalogue():
    with open(os.path.join(REPO, "hookdial", "shader-info.json"), encoding="utf-8") as f:
        info = json.load(f)
    with open(os.path.join(REPO, "catalogue", "shader-catalogue.json"), encoding="utf-8") as f:
        catalogue = json.load(f)
    with open(os.path.join(REPO, "catalogue", "shader-costs.json"), encoding="utf-8") as f:
        costs = json.load(f)
    assert info["schema"] == 1 and info["catalogue"] == catalogue["version"]
    described = [v for v in info["shaders"].values() if "desc" in v]
    assert len(described) == len(catalogue["shaders"])
    measured = [e for e in costs["shaders"] if e.get("class") in S.CLASSES]
    assert len(info["shaders"]) == len(measured)


def test_runs_as_a_program():
    r = subprocess.run([sys.executable, os.path.join(TOOLS, "shader_info.py"), "--help"], capture_output=True,
                       text=True)
    assert r.returncode == 0 and "--corpus" in r.stdout


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
    print("ok")
