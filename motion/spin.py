"""Spin, an effect of the library (motion/effects/spin.yaml): all the time it turns on and on; at a moment it makes whole turns and stands
as it stood. With an `end` of its own it comes to it after whole turns, too, so it never jumps back."""
from .easing import in_out_sine

ONCE = True
WHOLE = True
LONG = 6.0             # s, the longest turn that answers to a moment


def _time(o): return min(o["time"], LONG)
def span(o): return 0.0, _time(o)
def lit(s): return False
def steady(o, t): return [t]


def at(o, hits, t):
    a = 0.0
    for m, u in hits:
        if "always" in m.kinds:
            u = t - (m.begin or 0.0); one = o["time"]
            if m.until is not None and (long := m.until - (m.begin or 0.0)) > 0: one = long / max(1, round(long / one))
            a += u / one
        else:
            q = u / _time(o) + (1 if m.leaving and m.cut else 0)      # what is gone at once has turned before
            if 0 < q < 1: a += round(o["turns"]) * in_out_sine(q)
    a %= 1.0
    return {"move": {"x": 0.0, "y": 0.0, "rot": 360 * a * (-1 if int(o["way"]) else 1), "sx": 1.0, "sy": 1.0},
            "middle": o["anchor"] == 0, "point": o["anchor"] if isinstance(o["anchor"], str) else None} if a else None
