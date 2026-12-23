"""Checks for named points on a figure and for the landing of a jump (motion/points.py, lights.py, bounce.py).
Run: .venv/bin/python tests/test_points.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_flash import BASE, BEAT, TMP, WINS, box, sheet, sp
import numpy as np
from PIL import Image
from motion import points
from motion.scene import Scene

QUICK = dict(count=120, speed=60, gravity=0, life=0.3, size=3, color="#FFFFFF")     # they stay near the place they start at


def bn(**k): return {"effect": "bounce", "when": "at", "at": [2.0], "height": 100, "squash": 0, "time": 0.4, **k}
def scene(*layers, **k): return Scene({"width": 640, "height": 360, "fps": 24, "duration": 8, "music": {"beats": "beats.json"}, "layers": [BASE, *layers], **k}, TMP)


def sparks(t, layer, **k):
    """The middle of the sparks of a layer at t, or None: what is there with them and not without them."""
    with_, without = (np.asarray(scene({**layer, "effects": [e for e in layer["effects"] if a or e["effect"] != "sparks"]}, **k).render(t).convert("L"), int) for a in (True, False))
    ys, xs = np.nonzero(np.abs(with_ - without) > 25)
    return (xs.mean(), ys.mean()) if len(xs) else None


def near(p, x, y, d=8): return p is not None and abs(p[0] - x) < d and abs(p[1] - y) < d


def picture(**k):
    f = os.path.join(TMP, "one.png")
    if not os.path.exists(f): im = Image.new("RGBA", (200, 200)); im.paste((120, 60, 30, 255), (50, 20, 150, 180)); im.save(f)
    return {"type": "image", "src": "one.png", "width": 200, "position": [320, 180], **k}


def test_place():
    P = points.place
    assert P([0.2, 0.3]) == P([0.2, 0.3], 1.5) == (0.2, 0.3) and P(None) is None and P("x") is None and P([]) is None and P([{"at": 5}]) is None
    clip = [{"pose": 1.0, "at": [0.1, 0.1]}, {"pose": 3.0, "at": [0.9, 0.9]}]
    assert P(clip, 3.0005) == (0.9, 0.9) and P(clip, 1.4) == (0.1, 0.1) and P(clip, 2.6) == (0.9, 0.9) and P(clip) == (0.1, 0.1)
    a, b = [0.0, 0.0, 0.2, 1.0], [0.5, 0.0, 0.2, 0.9]; at = P([{"pose": a, "at": [0.15, 0.4]}], b)
    assert abs(at[0] - 0.65) < 1e-9 and abs(at[1] - 0.3) < 1e-9                  # the same spot from the middle of its feet
    assert P([0.05, 0.5], a) == (0.05, 0.5) and P([0.05, 0.5], b) is None


def test_from_a_point():
    go = lambda **k: sparks(1.05, picture(points={"hand": [0.7, 0.2]}, effects=[sp(when="at", at=[1.0], **{**QUICK, **k})]))
    assert near(go(**{"from": "hand"}), 360, 120) and near(go(**{"from": "left"}), 270, 180) and near(go(**{"from": "bottom"}), 320, 260)
    out = go(**{"from": "nowhere"}); assert near(out, 320, 180, 12)               # no such point: as if nothing was said
    big = picture(width=400, points={"hand": [0.7, 0.2]}, effects=[sp(when="at", at=[1.0], **{"from": "hand"}, **QUICK)])
    assert near(sparks(1.05, big), 400, 60) and near(sparks(1.05, {**big, "crop": [0.5, 0.0, 0.5, 0.5]}), 320 - 100 + 80, 180 - 100 + 80)
    cut = picture(points={"hand": [0.7, 0.2]}, guides={"h": [0.5]}, effects=[sp(when="at", at=[1.0], **{"from": "hand"}, **QUICK)])
    assert near(sparks(1.05, cut), 360, 120)                                      # only the slice that has the point


def test_poses_have_their_own():
    l = sheet(points={"hand": [{"pose": WINS[0], "at": [WINS[0][0] + 0.02, 0.2]}, {"pose": WINS[1], "at": [WINS[1][0] + 0.11, 0.8]}]},
              effects=[sp(when="pose", **{"from": "hand"}, **QUICK)])
    x0, y0 = 320 - 60, 180 - 120                                                   # the window on the canvas: 120 x 240 around the middle
    assert near(sparks(BEAT + 0.05, l), x0 + 99, y0 + 0.7 * 300) and near(sparks(2 * BEAT + 0.05, l), x0 + 18, y0 + 0.1 * 300)     # the third one: as in the first
    turned = {**l, "figures": [WINS[1], WINS[0]]}
    assert near(sparks(BEAT + 0.05, turned), x0 + 18, y0 + 30)                     # a pose takes its point along
    row = sparks(0.05 + BEAT, {**l, "effects": [sp(when="in", **{"from": "hand"}, **QUICK)]}, relay={"stay": 1})
    assert row is not None and row[0] > 320                                        # the second pose in its own place of the row


def test_it_moves_with_the_figure():
    l = picture(points={"hand": [0.7, 0.2]}, effects=[bn(height=100), sp(when="at", at=[2.2], **{"from": "hand"}, **QUICK)])
    assert near(sparks(2.24, l), 360, 20)                                          # at the top of the jump the hand is there
    turn = picture(points={"foot": [0.3, 0.9]}, effects=[bn(height=0, tilt=40, anchor="foot")])
    lay = scene(turn); L = lay.layers[1]; u = L.units[0]
    from motion import bounce, lights
    from motion.graphics import transform
    st = lights.seen(L.stays(u, 2.2)[0], L.glows, 2.2)[2][0]; m = bounce.moved({}, st, u.sprite, spot=lambda n, b: points.inside(L, u.sprite, n, box=b))
    a, b, c, d, e, f = transform(m, u.sprite.pivot, u.sprite.pos); assert abs(m["rot"]) > 30
    assert abs(a * 60 + b * 180 + c - 280) < 0.01 and abs(d * 60 + e * 180 + f - 260) < 0.01


def test_landing():
    l = picture(effects=[bn(), sp(when="land", **{"from": 1}, **QUICK)])
    assert sparks(2.2, l) is None and sparks(2.38, l) is None and near(sparks(2.45, l), 320, 258, 12)      # jumps at 2.0, is down at 2.4
    assert "land" in scene(l).layers[1].has() and "land" not in scene(picture(effects=[sp()])).layers[1].has()
    assert "land" not in scene(picture(effects=[bn(height=0)])).layers[1].has()
    assert sparks(2.45, {**l, "effects": l["effects"][1:]}) is None
    f = scene(l); L = f.layers[1]; assert np.allclose(L.happened("land", 2.0, 3.0), [2.4]) and not L.happened("land", 2.41, 3.0)
    every = scene(sheet(effects=[{"effect": "bounce", "time": 0.4}, sp(when="land")])).layers[1]
    assert np.allclose(sorted(set(np.round(every.happened("land", 1.95, 3.45), 3))), [2.4, 2.9, 3.4])
    assert any(sparks(t + 0.45, sheet(effects=[{"effect": "bounce", "time": 0.4}, sp(when="land", **{"from": 1}, **QUICK)])) for t in (0.5, 1.0))
    row = scene(sheet(effects=[bn(when="in", at=None), sp(when="land")]), relay={"stay": 2}); r = row.layers[1]
    assert "land" in r.has() and len(r.happened("land", 0.0, 3.0, row.relay.moments(r))) >= 3


def test_pictures_for_the_app():
    L = scene(sheet()).layers[1]; got = points.pictures(L, os.path.join(TMP, "pts"), 200); assert len(got) == 3
    for g, w in zip(got, WINS):
        x, y, bw, bh = g["box"]; assert np.allclose([x, y, bw, bh], w, atol=0.01) and Image.open(g["path"]).height == 200 and np.allclose(g["pose"], w)
    from motion import tools
    one = tools._points({"layer": picture(cutout={"edge": "clean", "mask": "none"}), "base": TMP, "dir": os.path.join(TMP, "p1"), "height": 100})["pictures"]
    assert len(one) == 1 and one[0]["pose"] is None and one[0]["box"] == [0, 0, 1, 1] and Image.open(one[0]["path"]).size == (100, 100)


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
