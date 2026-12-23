"""Checks for the flash and the relay (motion/flash.py, motion/relay.py). Run: .venv/bin/python tests/test_flash.py"""
import json, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from PIL import Image, ImageDraw
from motion import flash, relay, tools
from motion.scene import Scene

BEAT = 0.5
json.dump({"bpm": 120, "period": BEAT, "beat_s": [k * BEAT for k in range(40)], "downbeat_s": [k * 2.0 for k in range(10)]}, open(os.path.join(TMP, "beats.json"), "w"))
im = Image.new("RGBA", (900, 300)); d = ImageDraw.Draw(im); COLORS = [(200, 40, 40), (40, 160, 40), (50, 60, 200)]
for i, c in enumerate(COLORS): d.rectangle((120 + 300 * i - 40, 50, 120 + 300 * i + 40, 260), fill=c)
im.save(os.path.join(TMP, "sheet.png"))
WINS = [[(120 + 300 * i - 60) / 900, 0.1, 120 / 900, 0.8] for i in range(3)]
BASE = {"type": "shape", "size": [640, 360], "color": "#000000", "position": [320, 180]}


def scene(*layers, **k):
    sc = Scene({"width": 640, "height": 360, "fps": 24, "duration": 8, "music": {"beats": "beats.json"}, "layers": [BASE, *layers], **k}, TMP)
    assert not sc.warnings, sc.warnings
    return sc


def box(**k): return {"type": "shape", "size": [80, 120], "color": "#804020", "position": [320, 180], **k}
def sheet(**k): return {"type": "image", "src": "sheet.png", "width": 900, "position": [320, 180], "figures": WINS, "poses": 5, "pose_beats": {"every": "beat", "quiet": "keep"}, **k}
def px(sc, t, x=320, y=180): return np.asarray(sc.render(t).getpixel((x, y))[:3], int)
def same(a, b, d=2): return bool(np.abs(np.asarray(a) - np.asarray(b)).max() <= d)


def test_phases():
    o = flash.options()
    before, there, later, going, after = (flash.life(1, 3, t, o) for t in (0.95, 1.05, 2.5, 3.1, 3.6))
    assert before["opacity"] == 0 and before["ring"] > 0.4                        # the outline first
    assert there["opacity"] == 1 and there["hot"] > 0.5                           # then she, too bright
    assert later == {"opacity": 1, "hot": 0, "ring": 0, "halo": 0}                # then exactly the picture
    assert 0 < going["opacity"] < 1 and after["opacity"] == 0 and after["halo"] > 0.05   # she goes first, the halo after her
    assert flash.life(1, 3, 0.7, o) is None and flash.life(1, 3, 5, o) is None


def test_in_out():
    sc = scene(box(start=0, **{"in": {"preset": "flash", "delay": 1}, "out": {"preset": "flash", "at": 4}}))
    assert same(px(sc, 0.5), 0) and px(sc, 0.95, 320, 112).sum() > 60
    assert px(sc, 1.05).sum() > px(sc, 3).sum() + 80
    plain = scene(box())
    assert np.array_equal(np.asarray(sc.render(3)), np.asarray(plain.render(3)))   # nothing is left of the light
    assert same(px(sc, 4.4, 320, 180), 0, 90) and px(sc, 4.4, 320, 112).sum() > 30 and same(px(sc, 7), 0)


def test_settings():
    f = lambda **o: scene(box(flash=o, **{"in": {"preset": "flash", "delay": 1}})).render(1.02).convert("L")
    light = lambda im: int(np.asarray(im, int).sum())
    assert light(f(strength=0, bright=0)) < light(f(strength=0.5)) < light(f(strength=2))
    assert light(f(width=20)) < light(f(width=120)) and light(f(bright=0)) < light(f(bright=2))
    r, g, b = px(scene(box(flash={"color": "#0040FF"}, **{"in": {"preset": "flash", "delay": 1}})), 0.98, 320, 112)
    assert b > r + 30
    assert same(flash.color({"color": ["#FF0000", "#00FF00"]}, 3) * 255, (0, 255, 0))
    assert flash.options({"width": 9999, "nonsense": 1, "cool": None})["width"] == 240


def test_light_turns_to_paint():
    white = {**BASE, "color": "#FFFFFF"}
    sc = Scene({"width": 640, "height": 360, "duration": 4, "layers": [white, box(flash={"color": "#FF2000"}, **{"in": {"preset": "flash", "delay": 1}})]}, TMP)
    r, g, b = px(sc, 1.02, 320, 110); assert r > 230 and g < 200


