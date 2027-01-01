"""Collage motion: one setting on a slide that brings a whole collage in, breaks it up or takes it away.

    - type: slide
      collage:
        in: {preset: one_by_one, params: {pace: auto}}
        middle: {preset: burst_and_back, at: 6, params: {away: 1.6}}
        out: {preset: burst}
      layers: [...]                      # the collage: any design

The motion reads the collage itself: what the base is, how big every element is, where it lies and what it lies on. So one
motion works on any design, and the design can change under it. Nothing lands before the things it lies on. Elements keep
their own in / out, poses and effects; the collage moves each layer as a whole on top of that.

A layer of the collage can say `comes_last: true` (it comes after the others) or `aside: over` (it is part of the base
and does not move on its own). Lyrics never take part. Landings fall on the beats of the song; without one the
beat is half a second."""
import bisect, json, math
import numpy as np
from . import keep
from PIL import Image
from .graphics import mul, place, scale_matrix, transform
from . import events
from .presets import P, SCHEMA
from .rand import rng
from .lights import Moment

IN, MIDDLE, OUT = {}, {}, {}
APART = ("lyrics", "zone", "sound")   # layers that are no elements of a collage
FALL, LANDS = 0.62, 0.8        # a fall takes so long, and touches down after this part of it
JUMP, JUMP_UP = 0.9, 0.45      # the sheet jumps in; after JUMP_UP it covers what was there before


events.behaviour("collage", says=["in", "out", "moves", "starts", "stops"])


def motion(where, name, params=None):
    def deco(fn):
        where[name] = fn
        if params: SCHEMA["collage:" + name] = params
        return fn
    return deco


def _param(name, params, k):
    d = SCHEMA["collage:" + name][k]; v = (params or {}).get(k, d.default)
    if d.choices: return v if v in d.choices else d.default
    return min(max(float(v), d.min if d.min is not None else -1e9), d.max if d.max is not None else 1e9)


# ---------- how one element moves: (seconds, its numbers) -> transform; {} = it lies in its place ----------

def fall(t, k):
    """From above the frame down to its place; the shadow closes in as it lands."""
    p = t / FALL
    if p <= 0: return {"opacity": 0.0}
    if p >= 1: return {}
    u = min(p / LANDS, 1.0); q = (p - LANDS) / (1 - LANDS)
    h = 1 - u ** 1.9 if p < LANDS else 0.05 * math.sin(math.pi * q) * (1 - q)
    s = 1 + 0.55 * h; d = h ** 1.15
    return {"x": k["side"] * d, "y": -k["up"] * d, "rot": k["swing"] * h * math.cos(u * 3.2), "sx": s, "sy": s, "h": h}


def thrown(x, k):
    """x = 0 in its place, 1 = out of the frame, away from the middle."""
    if x <= 0: return {}
    if x >= 1: return {"opacity": 0.0}
    g = (1 - math.exp(-1.2 * x)) / (1 - math.exp(-1.2)); s = 1 + k["grow"] * g
    return {"x": k["dx"] * g, "y": k["dy"] * g, "rot": k["spin"] * g, "sx": s, "sy": s, "h": min(x * 6, 1) * (0.1 + 0.6 * g)}


def jump(t, h):
    """The whole sheet jumps in from below and lands a little too large. Never smaller than the frame once it is there."""
    p = t / JUMP
    if p >= 1: return {}
    if p <= 0: return {"opacity": 0.0}
    if p < 0.5:
        e = 1 - (1 - 2 * p) ** 3; s = 0.72 + 0.34 * e
        return {"y": 1.16 * h * (1 - e), "rot": -9 * (1 - e), "sx": s, "sy": s}
    s = 1 + 0.06 * math.exp(-10 * (p - 0.5)) * abs(math.cos(14 * (p - 0.5))) * 2 * (1 - p)
    return {"sx": s, "sy": s}


# ---------- reading the collage ----------

class Element:
    """One layer of the collage: its place, its size (part of the frame) and the elements it lies on."""
    def __init__(self, i, layer, mask, q):
        ys, xs = np.nonzero(mask)
        self.i, self.layer, self.area = i, layer, float(mask.mean())
        self.box = [v / q for v in (int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1)]
        self.center = ((self.box[0] + self.box[2]) / 2, (self.box[1] + self.box[3]) / 2)
        self.last = layer.spec.get("comes_last") is True; self.under = set()
        self.base = self.area > 0.9 or bool(layer.spec.get("aside"))
        self.carry = []        # [fn(t) -> transform]: the first that is not at rest wins


