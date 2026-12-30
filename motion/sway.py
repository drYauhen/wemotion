"""Sway, an effect of the library (motion/effects/sway.yaml): the figure goes to and fro in its place without a stop: a wave through the
letters, floating, breathing, a heartbeat. A Bounce answers to a moment with one push, a Sway lasts. It begins at rest, grows with a way
in, and softens where a section or its own `start` and `end` cut it."""
import math
from .presets import keyframes

ONCE = True
WHOLE = True
SOFT = True            # it does not break off: what cuts it lets it die away (lights.Glow)
HEART = [(0, 0), (0.14, 1), (0.28, 0), (0.42, 1), (0.7, 0), (1, 0)]


def span(o): return 0.0, 0.0
def lit(s): return False
def steady(o, t): return [t]


def at(o, hits, t):
    m = max((m for m, _ in hits), key=lambda m: m.weight); w = m.weight; u = (t - (m.begin or 0.0)) / o["time"] - m.n * o["later"]; form = int(o["form"])
    if form == 1: a = b = c = keyframes(u % 1, HEART)
    elif form == 2: v = u + m.n * 1.13; a, b, c = math.cos(2 * math.pi * 0.887 * v), math.sin(2 * math.pi * v), math.sin(2 * math.pi * 0.774 * v)
    else: a = math.sin(2 * math.pi * u); b = c = math.sin(math.pi * u) if o["up"] else a      # what floats rocks half as often as it rises
    grow, wide = 1 + w * o["grow"] * a, w * o["stretch"] * a
    return {"move": {"x": w * o["side"] * b, "y": -w * o["up"] * a, "rot": w * o["turn"] * c, "sx": grow * (1 + wide), "sy": grow * (1 - wide)},
            "middle": o["anchor"] == 0, "point": o["anchor"] if isinstance(o["anchor"], str) else None, "grows_in": True}
