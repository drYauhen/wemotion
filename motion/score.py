"""The score of a slide: who of its figures does what, and when. A line says one thing; it describes, it does not compute.

    outfits: {Go Go: {...}}                              # of the project, motion/figure.py
    score:                                               # of a slide, or of the project
      lines:
        - {when: always, who: all, do: outfit Go Go}
        - {when: beat 1 of 4, who: all, part: foot, do: bounce}
        - {when: beats 2-4 of 4, who: one by one, do: bounce, height: 60}
        - {when: every bar, who: back and forth, part: main, do: rainbow}
        - {when: on cue Boom, who: all, do: bounce}
        - {when: every 2 bars, who: 1st, part: eye-left, do: blink}       # part names: motion/figure.py. `eye` = both
      keep: {Coco: [main]}                               # nothing of the score touches this
    cues: {Boom: {start: {visit: Girls}, end: {section: Chorus, edge: end}}}     # on the slide, by whoever puts it somewhere

when: always | beat 1 of 4 | beats 2-4 of 4 | every beat | every 2 beats | every bar | every 2 bars | in Chorus | in Chorus 2 | on cue Boom |
      during cue Boom. A rhythm can end with `in Chorus` or `during cue Boom`: `every bar in Chorus`.
who:  all | one by one | back and forth | clockwise | each different (do: a list) | 1st, 2nd ... last | parts one by one | parts back and forth
do:   a fill or a colour (it stays until the turn goes on, or `long` beats), a move of a `part`, `outfit <name>`, or, without a
      `part`, an effect of the library for the whole figure.
The later line wins where two dress the same part; moves add up.

A layer with `tone: light` or `tone: dark` is a background: the outfits of all figures above it take the palette for it.

Time. Everything is counted on the clock of the slide AROUND this one, which never stands still: a panel of a comic does (motion/route.py).
Beats of a bar are those of the song. A turn that is longer than a bar begins with the first figure when the panel wakes up, and goes on
from where it was at its next visit."""
import bisect, math, re
from . import effects, figure, slides, transitions

NO_SONG = 0.5      # s, a beat where no song is heard
ORDER = re.compile(r"(\d+)(st|nd|rd|th)$")
WHO = ("all", "one by one", "back and forth", "clockwise", "each different", "last", "parts one by one", "parts back and forth")


class Bad(ValueError): pass


def when(text):
    """What `when` says: {kind, ..., inside: ("section", name, n) or ("cue", name) or None}."""
    s = " ".join(str(text or "always").split()); inside = None
    if m := re.search(r"(?:^| )during cue (.+)$", s): inside, s = ("cue", m[1]), s[:m.start()]
    elif m := re.search(r"(?:^| )in (.+?)(?: (\d+))?$", s): inside, s = ("section", m[1], int(m[2]) if m[2] else None), s[:m.start()]
    if not s or s == "always": return {"kind": "always", "inside": inside}
    if m := re.fullmatch(r"beats? (\d+)(?:-(\d+))? of (\d+)", s):
        a, b, n = int(m[1]), int(m[2] or m[1]), int(m[3])
        if not 1 <= a <= b <= n: raise Bad(f"there are no beats {a}-{b} of {n}")
        return {"kind": "beats", "a": a, "slots": b - a + 1, "of": n, "inside": inside}
    if m := re.fullmatch(r"every (?:(\d+) )?(beat|bar)s?", s): return {"kind": "every", "n": max(1, int(m[1] or 1)), "what": m[2], "inside": inside}
    if m := re.fullmatch(r"on cue (.+)", s): return {"kind": "cue", "cue": m[1], "inside": inside}
    raise Bad(f"`{text}` is not a time. There is: always, beat 1 of 4, beats 2-4 of 4, every bar, every 2 beats, in Chorus, on cue Boom, during cue Boom")


def who(text):
    s = str(text or "all")
    if s in WHO or ORDER.fullmatch(s): return s
    raise Bad(f"`{text}` is nobody. There is: " + ", ".join(WHO) + ", 1st, 2nd ...")


