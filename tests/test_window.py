"""Frames that open: how large the frame of a panel is and what is seen in it, in every state.
Run: .venv/bin/python tests/test_window.py"""
import copy, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from PIL import Image
from motion import check

from motion.scene import Scene

DIR = tempfile.mkdtemp()
OPEN = {"active": {"open": 1, "frame": "own"}, "inactive": {"bright": 1}}


def picture(w, h):
    """Left half red, right half blue, a white line in the middle of its height."""
    p = os.path.join(DIR, f"{w}x{h}.png")
    if not os.path.exists(p): a = np.zeros((h, w, 3), np.uint8); a[:, :w // 2, 0] = a[:, w // 2:, 2] = 200; a[h // 2 - h // 40:h // 2 + h // 40] = 255; Image.fromarray(a).save(p)
    return p


def panel(name, px=(1600, 900), size=(1600, 900), **k):
    return {"type": "slide", "name": name, "start": 0, "duration": 12, "size": list(size), "layers": [{"type": "image", "name": "Pic", "src": picture(*px), "width": size[0], "position": [size[0] / 2, size[1] / 2]}], **k}


def page(a=None, states=OPEN, route=None, **o):
    ps = [a or panel("A"), panel("B"), panel("C")]
    return {"width": 960, "height": 540, "fps": 24, "duration": 12, "layers": ps, "living_frame": {"gap": 20, "margin": 20, "edge": {"kind": "line", "params": {"width": 2}}, "states": states,
            "route": route or [{"active": "A", "at": 1, "stay": 4}, {"active": "B", "stay": 3}, {}], "camera": {"time": 1, "follow": False}, **o}}


def built(s): e = [x["text"] for x in check.check(s, None) if x["level"] == "error"]; assert not e, e; sc = Scene(copy.deepcopy(s)); assert not sc.warnings, sc.warnings; return sc
def frame(sc, i, t):
    sc.camera.hold(t); sp = sc.layers[i].units[0].sprite; x, y = sp.pos[0] - sp.pivot[0] + sp.pad, sp.pos[1] - sp.pivot[1] + sp.pad
    return [round(v) for v in (x, y, sp.size[0] - 2 * sp.pad, sp.size[1] - 2 * sp.pad)]


def test_opens_and_goes_back():
    sc = built(page()); own = frame(sc, 0, 0); assert own[2] < 310
    x, y, w, h = wide = frame(sc, 0, 3); assert abs(w / h - 16 / 9) < 0.02 and w > 880 and x >= 20 and y >= 19, wide      # all of the picture, as large as the page lets it
    mid = frame(sc, 0, 1.5); assert own[2] < mid[2] < w and frame(sc, 0, 7) == own and abs(frame(sc, 1, 7)[2] - w) <= 1 and frame(sc, 1, 11) == frame(sc, 1, 0)
    im = np.asarray(sc.render(3).convert("RGB")).astype(int); assert im[100, 100, 0] > 150 and im[100, 860, 2] > 150      # over its neighbours, red to the left, blue to the right
    im = np.asarray(sc.render(7).convert("RGB")).astype(int); assert im[100, 100, 0] > 150 and im[100, 860, 2] > 150      # the second one opens over the first and the third
    assert frame(sc, 0, None) == own and np.array_equal(np.asarray(sc.render(0)), np.asarray(built(page(states={"inactive": {"bright": 1}})).render(0)))      # a closed page is as it was


def test_the_picture_says_how_far():
    size = lambda px, sl, **o: frame(built(page(panel("A", px, sl), **o)), 0, 3)[2:]
    assert size((900, 900), (900, 900)) == [500, 500] and size((900, 1600), (900, 1600)) == [293, 500]      # a square opens to a square, a high one is seen as well as it can be already
    to_page = {**OPEN, "active": {"open": 1, "opens_to": "page", "frame": "own"}}
    assert size((900, 1600), (900, 1600), states=to_page) == [920, 500]
    w, h = size((180, 320), (900, 1600), states=to_page); assert w == 360 and h == 500, (w, h)      # 180p: at most twice its pixels, not as wide as the page
    assert size((180, 320), (900, 1600), states=to_page, enlarge=0) == [920, 500] and size((180, 320), (900, 1600), states=to_page, enlarge=3)[0] == 540
    assert size((160, 90), (1600, 900))[0] <= 900 and size((160, 90), (1600, 900), enlarge=0)[0] > 880
    s = page(panel("A", (180, 320), (900, 1600)), {}, camera={"time": 1, "close": 1}); near = built(s).camera.view(3)[0]; s["living_frame"]["enlarge"] = 0; far = built(s).camera.view(3)[0]
    assert near < far, (near, far)      # neither does the camera come too close


def test_what_is_seen():
    s = page(states={"waiting": {"zoom": 3, "focus": [1, 0.1]}, "next": {"zoom": 3, "focus": [1, 0.1]}, "active": {"open": 1, "frame": "own"}, "shown": {"zoom": 2, "focus": [0, 0]}, "inactive": {"bright": 1}})
    sc = built(s); at = lambda t: np.asarray(sc.render(t).convert("RGB")).astype(int)[270, 160]
    assert at(0)[2] > 150 and at(0)[0] < 60; assert at(3)[0] > 150 or at(3).min() > 200; assert at(11)[0] > 150 and at(11)[2] < 60      # the right part, all of it, the left part


def test_rows():
    """A panel in a row opens over the whole page, not only over its row."""
    s = page(route=[{"active": "Low", "at": 1, "stay": 4}, {"active": "B", "stay": 3}, {}]); s["layers"][0] = {"type": "slide", "name": "Row", "start": 0, "duration": 12, "panels": {"direction": "down"}, "layers": [panel("High"), panel("Low"), {"type": "shape", "name": "Dot", "size": [10, 10], "color": "#00FF00", "position": [50, 60]}]}
    sc = built(s); im = lambda sc, t: np.asarray(sc.render(t).convert("RGB")).astype(int); a = im(sc, 3); assert a[100, 60, 0] > 150 and a[100, 860, 2] > 150
    closed = copy.deepcopy(s); closed["living_frame"]["states"] = {"inactive": {"bright": 1}}; b = built(closed); assert np.abs(im(sc, 0) - im(b, 0)).max() < 40 and im(b, 0)[80, 70, 1] > 200
    c = im(sc, 7); assert c[100, 100, 0] > 150 and c[100, 860, 2] > 150


def test_held_and_camera():
    """With a camera the open frame is what it goes to, and stays on the screen."""
    sc = built(page(states={"active": {"open": 0.4}}, camera={"time": 1})); z, x, y, sides = sc.camera.view(3); a, b, w, h = frame(sc, 0, 3)
    assert 960 / z >= w - 1 or sides; assert x - 480 / z <= a + w / 2 <= x + 480 / z


def test_sharp():
    """A picture with more pixels than its slide needs is drawn from them when it is seen from near."""
    p = os.path.join(DIR, "lines.png"); a = np.zeros((900, 1600), np.uint8); a[:, ::4] = a[:, 1::4] = 255; Image.fromarray(a).convert("RGB").save(p)
    s = page(states=OPEN); s["layers"][0].update(size=[400, 225]); s["layers"][0]["layers"] = [{"type": "image", "src": p, "width": 400, "position": [200, 112.5]}]; s.update(width=1920, height=1080)
    im = np.asarray(built(s).render(3).convert("L")).astype(int); assert im[500, 600:1300].std() > 60, im[500, 600:1300].std()


def test_clip_is_sharp():
    f = os.path.join(DIR, "clip.mp4"); subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=960x540:rate=8:duration=1", "-pix_fmt", "yuv420p", f], check=True)
    s = page(); s["layers"][0].update(size=[320, 180]); s["layers"][0]["layers"] = [{"type": "video", "src": f, "width": 320, "position": [160, 90]}]
    sc = built(s); w = sc.camera.windows[(0,)]; assert abs(w.most - 6) < 0.01, w.most; sp = w.sprite; frame(sc, 0, 3); sp.at(2); live = sp.scene.layers[0].units[0].sprite; assert live._rough and live._rough.width > 800, live._rough
    s["layers"][0]["layers"][0]["width"] = 3200; assert abs(built(s).camera.windows[(0,)].most - 0.6) < 0.01      # one with few pixels says so, too


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
