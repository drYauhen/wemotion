"""Nothing is cut off by its own frame: letters that lean out of their space, tips of transparent pictures. Run: .venv/bin/python tests/test_tips.py"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from PIL import Image, ImageDraw
from motion import figures, looks, scroll
from motion.graphics import Sprite, load_font, place, text_sprite
from motion.scene import Scene

FONTS = ["Shrikhand", "Bowlby One", "Inter-ExtraBold"]


def rim(img): a = np.asarray(img.getchannel("A")); return max(a[0].max(), a[-1].max(), a[:, 0].max(), a[:, -1].max())


def test_a_letter_has_room_on_every_side():
    for font in FONTS:
        for more in ({}, {"stroke": {"width": 9}}, {"shadow": {"blur": 8, "offset": [0, 10]}}):
            for ch in "fjgyrkBQil,’Å": assert rim(text_sprite(ch, {"font": font, "size": 160, **more}, "center")[0]) <= 3, (font, more, ch)


def picture(split, **more):
    return np.asarray(Scene({"width": 1200, "height": 400, "fps": 24, "duration": 2, "layers": [{"type": "text", "text": "myself fire", "font": "Shrikhand", "size": 180, "split": split, **more}]}).render(1.0)).astype(int)


def test_letter_by_letter_looks_like_the_whole_line():
    """The edge of a letter does not lie on its neighbor, and no tip is missing."""
    for more in ({}, {"stroke": {"width": 14, "color": "#DC2A22"}}):
        a, b = picture("chars", **more), picture("none", **more); far = (abs(a - b).max(2) > 90).mean(); assert far < 0.002, (more, far)


def test_blur_fades_out():
    c = Image.new("RGBA", (400, 400)); place(c, Sprite(Image.new("RGBA", (100, 100), "white"), (50, 50), (200, 200)), {"blur": 20})
    a = np.asarray(c.getchannel("A")).astype(int); assert abs(np.diff(a, axis=1)).max() < 12 and a[200, 110] > 0


def test_words_of_a_running_line():
    for w in ("fly", "myself", "jag"):
        for blur in (0, 72): assert rim(scroll.FACES.get(("Shrikhand", w, 150, (255, 255, 255, 255), (0, 0, 0, 255), 1.8, blur))) <= 3, (w, blur)


def test_a_box_that_cuts_a_hand():
    tmp = tempfile.mkdtemp()
    im = Image.new("RGBA", (400, 200)); d = ImageDraw.Draw(im); d.ellipse((60, 40, 140, 180), fill="red"); d.rectangle((20, 90, 100, 100), fill="red"); d.ellipse((250, 40, 330, 180), fill="red")
    p = os.path.join(tmp, "a.png"); im.save(p)
    assert figures.cut_off(p, [[0.1, 0.1, 0.3, 0.85], [0.55, 0.1, 0.4, 0.85]]) == ((0, "left"),)
    assert not figures.cut_off(p, [[0.02, 0.1, 0.4, 0.85]])
    im.convert("RGB").save(os.path.join(tmp, "b.png")); assert not figures.cut_off(os.path.join(tmp, "b.png"), [[0.1, 0.1, 0.3, 0.85]])      # a photo is cut on purpose


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
