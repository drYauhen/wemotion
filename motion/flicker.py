"""Flicker, an effect of the library (motion/effects/flicker.yaml): the figure gets fainter and comes back, like a neon sign or evenly."""
import math

ONCE = True
WHOLE = True
SOFT = True


def span(o): return 0.0, 0.0
def lit(s): return False
def steady(o, t): return [t]


def at(o, hits, t):
    m = max((m for m, _ in hits), key=lambda m: m.weight); u = (t - (m.begin or 0.0)) / o["time"]; n = 0 if int(o["together"]) == 0 else m.n
    if int(o["form"]): dark = 0.5 - 0.5 * math.cos(2 * math.pi * (u - n * 0.12))
    else:
        u += 5.56       # it begins with a flicker, not with a pause
        dark = 0.9 * max(0.0, math.sin(37 * u + n * 3.1) * math.sin(23 * u + n * 1.7) * math.sin(11 * u)) + 0.05 * (1 + math.sin(61 * u + n))      # and it hums a little
    return {"move": {"x": 0.0, "y": 0.0, "rot": 0.0, "sx": 1.0, "sy": 1.0, "opacity": 1 - m.weight * o["depth"] * dark}, "middle": True, "grows_in": True}
