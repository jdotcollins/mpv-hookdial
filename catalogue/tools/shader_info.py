"""Write hookdial/shader-info.json: what the shader picker shows next to a file it recognises.

The picker (hookdial/main.lua) knows a shader by its text, as Tessera Wall does: the file's text with CRLF line
endings as LF, hashed with hookdial's own reload.hash (two 32-bit rolling hashes, plain arithmetic, so the Lua
side needs no bit library). This tool reads catalogue/shader-costs.json (GPU cost of 228 measured shaders) and
catalogue/shader-catalogue.json (descriptions of the curated ones), reads each measured file from the corpus
to compute that hash (checking it is the file that was measured: its LF text's sha256 must match), and writes:

    {"schema": 1, "catalogue": "<version>", "measured": {gpu, driver, mpv, vo, date},
     "hash": "...", "shaders": {"<16 hex>": {"cost": "light", "desc": "..."}}}

"cost" is light, medium, heavy or none (no GPU work in the measured cases); a shader that failed to measure has
no "cost". "desc" only for catalogue entries. Run after shader-costs.json or the catalogue changes:

    python catalogue/tools/shader_info.py --costs catalogue/shader-costs.json \\
        --catalogue catalogue/shader-catalogue.json --corpus tests/tmp/corpus --out hookdial/shader-info.json
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys

TWO32 = 4294967296
CLASSES = ("light", "medium", "heavy", "none")


def hookdial_hash(data: bytes) -> str:
    """hookdial/reload.lua's hash: 16 hex digits from two 32-bit rolling hashes over the bytes."""
    h1, h2 = 5381, 7919
    for b in data:
        h1 = (h1 * 33 + b) % TWO32
        h2 = (h2 * 65599 + b) % TWO32
    return f"{h1:08x}{h2:08x}"


def lf_text(path: str) -> bytes:
    with open(path, "rb") as f:
        return f.read().replace(b"\r\n", b"\n")


def build(costs: dict, catalogue: dict, corpus: str) -> tuple[dict, list[str]]:
    """The shader-info document, and the problems found (a missing or changed corpus file, a hash clash)."""
    descs = {e["id"]: e.get("description") for e in catalogue.get("shaders") or [] if isinstance(e, dict)}
    shaders, problems, seen = {}, [], {}
    for e in costs.get("shaders") or []:
        path = os.path.join(corpus, *e["file"].split("/"))
        try:
            text = lf_text(path)
        except OSError:
            problems.append(f"missing from the corpus: {e['file']}")
            continue
        if hashlib.sha256(text).hexdigest() != e["sha256"]:
            problems.append(f"not the measured file (sha256 differs): {e['file']}")
            continue
        key = hookdial_hash(text)
        if key in seen and seen[key] != e["sha256"]:
            problems.append(f"hash clash: {e['file']} and {seen[key]}")
            continue
        seen[key] = e["sha256"]
        info = {}
        if e.get("class") in CLASSES:
            info["cost"] = e["class"]
        if descs.get(e["file"]):
            info["desc"] = descs[e["file"]]
        if info:
            shaders[key] = info
    measured = costs.get("measured") or {}
    doc = {
        "schema": 1,
        "catalogue": catalogue.get("version"),
        "measured": {k: measured.get(k) for k in ("gpu", "driver", "mpv", "vo", "date") if measured.get(k)},
        "hash": "hookdial reload.hash of the file's text with CRLF line endings as LF",
        "shaders": dict(sorted(shaders.items())),
    }
    missing = [i for i in descs if descs[i] and not any(e["file"] == i for e in costs.get("shaders") or [])]
    problems += [f"catalogue entry not in shader-costs.json: {i}" for i in missing]
    return doc, problems


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Write hookdial/shader-info.json for the shader picker.")
    ap.add_argument("--costs", required=True)
    ap.add_argument("--catalogue", required=True)
    ap.add_argument("--corpus", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args(argv)
    with open(a.costs, encoding="utf-8") as f:
        costs = json.load(f)
    with open(a.catalogue, encoding="utf-8") as f:
        catalogue = json.load(f)
    doc, problems = build(costs, catalogue, a.corpus)
    for p in problems:
        print("error:", p, file=sys.stderr)
    if problems:
        return 1
    with open(a.out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(doc, f, indent=1, ensure_ascii=False)
        f.write("\n")
    print(f"wrote {len(doc['shaders'])} shaders to {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
