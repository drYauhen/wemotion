"""Clips that are transparent. Run: .venv/bin/python tests/test_clear_clips.py"""
import os, subprocess, sys, tempfile
os.environ["WEMOTION_CACHE"] = tempfile.mkdtemp()
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from PIL import Image, ImageDraw
from motion import video
from motion.scene import Scene

W, H, N = 960, 540, 24
D = tempfile.mkdtemp()
CODECS = {"prores.mov": ["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le"], "vp9.webm": ["-c:v", "libvpx-vp9", "-pix_fmt", "yuva420p", "-auto-alt-ref", "0", "-crf", "10", "-b:v", "0"],
          "png.mov": ["-c:v", "png", "-pix_fmt", "rgba"], "hevc.mov": ["-c:v", "hevc_videotoolbox", "-alpha_quality", "1", "-q:v", "90", "-pix_fmt", "bgra", "-tag:v", "hvc1"], "opaque.mov": ["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le"], "plain.mp4": ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "8"]}

CLEAR = ("prores.mov", "vp9.webm", "png.mov", "hevc.mov")


def frame(i, back=(0, 0, 0, 0)):
    """An orange ball that moves to the right, half of it seen through, with soft sides."""
    im = Image.new("RGBA", (W * 2, H * 2), (255, 140, 0, 0)); x = 2 * (200 + 20 * i); d = ImageDraw.Draw(im)
    d.ellipse((x - 240, 300, x + 240, 780), fill=(255, 140, 0, 255)); d.rectangle((x - 240, 780, x + 240, 860), fill=(255, 140, 0, 128)); im = im.resize((W, H), Image.LANCZOS)
    out = Image.new("RGBA", (W, H), back); out.alpha_composite(im); return im if not back[3] else out


def clips():
    for name, how in CODECS.items():
        back = (0, 0, 0, 0) if name in CLEAR else (20, 60, 200, 255)
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{W}x{H}", "-r", "24", "-i", "-", *how, os.path.join(D, name)],
                       input=b"".join(frame(i, back).tobytes() for i in range(N)), check=True)
clips()


def shot(name, t=0.5, size=(W, H), ground="#FFFFFF", **k):
    ls = [{"type": "shape", "size": list(size), "color": ground}] if ground else []
    s = Scene({"width": size[0], "height": size[1], "fps": 24, "duration": 1, "layers": [*ls, {"type": "video", "src": name, "width": size[0], "position": [size[0] / 2, size[1] / 2], **k}]}, D)
    im = s.render(t + 0.001); assert not s.warnings, s.warnings
    return np.asarray(im).astype(int)


def test_which_are_clear():
    assert {n: video.Clip(os.path.join(D, n), W).alpha for n in CODECS} == {"prores.mov": True, "vp9.webm": True, "png.mov": True, "hevc.mov": True, "opaque.mov": False, "plain.mp4": False}


def test_ground_is_seen():
    for n in CLEAR:
        a = shot(n, ground=None); want = np.asarray(frame(12)).astype(int)
        assert abs(a[..., 3] - want[..., 3]).max() < 40 and abs(a[..., 3] - want[..., 3]).mean() < 0.5, n
        a = shot(n); assert a[50, 50].tolist() == [255] * 4 and abs(a[270, 440, :3] - (255, 140, 0)).max() < 12, (n, a[270, 440])
        assert abs(a[410, 440, :3] - (255, 198, 128)).max() < 12, (n, a[410, 440])


def test_no_dark_rim():
    """On white nothing may be darker in red than the ball or the ground, also when it is made smaller, near or rough."""
    for n in ("prores.mov", "png.mov"):
        for size in ((W, H), (480, 270), (300, 168), (1300, 731)): assert shot(n, size=size)[..., 0].min() > 243, (n, size, shot(n, size=size)[..., 0].min())


def test_cut_follows_its_own_shape():
    for o in ({"edge": {"kind": "scissors", "params": {"rim": 12}}}, {"edge": {"kind": "scissors", "params": {"rim": 12}}, "outline": {"mask": "auto"}}, {"edge": {"kind": "torn"}, "outline": {"mask": "auto"}}):
        for t, x in ((0.25, 320), (0.75, 560)):
            a = shot("prores.mov", t, ground=None, **o)[..., 3]; assert a[270, x] == 255 and a[270, x + 200] == 0 and a[20, 20] == 0, (o, t)
    a = shot("prores.mov", ground=None, outline={"mask": "points", "points": [[0, 0], [1, 0], [1, .4], [0, .4]]})[..., 3]; assert a[180, 440] == 255 and a[300, 440] == 0 and a[20, 20] == 0


def test_parts_speed_effects_and_nothing():
    a = shot("prores.mov", ground=None, crop=[0, 0, 0.5, 1])[..., 3]; assert a.max() == 255 and a[10].max() == 0
    assert shot("prores.mov", 0.25, ground=None, speed=2)[270, 440, 3] == 255 and shot("prores.mov", 0.25, ground=None, speed={"points": [[0, 2], [1, 2]]})[270, 440, 3] == 255
    a = shot("prores.mov", ground=None, effects=[{"effect": "blur"}])[..., 3]; assert a[270, 440] > 200 and a[20, 20] == 0
    empty = os.path.join(D, "late.mov"); subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{W}x{H}", "-r", "24", "-i", "-", *CODECS["prores.mov"], empty],
                                                           input=b"".join((Image.new("RGBA", (W, H)) if i < 6 else frame(i)).tobytes() for i in range(N)), check=True)
    for o in ({}, {"edge": {"kind": "scissors"}}, {"edge": {"kind": "scissors", "grow": True}, "outline": {"mask": "auto"}}): assert shot("late.mov", 0.0, ground=None, **o)[..., 3].max() == 0 and shot("late.mov", ground=None, **o)[270, 440, 3] == 255


def test_what_looks_at_a_clip():
    from motion import poses
    s = video.VideoSource(os.path.join(D, "prores.mov"), {"width": 480, "outline": {"mask": "auto"}}); assert len(video.figures(s)) == 1
    assert len(poses.propose(s, 3)) == 3


def test_others_as_before():
    c = video.Clip(os.path.join(D, "plain.mp4"), W); assert c.picture(3).mode == "RGB" and c._file(3, "f", c.ext).endswith(".jpg")
    assert abs(shot("opaque.mov")[50, 50, :3] - (20, 60, 200)).max() < 14


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
