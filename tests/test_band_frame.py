"""A frame of colored bands: its colors, every way to come and to go, the beat, forms cut out of pictures and slides, and the transition from frame to frame.
Run: .venv/bin/python tests/test_band_frame.py"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from PIL import Image
from motion import bands, check, edges, form
from motion.scene import Scene

W, H = 480, 270
A, B = "#00FF00", "#0000FF"
Image.new("RGB", (160, 120), "#FF0000").save(os.path.join(TMP, "red.png"))
edge = lambda **p: {"kind": "bands", "params": {"width": 40, "colors": f"{A} {B}", **p}}
disc = lambda **k: {"type": "shape", "shape": "ellipse", "size": [120, 120], "color": "#FF0000", "position": [W / 2, H / 2], "start": 0, "duration": 4, **k}
slide = lambda start, dur, *layers, **k: {"type": "slide", "start": start, "duration": dur, "layers": list(layers), **k}
def scene(*layers, **k): s = Scene({"width": W, "height": H, "fps": 30, "duration": 6, "layers": list(layers), **k}, TMP); assert not s.warnings, s.warnings; return s
def shot(s, t): return np.asarray(s.render(t)).astype(int)
def color(im, c):
    c = [int(c[i:i + 2], 16) for i in (1, 3, 5)]; return (abs(im[..., :3] - c).max(2) < 40) & (im[..., 3] > 200)
green, blue, red = (lambda im, c=c: int(color(im, c).sum()) for c in (A, B, "#FF0000"))


def test_colors():
    assert bands.parse("#5B2333 none, #EB5 nothing #12") == ["#5B2333", None, "#EB5"] and bands.parse("") == []
    im = shot(scene(disc(edge=edge())), 2); mid = im[H // 2]; x = W // 2 + 60
    assert color(im, "#FF0000")[H // 2, x - 5] and color(im, A)[H // 2, x + 10] and color(im, B)[H // 2, x + 30] and mid[x + 45, 3] == 0, "from the picture outwards"
    assert abs(green(im) - np.pi * (80 ** 2 - 60 ** 2)) < 400 and abs(blue(im) - np.pi * (100 ** 2 - 80 ** 2)) < 400, "round, both of one width"
    gone = shot(scene(disc(edge=edge(colors=f"none {B}"))), 2); assert green(gone) == 0 and gone[H // 2, x + 10, 3] == 0 and blue(gone) > 9000
    inside = shot(scene(disc(edge=edge(side="inside"))), 2); assert inside[H // 2, x + 3, 3] == 0 and green(inside) and blue(inside) and red(inside) < red(im)


def test_every_way():
    """However it comes and goes: nothing of it at the very start and end, all of it between, and there and back it is the same frame."""
    whole = shot(scene(disc(edge=edge())), 2)
    for way in bands.WAYS[1:]:
        for start in ("left", "right"):
            s = scene(disc(edge=edge(comes=way, goes=way, comes_in=1, goes_in=1, **{"from": start}))); n = lambda t: green(shot(s, t)) + blue(shot(s, t))
            assert n(0) < 0.15 * n(2), way; assert 0 < n(0.4) != n(2), way; assert (abs(shot(s, 2) - whole).max(2) > 40).sum() < 60, f"{way}: it stands as if it had always been there"
            assert n(3.97) < 0.35 * n(2), way; assert n(4.2) == 0, way
        s = scene(disc(edge=edge(comes=way, comes_in=1, picture="is always there"))); assert red(shot(s, 0.02)) > 0.8 * red(whole), way


def test_stands():
    still = scene(disc(edge=edge())); assert (shot(still, 1) == shot(still, 2.3)).all()
    for v in ("turning", "running colors"):
        for m in ("on the beat", "evenly"):
            s = scene(disc(edge=edge(stands=v, moves=m, pieces=5))); assert (shot(s, 1) != shot(s, 1.4)).any(), (v, m); assert (shot(s, 1) == shot(s, 1)).all()


def test_any_layer():
    """A picture, a slide and a shape, and with an effect and an animation on it."""
    pic = {"type": "image", "src": "red.png", "position": [W / 2, H / 2], "start": 0, "duration": 4}
    for l in (pic, disc(), slide(0, 4, {"type": "shape", "size": [160, 120], "color": "#FF0000", "position": [80, 60]}, size=[160, 120], position=[W / 2, H / 2])):
        s = scene({**l, "edge": edge(comes="drawn")}); im = shot(s, 2); assert min(red(im), green(im), blue(im)) > 1500, l["type"]; assert s.layers[0].bands
        im = shot(scene({**l, "edge": edge(), "in": {"preset": "pop", "duration": 1}, "effects": [{"effect": "flash", "when": "in"}], "move": {"scale": [[0, 1], [4, 0.5]]}}), 3.9); assert 0 < green(im) < 4500, l["type"]
    empty = shot(scene(disc(empty=True, edge=edge())), 2); assert red(empty) == 0 and green(empty) > 8000


def test_form():
    m = np.asarray(form.cut_out({"mask": "form", "form": "circle"}, (200, 100))); assert m[50, 100] == 255 and m[50, 40] == 0 and m[2, 100] == 255, "not stretched, in the middle"
    m = np.asarray(form.cut_out({"mask": "form", "form": "ellipse"}, (200, 100))); assert m[50, 5] == 255 and m[3, 3] == 0
    assert form.cut_out({"mask": "auto"}, (20, 20)) is None
    pic = {"type": "image", "src": "red.png", "position": [W / 2, H / 2], "start": 0, "duration": 4, "outline": {"mask": "form", "form": "circle"}, "ground_shadow": False}
    im = shot(scene(pic), 1); assert abs(red(im) - np.pi * 60 ** 2) < 250
    full = {"type": "shape", "size": [W, H], "color": "#FF0000", "position": [W / 2, H / 2]}
    for e in (None, edge(), {"kind": "line"}, {"kind": "torn"}):
        im = shot(scene(slide(0, 4, full, outline={"mask": "form", "form": "circle"}, **({"edge": e} if e else {}))), 1); assert im[H // 2, W // 2, 0] > 200 and im[4, 4, 3] == 0, e


def test_transition():
    """The rings cover the screen before the scene changes, and are the frame of what comes at the end; without a frame there they are gone."""
    ground = lambda c: {"type": "shape", "size": [W, H], "color": c, "position": [W / 2, H / 2]}
    one = slide(0, 2, ground("#FFFFFF"), {**disc(edge=edge()), "duration": 2}); tr = {"preset": "bands", "duration": 1}
    for kid in (disc(size=[60, 60], edge=edge(colors="#00FF00 #0000FF")), disc(shape="rect", size=[160, 90], edge=edge(colors="#FFFF00 #00FFFF"))):
        for way in ({}, {"lands": "nowhere"}, {"rounds": 3}, {"colors": f"#FF00FF {A}"}):
            s = scene(one, slide(2, 3, ground("#000000"), kid, transition={**tr, "params": way})); mid = shot(s, 2.5)
            assert color(mid, "#FFFFFF").sum() + color(mid, "#000000").sum() < 0.02 * W * H, f"{way}: covered"
            plain = scene(slide(0, 5, ground("#000000"), kid)); assert (abs(shot(s, 3.2) - shot(plain, 3.2)).max(2) > 40).sum() < 60, way
            assert (abs(shot(s, 1.9) - shot(scene(one), 1.9)).max(2) > 40).sum() < 60, way
    s = scene(one, slide(2, 3, ground("#000000"), transition=tr)); assert color(shot(s, 3.01), "#000000").all()
    s = scene({**ground("#FF0000"), "duration": 2}, slide(2, 3, ground("#000000"), transition=tr)); assert color(shot(s, 2.5), "#FF0000").sum() < 0.02 * W * H, "without a frame before it, it has bands of its own"


def test_check():
    found = lambda *layers: check.check({"width": W, "height": H, "fps": 30, "duration": 6, "layers": list(layers)}, TMP)
    assert not found(disc(edge=edge(comes="drawn")), slide(1, 2, disc(), outline={"mask": "form", "form": "heart"}))
    said = " ".join(map(str, found(disc(edge=edge(comes="dance", colors="redish")), slide(1, 2, outline={"mask": "form", "form": "nobody"})))); assert all(w in said for w in ("dance", "redish", "nobody")), said


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_") and (len(sys.argv) < 2 or n in sys.argv[1:]): f(); print("ok", n)
