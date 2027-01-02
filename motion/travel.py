"""Travel: a behaviour of a slide. Somebody goes on and on and the world passes by, as if the camera went with them: a city, a beach, a desert, space.

    travel:
      speed: 300                # px a second of what is right beside the people (distance 1); they stay where they are, their feet should not slide
      direction: right          # where the people go: right | left | up | down. The world passes the other way
      pace:                     # when they go and when they stand, seconds of the slide. Without it they go all the time
      - {at: 6, go: 0}          # from here on they stand (0), everything stops together
      - {at: 9.5, go: 1.5}      # and go again, half as fast again
      soft: 0.6                 # so many seconds it takes to come to the new pace
      life: 1                   # how lively things are by themselves: wheels, trees, a bus. It goes on while the people stand
    layers:
    - {name: Sun, ...}                                          # says nothing: it stays where it is, like the people
    - {name: Lighthouse, ..., passes: {distance: 14}}           # 14 times as far as the people: it passes 14 times slower
    - {name: Palm, ..., passes: {distance: 1.2, vary: 0.4}}

`passes` of a layer:
    distance: 3        how far it is. 1 = beside the people, the ground they walk on; 2 = twice as far and half as fast; less than 1 = between them and the camera
    again: true        it comes again and again. false: it passes once. A number: after so many px of its row. `mirrored` or `joined`: its copies stand edge to edge
    drives: 0          px a second of its own, a bus, a cloud, a boat: more than 0 the way the people go, less than 0 towards them. It goes on while they stand
    vary: 0            0..1, how much it differs every time it comes again: smaller, a little further on

What has the same distance (and drives alike) is one row, like things along one street: they keep their places to each other and come again together, when
all of them are out of sight. Rows have different lengths, so the whole picture never repeats. To make a row richer put more things into it, also far
outside of the frame: they are the road ahead. At the start of the slide everything stands where the file says.
What is as wide as the frame (water, hills, a bridge) has no end: its copies stand edge to edge, every other one mirrored, so the ends always meet. `joined`
does not mirror, for a picture that is made to be repeated.
A thing made of several layers (a tower with a clock) gets the same `passes` on all of them and no `vary`, or is a small slide.

`life` is for what moves by itself all the time: effects like Spin and Sway, `move`, parts of a drawing, `drives`. Clips, words, what answers to a
moment or to the beat keep their time. `aside: over` on a layer: it takes no part in any of this.

The running strip (motion/slides.py) is one thing in an endless row of its own; here a whole world goes at one pace."""
import math
import numpy as np
from . import effects, events, keys
from .presets import P, SCHEMA
from .rand import rng

SCHEMA["travel"] = {
    "speed": P(300, 0, 3000, "px a second of what is right beside the people"),
    "direction": P("right", choices=["right", "left", "up", "down"], doc="where the people go, the world passes the other way"),
    "soft": P(0.6, 0, 5, "seconds it takes to come to another pace"),
    "life": P(1.0, 0, 4, "how lively things are by themselves")}
SCHEMA["passes"] = {
    "distance": P(1.0, 0.2, 100, "1 = beside the people, 2 = twice as far and half as fast"),
    "drives": P(0.0, -3000, 3000, "px a second of its own, more than 0 the way the people go"),
    "vary": P(0.0, 0, 1, "how much it differs each time it comes again")}
events.behaviour("travel", says=["moves", "starts", "stops"])
MARGIN = 120                 # px outside of the frame where a thing counts as seen: it sways, it has a shadow
OWN_TIME = ("video", "text", "lyrics", "bubble", "sound", "zone")      # `life` does not touch them


def _get(kind, o, key):
    d = SCHEMA[kind][key]; v = o.get(key, d.default)
    if d.choices: return v if v in d.choices else d.default
    return min(max(float(v), d.min), d.max) if isinstance(v, (int, float)) else d.default


def takes_part(layer): return isinstance(layer.get("passes"), dict) and not layer.get("aside")


# ---------- how lively things are by themselves ----------
def lively(layers, scene):
    """The layers with their own movement so many times faster (`life`)."""
    o = scene.get("travel"); k = _get("travel", o, "life") if isinstance(o, dict) else 1.0
    return layers if k == 1 else [_faster(l, k) for l in layers]


