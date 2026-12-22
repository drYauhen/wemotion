"""Checks for collage motions (motion/collage.py). Run: .venv/bin/python tests/test_collage.py"""
import copy, os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import collage, tools
from motion.music import Clock
from motion.scene import Scene

W, H = 640, 360
BASE = {"width": W, "height": H, "fps": 24}
def box(name, x, y, w, h, color, **k): return {"type": "shape", "name": name, "size": [w, h], "position": [x, y], "color": color, **k}
PAPER = box("Paper", 320, 180, 640, 360, "#DDDDCC")
LAYERS = [PAPER, box("A", 160, 120, 260, 180, "#AA0000"), box("B", 480, 230, 240, 200, "#00AA00"), box("A1", 160, 120, 120, 70, "#0000AA"),
          box("A2", 170, 120, 40, 30, "#FFFF00"), box("B1", 480, 230, 90, 60, "#00FFFF"), box("C", 330, 60, 50, 40, "#FF00FF", move={"rot": [[0, 20]]})]


def slide(motion, layers=LAYERS, **k): return {"type": "slide", "name": "S", "start": 0, "duration": 12, "collage": motion, "layers": copy.deepcopy(layers), **k}
def scene(*layers, clock=True, **k):
    s = {**BASE, "duration": 14, "layers": list(layers), **k}
    if clock: s["_clock"] = Clock({"beat_s": [0.2 + i * 0.6 for i in range(60)], "bpm": 100})
    return Scene(s)
def px(sc, t, **k): return np.asarray(sc.render(t, **k)).astype(int)
def same(a, b): return np.array_equal(a, b)
def inner(sc, i=0): return sc.layers[i].units[0].sprite.scene
def when(sc, name):
    """The moment the layer first lies in its place."""
    l = next(l for l in inner(sc).layers if l.spec["name"] == name)
    if l.carry is None: return None
    return next(i / 100 for i in range(1300) if l.carry(i / 100)[0] is not None and l.carry(i / 100)[2] < 0.06 and l.carry(i / 100)[1] > 0)
WHOLE = px(scene(slide({})), 5)
ONE = {"in": {"preset": "one_by_one"}}


def test_ends_whole_and_starts_bare():
    paper = px(scene(slide({}, [PAPER])), 1)
    for name in collage.IN:
        sc = scene(slide({"in": {"preset": name}})); assert same(px(sc, 11), WHOLE), name
        assert not same(px(sc, 0.9), WHOLE), name
        assert same(px(sc, 0.3, rest=True), px(scene(slide({})), 0.3, rest=True)), name     # the editor shows the design
        assert not sc.warnings
    assert same(px(scene(slide(ONE)), 0.0), paper)


def test_nothing_lands_before_what_it_lies_on():
    sc = scene(slide(ONE)); t = {n: when(sc, n) for n in ("A", "B", "A1", "A2", "B1", "C")}
    assert t["A"] < t["A1"] < t["A2"] and t["B"] < t["B1"] and inner(sc).layers[0].carry is None, t
    grid = {round(0.2 + i * 0.3, 1) for i in range(60)}
    assert all(min(abs(v - g) for g in grid) < 0.03 for v in t.values()), t     # on beats and half beats


def test_last_and_still():
    ls = copy.deepcopy(LAYERS); ls[1]["in_collage"] = "last"; ls[6]["in_collage"] = "still"
    sc = scene(slide(ONE, ls)); t = {n: when(sc, n) for n in ("A", "B", "A1", "A2", "B1")}
    assert t["B"] < t["B1"] < t["A"] < t["A1"] < t["A2"] and when(sc, "C") is None, t
    j = scene(slide({"in": {"preset": "jump_and_fill", "params": {"missing": 0.05}}}, ls))
    assert when(j, "B1") is None and when(j, "A") < when(j, "A1") < when(j, "A2")   # what lies on the last one waits too


def test_few_layers_or_none():
    for where, w in (("in", collage.IN), ("middle", collage.MIDDLE), ("out", collage.OUT)):
        for name in w:
            for ls in ([], [PAPER], [LAYERS[1]], [PAPER, LAYERS[1]]):
                sc = scene(slide({where: {"preset": name}}, ls)); plain = scene(slide({}, ls))
                assert same(px(sc, 4), px(plain, 4)), (name, len(ls))
                assert bool(sc.warnings) == (ls in ([], [PAPER])), (name, sc.warnings)


