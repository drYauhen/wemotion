"""The editor's preview: the same picture as the finished frame, and answers that follow every change."""
import json, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import numpy as np
from PIL import Image
from motion import graphics
from motion.scene import Scene

ROOT = os.path.join(os.path.dirname(__file__), "..")


def box(x, w=300, h=300, **k):
    return {"type": "shape", "shape": "rect", "size": [w, h], "color": "#E04030", "position": [x, 540], **k}


def screen(*layers, **k):
    return {"type": "slide", "duration": 3, "layers": [{"type": "shape", "shape": "rect", "size": [1920, 1080], "color": "#203050", "position": [960, 540]}, *layers], **k}


def carousel(**k):
    return {"width": 1920, "height": 1080, "carousel": {}, "layers": [screen(box(500), start=0), screen(box(900), start=3), screen(box(1300), start=6)], **k}


def pixels(im, size=(480, 270)):
    return np.asarray(Image.alpha_composite(Image.new("RGBA", im.size, "#808080"), im).convert("RGB").resize(size, Image.BOX)).astype(int)


def test_the_preview_shows_the_finished_frame():
    turned = {"width": 1920, "height": 1080, "duration": 4, "layers": [box(600, rotation=17, **{"in": {"preset": "pop"}}), box(1300, 80, 700, rotation=-31)]}
    small = lambda **k: {"width": 1920, "height": 1080, "duration": 4, "layers": [{**screen(box(700, rotation=20)), "start": 0, "duration": 4, "scale": 0.6, **k}]}
    specs = [carousel(), carousel(inside_effects=[{"effect": "blur"}]), turned, small(), small(ground_shadow={}), small(frame={"kind": "torn"}),
             small(strip={"gap": 30}), small(strip={"gap": 30, "offset": 0.3}, frame={"kind": "line"}), small(layers=small()["layers"])]
    for n, spec, part in [(n, s, p) for n, s in enumerate(specs) for p in (1, 0.75, 0.5, 0.25)]:
        s = Scene(spec)
        for t in (0.3, 1.1, 2.9, 3.2):
            if t >= s.duration: continue
            full = s.render(t)
            with graphics.quick(part): fast = s.render(t, scale=part)
            assert fast.size == (round(1920 * part), round(1080 * part))
            off = abs(pixels(full) - pixels(fast)).max(2)
            assert (off > 40).mean() < 0.01, (n, part, t, (off > 40).mean())


def test_a_finished_frame_is_not_touched_by_the_preview():
    a = Scene(carousel()).render(2.9).tobytes(); s = Scene(carousel())
    with graphics.quick(0.5): s.render(2.9, scale=0.5); s.inside_has()
    assert s.render(2.9).tobytes() == a and not graphics._quick


def ask(reqs):
    with tempfile.TemporaryDirectory() as d:
        lines = "".join(json.dumps({"id": i, "cmd": "still", "path": os.path.join(d, "p.png"), **r}) + "\n" for i, r in enumerate(reqs))
        out = subprocess.run([sys.executable, "-m", "motion", "--serve"], input=lines, capture_output=True, text=True, cwd=ROOT).stdout
    return [json.loads(x) for x in out.splitlines()]


def test_the_answers_follow_every_change():
    """What the lists of effects are made of: the same after each edit as if the project was opened anew."""
    plain = {"width": 1920, "height": 1080, "duration": 4, "layers": [box(960, 1920, 1080)]}
    figure = {**plain, "layers": [*plain["layers"], box(500, **{"in": {"preset": "pop"}})]}
    grown = {**figure, "layers": [figure["layers"][0], {**figure["layers"][1], "size": [1920, 1080], "position": [960, 540]}]}
    inside = {"width": 1920, "height": 1080, "layers": [screen(box(500))]}
    empty = {"width": 1920, "height": 1080, "layers": [screen()]}
    steps = [plain, figure, grown, figure, inside, empty, carousel(), carousel(carousel={"begin": "seen"}), plain, carousel(inside_effects=[{"effect": "blur"}])]
    keys = ("layout", "inside_moments", "inside_roles", "duration", "warnings")
    got = ask([{"scene": s, "t": 1.0 + i / 10, "preview": 0.5} for s in steps for i in range(2)])
    for i, s in enumerate(steps):
        new = ask([{"scene": s, "t": 1.0}])[0]
        for r in got[2 * i:2 * i + 2]: assert r["ok"] and {k: r[k] for k in keys} == {k: new[k] for k in keys}, (i, r)
    assert got[0]["inside_moments"] is None and got[2]["inside_moments"] and got[4]["inside_moments"] is None   # the list does change


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