def what(line, outfits):
    """(kind, value, settings): kind is outfit, wear, move or effect."""
    do = line.get("do"); more = {k: v for k, v in line.items() if k not in ("when", "who", "part", "do", "long", "note")}; part = line.get("part") or str(line.get("who", "")).startswith("parts")
    if isinstance(do, str) and do.startswith("outfit "):
        if do[7:] not in outfits: raise Bad(f"there is no outfit `{do[7:]}`. There is: " + ", ".join(outfits))
        return "outfit", do[7:], more
    if isinstance(do, list):
        if not all(figure.worn(d) for d in do): raise Bad(f"not every one of {do} is a fill or a colour")
        return "wear", do, more
    if part:
        if do in figure.MOVES: return "move", do, more
        if figure.worn(do): return "wear", {"fill": do, **more}, {}
        raise Bad(f"a part cannot `{do}`. There is: " + ", ".join([*figure.MOVES, *figure.FILLS, *figure.ROLES]))
    if figure.worn(do): raise Bad(f"`{do}` needs a `part`")
    if effects.get(str(do)): return "effect", do, more
    raise Bad(f"there is no `{do}`. Without a `part` it is `outfit <name>` or an effect of the library")


class Beats:
    """The beats around a slide in the time of the slide around it."""
    def __init__(self, scene):
        self.scene = scene; c = scene.clock; self.real = bool(c and c.beats); self.list = c.beats if self.real else None
        strong = c.strong_beats() if self.real else None; self.first = bisect.bisect_left(self.list, strong[0]) if strong else 0

    @property
    def shift(self): return self.scene.clock.offset + self.scene.place.by if self.real else 0.0
    def time(self, i): return self.list[i] + self.shift if self.real else i * NO_SONG
    def upto(self, t):
        """How many beats have begun at t."""
        return bisect.bisect_right(self.list, t - self.shift + 1e-6) if self.real else max(0, math.floor(t / NO_SONG + 1e-6) + 1)
    def at(self, t):
        i = self.upto(t) - 1
        if i < 0: return 0.0
        a, b = self.time(i), self.time(i + 1) if not self.real or i + 1 < len(self.list) else self.time(i) + self.scene.clock.period
        return i + (t - a) / max(b - a, 1e-6)


class Line:
    def __init__(self, spec, score):
        self.spec, self.score = spec, score; self.when, self.who = when(spec.get("when")), who(spec.get("who")); self.kind, self.value, self.more = what(spec, score.outfits)
        self.part = spec.get("part"); self.long = spec.get("long")

    def ticks(self, a, b):
        """[(time, turn)] in (a, b], the time of the slide around. turn: (round, place in the round, places in a round)."""
        w, bt = self.when, self.score.beats; out = []
        if w["kind"] == "cue":
            c = self.score.cue(w["cue"]); out = [(c[0], (0, 0, 1))] if c and a < c[0] <= b and self.score.awake(c[0]) else []
        elif w["kind"] in ("beats", "every"):
            of = w["of"] if w["kind"] == "beats" else 4 * w["n"] if w["what"] == "bar" else w["n"]
            for i in range(bt.upto(a), bt.upto(b)):
                k = (i - bt.first) % of - (w["a"] - 1 if w["kind"] == "beats" else 0); t = bt.time(i)
                if not 0 <= k < (w["slots"] if w["kind"] == "beats" else 1) or not self.score.awake(t): continue
                out.append((t, (self.score.rounds(t, of) - 1, k, w["slots"] if w["kind"] == "beats" else 1)))
        return [x for x in out if self.score.inside(w["inside"], x[0])]

    def now(self, t):
        """(turn, when it began) of what goes on at t, or None. Only for what lasts: fills and outfits."""
        if not self.score.inside(self.when["inside"], t): return None
        if self.when["kind"] == "always": return (0, 0, 1), 0.0
        last = next((x for back in (4, 16, 1e4) if (x := self.ticks(t - back, t))), None)
        if not last or self.long and self.score.beats.at(t) - self.score.beats.at(last[-1][0]) >= self.long: return None
        return last[-1][1], last[-1][0]

    def order(self, n):
        mode = self.who.removeprefix("parts "); return [*range(n), *range(n - 2, 0, -1)] if mode == "back and forth" else list(range(n))

    def chosen(self, turn, n):
        """The number of the one whose turn it is among n."""
        o = self.order(n); r, k, slots = turn; full = math.ceil(len(o) / slots); return o[((r % full) * slots + k) % len(o)]

    def takes(self, turn, i, n, at):
        """Whether the turn is for figure i of n."""
        w = self.who
        if w in ("all", "each different") or w.startswith("parts"): return True
        if w == "last": return i == n - 1
        if m := ORDER.fullmatch(w): return i == int(m[1]) - 1
        if w == "clockwise": i = self.score.clockwise(at)[i]
        return self.chosen(turn, n) == i


