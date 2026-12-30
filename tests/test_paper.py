"""Checks for paper cutouts, video layers and pictures in pieces. Run: .venv/bin/python tests/test_paper.py"""
import json, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from PIL import Image
from motion import edges, paper
from motion.scene import Scene

W, H = 480, 270
POINTS = [[0.2, 0.1], [0.8, 0.1], [0.9, 0.9], [0.1, 0.9]]


def picture():
    p = os.path.join(TMP, "pic.png")
    if not os.path.exists(p):
        im = Image.linear_gradient("L").resize((400, 240)); Image.merge("RGB", (im, im.point(lambda v: 255 - v), im)).save(p)
    return p


def clip():
    """2 s, 10 fps, frame i is gray 10 + 10 * i."""
    p = os.path.join(TMP, "clip.mp4")
    if not os.path.exists(p):
        raw = b"".join(bytes([10 + 10 * i]) * (160 * 120 * 3) for i in range(20))
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "160x120", "-r", "10", "-i", "-",
                        "-c:v", "libx264", "-crf", "8", "-pix_fmt", "yuv420p", p], input=raw, check=True)
    return p


def scene(**layer):
    return Scene({"width": W, "height": H, "fps": 30, "duration": 4, "layers": [{"type": "image", "src": picture(), "width": 300, **layer}]}, TMP)


def same(a, b): return np.array_equal(np.asarray(a.convert("RGBa")), np.asarray(b.convert("RGBa")))


def test_edges():
    img = Image.open(picture()).convert("RGBA"); m = paper.polygon(img.size, POINTS)
    out = {}
    for e in ("scissors", "torn", "mixed", None):
        p, pad = edges.cut(img, m, {"kind": e, "seed": 3}); q, _ = edges.cut(img, m, {"kind": e, "seed": 3})
        assert same(p, q) and p.size == (400 + 2 * pad, 240 + 2 * pad)   # the same settings, the same paper
        out[e] = np.asarray(p.getchannel("A"))[pad:pad + 240, pad:pad + 400] > 127
    base = np.asarray(m) > 127
    assert abs(out[None].sum() - base.sum()) < 5 and out["scissors"].sum() > base.sum() * 1.05
    # partly torn: the untouched side is cut like with scissors, the torn side is not
    d = out["mixed"] ^ out["scissors"]; assert d[:90].sum() < 20 and d[150:].sum() > 200


def test_pieces_cover_the_picture():
    sc = scene(pieces={"count": 12, "seams": True}, ground_shadow=False); plain = scene()
    a, b = sc.render(1), plain.render(1)
    inner = (100, 55, 380, 215); assert len(sc.layers[0].units) == 12
    assert a.crop(inner).getextrema()[3][0] > 240   # no holes between the pieces
    assert same(scene(pieces={"count": 12}, ground_shadow=False).render(1).crop(inner), b.crop(inner))   # at rest: the untouched picture


def test_shatter_and_put_back():
    sc = scene(pieces={"count": 8}, out={"preset": "shatter", "at": 1.0}, ground_shadow=False)
    assert same(sc.render(0.5), scene().render(0.5)) and not same(sc.render(1.6), sc.render(0.5))
    assert sc.render(3.5).getbbox() is None
    sc = scene(pieces={"count": 6, "loose": 1}, **{"in": {"preset": "put_back", "delay": 0.5, "stagger": 0.2}})
    assert sc.render(0).getbbox() and same(sc.render(0), sc.render(0.4)) and same(sc.render(3), sc.render(3.9))


def test_shadow_follows_the_height():
    def dark(t, **kw):
        sc = Scene({"width": W, "height": H, "fps": 30, "duration": 4, "layers": [
            {"type": "shape", "size": [W, H], "color": "#FFFFFF"},
            {"type": "shape", "size": [100, 60], "color": "#FFFFFF", "in": {"preset": "paper_fall", "params": {"from": "above", "swing": 0}}, **kw}]})
        return 255 * W * H - int(np.asarray(sc.render(t).convert("L")).astype(np.int64).sum())
    assert dark(3) == 0 and dark(3, ground_shadow={}) > 0
    assert dark(0.45, ground_shadow={}) > dark(3, ground_shadow={})
    assert dark(3, ground_shadow={"after": "fade"}) == 0 and dark(0.95, ground_shadow={"after": "fade"}) > 0


