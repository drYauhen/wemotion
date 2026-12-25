"""Crossfade, an effect of the library (motion/effects/crossfade.yaml, motion/lights.py): what was there melts into what comes.

A new pose: the old one stays while the new one takes over, together they are always whole, nothing under them shines through. A layer
that comes or goes fades in and out; with a way in of its own it is half there as it arrives. A frame that becomes active
(motion/route.py) melts from what it showed before into what it shows now, seen only where the picture jumps, a clip that begins anew.
Nothing is drawn: the state says how much of the figure there is, motion/scene.py mixes the pictures."""
from .flash import _soft

ONCE = False
EARLY = 0.0            # the old pose does not begin to go before the next one is there


def span(o): return 0.0, o["time"]
def lit(s): return False
def steady(o, t): return []


def at(o, hits, t):
    s, T, ways = {}, o["time"], []
    for m, u in hits:
        if m.kinds == {"pose"}:
            if m.leaving and u >= 0: s["soft_off"] = 1.0 if u < T else 0.0       # it stays under the next one until that is all there
            elif not m.leaving and 0 <= u < T: s["melt"] = _soft(u / T)
        elif "active" in m.kinds:
            if 0 <= u < T: s["melt"], s["since"] = _soft(u / T), m.time
        elif m.kinds & {"in", "out"}: ways.append((u if m.leaving or m.cut else u + (T / 2 if m.begin is None else min(T / 2, m.time - m.begin)), m.leaving))      # how long it has been coming or going
    been = [w for w in ways if w[0] >= 0]
    if been:
        u, leaving = min(been); q = _soft(u / T)
        if u < T or leaving: s["soft_off" if leaving else "soft_on"] = 1 - q if leaving else q
    elif ways and not max(ways)[1]: s["soft_on"] = 0.0       # it has not come yet
    return s or None
