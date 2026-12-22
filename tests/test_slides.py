"""Checks for slides inside slides. Run: .venv/bin/python tests/test_slides.py"""
import copy, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import slides, tools
from motion.music import Clock
from motion.scene import Scene, load

W, H = 320, 180
BASE = {"width": W, "height": H, "fps": 30}
RED = {"type": "shape", "size": [100, 60], "color": "#FF0000", "position": [90, 90]}
BLUE = {"type": "shape", "size": [100, 60], "color": "#0000FF", "position": [200, 90], "in": {"preset": "slide", "duration": 1}}
SONG = {"duration_s": 40, "sections": [{"name": "Verse", "kind": "verse", "start_s": 0, "end_s": 10}, {"name": "Chorus", "kind": "chorus", "start_s": 10, "end_s": 40}],
        "lines": [{"id": f"L{i}", "kind": "lead", "section": "Verse" if i < 3 else "Chorus", "start_s": 4.0 * i, "end_s": 4.0 * i + 3,
                   "words": [{"id": f"L{i}.W1", "text": f"word{i}", "start_s": 4.0 * i, "end_s": 4.0 * i + 1}]} for i in range(9)]}


def scene(layers, music=False, **k):
    s = {**BASE, "duration": 40, "layers": copy.deepcopy(layers), **k}
    if music: s["_song"], s["_clock"] = SONG, Clock({"beat_s": [i * 0.5 for i in range(80)], "bpm": 120}, SONG["sections"])
    return Scene(s)


def slide(layers, **k): return {"type": "slide", "duration": 40, "layers": layers, **k}
def px(sc, t, **k): return np.asarray(sc.render(t, **k)).astype(int)
def same(a, b): return np.array_equal(a, b)


def test_any_depth_is_the_same_picture():
    flat, deep = scene([RED, BLUE]), scene([slide([slide([slide([RED, BLUE])])])])
    for t in (0, 0.3, 5): assert same(px(flat, t), px(deep, t))
    assert same(px(flat, 1, scale=0.5), px(deep, 1, scale=0.5)) and same(px(flat, 1, rest=True), px(deep, 1, rest=True))


def test_own_time_and_window():
    sc = scene([slide([BLUE], start=5, duration=3)])
    assert px(sc, 4.9).max() == 0 and px(sc, 8.0).max() == 0
    assert same(px(sc, 5.4), px(scene([BLUE]), 0.4))
    assert same(px(scene([slide([BLUE], start=5, duration=3, **{"from": 0.5})]), 5.2), px(scene([BLUE]), 0.7))


def test_row():
    ls = [slide([], start=2, duration=3), RED, slide([], gap=0, duration=4), slide([], gap=-1, duration=2)]
    assert slides.place(ls) == {0: 2.0, 2: 5.0, 3: 8.0} and slides.length(ls) == 10
    assert Scene({**BASE, "layers": ls}).duration == 10


def test_song_is_heard_where_the_slide_stands():
    lyr = {"type": "lyrics", "font": ["Arial Black"]}
    root = scene([lyr], music=True, width=1920, height=1080)
    deep = scene([slide([slide([lyr], start=5, duration=20)], start=10, duration=25)], music=True, width=1920, height=1080)
    for t in (16.2, 20.5, 28.1): assert same(px(root, t, scale=0.25), px(deep, t, scale=0.25)), t
    assert px(deep, 16.2, scale=0.25).max() > 0
    inner = deep.layers[0].units[0].sprite.scene.layers[0].units[0].sprite.scene
    assert inner.clock.beat(3)[0] == root.clock.beat(18)[0] and inner.clock.section(0)["name"] == "Chorus"
    # opened alone in the editor, a slide gets its place through the music offset
    trimmed = scene([slide([lyr], start=12, duration=10, **{"from": 2})], music=True, width=1920, height=1080)
    assert same(px(trimmed, 16.2, scale=0.25), px(root, 16.2, scale=0.25))


def test_flight_inside_a_slide_hides_wings():
    from motion import flight
    f = {"type": "flight", "when": [[1, 9]]}
    assert flight.on_screen({**BASE, "duration": 40, "layers": [slide([f], start=5, duration=6)]}) == [(6, 11)]


def test_transform_and_exit():
    mid = {**RED, "position": [W / 2, H / 2]}
    area = lambda sc: (px(sc, 1)[..., 3] > 127).sum()
    assert abs(area(scene([slide([mid], scale=1.5)])) / area(scene([mid])) - 2.25) < 0.1
    fade = scene([slide([RED], start=0, duration=4, out={"preset": "fade", "duration": 1})])
    assert px(fade, 2)[90, 90, 3] == 255 and 0 < px(fade, 3.5)[90, 90, 3] < 255


def test_old_files():
    one = {**BASE, "music": {"audio": "x"}, "slides": [{"name": "Song", "duration": 9, "markers": [{"t": 1, "name": "a"}], "layers": [RED]}]}
    up = slides.upgrade(one)
    assert "slides" not in up and up["layers"] == [RED] and up["duration"] == 9 and up["name"] == "Song" and up["markers"]
    two = {**BASE, "slides": [{"duration": 2, "layers": [RED]}, {"gap": 1, "duration": 3, "layers": [BLUE]}]}
    sc = Scene(two); assert sc.duration == 6 and sc.slide_times() == [(0, 2), (3, 3)] and px(sc, 2.5).max() == 0
    assert px(sc, 6).max() > 0   # the last frame stays at the very end
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "scene.yaml"); tools._dump_yaml(two, p); before = open(p).read()
        tools.save_yaml(two, p); tools.save_yaml(load(p), p)
        assert "slides:" not in open(p).read().split("layers:")[0] and open(os.path.join(d, "scene (before nested slides).yaml")).read() == before
        assert same(px(Scene(load(p)), 4), px(sc, 4))


for n, f in list(globals().items()):
    if n.startswith("test_"): f(); print("ok", n)
