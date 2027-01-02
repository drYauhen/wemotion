"""Checks for the behaviour Travel (motion/travel.py): who passes how fast, what comes again, where they stand.
Run: .venv/bin/python tests/test_travel.py"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.environ["WEMOTION_CACHE"] = tempfile.mkdtemp()
import numpy as np
from motion import check, tools
from motion.scene import Scene
from motion.travel import Pace, lively

W, H = 640, 360
def box(x, c, w=40, **k): return {"type": "shape", "name": c, "size": [w, 40], "color": c, "position": [x, 180], **k}
RED, BLUE, GREEN = "#FF0000", "#0000FF", "#00FF00"
def scene(*layers, **o): return Scene({"width": W, "height": H, "fps": 24, "duration": 60, "travel": {"speed": 100, "soft": 0, **o}, "layers": [{"type": "shape", "size": [W, H], "color": "#101010"}, *layers]})
def xs(sc, t, c):
    """Where there is something of the color: [(from, to)]."""
    a = np.asarray(sc.render(t).convert("RGB"), int)[180]; on = np.abs(a - [int(c[i:i + 2], 16) for i in (1, 3, 5)]).sum(1) < 60; d = np.flatnonzero(np.diff(np.r_[False, on, False].astype(int)))
    return list(zip(d[::2].tolist(), d[1::2].tolist()))
def mid(sc, t, c): (a, b), = xs(sc, t, c); return (a + b) / 2
near = lambda a, b, by=1.5: abs(a - b) <= by


def test_far_is_slow():
    sc = scene(box(500, RED, passes={}), box(200, BLUE, passes={"distance": 4}), box(100, GREEN))
    assert near(mid(sc, 0, RED), 500) and near(mid(sc, 2, RED), 300) and near(mid(sc, 2, BLUE), 150) and near(mid(sc, 2, GREEN), 100)       # who says nothing goes with the camera
    assert near(mid(scene(box(100, RED, passes={}), direction="left"), 2, RED), 300)
    up = np.asarray(scene(box(300, RED, passes={}), direction="down").render(1).convert("RGB"), int)[:, 300, 0]; assert near(np.flatnonzero(up > 200).mean(), 80)


def test_drives_and_life():
    bus = {"distance": 2, "drives": 80}; assert near(mid(scene(box(300, RED, passes=bus)), 2, RED), 300 - 100 + 160) and near(mid(scene(box(300, RED, passes=bus), life=0), 2, RED), 200)
    assert near(mid(scene(box(300, RED, passes=bus), pace=[{"at": 0, "go": 0}]), 2, RED), 460)      # it goes on while they stand
    ls = [box(1, RED, passes={}, effects=[{"effect": "spin", "time": 10}, {"effect": "bounce"}], move={"x": [[0, 0], [4, 9, "linear"]]}), {"type": "video", "effects": [{"effect": "sway"}]}, box(1, BLUE, aside="over", effects=[{"effect": "spin"}])]
    a, b, c = lively(ls, {"travel": {"life": 2}}); assert a["effects"] == [{"effect": "spin", "time": 5}, {"effect": "bounce"}] and a["move"]["x"] == [[0, 0], [2, 9, "linear"]] and b == ls[1] and c == ls[2]
    a = lively(ls, {"travel": {"life": 0}})[0]; assert [e["effect"] for e in a["effects"]] == ["bounce"] and a["move"]["x"] == [[0, 0]] and ls[0]["move"]["x"][1][0] == 4


def test_pace():
    p = Pace([{"at": 2, "go": 0}, {"at": 5, "go": 2}], 1.0); n = 20000
    for t in (1, 2.3, 3.5, 5.4, 9): assert near(p.gone(t), sum(p.at(t * (i + 0.5) / n) for i in range(n)) * t / n, 1e-4), t
    assert p.spans(10) == [(0.0, 3.0), (5.0, 10)] and Pace([], 1).spans(4) == [(0.0, 4)] and Pace([{"at": 0, "go": 0}], 1).spans(4) == []
    sc = scene(box(500, RED, passes={}), pace=[{"at": 1, "go": 0}, {"at": 3, "go": 1}]); assert near(mid(sc, 1, RED), 400) and near(mid(sc, 2.9, RED), 400) and near(mid(sc, 4, RED), 300)
    l = sc.layers[1]; assert [(s.name, s.start, s.end) for s in l.lasting] == [("moves", 0.0, 1), ("moves", 3, 60)] and sorted((m.time, *m.kinds) for m in l.events) == [(1, "stops"), (3, "starts")]


def test_it_comes_again():
    sc = scene(box(300, RED, passes={}), box(500, BLUE, passes={})); row = sc.travel.things[id(sc.layers[1])].length; assert row == sc.travel.things[id(sc.layers[2])].length > W
    t = row / 100; assert near(mid(sc, t, RED), 300) and near(mid(sc, t, BLUE), 500)
    for t in np.arange(0, 30, 0.37): assert len(xs(sc, t, RED)) <= 1      # never twice at the same time
    once = scene(box(300, RED, passes={"again": False})); assert all(not xs(once, t, RED) for t in range(5, 40, 3))
    every = scene(box(300, RED, passes={"again": 200})); assert [round((a + b) / 2) for a, b in xs(every, 0, RED)] == [100, 300, 500]
    some = [scene(box(300, RED, passes={"distance": d})).travel for d in (1, 2, 3, 5)]; assert len({round(next(iter(s.things.values())).length) for s in some}) == 4


def test_it_differs():
    sc = scene(box(300, RED, passes={"vary": 1})); x = sc.travel.things[id(sc.layers[1])]; assert xs(sc, 0, RED) == [(280, 320)]
    wide = {b - a for t in np.arange(0, 60, 0.5) for a, b in xs(sc, t, RED) if a > 0 and b < W}; assert len(wide) > 3 and max(wide) <= 41 and min(wide) < 32
    jumps = [xs(sc, t, RED) for t in np.arange(0, 60, 0.1)]; assert all(not a and (not b or b[0][1] >= W - 11) or a for a, b in zip(jumps, jumps[1:]))      # it comes in from the side


def test_no_end():
    """A wide picture has no gap and no seam, mirrored or joined, with an edge too."""
    for more in ({}, {"edge": {"kind": "scissors", "params": {"rim": 8}}}, {"effects": [{"effect": "sway", "side": 20, "up": 0}]}):
        for again in (True, "joined"):
            sc = scene({"type": "shape", "size": [700, 200], "gradient": ["#208020", "#208020"], "position": [320, 260], "passes": {"again": again}, **more}, speed=370)
            for t in (0, 0.4, 1.13, 2.71, 5.02, 9.9): a = np.asarray(sc.render(t).convert("RGB"), int)[260]; assert np.abs(a - a[0]).max() <= 2, (more, again, t)
            a = np.asarray(sc.render(1.13, scale=0.37).convert("RGB"), int)[96]; assert np.abs(a - a[0]).max() <= 2


def test_rest_and_files():
    sc = scene(box(300, RED, passes={"distance": 2})); assert np.array_equal(np.asarray(sc.render(7, rest=True)), np.asarray(scene(box(300, RED)).render(7, rest=True)))
    said = lambda l, **k: [x["text"] for x in check.check({"width": W, "height": H, "duration": 5, "layers": [l], **k})]
    assert said(box(1, RED, passes={"distance": 3, "again": "mirrored"}), travel={"pace": [{"at": 1, "go": 0}]}) == []
    assert "no `travel`" in said(box(1, RED, passes={}))[0] and "nothing passes by" in said(box(1, RED), travel={})[0] and "needs `at`" in said(box(1, RED, passes={}), travel={"pace": [{"go": 0}]})[0]
    assert "distence" in said(box(1, RED, passes={"distence": 3}), travel={})[0] and "`again`" in said(box(1, RED, passes={"again": "often"}), travel={})[0]
    c = tools.catalog(); assert c["travel"]["speed"]["default"] == 300 and c["passes"]["distance"]["default"] == 1


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
