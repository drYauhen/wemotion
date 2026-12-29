"""Animation preset library.

An enter preset is a function (p, params, ctx) -> transform dict, where p goes 0..1 (easing already applied).
At p=1 the unit must be at rest (identity transform).
An exit uses the same preset played backwards.
An idle preset is a function (t_seconds, index, params, ctx) -> dict that runs while the unit is on screen.
A reaction is a function (dt, params, ctx) -> dict: a closed-form impulse that starts at an event
(a unit's own cue or another unit's, e.g. "the next plate landed") and is added on top of the state.
dt = seconds since the event, always >= 0. It should die out by itself.

`ctx` (a Ctx, may be None) tells a preset where it is: scene time, the unit (its id and cues) and the
music clock once the project has music. Presets that don't need it just ignore it.

To add a preset, decorate a function with @enter("name"), @idle("name") or @react("name").
`params={...}` declares the parameter schema (see P); parameters it leaves out are still found from the
k.get("name", default) calls in the code, with their default only.
"""
import math
from .easing import spring_curve, in_out_sine

ENTER, IDLE, REACT = {}, {}, {}
# default easing and pivot for each enter preset
DEFAULTS = {}
# declared parameter schemas: {preset name: {param: P}}
SCHEMA = {}


class P:
    """One preset parameter: default, range and a short description, for the inspector, macro knobs and agents."""
    def __init__(self, default, min=None, max=None, doc="", unit=None, choices=None, label=None, when=None, kind=None):      # kind: "colors" = several colors in one line; when: {setting: [its values]}, it matters only then; "a|b" = one of the two
        self.default, self.min, self.max, self.doc, self.unit, self.choices, self.label, self.when, self.kind = default, min, max, doc, unit, choices, label, when, kind

    def to_json(self):
        d = {"default": self.default, "type": type(self.default).__name__}
        for k in ("min", "max", "doc", "unit", "choices", "label", "when", "kind"):
            if getattr(self, k) not in (None, ""): d[k] = getattr(self, k)
        return d


class Ctx:
    """What a preset may know besides its own params. Built by the layer for each unit and frame."""
    __slots__ = ("t", "lt", "unit", "clock", "seed")
    def __init__(self, t, lt, unit=None, clock=None, seed=1):
        self.t, self.lt, self.unit, self.clock = t, lt, unit, clock   # scene time, layer time, Unit, music clock
        self.seed = seed   # the layer's seed, for randomness that belongs to the unit

    @property
    def uid(self): return getattr(self.unit, "uid", None)

    @property
    def cues(self): return getattr(self.unit, "cues", {}) or {}


def enter(name, easing="outCubic", pivot="center", params=None, **more):
    """more: duration = its natural length, s; out_easing = its easing when it plays as an exit."""
    def deco(fn):
        ENTER[name] = fn; DEFAULTS[name] = {"easing": easing, "pivot": pivot, **more}
        if params: SCHEMA[name] = params
        return fn
    return deco

def idle(name, params=None):
    def deco(fn):
        IDLE[name] = fn
        if params: SCHEMA[name] = params
        return fn
    return deco

def react(name, params=None):
    def deco(fn):
        REACT[name] = fn
        if params: SCHEMA["react:" + name] = params
        return fn
    return deco

