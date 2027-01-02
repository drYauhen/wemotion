"""Every edge of the library on every kind of layer: nothing here names an edge, so a new one is tried by itself (motion/edges).
Run: .venv/bin/python tests/test_edges.py"""
import os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = os.environ.setdefault("WEMOTION_TEST_TMP", tempfile.mkdtemp()); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from PIL import Image, ImageDraw
from motion import edges, form, paper, slides, tools
from motion.scene import Scene

W, H = 480, 320
RED, SIZE = (200, 40, 40), (240, 180)
POINTS = [[0.1, 0.05], [0.9, 0.15], [0.8, 0.95], [0.2, 0.9]]
path = lambda n: os.path.join(TMP, n)


def files():
    Image.new("RGB", SIZE, RED).save(path("flat.png"))
    im = Image.new("RGBA", SIZE); ImageDraw.Draw(im).ellipse((30, 15, 210, 165), fill=RED + (255,)); im.save(path("round.png"))
    two = Image.new("RGBA", (400, 180)); d = ImageDraw.Draw(two); [d.ellipse((x, 15, x + 150, 165), fill=RED + (255,)) for x in (20, 230)]; two.save(path("two.png"))
    with open(path("round.svg"), "w") as f: f.write('<svg xmlns="http://www.w3.org/2000/svg" width="240" height="180"><ellipse cx="120" cy="90" rx="90" ry="75" fill="#C82828"/></svg>')
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=0xC82828:size=240x180:rate=10:duration=1", "-pix_fmt", "yuv420p", path("flat.mp4")], check=True)


SLIDE = {"type": "slide", "start": 0, "duration": 1, "size": list(SIZE), "layers": [{"type": "shape", "size": list(SIZE), "color": "#C82828"}]}
OUT = {"outline": {"mask": "points", "points": POINTS}}
KINDS = {
    "picture": {"type": "image", "src": "flat.png"}, "picture, own outline": {"type": "image", "src": "flat.png", **OUT},
    "transparent picture": {"type": "image", "src": "round.png"}, "poses": {"type": "image", "src": "two.png", "figures": [[0.03, 0.05, 0.42, 0.9], [0.55, 0.05, 0.42, 0.9]]},
    "clip": {"type": "video", "src": "flat.mp4", "width": 240}, "clip, own outline": {"type": "video", "src": "flat.mp4", "width": 240, **OUT},
    "svg": {"type": "svg", "src": "round.svg"}, "shape": {"type": "shape", "size": list(SIZE), "color": "#C82828"}, "round shape": {"type": "shape", "shape": "ellipse", "size": list(SIZE), "color": "#C82828"},
    "slide": SLIDE, "strip": {**SLIDE, "strip": {"gap": 90, "speed": 0}}}


def shot(layer=None, t=0.35, **scene):
    s = Scene({"width": W, "height": H, "fps": 10, "duration": 1, **({"layers": [{"ground_shadow": False, **layer}]} if layer else {}), **scene}, TMP)
    assert not s.warnings, s.warnings
    return np.asarray(s.render(t)).astype(int)