class Score:
    def __init__(self, scene, warn):
        self.scene, self.warn = scene, warn; o = scene.spec.get("score") or {}; self.outfits = {k: v for k, v in (scene.spec.get("outfits") or {}).items() if isinstance(v, dict)}
        self.beats = Beats(scene); self.keep = o.get("keep") or {}; self.lines = []; self._cues = {}
        for i, l in enumerate(o.get("lines") or []):
            try: self.lines.append(Line(l, self))
            except Bad as e: warn(f"Score, line {i + 1}: {e}")
        self.figures = [l for l in scene.layers if getattr(l, "figure", None)]
        # whoever has a place of their own on the stage takes part as a whole, a photograph too; only drawn figures have parts
        self.all = [l for l in scene.layers if l.units and not l.spec.get("tone") and (l in self.figures or l.spec["type"] in ("image", "video") and (l.spec.get("cutout") or l.spec.get("edge") or l.spec.get("outline")))]
        for l in self.figures: l.figure.keep = tuple(self.keep.get(l.spec.get("name")) or ())
        for l in self.figures: l.figure.dress = lambda lt, l=l: self.dress(l, lt + l.start)
        for l in self.all: l.spec = {**l.spec, "effects": [*(l.spec.get("effects") or []), *self.effects(l)]} if self.lines else l.spec

    # ---------- time ----------
    def awake(self, t): return any(a - 1e-6 <= t < b for a, b in self.scene.place.runs)

    def rounds(self, t, of):
        """How many rounds of so many beats have begun up to t while the slide was awake. 0: in the one it woke up in."""
        n = 0; bt = self.beats
        for a, b in self.scene.place.runs:
            if a > t: break
            i, j = bt.upto(max(a, -1e6) - 1e-4), bt.upto(min(t, b - 1e-4)); f = bt.first; n += (j - f + of - 1) // of - (i - f + of - 1) // of
        return n

    def cue(self, name):
        if name not in self._cues:
            pl = self.scene.place; m = (pl.cues or {}).get(name); out = None
            if isinstance(m, dict):
                a, b = (pl.mark(m.get(k)) for k in ("start", "end"))
                if a is not None: out = (a, b)
                else: self.warn(f"Cue {name}: the mark it starts at is not found")
            self._cues[name] = out
        return self._cues[name]

    def inside(self, o, t):
        if o is None: return True
        if o[0] == "cue": c = self.cue(o[1]); return bool(c) and c[0] <= t and (c[1] is None or t < c[1])
        c = self.scene.clock; s = c and c.section(t - self.scene.place.by)
        if not s or o[1].lower() not in (str(s.get("name", "")).lower(), str(s.get("kind", "")).lower()): return False
        return o[2] is None or [x for x in c.sections if o[1].lower() in (str(x.get("name", "")).lower(), str(x.get("kind", "")).lower())].index(s) == o[2] - 1

    # ---------- who ----------
    def present(self, t):
        """The figures that are there at t of this slide, from left to right."""
        return sorted((l for l in self.all if l.start - 1e-6 <= t and (l.end is None or t < l.end)), key=lambda l: self._spot(l)[0])

    def _spot(self, l): return l.spec.get("position") or l._center

    def clockwise(self, ls):
        """For each figure its number on the way round, from the top left one on."""
        ps = [self._spot(l) for l in ls]; cx, cy = (sum(p[k] for p in ps) / len(ps) for k in (0, 1)); a = sorted(range(len(ps)), key=lambda i: (math.atan2(ps[i][1] - cy, ps[i][0] - cx) + math.pi - 1e-3) % (2 * math.pi))
        return [a.index(i) for i in range(len(ps))]

    # ---------- what ----------
    def effects(self, l):
        """The lines that ask for an effect on the whole figure, as entries of its stack."""
        def times(a, b, line):
            by = self.scene.place.by; out = []
            for t, turn in line.ticks(max(a + by, self._run(b + by)), b + by):
                at = self.present(t - by)
                if l in at and line.takes(turn, at.index(l), len(at), at): out.append(t - by)
            return out
        return [{**line.more, "effect": line.value, "when": "beat", "_times": lambda a, b, line=line: times(a, b, line)} for line in self.lines if line.kind == "effect"]

    def _run(self, t): return max((a for a, _ in self.scene.place.runs if a <= t + 1e-6), default=0.0) - 1e-4

    def dress(self, l, t):
        """(palette, [(part, what it wears, whether a line says so)], [(part, move, settings, beats since)], beat) of a figure at t of this slide."""
        T = t + self.scene.place.by; at = self.present(t); i = at.index(l) if l in at else 0; n = max(len(at), 1); name, wear, moves = l.spec.get("outfit"), [], []
        numbered = sorted((p for p in l.figure.names if re.fullmatch(r"part-\d+", p)), key=lambda p: int(p[5:]))
        for x in self.lines:
            if x.kind == "effect": continue
            if x.kind == "move":
                turns = x.value == "turn"; ticks = [(-1e6, (0, 0, 1))] if turns and x.when["kind"] == "always" else x.ticks(max(self._run(T), -1e4) if turns else max(T - 1.5, self._run(T)), T)
                for s, turn in ticks:
                    if not x.takes(turn, i, n, at): continue
                    part = x.part if not x.who.startswith("parts") else numbered[x.chosen(turn, len(numbered))] if numbered else None
                    if part: moves.append((part, x.value, x.more, self.beats.at(T) - self.beats.at(s) if s > -1e6 else 1e6))
                continue
            got = x.now(T)
            if not got or not x.takes(got[0], i, n, at): continue
            if x.kind == "outfit": name = x.value; continue
            part = x.part if not x.who.startswith("parts") else numbered[x.chosen(got[0], len(numbered))] if numbered else None
            if part: v = x.value; wear.append((part, v[(i + got[0][0]) % len(v)] if isinstance(v, list) else v, True))
        moves.sort(key=lambda m: -m[3])      # the latest turn has the last word
        o = self.outfits.get(name) or {}
        return (figure.palette(o, self.scene.tone(t) or 0.0), [*((p, v, False) for p, v in (o.get("wear") or {}).items()), *wear], moves, round(self.beats.at(T), 4)) if o or wear or moves else None


def tone(scene, t):
    """How dark the background of a slide is at t, 0..1, or None when nothing says it: its own layers with a `tone`, else what is around it."""
    v = None
    for l in scene.layers:
        k = l.spec.get("tone")
        if k not in ("light", "dark") or l.spec.get("off") or t < l.start or l.end is not None and t >= l.end + l.tail: continue
        d = transitions.length(l.spec.get("transition")) or float((l.anim_in or {}).get("duration") or 0); p = min((t - l.start) / d, 1.0) if d else 1.0; mine = float(k == "dark")
        v = mine if v is None and l.start <= 1e-6 else (v if v is not None else 0.0) + (mine - (v or 0.0)) * p
    if v is None and scene.place.up is not None and (s := scene.place.up.get("_scene")): return s.tone(t + scene.place.by)
    return v