DIRS = {"left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1)}
def SIDE(default): return P(default, choices=[*DIRS], doc="the side it comes from")


def keyframes(p, keys, smooth=True):
    """Value at p from [(position 0..1, value), ...], like a CSS @keyframes track.
    smooth=True eases in and out between keys (what Animate.css-style keyframes look like)."""
    if p <= keys[0][0]: return keys[0][1]
    for (p0, v0), (p1, v1) in zip(keys, keys[1:]):
        if p <= p1:
            q = (p - p0) / (p1 - p0) if p1 > p0 else 1
            return v0 + (v1 - v0) * (in_out_sine(q) if smooth else q)
    return keys[-1][1]

@enter("appear", easing="linear", duration=0.001, out_easing="linear")
def appear(p, k, ctx=None):
    """It is simply there, or simply gone, at its time. Effects can be added to that moment."""
    return {} if p > 0 else {"opacity": 0.0}

@enter("fade")
def fade(p, k, ctx=None): return {"opacity": p}

@enter("slide", easing="outExpo", params={"from": SIDE("left")})
def slide(p, k, ctx=None):
    dx, dy = DIRS[k.get("from", "left")]; d = k.get("distance", 300)
    return {"x": dx * d * (1 - p), "y": dy * d * (1 - p), "opacity": min(1, p * 2)}

@enter("pop", easing="outBack")
def pop(p, k, ctx=None):
    s = k.get("from_scale", 0.0) + (1 - k.get("from_scale", 0.0)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 3)}

@enter("blur_in", easing="outCubic")
def blur_in(p, k, ctx=None):
    s = 1 + k.get("scale", 0.3) * (1 - p)
    return {"blur": k.get("radius", 18) * (1 - p), "opacity": p, "sx": s, "sy": s}

@enter("spin", easing="outBack")
def spin(p, k, ctx=None):
    return {"rot": k.get("angle", -180) * (1 - p), "sx": p, "sy": p, "opacity": min(1, p * 2)}

@enter("typewriter", easing="linear")
def typewriter(p, k, ctx=None): return {"opacity": 1.0 if p > 0 else 0.0}

@enter("wipe", easing="inOutCubic", pivot="left")
def wipe(p, k, ctx=None): return {"sx": max(p, 0.0001)}

@enter("drop", easing="linear", pivot="bottom", params={
    "height": P(500, 0, 3000, "how far above it starts", "px"),
    "fall": P(0.45, 0.05, 0.95, "share of the time spent falling"),
    "squash": P(0.45, 0.0, 0.9, "how flat it gets on impact")})
def drop(p, k, ctx=None):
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
def rise(p, k, ctx=None):
    d = k.get("distance", 120)
    return {"y": d * (1 - p), "opacity": min(1, p * 2), "rot": k.get("tilt", 12) * (1 - p)}

@idle("wave")
def wave(t, i, k, ctx=None):
    return {"y": math.sin(t * k.get("speed", 4) + i * k.get("phase", 0.5)) * k.get("amp", 12)}

@idle("float")
def float_(t, i, k, ctx=None):
    return {"y": math.sin(t * k.get("speed", 2)) * k.get("amp", 8),
            "rot": math.sin(t * k.get("speed", 2) * 0.7) * k.get("tilt", 2)}

@idle("pulse")
def pulse(t, i, k, ctx=None):
    s = 1 + math.sin(t * k.get("speed", 5) + i * k.get("phase", 0.0)) * k.get("amp", 0.04)
    return {"sx": s, "sy": s}

@idle("shake")
def shake(t, i, k, ctx=None):
    a = k.get("amp", 4)
    return {"x": math.sin(t * 53 + i * 7) * a, "y": math.cos(t * 47 + i * 3) * a,
            "rot": math.sin(t * 41 + i) * k.get("tilt", 2)}


# ---------- library presets (after Animate.css, anime.js and the usual motion-design staples) ----------

@enter("zoom_in", easing="outCubic")
def zoom_in(p, k, ctx=None):
    """Grows from a small size while fading in (Animate.css zoomIn)."""
    s = k.get("from_scale", 0.3) + (1 - k.get("from_scale", 0.3)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 2)}

@enter("zoom_out", easing="outCubic")
def zoom_out(p, k, ctx=None):
    """Shrinks into place from oversized while fading in."""
    s = k.get("from_scale", 2.0) + (1 - k.get("from_scale", 2.0)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 2)}

@enter("stamp", easing="outQuart")
def stamp(p, k, ctx=None):
    """Slams down from large and settles, like a rubber stamp."""
    s = k.get("from_scale", 2.5) + (1 - k.get("from_scale", 2.5)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 4)}

