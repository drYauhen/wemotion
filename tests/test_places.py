"""Empty places of templates and cropped pictures. Run: .venv/bin/python tests/test_places.py"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from PIL import Image
from motion.scene import Scene

W, H = 480, 270
def scene(*layers, **k): return Scene({"width": W, "height": H, "fps": 24, "duration": 3, "layers": list(layers), **k})
def alpha(im): return np.asarray(im)[..., 3]


def test_empty_places_are_seen():
    for kind in ("image", "video", "svg"):
        s = scene({"type": kind, "place": {"name": "Face", "size": [200, 100]}, "position": [240, 135], "outline": {"mask": "auto"}, "edge": {"kind": "scissors"}, "poses": 12,
                   "pose_beats": {"every": "beat"}, "in": {"preset": "pop"}})
        a = alpha(s.render(2)); assert not s.warnings, s.warnings
        assert a[135, 145] > 100 and a[135, 100] == 0 and s.layout()
    s = scene({"type": "slide", "start": 0, "duration": 3, "name": "Panel", "place": {}, "layers": []}); assert alpha(s.render(1)).min() > 100
    s = scene({"type": "slide", "start": 0, "duration": 3, "layers": []}); assert alpha(s.render(1)).max() == 0   # no place: nothing
    p = {"type": "slide", "start": 0, "duration": 3, "place": {"name": "A very long name of a place in a narrow panel"}, "layers": []}
    assert alpha(scene(p, p, panels={"shadow": False}).render(1))[135, 100] > 100


def test_crop_of_a_picture():
    with tempfile.TemporaryDirectory() as d:
        im = Image.new("RGB", (400, 200), (255, 0, 0)); im.paste((0, 0, 255), (200, 0, 400, 200)); im.save(d + "/two.png")
        l = {"type": "image", "src": "two.png", "width": 400, "crop": [0.5, 0, 0.5, 1], "position": [240, 135]}
        s = Scene({"width": W, "height": H, "fps": 24, "duration": 2, "layers": [l]}, d); r = np.asarray(s.render(1))
        assert tuple(r[135, 240]) == (0, 0, 255, 255) and r[135, 145, 2] == 255 and r[135, 130, 3] == 0
        s = Scene({"width": W, "height": H, "fps": 24, "duration": 2, "layers": [{**l, "outline": {"mask": "full"}, "ground_shadow": False}]}, d)
        assert np.asarray(s.render(1))[135, 240, 2] > 240


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
