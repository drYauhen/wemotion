"""Animation preset library.

An enter preset is a function (p, params) -> transform dict, where p goes 0..1 (easing already applied).
At p=1 the unit must be at rest (identity transform).
An exit uses the same preset played backwards.
An idle preset is a function (t_seconds, index, params) -> dict that runs while the unit is on screen.

To add a preset, decorate a function with @enter("name") or @idle("name").
"""
import math
from .easing import spring_curve, in_out_sine

ENTER, IDLE = {}, {}
# default easing and pivot for each preset
DEFAULTS = {}

def enter(name, easing="outCubic", pivot="center"):
    def deco(fn):
        ENTER[name] = fn; DEFAULTS[name] = {"easing": easing, "pivot": pivot}; return fn
    return deco

def idle(name):
    def deco(fn): IDLE[name] = fn; return fn
    return deco

DIRS = {"left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1)}


def keyframes(p, keys, smooth=True):
    """Value at p from [(position 0..1, value), ...], like a CSS @keyframes track.
    smooth=True eases in and out between keys (what Animate.css-style keyframes look like)."""
    if p <= keys[0][0]: return keys[0][1]
    for (p0, v0), (p1, v1) in zip(keys, keys[1:]):
        if p <= p1:
            q = (p - p0) / (p1 - p0) if p1 > p0 else 1
            return v0 + (v1 - v0) * (in_out_sine(q) if smooth else q)
    return keys[-1][1]

@enter("fade")
def fade(p, k): return {"opacity": p}

@enter("slide", easing="outExpo")
def slide(p, k):
    dx, dy = DIRS[k.get("from", "left")]; d = k.get("distance", 300)
    return {"x": dx * d * (1 - p), "y": dy * d * (1 - p), "opacity": min(1, p * 2)}

@enter("pop", easing="outBack")
def pop(p, k):
    s = k.get("from_scale", 0.0) + (1 - k.get("from_scale", 0.0)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 3)}

@enter("blur_in", easing="outCubic")
def blur_in(p, k):
    s = 1 + k.get("scale", 0.3) * (1 - p)
    return {"blur": k.get("radius", 18) * (1 - p), "opacity": p, "sx": s, "sy": s}

@enter("spin", easing="outBack")
def spin(p, k):
    return {"rot": k.get("angle", -180) * (1 - p), "sx": p, "sy": p, "opacity": min(1, p * 2)}

@enter("typewriter", easing="linear")
def typewriter(p, k): return {"opacity": 1.0 if p > 0 else 0.0}

@enter("wipe", easing="inOutCubic", pivot="left")
def wipe(p, k): return {"sx": max(p, 0.0001)}

@enter("drop", easing="linear", pivot="bottom")
def drop(p, k):
    """Plop: falls from above with acceleration, hits, squashes and settles with a damped spring."""
    h = k.get("height", 500); fall = k.get("fall", 0.45); squash = k.get("squash", 0.45)
    if p < fall:
        q = p / fall
        stretch = 1 + 0.25 * q  # stretches while falling
        return {"y": -h * (1 - q * q), "sy": stretch, "sx": 1 / stretch, "opacity": min(1, q * 4)}
    q = (p - fall) / (1 - fall)
    # damped spring around 1: at impact sy = 1 - squash
    osc = math.exp(-5 * q) * math.cos(q * math.pi * 3.5)
    sy = 1 - squash * osc
    return {"sy": sy, "sx": 1 / max(sy, 0.2)}

@enter("rise", easing="outBack")
def rise(p, k):
    d = k.get("distance", 120)
    return {"y": d * (1 - p), "opacity": min(1, p * 2), "rot": k.get("tilt", 12) * (1 - p)}

@idle("wave")
def wave(t, i, k):
    return {"y": math.sin(t * k.get("speed", 4) + i * k.get("phase", 0.5)) * k.get("amp", 12)}

@idle("float")
def float_(t, i, k):
    return {"y": math.sin(t * k.get("speed", 2)) * k.get("amp", 8),
            "rot": math.sin(t * k.get("speed", 2) * 0.7) * k.get("tilt", 2)}

@idle("pulse")
def pulse(t, i, k):
    s = 1 + math.sin(t * k.get("speed", 5) + i * k.get("phase", 0.0)) * k.get("amp", 0.04)
    return {"sx": s, "sy": s}

@idle("shake")
def shake(t, i, k):
    a = k.get("amp", 4)
    return {"x": math.sin(t * 53 + i * 7) * a, "y": math.cos(t * 47 + i * 3) * a,
            "rot": math.sin(t * 41 + i) * k.get("tilt", 2)}


# ---------- library presets (after Animate.css, anime.js and the usual motion-design staples) ----------

@enter("zoom_in", easing="outCubic")
def zoom_in(p, k):
    """Grows from a small size while fading in (Animate.css zoomIn)."""
    s = k.get("from_scale", 0.3) + (1 - k.get("from_scale", 0.3)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 2)}

