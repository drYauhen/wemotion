"""A ribbon of color bands across the frame, and stripes that fill a shape.

    - type: ribbon                       # position = the middle of the ribbon, else the middle of the frame
      position: [540, 1700]
      ribbon: {colors: "light bright main warm dark", width: 215, line: wave, height: 34, length: 760, runs: left, beats: 4, swing: 0.3, below: the last color}
    - type: shape
      size: [1080, 1920]
      color: main                        # what is seen through `none`
      stripes: {colors: "bright none none warm none none", width: 70, tilt: -24, runs: forward, beats: 2}

The ribbon always reaches over both sides of the frame, only a line through `points` ends where they end: `points: [[x, y], ...]`, px of the canvas.
Both move with the beats of the song, without one a beat is half a second. Colors can be the roles of the project (motion/palette.py).
A frame depends only on its second."""
import math
from functools import lru_cache
import numpy as np
from PIL import Image
from .bands import parse
from .graphics import MovingSprite, detail, rgba, sharp, zoom
from .presets import P, SCHEMA

WAYS = ["at once", "from the side", "from below"]
COLORS = "light bright main warm dark"
_RUN = {"runs": ["left", "right"]}
_moves = lambda what: {"beats": P(4, 0.25, 64, f"In so many beats {what}", label="Beats for one round"),
                       "moves": P("evenly", choices=["evenly", "on the beat"], doc="On the beat: a step on every beat, then it rests", label="Moves")}
SCHEMA["ribbon"] = {
    "colors": P(COLORS, doc="From the top down; `none` = the ground is seen through this one", label="Colors", kind="colors"),
    "width": P(200, 4, 2000, "All bands together", "px", label="Width, px"),
    "line": P("straight", choices=["straight", "wave", "through points"], doc="Through points: a soft line through `points`", label="Line"),
    "height": P(34, 0, 1000, "How far the wave goes up and down", "px", label="Wave height, px", when={"line": ["wave"]}),
    "length": P(760, 40, 8000, "From crest to crest", "px", label="Wave length, px", when={"line": ["wave"]}),
    "tilt": P(0, -90, 90, "More than 0: its right side goes down", "deg", label="Tilt, degrees", when={"line": ["straight", "wave"]}),
    "runs": P("stands", choices=["stands", "left", "right"], doc="Where the waves run", label="Runs", when={"line": ["wave"]}),
    **{k: P(p.default, p.min, p.max, p.doc, p.unit, p.choices, p.label, {"line": ["wave"], **_RUN}) for k, p in _moves("a wave runs on by its own length").items()},
    "swing": P(0, 0, 1, "It jumps on every beat, a wave gets higher, too", label="Swings on the beat"),
    "below": P("nothing", choices=["nothing", "the last color"], doc="The last color goes on to the border of the frame: a floor", label="Below it"),
    "comes": P("at once", choices=WAYS, doc="At once leaves it to the animation In of the layer", label="Comes"),
    "comes_in": P(0.6, 0.05, 10, "How long that takes", "s", label="Comes in, s", when={"comes": WAYS[1:]}),
    "goes": P("at once", choices=WAYS, doc="From the side: it runs on and away. From below: it sinks", label="Goes"),
    "goes_in": P(0.5, 0.05, 10, "How long that takes", "s", label="Goes in, s", when={"goes": WAYS[1:]}),
    "from": P("left", choices=["left", "right"], doc="It runs in from here, and away to the other side", label="From the", when={"comes|goes": ["from the side"]})}
SCHEMA["stripes"] = {
    "colors": P("bright main", doc="One after another, then again; `none` = the color of the shape is seen", label="Colors", kind="colors"),
    "width": P(100, 2, 2000, "One stripe", "px", label="Width of a stripe, px"),
    "tilt": P(-24, -90, 90, "0 = they lie, 90 = they stand; more than 0: the right side goes down", "deg", label="Tilt, degrees"),
    "runs": P("stands", choices=["stands", "forward", "back"], doc="Forward: down, back: up", label="Runs"),
    **{k: P(p.default, p.min, p.max, p.doc, p.unit, p.choices, p.label, {"runs": ["forward", "back"]}) for k, p in _moves("all its colors have gone by once").items()}}


def setting(name, given):
    """k(setting) -> its value inside its limits."""
    given = given if isinstance(given, dict) else {}
    def k(n):
        d = SCHEMA[name][n]; v = given.get(n, d.default)
        if d.choices: return v if v in d.choices else d.default
        if isinstance(d.default, str): return v if isinstance(v, str) else d.default
        return min(max(float(v), d.min), d.max) if isinstance(v, (int, float)) else d.default
    return k


def _soft(v): v = min(max(v, 0.0), 1.0); return v * v * (3 - 2 * v)


