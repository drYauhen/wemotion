"""Moments, and the effects that are drawn from them around a figure (flash, sparks),
or push the figure itself for a moment and bring it back (bounce).

Behaviours, ways in and out, poses and the song make moments. An effect answers to them and knows nothing about what it
lies on but its outline. In the stack of a layer (motion/effects.py):

    effects:
      - {effect: flash, when: change, width: 90}
      - {effect: sparks, when: in}

`when`:
  change   whenever it comes, goes or changes its pose
  in       it is there: where a way in has brought it to its place, a collage dropped it, a relay or a carousel has its turn
  out      it goes
  pose     a new pose
  beat, at, always   as for every effect

Without a way in an effect on `in` or `change` lets the layer appear at its start. `in: {preset: appear}` has a time of its own.

An effect of this kind is a file of the library with `draw: <name>` instead of a shader. Its module gives
  span(o)                       (how long before, how long after a moment it is seen)
  at(o, hits, t)                its state from [(moment, seconds since)], or None. `soft_on` / `soft_off` in the state: it takes over how
                                the figure appears or goes where that is a plain cut
  under / over(canvas, look)    draws it below all figures of the layer / right on top of the figure
  figure(look)                  the picture of the figure under this effect
In place of under / over / figure a state may have `move`: the figure is moved by it (bounce.moved) and nothing is drawn.
WHOLE: beats and times count for the figure as a whole, not for the pose they fall on.
Everything that sets an effect up is in its one entry of the stack."""
import bisect, math
from . import bounce, effects, flash, sparks

DRAWN = {"flash": flash, "sparks": sparks, "bounce": bounce}
KINDS = {"change": {"in", "out", "pose"}, "in": {"in"}, "out": {"out"}, "pose": {"pose"}}
EARLY = 0.17     # s: a figure that melts begins to go before the next pose is there


class Moment:
    """leaving: it ends something; cut: the figure is simply there or gone, no way in or out moves it; handed: something
    takes its place at once; k < 1: hurried, there is little time. n: its number, for what goes to and fro; weight < 1: a weak beat."""
    __slots__ = ("time", "kinds", "leaving", "cut", "handed", "k", "n", "weight")
    def __init__(self, time, kinds, leaving=False, cut=False, handed=False, k=1.0, n=0, weight=1.0):
        self.time, self.kinds, self.leaving, self.cut, self.handed, self.k, self.n, self.weight = time, set(kinds), leaving, cut, handed, k, n, weight


class Stay:
    """One figure from its coming to its going: a unit of a layer, one pose of it, one turn in a relay. pic: its picture, None
    = the unit's own. on, off: where it appears and goes by a plain cut."""
    __slots__ = ("n", "pic", "extra", "on", "off", "moments")
    def __init__(self, n, pic=None, extra=None, on=None, off=None, moments=()):
        self.n, self.pic, self.extra, self.on, self.off, self.moments = n, pic, extra or {}, on, off, list(moments)

    def has(self, t): return (self.on is None or t >= self.on - 1e-6) and (self.off is None or t < self.off - 1e-6)


class Look:
    """What an effect needs to draw: the figure (sprite, its transform, the parent's matrix, opacity), the state, a number."""
    __slots__ = ("sprite", "st", "parent", "alpha", "state", "o", "n", "seed", "scale")
    def __init__(self, sprite, st, parent, alpha, state, o, n, seed, scale):
        self.sprite, self.st, self.parent, self.alpha, self.state, self.o, self.n, self.seed, self.scale = sprite, st, parent, alpha, state, o, n, seed, scale


