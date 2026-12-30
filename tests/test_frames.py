"""Frames of the library with several views, and which view a panel has when. Run: .venv/bin/python tests/test_frames.py"""
import copy, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DIR = tempfile.mkdtemp(); os.environ["WEMOTION_LOOKS"] = os.path.join(DIR, "Looks"); os.makedirs(os.path.join(DIR, "Frames"))
import numpy as np, yaml
from motion import check, edges, frames, slides
from motion.scene import Scene

RED, GREEN = "#FF0000", "#00FF00"
LINES = {"name": "Lines", "kind": "comic", "params": {"width": 4, "style": "plain", "shadow": 0, "color": "#000000"}, "roles": {"inactive": "thin", "active": "thick"}, "views": {
    "thin": {"params": {"width": 2}}, "thick": {"params": {"width": 12, "color": RED}, "shadow": {"rest": 0.6, "distance": 2}}, "middle": {"params": {"width": 30}}, "flowers": {"kind": "flowers"}, "bare": {"kind": "none"}}}


def put(name="Lines", **k):
    p = os.path.join(DIR, "Frames", name + ".yaml")
    with open(p, "w") as f: yaml.safe_dump({**copy.deepcopy(LINES), "name": name, **k}, f)
    os.utime(p, (put.t, put.t)); put.t += 5; return p
put.t = 1e9


def page(edge="Lines", states=None, route=None, a=None, **o):
    panel = lambda n, **k: {"type": "slide", "name": n, "start": 0, "duration": 12, "layers": [{"type": "shape", "size": [960, 540], "color": "#808080"}], **k}
    return {"width": 960, "height": 540, "duration": 12, "layers": [panel("A", **(a or {})), panel("B")],
            "panels": {"color": "#F3EAD6", "shadow": False, "edge": edge, "gap": 40, "margin": 40, "camera": {"time": 1, "follow": False}, "states": {"inactive": {"bright": 1}, "active": {"frame": "own"}, **(states or {})}, "route": route or [{"active": "A", "at": 1, "stay": 4}, {"active": "B", "stay": 3}, {}], **o}}


def errors(s): return [x["text"] for x in check.check(s, None) if x["level"] == "error"]
def built(s): assert not errors(s), errors(s); sc = Scene(copy.deepcopy(s)); assert not sc.warnings, sc.warnings; return sc
def pic(sc, t, **k): return np.asarray(sc.render(t, **k).convert("RGB")).astype(int)
def line(sc, t, x=240):      # the frame of A at its top: (how thick, its color)
    col = pic(sc, t)[36:140, x]; ink = np.abs(col - 128).max(1) > 60; paper = np.abs(col - (243, 234, 214)).max(1) < 60; ink &= ~paper; return int(ink.sum()), tuple(col[np.argmax(ink)]) if ink.any() else None


def test_roles():
    put(); sc = built(page())
    assert abs(line(sc, 0)[0] - 4) <= 1 and abs(line(sc, 3)[0] - 12) <= 1 and abs(line(sc, 7)[0] - 2) <= 1 and abs(line(sc, 11)[0] - 4) <= 1      # nobody, active, inactive, nobody again
    assert line(sc, 3)[1][0] > 200 and line(sc, 0)[1][0] < 60; mid = line(sc, 1.5); assert 5 <= mid[0] <= 11 and 60 < mid[1][0] < 220, mid      # it flows from one to the other
    a = sc.camera.panels[(0,)]; sc.render(3); assert a.up > 0.5 and sc.layers[0].shadow; sc.render(7); assert not a.up


def test_the_project_gives_the_roles():
    put(); assert abs(line(built(page(states={"active": {"frame": "own", "view": "middle"}})), 3)[0] - 30) <= 1
    assert abs(line(built(page(a={"states": {"active": {"view": "thin"}}})), 3)[0] - 2) <= 1                                       # one panel
    go = [{"active": "A", "at": 1, "stay": 2}, {"active": "A", "stay": 2, "states": {"active": {"view": "middle"}}}]; sc = built(page(route=go)); assert abs(line(sc, 2.5)[0] - 12) <= 1 and abs(line(sc, 4.8)[0] - 30) <= 1      # one visit
    sc = built(page(states={"moving": {"view": "middle"}})); assert line(sc, 1.5)[0] > 25 and abs(line(sc, 3)[0] - 12) <= 1       # on the way
    sc = built(page(edge={"extends": "Lines", "view": "middle"})); assert abs(line(sc, 0)[0] - 30) <= 1 and abs(line(sc, 3)[0] - 30) <= 1
    sc = built(page(edge={"extends": "Lines", "params": {"color": GREEN}, "views": {"thick": {"params": {"width": 20}}}})); assert line(sc, 0)[1][1] > 200 and abs(line(sc, 3)[0] - 20) <= 1


def test_other_kinds():
    put()
    for v in ("flowers", "bare"):
        for more in ({}, {"slant": 8}):
            sc = built(page(states={"active": {"frame": "own", "view": v}}, **more)); assert sc.layers[0].units[0].sprite.pad > 0
            ims = [pic(sc, t) for t in (1.02, 1.2, 1.5, 1.8, 2.2)]; whole = np.abs(ims[0] - ims[-1]).mean(); assert whole > 0.3 and all(np.abs(a - b).mean() < 0.75 * whole for a, b in zip(ims, ims[1:])), v      # no jump
    sc = built(page(edge={"kind": "none"}, slant=6)); assert line(sc, 3)[0] == 0      # nothing around them at all