class Beat:
    """The beats of a layer: how far something that moves with them has come."""
    def __init__(self, clock, start): self.clock, self.start = clock, start; b = clock and clock.count(start); self.zero = math.floor(b + 1e-6) if b is not None else None

    def count(self, t): return t * 2 if self.zero is None else self.clock.count(self.start + t) - self.zero

    def rounds(self, t, k):
        """How many times the pattern has gone by."""
        c = self.count(t)
        if k("moves") == "on the beat": b = math.floor(c + 1e-6); c = b + _soft((c - b) / 0.5)
        return c / k("beats")

    def hit(self, t): return math.exp(-(self.count(t) % 1.0) * 4)


def _colors(k, usual):
    from . import palette
    return [c and rgba(c)[:3] for c in parse(palette.named(k("colors"), palette.USUAL)) or parse(palette.named(usual, palette.USUAL))]


def _picture(parts):
    """RGBA out of [(how much of it is seen, color)], none over another."""
    alpha = sum(p for p, _ in parts); rgb = [sum(p * c[i] for p, c in parts) for i in range(3)]; a = np.maximum(alpha, 1e-4)
    return Image.fromarray(np.stack([np.clip(v / a + 0.5, 0, 255) for v in rgb] + [np.clip(alpha, 0, 1) * 255 + 0.5], -1).astype(np.uint8), "RGBA")


# ---------- the ribbon ----------

def curve(points):
    """A soft line through the points, a point for about every px; (n, 2)."""
    p = np.array([q for i, q in enumerate(points) if i == 0 or list(q) != list(points[i - 1])], float)
    if len(p) < 2: return None
    if p[-1][0] < p[0][0]: p = p[::-1]      # the first color stays on top
    ends = np.concatenate([[2 * p[0] - p[1]], p, [2 * p[-1] - p[-2]]]); out = []
    for a, b, c, d in zip(ends, ends[1:], ends[2:], ends[3:]):
        far = max(math.hypot(*(c - b)), 1.0); h = far / 3      # as steep as its neighbors say, but never a loop between two that are near
        into, off = c - a, d - b; m0, m1 = into / max(math.hypot(*into), 1e-6) * h, off / max(math.hypot(*off), 1e-6) * h
        u = np.linspace(0, 1, max(int(far), 2), endpoint=False)[:, None]; out.append((1 - u) ** 3 * b + 3 * u * (1 - u) ** 2 * (b + m0) + 3 * u * u * (1 - u) * (c - m1) + u ** 3 * c)
    line = np.concatenate([*out, p[-1:]]); far = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(line, axis=0).T))]); at = np.linspace(0, far[-1], max(int(far[-1]), 2) + 1)
    return np.stack([np.interp(at, far, line[:, i]) for i in (0, 1)], 1)


@lru_cache(8)
def _around(points, box, q):
    """(px from the line, less than 0 above it; px along it) for the box of the page at q pixels for every px."""
    import cv2
    line = (curve(points) - box[:2]) * q; w, h = max(1, round((box[2] - box[0]) * q)), max(1, round((box[3] - box[1]) * q)); go = np.gradient(line, axis=0); go /= np.maximum(np.hypot(*go.T), 1e-6)[:, None]
    lo = np.minimum(line.min(0), 0).astype(int) - 2; size = np.maximum(line.max(0), (w, h)).astype(int) - lo + 3; r = max(1.0, max(size) / 2600); size = np.ceil(size / r).astype(int) + 1      # the line may lie partly out of the box
    x, y = ((line - lo) / r).astype(int).T; far = np.ones((size[1], size[0]), np.uint8); far[y, x] = 0; at = np.zeros(far.shape, np.int32); at[y, x] = np.arange(len(line))
    _, near = cv2.distanceTransformWithLabels(far, cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL); own = np.zeros(near.max() + 1, np.int32); own[near[y, x]] = at[y, x]
    gx, gy = np.arange(w) + 0.5, np.arange(h)[:, None] + 0.5; i = own[near[((gy - lo[1]) / r).astype(int), ((gx - lo[0]) / r).astype(int)]]
    for step in (6, 2, 1):      # the map is a little rough, one of its neighbors may be nearer
        tries = [np.clip(i + v * step, 0, len(line) - 1) for v in (-2, -1, 0, 1, 2)]; d = np.stack([(line[j, 0] - gx) ** 2 + (line[j, 1] - gy) ** 2 for j in tries]); i = np.take_along_axis(np.stack(tries), d.argmin(0)[None], 0)[0]
    dx, dy = gx - line[i, 0], gy - line[i, 1]; along = dx * go[i, 0] + dy * go[i, 1]; side = dy * go[i, 0] - dx * go[i, 1]; inside = (i > 0) & (i < len(line) - 1)
    out = np.where(inside, np.copysign(np.hypot(dx, dy), side), side)      # past an end it is cut off straight
    return (out / q).astype(np.float32), ((i + along * ~inside) / q).astype(np.float32), len(line) / q


