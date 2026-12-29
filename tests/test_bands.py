"""Checks for looks with bands (motion/looks.py) and for the colors of clips. Run: .venv/bin/python tests/test_bands.py"""
import os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from PIL import Image
from motion import looks
from motion.scene import Scene

LOOK = looks.resolve("Color Bands")
def rgb(name): return looks.color(LOOK, name)[:3]
def near(a, b, by=6): return all(abs(x - y) <= by for x, y in zip(a, b))
def seen(img): return {c[:3] for n, c in img.getcolors(1 << 24) if c[3] == 255 and n > 60}


def test_a_piece_has_bands_at_both_edges():
    img, (px, py), (pw, ph) = looks.plate(LOOK, "body", "twirl", 100, ("dark", "light")); x = int(px - pw / 2) + 8; top, end = int(py - ph / 2), int(py + ph / 2)
    for y, c in ((top + 4, "main"), (top + 13, "warm"), (top + 26, "dark"), (end - 26, "dark"), (end - 13, "warm"), (end - 4, "main")): assert near(img.getpixel((x, y))[:3], rgb(c)), (y, c)


def test_letters_are_made_of_bands():
    img, _, _ = looks.plate(LOOK, "hero", "HIGH", 200); assert all(any(near(rgb(c), s) for s in seen(img)) for c in ("dark", "warm", "main", "cool"))
    assert img.getpixel((1, img.height // 2))[3] == 0          # no plate behind them


def test_bands_under_a_word():
    img, _, _ = looks.plate(LOOK, "band", "floor", 100); found = seen(img); assert all(any(near(rgb(c), s) for s in found) for c in ("dark", "warm", "main", "bright"))


def test_other_looks_have_none():
    for n in ("Paper Pop", "Swiss Minimal", "Garage Linocut"):
        assert not any("bands" in p or "bands" in (p.get("text") or {}) for p in looks.resolve(n)["plates"].values())


def test_words_stay_in_their_zone():
    ws = [{"id": f"L1.W{i}", "text": t, "start_s": 1 + i * .2, "end_s": 1.2 + i * .2} for i, t in enumerate("I shimmy through it, like a go-go would".split())]
    song = {"sections": [{"name": "Verse", "kind": "verse", "start_s": 0, "end_s": 9}], "lines": [{"id": "L1", "kind": "lead", "section": "Verse", "text": "", "words": ws}]}
    sc = Scene({"width": 960, "height": 540, "fps": 30, "duration": 6, "_song": song, "layers": [{"type": "zone", "name": "Sky", "box": [.05, .05, .45, .5]},
                {"type": "lyrics", "look": "Color Bands", "sections": {"default": {"angle": 0}}, "cast": [{"match": ["go-go"], "role": "hero"}]}]})
    x0, y0, x1, y1 = sc.render(3.6).getchannel("A").point(lambda v: 255 * (v > 128)).getbbox(); assert x0 >= 30 and y0 >= 15 and x1 <= 500 and y1 <= 310, (x0, y0, x1, y1)      # a tilted plate reaches a little over


def test_a_clip_keeps_its_colors():
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "teal.mp4")
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "320x180", "-r", "10", "-i", "-", "-vf", "scale=out_color_matrix=bt709:out_range=tv", "-pix_fmt", "yuv444p", "-colorspace", "bt709",
                        "-color_primaries", "bt709", "-color_trc", "bt709", "-c:v", "libx264", "-crf", "4", p], input=bytes((0x2C, 0x8C, 0x8A)) * (320 * 180 * 10), check=True)
        img = Scene({"width": 320, "height": 180, "fps": 10, "duration": 1, "layers": [{"type": "video", "src": p, "width": 320, "position": [160, 90]}]}, d).render(.5)
        assert near(img.getpixel((160, 90))[:3], (0x2C, 0x8C, 0x8A), 3), img.getpixel((160, 90))


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
