"""Clips and sounds that run from their end to their beginning: python tests/test_backwards.py"""
import os, subprocess, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import numpy as np
from motion import pace
from motion.check import check
from motion.scene import Scene
from motion.video import VideoSource
from test_pace import clip as fake, frames
from test_songs import RED, TMP, level, project, tone
from test_sounds import heard, sounds


def back(speed, **k):
    v = fake(speed, **k); v.back = True; w = pace.curve(speed); v.pace = pace.Pace(w, v.a, v.b, True) if w else None; return v


def film():
    """2 s at 30 a second, each frame brighter than the one before; its sound is low in the first second and high in the second."""
    p = os.path.join(TMP, "brighter.mp4")
    if not os.path.exists(p):
        raw = b"".join(np.full((64, 64), 20 + 3 * i, np.uint8).tobytes() for i in range(60))
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "gray", "-s", "64x64", "-r", "30", "-i", "-", "-i", tone("low", 440, 1), "-i", tone("high", 1320, 1),
                        "-filter_complex", "[1:a][2:a]concat=n=2:v=0:a=1[a]", "-map", "0:v", "-map", "[a]", "-pix_fmt", "yuv420p", "-crf", "1", p], input=raw, check=True)
    return p


def test_the_same_pictures_from_the_end():
    for speed in (1, 2, 0.5, {"points": [[1, 1], [2, 3], [3, 1]]}):
        for a, b in ((0.0, 4.0), (1.0, 3.0)):
            there, n = frames(fake(speed, a=a, b=b, end="hide"), 9), frames(back(speed, a=a, b=b, end="hide"), 9)
            x, y = [i for i in there if i is not None], [i for i in n if i is not None]
            assert y[0] == round(b * 24) - 1 and y == sorted(y, reverse=True) and abs(len(x) - len(y)) <= 1 and y[-1] - round(a * 24) <= 2, (speed, a, y)
    assert frames(back(1), 4) == list(range(95, -1, -1))


def test_ends():
    f = frames(back(1), 8); assert f[:96] == f[96:]
    assert set(frames(back(1, end="hold"), 8)[96:]) == {0} and set(frames(back(1, end="hide"), 8)[96:]) == {None}
    f = frames(back(1, end="bounce"), 7); assert f[0] == 95 and f[95] == 0 and f[96] == 1 and all(abs(x - y) <= 1 for x, y in zip(f, f[1:]))
    v = back(1, over=2.0); assert [v.index(2 + i / 24) for i in range(3)] == [47, 46, 45]      # a transition: it goes on


def test_a_stop_belongs_to_its_picture():
    stop = {"points": [[2, 1, 1, 3]]}; f = frames(back(stop, end="hold"), 7)
    assert f == sorted(f, reverse=True) and f.count(48) >= 72 and f[-1] == 0 and max(f.count(i) for i in range(96) if i != 48) == 1
    assert back(stop, b=2.0).pace.stops == [(0, 3)] and not back(stop, a=2.0).pace.stops


def test_real_frames_and_what_is_on_them():
    def light(**k): return [float(np.asarray(VideoSource(film(), {"src": film(), **k}).frame(t).convert("L")).mean()) for t in (0.01, 0.5, 0.9)]
    a, b = light(to=1.0), light(to=1.0, backwards=True); assert a[0] < a[1] < a[2] and b[0] > b[1] > b[2] and abs(a[0] - b[2]) < 12 and abs(a[2] - b[0]) < 12
    l = {"type": "video", "src": film(), "width": 64, "backwards": True, "pose_beats": {"every": "even", "frames": [0.1, 0.9, 1.7]}, "poses": 1, "duration": 3, "position": [32, 32]}
    sc = Scene({"width": 64, "height": 64, "fps": 30, "duration": 3, "layers": [l]}); v = [float(np.asarray(sc.render(t).convert("L")).mean()) for t in (0.5, 1.5, 2.5)]; assert v[0] > v[1] > v[2]      # poses, too


def test_its_sound_runs_backwards():
    def x(**k): return sounds(project([RED, {"type": "video", "src": film(), "width": 64, "sound": True, "end": "hold", **k}], duration=8))
    a = x(); assert heard(a, 440, 0.5, 1.5) == [0.5, 0] and heard(a, 1320, 0.5, 1.5) == [0, 0.5]
    a = x(backwards=True); assert heard(a, 440, 0.5, 1.5, 2.5) == [0, 0.5, 0] and heard(a, 1320, 0.5, 1.5, 2.5) == [0.5, 0, 0]
    a = x(backwards=True, start=1, speed=2); assert heard(a, 1320, 0.8, 1.25) == [0, 0.5] and heard(a, 440, 1.75, 2.3) == [0.5, 0]
    a = x(backwards=True, speed={"points": [[1, 1, 1, 2]]}); assert heard(a, 1320, 0.5, 2) == [0.5, 0] and heard(a, 440, 2, 3.5) == [0, 0.5]
    a = x(backwards=True, end="loop"); assert heard(a, 440, 1.5, 3.5, 5.5) == [0.5] * 3 and heard(a, 1320, 0.5, 2.5, 6.5) == [0.5] * 3
    s = sounds(project([RED, {"type": "sound", "src": film(), "backwards": True, "to": 1.2}], duration=8)); assert heard(s, 1320, 0.1)[0] > 0.3 and heard(s, 440, 0.7, 1.5) == [0.5, 0]


def test_turned_around_exactly():
    """The sound is the same one, sample for sample in the other direction."""
    a, b = (sounds(project([RED, {"type": "sound", "src": film(), "backwards": v}], duration=8)) for v in (False, True)); n = 16000
    k = [float(np.corrcoef(a[400:n - 400], b[:n][::-1][400 + d:n - 400 + d])[0, 1]) for d in range(-8, 9)]; assert max(k) > 0.98, k


def test_check():
    s = {"width": 64, "height": 64, "duration": 2, "layers": [{"type": "video", "src": film(), "backwards": True}]}; assert not [p for p in check(s, TMP) if "backwards" in str(p)]
    s["layers"][0]["backwards"] = "yes"; assert any("backwards" in str(p) for p in check(s, TMP))


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
