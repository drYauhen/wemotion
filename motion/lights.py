"""Moments, and the effects that are drawn from them around a figure (flash, sparks),
or move the figure in its place (bounce, sway, spin, flicker).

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
  line     a line of the song begins: its first word is there (lyrics)
  line_out a line goes, all its words at once (lyrics)
  land     it is on the ground again after a jump of a Bounce that the layer has, too
  starts, stops, grown   the edges of what lasts: it starts to move, it stops, it has reached its full size
  moves, grows, shrinks  as long as that lasts, as strong as it goes on (the speed of a move)
All names are declared in motion/events.py or by the behaviour they belong to; an effect needs no word about any of them.
  beat, at, always   as for every effect

On lyrics every word is a figure of its own: `in` is the word that is sung, `out` the word that goes. `roles: [hero, name]` keeps an
effect to words of these roles, `sections` asks for the section of the word's line.

In a behaviour with roles (a carousel: front, side) `roles: [side]` keeps an effect to the layers that are this at the time; what is seen
all the time fades over as a layer turns from one into the other.

Without a way in an effect on `in` or `change` lets the layer appear at its start. `in: {preset: appear}` has a time of its own.

An effect of this kind is a file of the library with `draw: <name>` instead of a shader. Its module gives
  span(o)                       (how long before, how long after a moment it is seen)
  at(o, hits, t)                its state from [(moment, seconds since)], or None. `soft_on` / `soft_off` in the state: it takes over how
                                the figure appears or goes where that is a plain cut
  under / over(canvas, look)    draws it below all figures of the layer / right on top of the figure
  figure(look)                  the picture of the figure under this effect
  steady(o, t)                  the times of its moments when it goes on all the time (`always`, `moves`); such a Moment is of the kind
                                "always" and its weight says how strong it is now. takes(o), if there is one: how long one of them
                                lasts, none begins that could not end in time
In place of under / over / figure a state may have `move`: the figure is moved by it (bounce.moved) and nothing is drawn.
A state with `melt` 0..1 mixes the figure with the one before it (motion/crossfade.py); with `since` too, with itself as it was before that time.
WHOLE: beats and times count for the figure as a whole, not for the pose they fall on.
SOFT: it lasts, and where its sections or its own start and end cut it, it dies away instead of breaking off.
A Moment of the kind "always" has `begin` and `until` (None: no end is known), from when to when the effect goes on, and `n`, the place of the figure in its row.
With `part` an entry moves a part of a drawing instead of the figure (motion/svg.py), any effect with `moves: true` can do it.
Everything that sets an effect up is in its one entry of the stack."""
import bisect, math
from . import bounce, crossfade, effects, events, flash, flicker, sparks, spin, sway

DRAWN = {"crossfade": crossfade, "flash": flash, "sparks": sparks, "bounce": bounce, "sway": sway, "spin": spin, "flicker": flicker}
EARLY = 0.17     # s: a figure that melts begins to go before the next pose is there


class Moment:
    """leaving: it ends something; cut: the figure is simply there or gone, no way in or out moves it; handed: something
    takes its place at once; k < 1: hurried, there is little time. n: its number, for what goes to and fro; weight < 1: a weak beat.
    begin: when the way in that leads to it began, None = not known; until: when what goes on all the time is over."""
    __slots__ = ("time", "kinds", "leaving", "cut", "handed", "k", "n", "weight", "begin", "until")
    def __init__(self, time, kinds, leaving=False, cut=False, handed=False, k=1.0, n=0, weight=1.0, begin=None, until=None):
        self.begin, self.until = begin, until; self.time, self.kinds, self.leaving, self.cut, self.handed, self.k, self.n, self.weight = time, set(kinds), leaving, cut, handed, k, n, weight


