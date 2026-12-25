"""The route over a page of panels: who is active and when, and what that means for every panel. It knows nothing of how a frame
looks, nor of what is in it; the camera (motion/arrange.py) asks it where to look.

    living_frame:
      begin: continue          # what a panel does when it is active again: continue (where it stopped) | start
      stay: 4                  # s, how long a visit is, when it does not say so itself and the next one has no `at`
      states:                  # what a panel does in each state. Only what differs from the usual has to be written
        inactive: {plays: false, bright: 0.55}      # all that are not active; the three below can differ from it
        waiting: {}                                 # was not visited yet
        next: {}                                    # its visit is the next one
        shown: {}                                   # was visited
        active: {plays: true, bright: 1, frame: held, view: thick}      # view: of a frame with several (motion/frames.py)
        rest, moving: {view: thin}                  # only that: nobody is active; on the way from one state to the next
      route:                   # one visit after another
        - {active: Terrace, at: 1.2, stay: 6}
        - {active: Office, stay: 4, name: The call}
        - {active: Terrace, stay: 8, begin: Act 2}  # the same panel again: a marker in it, or seconds of its own time
        - {active: [Office, Terrace], stay: 5}      # two at once, both bright and alive
        - {active: all, camera: page}               # all of them; without `active` nobody is, and the whole page is seen

        - {active: Boss}                            # an inset (motion/inset.py): it grows over the page, and goes back when the visit is over

A visit begins at `at` (own time of the page), else when the one before it is over, so a longer visit moves the ones after it along.
A panel may have `states` of its own, and a visit too, for as long as it lasts: page, panel, visit, the later one wins.
`plays` is the clock of a panel: while it is off the panel stands still, all of it, and goes on from there. It plays, too, while an inset shows it
with the time of the scene (motion/inset.py). Its beats are those of the
song at the time when it plays. While nobody is active all panels are equally bright.
Without a route all panels are bright and play, as in `panels`."""
from . import easing, frames

STATES = ("waiting", "next", "active", "shown")
LOOKS = ("rest", "moving")      # only for the view of the frame: nobody is active; the change from one state to the next
USUAL = {"active": {"plays": True, "bright": 1.0, "frame": "held"}, "inactive": {"plays": False, "bright": 0.55}}
STAY = 4.0


def _names(v):
    """`active` or `camera` as a list of names or ways."""
    return [] if v in (None, "page") else list(v) if isinstance(v, (list, tuple)) else [v]


def _num(v, default): return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else default


def covers(a, b):
    """One way of numbers leads into the other."""
    return all(x == y for x, y in zip(a, b))


class Visit:
    def __init__(self, spec, at): self.spec, self.at, self.end, self.active = spec, at, float("inf"), ()


class Times:
    """The own time of a panel: it goes on while the panel plays and stands still while it does not. All in time of the page."""
    def __init__(self, steps): self.steps = steps      # [(from, own time then, does it play)]

    def step(self, t):
        return next((s for s in reversed(self.steps) if t >= s[0]), self.steps[0])

    def own(self, t):
        at, own, plays = self.step(t); return own + max(t - at, 0.0) if plays else own

    def runs(self):
        """[(from, to, own time at its beginning)] of when it plays."""
        ends = [s[0] for s in self.steps[1:]] + [float("inf")]
        return [(at, end, own) for (at, own, plays), end in zip(self.steps, ends) if plays and end > at]

    def ahead(self, t):
        """How far its own time is ahead of the page, for the beats: while it stands still, as when it played last."""
        runs = self.runs() or [(self.steps[0][0], 0, self.steps[0][1])]; at, _, own = next((r for r in reversed(runs) if t >= r[0]), runs[0]); return own - at

    def when(self, own):
        """The first moment it shows its own time `own`."""
        return next((a + max(own - o, 0.0) for a, b, o in self.runs() if o - 1e-6 <= own <= o + b - a), next((s[0] for s in self.steps if s[1] >= own), self.steps[-1][0]))