@enter("flip", easing="outBack", params={"axis": P("y", choices=["y", "x"], doc="y: like a door, x: like a flap")})
def flip(p, k, ctx=None):
    """Card flip around the vertical (axis: y) or horizontal (axis: x) axis — flat 2D version of flipInY/X."""
    v = max(p, 0.0001)
    return {"sx": v, "opacity": min(1, p * 3)} if k.get("axis", "y") == "y" else {"sy": v, "opacity": min(1, p * 3)}

@enter("bounce_in", easing="linear")
def bounce_in(p, k, ctx=None):
    """Pops in with a few decaying bounces of scale (Animate.css bounceIn)."""
    s = keyframes(p, [(0, 0.3), (0.2, 1.1), (0.4, 0.9), (0.6, 1.03), (0.8, 0.97), (1, 1)])
    return {"sx": s, "sy": s, "opacity": min(1, p / 0.6)}

@enter("back_in", easing="linear", params={"from": SIDE("left")})
def back_in(p, k, ctx=None):
    """Flies in shrunk from a side, then grows to full size (Animate.css backInLeft/Right/Up/Down)."""
    dx, dy = DIRS[k.get("from", "left")]; d = k.get("distance", 1200)
    travel = keyframes(p, [(0, 1), (0.8, 0)])
    s = keyframes(p, [(0, 0.7), (0.8, 0.7), (1, 1)])
    return {"x": dx * d * travel, "y": dy * d * travel, "sx": s, "sy": s, "opacity": keyframes(p, [(0, 0.7), (0.8, 1)])}

@enter("spring_in", easing="linear", params={"from": SIDE("right")})
def spring_in(p, k, ctx=None):
    """Slides in from a side on a physical spring, overshooting and settling."""
    dx, dy = DIRS[k.get("from", "right")]; d = k.get("distance", 600)
    v = spring_curve(p, k.get("bounces", 2), k.get("decay", 5.3))
    return {"x": dx * d * (1 - v), "y": dy * d * (1 - v), "opacity": min(1, p * 4)}

@enter("spring_pop", easing="linear", params={
    "bounces": P(2, 0, 8, "overshoots before it settles"),
    "decay": P(5.3, 1.0, 12.0, "how fast the bounces die out")})
def spring_pop(p, k, ctx=None):
    """Scales up from nothing on a spring."""
    v = spring_curve(p, k.get("bounces", 2), k.get("decay", 5.3))
    return {"sx": v, "sy": v, "opacity": min(1, p * 4)}

@enter("fly", easing="outExpo", params={"from": SIDE("right")})
def fly(p, k, ctx=None):
    """Flies in from far off-screen along a direction, with a slight tilt."""
    dx, dy = DIRS[k.get("from", "right")]; d = k.get("distance", 1400)
    return {"x": dx * d * (1 - p), "y": dy * d * (1 - p), "rot": k.get("tilt", 0) * (1 - p)}

@enter("reveal_up", easing="inOutCubic", pivot="bottom")
def reveal_up(p, k, ctx=None):
    """Grows upward from its bottom edge (vertical wipe)."""
    return {"sy": max(p, 0.0001)}

# ---------- paper: the state key "h" is the height above the table, it drives the ground shadow ----------

_FROM = {**DIRS, "top_left": (-1, -1), "top_right": (1, -1), "above": (0, 0)}


def _unit_rng(ctx, what):
    from .rand import rng
    return rng(getattr(ctx, "seed", 1) if ctx else 1, ctx.uid if ctx else None, what)


@enter("paper_fall", easing="linear", duration=0.9, out_easing="linear", params={
    "from": P("top_left", doc="where it comes from; around: every piece from its own side",
              choices=["top_left", "top_right", "up", "left", "right", "down", "above", "around"]),
    "distance": P(900, 0, 3000, "how far away it starts", "px"),
    "height": P(1.25, 0, 4, "how much larger it is up in the air"),
    "swing": P(16, 0, 180, "turning on the way down", "deg"),
    "bounce": P(0.05, 0, 0.3, "small hop after it lands")})