class Stay:
    """One figure from its coming to its going: a unit of a layer, one pose of it, one turn in a relay. pic: its picture, None
    = the unit's own. on, off: where it appears and goes by a plain cut. there: (from, to), when it can be seen although nothing is cut;
    word: the unit of a sung word (role, section, bob). spans: what lasts (events.Span); cast: {role: fn(t) -> 0..1} or None. pose: the number in the list of the layer's poses, None = it has none. begin: when its layer does; order: its place among the units or parts."""
    __slots__ = ("n", "pic", "extra", "on", "off", "moments", "there", "word", "pose", "spans", "cast", "begin", "order")
    def __init__(self, n, pic=None, extra=None, on=None, off=None, moments=(), pose=None):
        self.pose, self.spans, self.cast, self.begin, self.order = pose, [], None, 0.0, 0
        self.n, self.pic, self.extra, self.on, self.off, self.moments = n, pic, extra or {}, on, off, list(moments); self.there, self.word = (None, None), None

    def has(self, t): return (self.on is None or t >= self.on - 1e-6) and (self.off is None or t < self.off - 1e-6)


class Look:
    """What an effect needs to draw: the figure (sprite, its transform, the parent's matrix, opacity), the state, a number."""
    __slots__ = ("sprite", "st", "parent", "alpha", "state", "o", "n", "seed", "scale", "then", "spot", "placed")
    def __init__(self, sprite, st, parent, alpha, state, o, n, seed, scale, then=None, spot=None, placed=None):
        self.spot = spot         # a named point (motion/points.py) in the pixels of the picture, None = it has no such point
        self.placed = placed     # like `then`, with everything that pushes the figure at that time
        self.then = then     # (its transform, its parent's matrix) at another time, None = as it is now
        self.sprite, self.st, self.parent, self.alpha, self.state, self.o, self.n, self.seed, self.scale = sprite, st, parent, alpha, state, o, n, seed, scale


