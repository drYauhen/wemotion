"""Bounce, an effect of the library (motion/effects/bounce.yaml, motion/lights.py): it pushes the figure for a moment and brings it
back. A way in or out changes whether the figure is there, this one never does. Nothing is drawn, the figure itself moves and takes
its halo and shadow along. A sum of closed curves that start and end at rest, so it never jumps, whatever comes after what
(only a kick in size is there at once, that is how words bob)."""
import math
from .graphics import transform
from .points import seen as _box

ONCE = True            # one push where one pose hands over to the next
WHOLE = True           # it goes on over a change of pose


def span(o): return o["time"], 2 * o["time"]
def lit(s): return False
def takes(o): return o["time"]
def _step(o): return 1.6 * o["time"]


def steady(o, t):
    """always: one push after another."""
    p = _step(o); n = math.floor(t / p); return [k * p for k in range(n - 1, n + 1)]


def at(o, hits, t):
    x = y = rot = 0.0; sx = sy = 1.0; kick = 0.0; some = False
    for m, u in hits:
        T = o["time"] * m.k; w = m.weight if m.weight == 1 else o["weak"]
        if m.leaving: u += T         # the push ends as it goes
        if not 0 < u < 2 * T: continue
        some = True; q = min(u / T, 1.0); calm = 1 - u / (2 * T)
        side = -1 if (round(m.time / _step(o)) if "always" in m.kinds else m.n) % 2 else 1
        y -= o["height"] * w * 4 * q * (1 - q); rot += o["tilt"] * w * side * math.sin(math.pi * q)
        x += o["shake"] * w * math.sin(2 * math.pi * 9.5 * u) * math.exp(-2.4 * u / T) * calm
        kick = max(kick, o["swell"] * w * math.exp(-u / (0.3 * T)))      # kicks do not pile up
        sq = o["squash"] * w; p = math.sin(math.pi * min(max((u - T if o["height"] else u) / (0.6 * T), 0.0), 1.0))
        if o["height"]: p -= 0.35 * math.sin(2 * math.pi * q) ** 2      # long in the air, flat on the ground
        sx *= 1 + 0.6 * sq * p; sy *= 1 - sq * p
    return {"move": {"x": x, "y": y, "rot": rot, "sx": sx * (1 + kick), "sy": sy * (1 + kick)}, "middle": o["anchor"] == 1, "point": o["anchor"] if isinstance(o["anchor"], str) else None} if some else None


def landings(o, hits):
    """The Moments when the figure is on the ground again after a jump, from the moments it jumps at."""
    out = []
    for m in hits if o["height"] > 0 else ():
        w = m.weight if m.weight == 1 else o["weak"]
        if w > 0: out.append((m.time if m.leaving else m.time + o["time"] * m.k, w))      # a jump that ends as it goes lands as it goes
    return out


def moved(st, state, sprite, frame=None, pivot=False, spot=None):
    """The transform `st` with the push on top, around the feet or the middle of the figure. frame: its box on the canvas where the
    picture changes all the time (a video, a slide). pivot: the middle is the point the picture turns around (a word on its plate).
    spot: gives a named point of the figure in the pixels of its picture, or None."""
    if frame: ox, oy = sprite.pos[0] - sprite.pivot[0], sprite.pos[1] - sprite.pivot[1]; x0, y0, x1, y1 = frame[0] - ox, frame[1] - oy, frame[0] + frame[2] - ox, frame[1] + frame[3] - oy
    else: x0, y0, x1, y1 = _box(sprite)
    p = (x0 + x1) / 2, (y0 + y1) / 2 if state["middle"] else y1; mv = state["move"]
    if state.get("grows_in"): c = st.get("pin", 1.0); mv = {k: 1 + (v - 1) * c if k in ("sx", "sy", "opacity") else v * c for k, v in mv.items()}
    if pivot and state["middle"]: p = sprite.pivot
    if state.get("point") and spot: p = spot(state["point"], (x0, y0, x1, y1)) or p
    out = {**st, "rot": st.get("rot", 0.0) + mv["rot"], "sx": st.get("sx", 1.0) * mv["sx"], "sy": st.get("sy", 1.0) * mv["sy"], "opacity": st.get("opacity", 1.0) * mv.get("opacity", 1.0)}
    a, b = transform(st, sprite.pivot, sprite.pos), transform(out, sprite.pivot, sprite.pos)
    at = lambda m: (m[0] * p[0] + m[1] * p[1] + m[2], m[3] * p[0] + m[4] * p[1] + m[5])
    (ax, ay), (bx, by) = at(a), at(b)
    return {**out, "x": st.get("x", 0.0) + ax - bx + mv["x"], "y": st.get("y", 0.0) + ay - by + mv["y"]}
