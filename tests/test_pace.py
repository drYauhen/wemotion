"""The speed of a clip as a curve (motion/pace.py)."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from motion import pace
from motion.check import check
from motion.video import VideoSource


def clip(speed, a=0.0, b=4.0, end="loop", over=None, fps=24):
    v = VideoSource.__new__(VideoSource); v.clip = type("C", (), {"info": {"fps": fps}}); v.a, v.b, v.end, v.over = a, b, end, over
    p = pace.curve(speed); v.pace = pace.Pace(p, a, b) if p else None; v.speed = (b - a) / v.pace.once if p else speed; return v


def frames(v, seconds): return [v.index(i / 24) for i in range(round(seconds * 24))]


def test_one_point_is_a_plain_speed():
    for k in (0.5, 0.8, 1, 1.35, 3):
        for end in ("loop", "hold", "hide"):
            a, b = frames(clip({"points": [[1, k]]}, end=end), 10), frames(clip(k, end=end), 10)
            assert all(x == y or x is not None and y is not None and min(abs(x - y), 96 - abs(x - y)) <= 1 for x, y in zip(a, b)), (k, end)
    assert frames(clip({"points": [[0, 1]]}, end="bounce"), 3.9) == frames(clip(1, end="bounce"), 3.9)


def test_the_points_say_how_fast():
    p = pace.curve({"points": [[3, 1], [1, 1], [2, 3]]}); assert [q[0] for q in p] == [1, 2, 3]
    assert [round(float(v), 3) for v in pace.speeds(p, [0, 1, 1.5, 2, 2.5, 3, 9])] == [1, 1, 2, 3, 2, 1, 1]
    p = pace.curve({"points": [[1, 1], [2, 3, 0]]}); assert list(pace.speeds(p, [1.99, 2, 5])) == [1, 3, 3]      # a jump right at the point
    p = pace.curve({"points": [[1, 1], [2, 3, 0.5]]}); assert [round(float(v), 3) for v in pace.speeds(p, [1.5, 1.75, 2])] == [1, 2, 3]


def test_length_and_place():
    jump = pace.curve({"points": [[0, 1], [2, 2, 0]]}); w = pace.Pace(jump, 0, 4)
    assert abs(w.once - 3) < 1e-6 and abs(w.at(2.5) - 3) < 1e-6 and w.at(9) == 4
    w = pace.Pace(jump, 1, 4); assert abs(w.once - 2) < 1e-6 and abs(w.at(1) - 1) < 1e-6      # trimmed: the change stays at the same picture


def test_ends():
    s = {"points": [[0, 1], [2, 2, 0]]}
    assert clip(s, end="hold").index(8) == 95 and clip(s, end="hide").index(3.01) is None
    f = frames(clip(s), 6); assert f[:72] == f[72:] and f[0] == 0 and f == [*f[:72]] * 2
    f = frames(clip(s, end="bounce"), 6); assert max(f) == 95 and f[-1] <= 1 and all(abs(x - y) <= 2 for x, y in zip(f, f[1:]))
    v = clip(s, over=2.5); assert max(v.index(2.4 + i / 24) for i in range(40)) == 95 and min(v.index(2.4 + i / 24) for i in range(40)) > 60      # the rest of the clip, not its beginning


def test_slow_repeats_frames():
    f = frames(clip({"points": [[0, 0.5]]}), 4); assert all(f.count(i) == 2 for i in range(2, 40)) and f == sorted(f)


def test_stops():
    v = clip({"points": [[2, 1, 1, 3]]}, end="hold"); assert v.pace.once == 7 and v.pace.stops == [(2, 5)]
    f = frames(v, 7); assert f[:48] == list(range(48)) and set(f[48:121]) == {48} and f[120:] == list(range(48, 96))
    assert clip({"points": [[2, 1, 1, 3]]}, a=2.0).pace.stops == [(0, 3)] and not clip({"points": [[2, 1, 1, 3]]}, a=2.1).pace.stops and not clip({"points": [[2, 1, 1, 3]]}, b=2.0).pace.stops
    v = clip({"points": [[1, 2, 1, 1], [3, 2, 1, 2]]}); assert v.pace.stops == [(0.5, 1.5), (2.5, 4.5)] and abs(v.pace.once - 5) < 1e-9 and frames(v, 10)[120:] == frames(v, 5)      # each time it begins again
    f = frames(clip({"points": [[2, 1, 1, 1]]}, end="bounce"), 10); assert f[72] == 48 and 24 <= f[120:].count(48) <= 26      # on the way back, too
    f = frames(clip({"points": [[1.5, 1], [2, 0.1, 1, 1], [2.5, 1]]}, end="hold"), 9); assert f == sorted(f) and f.count(48) > 24 and f[-1] == 95      # a soft one


def test_steady():
    assert pace.steady(pace.curve({"points": [[1, 2, 1, 3], [2, 2]]})) == 2 and pace.steady(pace.curve({"points": [[1, 1], [2, 1.5]]})) is None


def test_check():
    def found(speed, **more): return [x["text"] for x in check({"width": 100, "height": 100, "duration": 2, "layers": [{"type": "video", "src": __file__, "speed": speed, **more}]}, "/", build=False)]
    assert not found(1.35, hold_length=True) and not found({"points": [[1, 1], [2, 3.5, 0.3]]}, full_length=4)
    assert any("silent" in t for t in found({"points": [[1, 2], [2, 1]]}, sound=True)) and not found({"points": [[1, 2]]}, sound=True)
    assert not found({"points": [[1, 1, 1, 3]]}, sound=True); assert any("speed" in t for t in found({"points": [[1, 1, 1, -1]]}))
    for bad in ({"points": []}, {"points": [[1]]}, {"point": [[1, 1]]}, {"points": [[1, 0]]}, "fast"): assert any("speed" in t for t in found(bad)), bad


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
