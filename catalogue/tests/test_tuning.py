"""Unit tests for tools/tuning.py (the tuning previews). No mpv, ffmpeg or window: a fake mpv with a fake
hookdial menu stands in for the IPC connection."""
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "tools"))
import tuning as T  # noqa: E402

CAS = [{"kind": "param", "name": "Sharpness", "type": "float", "value": 0.0, "default": 0.0, "min": 0.0, "max": 1.0},
       {"kind": "define", "name": "HIDDEN", "type": "int", "value": 1, "default": 1}]
LOTTES = [{"kind": "define", "name": "HARD_SCAN", "type": "float", "value": -8.0, "default": -8.0},
          {"kind": "define", "name": "SHADOW_MASK", "type": "int", "value": 2, "default": 2}]


def test_visible_follows_the_menu():
    assert [v["name"] for v in T.visible(CAS)] == ["Sharpness"]
    assert [v["name"] for v in T.visible(LOTTES)] == ["HARD_SCAN", "SHADOW_MASK"]


def test_step_sizes_match_hookdial():
    assert T.step_sizes(CAS[0]) == {"fine": 0.001, "normal": 0.01, "coarse": 0.1}
    s = T.step_sizes(LOTTES[0])                                   # unranged -8: one decimal below its magnitude
    assert abs(s["normal"] - 0.1) < 1e-12 and abs(s["coarse"] - 1) < 1e-12
    assert T.step_sizes(LOTTES[1]) == {"fine": 1, "normal": 1, "coarse": 10}
    assert T.step_sizes({"type": "float", "default": 0})["normal"] == 0.01
    assert T.step_sizes({"enum": ["A", "B"], "type": "int"})["coarse"] == 1


def test_legs_and_size():
    t = {"value": "HARD_SCAN", "from": -16.0, "to": -2.0}
    assert T.legs(LOTTES[0], t) == [(-2.0, 1), (-16.0, -1), (-8.0, 1)]
    assert T.leg_steps(LOTTES[0], t, "coarse") == [6, 14, 8]
    assert T.choose_size(LOTTES[0], t) == "coarse"                # normal would take 60 and 140 presses
    assert T.legs(CAS[0], {"value": "Sharpness", "from": 0.0, "to": 1.0}) == [(1.0, 1), (0.0, -1)]
    assert T.choose_size(CAS[0], {"value": "Sharpness", "from": 0.0, "to": 1.0, "size": "coarse"}) == "coarse"
    try:
        T.choose_size(CAS[0], {"value": "Sharpness", "from": 0.0, "to": 1.0, "size": "normal"})   # 100 presses
        raise AssertionError("expected ValueError")
    except ValueError as e:
        assert "more than 60 normal steps" in str(e)
    try:
        T.choose_size(LOTTES[1], {"value": "SHADOW_MASK", "from": 0, "to": 900})
        raise AssertionError("expected ValueError")
    except ValueError as e:
        assert "narrow the range" in str(e)


def test_check_tuning():
    assert T.check_tuning({"value": "Sharpness", "from": 0.0, "to": 1.0}, CAS)[:2] == (0, CAS[0])
    assert T.check_tuning({"value": "SHADOW_MASK", "from": 0, "to": 4}, LOTTES)[0] == 1
    for t, msg in (({"value": "HIDDEN", "from": 0, "to": 1}, "hidden in the menu"),
                   ({"value": "Nope", "from": 0, "to": 1}, "there are: Sharpness, HIDDEN"),
                   ({"value": "Sharpness", "from": 0.0, "to": 2.0}, "outside 0.0..1.0"),
                   ({"value": "Sharpness", "to": 1.0}, "needs 'from'")):
        try:
            T.check_tuning(t, CAS)
            raise AssertionError(f"expected ValueError for {t}")
        except ValueError as e:
            assert msg in str(e), (msg, str(e))
    enum = [{"kind": "param", "name": "mask", "type": "int", "enum": ["NONE", "SLOT"], "value": "NONE",
             "default": "NONE"}]
    assert T.check_tuning({"value": "mask", "from": "NONE", "to": "SLOT"}, enum)[2] == "fine"


def test_keys():
    assert T.keys_to_select(0) == ["Home", "Down"]                # the shader's own row comes first
    assert T.adjust_key(1, "coarse") == "Shift+Right" and T.adjust_key(-1, "fine") == "Ctrl+Left"