def _mask(scene, layer, q):
    """Where the layer lies when it rests, in its own place and tilt."""
    sc = getattr(layer.units[0].sprite, "scene", None) if layer.is_slide and layer.units else None; key = None
    if sc is not None and sc.masks is not None:      # a slide that the editor has kept looks as it did (motion/keep.py)
        key = json.dumps([{k: v for k, v in layer.spec.items() if k != "layers"}, scene.w, scene.h, q], sort_keys=True, default=repr)
        if key not in sc.masks and (m := keep.seen(sc, key)) is not None: sc.masks[key] = m
        if key in sc.masks: return sc.masks[key]
    elif scene.kept_by and layer.spec["type"] in keep.STILL and not layer.spec.get("outline") and not layer.spec.get("edge"):      # Scene.layout reads the picture of a cut-out one, that has to be drawn
        key = scene.kept_by.rest_key(layer, scene, q); m = scene.kept_by.rest(key)
        if m is not None: return m
    img = Image.new("RGBA", (max(1, round(scene.w * q)), max(1, round(scene.h * q)))); root = scale_matrix(q)
    lm, _ = layer.move_matrix(layer.start); base = root if lm is None else mul(root, lm)
    for u in layer.units:
        u.sprite.at(0.0, True); m = base
        if u.group is not None: m = mul(base, u.group.matrix(0.0, None, True)[0])
        place(img, u.sprite, {}, m)
    m = np.asarray(img.getchannel("A")) > 100
    if key and layer.is_slide: sc.masks[key] = m; keep.see(sc, key, m)
    elif key: scene.kept_by.rest(key, m)
    return m


def read(scene):
    """The elements of a slide's scene, from the lowest to the highest, the base among them."""
    q = min(1.0, 240 / max(scene.w, scene.h)); out, masks = [], []
    for i, l in enumerate(scene.layers):
        if l.spec["type"] in APART: continue
        m = _mask(scene, l, q)
        if not m.any(): continue
        e = Element(i, l, m, q)
        if not e.base:
            e.under = {o.i for o, n in zip(out, masks) if not o.base and (m & n).sum() > 0.04 * min(m.sum(), n.sum())}
        out.append(e); masks.append(m)
    return out


def movers(scene, but=()):
    """The layers that are elements and not the base, without what they lie on. `but`: ids of layers nobody asks about;
    they are not drawn."""
    q = min(1.0, 240 / max(scene.w, scene.h)); out = []
    for i, l in enumerate(scene.layers):
        if l.spec["type"] in APART or id(l) in but: continue
        m = _mask(scene, l, q)
        if m.any() and not Element(i, l, m, q).base: out.append(l)
    return out


def order(els, size):
    """Who comes when: never before the elements it lies on, big ones first, neighbours not right after each other."""
    left, seq, far = {e.i: e for e in els}, [], 0.47 * max(size)
    while left:
        free = [e for e in left.values() if not e.under & left.keys()]
        free = [e for e in free if not e.last] or free
        near = (lambda e: max(0.0, 1 - math.dist(e.center, seq[-1].center) / far)) if seq else (lambda e: 0.0)
        e = max(free, key=lambda e: (e.area ** 0.5 - 0.35 * near(e), -e.i)); seq.append(left.pop(e.i))
    return seq


def missing(els, share, size):
    """The elements a collage can do without for a while: nothing that stays lies on them."""
    out = {e.i for e in els if e.last}
    for e in els:   # what lies on a missing one is missing too; `els` goes from the lowest up
        if e.under & out: out.add(e.i)
    want = max(1, round(len(els) * share))
    for e in reversed(els):
        if len(out) >= want: break
        if e.i not in out and e.area < 0.16 and not any(e.i in o.under for o in els if o.i not in out): out.add(e.i)
    return order([e for e in els if e.i in out], size)


# ---------- time ----------

