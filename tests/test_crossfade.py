"""Checks for the effect Crossfade (motion/crossfade.py) and the moment when a frame becomes active. Run: .venv/bin/python tests/test_crossfade.py"""
import copy, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from PIL import Image, ImageDraw
from motion import check
from motion.scene import Scene
from test_poses import TMP, clip


def scene(l, bg="#0000FF", **k):
    return Scene({"width": 160, "height": 120, "fps": 30, "duration": 4, "layers": [{"type": "shape", "size": [160, 120], "color": bg}, {"width": 160, **l}], **k}, TMP)
def at(sc, t, x=80, y=60): return sc.render(t).getpixel((x, y))[:3]
def fade(**k): return [{"effect": "crossfade", **k}]


def test_a_pose_melts_into_the_next():
    v = {"type": "video", "src": clip(), "poses": 2}; plain, sc, slow = scene(v), scene({**v, "effects": fade(time=0.3)}), scene({**v, "effects": fade(time=1.2)})
    assert not sc.warnings and at(plain, 0.45)[0] == at(sc, 0.45)[0] == at(sc, 0.5)[0] and at(sc, 0.85) == at(plain, 0.85)
    way = [at(sc, 0.5 + 0.3 * q / 10) for q in range(11)]; r = [w[0] for w in way]
    assert r == sorted(r) and r[0] + 8 < r[5] < r[10] - 8 and all(max(w) - min(w) <= 3 for w in way), way      # the blue under it never shines through
    r = [at(slow, t)[0] for t in np.arange(0.5, 1.9, 0.04)]; assert max(b - a for a, b in zip(r, r[1:])) <= 9 and all(max(w) - min(w) <= 3 for w in [at(slow, 1.3)])      # longer than a pose stands: no jumps


def test_poses_of_a_picture_melt_without_a_dip():
    p = os.path.join(TMP, "two.png"); im = Image.new("RGBA", (320, 120)); d = ImageDraw.Draw(im); d.rectangle((30, 10, 110, 110), fill="#FF0000"); d.rectangle((210, 40, 250, 110), fill="#FF0000"); im.save(p)
    sc = scene({"type": "image", "src": p, "width": 320, "figures": [[0.05, 0, 0.35, 1], [0.6, 0, 0.25, 1]], "poses": 1, "effects": fade(time=0.4)}); assert not sc.warnings, sc.warnings
    a, m, b = (np.asarray(sc.render(t), int)[..., 0] for t in (0.9, 1.2, 1.5)); both, gone = (a > 250) & (b > 250), (a > 250) & (b < 5)
    assert both.sum() > 1000 and gone.sum() > 1000 and m[both].min() > 250 and abs(np.median(m[gone]) - 128) < 12, (m[both].min(), np.median(m[gone]))


def test_it_comes_and_goes():
    box = {"type": "shape", "size": [160, 120], "color": "#FF0000", "start": 1, "duration": 1.5, "effects": fade(when="change", time=0.4)}
    sc = scene(box); r = [at(sc, t)[0] for t in (0.95, 1.2, 1.45, 2.4, 2.7, 2.95)]; assert r[0] == 0 and 90 < r[1] < 165 and r[2] == r[3] == 255 and 90 < r[4] < 165 and r[5] == 0, r
    sc = scene({**box, "effects": fade(when="in"), "in": {"preset": "slide", "duration": 0.6}}); assert at(sc, 1.62)[0] > 250 and at(sc, 1.05)[0] < 60


def page(fx=(), inside=(), row=False, begin="start"):
    def panel(n, c): return {"type": "slide", "name": n, "start": 0, "duration": 9, "effects": copy.deepcopy(list(fx)), "layers": [{"type": "shape", "size": [160, 120], "color": c}, {"type": "shape", "size": [160, 120], "color": "#FFFFFF", "start": 2, "duration": 9}]}
    ls = [panel("A", "#000000"), panel("B", "#000000")]
    if row: ls = [{"type": "slide", "name": "Row", "start": 0, "duration": 9, "panels": {}, "layers": ls}, panel("C", "#000000")]
    lf = {"begin": begin, "states": {"inactive": {"bright": 1, "plays": True}}, "camera": {"follow": False, "time": 0.2}, "route": [{"active": "A", "at": 3, "stay": 3}, {"active": ["A", "B"], "stay": 1}, {}]}
    return {"width": 160, "height": 120, "fps": 30, "duration": 9, "living_frame": lf, "layers": ls, **({"inside_effects": list(inside)} if inside else {})}


def test_a_frame_becomes_active():
    errors = [x for x in check.check(page(fade(when="active")), None) if x["level"] == "error"]; assert not errors, errors
    plain, sc = Scene(page(), TMP), Scene(page(fade(when="active", time=0.4)), TMP); assert not sc.warnings, sc.warnings
    assert [[m.time for m in l.events] for l in sc.layers] == [[3], [6]] and "active" in sc.layers[0].has() and "in" in sc.layers[0].has()      # A stays active in the second visit
    v = [at(sc, t, 40)[0] for t in (2.9, 3.0, 3.2, 3.45)]; assert v[0] > 150 and abs(v[1] - v[0]) < 4 and abs(v[2] - v[0] / 2) < 6 and v[3] < 5, v      # white melts into the black it begins with
    assert at(plain, 3.05, 40)[0] < 5 and at(sc, 3.2, 120) == at(plain, 3.2, 120)
    flash = Scene(page(inside=[{"effect": "flash", "when": "active"}]), TMP); d = np.abs(np.asarray(flash.render(3.05), int) - np.asarray(plain.render(3.05), int)); assert d.max() > 60
    assert np.array_equal(np.asarray(flash.render(1)), np.asarray(plain.render(1)))
    glitch = Scene(page([{"effect": "glitch", "when": "active"}]), TMP); assert glitch.layers[0].told()("active", 0, 9) == [3]


def test_in_a_row_of_the_page():
    s = page(fade(when="active"), row=True); s["living_frame"]["route"][0]["active"] = "A"; sc = Scene(s, TMP); inner = sc.layers[0].units[0].sprite.scene
    assert [[m.time for m in l.events] for l in inner.layers] == [[3], [6]] and not sc.layers[0].events


def test_the_check_says_where_it_does_nothing():
    said = lambda w: [x["text"] for x in check.check({"width": 160, "height": 120, "duration": 2, "layers": [{"type": "shape", "size": [9, 9], "effects": fade(when=w)}]}, None) if "crossfade" in x["text"]]
    assert said("beat") and not said("in")


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