def test_tunings_pairs_catalogue_and_curation():
    doc = {"shaders": [{"id": "a/x.glsl", "name": "x"}, {"id": "a/y.glsl", "name": "y"}]}
    cur = {"entries": [{"file": "a/x.glsl"}, {"file": "a/y.glsl", "tuning": {"value": "V", "from": 0, "to": 1}}]}
    assert [(e["name"], t["value"]) for e, t in T.tunings(doc, cur)] == [("y", "V")]


def test_mpv_runs_without_the_users_config():
    args = T.mpv_args("pipe", True, "clip.mp4")
    assert "--no-config" in args and "--vo=gpu-next" in args and args[-1] == "clip.mp4"
    assert any(a.startswith("--script=") and a.endswith("hookdial") for a in args)
    assert "--vo=null" in T.mpv_args("pipe", False, None)


class FakeMPV:
    """hookdial's published state and menu, just enough for capture_entry."""

    def __init__(self, source, values):
        self.source, self.values, self.selected, self.path_n = source, [dict(v) for v in values], 0, 0
        self.keys, self.shots, self.opened, self.broken_down = [], [], False, False

    def entry(self):
        return {"name": "s", "source": self.source, "path": f"copy{self.path_n}", "values": self.values}

    def command(self, *args):
        name = args[0]
        if name == "get_property":
            return {"user-data/hookdial/shaders": [self.entry()], "user-data/hookdial/open": self.opened}.get(args[1])
        if name == "script-message-to":
            self.opened = {"open": True, "close": False}.get(args[2], self.opened)
        elif name == "keypress":
            key = args[1]
            self.keys.append(key)
            if key == "Home":
                self.selected = 0
            elif key == "Down":
                self.selected += 0 if self.broken_down else 1
            elif self.selected > 0:                              # row 0 is the shader's own row
                v = T.visible(self.values)[self.selected - 1]
                size = "coarse" if key.startswith("Shift+") else "fine" if key.startswith("Ctrl+") else "normal"
                step = T.step_sizes(v)[size]
                v["value"] = round(v["value"] + (step if key.endswith("Right") else -step), 6)
                if T.recompiles(v):
                    self.path_n += 1
        elif name == "screenshot-to-file":
            open(args[1], "wb").close()
            self.shots.append(args[1])
        return None

    def get(self, prop, default=None):
        value = self.command("get_property", prop)
        return default if value is None else value

    def wait(self, check, what, timeout=20, every=0.05):
        return T.MPV_IPC.wait(self, check, what, min(timeout, 0.3), 0.01)


def _capture(fake, t):
    real_load, real_settle = T.load_shader, T.SETTLE
    T.load_shader, T.SETTLE = (lambda ipc, path, timeout=20: ipc.entry()), 0
    try:
        with tempfile.TemporaryDirectory() as frames:
            n = T.capture_entry(fake, {"name": "crt-lottes"}, t, "shader.glsl", frames, log=lambda *_: None)
            return n, open(os.path.join(frames, "list.txt"), encoding="utf-8").read()
    finally:
        T.load_shader, T.SETTLE = real_load, real_settle


def test_capture_entry_selects_the_row_and_sweeps():
    fake = FakeMPV("shader.glsl", LOTTES)
    n, listing = _capture(fake, {"value": "SHADOW_MASK", "from": 0, "to": 4})
    assert fake.keys[:3] == ["Home", "Down", "Down"]               # the second value
    presses = fake.keys[3:]
    assert presses == ["Ctrl+Right"] * 2 + ["Ctrl+Left"] * 4 + ["Ctrl+Right"] * 2
    assert n == len(presses) + 2 == len(fake.shots)                # a frame per press, plus first and last
    assert fake.values[1]["value"] == 2 and fake.values[0]["value"] == -8.0
    assert fake.path_n == 8                                         # each press waited for a recompile
    assert listing.count("duration 1.0") == 2 and listing.count(f"duration {T.HOLD}") == 8
    assert not fake.opened


def test_capture_entry_fails_on_the_wrong_row():
    fake = FakeMPV("shader.glsl", LOTTES)
    fake.broken_down = True                                         # the selection never reaches the value
    try:
        _capture(fake, {"value": "SHADOW_MASK", "from": 0, "to": 4})
        raise AssertionError("expected IPCError")
    except T.IPCError as e:
        assert "right row" in str(e)


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
    print("ok")
