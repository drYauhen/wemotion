"""Checks for growing figures: a way in and out and a transition through holes. Run: .venv/bin/python tests/test_shapes.py"""
import json, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache"); os.environ["WEMOTION_SHAPES"] = os.path.join(TMP, "Shapes")
import numpy as np
from PIL import Image, ImageDraw
from motion import shapes, tools
from motion.scene import Scene

W, H = 480, 270
SEA = ["turtle", "shark", "starfish", "jellyfish"]
box = lambda color="#FF0000", **k: {"type": "shape", "size": [W, H], "color": color, "position": [W / 2, H / 2], **k}
def scene(*layers, **k): return Scene({"width": W, "height": H, "fps": 30, "duration": 4, "layers": list(layers), **k}, TMP)
def alpha(s, t, **k): return np.asarray(s.render(t, **k))[..., 3].astype(float) / 255
def arr(m): return np.asarray(m).astype(float)


def test_library():
    names = set(shapes.files()); assert {"circle", "star", "heart", *SEA} <= names
    assert len(shapes.listing()) == len(names), "every ready figure has outlines"
    for f in shapes.listing(): v = np.array(sum(f["outlines"], [])); assert v.min() >= -1e-6 and v.max() <= 1 + 1e-6 and not f["own"]


def test_covers_everything():
    for name in shapes.files():
        for size in ((W, H), (270, 480), (300, 300), (1920, 1080)):
            for n in (1, 24):
                s = shapes.scatter({"figures": [name], "count": n}, size)
                assert s.draw(s.sizes(0.99999), size).min() == 255, (name, size, n)
    s = shapes.scatter({"count": 1, "x": 0.0, "y": 0.0}, (W, H)); assert s.draw(s.sizes(0.99999), (W, H)).min() == 255, "from a corner too"


