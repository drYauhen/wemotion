"""The lines between panels: they lean, they move and stay as they lean, and neighbors make room. Run: .venv/bin/python tests/test_lines.py"""
import copy, os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import check, lines
from motion.scene import Scene

W, H = 960, 540
RED, GREEN, BLUE, GOLD, PAPER = "#C81E1E", "#1E9650", "#1E3CC8", "#DCAA28", "#FFFFFF"
def slide(name, color, **k): return {"type": "slide", "name": name, "start": 0, "duration": 12, "size": [1600, 900], "layers": [{"type": "shape", "size": [1600, 900], "color": color, "position": [800, 450]}], **k}
def three(**k): return [slide("A", RED, **k), slide("B", GREEN), slide("C", BLUE)]
def page(layers, route=(), **o): return {"width": W, "height": H, "fps": 24, "duration": 12, "layers": layers, "living_frame": {"gap": 20, "margin": 20, "color": PAPER, "edge": {"kind": "none"}, "states": {"inactive": {"bright": 1}}, "camera": {"time": 1, "follow": False}, "route": list(route), **o}}
def built(s):
    s = copy.deepcopy(s); o = s.get("living_frame") or s["panels"]
    if o.get("edge") == {"kind": "none"}: o["edge"] = {"kind": "comic", "params": {"width": 1, "style": "plain", "shadow": 0}}
    e = [x["text"] for x in check.check(s, None) if x["level"] == "error"]; assert not e, e; sc = Scene(s); assert not sc.warnings, sc.warnings; return sc
def pic(sc, t): return np.asarray(sc.render(t).convert("RGB")).astype(int)
def of(im, x, y): return min({"A": (200, 30, 30), "B": (30, 150, 80), "C": (30, 60, 200), "D": (220, 170, 40), "-": (255, 255, 255), "|": (27, 23, 20)}.items(), key=lambda c: np.abs(im[int(y), int(x)] - c[1]).sum())[0]
def spans(im, y):
    """[(who, from, to)] along a row of the picture."""
    out = []
    for x in range(W):
        w = of(im, x, y)
        if out and out[-1][0] == w: out[-1][2] = x
        else: out.append([w, x, x])
    return [tuple(s) for s in out if s[0] != "|" and s[2] - s[1] > 5]


def test_lines():
    s = lines.sides((0, 0, 400, 200)); assert lines.box(s) == (0, 0, 400, 200) and lines.outer((0, 0, 400, 200)) == (0, 0, 400, 200)
    a, b = lines.split(s, False, [1, 1], 20, [lines.lean(20)]); assert np.allclose(lines.box(a)[2] + 20 * np.hypot(1, lines.lean(20)), lines.box(b)[0], atol=1)
    assert lines.value(a[2], 0) > lines.value(a[2], 200) and np.allclose(lines.box(lines.sides(lines.box(a), [k for _, k in a])), lines.box(a))      # leans like /, and a box with its leans is the same as its lines
    x0, y0, x1, y1 = lines.outer(lines.box(a), [k for _, k in a]); i = lines.inner(lines.box(a), [k for _, k in a]); assert x1 > lines.box(a)[2] > i[2] and (x0, y0, y1) == (0, 0, 200)
    assert lines.leans({"slant": [10]}, 3)[1:] == [0, 0] and lines.lean(80) == lines.lean(40) and lines.lean(0) == 0


def test_slanted_panels():
    for kind in ("living_frame", "panels"):
        s = page(three(), slant=[12, -12]); s[kind] = {k: v for k, v in s.pop("living_frame").items() if kind == "living_frame" or k in ("gap", "margin", "color", "edge", "slant")}; s[kind]["shadow"] = False
        im = pic(built(s), 1); up, mid, low = (spans(im, y) for y in (40, 270, 500)); who = lambda r: [x[0] for x in r if x[0] != "-"]
        assert who(up) == who(mid) == who(low) == ["A", "B", "C"], (kind, up, mid, low)
        end = lambda r, n: next(x[2] for x in r if x[0] == n); assert abs(end(up, "A") - end(low, "A") - 460 * np.tan(np.radians(12))) < 4 and end(up, "B") < end(low, "B") - 80
        gap = lambda r: next(b[1] - a[2] for a, b in zip([x for x in r if x[0] != "-"], [x for x in r if x[0] != "-"][1:])); assert max(map(gap, (up, mid, low))) - min(map(gap, (up, mid, low))) <= 2      # as wide everywhere
    straight = page(three()); lean = page(three(), slant=0); assert np.array_equal(pic(built(straight), 1), pic(built(lean), 1))