def paper_fall(p, k, ctx=None):
    """A piece of paper falls onto the table: large and swinging in the air, its shadow closes in as it lands."""
    if p >= 1: return {}
    fall = 0.8
    u = min(p / fall, 1.0)
    if p < fall: h = 1 - u ** 1.7
    else: q = (p - fall) / (1 - fall); h = k.get("bounce", 0.05) * math.sin(math.pi * q) * (1 - q)
    side = k.get("from", "top_left"); swing = k.get("swing", 16)
    if side == "around" and ctx is not None and ctx.unit is not None:
        ox, oy = ctx.unit.offset; r = _unit_rng(ctx, "fall"); a = math.atan2(oy, ox) if ox or oy else r.uniform(-3.14, 3.14)
        dx, dy = 1.5 * math.cos(a), 1.5 * math.sin(a); swing *= r.uniform(-1, 1) * 2.4
    else: dx, dy = _FROM.get(side, (-1, -1))
    d = k.get("distance", 900) * h ** 1.3; s = 1 + k.get("height", 1.25) * h
    return {"x": dx * d + 40 * math.sin(u * 5) * h, "y": dy * d * 0.75, "rot": swing * h * math.cos(u * 4.2), "sx": s, "sy": s,
            "h": h, "opacity": min(1.0, p * 14)}

@enter("shatter", easing="linear", duration=2.2, out_easing="linear", params={
    "power": P(1.0, 0.1, 4, "how hard the pieces are thrown"),
    "spin": P(120, 0, 720, "how much they turn", "deg"),
    "gravity": P(1.0, 0, 4, "how fast they drop"),
    "wave": P(0.08, 0, 0.6, "how much later the outer pieces go")})
def shatter(p, k, ctx=None):
    """The picture bursts and its pieces fly off (as an exit), or the pieces fly together (as an enter). For a picture in Pieces."""
    if p >= 1: return {}
    if p <= 0: return {"opacity": 0.0}
    ox, oy = ctx.unit.offset if ctx is not None and ctx.unit is not None else (0.0, 0.0)
    d = math.hypot(ox, oy); lag = k.get("wave", 0.08) * min(d / 1100, 1.0)
    x = max(1 - p - lag, 0.0) * 2.2
    if x <= 0: return {}
    r = _unit_rng(ctx, "shatter"); g = 1 - math.exp(-2 * x); v = r.uniform(0.8, 1.35) * k.get("power", 1.0)
    s = 1 + r.uniform(0.1, 0.75) * g
    return {"x": (ox * 1.5 + ox / (d + 1) * 430) * v * g, "y": (oy * 1.3 + oy / (d + 1) * 250) * v * g + 520 * k.get("gravity", 1.0) * x * x,
            "rot": r.uniform(-1, 1) * k.get("spin", 120) * g, "sx": s, "sy": s, "h": min(0.02 * min(x * 20, 1) + 0.55 * g, 0.8)}

@enter("put_back", easing="inOutCubic", duration=0.5, out_easing="inOutCubic", params={
    "spread": P(600, 0, 2000, "how far the pieces are scattered", "px"),
    "turn": P(150, 0, 180, "how much they are turned", "deg"),
    "lift": P(0.12, 0, 0.6, "how high a piece is lifted")})
def put_back(p, k, ctx=None):
    """Torn pieces lie scattered on the table and are put back one by one, by hand. For a picture in Pieces; a stagger of 0.4 suits it."""
    if p >= 1: return {}
    r = _unit_rng(ctx, "scatter"); ox, oy = ctx.unit.offset if ctx is not None and ctx.unit is not None else (0.0, 0.0)
    sp = k.get("spread", 600); x, y, a = r.uniform(-1, 1) * sp, r.uniform(-1, 1) * sp * 0.6, r.uniform(-1, 1) * k.get("turn", 150)
    h = math.sin(math.pi * p) * k.get("lift", 0.12); s = 1 + 0.7 * h
    return {"x": (x - ox) * (1 - p), "y": (y - oy) * (1 - p), "rot": a * (1 - p), "sx": s, "sy": s, "h": h}