def _faster(l, k):
    if l.get("type") in OWN_TIME or l.get("aside") or l.get("type") == "slide" and not takes_part(l): return l
    l = dict(l); still = k < 0.01
    def track(ks):
        if still: return ks[:1]
        return [{**x, "t": x["t"] / k} if isinstance(x, dict) else [x[0] / k, *x[1:]] for x in ks]
    if l.get("effects"):
        out = []
        for e in l["effects"]:
            fx = effects.get(e.get("effect", "")) or {} if isinstance(e, dict) else {}; p = (fx.get("params") or {}).get("time")
            if not fx.get("moves") or not p or e.get("when", fx.get("when")) != "always": out.append(e)
            elif not still: out.append({**e, "time": min(max(float(e.get("time", p["default"])) / k, p["min"]), p["max"])})
        l["effects"] = out
    if isinstance(l.get("move"), dict): l["move"] = {n: v if n == "origin" or not isinstance(v, list) else track(v) for n, v in l["move"].items()}
    if isinstance(l.get("animate"), list) and l.get("type") == "svg":
        l["animate"] = [{**a, **({"keys": track(a["keys"])} if a.get("keys") else {}), **{n: a[n] / k for n in ("loop", "delay", "stagger") if not still and isinstance(a.get(n), (int, float)) and not isinstance(a[n], bool)}} for a in l["animate"] if isinstance(a, dict)]
    if l.get("type") == "slide" and isinstance(l.get("layers"), list): l["layers"] = [_faster(x, k) for x in l["layers"]]
    return l


# ---------- how far they have gone ----------
class Pace:
    """What `pace` says: how fast they go at a time (1 = `speed`), and how many seconds of full speed they have behind them."""
    def __init__(self, steps, soft):
        said = sorted((float(s["at"]), float(s.get("go", 1))) for s in steps or [] if isinstance(s, dict) and isinstance(s.get("at"), (int, float)) and isinstance(s.get("go", 1), (int, float)))
        first = [v for a, v in said if a <= 0]; v = first[-1] if first else 1.0
        self.soft = soft; self.parts = [(0.0, v, v, 0.0)]      # (from when, the pace before, the new one, how far they were)
        for a, go in said:
            if a > 0: self.parts.append((a, self.at(a), go, self.gone(a)))

    def _part(self, t): return next((p for p in reversed(self.parts) if p[0] <= t), self.parts[0])

    def at(self, t):
        a, v, w, _ = self._part(t); u = 1.0 if self.soft <= 0 else min(max((t - a) / self.soft, 0.0), 1.0)
        return v + (w - v) * u * u * (3 - 2 * u)

    def gone(self, t):
        a, v, w, s = self._part(t); d = t - a
        if d <= 0 or v == w: return s + v * d
        u = 1.0 if self.soft <= 0 else min(d / self.soft, 1.0)
        return s + v * d + (w - v) * (self.soft * (u ** 3 - u ** 4 / 2) + max(d - self.soft, 0.0))

    def spans(self, end):
        """[(from, to)] when they go at all."""
        out = []
        for i, (a, v, w, _) in enumerate(self.parts):
            b = self.parts[i + 1][0] if i + 1 < len(self.parts) else end
            to = b if w else min(a + self.soft, b) if v else a
            if to > a and a < end: out.append([a, min(to, end)])
        both = []
        for s in out:
            if both and s[0] <= both[-1][1] + 1e-6: both[-1][1] = s[1]
            else: both.append(s)
        return [tuple(s) for s in both]


# ---------- who is where ----------
class _Thing:
    """A layer that passes: where it lies in the file along the way (a..b), the line its copies stand on, how it goes."""
    def __init__(self, layer, axis, size):
        o = layer.spec["passes"]; g = lambda k: _get("passes", o, k); self.layer, self.axis = layer, axis
        self.distance, self.drives, self.vary, self.again = g("distance"), g("drives"), g("vary"), o.get("again", True)
        bs = [_box(u.sprite) for u in layer.units]; self.box = b = [min(x[0] for x in bs), min(x[1] for x in bs), max(x[2] for x in bs), max(x[3] for x in bs)]
        self.a, self.b = b[axis], b[axis + 2]; self.size = size[axis]; self.length, self.free = None, 0.0
        if self.again is True and self.b - self.a >= 0.98 * self.size: self.again = "mirrored"
        self.endless = self.again in ("mirrored", "joined")

    def ends(self):
        """What is endless has copies cut where its picture begins and ends, without the rim of its edge and the corners: found when it is drawn first."""
        if self.length is not None: return
        l, i = self.layer, self.axis; lo, hi = self.a, self.b
        for u in l.units[:1]:
            sp = u.sprite; sp.at(0.0, True); im, (w, h) = sp.pixels(); there = (np.asarray(im.getchannel("A")) > 200).mean(axis=i); full = np.flatnonzero(there >= 0.5 * np.median(there[there > 0])) if there.any() else ()
            if len(full): k = (w, h)[i] / im.size[i]; lo, hi = self.a + full[0] * k, self.a + (full[-1] + 1) * k      # a crumb that sticks out is not its end
        e = l.spec.get("edge"); rim = float(((e.get("params") or {}).get("rim") or 8) if isinstance(e, dict) else 8) + 16 if e else 10      # a small preview blurs its last pixels
        rim += sum(abs(float(x.get("side") or 0)) for x in l.spec.get("effects") or [] if isinstance(x, dict) and x.get("effect") == "sway" and not x.get("off"))
        rim = min(rim, (hi - lo) / 4); self.a, self.b = lo + rim, hi - rim; self.length = self.b - self.a