def test_rows_follow_the_lines():
    row = {"type": "slide", "name": "Row", "start": 0, "duration": 12, "panels": {"direction": "down", "slant": 10}, "layers": [slide("B", GREEN), slide("D", GOLD)]}
    im = pic(built(page([slide("A", RED), row, slide("C", BLUE)], slant=[15, 0])), 1)
    assert [x[0] for x in spans(im, 60) if x[0] != "-"] == ["A", "B", "C"] and [x[0] for x in spans(im, 480) if x[0] != "-"] == ["A", "D", "C"]
    b, d = (next(x for x in spans(im, y) if x[0] == n) for y, n in ((60, "B"), (480, "D"))); assert b[1] - d[1] > 90 and abs(b[2] - d[2]) < 4      # the left side leans through both rows
    col = lambda x: next(y for y in range(100, 500) if of(im, x, y) == "-"); assert col(400) > col(560) + 20      # the line between them rises to the right


def test_neighbors_make_room():
    go = [{"active": "B", "at": 1, "stay": 4}, {}]; wide = {"active": {"open": 0.5, "frame": "own"}, "inactive": {"bright": 1}}
    for slant in (0, [10, -6]):
        s = page(three(), go, states=wide, slant=slant); sc = built(s); before, half, after = (spans(pic(sc, t), 270) for t in (0, 1.4, 4)); size = lambda r, n: next(x[2] - x[1] for x in r if x[0] == n)
        assert size(after, "B") > size(half, "B") > size(before, "B") and size(after, "A") < size(half, "A") < size(before, "A") and size(after, "C") < size(before, "C")
        for r in (before, half, after): assert [x[0] for x in r if x[0] != "-"] == ["A", "B", "C"] and all(16 <= x[2] - x[1] <= 26 for x in r if x[0] == "-"), r      # they never touch, and the space stays the same
        assert spans(pic(sc, 11), 270) == before
        s["living_frame"]["neighbors"] = "under"; under = spans(pic(built(s), 4), 270); assert size(under, "B") == size(after, "B") and size(under, "A") > 0
        a = built(s).camera.windows; assert a[(0,)].spots[1][:4] == a[(0,)].rest[:4]
    wide["active"]["open"] = 1; sc = built(page(three(), go, states=wide)); assert [x[0] for x in spans(pic(sc, 4), 270) if x[0] != "-"] == ["B"] and sc.layers[0].units[0].sprite.gone      # no room is left
    assert [x[0] for x in spans(pic(sc, 11), 270) if x[0] != "-"] == ["A", "B", "C"]


def test_neighbors_leave():
    """`neighbors: leave`: what is seen of a neighbor is a part of a frame that went out, its outer line is not on the page, in every direction. `shrink`: it stays whole, however little is left."""
    from motion import lines
    for down, slants in ((True, [lines.lean(-8)]), (True, [0.0]), (False, [lines.lean(8)])):
        size = 1600 if down else 900; all_ = lines.sides((0, 0, 900, 1600)); row = lines.Row(["A", "B"], down, [1, 1], 16, 20, slants); lo, hi = (1, 3) if down else (0, 2)
        rest = {n: lines.box(p) for n, p in lines.lay(row, all_).items()}; long = rest["A"][hi] - rest["A"][lo]
        for open_, other in (("B", "A"), ("A", "B")):
            for left in (120, 400):
                one = list(rest[open_]); one[lo if open_ == "B" else hi] = left if open_ == "B" else size - left; wide = {open_: lines.sides(one)}
                got = lines.box(lines.lay(row, all_, wide, True)[other]); assert abs(got[hi] - got[lo] - long) < 2 and (got[lo] < 0 if other == "A" else got[hi] > size), (down, other, got)
                assert 0 < (got[hi] if other == "A" else size - got[lo]) < left, got      # and a part of it is still seen
                got = lines.box(lines.lay(row, all_, wide)[other]); assert got[lo] >= 19 and got[hi] <= size - 19, got
            if slants[0]: continue
            one[lo if open_ == "B" else hi] = 24 if open_ == "B" else size - 24; got = lines.box(lines.lay(row, all_, {open_: lines.sides(one)}, True)[other]); assert got[hi] <= 0 or got[lo] >= size, got      # nothing worth seeing


def test_neighbors_of_a_visit():
    go = [{"active": "B", "at": 1, "stay": 3}, {"active": "B", "stay": 3, "neighbors": "leave"}, {}]; s = page(three(), go, states={"active": {"open": 0.5, "frame": "own"}, "inactive": {"bright": 1}})
    a = built(s).camera.windows[(0,)]; w = lambda q: a.spots[q][2] - a.spots[q][0]; assert w(1) < w(0) and abs(w(2) - w(0)) < 2 and a.spots[2][0] < 0
    s["living_frame"]["neighbors"] = "leave"; a = built(s).camera.windows[(0,)]; assert a.spots[1][:4] == a.spots[2][:4]


