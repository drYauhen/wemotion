"""The common language of animations and effects.

An animation (a behaviour, a way in or out, the song) says what happens to a layer. An effect answers to it. Neither knows the
other, they meet in the names declared here, so a new effect works with every animation there is and a new animation takes every effect.

    moment("in", "It comes", ...)                      something happens, at one time
    lasting("moves", "While it moves", ...,            it goes on from .. to, an effect can last just as long
            begin=("starts", "It starts to move"),     and where it begins and ends there are moments, too
            end=("stops", "It stops"))
    role("side", "Neighbors")                          what a layer is at a time; an effect can be kept to some roles
    behaviour("carousel", says=[...], roles=[...])     what a behaviour of a slide can say; tests/test_together.py tries them all

Names are common ones: "it stops", not "the carousel has arrived", so an effect made for a collage works in a carousel. A behaviour
declares a name of its own in its own module, and only when there is no common one for it. The app takes its lists from here.

How a behaviour says it (motion/scene.py): layer.events.append(Moment(t, {"in"})), layer.during("moves", a, b, force) and
layer.cast = {"front": fn(t) -> 0..1, ...}."""

ALL, ROLES, BEHAVIOURS = {}, {}, {}


class Event:
    """label: as the app calls it; words: the same on the words of a song; why: what the app says where there is none.
    edges: for what lasts, the names of the moments it begins and ends with."""
    def __init__(self, name, label, why, words=None, lasts=False, edges=(None, None)):
        self.name, self.label, self.why, self.words, self.lasts, self.edges = name, label, why, words, lasts, edges

    def to_json(self): return {"name": self.name, "label": self.label, "words": self.words or self.label, "why": self.why, "lasts": self.lasts}


def moment(name, label, why, words=None): return _add(Event(name, label, why, words))


def lasting(name, label, why, begin=None, end=None):
    e = _add(Event(name, label, why, lasts=True, edges=tuple(x and x[0] for x in (begin, end))))
    for x in (begin, end):
        if x: moment(x[0], x[1], why)
    return e


def _add(e):
    if e.name in ALL or e.name in GROUPS: raise ValueError(f"the event {e.name} is declared already, use it")
    ALL[e.name] = e; return e


def role(name, label): ROLES[name] = label


def behaviour(name, says=(), roles=()):
    """`says`: the events it can make for the layers in it; `roles`: what these can be."""
    for n in says:
        if n not in ALL: raise ValueError(f"{name}: the event {n} is not declared")
    BEHAVIOURS[name] = {"says": list(says), "roles": list(roles)}


GROUPS = {"change": {"in", "out", "pose"}}      # one name for several moments


def kinds(when): return GROUPS.get(when) or {when}
def lasts(when): return when in ALL and ALL[when].lasts
def of_lasting(when): return lasts(when) or any(when in e.edges for e in ALL.values())     # it, or where it begins or ends
def listing(): return {"events": [e.to_json() for e in ALL.values()], "roles": dict(ROLES)}


def _soft(x): x = min(max(x, 0.0), 1.0); return x * x * (3 - 2 * x)


class Span:
    """Something that lasts from `start` to `end`. force: fn(0..1) -> 0..1, how strong it is on the way (the speed of a move);
    by itself it is even, with soft ends."""
    __slots__ = ("name", "start", "end", "_force")
    def __init__(self, name, start, end, force=None): self.name, self.start, self.end, self._force = name, start, max(end, start + 1e-6), force

    def at(self, t):
        """(how strong, how far 0..1) at t, or None outside."""
        if not self.start <= t < self.end: return None
        p, d = (t - self.start) / (self.end - self.start), self.end - self.start
        if self._force: return min(max(self._force(p), 0.0), 1.0), p
        edge = min(0.15 / d, 0.3); return _soft(p / edge) * _soft((1 - p) / edge), p


# ---------- the common names, in the order the app lists them ----------

moment("in", "It comes", "nothing comes here", "A word is sung")
moment("out", "It goes", "it stays to the end", "A word goes")
moment("pose", "A new pose", "no poses here")
moment("line", "A line begins", "no lines of a song here")
moment("line_out", "A line goes", "no lines of a song here")
moment("land", "It lands after a jump", "no jump here, add a Bounce")
moment("active", "It becomes active", "no route leads here")
lasting("moves", "While it moves", "nothing moves here", begin=("starts", "It starts to move"), end=("stops", "It stops"))
lasting("grows", "While it grows", "nothing grows here", end=("grown", "It reaches its full size"))
lasting("shrinks", "While it gets smaller", "nothing gets smaller here")