def _box(sp): w, h = getattr(sp, "size", None) or sp.img.size; x, y = sp.pos[0] - sp.pivot[0], sp.pos[1] - sp.pivot[1]; return x, y, x + w, y + h


class Travel:
    def __init__(self, scene):
        o = self.o = scene.spec["travel"]; g = lambda k: _get("travel", o, k); way = g("direction")
        self.axis, self.sign = (1 if way in ("up", "down") else 0), (1 if way in ("right", "down") else -1)
        self.speed, self.life, self.seed = g("speed"), g("life"), scene.spec.get("seed", 1); self.pace = Pace(o.get("pace") if isinstance(o.get("pace"), list) else [], g("soft"))
        self.things = {id(l): _Thing(l, self.axis, (scene.w, scene.h)) for l in scene.layers if takes_part(l.spec) and l.units}
        rows = {}
        for x in self.things.values():
            if x.again is True or isinstance(x.again, (int, float)) and not isinstance(x.again, bool): rows.setdefault((x.distance, x.drives, x.again), []).append(x)
        for k, row in rows.items(): self._row(k, row)
        for x in self.things.values() if self.speed > 0 else (): self._tell(x.layer, scene.duration)

    def _row(self, key, row):
        """How long a row is until its things come again: none is seen twice, and there is the usual room behind the last one."""
        a, b, n, W = min(x.a for x in row), max(x.b for x in row), len(row), row[0].size; wide = sum(x.b - x.a for x in row)
        if key[2] is True:
            gap = max((b - a - wide) / (n - 1), 0.0) if n > 1 else 0.0
            long = max(b - a + gap, b + MARGIN, W - a + MARGIN, W + max(x.b - x.a for x in row)) * (1 + 0.25 * rng(self.seed, "row", key[0], key[1]).random())
        else: long = max(float(key[2]), 4.0)
        for x in row: x.length, x.free = long, max(long - wide, 0.0) / n

    def _tell(self, l, end):
        top = max(abs(w) for _, _, w, _ in self.pace.parts) or 1.0
        for a, b in self.pace.spans(end):
            l.lasting.append(events.Span("moves", a, b, lambda p, a=a, b=b: abs(self.pace.at(a + (b - a) * p)) / top))
            from .lights import Moment
            l.events += [Moment(t, {k}) for t, k, there in ((a, "starts", a > 0), (b, "stops", b < end - 1e-3)) if there]

    def gone(self, thing, t): return self.sign * (thing.drives * self.life * t - self.speed * self.pace.gone(t) / thing.distance)

    def seen(self, layer, t):
        """[(matrix, None or (from, to) along the way)]: the copies of a layer that are in the frame at t; None when it does not pass."""
        x = self.things.get(id(layer))
        if x is None: return None
        if x.endless: x.ends()
        by, one = self.gone(x, t), x.length; lo, hi = (-MARGIN, x.size + MARGIN) if not x.endless else (0, x.size)
        if not one: return [(self._move(by), None)] if x.b + by > lo and x.a + by < hi else []
        first, last = math.floor((lo - x.b - by - x.free / 2) / one), math.ceil((hi - x.a - by + x.free / 2) / one); out = []
        for n in range(first, last + 1):
            at = by + n * one
            if x.endless:
                if x.b + at <= lo or x.a + at >= hi: continue
                m = self._move(x.a + x.b + at, -1) if x.again == "mirrored" and n % 2 else self._move(at); out.append((m, (x.a + at, x.b + at))); continue
            k = 1.0
            if x.vary and n:      # as it stands in the file the first time; a copy before it is further back, one after it further on, so nothing jumps in
                r = rng(layer.spec.get("seed", 1), layer.spec.get("name", ""), "again", n); k = 1 - 0.45 * x.vary * r.random(); at += math.copysign(r.random() * x.vary * 0.4 * x.free, n)
            if x.b + at > lo and x.a + at < hi: out.append((self._move(at) if k == 1 else self._small(x, at, k), None))
        return out

    def _move(self, by, k=1): return (k, 0, by, 0, 1, 0) if not self.axis else (1, 0, 0, 0, k, by)

    def _small(self, x, by, k):
        """Smaller, on the ground it stands on."""
        b = x.box; cx, cy = (b[0] + b[2]) / 2, b[3] if not self.axis else (b[1] + b[3]) / 2
        return (k, 0, cx * (1 - k) + (0 if self.axis else by), 0, k, cy * (1 - k) + (by if self.axis else 0))
