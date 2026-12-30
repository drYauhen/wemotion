"""Checks for poses from one still picture (motion/figures.py). Run: .venv/bin/python tests/test_figures.py"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from PIL import Image, ImageDraw
from motion import figures, tools
from motion.scene import Scene

COLORS = [(220, 40, 40), (40, 200, 40), (40, 40, 220), (220, 200, 40)]
MIDDLE = [150, 450, 800, 1100]


def sheet(name="sheet.png", haze=8, rows=1, lift=0, size=(1300, 420)):
    """Four people: head, body, two legs. The 1st raises a hand over the head, the 2nd sticks an arm far out to the right,
    the 3rd a leg to the left. `lift`: the last one jumps."""
    p = os.path.join(TMP, name)
    im = Image.new("RGBA", (size[0], size[1] * rows), (90, 90, 90, haze)); d = ImageDraw.Draw(im)
    for r in range(rows):
        for i, (x, c) in enumerate(zip(MIDDLE, COLORS)):
            y = r * size[1] - (lift if i == 3 else 0); c = c + (255,)
            d.ellipse((x - 35, y + 60, x + 35, y + 130), fill=c); d.rectangle((x - 32, y + 120, x + 32, y + 270), fill=c)
            d.rectangle((x - 30, y + 260, x - 14, y + 390), fill=c); d.rectangle((x + 14, y + 260, x + 30, y + 390), fill=c)
            if i == 0: d.rectangle((x + 40, y + 20, x + 52, y + 170), fill=c); d.rectangle((x + 20, y + 158, x + 52, y + 170), fill=c)
            if i == 1: d.rectangle((x + 20, y + 150, x + 190, y + 164), fill=c)
            if i == 2: d.rectangle((x - 130, y + 255, x, y + 270), fill=c)
    im.save(p); return p


def scene(**layer):
    l = {"type": "image", "src": sheet(), "width": 1300, "position": [200, 210], "poses": 5, "figures": figures.find(sheet()), **layer}
    return Scene({"width": 400, "height": 420, "fps": 30, "duration": 6, "layers": [l]}, TMP)


def who(im, at=(200, 200)):
    p = im.getpixel(at); return None if p[3] == 0 else min(range(4), key=lambda i: sum(abs(a - b) for a, b in zip(p, COLORS[i])))


def test_the_body_is_the_middle_and_the_feet_stand_on_one_line():
    w = figures.find(sheet()); assert len(w) == 4
    assert len({(f[2], f[3]) for f in w}) == 1 and len({f[1] for f in w}) == 1
    for f, x in zip(w, MIDDLE): assert abs((f[0] + f[2] / 2) * 1300 - x) < 4, (f, x)


def test_rows_and_a_jump():
    w = figures.find(sheet("rows.png", rows=2)); assert len(w) == 8
    assert [f[1] < 0.4 for f in w] == [True] * 4 + [False] * 4 and [f[0] for f in w[:4]] == sorted(f[0] for f in w[:4])
    j = figures.find(sheet("jump.png", lift=40)); assert abs(j[3][1] - j[0][1]) < 0.01   # the window stays, the figure is higher in it
    n = figures.find(sheet("near.png", lift=6)); assert abs((n[0][1] - n[3][1]) * 420 - 6) < 1.5   # a small slip is put right


def test_only_the_own_figure_without_haze():
    s = figures.FigureSource(sheet(), {"width": 1300, "figures": figures.find(sheet())})
    for i in range(4):
        a = np.asarray(s.still(i)); seen = a[a[..., 3] > 200][:, :3]
        assert np.abs(seen.astype(int) - COLORS[i]).max() < 12, i
        assert a[2, 2, 3] == 0 and (a[..., 3] > 0).mean() < 0.5


def test_evenly_and_the_order():
    s = scene(); assert not s.warnings, s.warnings
    assert [who(s.render(t)) for t in (0.1, 0.3, 0.5, 0.7, 0.9)] == [0, 1, 2, 3, 0]
    w = figures.find(sheet()); s = scene(figures=[w[2], w[0], w[2]], poses=2)
    assert [who(s.render(t)) for t in (0.1, 0.6, 1.1, 1.6)] == [2, 0, 2, 2]


def test_ends():
    assert [who(scene(end=e).render(0.9)) for e in ("loop", "bounce", "hold", "hide")] == [0, 2, 3, None]
    assert [who(scene(end=e, pose_beats={"every": "beat"}).render(0.9)) for e in ("loop", "bounce", "hold", "hide")] == [0, 2, 3, None]


def test_on_the_beat_wherever_it_stands():
    import json
    json.dump({"bpm": 120, "period": 0.5, "beat_s": [k * 0.5 for k in range(48)], "downbeat_s": [k * 2.0 for k in range(12)]}, open(os.path.join(TMP, "b.json"), "w"))
    from test_poses import song   # hits on every beat
    def at(start, ts, **beats):
        l = {"type": "image", "src": sheet(), "width": 1300, "position": [200, 210], "figures": figures.find(sheet()), "poses": 5, "pose_beats": beats}
        s = Scene({"width": 400, "height": 420, "fps": 30, "music": {"audio": song(), "beats": "b.json"},
                   "layers": [{"type": "slide", "start": start, "duration": 4, "layers": [l]}]}, TMP)
        assert not s.warnings, s.warnings
        return [who(s.render(t)) for t in ts]
    assert at(4.2, (4.3, 4.48, 4.52, 5.05, 5.55, 6.05)) == [0, 0, 1, 2, 3, 0]
    assert at(4.2, (4.3, 4.52, 4.77, 5.02), every="half") == [1, 2, 3, 0]


def test_paper_edge_and_the_frame():
    s = scene(outline={"mask": "auto"}, edge={"kind": "scissors", "params": {"rim": 10}}); im = s.render(0.1)
    assert who(im) == 0
    x = next(x for x in range(400) if im.getpixel((x, 240))[3] > 200); assert min(im.getpixel((x + 4, 240))[:3]) > 200   # white rim
    b = s.layout()[0]; assert abs(b["frame"][0] + b["frame"][2] / 2 - 200) < 2


def test_transparent_holes():
    """A hole of the picture itself is a gap like any other; `gaps: closed` lays paper under it."""
    im = Image.new("RGBA", (200, 200), (0, 0, 0, 0)); ImageDraw.Draw(im).ellipse((30, 30, 170, 170), outline=(200, 0, 0, 255), width=30)
    im.save(os.path.join(TMP, "ring.png"))
    def middle(**p): return Scene({"width": 200, "height": 200, "duration": 1, "layers": [{"type": "image", "src": "ring.png", "width": 200, "edge": {"kind": "scissors", "params": p}, "ground_shadow": False}]}, TMP).render(0.5).getpixel((100, 100))
    assert middle()[3] == 0 and min(middle(gaps="closed")) > 200


def test_wrong_input():
    s = scene(figures=[[0, 0]])   # unusable windows: an ordinary picture
    assert s.layout()[0]["frame"][2] == 1300
    r = tools._figures({"layer": {"src": sheet()}, "find": True, "dir": os.path.join(TMP, "th")})
    assert len(r["figures"]) == len(r["paths"]) == 4 and all(map(os.path.exists, r["paths"]))
    e = os.path.join(TMP, "empty.png"); Image.new("RGBA", (100, 100)).save(e)
    try: tools._figures({"layer": {"src": e}, "find": True, "dir": TMP}); assert False
    except ValueError as x: assert "no figures" in str(x)


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn(); print("ok", name)
