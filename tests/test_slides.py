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
    got, _ = slides.settle(ls, {})
    assert [l["start"] for l in got if l["type"] == "slide"] == [2, 5, 8] and slides.length(got) == 10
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


def test_pins():
    song = {"music": True}
    ls = [slide([RED], start=1, duration=9, pin={"start": {"section": "Chorus", "plus": -0.5}, "end": {"section": "Chorus", "edge": "end"}}),
          slide([BLUE], start=2, duration=2, pin={"start": {"marker": "Drop"}}), slide([RED], start=3, duration=2, pin={"start": {"marker": "gone"}})]
    sc = scene(ls, markers=[{"t": 6, "name": "Drop"}], **song)
    assert sc.slide_times() == [(9.5, 30.5), (6.0, 2.0), (3.0, 2.0)] and len(sc.warnings) == 1, (sc.slide_times(), sc.warnings)
    # inside a slide the mark is where the song is heard, and markers are its own
    deep = scene([slide([slide([RED], duration=1, pin={"start": {"section": "Chorus"}}), slide([RED], duration=1, pin={"start": {"marker": "m"}})],
                        start=4, duration=20, markers=[{"t": 2, "name": "m"}])], **song)
    assert deep.layers[0].units[0].sprite.scene.slide_times() == [(6.0, 1.0), (2.0, 1.0)]
    # a section lasts until the next one, also when the words leave a hair between them
    s = {"_song": {"sections": [{"name": "A", "start_s": 0, "end_s": 4.98}, {"name": "B", "start_s": 5, "end_s": 9}]}}
    assert slides.mark_time({"section": "A", "edge": "end"}, s) == 5 and slides.mark_time({"section": "B", "edge": "end"}, s) == 9
    assert slides.mark_time({"section": "A", "n": 2}, s) is None


def test_words_and_beats():
    from motion import music
    line = lambda t, *ws: {"text": t, "start_s": ws[0][1], "end_s": ws[-1][2], "words": [{"text": w, "start_s": a, "end_s": b} for w, a, b in ws]}
    one, two = line("I'm fine, fine!", ("I'm", 1, 1.2), ("fine,", 1.5, 1.8), ("fine!", 2, 2.4)), line("Fine by me", ("Fine", 5, 5.5), ("by", 5.6, 5.8), ("me", 6, 30))
    s = {"_song": {"lines": [one, two, {**one, **line("I'm fine, fine!", ("I'm", 11, 11.2), ("fine,", 11.5, 11.8), ("fine!", 12, 12.4))}]}, "_clock": music.Clock({"beat_s": [0.5, 1, 1.5]}, offset=10)}
    at = lambda **m: slides.mark_time(m, s)
    assert at(word="Fine") == 1.5 and at(word="fine", n=3) == 5 and at(word="FINE", line="fine by me") == 5 and at(word="fine", line="I'm fine, fine", n=3) == 11.5
    assert at(word="fine", edge="end") == 1.8 and at(word="fine", edge="line", plus=0.1) == 2.5 and at(word="me", edge="end") == 9      # a stretched last word
    assert at(word="fine", n=6) is None and at(word="fine", line="gone") is None and at(beat=2) == 11 and at(beat=4) is None and at(beat=0) is None
    # a gone word leaves the layer where it was, and says so; the song moves and the layer with it
    ls, warns = slides.settle([{"type": "text", "name": "A", "start": 7, "duration": 2, "pin": {"start": {"word": "fine", "line": "gone"}}}, {"type": "text", "start": 0, "pin": {"start": {"word": "by"}, "end": {"word": "by", "edge": "line"}}}], s)
    assert (ls[0]["start"], ls[0]["duration"]) == (7, 2) and "“Fine by me”" in warns[0] and len(warns) == 1 and (ls[1]["start"], round(ls[1]["duration"], 3)) == (5.6, 3.4)
    assert slides.mark_time({"word": "by"}, {"_song": slides.shift_song(s["_song"], 4)}) == 5.6 - 4