class Route:
    """leaves: [(way of numbers, way of names, the panel's spec)] of the page, those of its rows too. looks: {way of numbers: [(from, to)]},
    when a panel is seen somewhere else as well and plays for that (motion/inset.py)."""
    def __init__(self, o, leaves, warn, insets=()):      # insets: the same as leaves, of the insets of the page
        self.o, self.leaves, self.visits, self.warn, self.looks, self.insets = o, leaves, [], warn, {}, list(insets); t = 0.0
        for s in (s for s in o.get("route") or [] if isinstance(s, dict)):
            at = _num(s.get("at"), t); v = Visit(s, at); self.visits.append(v); t = at + max(_num(s.get("stay"), _num(o.get("stay"), STAY)), 0.0)
        self.visits.sort(key=lambda v: v.at)
        for a, b in zip(self.visits, self.visits[1:]): a.end = b.at
        for v in self.visits:
            ways = [self.way(n) for n in _names(v.spec.get("active"))] if v.spec.get("active") != "all" else [n for n, *_ in leaves]
            for n, w in zip(_names(v.spec.get("active")), ways):
                if w is None: warn(f"Route: there is no panel and no inset “{n if isinstance(n, str) else ' > '.join(map(str, n))}”")
            v.active = tuple(w for w in ways if w is not None)

    def way(self, name):
        """The numbers that lead to a panel or to a row of panels, or None."""
        want = [str(n) for n in name] if isinstance(name, (list, tuple)) else [str(name)]
        for deep in range(max((len(n) for n, *_ in self.leaves), default=0)):       # the names of the page itself first
            for n, names, _ in self.leaves:
                if len(names) > deep and list(names[max(deep + 1 - len(want), 0):deep + 1]) == want: return n[:deep + 1]
        return next((n for n, names, _ in self.insets if list(names) == want), None)

    def visit(self, name):
        """The first visit of that name; one without a name goes by its panel."""
        return next((v for v in self.visits if self.called(v) == name), None)

    @staticmethod
    def called(v): a = _names(v.spec.get("active")); return v.spec.get("name") or (a[-1] if a and isinstance(a[-1], str) else a[-1][-1] if a else None)

    def state(self, n, k):
        """What the panel at `n` is during visit k; -1 = before the first."""
        has = lambda v: any(covers(a, n) for a in v.active)
        if k >= 0 and has(self.visits[k]): return "active"
        if k + 1 < len(self.visits) and has(self.visits[k + 1]): return "next"
        return "shown" if any(map(has, self.visits[:k + 1])) else "waiting"

    def time(self, v):
        """How long the change to a visit takes."""
        return max(_num(v.spec.get("time"), _num((self.o.get("camera") or {}).get("time"), 0.9)), 0.0)

    def stays(self, n, v):
        """When an inset that came with visit v may go: it stays while it is active, and until it is small again."""
        k = self.visits.index(v)
        while k + 1 < len(self.visits) and n in self.visits[k + 1].active: k += 1
        return self.visits[k].end + (self.time(self.visits[k + 1]) if n in self.visits[k].active and k + 1 < len(self.visits) else 0.0)

    def view(self, n, k, edge, state=None):
        """The view of its frame (motion/frames.py) during visit k: what the page, the panel or the visit says, else what the frame is meant for."""
        state = state or (self.state(n, k) if k >= 0 and self.visits[k].active else "rest"); return self.settings(n, k, state).get("view") or frames.role(edge, state)

    def wears(self, n, t, edge):
        """(view, the next view, how far on the way to it)"""
        moves = [] if t is None else self.moves(t)
        if not moves: v = self.view(n, -1, edge); return v, v, 0.0
        k, p = moves[-1]; b = self.view(n, k, edge)
        if p >= 1: return b, b, 1.0
        a = self.view(n, k - 1, edge); m = self.view(n, k, edge, "moving") if a != b else None
        return (a, b, p) if not m else (a, m, 2 * p) if p < 0.5 else (m, b, 2 * p - 1)

    def settings(self, n, k, state=None):
        inset = next((l for m, _, l in self.insets if m == n), None)
        if inset is not None:      # it is a window over the page: what the page says of its panels is not meant for it
            said = (inset.get("states"), self.visits[k].spec.get("states")) if self.state(n, k) == "active" else (); out = {"open": 1.0} if said else {}
            for o in said:
                if isinstance(o, dict) and isinstance(o.get("active"), dict): out.update(o["active"])
            return out
        state = state or self.state(n, k); kinds = [state] if state in ("active", *LOOKS) else ["inactive", state]; out = {}
        own = next((l.get("states") for m, _, l in self.leaves if m == n), None)
        for o in (USUAL, self.o.get("states"), own, self.visits[k].spec.get("states") if k >= 0 else None):
            for kind in kinds:
                if isinstance(o, dict) and isinstance(o.get(kind), dict): out.update(o[kind])
        return out

    def times(self, n, start, first, markers):
        """The clock of the panel at `n`, that comes onto the page at `start` with its own time `first`."""
        looks = self.looks.get(n, ()); seen = lambda t: any(a - 1e-9 <= t < b - 1e-9 for a, b in looks)
        steps = [(start, first, bool(self.settings(n, -1)["plays"]) or seen(start))]; k = -1
        for at, j in sorted([*((v.at, j) for j, v in enumerate(self.visits)), *((t, -1) for ab in looks for t in ab)]):
            at = max(at, start); own = Times(steps).own(at); k = max(k, j); s = self.settings(n, k)
            if j >= 0: v = self.visits[j]
            if j >= 0 and self.state(n, k) == "active" and not (k and self.state(n, k - 1) == "active" and "begin" not in v.spec):
                b = v.spec.get("begin", self.o.get("begin", "continue"))
                marks = {m.get("name"): _num(m.get("t"), own) for m in markers or [] if isinstance(m, dict)}
                if isinstance(b, str) and b not in ("start", "continue") and b not in marks: self.warn(f"Route: the panel has no marker “{b}” to begin with")
                own = first if b == "start" else _num(b, marks.get(b, own))
            step = (at, own, bool(s["plays"]) or seen(at)); steps = [*(x for x in steps if x[0] < at - 1e-9), step]
        return Times(steps)

    def moves(self, t):
        """[(visit, how far the change to it is, 0..1)] of the visits that have begun, but only from the last finished change on."""
        out = []
        for k, v in enumerate(self.visits):
            if t < v.at: break
            time = self.time(v)
            p = 1.0 if t >= v.at + time else easing.get(v.spec.get("easing", "inOutCubic"))((t - v.at) / time)
            out = [(k, p)] if p >= 1 else [*out, (k, p)]
        return out

    def bright(self, n, t):
        def one(k): return _num(self.settings(n, k)["bright"], 1.0) if self.visits[k].active else 1.0
        out = 1.0
        for k, p in self.moves(t): out += (one(k) - out) * p
        return out

    def leaves_it(self, way, since):
        """When the panel that `way` leads into is not active any more, after `since`, or None."""
        return next((v.at for v in self.visits if v.at > since and not any(covers(a, way) for a in v.active)), None)