class Beats:
    """The beats around a slide in its own time; without a song an even half second from the slide's start."""
    def __init__(self, clock, start):
        ts, _, self.period = clock._grid() if clock else ([], None, 0.5)
        self.ts = [t + clock.offset for t in ts] if ts else []
        if not self.ts: self.ts, self.period = [start], 0.5

    def at(self, k):
        """Time of beat k, a fraction too; the grid goes on before and after the song's own beats."""
        ts, i = self.ts, math.floor(k)
        if i < 0: return ts[0] + k * self.period
        if i >= len(ts) - 1: return ts[-1] + (k - len(ts) + 1) * self.period
        return ts[i] + (k - i) * (ts[i + 1] - ts[i])

    def number(self, t):
        """Which beat t is, as a fraction: the opposite of `at`."""
        ts = self.ts
        if t < ts[0]: return (t - ts[0]) / self.period
        if t >= ts[-1]: return len(ts) - 1 + (t - ts[-1]) / self.period
        i = bisect.bisect_right(ts, t) - 1
        return i + (t - ts[i]) / (ts[i + 1] - ts[i])

    def after(self, t): return math.ceil(self.number(t) - 1e-3)
    def before(self, t): return math.floor(self.number(t) + 1e-3)


STEPS = {"beat": 1.0, "half": 0.5, "quarter": 0.25}
PACE = P("auto", doc="when the pieces land; auto = on the beats first, then twice and four times as fast", choices=["auto", *STEPS])


def landings(n, beats, first, last, pace):
    """n times on the beats from `first`; when they would not be over by `last`, everything goes faster."""
    if not n: return []
    k, ks = float(beats.after(first)), []
    for i in range(n): ks.append(k); k += STEPS[pace] if pace in STEPS else 1.0 if i < 3 else 0.5 if i < 11 else 0.25
    k0 = ks[0]
    for _ in range(3):   # still on the grid: twice as fast
        if beats.at(ks[-1]) <= last: break
        ks = [k0 + (v - k0) / 2 for v in ks]
    ts = [beats.at(v) for v in ks]
    if ts[-1] > last > first:   # no room for the beat at all
        ts = [first + (last - first) * i / max(n - 1, 1) for i in range(n)]
    return ts


# ---------- the motions: (Collage, params, at) ----------

def _falls(c, seq, times):
    for e, t in zip(seq, times):
        r = rng(c.seed, e.layer.spec.get("name") or e.i, "fall")
        k = {"side": r.uniform(-0.083, 0.083) * c.w, "up": e.box[3] * 1.05 + 0.24 * c.h, "swing": r.uniform(-24, 24)}
        e.carry.append(lambda now, t0=t - LANDS * FALL, k=k: fall(now - t0, k)); e.layer.events.append(Moment(t, {"in"}))
        e.layer.during("moves", t - LANDS * FALL, t, lambda p: p)      # faster and faster


def _throw(c, e):
    """(numbers of `thrown`, how much later it goes): away from the middle, the outer ones a little later."""
    r = rng(c.seed, e.layer.spec.get("name") or e.i, "burst"); x, y = e.center[0] - c.w / 2, e.center[1] - c.h / 2
    d = math.hypot(x, y); a = math.atan2(y, x) + r.uniform(-0.25, 0.25) if d > 0.03 * c.w else r.uniform(-math.pi, math.pi)
    far = 0.62 * math.hypot(c.w, c.h) + 0.95 * math.hypot(e.box[2] - e.box[0], e.box[3] - e.box[1]) + r.uniform(0, 0.2) * c.w
    return ({"dx": math.cos(a) * far, "dy": math.sin(a) * far, "spin": r.uniform(-200, 200), "grow": r.uniform(0.1, 0.8)},
            0.1 * min(2 * d / math.hypot(c.w, c.h), 1.0))


@motion(IN, "one_by_one", {"pace": PACE})
def _one_by_one(c, k, at):
    """The elements fall in one after another until the collage is whole"""
    seq = order(c.els, c.size)
    _falls(c, seq, landings(len(seq), c.beats, c.start + LANDS * FALL, c.start + 0.75 * c.length, k("pace")))


@motion(IN, "jump_and_fill", {"missing": P(0.35, 0.05, 0.9, "how much of the collage comes later, 0..1"), "pace": P("half", doc=PACE.doc, choices=PACE.choices)})
def _jump_and_fill(c, k, at):
    """The whole collage jumps in with gaps, then the missing elements fall into them"""
    c.jumps = True; seq = missing(c.els, k("missing"), c.size)
    _falls(c, seq, landings(len(seq), c.beats, c.start + JUMP + 0.5 * FALL, c.start + 0.8 * c.length, k("pace")))