def test_slide():
    s = {"type": "slide", "start": 2, "duration": 3, "size": [200, 200], "position": [320, 180], "in": {"preset": "flash"}, "out": {"preset": "flash"},
         "layers": [{"type": "shape", "size": [80, 120], "color": "#804020", "position": [100, 100]}]}
    sc = scene(s, duration=8)
    assert same(px(sc, 1.7, 320, 112), 0) and px(sc, 1.96, 320, 112).sum() > 60    # it lights up before its start
    assert same(px(sc, 3.2), (128, 64, 32)) and same(px(sc, 5.2), 0)


def test_poses():
    sc = scene(sheet(pose_change="flash"))
    for k in range(7): assert same(px(sc, k * BEAT + 0.32), COLORS[k % 3], 40), (k, px(sc, k * BEAT + 0.32))
    cut = scene(sheet()); assert px(sc, 0.52).sum() > px(cut, 0.52).sum() + 100     # the new pose is too bright at first
    even = scene({**{k: v for k, v in sheet(pose_change="flash", poses=2).items() if k != "pose_beats"}}, music=None)
    assert same(px(even, 0.33), COLORS[0], 40) and same(px(even, 0.83), COLORS[1], 40)
    hold = scene(sheet(pose_change="flash", end="hold")); assert same(px(hold, 6.52), COLORS[2]) and same(px(hold, 4.3), COLORS[2])
    gone = scene(sheet(pose_change="flash", end="hide")); assert same(px(gone, 6), 0)


def test_relay_spreads_poses():
    sc = scene(sheet(), relay={"stay": 0.9}); xs = [107, 320, 533]
    for k, x in enumerate(xs):
        assert same(px(sc, k * BEAT + 0.3, x), COLORS[k], 40), (k, px(sc, k * BEAT + 0.3, x))
        if k: assert not same(px(sc, k * BEAT + 0.3, xs[k - 1]), COLORS[k - 1], 40)     # the one before is gone
    assert same(px(sc, 4 * BEAT + 0.3, xs[0]), COLORS[0], 40)                          # one beat of rest, then again
    lay = sc.layout()[1]["box"]; assert lay[0] < 60 and lay[0] + lay[2] > 580
    rest = sc.render(0, rest=True); assert all(same(rest.getpixel((x, 180))[:3], c) for x, c in zip(xs, COLORS))
    back = scene(sheet(), relay={"direction": "left"}); assert same(px(back, 0.3, xs[2]), COLORS[2], 40)
    stay = scene(sheet(), relay={"end": "stay"}); assert all(same(px(stay, 7.5, x), c) for x, c in zip(xs, COLORS))
    place = scene(sheet(width=600, in_relay="place"), relay={}); assert same(px(place, 0.3, 100), COLORS[0], 40)


def test_relay_of_layers():
    a, b, c = (box(position=[x, 180], color=k, **{"in": {"preset": "pop", "delay": 5}}) for x, k in ((500, "#C02020"), (140, "#20C020"), (320, "#2020C0")))
    sc = scene(a, b, c, relay={"every": "two"}); assert len(sc.relay.spots) == 3       # the base takes no part, an own way in is not used
    assert same(px(sc, 0.8, 140), (32, 192, 32), 30) and same(px(sc, 1.8, 320), (32, 32, 192), 30) and same(px(sc, 2.8, 500), (192, 32, 32), 30)
    sc = scene({**a, "in_relay": "still"}, b, c, relay={}); assert len(sc.relay.spots) == 2
    words = scene({"type": "text", "text": "A", "font": "Inter-Bold", "size": 90, "position": [320, 180]}, relay={}, music=None); assert len(words.relay.spots) == 1
    inner = scene({"type": "slide", "start": 1, "duration": 5, "relay": {}, "layers": [a, b, c]}); assert same(px(inner, 1.3, 140), (32, 192, 32), 40)


def test_file():
    p = os.path.join(TMP, "s.yaml"); tools.save_yaml({"width": 10, "height": 10, "relay": {"every": "half"}, "layers": [box(flash={"width": 30}, in_relay="still")]}, p)
    from motion.scene import load
    s = load(p); assert s["relay"] == {"every": "half"} and s["layers"][0]["flash"] == {"width": 30}
    c = tools.catalog(); assert set(c["flash"]) == set(flash.options()) and c["relay"]["every"]["choices"] and "flash" in [e["name"] for e in c["enter"]]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