def test_map():
    s = shapes.scatter({"figures": SEA, "count": 30}, (1920, 1080)); assert len(s.pts) == 30
    n = np.bincount(s.kind); assert n.max() - n.min() <= 1, "all equally often"
    same = sum(s.kind[int(np.argsort(np.hypot(*(s.pts - p).T))[1])] == s.kind[i] for i, p in enumerate(s.pts)); assert same <= 3, same
    again = shapes.Scatter([shapes.files()[f] for f in SEA], s.wide, 30, .5, .5, 1.0, 14.0, "at_random", .35, 1); assert np.array_equal(again.pts, s.pts) and again.kind == s.kind
    other = shapes.scatter({"figures": SEA, "count": 30, "seed": 2}, (1920, 1080)); assert not np.array_equal(other.pts, s.pts)
    big, small = s.mask(0.5, (1920, 1080)), s.mask(0.5, (480, 270)); assert abs(arr(big.resize((480, 270), Image.BOX)) - arr(small)).mean() < 8, "a preview shows the same, its edges half a pixel wider"
    left = arr(shapes.scatter({"count": 30, "begin": "from_left", "spread": 0.6}, (W, H)).mask(0.4, (W, H))); assert left[:, :W // 3].mean() > 2 * left[:, -W // 3:].mean()


def test_in_and_out():
    k = {"figures": SEA, "count": 12}
    s = scene(box(**{"in": {"preset": "shapes", "duration": 1, "params": k}, "out": {"preset": "shapes", "at": 2, "duration": 1, "params": k}}))
    a = [alpha(s, t).mean() for t in (0, 0.3, 0.6, 0.8, 1.0, 1.5, 2.0, 2.3, 2.6, 2.8, 3.0)]
    assert a[0] == 0 and a[4] == a[5] == a[6] == 1 and a[10] == 0, a
    assert a[:5] == sorted(a[:5]) and a[6:] == sorted(a[6:], reverse=True) and 0 < a[1] < 0.5 < a[7] < 1, a
    assert abs(alpha(s, 0.5) + alpha(s, 2.5) - 1).max() < 0.02, "going, the same figures are holes"
    assert abs(alpha(s, 0.5)[::2, ::2] - alpha(s, 0.5, scale=0.5)).mean() < 0.03
    assert s.layers[0].coming(s.layers[0].units[0]).time > 0.3, "effects wait until it is seen"


def test_rim():
    k = {"figures": ["circle"], "count": 1, "rim": 10, "paper": "#00FF00"}
    s = scene(box(**{"in": {"preset": "shapes", "duration": 1, "params": k}, "out": {"preset": "shapes", "at": 2, "duration": 1, "params": k}}))
    for t in (0.4, 2.4):
        p = np.asarray(s.render(t)); g = (p[..., 1] > 200) & (p[..., 3] > 200); assert g.sum() > 300 and p[H // 2, W // 2, 3] == (255 if t < 1 else 0)
    assert not (np.asarray(s.render(1.5))[..., 1] > 0).any()


def test_transition():
    sl = lambda c, **k: {"type": "slide", "start": 0, "duration": 2, "layers": [box(c)], **k}
    s = scene(sl("#FF0000"), sl("#0000FF", start=2, transition={"preset": "shapes", "duration": 1, "params": {"figures": ["heart"], "count": 9, "rim": 6}}))
    b = [np.asarray(s.render(t))[..., 2].astype(float).mean() / 255 for t in (1.9, 2.3, 2.6, 2.9, 3.1)]
    assert b[0] == 0 and b[4] == 1 and b == sorted(b) and 0 < b[1] < b[2] < 1, b
    assert alpha(s, 2.5).min() == 1, "no hole between the slides"
    s = scene(sl("#FF0000"), sl("#0000FF", **{"in": {"preset": "shapes", "params": {"count": 5}}, "start": 0})); assert 0 < alpha(s, 0.5).mean() <= 1


def test_own_figures():
    svg, png, dark, empty = (os.path.join(TMP, n) for n in ("tri.svg", "blob.png", "dark.png", "none.png"))
    open(svg, "w").write('<svg xmlns="http://www.w3.org/2000/svg" width="50" height="80"><path d="M25 0L50 80L0 80Z"/></svg>')
    im = Image.new("RGBA", (90, 60)); ImageDraw.Draw(im).ellipse((5, 5, 80, 50), fill="red"); im.save(png)
    im = Image.new("RGB", (90, 60), "white"); ImageDraw.Draw(im).rectangle((20, 5, 40, 50), fill="black"); im.save(dark); Image.new("RGBA", (50, 50)).save(empty)
    assert shapes.add([svg, png, dark, svg]) == ["tri", "blob", "dark", "tri 2"]
    d = {f["name"]: f for f in shapes.listing()}; assert d["tri"]["own"] and d["dark"]["own"]
    x = np.array(d["dark"]["outlines"][0]).reshape(-1, 2); assert np.ptp(x[:, 1]) > 1.8 * np.ptp(x[:, 0]), "a dark figure on white"
    try: shapes.add([empty]); assert False
    except ValueError: pass
    s = scene(box(**{"in": {"preset": "shapes", "params": {"figures": ["no such"], "count": 1}}})); assert any("no such" in w for w in s.warnings); assert alpha(s, 0.8).mean() > 0


def test_app():
    c = tools.catalog()
    for k in ("enter", "transitions"):
        e = next(x for x in c[k] if x["name"] == "shapes"); assert e["params"]["figures"] == ["star"] and e["schema"]["begin"]["choices"]
    r = subprocess.run([sys.executable, "-m", "motion", "--serve"], input='{"id": 1, "cmd": "shapes"}\n', capture_output=True, text=True)
    r = json.loads(r.stdout); assert r["ok"] and any(f["name"] == "star" for f in r["shapes"])
    p = os.path.join(TMP, "s.yaml"); l = box(**{"in": {"preset": "shapes", "params": {"figures": SEA, "count": 30, "seed": 4}}})
    tools.save_yaml({"width": W, "height": H, "duration": 1, "layers": [l]}, p); import yaml; assert yaml.safe_load(open(p))["layers"][0]["in"] == l["in"]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
