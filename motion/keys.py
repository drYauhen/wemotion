"""Keyframe tracks shared by layers and SVG elements: [[t, value], [t, value, easing], ...]."""
from . import easing
from .graphics import rgba


def lerp(a, b, q):
    if isinstance(a, str) or isinstance(b, str):
        ca, cb = rgba(a), rgba(b)
        return "#%02X%02X%02X" % tuple(round(ca[i] + (cb[i] - ca[i]) * q) for i in range(3))
    return a + (b - a) * q


def value_at(keys, t):
    """Value at t from [[t, v], [t, v, easing], ...] or [{t, v, easing}]; the easing shapes the move into a key."""
    ks = [(k["t"], k["v"], k.get("easing", "inOutSine")) if isinstance(k, dict)
          else (k[0], k[1], k[2] if len(k) > 2 else "inOutSine") for k in keys]
    if not ks: return None
    if t <= ks[0][0]: return ks[0][1]
    for (t0, v0, _), (t1, v1, e) in zip(ks, ks[1:]):
        if t <= t1:
            q = (t - t0) / (t1 - t0) if t1 > t0 else 1.0
            return lerp(v0, v1, easing.get(e)(q))
    return ks[-1][1]