def right(im, bare, what):
    """The picture is still there in the middle, its edge is another one, and nothing lies far from it."""
    assert abs(im[H // 2, W // 2, :3] - RED).max() < 12 and im[H // 2, W // 2, 3] == 255, what
    assert (abs(im - bare).max(2) > 30).sum() > 300, f"{what}: no edge is seen"
    assert im[0, W // 2, 3] == 0 or "strip" in what or "panel" in what, f"{what}: something lies far out"


def of(e): return {"kind": e, **({"params": {"width": 40}} if e == "bands" else {})}      # as wide as usual they are wider than these small panels


def test_every_edge_on_every_layer():
    for kind, layer in KINDS.items():
        bare = shot(layer)
        for e in edges.EDGES:
            edge = {**of(e), "seed": 3}; im = shot({**layer, "edge": edge}); right(im, bare, f"{e} on {kind}")
            assert (im == shot({**layer, "edge": edge})).all(), f"{e} on {kind}: not the same twice"


def test_every_edge_on_panels_and_pieces():
    kid = {k: v for k, v in SLIDE.items() if k != "size"}; kid["layers"] = [{"type": "shape", "size": [W, H], "color": "#C82828"}]
    pan = lambda **p: shot(layers=[kid, kid, kid], panels={"shadow": False, **p})
    torn = lambda **p: shot({"type": "image", "src": "flat.png", "pieces": {"count": 3, "seams": True, **p}})
    for e in edges.EDGES:
        right(pan(edge=of(e)), pan(), f"{e} on panels")
        a, b = torn(edge=of(e)), torn(); assert (abs(a - b).max(2) > 30).sum() > 300, f"{e} on pieces"


def test_every_setting():
    mask = Image.new("L", SIZE); ImageDraw.Draw(mask).ellipse((30, 15, 210, 165), fill=255); full = Image.new("L", SIZE, 255)
    for n, f in edges.EDGES.items():
        assert f.title and f.__doc__ and all(p.label and p.doc for p in f.params.values()), n
        for key, p in f.params.items():
            for v in p.choices or ([p.min, p.max, -999, 9999] if p.min is not None else [p.default, 5]):
                for m in (mask, full, Image.new("L", SIZE)):      # a figure, a full picture, nothing at all
                    got, pad = edges.cut(Image.new("RGBA", SIZE, RED), m, {"kind": n, "params": {key: v}}); assert got.size == (SIZE[0] + 2 * pad, SIZE[1] + 2 * pad)
    assert [e["name"] for e in tools.catalog()["edges"]] == list(edges.EDGES)


def test_unknown_edge():
    s = Scene({"width": W, "height": H, "duration": 1, "layers": [{**KINDS["picture"], "edge": {"kind": "gold"}}, {**SLIDE, "edge": {"kind": "gold"}}]}, TMP)
    assert sum("gold" in w for w in s.warnings) == 2; s.render(0.5)


def test_smaller_keeps_its_form():
    a = edges.around({"kind": "torn"}, (400, 300)); b = edges.around({"kind": "torn"}, (400, 300), 0.5); im = Image.new("RGBA", (400, 300), RED)
    big, small = a.put(im), b.put(im.resize((200, 150)))
    assert abs(np.asarray(big.resize(small.size, Image.BOX)).astype(int) - np.asarray(small))[..., 3].mean() < 6


def test_flowers_go_along_with_the_figure():
    """The edge of a moving figure is made for every frame anew: a small step may change it a little, never as a whole."""
    def flowers(x):
        m = Image.new("L", (300, 300)); ImageDraw.Draw(m).ellipse((60 + x, 60, 220 + x, 240), fill=255)
        return np.asarray(edges.make({"kind": "flowers"}, m).put(Image.new("RGBA", m.size, RED))).astype(int)
    a, b = flowers(0), flowers(1); assert (abs(a - b).max(2) > 60).sum() < 0.35 * (abs(a[..., :3] - RED).max(2) * (a[..., 3] > 0) > 60).sum()


def test_the_tear_seen_from_far_away():
    im = Image.new("RGBA", (500, 400), RED); got = lambda **p: np.asarray(edges.around({"kind": "torn", "params": {"rim": 8, **p}}, im.size).put(im)).astype(int)
    line = lambda a: np.argmax(a[..., 3] > 127, 0)[60:-60]; ragged = lambda **p: line(got(**p)).std()
    assert ragged(size=0.25) < 0.5 * ragged() < ragged(size=2)
    white = lambda a: a[(a[..., 3] == 255) & (a[..., 1] > 60)][:, 1].mean(); assert white(got(solid=0.4)) < 0.7 * white(got()) and (got(solid=0)[..., 1][got(solid=0)[..., 3] == 255] < 60).all()


def test_fine_settings_move_finely():
    for e, fn in edges.EDGES.items():
        for n, d in fn.params.items(): assert not isinstance(d.default, int) or isinstance(d.default, bool) or d.max is None or d.max - d.min > 5, f"{e}.{n}: a slider with whole steps only"


def test_round_corners():
    """One setting for all edges: a straight frame, one between leaning lines, a figure, a figure that comes nearer."""
    size = (500, 400); im = Image.new("RGBA", size, RED); m = Image.new("L", size); ImageDraw.Draw(m).rectangle((120, 100, 380, 300), fill=255)
    for e, fn in edges.EDGES.items():
        if "radius" not in fn.params: continue
        o = lambda r: {"kind": e, "params": {"radius": r, **({"rim": 4, "rough": 0.2} if "rough" in fn.params else {})}}
        lean = lambda o: form.Form(o, leans=(0.1, 0.05, -0.1, 0)).made(size); figure = lambda o: edges.make(o, m)
        for made in (lambda o: edges.around(o, size), lean, figure):
            if e == "line" and made is figure: continue      # around a figure it smooths only itself
            a, b = (np.asarray(made(o(r)).put(im)).astype(int)[..., 3] > 127 for r in (0, 90)); lost = (a & ~b).sum()
            assert b[b.shape[0] // 2, b.shape[1] // 2] and 300 < lost < 0.2 * a.sum(), (e, lost, a.sum())
        g = edges.grown(o(90), m, 1.5, edges.margin(o(90)) * 2 + 20); assert g.put(im).size == (g.size[0] + 2 * g.pad, g.size[1] + 2 * g.pad)


def test_worn():
    im = Image.new("RGBA", (900, 700), RED); got = lambda size=(900, 700), **p: np.asarray(edges.around({"kind": "worn", "params": p}, size).put(im.resize(size))).astype(int)
    bare = lambda a: a[..., 1] > 130; a = got(); b = bare(a); assert (a[..., 3] == 255).all() and not b[200:500, 250:650].any()      # the outline stays, the middle too
    corner = np.mean([b[:60, :60].mean(), b[:60, -60:].mean(), b[-60:, :60].mean(), b[-60:, -60:].mean()]); side = np.mean([b[:60, 300:600].mean(), b[-60:, 300:600].mean()]); assert corner > 2 * side > 0, (corner, side)
    assert not bare(got(wear=0)).any() and bare(got(wear=1)).mean() > 2 * b.mean()
    big = bare(got((960, 700))); assert (big[:300, :300] == b[:300, :300]).mean() > 0.99      # a frame that opens keeps its specks


def test_paper_from_the_background():
    """The wall behind a figure is its paper: nothing is cut along the figure, a thin thing the mask misses stays. Transparent things keep the paper of one color."""
    wall = (200, 222, 232); im = Image.new("RGB", (400, 300), wall); m = Image.new("L", im.size); ImageDraw.Draw(im).ellipse((120, 60, 280, 240), fill=RED); ImageDraw.Draw(m).ellipse((120, 60, 280, 240), fill=255)
    ImageDraw.Draw(im).line((276, 150, 288, 150), fill=(20, 20, 20), width=3)      # a hair, not in the mask
    def got(img=im.convert("RGBA"), **p): a, pad = edges.cut(img, m, {"kind": "scissors", "params": {"rim": 24, "paper": "#00FF00", **p}}); return np.asarray(a).astype(int), pad
    at = lambda g, x, y: g[0][y + g[1], x + g[1]]; near = lambda a, b, by=14: abs(a[:3] - b).max() < by
    color, own, bright = got(), got(sheet="background"), got(sheet="bright background")
    assert near(at(color, 290, 150), (0, 255, 0), 30) and near(at(own, 294, 150), wall) and at(bright, 294, 150)[:3].min() > 238, (at(own, 294, 150), at(bright, 294, 150))
    assert at(color, 286, 150)[:3].max() > 100 and all(at(g, 286, 150)[:3].max() < 80 for g in (own, bright))
    assert all(near(at(g, 200, 150), RED, 4) for g in (color, own, bright)) and (own[0][..., 3] == color[0][..., 3]).all()
    clear = im.convert("RGBA"); clear.putalpha(m); assert (got(clear)[0] == got(clear, sheet="background")[0]).all()
    shape = lambda **p: shot({**KINDS["round shape"], "edge": {"kind": "scissors", "params": p}}); assert (shape() == shape(sheet="background")).all()
    edge = {"kind": "scissors", "params": {"rim": 20, "sheet": "background"}}; a = shot({**KINDS["clip, own outline"], "edge": edge}); assert abs(a[a[..., 3] == 255][:, :3] - RED).max() < 45      # a clip of one color: paper and figure are the same


def test_outline_around_the_paper():
    m = Image.new("L", (400, 300)); ImageDraw.Draw(m).ellipse((120, 60, 280, 240), fill=255); im = Image.new("RGBA", m.size, RED)
    for p in ({}, {"smooth": 1}, {"gaps": "closed"}):
        a = np.asarray(edges.cut(im, m, {"kind": "scissors", "params": {"rim": 20, "paper": "#00FF00", **p}})[0]).astype(int); b, pad = edges.cut(im, m, {"kind": "scissors", "params": {"rim": 20, "paper": "#00FF00", "border": 12, "border_color": "#0000FF", **p}})
        b = np.asarray(b).astype(int); n = (b.shape[0] - a.shape[0]) // 2; same = b[n:-n, n:-n]; full = a[..., 3] == 255; assert abs(same[full] - a[full]).max() < 60 and abs(same[full] - a[full]).mean() < 6, p      # what was there stays as it was, only the grain is another one
        out = (b[..., 3] > 127).sum() - (a[..., 3] > 127).sum(); blue = (b[..., 2] > 200) & (b[..., 1] < 60) & (b[..., 3] == 255); assert 0.6 * out < blue.sum() and 5000 < out < 14000, (p, out, blue.sum())


def _ring(hole, at=(150, 150), size=(300, 300)):
    m = Image.new("L", size); d = ImageDraw.Draw(m); d.ellipse((30, 30, 270, 270), fill=255); d.ellipse((at[0] - hole, at[1] - hole, at[0] + hole, at[1] + hole), fill=0); return m


def test_gaps_inside_a_figure():
    """What has the setting cuts out a gap and gives it a rim, or leaves the picture in it. The outer edge is the same both ways."""
    im = Image.new("RGBA", (300, 300), RED); seen = 0
    for e, fn in edges.EDGES.items():
        if "gaps" not in fn.params: continue
        def got(hole, **p):
            o = {"kind": e, "params": {"rim": 8, **({"rough": 0.4} if "rough" in fn.params else {}), **p}}; made = edges.make(o, _ring(hole)); a = np.asarray(made.put(im)).astype(int); return a[made.pad:-made.pad, made.pad:-made.pad]
        a, b, full = got(50), got(50, gaps="closed"), got(0, gaps="closed"); seen += 1; rows, cols = np.mgrid[:300, :300]; far = np.hypot(rows - 150, cols - 150)
        assert a[150, 150, 3] == 0 and b[150, 150, 3] == 255 and (b == full).all(), e
        assert (a == b)[far > 85].all(), f"{e}: a gap changes the outer edge"
        ring = a[far < 60]; assert ((ring[:, 1] > 150) & (ring[:, 3] > 200)).sum() > 700, f"{e}: no paper along the gap"
        clear = [int((got(h)[..., 3][far < 100] < 128).sum()) for h in (6, 8, 12, 16, 20, 30, 50)]; assert clear[:2] == [0, 0] and clear == sorted(clear) and clear[-1] > 2500, (e, clear)      # opens little by little
        assert (got(7) == full).all() and got(14, least=0, rim=2)[150, 150, 3] == 0 and got(50, least=120)[150, 150, 3] == 255, e
    assert seen >= 3


def test_no_flash_of_a_gap_in_a_clip():
    from motion import video
    src = video.VideoSource(path("flat.mp4"), {"width": 300, "outline": {"mask": "auto"}, "edge": {"kind": "scissors"}})
    here = {4: 40, 7: 40, 8: 41, 9: 42}; src._shape = lambda i: _ring(here.get(i, 0)); hole = lambda i: np.asarray(src._steady(src._shape(i), i))[150, 150] == 0
    assert [hole(i) for i in (3, 4, 7, 8)] == [False, False, True, True] and src.moving
    assert not video.VideoSource(path("flat.mp4"), {"width": 300, "poses": 5, "outline": {"mask": "auto"}}).moving


def test_a_smooth_cut():
    """From chopped to one flowing line: fewer corners, the same place, and nothing of the figure is cut off, thin things neither."""
    import cv2
    m = Image.new("L", (400, 400)); d = ImageDraw.Draw(m); d.ellipse((90, 70, 310, 290), fill=255); d.polygon([(180, 280), (220, 280), (330, 385), (318, 390)], fill=255); d.line((100, 150, 20, 60), fill=255, width=9)
    fig = np.asarray(m) > 127; im = Image.new("RGBA", m.size, RED)
    def got(rim, **p): made = edges.make({"kind": "scissors", "params": {"rim": rim, "snip": 16, **p}}, m); return np.asarray(made.put(im)).astype(int), made.pad
    def corners(a):
        c = max(cv2.findContours((a[..., 3] > 127).astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)[0], key=len)[:, 0].astype(float); k = 7; u, v = np.roll(c, -k, 0) - c, c - np.roll(c, k, 0)
        turn = np.abs(np.arctan2(u[:, 0] * v[:, 1] - u[:, 1] * v[:, 0], (u * v).sum(1))); return np.percentile(turn, 97)
    for rim in (10, 45):
        (a, p), (h, _), (b, _) = got(rim), got(rim, smooth=0.5), got(rim, smooth=1); assert (got(rim, smooth=0)[0] == a).all()
        assert corners(b) < corners(a) * 0.9, (rim, corners(a), corners(b))
        for x in (h, b): assert (x[p:-p, p:-p, 3][fig] == 255).all() and abs((x[..., 3] > 127).sum() / (a[..., 3] > 127).sum() - 1) < 0.12, rim
    o = edges.easy({"kind": "scissors", "params": {"rim": 10, "snip": 60}}); assert o["params"]["snip"] == 6 and edges.easy({"kind": "line"}) == {"kind": "line"}


def test_a_cut_that_is_held():
    """The paper stays while the figure moves in it, all of the figure lies on it, a wide rim holds longer; a jump and a fast figure make a new one."""
    from motion import held, video
    n = 24; at = lambda i: 100 + round(12 * np.sin(i / 3)); figure = lambda x: (np.hypot(*(np.mgrid[:180, :240] - np.array([90, x])[:, None, None])) < 40)
    masks = np.array([figure(at(i)) for i in range(n)])
    cuts = lambda room, fewest=1, m=masks: held.plan(m, room, fewest)
    assert len(cuts(40)) == 1 and n > len(cuts(3)) > len(cuts(12)) > 1 and len(cuts(0.1)) > 12 and cuts(40)[0] == (0, n)
    assert min(b - a for a, b in cuts(0.1, 4)[:-1]) >= 4 and [a for a, _ in cuts(12)][1:] == [b for _, b in cuts(12)][:-1]
    far = np.array([figure(60)] * 3 + [figure(190)] * 3); assert cuts(500, 10, far) == [(0, 3), (3, 6)] and held.plan(masks[:0], 5, 1) == []
    empty = np.zeros((4, 180, 240), bool); assert cuts(9, 2, empty)[-1][1] == 4 and not held.around(empty, (240, 180), 9).any()
    hand = np.zeros((1, 180, 240), bool); hand[0, 60:120, 40:200] = True; hand[0, 40:60, 60:180:20] = True; hand[0, 40:60, 65:180:20] = True
    wide, near = held.around(hand, (240, 180), 25) > 0, held.around(hand, (240, 180), 0) > 0; assert (near == hand[0]).all() and wide[hand[0]].all() and wide[45, 71] and not wide[20].any()      # not round the fingers
    for e in edges.EDGES:
        s = video.VideoSource(path("flat.mp4"), {"width": 240, "outline": {"mask": "auto"}, "edge": {"kind": e, "hold": True, "params": {"rim": 30} if "rim" in edges.EDGES[e].params else {}}})
        s.clip.count = n; s.b = 2.4; s._small = lambda: (masks, 0); s._shape = lambda i: Image.fromarray(masks[i].astype(np.uint8) * 255); s.picture = lambda i: Image.new("RGB", SIZE, RED)
        a, b = (np.asarray(s._draw(i)).astype(int) for i in (0, 4)); p = s.pad
        assert abs(a[p + 90, p + at(0), :3] - RED).max() < 60 and (abs(a - b).max(2) > 60).any(), e
        if "rim" in edges.EDGES[e].params:
            assert s.stretch(0) == s.stretch(4) and (a[..., 3] == b[..., 3]).all() and (a[p:-p, p:-p, 3][masks[0]] == 255).all(), e      # the same paper, nothing cut off
            out = a[p:-p, p:-p][masks[4] & ~masks[0]]; assert (out[:, 1] > 150).mean() > 0.8, e      # bare paper where the figure is not now
    from motion import check
    spec = lambda kind, **o: {"width": W, "height": H, "duration": 1, "layers": [{**KINDS[kind], "outline": {"mask": "auto"}, "edge": {"kind": "scissors", **o}}]}
    assert not [m for m in check.check(spec("clip", hold=0.5), TMP) if "hold" in str(m)] and [m for m in check.check(spec("picture", hold=True), TMP) if "hold" in str(m)]


files()
if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