def test_transitions():
    from motion.transitions import TRANSITIONS
    full = lambda c: {"type": "shape", "size": [W, H], "color": c}
    row = lambda tr, a=None: scene([slide([full("#FF0000")], gap=0, duration=3, **(a or {})), slide([full("#0000FF")], gap=0, duration=3, transition=tr)], duration=6)
    cut = row(None)
    for n in TRANSITIONS:
        sc = row({"preset": n, "duration": 1}); assert not sc.warnings and sc.slide_times() == [(0, 3), (3, 3)]
        for t in (2.99, 4.0, 5): assert same(px(sc, t), px(cut, t)), (n, t)
        mid = px(sc, 3.5); assert mid[..., 3].min() > 250, n      # never a hole between the slides
        if n != "flash": assert mid[..., 0].max() > 100 and mid[..., 2].max() > 100, n   # both are seen
        assert same(px(sc, 3.4, rest=True), px(cut, 3.4, rest=True))
        small = px(sc, 3.5, scale=0.5); big = np.asarray(sc.render(3.5).resize((W // 2, H // 2), 4)).astype(int)
        assert abs(small - big).mean() < 6, (n, abs(small - big).mean())   # a half-size preview shows the same moment
    push = row({"preset": "push", "duration": 1, "easing": "linear", "params": {"from": "right"}})
    assert px(push, 3.5)[90, 40, 0] == 255 and px(push, 3.5)[90, 280, 2] == 255


def test_old_slide_plays_on():
    """Under a transition the slide before goes on moving, and so do the slides inside it."""
    bar = {"type": "shape", "size": [20, H], "color": "#FFFFFF", "move": {"x": [[0, -100], [4, 100, "linear"]]}}
    top = slide([], start=2, duration=2, transition={"preset": "flash", "duration": 1, "params": {"color": "#00000000"}})
    sc = scene([slide([slide([bar], duration=2)], start=0, duration=2), top]); ref = scene([slide([bar], start=0, duration=9)])
    for t in (2.2, 2.8): assert same(px(sc, t), px(ref, t)), t
    assert px(sc, 3.1).max() == 0


def test_transition_from_below_warns():
    sc = scene([slide([BLUE], start=2, duration=2, name="B", transition={"preset": "fade"}), slide([RED], start=0, duration=2)])
    assert any("above" in w for w in sc.warnings)


def test_shared_content():
    made = {"a": {"layers": [BLUE]}, "b": {"layers": [slide(None, use="a", start=1, duration=5), RED]}, "unused": {"layers": [RED]}}
    use = lambda n, **k: {"type": "slide", "use": n, "duration": 4, **k}
    sc = scene([use("a", start=0), use("a", start=10, **{"from": 1}), use("b", start=20, duration=9)], shared=made)
    own = scene([slide([BLUE], start=0, duration=4), slide([BLUE], start=10, duration=4, **{"from": 1}),
                 slide([slide([BLUE], start=1, duration=5), RED], start=20, duration=9)])
    for t in (0.3, 5, 10.2, 13, 21.4, 25): assert same(px(sc, t), px(own, t)), t
    assert not sc.warnings and slides.used({"layers": [use("b")], "shared": made}) == {"a", "b"}
    # each place hears the song where it stands
    lyr = {"type": "lyrics", "font": ["Arial Black"]}; big = dict(music=True, width=1920, height=1080)
    two = scene([use("w", start=0, duration=9), use("w", start=16, duration=9)], shared={"w": {"layers": [lyr]}}, **big)
    for t in (4.5, 16.5): assert same(px(two, t, scale=0.25), px(scene([lyr], **big), t, scale=0.25)), t


def test_shared_mistakes_warn():
    sc = scene([{"type": "slide", "use": "a", "duration": 3}, {"type": "slide", "use": "gone", "duration": 3}],
               shared={"a": {"layers": [RED, {"type": "slide", "use": "a", "duration": 3}]}})
    assert px(sc, 1).max() > 0 and any("inside itself" in w for w in sc.warnings) and any("not in the project" in w for w in sc.warnings)


def test_small_slide():
    """A slide with a canvas of its own is a small transparent picture that can stand anywhere."""
    dot = {**RED, "size": [40, 30], "position": [30, 25]}
    sc = scene([{**BLUE, "in": None}, slide([dot], size=[60, 50], position=[230, 100])])
    want = scene([{**BLUE, "in": None}, {**dot, "position": [230, 100]}])
    assert abs(px(sc, 1) - px(want, 1)).max() <= 2
    assert sc.layout()[1]["box"] == [200, 75, 60, 50]
    half = px(scene([slide([dot], size=[60, 50], position=[230, 100], scale=0.5)]), 1)
    ys, xs = np.nonzero(half[..., 3] > 127); assert abs(np.ptp(xs) - 19) <= 1 and abs(np.ptp(ys) - 14) <= 1 and abs(xs.mean() - 230) < 1


def test_fit_slide():
    deep = slide([{**RED, "size": [20, 20], "position": [240, 100]}])
    s = slide([{**RED, "position": [250, 60]}, {**RED, "position": [200, 60], "move": {"y": [[0, 0], [4, 50, "linear"]]}}, deep], duration=4)
    f = tools.fit_slide(s, {**BASE, "layers": [s]}); w, h = f["size"]
    assert w < 180 and h < 130, f["size"]
    small = {**s, "size": f["size"], "layers": f["layers"], "position": [BASE["width"] / 2 + f["offset"][0], BASE["height"] / 2 + f["offset"][1]]}
    for t in (0, 2, 3.9): assert abs(px(scene([small]), t) - px(scene([s]), t)).mean() < 0.3, t


def test_strip():
    """A running row: endless, only of what is in view, each row and figure where the numbers put it."""
    dot = slide([{**RED, "size": [20, 20], "position": [10, 10]}], size=[20, 20], position=[W / 2, 100])
    def reds(sc, t, y=100):
        on = np.nonzero(px(sc, t)[y, :, 3] > 127)[0]; return on
    still = scene([{**dot, "strip": {"gap": 30, "speed": 0}}])
    xs = reds(still, 3); assert W / 2 in xs and W / 2 + 50 in xs and W / 2 + 25 not in xs
    run = scene([{**dot, "strip": {"gap": 30, "speed": 10, "direction": "right"}}])
    assert same(px(run, 0), px(run, 5)) and same(px(run, 0), px(run, 35))        # one step further it is the same row
    assert np.array_equal(reds(run, 1)[:-10], (reds(run, 0) + 10)[:len(reds(run, 1)) - 10]) or 10 + W // 2 in reds(run, 1)
    left = scene([{**dot, "strip": {"gap": 30, "speed": 10}}]); assert W // 2 - 14 in reds(left, 1) and W // 2 + 4 not in reds(left, 1)
    two = scene([{**dot, "strip": {"gap": 30, "speed": 0, "rows": 2, "row_gap": 40}}])
    assert W // 2 in reds(two, 0, 70) and W // 2 not in reds(two, 0, 130) and W // 2 + 25 in reds(two, 0, 130)
    up = scene([{**dot, "strip": {"gap": 30, "speed": 0, "direction": "up"}}]); ys = np.nonzero(px(up, 0)[:, W // 2, 3] > 127)[0]
    assert {H // 2, H // 2 - 50} <= set(ys) and H // 2 - 25 not in ys
    assert up.layout()[0]["box"] == [W / 2 - 10, 0, 20, H]


def test_strip_without_a_gap_has_no_seam():
    """Edge to edge it is one endless picture: nothing behind shows through between two figures while they run, at any size, in any direction."""
    wall = {"type": "shape", "size": [400, 400], "color": "#C04020", "position": [30, 30]}
    for more in ({}, {"direction": "up"}, {"rows": 2, "row_gap": 0}, {"offset": 0.3}):
        for scale in (1, 0.37):
            sc = scene([slide([wall], size=[61, 60], duration=10, scale=scale, strip={"gap": 0, "speed": 13, "counter": False, **more})])
            for t in (0, 0.11, 0.37, 1.7):
                p = px(sc, t); line = (p[:, W // 2] if more.get("direction") else p[H // 2])[2:-2].astype(int)
                assert line[:, 3].min() >= 254 and np.ptp(line[:, :3], axis=0).max() <= 3, (more, scale, t, line[:, 3].min(), np.ptp(line[:, :3], axis=0))


def test_strip_figures_out_of_step():
    move = {**RED, "size": [10, 10], "position": [10, 5], "move": {"y": [[0, 0], [100, 100, "linear"]]}}
    sc = scene([slide([move], size=[20, 60], duration=10, strip={"gap": 20, "speed": 0, "offset": 5})]); sp = sc.layers[0].units[0].sprite
    a = px(sc, 1); col = lambda i: np.nonzero(a[:, W // 2 + 40 * i, 3] > 127)[0].mean()
    assert abs(col(1) - col(0) - 5) < 0.6 and abs(col(2) - col(0) - 10) < 0.6
    n = []; real = sp.scene.render; sp.scene.render = lambda *x, **k: n.append(1) or real(*x, **k)
    px(sc, 2); assert len(n) <= sp.KINDS


def test_unused_shared_is_not_saved():
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "scene.yaml")
        tools.save_yaml({**BASE, "duration": 3, "shared": {"a": {"layers": [RED]}, "old": {"layers": [RED]}}, "layers": [{"type": "slide", "use": "a", "duration": 3}]}, p)
        assert list(load(p)["shared"]) == ["a"]


for n, f in list(globals().items()):
    if n.startswith("test_"): f(); print("ok", n)
