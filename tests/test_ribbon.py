"""The ribbon, stripes in a shape and the colors of a project: python tests/test_ribbon.py"""
import os, subprocess, sys, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import numpy as np
from motion import check, edges, effects, palette, presets, tools
from motion.export import export
from motion.scene import Scene
from motion.graphics import rgba

W, H = 240, 400
C = palette.USUAL


def scene(*ls, **k): return Scene({"width": W, "height": H, "fps": 20, "duration": 4, "layers": list(ls), **k})
def ribbon(position=None, start=0, duration=None, **r): return {"type": "ribbon", "start": start, **({"position": position} if position else {}), **({"duration": duration} if duration else {}), "ribbon": {"width": 50, **r}}
def shape(size=(W, H), **k): return {"type": "shape", "size": list(size), **k}
def px(sc, t, x, y): return tuple(int(v) for v in np.asarray(sc.render(t))[y, x])
def near(a, b, off=3): return all(abs(x - y) <= off for x, y in zip(a, rgba(b) if isinstance(b, str) else b))
def seen(sc, t): return np.asarray(sc.render(t))[..., 3]


def test_straight():
    sc = scene(ribbon([120, 200]))
    for i, r in enumerate("light bright main warm dark".split()): assert near(px(sc, 0, 5, 180 + 10 * i), C[r]) and near(px(sc, 0, W - 5, 180 + 10 * i), C[r]), r
    assert px(sc, 0, 100, 170)[3] == 0 and px(sc, 0, 100, 230)[3] == 0
    assert near(px(scene(ribbon([120, 200], colors="main none dark")), 0, 100, 200), (0, 0, 0, 0))
    floor = scene(ribbon([120, 200], below="the last color")); assert near(px(floor, 0, 0, H - 1), C["dark"]) and px(floor, 0, 0, 170)[3] == 0
    tilted = scene(ribbon([120, 200], tilt=45)); assert px(tilted, 0, 40, 120)[3] == 255 and px(tilted, 0, 40, 280)[3] == 0      # its right side goes down


def test_wave():
    top = lambda sc, t: np.argmax(seen(sc, t) > 127, 0)
    sc = scene(ribbon([120, 200], line="wave", height=20, length=120)); a = top(sc, 0); assert abs(a.min() - 155) <= 1 and abs(a.max() - 195) <= 1 and (a == top(sc, 1)).all()
    go = scene(ribbon([120, 200], line="wave", height=20, length=120, runs="right", beats=4)); a, b = top(go, 0), top(go, 0.5)      # half a second is a beat: a quarter of the wave
    assert np.abs(a[:-30] - b[30:]).max() <= 1 and np.abs(a - top(go, 2)).max() <= 1, "after 4 beats it is where it was"
    step = scene(ribbon([120, 200], line="wave", height=20, length=120, runs="right", moves="on the beat")); assert (top(step, 0.3) == top(step, 0.45)).all() and (top(step, 0.3) != top(step, 0.8)).any()
    s = scene(ribbon([120, 200], swing=1)); assert top(s, 1.0)[0] < top(s, 1.45)[0]


def test_beats_of_the_song():
    beats = {"beat_s": [i * 0.8 for i in range(20)], "downbeat_s": [], "period": 0.8, "bpm": 75}
    import json; d = tempfile.mkdtemp(); json.dump(beats, open(os.path.join(d, "b.json"), "w"))
    one = {"type": "ribbon", "start": 0.8, "ribbon": {"width": 50, "line": "wave", "length": 120, "runs": "left", "beats": 2}}
    inside = {"type": "slide", "start": 0.8, "duration": 3, "layers": [{**one, "start": 0}]}
    for l in (one, inside):
        sc = Scene({"width": W, "height": H, "fps": 20, "duration": 4, "music": {"beats": "b.json"}, "layers": [l]}, d)
        assert np.abs(seen(sc, 0.8).astype(int) - seen(sc, 2.4)).max() <= 2 and np.abs(seen(sc, 0.8).astype(int) - seen(sc, 1.6)).max() > 200


def test_points():
    pts = [[-20, 300], [80, 100], [160, 300], [260, 100]]; sc = scene(ribbon(line="through points", points=pts, colors="main"))
    for x, y in pts[1:3]: assert near(px(sc, 0, x, y), C["main"])
    assert px(sc, 0, 80, 200)[3] == 0
    back = scene(ribbon(line="through points", points=pts[::-1])); assert np.abs(seen(back, 0).astype(int) - seen(scene(ribbon(line="through points", points=pts)), 0)).max() < 8
    moved = scene(ribbon([120, 250], line="through points", points=pts, colors="main")); assert near(px(moved, 0, 80, 150), C["main"])
    floor = scene(ribbon(line="through points", points=[[60, 200], [180, 220]], below="the last color")); a = seen(floor, 0); assert a[-1].min() == 255 and a[:, 0].any() and a[:, -1].any()
    assert scene(ribbon(line="through points")).render(0).getbbox(), "without points a straight one"


