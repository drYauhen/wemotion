"""The effect Color: grey, brighter, one tint, on every kind of layer; the edge around a thing keeps its own colour; it comes and goes softly.
Run: .venv/bin/python tests/test_color.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from test_edges import H, KINDS, RED, SIZE, SLIDE, TMP, W, files, shot
from motion import edges
from motion.scene import Scene

GREY = round(np.dot(RED, (0.2126, 0.7152, 0.0722)))
BLUE = (32, 96, 224)      # a paper that would show it if it lost its colour
mid = lambda im: im[H // 2, W // 2, :3]


def blue(e):
    """The edge `e` with everything on it blue that can have a colour."""
    return {"kind": e, "seed": 3, "params": {k: "#2060E0" for k, p in edges.EDGES[e].params.items() if isinstance(p.default, str) and p.default.startswith("#")}}


def spared(plain, grey, what):
    assert np.ptp(mid(grey)) < 6 and abs(mid(grey)[0] - GREY) < 8, f"{what}: the picture is not grey, {mid(grey)}"
    rim = (abs(plain[..., :3] - BLUE).max(2) < 25) & (plain[..., 3] == 255); assert rim.sum() > 100, f"{what}: no rim to look at"
    assert (abs(plain - grey).max(2)[rim] > 12).mean() < 0.03, f"{what}: the edge changed, too"
    assert (plain[..., 3] == grey[..., 3]).mean() > 0.999, what


def test_grey_with_its_edge_as_it_is():
    fx = {"effects": [{"effect": "color"}]}
    for kind, layer in KINDS.items():
        assert np.ptp(mid(shot({**layer, **fx}))) < 6, kind
        for e in ("torn", "scissors", "line"):
            o = {**layer, "edge": blue(e)}; spared(shot(o), shot({**o, **fx}), f"{e} on {kind}")
    o = {**KINDS["picture"], "edge": blue("torn")}; all_ = shot({**o, "effects": [{"effect": "color", "on_edge": 1}]}); assert np.ptp(all_[..., :3], 2).max() < 6
    kid = {k: v for k, v in SLIDE.items() if k != "size"}; kid["layers"] = [{"type": "shape", "size": [W, H], "color": "#C82828"}]
    pan = lambda **p: shot(layers=[{**kid, **p}] * 3, panels={"shadow": False, "edge": blue("torn")}); spared(pan(), pan(**fx), "panels")
    for style in ({"edge": blue("torn")}, {"style": "torn", "paper": "#2060E0", "rim": 10}, {"border": 14, "paper": "#2060E0"}):
        o = {"type": "image", "src": "flat.png", "pieces": {"count": 3, "seams": True, **style}}; a, b = shot(o), shot({**o, **fx}); red = abs(a[..., :3] - RED).max(2) < 6
        assert np.ptp(b[..., :3][red], 1).max() < 12, style; rim = abs(a[..., :3] - BLUE).max(2) < 6; assert rim.sum() > 50 and (abs(a - b).max(2)[rim] > 12).mean() < 0.05, style


def test_settings():
    got = lambda **p: mid(shot({**KINDS["picture"], "effects": [{"effect": "color", **p}]}))
    assert abs(got(saturation=1) - RED).max() < 3 and abs(got(amount=0.5) - (np.array(RED) + GREY) / 2).max() < 4
    assert abs(got(saturation=1, brightness=0.5) - np.array(RED) / 2).max() < 3 and np.ptp(got(contrast=0)) < 3 and abs(got(contrast=0)[0] - 128) < 3
    r, g, b = got(tint=1, tint_color="#3060C0"); assert b > g > r
    more = got(saturation=1.4); assert np.ptp(more) > np.ptp(got(saturation=1))


def test_it_comes_and_goes_softly():
    o = {**KINDS["picture"], "start": 1, "duration": 6}
    def red(t, **p): return int(np.ptp(mid(np.asarray(Scene({"width": W, "height": H, "fps": 10, "duration": 9, "layers": [{**o, "effects": [{"effect": "color", **p}]}]}, TMP).render(t)).astype(int))))
    full = 160; times = dict(start=1, end=4, fade_in=1, fade_out=2)      # seconds of the layer
    assert [red(t, **times) for t in (1.5, 5.5)] == [full] * 2 and red(2.9 + 0.2, **times) < 6 and abs(red(2.5, **times) - 80) < 6 and abs(red(4, **times) - 80) < 6 and red(3, **times) < 6
    assert red(1.01, fade_in=1) > 150 and red(3, fade_in=1) < 6 and red(6.9, fade_out=1) > 150 and red(5.9, fade_out=1) < 6      # without times: as long as the layer
    w = dict(when="in", duration=2); assert red(1.02, **w) < 10 and red(3.5, **w) == full      # it comes grey and gets its colours


def test_with_others_and_at_rest():
    o = {**KINDS["picture"], "edge": blue("torn")}
    a = shot({**o, "effects": [{"effect": "punch", "when": "always", "zoom": 0.2, "blur": 0}]}); b = shot({**o, "effects": [{"effect": "punch", "when": "always", "zoom": 0.2, "blur": 0}, {"effect": "color"}]}); spared(a, b, "after a push")
    for l in (o, {**SLIDE, "size": None, "layers": [{"type": "shape", "size": [W, H], "color": "#C82828"}]}):      # the editor's still view shows it, too
        l = {k: v for k, v in l.items() if v is not None}; s = Scene({"width": W, "height": H, "fps": 10, "duration": 1, "layers": [{**l, "effects": [{"effect": "color"}]}]}, TMP); assert np.ptp(mid(np.asarray(s.render(0.3, rest=True)).astype(int))) < 6
    give = {"width": W, "height": H, "fps": 10, "duration": 1, "inside_effects": [{"effect": "color"}], "layers": [{"ground_shadow": False, **o}]}; spared(shot(o), np.asarray(Scene(give, TMP).render(0.35)).astype(int), "given by the slide")


if __name__ == "__main__":
    files()
    for n, f in list(globals().items()):
        if n.startswith("test_") and callable(f): f(); print("ok", n)
