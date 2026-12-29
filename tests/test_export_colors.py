"""A finished video keeps the colors and says how to read them. Run: .venv/bin/python tests/test_export_colors.py"""
import os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion.export import export
from motion.scene import Scene

COLORS = ["#2C8C8A", "#EE6B2D", "#E8557F", "#5B2333", "#F3A92B", "#F6E6C6"]
W, H, D = 1200, 200, tempfile.mkdtemp()


def scene(ground=True):
    s = [{"type": "shape", "size": [200, 200], "color": c, "position": [100 + 200 * i, 100]} for i, c in enumerate(COLORS)]
    return Scene({"width": W, "height": H, "fps": 10, "duration": 0.5, "layers": s if ground else s[:3]}, D)


def said(p):
    o = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=color_space,color_primaries,color_transfer,color_range", "-of", "default=nk=0:nw=1", p], capture_output=True, text=True, check=True).stdout
    return dict(l.split("=") for l in o.split())


def picture(p, *decoder):
    """The first frame as a player for HD reads it: bt709, whatever the file says."""
    raw = subprocess.run(["ffmpeg", "-v", "error", *decoder, "-i", p, "-frames:v", "1", "-vf", "scale=in_color_matrix=bt709:in_range=tv,format=rgba", "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.uint8).reshape(H, W, 4).astype(int)


def right(im, n=len(COLORS)):
    for i, c in enumerate(COLORS[:n]):
        want = [int(c[k:k + 2], 16) for k in (1, 3, 5)]; got = im[100, 100 + 200 * i]
        assert abs(got[:3] - want).max() <= 3, (c, want, got)


def test_every_format():
    out = export(scene(), D, "full", ["mov", "webm", "preview"])
    for p in out:
        s = said(p); assert (s["color_space"], s["color_primaries"], s["color_transfer"], s["color_range"]) == ("bt709", "bt709", "bt709", "tv"), (p, s)
        right(picture(p))


def test_transparent_stays_transparent():
    mov, webm = export(scene(False), D, "clear", ["mov", "webm"])
    for im in (picture(mov), picture(webm, "-c:v", "libvpx-vp9")):
        right(im, 3); assert im[100, 100, 3] > 250 and im[100, 1100, 3] < 5


def test_the_ground_of_a_preview():
    im = picture(export(scene(False), D, "ground", ["preview"], bg="#2C8C8A")[0]); assert abs(im[100, 1100, :3] - [0x2C, 0x8C, 0x8A]).max() <= 3, im[100, 1100]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