def test_video_time():
    def gray(t, **kw):
        sc = Scene({"width": 160, "height": 120, "fps": 30, "duration": 9, "layers": [{"type": "video", "src": clip(), "width": 160, **kw}]}, TMP)
        assert not sc.warnings, sc.warnings
        p = sc.render(t).getpixel((80, 60)); return None if p[3] == 0 else round((p[0] - 10) / 10)
    assert [gray(t) for t in (0, 0.55, 1.95, 2.35)] == [0, 5, 19, 3]
    assert gray(0.35, **{"from": 0.5}) == 8 and gray(0.65, **{"from": 0.5, "to": 1.0}) == 6
    assert gray(5, end="hold") == 19 and gray(5, end="hide") is None and gray(2.15, end="bounce") == 17
    assert gray(1.05, speed=0.5) == 5 and gray(0.5, start=1) is None and gray(1.55, start=1) == 5
    assert gray(0.28, poses=5) == 2


def test_video_in_a_torn_piece():
    sc = Scene({"width": W, "height": H, "fps": 30, "duration": 2, "layers": [
        {"type": "video", "src": clip(), "width": 160, "outline": {"mask": "points", "points": POINTS}, "edge": {"kind": "torn"}, "ground_shadow": False}]}, TMP)
    a, b = sc.render(0.05), sc.render(1.05)
    assert same(a.getchannel("A").convert("RGBA"), b.getchannel("A").convert("RGBA")) and not same(a, b)   # the edge stays, the film runs
    box = sc.layout()[0]; assert box["frame"][2:] == [160, 120] and box["box"][2] < 190


def group_clip():
    """2 s, 10 fps, 320x120, light gray: a red bar left, a taller blue one right; both sway, the blue one stands lower."""
    p = os.path.join(TMP, "group.mp4")
    if not os.path.exists(p):
        raw = b""
        for i in range(20):
            a = np.full((120, 320, 3), 200, np.uint8); s = i % 5
            a[30:100, 60 + s:90 + s] = (220, 20, 20); a[20:110, 220 - s:250 - s] = (20, 20, 220); raw += a.tobytes()
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "320x120", "-r", "10", "-i", "-",
                        "-c:v", "libx264", "-crf", "8", "-pix_fmt", "yuv444p", p], input=raw, check=True)
    return p


def fake_lift(pairs):
    """Everything that is not the gray ground is a figure."""
    for a, b in pairs:
        im = np.asarray(Image.open(a).convert("RGB")).astype(int)
        Image.fromarray(((np.abs(im - 200).max(2) > 60) * 255).astype(np.uint8)).save(b)


def test_one_figure_of_a_group():
    from unittest import mock
    from motion import masks, poses
    from motion.video import VideoSource, _alone, figures, part
    def shot(crop, **kw):
        sc = Scene({"width": W, "height": H, "fps": 30, "duration": 2, "layers": [
            {"type": "video", "src": group_clip(), "width": 320, "outline": {"mask": "auto"}, "ground_shadow": False, "crop": crop, **kw}]}, TMP)
        assert not sc.warnings, sc.warnings
        return sc
    with mock.patch.object(masks, "lift", fake_lift):
        found = figures(VideoSource(group_clip(), {"width": 320})); assert len(found) == 2
        (ax, ay, aw, ah), (bx, by, bw, bh) = found
        assert (aw, ah) == (bw, bh) and ax * 320 < 60 and (ax + aw) * 320 > 94 and bx > 0.5
        assert abs((ay + ah - 100 / 120) - (by + bh - 110 / 120)) < 0.02   # the same room under the feet
        a, b = shot(found[0]), shot(found[1])
        ia, ib = np.asarray(a.render(0.05)), np.asarray(b.render(0.05))
        assert (ia[ia[..., 3] > 200][:, 0] > 150).all() and (ib[ib[..., 3] > 200][:, 2] > 150).all()   # only its own figure
        assert abs(a.render(0.05).getbbox()[3] - b.render(0.05).getbbox()[3]) <= 3   # it stands where the other one stood
        assert abs(a.layout()[0]["frame"][2] - aw * 320) <= 1
        s = VideoSource(group_clip(), {"width": 320, "crop": found[1], "outline": {}})
        assert len(poses.propose(s, 3)) == 3 and poses.thumbs(s, [0.1], os.path.join(TMP, "th"))
    whole = shot(None, outline=None, edge=None).render(0.05)
    assert same(shot([0, 0, 1, 1], outline=None, edge=None).render(0.05), whole)
    assert part([0.9, 0, 0.5, 1])[2] < 0.11 and part("x") is None and part([2, 2, 0, 0])
    # a neighbour's hand that reaches into the frame is left out, the figure's own loose hand stays
    m = np.zeros((100, 100), np.uint8); m[10:90, 30:60] = 255; m[40:50, 0:8] = 255; m[40:50, 70:78] = 255
    k = np.asarray(_alone(Image.fromarray(m))); assert k[45, 3] == 0 and k[45, 74] == 255 and k[50, 45] == 255


