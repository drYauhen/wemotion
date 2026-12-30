"""Slides placed by the slide they are in: panels, carousel, and frames of slides."""
import sys, os, copy
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import arrange, edges, tools
from motion.scene import Scene

W, H = 480, 270
RED, GREEN, BLUE, WHITE = (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)


def rect(c, w=W, h=H, **more): return {"type": "shape", "shape": "rect", "size": [w, h], "color": "#%02X%02X%02X" % c, "position": [W / 2, H / 2], **more}
def slide(c, dur=4, **more): return {"type": "slide", "start": 0, "duration": dur, "layers": [rect(c)], **more}
def scene(layers, **more): return Scene({"width": W, "height": H, "fps": 24, "layers": layers, **more})
def px(im, x, y): return tuple(int(v) for v in np.asarray(im)[int(y), int(x)][:3]) if np.asarray(im)[int(y), int(x)][3] > 250 else None
def near(a, b): return a is not None and max(abs(x - y) for x, y in zip(a, b)) <= 3


def test_boxes():
    b = arrange.boxes({"gap": 20, "margin": 10}, 2, (400, 200))
    assert b == [(10, 10, 180, 180), (210, 10, 180, 180)], b
    b = arrange.boxes({"gap": 0, "margin": 0, "widths": [3, 1], "direction": "down"}, 2, (400, 200))
    assert b == [(0, 0, 400, 150), (0, 150, 400, 50)], b


def test_panels_side_by_side():
    s = scene([slide(RED), slide(GREEN), slide(BLUE)], panels={"gap": 20, "margin": 10, "color": "#FFFFFF", "shadow": False}); assert not s.warnings
    for rest in (False, True):
        im = s.render(1, rest)
        assert [near(px(im, x, 135), c) for x, c in ((80, RED), (240, GREEN), (400, BLUE), (3, WHITE))] == [True] * 4
    assert px(scene([slide(RED), slide(GREEN)], panels={"shadow": False}).render(1), 240, 135) is None