def test_room_in_rows():
    row = {"type": "slide", "name": "Row", "start": 0, "duration": 12, "panels": {"direction": "down"}, "layers": [slide("B", GREEN), slide("D", GOLD)]}
    s = page([slide("A", RED), row, slide("C", BLUE)], [{"active": "B", "at": 1, "stay": 4}], states={"active": {"open": 0.4, "frame": "own"}, "inactive": {"bright": 1}}); sc = built(s); a, b = pic(sc, 0), pic(sc, 4)
    size = lambda im, y, n: next((x[2] - x[1] for x in spans(im, y) if x[0] == n), 0); tall = lambda im, n: sum(of(im, 480, y) == n for y in range(0, H, 2))
    assert size(b, 150, "A") < size(a, 150, "A") and abs(size(b, 500, "D") - size(b, 100, "B")) <= 2 and tall(b, "D") < tall(a, "D") and tall(b, "B") > tall(a, "B")      # the row gets wider with it, the one below gets lower


def test_two_share_the_page():
    """Two active panels that open: side by side, none over the other, and the third one leaves."""
    wide = {"active": {"open": 1, "opens_to": "page", "frame": "own"}, "inactive": {"bright": 1}}; size = lambda r, n: next((x[2] - x[1] for x in r if x[0] == n), 0)
    for pair, slant, other in ((["A", "B"], 0, "C"), (["A", "C"], 0, "B"), (["A", "B"], [9, -7], "C"), (["B", "C"], [-12, 6], "A")):
        sc = built(page(three(), [{"active": pair, "at": 1, "stay": 6}, {}], states=wide, slant=slant)); got = {t: [spans(pic(sc, t), y) for y in (60, 270, 480)] for t in (1.3, 1.5, 1.7, 4)}
        for t, rs in got.items():
            for r in rs: assert [x[0] for x in r if x[0] in pair] == pair, (pair, t, r)
        r = got[4][1]; assert abs(size(r, pair[0]) - size(r, pair[1])) < 30 and size(r, pair[0]) > 400 and not size(r, other), r
        assert spans(pic(sc, 9), 270) == spans(pic(sc, 0), 270)
    small = lambda n, c: {**slide(n, c), "size": [450, 900], "layers": [{"type": "shape", "size": [450, 900], "color": c, "position": [225, 450]}]}      # they do not need the whole page
    sc = built(page([small("A", RED), slide("B", GREEN), small("C", BLUE)], [{"active": ["A", "C"], "at": 1, "stay": 6}], states={"active": {"open": 1, "frame": "own"}, "inactive": {"bright": 1}})); r = spans(pic(sc, 4), 270)
    a, c = (next(x for x in r if x[0] == n) for n in "AC"); assert 16 <= c[1] - a[2] <= 26 and a[1] > 100, r


def test_forms():
    s = page(three(shape="circle")); im = pic(built(s), 1); assert of(im, 30, 30) == "-" and of(im, 170, 270) == "A" and spans(im, 270)[1][0] == "A"
    s = page(three(shape="circle"), [{"active": "A", "at": 1}], states={"active": {"open": 1, "frame": "own"}, "inactive": {"bright": 1}}, slant=9); sc = built(s); im = pic(sc, 4); assert of(im, 480, 270) == "A" and of(im, 30, 30) == "-"
    assert any(x["level"] == "error" for x in check.check(page(three(shape="no such")), None)) and any(x["level"] == "error" for x in check.check(page(three(), slant="much"), None))


def test_held():
    """The camera cuts a leaning side off: it moves in and leans as before."""
    s = page(three(), [{"active": "B", "at": 1, "stay": 6}], slant=[10, -10], camera={"time": 1, "close": 1}, states={"inactive": {"bright": 1}}); sc = built(s); im = pic(sc, 4); up, low = spans(im, 120), spans(im, 480)
    a, b = (next(x for x in r if x[0] == "B") for r in (up, low)); assert a[1] > b[1] + 40 and a[2] < b[2] - 40, (up, low)
    sp = sc.layers[1].units[0].sprite; sc.camera.hold(4); assert sp.inset and max(sp.inset) > 0.01


def test_edges_and_behind():
    for kind in ("torn", "comic", "film", "flowers"): s = page(three(), slant=[14, -8], edge={"kind": kind}); im = pic(built(s), 1); assert of(im, 170, 270) == "A" and of(im, 800, 270) == "C", kind
    walker = {"type": "shape", "name": "Walker", "size": [960, 60], "color": GOLD, "position": [480, 270], "in_panels": "behind"}; s = page([*three(), walker], slant=[14, -8]); r = spans(pic(built(s), 1), 270)
    assert [x[0] for x in r if x[0] != "-"] == ["D"] * 3 and sum(x[0] == "-" for x in r) >= 4      # under the slanted frames


for n, f in list(globals().items()):
    if n.startswith("test_"): f(); print("ok", n)
