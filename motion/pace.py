"""The speed of a clip: one number, or a curve through points that are tied to pictures of the clip.

    speed: 1.35                       # the whole clip
    speed: {points: [[1.2, 1], [2, 3.5], [2.6, 1, 0.3]]}
           # [second of the clip, speed there, softness]. Before the first point and after the last one the speed stays as it is there.
           # softness 0..1: which part of the way from the point before the change takes. 1 (the usual) = all of it, a long smooth
           # one; 0.3 = the speed holds and changes shortly before the point; 0 = a jump right at the point
    speed: {points: [[2, 1, 1, 3]]}   # the fourth number: the clip stands on this picture for so many seconds, then it goes on.
           # Slow points before and after it make a soft stop: [[1.5, 1], [2, 0.1, 1, 3], [2.5, 1]]

A point belongs to a moment of the clip's file, not of the timeline: trimmed, moved or slipped, the change stays with the same movement.
A clip that runs backwards (`backwards: true`) goes over the same curve from its end: a picture keeps its speed and its stop.
Slowed down, frames are repeated. A clip whose speed changes is silent; with one speed and stops it is heard while it runs (motion/sound.py).
The app counts the same way (app/Sources/WeMotion/Speed.swift): change both together."""
import math
import numpy as np

LEAST, MOST, STEP, LONGEST = 0.05, 20.0, 1 / 240, 600.0     # STEP: s of the clip, inside one the speed is even; LONGEST: s, a stop


def curve(speed):
    """The points of a curve in order, [(second, speed, softness, how long it stands there)], or None: it is a plain number."""
    if not isinstance(speed, dict): return None
    got = [(float(p[0]), min(max(float(p[1]), LEAST), MOST), min(max(float(p[2]), 0.0), 1.0) if len(p) > 2 else 1.0,
            min(max(float(p[3]), 0.0), LONGEST) if len(p) > 3 else 0.0) for p in speed.get("points") or []]
    return sorted(got, key=lambda p: p[0]) or [(0.0, 1.0, 1.0, 0.0)]


def steady(points):
    """The one speed of a curve that only stops and goes on, None when it changes."""
    return points[0][1] if all(abs(p[1] - points[0][1]) < 1e-9 for p in points) else None


def speeds(points, x):
    """The speed at the seconds x of the clip."""
    x = np.asarray(x, float); v = np.full(x.shape, points[0][1])
    for (a, va, *_), (b, vb, soft, _) in zip(points, points[1:]):
        way = (b - a) * soft; q = np.clip((x - (b - way)) / way, 0, 1) if way > 1e-9 else (x >= b).astype(float)
        v = np.where(x >= a, va + (vb - va) * q * q * (3 - 2 * q), v)
    return v


class Pace:
    """How a clip runs from its second a to its second b, or `back` from b to a. `once`: how long that takes."""
    def __init__(self, points, a, b, back=False):
        n = max(math.ceil((b - a) / STEP), 1); self.x = np.linspace(0, b - a, n + 1); mid = (self.x[:-1] + self.x[1:]) / 2
        self.t = np.concatenate([[0], np.cumsum(np.diff(self.x) / speeds(points, b - mid if back else a + mid))]); self.stops = []
        for at, _, _, long in points[::-1] if back else points:       # [(from, to)] of the times it stands
            if long <= 0 or not (a < at <= b if back else a <= at < b): continue
            x = b - at if back else at - a; t = float(np.interp(x, self.x, self.t)); k = int(np.searchsorted(self.t, t, "right")); self.stops.append((t, t + long))
            self.t = np.concatenate([self.t[:k], [t, t + long], self.t[k:] + long]); self.x = np.concatenate([self.x[:k], [x, x], self.x[k:]])
        self.once = float(self.t[-1])

    def at(self, t):
        """How many seconds of the clip have been shown t seconds after its beginning."""
        return np.interp(t, self.t, self.x)