def test_focus_and_closer():
    two = {"type": "slide", "start": 0, "duration": 4, "layers": [rect(RED), rect(GREEN, W // 2, position=[W * .75, H / 2])]}
    def seen(**m): return px(scene([{**two, **m}, slide(BLUE)], panels={"gap": 0, "margin": 0, "shadow": False}).render(1), 100, 135)
    assert near(seen(focus=[0, 0.5]), RED) and near(seen(focus=[1, 0.5]), GREEN) and near(seen(focus=[1, 0.5], scale=2), GREEN)


def test_over_and_behind():
    p = {"gap": 40, "margin": 20, "color": "#FFFFFF", "shadow": False, "edge": {"kind": "line", "params": {"width": 10, "color": "#000000"}}}
    band = {"type": "slide", "start": 0, "duration": 4, "layers": [rect(BLUE, W, 60)]}
    def row(way):
        im = scene([slide(RED), slide(GREEN), {**band, "aside": way}], panels=p).render(1)
        return [px(im, x, 135) for x in (100, 24, 240, 380)]   # in the panel, on its frame, between, in the other
    assert all(near(c, BLUE) for c in row("over"))
    a = row("behind"); assert near(a[0], BLUE) and near(a[1], (0, 0, 0)) and near(a[2], WHITE) and near(a[3], BLUE), a
    # any layer can be behind, wherever it stands in the list
    im = scene([rect(BLUE, W, 60, aside="behind"), slide(RED), slide(GREEN)], panels=p).render(1)
    assert near(px(im, 100, 135), BLUE) and near(px(im, 240, 135), WHITE) and near(px(im, 100, 60), RED)


def test_aside_is_one_word_for_all_behaviours():
    ball = {**slide(BLUE), "size": [60, 60], "position": [240, 135], "aside": "over"}; three = lambda: [slide(RED), slide(GREEN), dict(ball)]
    for how in ({"panels": {}}, {"carousel": {}}, {"relay": {}}, {"relay": {"every": "bar"}}):
        for t in (0.6, 2.2): assert near(px(scene(three(), **how).render(t), 240, 135), BLUE), how      # there all the time, in its place
    assert all(s.layer.spec.get("aside") is None for s in scene([rect(RED, 90, 90), dict(rect(GREEN, 50, 50), aside="behind")], relay={}).relay.spots)


def test_every_edge():
    for kind in edges.EDGES:
        s = scene([slide(RED, edge={"kind": kind}, scale=0.5)]); assert not s.warnings
        im = s.render(1); assert near(px(im, W / 2, H / 2), RED), kind
        assert np.array_equal(np.asarray(im), np.asarray(scene([slide(RED, edge={"kind": kind}, scale=0.5)]).render(1))), kind
    s = scene([slide(RED, edge={"kind": "gold"})]); assert any("gold" in w for w in s.warnings); s.render(1)
    s = scene([slide(RED, edge={"kind": "film"}, scale=0.3, strip={"speed": 50, "gap": 10})]); s.render(1); s.render(1, True)


def row(**c): return scene([slide(RED, 4), slide(GREEN, 4, start=4), slide(BLUE, 4, start=8)], carousel={"time": 2, "gap": 20, **c})


def test_carousel():
    s = row(); assert not s.warnings
    assert near(px(s.render(1), 5, 5), RED) and near(px(s.render(6), 5, 5), GREEN) and near(px(s.render(11), 5, 5), BLUE)
    im = s.render(4)   # half way: two screens, darker, and nothing in the corner
    assert px(im, 5, 5) is None and px(im, 120, 135)[0] > 90 and px(im, 360, 135)[1] > 90
    im = s.render(3.3); assert near(px(im, 240, 135), RED) and px(im, 476, 135)[1] in range(60, 200)
    im = row(fill=False).render(1); assert px(im, 3, 135)[2] > 60 and px(im, 476, 135)[1] > 60 and near(px(im, 240, 135), RED)
    assert px(row(fill=False, ring=False).render(1), 3, 135) is None
    assert near(px(s.render(1, True), 5, 5), RED)


def test_when_a_screen_starts():
    late = {"type": "slide", "start": 4, "duration": 4, "layers": [rect(GREEN), {**slide(BLUE), "start": 0.5}]}
    def middle(begin, t): return px(scene([slide(RED, 4), copy.deepcopy(late)], carousel={"time": 2, "begin": begin}).render(t), 350, 135)
    a, b = middle("front", 4), middle("seen", 4)
    assert a[1] > 60 > a[2] and b[2] > 60 > b[1], (a, b)


def test_inside_a_slide_and_shared():
    inner = {"panels": {"gap": 0, "margin": 0, "shadow": False}, "layers": [slide(RED), slide(GREEN)]}
    a = scene([{"type": "slide", "start": 0, "duration": 4, **inner}]).render(1)
    b = scene([{"type": "slide", "start": 0, "duration": 4, "use": "two"}], shared={"two": inner}).render(1)
    assert near(px(a, 100, 135), RED) and near(px(a, 380, 135), GREEN) and np.array_equal(np.asarray(a), np.asarray(b))


def test_all_defaults_inside_a_slide():
    """`panels: {}` and `carousel: {}` are what the app writes first; a slide does the same with its slides as the project."""
    kids = [slide(RED, 4), slide(GREEN, 4, start=4)]; band = {"type": "slide", "start": 0, "duration": 8, "layers": [rect(BLUE, W, 60)], "aside": "behind"}
    for key, ls in (("carousel", kids), ("panels", [band, slide(RED, 8), slide(GREEN, 8)])):
        a = scene(copy.deepcopy(ls), **{key: {}}); b = scene([{"type": "slide", "start": 0, "duration": 8, key: {}, "layers": copy.deepcopy(ls)}])
        for t in (1, 3.2, 4, 5): assert np.array_equal(np.asarray(a.render(t)), np.asarray(b.render(t))), (key, t)
        plain = scene([{"type": "slide", "start": 0, "duration": 8, "layers": copy.deepcopy(ls)}])
        assert not np.array_equal(np.asarray(plain.render(4)), np.asarray(b.render(4)))
        if key == "panels": assert px(b.render(1), 100, 135) == BLUE


def test_no_behaviour_is_a_plain_pile():
    """Without panels or a carousel two slides at the same time lie over each other, in the project and in a slide."""
    small = {"type": "slide", "start": 0, "duration": 4, "layers": [rect(GREEN, 100, 100)]}
    a = scene([slide(RED), small]); b = scene([{"type": "slide", "start": 0, "duration": 4, "layers": [slide(RED), small]}])
    for s in (a, b): im = s.render(1); assert px(im, 240, 135) == GREEN and px(im, 20, 20) == RED and px(im, 460, 250) == RED


def test_empty_and_one():
    for k in ("panels", "carousel"):
        for ls in ([], [rect(RED)], [slide(RED)]): scene(ls, duration=4, **{k: {}}).render(1)


def test_catalog():
    c = tools.catalog(); assert {"torn", "line", "film"} <= {f["name"] for f in c["edges"]} and "gap" in c["panels"] and "begin" in c["carousel"]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