class Ribbon(MovingSprite):
    """The picture of a ribbon at any second of its layer; it has only the part of the frame where it can be."""
    ROOM = 60      # px over the border of the frame, for a layer that moves a little

    def __init__(self, spec, canvas, clock, start, end):
        self.k = k = setting("ribbon", spec.get("ribbon")); W, H = canvas; self.beat = Beat(clock, start); self.end = end; self.cs = _colors(k, COLORS)
        self.at_ = x, y = tuple(spec.get("position") or (W / 2, H / 2)); self.w = w = k("width"); self.floor = k("below") == "the last color"; self.lift = k("swing") * min(w * 0.12, 40)
        self.points = None; line = (spec.get("ribbon") or {}).get("points") if k("line") == "through points" else None
        if line and curve(line) is not None:
            self.points = tuple((float(a + x - W / 2), float(b + y - H / 2)) for a, b in line)
            if self.floor: a, *_, b = sorted(self.points); self.points = ((min(a[0], 0) - W, a[1]), *(self.points if self.points[0][0] <= self.points[-1][0] else self.points[::-1]), (max(b[0], W) + W, b[1]))      # a floor has no ends
        self.high = k("height") * (1 + 0.6 * k("swing")) if k("line") == "wave" else 0.0; a = 0.0 if self.points or k("line") == "through points" else math.radians(k("tilt")); self.co, self.si = math.cos(a), math.sin(a)
        rises = "from below" in (k("comes"), k("goes")); r = self.ROOM; self.away = H + r + w + self.high - min(y, H) if not self.points else H + r + w - min(min(q[1] for q in self.points), H)
        frame = (-r, -r - (self.away if rises else 0), W + r, H + r + self.lift)
        if self.points: c = curve(self.points); lo, hi = c.min(0) - w / 2 - 2, c.max(0) + w / 2 + 2
        else:
            far = 2 * math.hypot(W, H) + math.hypot(x - W / 2, y - H / 2); e = w / 2 + self.high + 2; c = np.array([(x + u * self.co - v * self.si, y + u * self.si + v * self.co) for u in (-far, far) for v in (-e, e)]); lo, hi = c.min(0), c.max(0)
        if self.floor: hi[1] = frame[3]; lo[0], hi[0] = (min(lo[0], frame[0]), max(hi[0], frame[2])) if self.si else (lo[0], hi[0])
        b = [max(lo[0], frame[0]), max(lo[1], frame[1]), min(hi[0], frame[2]), min(hi[1], frame[3])]; b = [math.floor(b[0]), math.floor(b[1]), math.ceil(b[2]), math.ceil(b[3])]
        if b[2] <= b[0] or b[3] <= b[1]: b = [0, 0, 2, 2]      # it lies out of the frame
        self.box = tuple(b); super().__init__((b[2] - b[0], b[3] - b[1]), (x - b[0], y - b[1]), (x, y)); self.at(0.0, True)

    def coming(self, t):
        """(how, 0..1 how much of it is there, does it go)."""
        k = self.k
        if k("comes") != "at once" and t < k("comes_in"): return k("comes"), min(max(t / k("comes_in"), 0.0), 1.0), False
        if k("goes") != "at once" and self.end is not None and t > self.end - k("goes_in"): return k("goes"), min(max((self.end - t) / k("goes_in"), 0.0), 1.0), True
        return "", 1.0, False

    def maps(self, t, q, rest):
        """(px from the middle of the ribbon, px along it from the left, how far that goes, how steep it is) for its box."""
        if self.points: return *_around(self.points, self.box, q), 1.0
        k = self.k; x0, y0, x1, y1 = self.box; w, h = max(1, round((x1 - x0) * q)), max(1, round((y1 - y0) * q)); x = ((np.arange(w) + 0.5) / q + x0 - self.at_[0]).astype(np.float32); y = ((np.arange(h) + 0.5) / q + y0 - self.at_[1]).astype(np.float32)[:, None]
        u = x * self.co + y * self.si if self.si else x[None]; v = y * self.co - x * self.si if self.si else y; steep = 1.0
        ends = [(a - self.at_[0]) * self.co + (b - self.at_[1]) * self.si for a in (x0, x1) for b in (y0, y1)]; far = max(ends) - min(ends)
        if k("line") == "wave" and k("height") > 0:
            high = k("height") * (1 + (0 if rest else 0.6 * k("swing") * self.beat.hit(t))); go = 0.0 if rest or k("runs") == "stands" else self.beat.rounds(t, k) * (1 if k("runs") == "right" else -1)
            turn = 2 * np.pi * (u / k("length") - go % 1.0); v = v - high * np.sin(turn); steep = 1 / np.sqrt(1 + (high * 2 * np.pi / k("length") * np.cos(turn)) ** 2)
        return np.broadcast_to(v, (h, w)), np.broadcast_to(u - min(ends), (h, w)), far, steep

    def at(self, t, rest=False):
        q = min(detail() * max(sharp(), zoom()), 3.0); x, y = self.at_; how, p, going = ("", 1.0, False) if rest else self.coming(t)
        self.pos = (x, y + (0 if rest else -self.lift * self.beat.hit(t)) + (self.away * (1 - p) ** 2 if how == "from below" else 0))
        out, along, far, steep = self.maps(t, q, rest); g = q * steep; n = len(self.cs); one = self.w / n; seen = [np.clip((out + self.w / 2 - one * i) * g + 0.5, 0, 1) for i in range(n + (not self.floor))]
        cut = 1.0 if self.points is None else np.clip(np.minimum(along, far - along) * q + 0.5, 0, 1)
        if how == "from the side":
            front = far * (p * (2 - p) if not going else (1 - p) ** 2); left = (self.k("from") == "left") != going      # which side of the front is there
            if self.k("from") == "right": front = far - front
            cut = cut * np.clip(((front - along) if left else (along - front)) * q + 0.5, 0, 1)
        parts = [((seen[i] - (seen[i + 1] if i + 1 < len(seen) else 0)) * cut, c) for i, c in enumerate(self.cs) if c]
        self.show(_picture(parts) if parts else Image.new("RGBA", out.shape[::-1]))


