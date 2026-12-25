"""The speed of a clip: one number, or a curve through points that are tied to pictures of the clip.

    speed: 1.35                       # the whole clip
    speed: {points: [[1.2, 1], [2, 3.5], [2.6, 1, 0.3]]}
           # [second of the clip, speed there, softness]. Before the first point and after the last one the speed stays as it is there.
           # softness 0..1: which part of the way from the point before the change takes. 1 (the usual) = all of it, a long smooth
           # one; 0.3 = the speed holds and changes shortly before the point; 0 = a jump right at the point

A point belongs to a moment of the clip's file, not of the timeline: trimmed, moved or slipped, the change stays with the same movement.
Slowed down, frames are repeated. A clip with a curve is silent (motion/sound.py).
The app counts the same way (app/Sources/WeMotion/Speed.swift): change both together."""
import math
import numpy as np

LEAST, MOST, STEP = 0.05, 20.0, 1 / 240     # STEP: s of the clip, inside one the speed is even


def curve(speed):
    """The points of a curve in order, [(second, speed, softness)], or None: it is a plain number."""
    if not isinstance(speed, dict): return None
    got = [(float(p[0]), min(max(float(p[1]), LEAST), MOST), min(max(float(p[2]), 0.0), 1.0) if len(p) > 2 else 1.0) for p in speed.get("points") or []]
    return sorted(got, key=lambda p: p[0]) or [(0.0, 1.0, 1.0)]


def speeds(points, x):
    """The speed at the seconds x of the clip."""
    x = np.asarray(x, float); v = np.full(x.shape, points[0][1])
    for (a, va, _), (b, vb, soft) in zip(points, points[1:]):
        way = (b - a) * soft; q = np.clip((x - (b - way)) / way, 0, 1) if way > 1e-9 else (x >= b).astype(float)
        v = np.where(x >= a, va + (vb - va) * q * q * (3 - 2 * q), v)
    return v


class Pace:
    """How a clip runs from its second a to its second b. `once`: how long that takes."""
    def __init__(self, points, a, b):
        n = max(math.ceil((b - a) / STEP), 1); self.x = np.linspace(0, b - a, n + 1)
        self.t = np.concatenate([[0], np.cumsum(np.diff(self.x) / speeds(points, a + (self.x[:-1] + self.x[1:]) / 2))]); self.once = float(self.t[-1])

    def at(self, t):
        """How many seconds of the clip have been shown t seconds after its beginning."""
        return float(np.interp(t, self.t, self.x))
