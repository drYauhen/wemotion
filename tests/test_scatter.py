"""Scattered figures: the filler in words, lasting places, both ways to lie, and the transition that covers the screen.
Run: .venv/bin/python tests/test_scatter.py"""
import math, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache"); os.environ["WEMOTION_SHAPES"] = os.path.join(TMP, "Shapes")
import numpy as np
from motion import check, edges, filler
from motion.scene import Scene

W, H = 480, 270
box = lambda color, size=(W, H), **k: {"type": "shape", "size": list(size), "color": color, "position": [W / 2, H / 2], "ground_shadow": False, **k}
edge = lambda **p: {"kind": "scatter", "params": {"size": 40, "fill": "circle #00FF00", "halo": 0, **p}}
slide = lambda start, dur, *layers, **k: {"type": "slide", "start": start, "duration": dur, "layers": list(layers), **k}
def scene(*layers, **k): s = Scene({"width": W, "height": H, "fps": 30, "duration": 6, "layers": list(layers), **k}, TMP); assert not s.warnings, s.warnings; return s
def shot(s, t, **k): return np.asarray(s.render(t, **k)).astype(int)
green = lambda im: (im[..., 1] > 200) & (im[..., 0] < 60) & (im[..., 2] < 60)
red = lambda im: (im[..., 0] > 200) & (im[..., 1] < 60)
settings = lambda **p: edges.setting(edge(**p))


def test_words():
    assert filler.parse("blossom #F48FB1 #FFF 70%, rubber duck 2 30%") == [("blossom", ("#F48FB1", "#FFF"), 70.0), ("rubber duck 2", (), 30.0)]
    assert [p for _, _, p in filler.parse("star, circle, heart 50%")] == [25, 25, 50] and filler.parse("")[0][0] == "blossom"
    assert filler.missing("star, nobody") == ["nobody"]
    all_ = filler.around(filler.box(0, 0, 400, 300), settings(count=40, fill="triangle 75%, circle 25%"), 1); assert sum("triangle" in f.path for f in all_) == 30


def test_places_last():
    """Another size of the frame moves every figure in proportion, none jumps; another number of the map gives another one."""
    a, b = (filler.around(filler.box(0, 0, 400 * z, 300 * z), settings(count=30, loose=0), 5) for z in (1, 1.5))
    for f, g in zip(a, b): assert math.hypot(f.x * 1.5 - g.x, f.y * 1.5 - g.y) < 1e-6 and (f.path, f.color, f.angle) == (g.path, g.color, g.angle)
    c = filler.around(filler.box(0, 0, 420, 300), settings(count=30, loose=0), 5); assert max(math.hypot(f.x - g.x, f.y - g.y) for f, g in zip(a, c)) < 25
    assert any(f.x != g.x for f, g in zip(a, filler.around(filler.box(0, 0, 400, 300), settings(count=30, loose=0), 6)))


def test_which_way_up():
    up = filler.around(filler.box(0, 0, 400, 300), settings(count=40, turn=0), 1); assert all(f.angle == 0 for f in up)
    some = filler.around(filler.box(0, 0, 400, 300), settings(count=40, turn=15), 1); assert 0.1 < max(abs(f.angle) for f in some) <= math.radians(15)
    s = scene(box("#FF0000", (200, 140), edge=edge(turn=15, spin=90))); a = s.layers[0].figures
    assert all(abs(a.angle(f, t)) <= math.radians(15) + 1e-9 for f in a.all for t in np.arange(0, 6, 0.3)), "it rocks, its top stays up"


def test_moves():
    s = scene(box("#FF0000", (200, 140), edge=edge(appear=1.0, count=20))); assert not green(shot(s, 0)).any() and 0 < green(shot(s, 0.4)).sum() < green(shot(s, 1.5)).sum()
    assert (shot(s, 0, rest=True) == shot(s, 3)).all(), "at rest all are there"
    s = scene(box("#FF0000", (200, 140), edge=edge(fill="triangle #00FF00", spin=60))); assert (green(shot(s, 0)) != green(shot(s, 1))).sum() > 200
    s = scene(box("#FF0000", (200, 140), edge=edge(), position=[100, 70])); im = shot(s, 1); assert red(im)[70, 100] and green(im)[:, :215].any()


def grows(first, **p):
    return scene(first, slide(2, 4, box("#0000FF"), transition={"preset": "overgrow", "duration": 2, "params": {"flash": 0, **p}}))


def test_overgrow():
    frame = box("#FF0000", (200, 140), edge=edge(count=20))
    inside = slide(0, 2, box("#FFFFFF"), frame); deep = slide(0, 2, box("#FFFFFF"), slide(0, 2, frame, size=[W, H], scale=0.8))
    for kind, first in (("in a slide", inside), ("deeper", deep), ("as it is", {**frame, "start": 0, "duration": 2})):
        s = grows(first); c, gone = filler.moments({}); assert green(shot(s, 2 + 2 * (c + 0.02))).all(), f"{kind}: the screen is full"
        a, b = shot(s, 1.98), shot(s, 2.0); assert (green(a) != green(b)).mean() < 0.02, f"{kind}: they go on from where they were"
        blue = lambda im: im[..., 2] > 200; m = [blue(shot(s, t))[..., None].mean() for t in (3.3, 3.6, 4.0)]; assert m[0] < m[1] <= m[2] == 1, (kind, m)
        assert (shot(s, 2.9, scale=0.5) >= 0).all()
    s = grows(inside, end="vanish"); assert green(shot(s, 2 + 2 * 0.95)).all() and not green(shot(s, 4)).any()


def test_without_a_frame():
    """A few figures thrown over the screen, of every kind there is, always cover it."""
    for fill in ("blossom", "rubber duck, ladybug", "triangle", "star"):
        for n in (1, 4):
            s = grows(slide(0, 2, box("#FF0000")), fill=fill, count=n, size=60, halo=0); im = shot(s, 2 + 2 * 0.57); assert not red(im).any() and not (im[..., 2] > 250).all(), (fill, n)
            assert red(shot(s, 2.0)).all()


def test_check():
    ok = {"width": W, "height": H, "duration": 6, "layers": [box("#FF0000", edge=edge()), slide(2, 3, box("#0000FF"), transition={"preset": "overgrow", "params": {"end": "burst"}})]}
    assert not [f for f in check.check(ok, TMP) if f["level"] == "error"]
    ok["layers"][0]["edge"] = edge(fill="nobody"); assert any("nobody" in f["text"] for f in check.check(ok, TMP))


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
