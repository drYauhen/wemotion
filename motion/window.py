"""The window of a panel: how large its frame is and what is seen in it, in every state (motion/route.py). It knows nothing of who is
active, nor of how the frame is drawn.

    states:
      waiting: {zoom: 2.6, focus: [0.5, 0.9]}      # first only the heels are seen
      active: {open: 1}                            # then the frame opens, and the whole dance is there

    open: 0           # how far the frame opens: 0 = its place on the page, 1 = as far as it can
    opens_to: picture # picture: until the whole picture is seen, in the form the picture has | page: over the whole page, the picture is cut off to fit
    zoom: 1           # how close the picture is: 1 = it just fills the frame
    focus: [0.5, 0.5] # the part of it that is seen; without it, the `focus` of the slide

What lies in the frame says how far it can open: a picture is not drawn larger than `enlarge` times its own pixels (a setting of the page, 2;
0 = no limit). A high clip of 720p does not get as wide as the screen, a 4K picture does. The camera keeps to it, too. A `zoom` is
somebody's own wish and is done as it is said, only the camera then stays further away. Things that are drawn (text, shapes, svg) have no limit.

When several panels are active in a visit and one of them opens, they share the page: each gets a part of it as large as what is in it needs.

An inset opens, too, when the route makes it active: its frame grows from its form to a straight one.

An open frame stays within the margins of the page, as near to its own place as it can. Its neighbours make room for it, or lie under it: motion/lines.py."""
import math
from . import lines
from .presets import P, SCHEMA

GONE = 14      # px: a frame that is smaller is not drawn, nor one that is out of the page

SCHEMA["state"] = {"bright": P(0.55, 0, 1, "how bright a panel is, 1 = as it is"), "frame": P("held", doc="held: all of the frame stays on the screen", choices=["held", "own"]),
                   "open": P(0, 0, 1, "how far the frame opens, 1 = as far as what is in it lets it"),
                   "opens_to": P("picture", doc="picture: until the whole picture is seen; page: over the whole page", choices=["picture", "page"]),
                   "zoom": P(1, 1, 8, "how close the picture in the frame is, 1 = it fills the frame")}
ENLARGE = P(2, 0, 20, "how many times larger than its own pixels a picture may get when frames open and the camera comes close, 0 = no limit")


def get(o, key):
    d = SCHEMA["state"][key]; v = o.get(key, d.default)
    if d.choices: return v if v in d.choices else d.default
    return min(max(float(v), d.min), d.max)


def fine(scene):
    """How many pixels of its own the picture that fills a slide has for every px of the slide; None = nothing there has pixels."""
    best, size = None, 0.5 * scene.w * scene.h      # smaller things are not what the slide is about
    for l in scene.layers:
        if not l.units: continue
        sp, s = l.units[0].sprite, l.spec; got = None
        if s["type"] in ("image", "video") and l.frame and l.fine: got = l.fine; w, h = l.frame[2:]
        elif s["type"] == "slide" and hasattr(sp, "scene") and not s.get("strip"):
            deep = fine(sp.scene); k = getattr(sp, "slide", sp).k; w, h = sp.size; got = deep and deep / k
        if got and w * h >= size: best, size = got, w * h
    return best