@motion(IN, "fly_together", {"time": P(1.3, 0.3, 5, "how long the way takes", "s")})
def _fly_together(c, k, at):
    """All elements fly in from outside at once and meet in the collage"""
    d = min(k("time"), 0.8 * c.length); land = c.beats.at(c.beats.after(c.start + d))
    if land > c.start + 0.8 * c.length: land = c.start + d
    for e in c.els:
        m, lag = _throw(c, e)
        e.carry.append(lambda t, m=m, end=land + lag: thrown((end - t) / d, m)); e.layer.events.append(Moment(land + lag, {"in"}))
        e.layer.during("moves", land + lag - d, land + lag, lambda p: math.exp(1.2 * (p - 1)))


@motion(MIDDLE, "burst_and_back", {"away": P(1.6, 0.4, 20, "from the burst until the collage is whole again", "s"), "time": P(1.5, 0.3, 5, "how long the pieces fly out", "s")})
def _burst_and_back(c, k, at):
    """The collage bursts, the pieces leave the frame and come back"""
    a = c.beats.at(round(c.beats.number(c.start + 0.5 * c.length if at is None else at))) if at is None else at
    away, d = k("away"), k("time")
    for e in c.els:
        m, lag = _throw(c, e)
        def fly(t, m=m, a=a + lag, b=a + away + lag):
            return thrown(min((t - a) / d, (b - t) / (0.87 * d)), m) if a < t < b else {}
        e.carry.append(fly); e.layer.events += [Moment(a + lag, {"out"}, True), Moment(a + away + lag, {"in"})]
        e.layer.during("moves", a + lag, a + lag + min(d, away / 2), lambda p: math.exp(-1.2 * p), gone=True)
        e.layer.during("moves", a + away + lag - min(0.87 * d, away / 2), a + away + lag, lambda p: math.exp(1.2 * (p - 1)))


@motion(OUT, "burst", {"time": P(1.5, 0.3, 5, "how long the pieces fly", "s")})
def _burst(c, k, at):
    """Everything flies apart and leaves the bare base"""
    d = k("time")
    if at is None:   # on the last beat that leaves time to see it
        a = c.end - min(0.75 * d, 0.5 * c.length); b = c.beats.at(c.beats.before(a)); at = b if b > c.start + 0.3 * c.length else a
    for e in c.els:
        m, lag = _throw(c, e)
        e.carry.append(lambda t, m=m, a=at + lag: thrown((t - a) / d, m)); e.layer.events.append(Moment(at + lag, {"out"}, True))
        e.layer.during("moves", at + lag, at + lag + d, lambda p: math.exp(-1.2 * p), gone=True)


# ---------- a slide with a motion ----------

class Collage:
    """Reads the scene inside a slide and gives its layers their moves (Layer.carry). `start`: the slide's own time when it
    comes on screen."""
    def __init__(self, spec, scene, start, seed, warn):
        self.w, self.h = self.size = scene.w, scene.h
        self.start, self.end = start, scene.duration; self.length = max(self.end - start, 0.1)
        self.seed, self.jumps, self.beats = seed, False, Beats(scene.clock, start)
        asked = [(w, spec[key]) for key, w in (("in", IN), ("middle", MIDDLE), ("out", OUT)) if isinstance(spec.get(key), dict) and spec[key].get("preset")]
        for w, o in asked:
            if o["preset"] not in w: warn(f"Unknown collage motion: {o['preset']}")
        asked = [(w, o) for w, o in asked if o["preset"] in w]
        self.els = [e for e in read(scene) if not e.base] if asked else []
        if asked and not self.els: warn("Collage motion: there are no elements in this slide, only a base")
        for w, o in asked:
            name = o["preset"]; at = o.get("at")
            if self.els or name == "jump_and_fill":
                w[name](self, lambda key, n=name, o=o: _param(n, o.get("params"), key), None if at is None else start + float(at))
        for e in self.els:
            if e.carry: e.layer.carry = lambda t, e=e: self.move(e, t)

    def move(self, e, t):
        """(matrix or None, opacity, height above the table)"""
        for f in e.carry:
            st = f(t)
            if st: return transform(st, e.center, e.center), st.get("opacity", 1.0), st.get("h", 0.0)
        return None, 1.0, 0.0

    def sheet(self, t, center):
        """The whole slide, t seconds after it came on screen."""
        st = jump(t, self.h) if self.jumps else {}
        return (transform(st, center, center), st.get("opacity", 1.0), 0.0) if st else (None, 1.0, 0.0)


def lead(spec):
    """For how long the slide before is still seen under this one while its sheet jumps in."""
    o = (spec.get("collage") or {}).get("in") if isinstance(spec.get("collage"), dict) else None
    return JUMP_UP if isinstance(o, dict) and o.get("preset") == "jump_and_fill" else 0.0