class Glow:
    """One drawn effect of a layer, ready for use."""
    def __init__(self, entry, fx, clock, seed, implied=False):
        self.implied = implied      # the bobbing that words have by themselves
        self.spec = {**{k: fx[k] for k in effects.TIMING if k in fx}, **entry}
        self.how = DRAWN[fx["draw"]]; self.o = effects.options(fx, entry); self.clock, self.seed = clock, seed
        self.when = self.spec.get("when", "change"); self.lead, self.tail = self.how.span(self.o)
        self.jumps = []             # `when: land`: the bounces that make the layer jump
        self.anywhere = {k: v for k, v in self.spec.items() if k != "sections"}

    def takes(self, word):
        """Whether the effect is for this word at all."""
        if self.implied: return word.bob
        if self.spec.get("roles") and word.role not in self.spec["roles"]: return False
        return not self.spec.get("sections") or bool(set(word.section) & set(self.spec["sections"]))

    def hears(self, m, spec): return bool(m.kinds & events.kinds(self.when)) and effects.allowed(spec, m.time, self.clock)

    def _steady(self, stay, t):
        """The moments of an effect that goes on all the time, or as long as something lasts."""
        takes = getattr(self.how, "takes", None); need = takes(self.o) if takes else 0.0; out = []
        def add(x, force, begin, until, soft=1.0):
            share = effects.share(self.spec, stay.cast, x); w = (1.0 if share >= 0.5 else 0.0) if takes else force * share * effects.fade(self.spec, x) * soft
            if w > 0.004: out.append(Moment(x, {"always"}, weight=w, begin=begin, until=until, n=stay.order))
        if self.when == "always":
            begin, until = self._window(stay, t); spec = self.spec if stay.word is None else self.anywhere
            for x in self.how.steady(self.o, t):
                if (stay.there[0] is None or x >= stay.there[0]) and (stay.there[1] is None or x < stay.there[1]) and effects.allowed(spec, x, self.clock): add(x, 1.0, begin, until, self._soft(stay, x, begin, until))
            return out
        for s in stay.spans if effects.allowed(self.spec, t, self.clock) else ():
            if s.name != self.when: continue
            for x in (s.start + v for v in self.how.steady(self.o, t - s.start)):
                if (now := s.at(x)) and (stay.on is None or x >= stay.on) and (stay.off is None or x < stay.off) and (x <= s.start + 1e-6 or x + need <= s.end): add(x, now[0], s.start, s.end)
        return out

    def _window(self, stay, x):
        """From when to when an effect that lasts goes on around x: as long as its layer, its own `start` and `end` and its section say. until: None = no end is known."""
        spec = self.spec if stay.word is None else self.anywhere; begin, until = max(stay.begin, spec.get("start", stay.begin)), spec.get("end")
        if spec.get("sections") and self.clock and (sec := self.clock.section(x)):
            a, b = sec["start_s"] + self.clock.offset, sec["end_s"] + self.clock.offset
            if not effects.allowed(spec, a - 0.01, self.clock): begin = max(begin, a)
            if not effects.allowed(spec, b + 0.01, self.clock): until = b if until is None else min(until, b)
        return begin, until

    def _soft(self, stay, x, begin, until, over=0.4):
        """What is SOFT does not begin or end at once where something else than its layer cuts it."""
        if not getattr(self.how, "SOFT", False): return 1.0
        near = min(x - begin if begin > stay.begin + 1e-6 else over, until - x if until is not None else over)
        return effects._ease(min(max(near / over, 0.0), 1.0))

    def _tick(self, x):
        if self.when == "at": return Moment(x, {"at"}, n=bisect.bisect_left(sorted(self.spec["at"]), x))
        if "_times" in self.spec: return Moment(x, {"beat"}, n=int(x * 2))
        i, _, strong = self.clock.beat(x + 1e-4)
        if self.spec.get("strong"): i = bisect.bisect_right(self.clock.strong_beats(), x + 1e-4 - self.clock.offset)
        return Moment(x, {"beat"}, n=i // max(1, int(self.spec.get("every", 1))), weight=1.0 if strong else 0.5)

    def hits(self, stay, t, back, ahead=0.0):
        """The Moments on a stay that this effect answers to; its beats and times only between t - back and t + ahead."""
        if stay.word is not None and not self.takes(stay.word): return []
        spec = self.spec if stay.word is None else self.anywhere; a, b = (x if x is not None else y for x, y in zip((stay.on, stay.off), stay.there))
        hits = [m for m in stay.moments if self.hears(m, spec) and (self.when not in ("change", "pose") or not self.how.ONCE or not (m.leaving and m.handed))]
        for m in hits: m.n = stay.n
        whole = getattr(self.how, "WHOLE", False)
        if self.when == "land":
            for j in self.jumps:
                for x, w in bounce.landings(j.o, j.hits(stay, t, back + 2 * j.o["time"], ahead)):
                    if (whole or (a is None or x > a + 1e-3) and (b is None or x <= b + 1e-3)) and effects.allowed(spec, x, self.clock): hits.append(Moment(x, {"land"}, n=stay.n, weight=w))
        if self.when in ("beat", "at"):
            hits += [self._tick(x) for x in effects.times(spec, t - back, t + ahead, self.clock)
                     if whole or (a is None or x >= a - 0.02) and (b is None or x < b)]
        if self.when == "always" or events.lasts(self.when): return hits + self._steady(stay, t)
        return [m for m in hits if effects.share(self.spec, stay.cast, m.time) >= 0.5]

    def at(self, stay, t):
        """The state of this effect on a stay at t, or None."""
        hits = [(m, t - (m.time - (getattr(self.how, "EARLY", EARLY) * m.k if m.leaving and m.handed and m.kinds == {"pose"} and not self.how.ONCE else 0.0))) for m in self.hits(stay, t, self.tail, self.lead)]
        s = self.how.at(self.o, hits, t) if hits else None
        if s and "move" in s and stay.word is not None and self.when == "beat": s["grows_in"] = True      # a word that still arrives is not kicked in full
        return s


def ready(stack, clock, seed, warn, implied=None):
    """The drawn effects of a stack. implied: one more that is there without being in the file."""
    out = [Glow(implied, effects.get(implied["effect"]), clock, seed, True)] if implied else []
    for i, e in enumerate(stack):
        fx = effects.get(e.get("effect", ""))
        if not fx or not fx.get("draw"): continue
        if fx["draw"] not in DRAWN: warn(f"Effect {e['effect']}: nothing draws \"{fx['draw']}\""); continue
        out.append(Glow(e, fx, clock, f"{seed}:{i}"))
    for g in out:
        if g.when == "land": g.jumps = [j for j in out if jumps(j) and j.when != "land"]
    return out


def jumps(g): return g.how is bounce and g.o["height"] > 0


def landed(glows, stay, a, b):
    """The times in (a, b] when the figure of a stay lands."""
    return [x for g in glows if jumps(g) and g.when != "land" for x, _ in bounce.landings(g.o, g.hits(stay, b, b - a + 2 * g.o["time"])) if a < x <= b]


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


def melting(stay, glows, t):
    """(how much of what is new there is 0..1, since when) of a stay at t, or None: nothing melts. since: None = the stay before it is the old one."""
    return min(((s["melt"], s.get("since")) for g in glows if g.how is crossfade and (s := g.at(stay, t)) and "melt" in s), key=lambda m: m[0], default=None)


def hurried(gap): return min(1.0, max(gap / 0.65, 0.3))


def _or(other):
    """Looking ahead at a way that is written wrongly breaks nothing: it is told when that way is drawn, with its second (motion/trouble.py)."""
    def wrap(f):
        def g(*a, **k):
            try: return f(*a, **k)
            except Exception: return other
        g.__doc__ = f.__doc__; return g
    return wrap


@_or(())
def travel(way, ease, params, ctx, out=False):
    """What lasts in a way in or out: [(name, from, to, force)] in parts of its time. Moves: until it is nearly in its place."""
    n = 60; sts = [way(1 - ease(i / n) if out else ease(i / n), params, ctx) for i in range(n + 1)]
    if out: sts.reverse()       # looked at from far to near, as a way in
    at = [(s.get("x", 0.0), s.get("y", 0.0)) for s in sts]; size = [(s.get("sx", 1.0), s.get("sy", 1.0)) for s in sts]; found = []
    def last(far):
        return next((i for i in range(n, 0, -1) if far(i - 1)), 0)
    dist = [math.hypot(*p) for p in at]; far = max(dist)
    if far > 8 and (i := last(lambda i: dist[i] > 0.06 * far)): found.append(("moves", i, [math.dist(a, b) for a, b in zip(at, at[1:])]))
    k = 1 if min(size[0]) < 0.9 else -1 if max(size[0]) > 1.1 else 0
    if k:
        first = min(size[0]) if k > 0 else max(size[0]); near = lambda i: abs((min if k > 0 else max)(size[i]) - 1)
        i = next((i for i in range(n + 1) if near(i) <= 0.06 * abs(first - 1)), n)
        if i: found.append(("grows" if (k > 0) != out else "shrinks", i, [math.dist(a, b) for a, b in zip(size, size[1:])]))
    res = []
    for name, i, speed in found:
        speed = speed[:i]; top = max(speed) or 1.0; speed = [v / top for v in speed]
        j = next((j for j, v in enumerate(speed) if v > 0.01), 0); speed = speed[j:]      # it may wait before it begins
        if out: speed.reverse()
        res.append((name, (n - i) / n if out else j / n, (n - j) / n if out else i / n, lambda p, v=speed: v[min(int(p * len(v)), len(v) - 1)]))
    return res


@_or(1.0)
def touches(way, ease, params, ctx):
    """The part of a way in after which the figure is in its place, seen and nearly at rest for the first time."""
    sts = [way(ease(i / 60), params, ctx) for i in range(61)]; far = max(math.hypot(s.get("x", 0.0), s.get("y", 0.0)) for s in sts)
    for i, s in enumerate(sts):
        if i and s.get("opacity", 1.0) >= 0.5 and min(abs(s.get("sx", 1.0)), abs(s.get("sy", 1.0))) >= 0.7 \
                and math.hypot(s.get("x", 0.0), s.get("y", 0.0)) <= max(0.06 * far, 2.0) and s.get("h", 0.0) < 0.08: return i / 60
    return 1.0


def poses(layer, t, glows, came, gone, back=0.0):
    """The stays of a figure with poses that matter at t: the one that stands there, those whose light is still seen, and the
    next one. came, gone: the Moments its coming and going make, or None. back: how far back they matter at least."""
    lead, tail = max(g.lead for g in glows), max(back, *(g.tail for g in glows))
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
        s = Stay(i, pic, on=on if i else None, off=off_, pose=layer.pose_number(i)); quiet = came and on < came.time or gone and not gone.cut and on > gone.time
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