def test_jump_leaves_gaps_only_on_top():
    for share in (0.1, 0.35, 0.6, 0.9):
        els = [e for e in collage.read(inner(scene(slide({})))) if not e.base]
        gone = {e.i for e in collage.missing(els, share, (W, H))}
        assert gone and all(not (e.under & gone) for e in els if e.i not in gone), share


def test_the_slide_before_is_seen_under_the_jump():
    red = {"type": "slide", "name": "Red", "start": 0, "duration": 2, "layers": [box("R", 320, 180, 640, 360, "#FF0000")]}
    sc = scene(red, slide({"in": {"preset": "jump_and_fill"}}, start=2, duration=8))
    assert tuple(px(sc, 2.05)[5, 5]) == (255, 0, 0, 255) and px(sc, 2.3)[..., 3].min() == 255
    for t in np.arange(2.45, 3.2, 0.04): assert px(sc, float(t))[..., 3].min() == 255 and tuple(px(sc, float(t))[1, 1])[:3] != (255, 0, 0), t


def test_burst():
    paper = px(scene(slide({}, [PAPER])), 1)
    sc = scene(slide({"out": {"preset": "burst", "at": 4, "params": {"time": 1}}}))
    assert same(px(sc, 3.9), WHOLE) and not same(px(sc, 4.3), WHOLE) and same(px(sc, 5.2), paper)
    sc = scene(slide({"middle": {"preset": "burst_and_back", "at": 4, "params": {"away": 3, "time": 1}}}))
    assert same(px(sc, 4), WHOLE) and same(px(sc, 5.6), paper) and same(px(sc, 7.2), WHOLE)
    sc = scene(slide({**ONE, "middle": {"preset": "burst_and_back"}, "out": {"preset": "burst"}})); [px(sc, t) for t in (1, 6, 7, 11.5)]


def test_short_slides_and_no_song():
    for name in collage.IN:
        for d in (0.3, 1.5, 4):
            sc = scene(slide({"in": {"preset": name}}, duration=d), clock=False); px(sc, d * 0.5)
            if d == 4: assert same(px(sc, 3.95), WHOLE), name


def test_trimmed_scaled_and_nested():
    sc = scene(slide(ONE, start=3, duration=8, **{"from": 2})); assert px(sc, 2.9).max() == 0
    assert same(px(sc, 3.05), px(scene(slide({}, [PAPER])), 1)) and same(px(sc, 10.9), WHOLE)
    small = {"type": "slide", "name": "Disc", "start": 0, "duration": 20, "size": [80, 80], "position": [330, 200], "layers": [box("D", 40, 40, 60, 60, "#123456")]}
    sc = scene(slide(ONE, LAYERS + [small], position=[320, 180], scale=0.5)); assert when(sc, "Disc") > 0
    for t in (0.5, 2, 4): px(sc, t, scale=0.5)


def test_own_motion_goes_on():
    ls = copy.deepcopy(LAYERS); ls[1]["idle"] = {"preset": "breathe", "params": {"amp": 0.2}}
    sc = scene(slide(ONE, ls)); assert not same(px(sc, 9), px(sc, 10))


def test_wrong_names_and_catalog():
    sc = scene(slide({"in": {"preset": "nope"}})); assert any("nope" in w for w in sc.warnings) and same(px(sc, 1), WHOLE)
    assert any("only a base" in w for w in scene(slide(ONE, [PAPER])).warnings)
    c = tools.catalog()["collage"]; assert [len(c[k]) for k in ("in", "middle", "out")] == [3, 1, 1]
    assert c["in"][0]["schema"]["pace"]["choices"][0] == "auto"


def test_a_collage_without_motions_is_a_plain_slide():
    a, b = scene(slide({})), scene({k: v for k, v in slide({}).items() if k != "collage"}); assert not a.warnings
    for t in (0.1, 1, 6, 11.9): assert same(px(a, t), px(b, t)), t


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