# ---------- the stripes ----------

class Stripes:
    """A fill for a shape: .frame(t, size) -> RGBA of the full rectangle, over the color of the shape."""
    FINE = 8      # steps of a pixel

    def __init__(self, given, size, ground, clock, start): self.k = setting("stripes", given); self.size, self.ground, self.beat = size, rgba(ground), Beat(clock, start); self.cs = _colors(self.k, SCHEMA["stripes"]["colors"].default); self._maps = {}

    @property
    def runs(self): return self.k("runs") != "stands"

    def _made(self, size):
        """(the colors of one round in fine steps, where in it every pixel is)."""
        if size not in self._maps:
            q = size[0] / self.size[0]; f = self.FINE; one = max(int(round(self.k("width") * q * f)), 1); n = len(self.cs) * one; a = math.radians(self.k("tilt")); ground = np.float32(self.ground) / 255
            row = np.stack([np.float32([*(v / 255 for v in c), 1.0]) if c else ground for c in self.cs]); row = np.repeat(np.concatenate([row[:, :3] * row[:, 3:], row[:, 3:]], 1), one, 0); m = min(f, n)
            total = np.cumsum(np.concatenate([row, row[:m]]), 0); row = np.roll((total[m:] - total[:-m]) / m, m // 2 + 1, 0); row[:, :3] /= np.maximum(row[:, 3:], 1e-4)      # soft over one pixel
            w, h = size; x, y = (np.arange(w) + 0.5 - w / 2) * f, (np.arange(h)[:, None] + 0.5 - h / 2) * f; at = np.floor((y * math.cos(a) - x * math.sin(a)) % n).astype(np.int32) % n
            if len(self._maps) > 2: self._maps.clear()
            self._maps[size] = (np.clip(row * 255 + 0.5, 0, 255).astype(np.uint8), at)
        return self._maps[size]

    def frame(self, t, size, rest=False):
        row, at = self._made(tuple(size)); go = 0.0 if rest or not self.runs else self.beat.rounds(max(t, 0.0), self.k) * (1 if self.k("runs") == "forward" else -1)
        return Image.fromarray(np.roll(row, int(round(go % 1.0 * len(row))), 0)[at], "RGBA")


class Filled(MovingSprite):
    """A shape whose stripes run, with its edge."""
    def __init__(self, stripes, mask, made, pivot, pos):
        self.stripes, self.mask, self.made = stripes, mask, made; p = made.pad if made else 0; super().__init__((mask.width + 2 * p, mask.height + 2 * p), pivot, pos); self.at(0.0, True)

    def at(self, t, rest=False):
        q = min(detail(), 1.0); w, h = self.mask.size; size = (max(1, round(w * q)), max(1, round(h * q))); im = self.stripes.frame(t, size, rest)
        if size not in (small := self.__dict__.setdefault("_masks", {})): small[size] = self.mask if size == self.mask.size else self.mask.resize(size, Image.BILINEAR)
        im.putalpha(small[size] if self.stripes.ground[3] == 255 or all(self.stripes.cs) else _both(im, small[size])); self.show(self.made.put(im) if self.made else im)


def _both(im, mask):
    from PIL import ImageChops
    return ImageChops.multiply(im.getchannel("A"), mask)