def test_comes_and_goes():
    sc = scene(ribbon([120, 200], 1, 2, comes="from the side", comes_in=0.5, goes="from the side", goes_in=0.5)); wide = lambda t: seen(sc, t)[200] > 127
    a = wide(1.15); assert a[0] and not a[-1]; assert wide(2).all(); b = wide(2.85); assert not b[0] and b[-1]
    r = scene(ribbon([120, 200], 1, 2, comes="from the side", **{"from": "right"})); a = seen(r, 1.15)[200] > 127; assert not a[0] and a[-1]
    up = scene(ribbon([120, 300], 1, 2, comes="from below", goes="from below", below="the last color")); top = lambda t: int(np.argmax(seen(up, t)[:, 100] > 127)) or H
    assert top(1.0) >= H - 1 and top(1.1) > top(1.3) > top(1.8) == 275 and top(2.9) > 280


def test_stripes():
    s = lambda **k: scene(shape(color="cool", stripes={"colors": "main none", "width": 20, "tilt": 0, **k}))
    col = [px(s(), 0, 100, y) for y in range(10, 90, 20)]; assert [near(c, C["main"]) for c in col] in ([True, False] * 2, [False, True] * 2) and all(near(c, C["main"]) or near(c, C["cool"]) for c in col)
    run = s(runs="forward", beats=2); a, b = (np.asarray(run.render(t)).astype(int) for t in (0, 0.5)); assert np.abs(a[:-20] - b[20:]).max() <= 2 and np.abs(a - np.asarray(run.render(1.0))).max() <= 2
    back = np.asarray(s(runs="back", beats=2).render(0.25)).astype(int); assert np.abs(a[10:] - back[:-10]).max() <= 2
    air = scene(shape(stripes={"colors": "main none", "width": 20, "tilt": 0})); assert set(np.unique(seen(air, 0))) >= {0, 255}, "without a color the ground is seen"
    heart = scene(shape((200, 200), shape="heart", stripes={"runs": "forward"}, edge={"kind": "torn"})); assert seen(heart, 1)[0, 0] == 0 and seen(heart, 1)[200, 120] == 255
    assert (np.asarray(heart.render(0.1)) != np.asarray(heart.render(1.2))).any()


def test_colors():
    red = {"colors": {"main": "#FF0000"}}
    assert near(px(scene(shape(color="main"), **red), 0, 9, 9), "#FF0000") and near(px(scene(shape(color="cool"), **red), 0, 9, 9), C["cool"])
    slide = lambda **k: {"type": "slide", "start": 0, "duration": 4, "layers": [shape(color="main")], **k}
    assert near(px(scene(slide(), **red), 0, 9, 9), "#FF0000") and near(px(scene(slide(colors={"main": "#00FF00"}), shape((10, 10), color="main"), **red), 0, 9, 9), "#00FF00")
    linked = scene({"type": "slide", "start": 0, "duration": 4, "use": "A"}, shared={"A": {"layers": [shape(color="main")]}}, **red); assert near(px(linked, 0, 9, 9), "#FF0000")
    b = scene(shape((100, 100), color="light", edge={"kind": "bands", "params": {"colors": "main none dark", "width": 60}}), **red); assert near(px(b, 0, 60, 200), "#FF0000") and near(px(b, 0, 20, 200), C["dark"])
    said = {"type": "text", "text": "main", "name": "main", "color": "main"}; assert palette.painted(said, C) == {**said, "color": C["main"]}, "only colors are names of roles"
    assert palette.painted({"colors": "main-road #abc"}, C) == {"colors": "main-road #abc"}


def test_every_color_setting_knows_the_roles():
    is_ = lambda p: p.kind == "colors" or isinstance(p.default, str) and p.default.startswith("#")
    have = {k for s in presets.SCHEMA.values() for k, p in s.items() if is_(p)} | {k for e in edges.EDGES.values() for k, p in e.params.items() if is_(p)}
    have |= {k for e in effects.listing() for k, p in (e.get("params") or {}).items() if isinstance(p, dict) and str(p.get("default")).startswith("#")}
    assert have <= palette.KEYS, have - palette.KEYS


def test_check():
    bad = lambda *ls, **k: [x["text"] for x in check.check({"width": W, "height": H, "fps": 20, "duration": 4, "layers": list(ls), **k}, None)]
    assert bad(ribbon(line="wave", runs="left"), shape(color="main", stripes={"colors": "main none #123456"}), colors={"main": "#FF0000"}) == []
    assert any("did you mean `width`" in t for t in bad({"type": "ribbon", "ribbon": {"widht": 5}})) and any("points" in t for t in bad(ribbon(line="through points"))) and any("role" in t for t in bad(colors={"mian": "#FF0000"}))
    assert any("lines" in t for t in bad(shape(stripes={"colors": "lines"}))) and any("`main`" in t for t in bad(colors={"main": "warm"}))
    assert {"ribbon", "stripes", "colors"} <= set(tools.catalog())


def test_the_last_frame_stays():
    """The sound of a part can be a hair shorter than its picture."""
    d = tempfile.mkdtemp(); p = os.path.join(d, "tone.wav"); subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "sine=440:d=3", p], check=True)
    sc = Scene({"width": 64, "height": 64, "fps": 30, "duration": 3, "music": {"audio": p}, "layers": [shape((64, 64))]}, d)
    for a, b in ((0.337, 1.004), (0, 1.03), (2.2, 3)):
        out = export(sc, d, "x", ["preview"], t0=a, t1=b)[0]; n = subprocess.run(["ffprobe", "-v", "error", "-count_frames", "-select_streams", "v", "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", out], capture_output=True, text=True).stdout.strip()
        assert int(n.strip(",")) == round((b - a) * 30), (a, b, n)


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