class Glow:
    """One drawn effect of a layer, ready for use."""
    def __init__(self, entry, fx, clock, seed):
        self.spec = {**{k: fx[k] for k in effects.TIMING if k in fx}, **entry}
        self.how = DRAWN[fx["draw"]]; self.o = effects.options(fx, entry); self.clock, self.seed = clock, seed
        self.when = self.spec.get("when", "change"); self.lead, self.tail = self.how.span(self.o)

    def hears(self, m): return bool(m.kinds & KINDS.get(self.when, {self.when})) and effects.allowed(self.spec, m.time, self.clock)

    def _tick(self, x):
        if self.when == "at": return Moment(x, {"at"}, n=bisect.bisect_left(sorted(self.spec["at"]), x))
        i, _, strong = self.clock.beat(x + 1e-4)
        if self.spec.get("strong"): i = bisect.bisect_right(self.clock.strong_beats(), x + 1e-4 - self.clock.offset)
        return Moment(x, {"beat"}, n=i // max(1, int(self.spec.get("every", 1))), weight=1.0 if strong else 0.5)

    def at(self, stay, t):
        """The state of this effect on a stay at t, or None."""
        hits = [m for m in stay.moments if self.hears(m) and (self.when not in ("change", "pose") or not self.how.ONCE or not (m.leaving and m.handed))]
        for m in hits: m.n = stay.n
        if self.when in ("beat", "at"):
            whole = getattr(self.how, "WHOLE", False)
            hits += [self._tick(x) for x in effects.times(self.spec, t - self.tail, t + self.lead, self.clock)
                     if whole or (stay.on is None or x >= stay.on - 0.02) and (stay.off is None or x < stay.off)]
        elif self.when == "always": hits += [Moment(x, {"always"}) for x in self.how.steady(self.o, t)]
        hits = [(m, t - (m.time - (EARLY * m.k if m.leaving and m.handed and m.kinds == {"pose"} and not self.how.ONCE else 0.0))) for m in hits]
        return self.how.at(self.o, hits, t) if hits else None


def ready(stack, clock, seed, warn):
    """The drawn effects of a stack."""
    out = []
    for i, e in enumerate(stack):
        fx = effects.get(e.get("effect", ""))
        if not fx or not fx.get("draw"): continue
        if fx["draw"] not in DRAWN: warn(f"Effect {e['effect']}: nothing draws \"{fx['draw']}\""); continue
        out.append(Glow(e, fx, clock, f"{seed}:{i}"))
    return out


def seen(stay, glows, t):
    """(opacity of the figure, [(glow, state)] to draw, [state] that move the figure) of a stay at t."""
    got = [(g, s) for g in glows if (s := g.at(stay, t))]
    a = 1.0
    on = [s["soft_on"] for _, s in got if "soft_on" in s]; off = [s["soft_off"] for _, s in got if "soft_off" in s]
    if on: a *= min(on)
    elif stay.on is not None and t < stay.on - 1e-6: a = 0.0
    if off: a *= min(off)
    elif stay.off is not None and t >= stay.off - 1e-6: a = 0.0
    return a, [(g, s) for g, s in got if g.how.lit(s)], [s for _, s in got if "move" in s]


def hurried(gap): return min(1.0, max(gap / 0.65, 0.3))


def touches(way, ease, params, ctx):
    """The part of a way in after which the figure is in its place, seen and nearly at rest for the first time."""
    sts = [way(ease(i / 60), params, ctx) for i in range(61)]; far = max(math.hypot(s.get("x", 0.0), s.get("y", 0.0)) for s in sts)
    for i, s in enumerate(sts):
        if i and s.get("opacity", 1.0) >= 0.5 and min(abs(s.get("sx", 1.0)), abs(s.get("sy", 1.0))) >= 0.7 \
                and math.hypot(s.get("x", 0.0), s.get("y", 0.0)) <= max(0.06 * far, 2.0) and s.get("h", 0.0) < 0.08: return i / 60
    return 1.0


def poses(layer, t, glows, came, gone):
    """The stays of a figure with poses that matter at t: the one that stands there, those whose light is still seen, and the
    next one. came, gone: the Moments its coming and going make, or None."""
    lead, tail = max(g.lead for g in glows), max(g.tail for g in glows)
    clock, n = layer.pose_time, len(layer.pose_list()) or None; last = n if layer.pose_end in ("hold", "hide") else None
    first = came.time if came and came.cut else None; end = gone.time if gone and gone.cut else None
    now = t if first is None else max(t, first + 1e-6)
    if end is not None: now = min(now, end - 1e-3)
    i, on = clock.at(now); raw = []
    if last and i >= last:       # the last pose stays, or is the last one that was seen
        while i > last - 1: i, on = clock.at(on - 1e-3)
    def off(i, on): return None if last and i == last - 1 and layer.pose_end == "hold" else clock.after(on)
    raw.append((i, on, off(i, on))); nxt = raw[0][2]
    if nxt is not None and t > nxt - lead and not (last and i + 1 >= last): raw.append((i + 1, nxt, off(i + 1, nxt)))
    while i > 0 and len(raw) < 24 and t - on <= tail + 0.2:
        j, before = clock.at(on - 1e-3)
        if j >= i: break
        raw.append((j, before, on)); i, on = j, before
    out = []
    for i, on, off_ in raw:
        if first is not None and off_ is not None and off_ <= first or end is not None and on >= end: continue
        pic = layer.pose_picture(i, on)
        if pic is None: continue
        s = Stay(i, pic, on=on if i else None, off=off_); quiet = came and on < came.time or gone and not gone.cut and on > gone.time
        k = hurried(off_ - on) if off_ is not None else 1.0
        if i and not quiet: s.moments.append(Moment(on, {"pose"}, cut=True, k=k))
        if came and on - 1e-6 <= came.time and (off_ is None or came.time < off_):
            came.k = k; s.moments.append(came); s.on = came.time if came.cut else s.on
        if gone and on < gone.time and (off_ is None or gone.time <= off_):
            s.moments.append(gone)
            if gone.cut: s.off = gone.time
        if off_ is not None and s.off == off_ and not (gone and gone.cut and gone.time == off_) and not (came and off_ <= came.time or gone and off_ > gone.time):
            over = last and i == last - 1
            s.moments.append(Moment(off_, {"out"} if over else {"pose"}, True, True, not over, k))
        out.append(s)
    return sorted(out, key=lambda s: s.n)
