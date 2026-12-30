"""Relay: a behaviour of a slide. What lies in it appears one after another, each in its own place, and goes again.

    relay:
      direction: right          # right | left | down | up | layers (the order of the layers, from the lowest)
      every: beat               # half | beat | two | bar: when the next one comes; without a song a beat is half a second
      stay: 1.1                 # how many of these steps each one stays
      end: again                # again | together (all at once, then again) | stay (all at once, and they stay)

How each one looks when it comes and goes is a matter of effects: `inside_effects: [{effect: flash, trail: 2.4}]` of the slide gives
one to all of them, `effects` of a layer to that layer.

Every layer takes part, but not the base (what fills the frame), lyrics and flights. A layer can say `in_relay: still`: it is just
there. A layer with poses, of a picture or of a video, takes part as many times as it has poses, so nothing has to be laid out
by hand: the poses of a picture are spread evenly over the frame (`in_relay: spread`), those of a video stand where the figure
was in the clip (`in_relay: place`). Either can be asked of both. In and out of the layers are not used, the relay brings them."""
import math
from . import collage, events, lights
from .presets import P, SCHEMA

SCHEMA["relay"] = {
    "direction": P("right", choices=["right", "left", "down", "up", "layers"]),
    "every": P("beat", choices=["half", "beat", "two", "bar"]),
    "stay": P(1.1, 0.2, 8, "how many steps each one stays"),
    "end": P("again", doc="after the last one", choices=["again", "together", "stay"])}
events.behaviour("relay", says=["in", "out", "pose"])
STEP = {"half": 0.25, "beat": 0.5, "two": 1.0, "bar": 2.0}
SPREAD_FIT = 1.15              # a figure takes at most so much of its share of the frame


def _get(o, key):
    d = SCHEMA["relay"][key]; v = o.get(key, d.default)
    if d.choices: return v if v in d.choices else d.default
    return min(max(float(v), d.min), d.max) if isinstance(v, (int, float)) else d.default


def strip(layers, scene):
    """The layers without the ways of their own that a relay replaces."""
    if not isinstance(scene.get("relay"), dict): return layers
    return [l if l.get("type") in collage.APART or l.get("in_relay") == "still" else {k: v for k, v in l.items() if k not in ("in", "out")}
            for l in layers]


def moments(clock, start, end, every):
    """The times from `start` to `end` when somebody comes."""
    cues = clock.pose_cues(every, "keep", 0.0) if clock else None; out = []; t = start - 0.03
    while len(out) < 4000:
        t = start + len(out) * STEP[every] if cues is None else cues.after(t - clock.offset, 1 / STEP[every]) + clock.offset
        if t >= end - 0.05: return out
        out.append(t)
    return out


class Spot:
    """One place of the relay: a layer, or one pose of it, moved by (dx, dy) and scaled by k."""
    def __init__(self, layer, center, pose=None, dx=0.0, dy=0.0, k=1.0):
        self.layer, self.center, self.pose, self.dx, self.dy, self.k = layer, center, pose, dx, dy, k
        self.turns = []        # [(from, to or None, number of the turn)]


def _spots(e, layer, scene):
    poses = layer.pose_list(); how = layer.spec.get("in_relay")
    if not poses: return [Spot(layer, e.center)]
    if how not in ("spread", "place"): how = "place" if layer.spec["type"] == "video" else "spread"
    x, y = layer.spec.get("position", (scene.w / 2, scene.h / 2)); n, out = len(poses), []
    if how == "place":
        for i in range(n):
            (cx, cy), move = layer.pose_place(i)
            out.append(Spot(layer, (x + cx, y + cy), i, *move))
        return out
    down = _get(scene.spec["relay"], "direction") in ("down", "up"); room = (scene.h if down else scene.w) / n
    size = layer.pose_size(down); k = min(1.0, SPREAD_FIT * room / max(size, 1.0))
    for i in range(n):
        d = (i + 0.5) * room - (scene.h if down else scene.w) / 2
        off = layer.pose_middle(i); dx, dy = (0.0, d) if down else (d, 0.0)
        out.append(Spot(layer, (x + dx, y + dy), i, dx - off[0] * k, dy - off[1] * k, k))
    return out


class Relay:
    def __init__(self, o, scene):
        self.o = o; g = lambda k: _get(o, k); way, every = g("direction"), g("every")
        self.spots = [s for e in collage.read(scene) if not e.base and e.layer.spec.get("in_relay") != "still"
                      for s in _spots(e, e.layer, scene)]
        if way != "layers":
            axis, sign = (1 if way in ("down", "up") else 0), (-1 if way in ("left", "up") else 1)
            self.spots.sort(key=lambda s: sign * s.center[axis])
        self.layers = {id(s.layer) for s in self.spots}
        if self.spots: self._turns(moments(scene.clock, 0.0, scene.duration, every), g("stay"), g("end"), 2 if every == "half" else 1, STEP[every])

    def _turns(self, ts, stay, end, rest, usual):
        """Who is there from when to when: one round after another, with a rest between them."""
        n, i, turn = len(self.spots), 0, 0
        def at(k):      # step k, a fraction too, also behind the last one
            if k <= len(ts) - 1: a = int(k); return ts[a] + (k - a) * ((ts[a + 1] - ts[a]) if a + 1 < len(ts) else 0)
            step = ts[-1] - ts[-2] if len(ts) > 1 else usual
            return ts[-1] + (k - len(ts) + 1) * step
        while i < len(ts):
            for s in self.spots:
                if i >= len(ts): return
                s.turns.append((ts[i], at(i + stay), turn)); turn += 1; i += 1
            if n == 1: continue
            i += rest
            if end == "again" or i >= len(ts): continue
            for j, s in enumerate(self.spots): s.turns.append((ts[i], None if end == "stay" else at(i + 2 * rest), turn + j))
            turn += n
            if end == "stay": return
            i += 3 * rest

    def _moments(self, spot, a, b):
        pose = {"pose"} if spot.pose is not None else set(); k = lights.hurried((b if b is not None else a + 1) - a)
        return [lights.Moment(a, {"in"} | pose, cut=True, k=k)] + ([] if b is None else [lights.Moment(b, {"out"} | pose, True, True, True, k)])

    def moments(self, layer): return [m for s in self.spots if s.layer is layer for a, b, _ in s.turns for m in self._moments(s, a, b)]

    def _stay(self, s, n, a=None, b=None, moments=()):
        out = lights.Stay(n, None if s.pose is None else s.layer.pose_picture(s.pose), {"x": s.dx, "y": s.dy, "sx": s.k, "sy": s.k}, a, b, moments, s.pose); out.begin = s.layer.start if a is None else a; return out

    def seen(self, layer, t):
        """The turns of a layer whose figure or light is seen at t, the older ones first."""
        lead, tail = max([g.lead for g in layer.glows] or [0.0]), max([g.tail for g in layer.glows] or [0.0]); out = []
        for s in self.spots:
            if s.layer is not layer: continue
            out += [self._stay(s, n, a, b, self._moments(s, a, b)) for a, b, n in s.turns if t >= a - lead - 1e-6 and (b is None or t < b + tail)]
        return sorted(out, key=lambda s: s.n)

    def all(self, layer):
        """Every pose of a layer in its place, for the view at rest; None when it has no poses."""
        return [self._stay(s, k) for k, s in enumerate(self.spots) if s.layer is layer and s.pose is not None] or None