def test_edge_grows_with_the_figure():
    """A figure comes twice as near and is cut off by the frame: its size is measured right, and the rim, the snips and the room for them follow."""
    from motion import video
    r = np.random.default_rng(3); big = Image.fromarray(r.integers(0, 255, (60, 40), np.uint8)).resize((400, 600), Image.BICUBIC)
    def shot(k):
        im, m = Image.new("L", (300, 300), 90), Image.new("L", (300, 300)); to = (round(100 * k), round(200 * k)); at = (150 - to[0] // 2, 60)
        im.paste(big.resize(to, Image.LANCZOS), at); m.paste(255, (*at, at[0] + to[0], at[1] + to[1])); return im.convert("RGB"), m
    shots = [shot(1 + i / 8) for i in range(9)]; sizes = video._growth(shots)
    assert all(abs(s - (1 + i / 8)) < 0.08 for i, s in enumerate(sizes)), sizes
    pic, m = shots[-1]
    for kind in edges.EDGES:
        o = {"kind": kind}; pad = edges.margin(o) * 2; a, b = edges.make(o, m).put(pic), edges.grown(o, m, 2.0, pad).put(pic)
        assert b.size == (300 + 2 * pad, 300 + 2 * pad), kind
    def rim(piece, pad):    # paper left of the figure, in the middle of its height
        row = np.asarray(piece)[pad + 180, :, 3]; return pad + 50 - int(np.argmax(row > 127))
    o = {"kind": "scissors", "params": {"rim": 12}}; pad = edges.margin(o)
    one, two = rim(edges.make(o, m).put(pic), pad), rim(edges.grown(o, m, 2.0, 2 * pad).put(pic), 2 * pad)
    assert 8 <= one <= 14 and abs(two - 2 * one) <= 2, (one, two)
    assert same(edges.grown(o, m, 1, pad).put(pic), edges.make(o, m).put(pic))


def test_missing_files_are_warnings():
    for kw in ({"type": "video", "src": "nope.mp4"}, {"type": "video", "src": picture() + ".txt"}, {"outline": {"mask": "auto"}, "edge": {"kind": "scissors"}, "src": "nope.png"}):
        sc = scene(**kw); assert sc.warnings and sc.render(0).size == (W, H)


def test_the_figure_is_found():
    """Needs macOS: one clear figure on a plain ground, or an honest "nothing found"."""
    if sys.platform != "darwin": return
    from motion import masks
    p = os.path.join(TMP, "empty.png"); Image.new("RGB", (300, 200), (120, 120, 120)).save(p)
    assert masks.subject_mask(p) is None
    sc = scene(src=p, outline={"mask": "auto"}, edge={"kind": "scissors"}); assert any("no clear figure" in w for w in sc.warnings)
    sc = scene(src=p, outline={"mask": "auto"}, edge={"kind": "scissors"}); assert any("no clear figure" in w for w in sc.warnings)   # said again after a change
    pts = masks.outline(paper.polygon((300, 200), POINTS)); assert 4 <= len(pts) <= 8


def test_yaml_keeps_the_recipe():
    from motion import tools
    from motion.scene import load
    l = {"type": "image", "src": "a.png", "outline": {"mask": "points", "points": POINTS}, "ground_shadow": False, "poses": 12}
    p = os.path.join(TMP, "s.yaml"); tools.save_yaml({"width": 1, "height": 1, "duration": 1, "layers": [l]}, p)
    assert load(p)["layers"][0] == l


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn(); print("ok", name)