@idle("heartbeat")
def heartbeat(t, i, k, ctx=None):
    """Double beat, then a pause (Animate.css heartBeat), repeating every `period` seconds."""
    period = max(k.get("period", 1.3), 0.05); a = k.get("amp", 0.12)
    q = ((t + i * k.get("phase", 0.0)) % period) / period
    s = 1 + a * keyframes(q, [(0, 0), (0.14, 1), (0.28, 0), (0.42, 1), (0.7, 0), (1, 0)])
    return {"sx": s, "sy": s}

@idle("breathe")
def breathe(t, i, k, ctx=None):
    """Slow, calm swell in and out."""
    s = 1 + math.sin(2 * math.pi * t / max(k.get("period", 4.0), 0.05) + i * k.get("phase", 0.0)) * k.get("amp", 0.03)
    return {"sx": s, "sy": s}

@idle("wobble")
def wobble(t, i, k, ctx=None):
    """Rocks gently side to side."""
    return {"rot": math.sin(t * k.get("speed", 3) + i * k.get("phase", 0.4)) * k.get("angle", 3)}

@idle("jelly")
def jelly(t, i, k, ctx=None):
    """Squash-and-stretch wobble, wider while shorter (rubber band)."""
    v = math.sin(t * k.get("speed", 6) + i * k.get("phase", 0.5)) * k.get("amp", 0.05)
    return {"sx": 1 + v, "sy": 1 - v}

@idle("flicker")
def flicker(t, i, k, ctx=None):
    """Irregular light flicker, like a neon sign."""
    n = math.sin(t * 37.0 + i * 3.1) * math.sin(t * 23.0 + i * 1.7) * math.sin(t * 11.0)
    return {"opacity": 1 - k.get("amp", 0.5) * max(0.0, n)}


# ---------- reactions: impulses started by an event ----------

@react("shake", params={"amp": P(14, 0, 80, "sideways swing", "px"), "tilt": P(3, 0, 20, "rocking", "deg"),
                        "freq": P(9.5, 1, 30, "swings per second", "Hz"), "decay": P(8, 1, 30, "damping")})
def shake_react(dt, k, ctx=None):
    """Rattles sideways and rocks, dying out (hit by a neighbour)."""
    e = math.exp(-dt * k.get("decay", 8)); w = 2 * math.pi * k.get("freq", 9.5) * dt
    return {"x": k.get("amp", 14) * math.sin(w) * e, "rot": k.get("tilt", 3) * math.sin(w * 0.83) * e}

@react("jolt", params={"amp": P(0.18, -0.5, 0.8, "scale kick"), "decay": P(10, 1, 40, "damping")})
def jolt_react(dt, k, ctx=None):
    """A quick scale kick that settles (a landing, a beat hit)."""
    s = 1 + k.get("amp", 0.18) * math.exp(-dt * k.get("decay", 10))
    return {"sx": s, "sy": s}

@react("nudge", params={"dx": P(40, -2000, 2000, "push to the side", "px"), "dy": P(0, -2000, 2000, "push down", "px"),
                        "time": P(0.4, 0.05, 3, "time to come back", "s"), "decay": P(3, 0, 20, "how soon it eases")})
def nudge_react(dt, k, ctx=None):
    """Gets pushed aside and comes back (one soft bump)."""
    q = dt / max(k.get("time", 0.4), 1e-6)
    if q >= 1: return {}
    v = math.sin(math.pi * q) * math.exp(-q * k.get("decay", 3))
    return {"x": k.get("dx", 40) * v, "y": k.get("dy", 0) * v}