@enter("zoom_out", easing="outCubic")
def zoom_out(p, k):
    """Shrinks into place from oversized while fading in."""
    s = k.get("from_scale", 2.0) + (1 - k.get("from_scale", 2.0)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 2)}

@enter("stamp", easing="outQuart")
def stamp(p, k):
    """Slams down from large and settles, like a rubber stamp."""
    s = k.get("from_scale", 2.5) + (1 - k.get("from_scale", 2.5)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 4)}

@enter("flip", easing="outBack")
def flip(p, k):
    """Card flip around the vertical (axis: y) or horizontal (axis: x) axis — flat 2D version of flipInY/X."""
    v = max(p, 0.0001)
    return {"sx": v, "opacity": min(1, p * 3)} if k.get("axis", "y") == "y" else {"sy": v, "opacity": min(1, p * 3)}

@enter("bounce_in", easing="linear")
def bounce_in(p, k):
    """Pops in with a few decaying bounces of scale (Animate.css bounceIn)."""
    s = keyframes(p, [(0, 0.3), (0.2, 1.1), (0.4, 0.9), (0.6, 1.03), (0.8, 0.97), (1, 1)])
    return {"sx": s, "sy": s, "opacity": min(1, p / 0.6)}

@enter("back_in", easing="linear")
def back_in(p, k):
    """Flies in shrunk from a side, then grows to full size (Animate.css backInLeft/Right/Up/Down)."""
    dx, dy = DIRS[k.get("from", "left")]; d = k.get("distance", 1200)
    travel = keyframes(p, [(0, 1), (0.8, 0)])
    s = keyframes(p, [(0, 0.7), (0.8, 0.7), (1, 1)])
    return {"x": dx * d * travel, "y": dy * d * travel, "sx": s, "sy": s, "opacity": keyframes(p, [(0, 0.7), (0.8, 1)])}

@enter("spring_in", easing="linear")
def spring_in(p, k):
    """Slides in from a side on a physical spring, overshooting and settling."""
    dx, dy = DIRS[k.get("from", "right")]; d = k.get("distance", 600)
    v = spring_curve(p, k.get("bounces", 2), k.get("decay", 5.3))
    return {"x": dx * d * (1 - v), "y": dy * d * (1 - v), "opacity": min(1, p * 4)}

@enter("spring_pop", easing="linear")
def spring_pop(p, k):
    """Scales up from nothing on a spring."""
    v = spring_curve(p, k.get("bounces", 2), k.get("decay", 5.3))
    return {"sx": v, "sy": v, "opacity": min(1, p * 4)}

@enter("fly", easing="outExpo")
def fly(p, k):
    """Flies in from far off-screen along a direction, with a slight tilt."""
    dx, dy = DIRS[k.get("from", "right")]; d = k.get("distance", 1400)
    return {"x": dx * d * (1 - p), "y": dy * d * (1 - p), "rot": k.get("tilt", 0) * (1 - p)}

@enter("reveal_up", easing="inOutCubic", pivot="bottom")
def reveal_up(p, k):
    """Grows upward from its bottom edge (vertical wipe)."""
    return {"sy": max(p, 0.0001)}

@idle("heartbeat")
def heartbeat(t, i, k):
    """Double beat, then a pause (Animate.css heartBeat), repeating every `period` seconds."""
    period = max(k.get("period", 1.3), 0.05); a = k.get("amp", 0.12)
    q = ((t + i * k.get("phase", 0.0)) % period) / period
    s = 1 + a * keyframes(q, [(0, 0), (0.14, 1), (0.28, 0), (0.42, 1), (0.7, 0), (1, 0)])
    return {"sx": s, "sy": s}

@idle("breathe")
def breathe(t, i, k):
    """Slow, calm swell in and out."""
    s = 1 + math.sin(2 * math.pi * t / max(k.get("period", 4.0), 0.05) + i * k.get("phase", 0.0)) * k.get("amp", 0.03)
    return {"sx": s, "sy": s}

@idle("wobble")
def wobble(t, i, k):
    """Rocks gently side to side."""
    return {"rot": math.sin(t * k.get("speed", 3) + i * k.get("phase", 0.4)) * k.get("angle", 3)}

@idle("jelly")
def jelly(t, i, k):
    """Squash-and-stretch wobble, wider while shorter (rubber band)."""
    v = math.sin(t * k.get("speed", 6) + i * k.get("phase", 0.5)) * k.get("amp", 0.05)
    return {"sx": 1 + v, "sy": 1 - v}

@idle("flicker")
def flicker(t, i, k):
    """Irregular light flicker, like a neon sign."""
    n = math.sin(t * 37.0 + i * 3.1) * math.sin(t * 23.0 + i * 1.7) * math.sin(t * 11.0)
    return {"opacity": 1 - k.get("amp", 0.5) * max(0.0, n)}