class Window:
    """box: its place on the page (x0, y0, x1, y1); page: (width, height, margin)."""
    def __init__(self, sprite, spec, box, page, states, enlarge, turns=False):      # turns: open, its frame is straight, whatever form it has
        self.sprite, self.pic = sprite, (sprite.scene.w, sprite.scene.h); f = spec.get("focus") or [0.5, 0.5]
        px = fine(sprite.scene) if enlarge else None; self.most = px and enlarge * px
        self.rest = (*map(float, box), max(float(spec.get("scale", 1.0)), 1.0), float(f[0]), float(f[1]), 0.0)
        self.leans = sprite.form.leans if sprite.form else lines.STRAIGHT; W, H, m = page; self.size = W, H; self.page, self.turns, self.states = (m, m, W - m, H - m), turns, states
        self.spots = [self._spot(s) for s in states]; self.ready()

    def share(self, k, room, q):
        """Others are active, too, and they open `q` of the way: it may not get out of `room`."""
        o = self.states[k]; self.spots[k] = self._opened(o, self._widest(o, room, self.rest), q)

    def squeeze(self, k, box):
        """Another one is open at that time: `box` is what is left."""
        self.spots[k] = (*map(float, box), *self.spots[k][4:])

    def ready(self):
        self.moves = any(s != self.rest for s in self.spots)
        if self.moves: self.sprite.widest([max(s[2] - s[0] for s in (self.rest, *self.spots)), max(s[3] - s[1] for s in (self.rest, *self.spots))])

    def around(self, box, grid=1.0):
        """The straight box that its picture fills."""
        return [f(v * grid - e) / grid for f, v, e in zip((math.floor, math.floor, math.ceil, math.ceil), lines.outer(box, self.leans), (-1e-6, -1e-6, 1e-6, 1e-6))] if any(self.leans) else box

    def scale(self, s):
        """How large the picture is drawn."""
        x0, y0, x1, y1 = lines.outer(s[:4], self.leans); return max((x1 - x0) / self.pic[0], (y1 - y0) / self.pic[1]) * s[4]

    def _spot(self, o):
        """(x0, y0, x1, y1, how close, focus, how far open) in a state."""
        q = get(o, "open"); wide = self._widest(o, self.page) if q else self.rest[:4]
        s = self._opened(o, wide, q); return s if wide != self.rest[:4] else (*s[:7], 0.0)

    def _opened(self, o, wide, q):
        f = o.get("focus") or self.rest[5:7]; return (*(a + (b - a) * q for a, b in zip(self.rest[:4], wide)), (self.rest[4] * (1 - q) + q) * get(o, "zoom"), float(f[0]), float(f[1]), q)

    def wish(self, k):
        """(width, height) it would open to in state k if it were alone, and the middle of its place."""
        a, b, c, d = self._widest(self.states[k], self.page); x0, y0, x1, y1 = self.rest[:4]; return c - a, d - b, (x0 + x1) / 2, (y0 + y1) / 2

    def _widest(self, o, into, least=None):
        """The frame as open as it can be in the box `into`; least: it does not get smaller than that where there is room."""
        w, h = self.pic; room = (into[2] - into[0], into[3] - into[1]); own = self.scale(self.rest) / self.rest[4]; x0, y0, x1, y1 = self.rest[:4]
        whole = get(o, "opens_to") == "picture"; k = (min if whole else max)(room[0] / w, room[1] / h)
        if self.most: k = min(k, max(self.most, own))      # in its place it may be larger than that already
        size = [min(r, v * k) for r, v in zip(room, (w, h))]
        if least: size = [max(v, min(r, b - a)) for v, r, a, b in zip(size, room, least[:2], least[2:4])]
        elif size[0] <= x1 - x0 + 0.5 and size[1] <= y1 - y0 + 0.5: return self.rest[:4]      # there is nothing more to see
        x, y = (min(max((a + b) / 2 - s / 2, lo), hi - s) for a, b, s, lo, hi in ((x0, x1, size[0], into[0], into[2]), (y0, y1, size[1], into[1], into[3])))
        return x, y, x + size[0], y + size[1]

    def closest(self, k):
        """How close the camera may come during visit k."""
        return self.most / self.scale(self.spots[k + 1]) if self.most else float("inf")

    def box(self, k): x0, y0, x1, y1 = self.spots[k + 1][:4]; return x0, y0, x1 - x0, y1 - y0

    def stand(self, moves, grid=1.0):
        """Puts the panel where the visits want it: `moves` of the route, None = as it lies on the page. grid: px of the screen for one of the page."""
        if not self.moves: return
        now = self.rest if moves is None else self.spots[0]
        for k, p in moves or (): now = self.spots[k + 1] if p >= 1 else tuple(a + (b - a) * p for a, b in zip(now, self.spots[k + 1]))
        self.sprite.over = now[7]
        if self.turns and self.sprite.form: self.sprite.form.turn = round(now[7], 3)
        x0, y0, x1, y1 = lines.outer(now[:4], self.leans); self.sprite.gone = min(now[2] - now[0], now[3] - now[1]) < GONE or x1 <= 0 or y1 <= 0 or x0 >= self.size[0] or y0 >= self.size[1]
        if now == self.rest or self.sprite.gone: self.sprite.stand(None); return
        box = [round(v * grid) / grid for v in now[:4]]; k = self.scale((*box, now[4])); x0, y0, x1, y1 = self.around(box, grid); a, b, c, d = self.around(self.rest[:4]); w, h = x1 - x0, y1 - y0
        x, y = ((v * k - s) * min(max(f, 0.0), 1.0) for v, s, f in zip(self.pic, (w, h), now[5:7]))
        self.sprite.stand((k, (x, y, x + w, y + h), ((x0 + x1 - a - c) / 2, (y0 + y1 - b - d) / 2), tuple(v - (y0 if q % 2 else x0) for q, v in enumerate(box))))