def test_opens():
    put(); sc = built(page(states={"active": {"open": 1}}, neighbors="leave")); [sc.render(t) for t in (0, 1.3, 1.7, 3, 5.4, 7, 11)]
    assert np.array_equal(pic(sc, 0), pic(built(page()), 0)) and np.array_equal(pic(sc, 3), pic(built(page(states={"active": {"open": 1}}, neighbors="leave")), 3))      # whatever was drawn before


def test_none_and_shadow():
    s = {"width": 400, "height": 300, "duration": 1, "layers": [{"type": "shape", "size": [200, 100], "color": RED, "edge": {"kind": "none"}}]}; sc = built(s)
    assert sc.layers[0].shadow is None and np.array_equal(pic(sc, 0), pic(built({**s, "layers": [{k: v for k, v in s["layers"][0].items() if k != "edge"}]}), 0))


def test_reference():
    p = put(); s = page(); s["layers"][0]["edge"] = "Lines"; keep = repr(s); a = pic(built(s), 0); assert repr(s) == keep and slides.upgrade(s)["panels"]["edge"] == "Lines"      # the project keeps the name
    put(params={"width": 16, "style": "plain", "shadow": 0}); assert np.abs(pic(built(s), 0) - a).max() > 100       # another file, another picture
    assert any("Lins" in e for e in errors(page(edge="Lins"))) and any("Lins" in w for w in Scene(page(edge="Lins")).warnings)
    assert any("thik" in e for e in errors(page(states={"active": {"view": "thik"}}))) and any("thik" in e for e in errors(page(edge={"extends": "Lines", "view": "thik"})))
    img = {"width": 400, "height": 300, "duration": 1, "layers": [{"type": "shape", "size": [200, 100], "color": GREEN, "edge": {"extends": "Lines", "view": "thick"}}]}; assert (pic(built(img), 0)[..., 0] > 200).sum() > 1000      # not only panels


def test_around_figures():
    """A frame of the library around a figure is the same as the plain edge, only with more empty room; also when it grows."""
    from PIL import Image, ImageDraw
    m = Image.new("L", (300, 260)); ImageDraw.Draw(m).ellipse((60, 40, 240, 220), fill=255); im = Image.new("RGBA", m.size, RED)
    for kind in edges.EDGES:
        put("Cut", kind=kind, params={}, views={"big": {"kind": "flowers", "params": {"size": 240}}}, roles={}); o = frames.whole("Cut"); a, b = edges.make({"kind": kind}, m), edges.make(o, m); n = b.pad - a.pad; assert n > 0
        x, y = np.asarray(a.put(im)).astype(int), np.asarray(b.put(im)).astype(int); inside = y[n:-n, n:-n]; assert np.abs(x[..., 3] - inside[..., 3]).max() <= 1 and y[..., 3].sum() == inside[..., 3].sum(), kind
        g, h = edges.grown({"kind": kind}, m, 1.5, a.pad * 2), edges.grown(o, m, 1.5, b.pad * 2); k = h.pad - g.pad
        x, y = np.asarray(g.put(im)).astype(int), np.asarray(h.put(im)).astype(int)[k:-k, k:-k]; assert np.abs(x[..., 3] - y[..., 3]).mean() < 1, kind


def test_no_line_round_corners():
    """The corners are round and what lies under them is seen, between straight and leaning lines, with a line and without one."""
    for w in (0, 6):
        for lean in ({}, {"slant": 9}):
            s = page(edge={"kind": "comic", "params": {"style": "plain", "width": w, "radius": 60, "color": RED, "shadow": 0}}, **lean); im = pic(built(s), 0)
            assert np.abs(im[44, 44] - (243, 234, 214)).max() < 12, (w, lean, im[44, 44]); assert (im[..., 0] - im[..., 1] > 150).any() == bool(w), (w, lean)
            assert np.abs(im[270, 60] - 128).max() < 3


def test_archive_and_save():
    put(); frames.archive("Lines"); x = next(x for x in frames.listing() if x["name"] == "Lines"); assert x["archived"] and x["own"]; built(page())
    frames.archive("Lines", False); assert not next(x for x in frames.listing() if x["name"] == "Lines")["archived"]
    p = frames.save("Mine", {"extends": "Lines", "params": {"width": 9}}, "a try"); assert os.path.dirname(p) == os.path.join(DIR, "Frames") and frames.get("Mine")["params"]["width"] == 9 and "thick" in frames.get("Mine")["views"]
    frames.archive("Ink"); assert next(x for x in frames.listing() if x["name"] == "Ink")["archived"] and os.path.exists(os.path.join(frames.BUILTIN, "Ink.yaml")) and "archived" not in open(os.path.join(frames.BUILTIN, "Ink.yaml")).read()
    os.remove(os.path.join(DIR, "Frames", "Ink.yaml"))


def test_ready_ones():
    for n in ("Ink", "Blue Pop", "Garden", "Printed"):
        d = frames.get(n); assert d["about"] and all(v["about"] for v in d["views"].values()) and set(d["roles"].values()) <= set(d["views"]); s = page(edge=n, slant=5); sc = built(s); [sc.render(t, scale=0.5) for t in (0, 1.5, 3, 7)]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
