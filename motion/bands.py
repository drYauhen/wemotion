"""A frame made of colored bands (motion/edges/bands.py): how it comes, what it does while it stands, how it goes, and how its bands
grow into rings over the whole screen and land as the frame of what comes next (the transition `bands`).

    - type: video
      edge: {kind: bands, params: {colors: "#2C8C8A #FFF6E2 #F3A92B #EE6B2D #E8567F #5B2333", width: 96, comes: drawn, stands: turning, goes: in pieces}}
    - type: slide                      # starts where the video ends
      transition: {preset: bands, duration: 1.8}

Everything is read from two maps of the form, made once: `out`, px from the outline (less than 0 inside), and `way`, 0..1 around it, from
its lowest point. A band is what lies between two values of `out`, a piece of it between two of `way`; so any form has them, a circle, a
heart, a figure that was cut out, and they are drawn anew at the size they are seen at. Between two frames the rings pass from one
form into the other because their maps do.
A picture, a clip, an SVG, a shape or a slide has bands that move (`Around`). Panels, torn pieces, strips and cut-out figures that move
get them as a still edge. The same settings always give the same picture."""
import math, re
from functools import cached_property, lru_cache
import numpy as np
from PIL import Image, ImageChops
from .graphics import Sprite, mul, rgba
from .presets import P
from .rand import rng

SUNSET = "#2C8C8A #FFF6E2 #F3A92B #EE6B2D #E8567F #5B2333"
WAYS = ["at once", "drawn", "from the middle", "in pieces", "as a ribbon"]
SETTLE = 0.4      # so long before the transition takes them over they come to rest, s
TRANSITION = {
    "covered": P(0.5, 0.2, 0.8, "When the screen is full of rings, part of the time", label="Full at, part of the time"),
    "rounds": P(1, 1, 4, "How many times the colors are repeated over the screen", label="Colors over the screen, times"),
    "lands": P("on the next frame", choices=["on the next frame", "nowhere"], doc="On the next frame: the rings become the frame of bands of what comes, if it has one; else they run out over the border", label="The rings land"),
    "colors": P("", doc="Other colors than those of the frame before it", label="Colors", kind="colors")}


def parse(text):
    """The colors, from the picture outwards. `none` is a band the ground is seen through."""
    return [None if c == "none" else c for c in re.findall(r"#[0-9A-Fa-f]{6}\b|#[0-9A-Fa-f]{3}\b|\bnone\b", str(text or ""))][:24]


def _soft(v): v = min(max(v, 0.0), 1.0); return v * v * (3 - 2 * v)
def _late(v): v = min(max(v, 0.0), 1.0); return 1 - (1 - v) ** 3
def _part(v, a, b): return min(max((v - a) / (b - a), 0.0), 1.0)
def _mix(a, b, k): return a + (b - a) * k


# ---------- the maps of a form ----------

class Field:
    """out: px from the outline, less than 0 inside, `pad` px larger than the form on every side. way: 0..1 around it, against the clock from its lowest point."""
    def __init__(self, depth, pad, middle, soft):
        import cv2
        self.out, self.pad, self.middle, self.soft = -depth.astype(np.float32), pad, middle, soft; self.deep = max(float(depth.max()), 1.0); self._way = None; self.cv2 = cv2

    def _curves(self, soft):
        """The line in the middle of the bands, each part closed and going right from its lowest point. Its corners are always a little round, else a whole corner would be one point of the way."""
        cv2 = self.cv2; on = (self.out < self.middle).astype(np.uint8)
        if not on.any(): on = (self.out < -self.deep * 0.5).astype(np.uint8)
        cs, _ = cv2.findContours(cv2.copyMakeBorder(on, 1, 1, 1, 1, cv2.BORDER_CONSTANT), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE); big = max(map(len, cs), default=0); out = []
        for c in cs:
            if len(c) < max(big * 0.1, 8): continue
            c = c[:, 0].astype(float) - 0.5; n = len(c); r = min(soft, n / 12); g = np.exp(-0.5 * (np.minimum(np.arange(n), n - np.arange(n)) / max(r, 2.0)) ** 2)
            c = np.stack([np.fft.ifft(np.fft.fft(c[:, i]) * np.fft.fft(g / g.sum())).real for i in (0, 1)], 1)
            if np.sum(c[:, 0] * np.roll(c[:, 1], -1) - np.roll(c[:, 0], -1) * c[:, 1]) > 0: c = c[::-1]
            low = np.nonzero(c[:, 1] > c[:, 1].max() - 1.0)[0]; c = np.roll(c, -int(low[np.argmin(np.abs(c[low, 0] - c[low, 0].mean()))]), 0)
            far = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(np.concatenate([c, c[:1]]), axis=0).T))]); at = np.linspace(0, far[-1], max(int(far[-1]), 16) + 1)[:-1]; e = np.concatenate([c, c[:1]])
            out.append(np.stack([np.interp(at, far, e[:, 0]), np.interp(at, far, e[:, 1])], 1))
        return out or [np.array([[0.0, 0], [1, 0], [1, 1]])]

    @property
    def way(self):
        """(cos, sin) of the way as an angle, so that it can be read between two pixels also where it begins anew."""
        if self._way is None:
            cv2 = self.cv2; H, W = self.out.shape; line = np.ones((H, W), np.uint8); self.curves = self._curves(self.soft); at = np.zeros((H, W), np.int32); pts = np.concatenate(self.curves)
            part = np.concatenate([np.arange(len(c)) / len(c) for c in self.curves]); long = np.concatenate([np.full(len(c), float(len(c))) for c in self.curves]); go = np.concatenate([np.roll(c, -1, 0) - np.roll(c, 1, 0) for c in self.curves])
            go /= np.maximum(np.hypot(*go.T), 1e-6)[:, None]; x, y = np.clip(pts[:, 0].astype(int), 0, W - 1), np.clip(pts[:, 1].astype(int), 0, H - 1); line[y, x] = 0; at[y, x] = np.arange(len(pts))
            _, near = cv2.distanceTransformWithLabels(line, cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL); which = np.zeros(near.max() + 1, np.int32); which[near[y, x]] = at[y, x]; i = which[near]
            i = i[::2, ::2]; gx, gy = np.arange(0, W, 2) + 0.5, np.arange(0, H, 2)[:, None] + 0.5; i, _ = _nearest(pts, i, gx, gy, (40, 8, 2, 1)); more = np.clip((gx - pts[i, 0]) * go[i, 0] + (gy - pts[i, 1]) * go[i, 1], -1.5, 1.5); a = (part[i] + more / long[i]) * 2 * np.pi
            full = lambda v: cv2.warpAffine(v.astype(np.float32), np.float32([[2, 0, 0], [0, 2, 0]]), (W, H), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE); self._way = full(np.cos(a)), full(np.sin(a))
        return self._way

    @cached_property
    def exact(self): return np.concatenate(self._curves(2.0))      # the same with its corners

    @property
    def line(self): self.way; return self.curves[0]      # the longest matters: ribbons and pieces go by it

    @property
    def long(self): return float(len(self.line))

    def point(self, u, off=0.0):
        """The point at the way `u`, `off` px further out than the middle of the bands; px of the form."""
        c = self.line; n = len(c); i = int(u % 1.0 * n) % n; a, b = c[(i + 3) % n] - c[i - 3]; q = math.hypot(a, b) or 1.0; return c[i][0] - b / q * off - self.pad, c[i][1] + a / q * off - self.pad

    def seen(self, m, box, way=False):
        """The maps as they lie on the page: m from the form to the page, box: the part of the page (x0, y0, x1, y1)."""
        cv2 = self.cv2; x0, y0, x1, y1 = box; q = mul(m, (1, 0, -self.pad, 0, 1, -self.pad)); at = np.float32([[q[0], q[1], q[2] - x0 + (q[0] + q[1] - 1) / 2], [q[3], q[4], q[5] - y0 + (q[3] + q[4] - 1) / 2]])
        take = lambda a, far: cv2.warpAffine(a, at, (x1 - x0, y1 - y0), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_CONSTANT, borderValue=far)
        return take(self.out, 1e6), *([take(a, 0) for a in self.way] if way else ())


def _precise(mask):
    """px to the outline, more than 0 inside. The quick way of paper.sdf makes rings with corners."""
    import cv2
    h, w = mask.shape; q = 4 if w * h < 5e5 else 3 if w * h < 1.5e6 else 2      # finer than a pixel, else a large circle has corners too
    b = (cv2.resize(mask, (w * q, h * q), interpolation=cv2.INTER_LINEAR) > 127).astype(np.uint8); far = lambda a: cv2.distanceTransform(a, cv2.DIST_L2, cv2.DIST_MASK_PRECISE); d = far(b) - far(1 - b); d -= 0.5 * np.sign(d)
    return cv2.resize(d, (w, h), interpolation=cv2.INTER_AREA) / q


def _nearest(c, own, x, y, steps):
    """own: roughly which point of the line c is the nearest to each x, y; (which it is, how far squared), one of its neighbors may be nearer still."""
    for step in steps:
        near = [(own + v * step) % len(c) for v in range(-6, 7)]; d = np.stack([(c[i, 0] - x) ** 2 + (c[i, 1] - y) ** 2 for i in near]); best = d.argmin(0)[None]; own = np.take_along_axis(np.stack(near), best, 0)[0]
    return own, np.take_along_axis(d, best, 0)[0]


@lru_cache(24)
def _field(mask, size, width, side, radius):
    """mask: its bytes, or None for the full rectangle."""
    from . import edges
    pad = math.ceil(width if side == "around" else 0) + 4; whole = mask is None
    a = np.full(size[::-1], 255, np.uint8) if whole else np.frombuffer(mask, np.uint8).reshape(size[::-1]); shape = edges.Shape(np.pad(a, pad), pad, whole)
    if whole: d = shape.round_depth(radius)
    else:
        import cv2
        d = _precise(shape.mask); d = cv2.GaussianBlur((edges.Shape(shape.mask, pad, False, d).round_depth(radius) if radius else d).astype(np.float32), (0, 0), 1.2)
    return Field(d, pad, width / 2 if side == "around" else -width / 2, width * 0.5)


# ---------- drawing ----------

def cover(out, rings, way=None, long=1.0):
    """Premultiplied RGBA (n, 4) 0..1. out: px of the page from the outline, one row; rings: [(from, to, color, show)] in the same px, from the picture outwards, none
    over another. show(way, long): how much is seen of it there, long: px once around."""
    got = np.zeros((len(out), 4), np.float32)
    for lo, hi, color, show in rings:
        if color is None or hi - lo < 1e-3: continue
        on = np.nonzero((out > lo - 0.5) & (out < hi + 0.5))[0]
        if not len(on): continue
        d = out[on]; part = np.clip(d - lo + 0.5, 0, 1) - np.clip(d - hi + 0.5, 0, 1)
        if show: part = part * show(way[on], long)
        got[on] += part[:, None] * np.float32([*(v / 255 for v in rgba(color)[:3]), 1.0])
    return got


def _lay(canvas, got, on, box, alpha):
    """`got` onto the page, for the pixels `on` of the box."""
    w, h = box[2] - box[0], box[3] - box[1]; a = got[:, 3:]; px = np.zeros((h * w, 4), np.uint8)
    px[on] = np.concatenate([np.clip(got[:, :3] / np.maximum(a, 1e-4), 0, 1), np.clip(a * alpha, 0, 1)], 1) * 255 + 0.5
    canvas.alpha_composite(Image.fromarray(px.reshape(h, w, 4), "RGBA"), box[:2])


def _box(m, x0, y0, x1, y1, size):
    """The part of the page a box of the form can lie in, or None."""
    xs = [m[0] * u + m[1] * v + m[2] for u in (x0, x1) for v in (y0, y1)]; ys = [m[3] * u + m[4] * v + m[5] for u in (x0, x1) for v in (y0, y1)]
    b = max(math.floor(min(xs)) - 1, 0), max(math.floor(min(ys)) - 1, 0), min(math.ceil(max(xs)) + 1, size[0]), min(math.ceil(max(ys)) + 1, size[1]); return b if b[0] < b[2] and b[1] < b[3] else None


def _grow(m): return math.sqrt(abs(m[0] * m[4] - m[1] * m[3]))


def _ring_picture(canvas, field, m, rings, alpha, box=None):
    """rings in px of the form."""
    g = _grow(m); H, W = field.out.shape; p = field.pad; b = _box(m, *(box or (-p, -p, W - p, H - p)), canvas.size)
    if b is None or g < 1e-3 or not rings: return
    turned = any(r[3] for r in rings); maps = [a.ravel() for a in field.seen(m, b, turned)]; lo, hi = min(r[0] for r in rings) * g - 1, max(r[1] for r in rings) * g + 1
    out = maps[0] * g; on = np.nonzero((out > lo) & (out < hi))[0]
    if len(on): _lay(canvas, cover(out[on], [(a * g, z * g, c, s) for a, z, c, s in rings], np.arctan2(maps[2][on], maps[1][on]) / (2 * np.pi) % 1.0 if turned else None, field.long * g), on, b, alpha)


def _arc(a, z):
    """show: only the way from a to z."""
    if a <= 0 and z >= 1: return None
    if z <= a: return lambda u, long: np.zeros_like(u)
    return lambda u, long: np.clip(np.minimum((u - a) if a > 0 else 1e3, (z - u) if z < 1 else 1e3) * long + 0.5, 0, 1).astype(np.float32)


def _cuts(starts, ends, gap, turn):
    """show: the pieces between starts and ends, turned by `turn` of the way round; gap 0..1: how far the cuts are open."""
    more = (np.roll(starts, -1) + (np.arange(len(starts)) == len(starts) - 1) - ends) * (1 - gap) / 2
    a, z = starts - np.roll(more, 1), ends + more
    def show(u, long):
        if gap <= 1e-3: return np.ones_like(u)
        u = (u - turn - a[0]) % 1.0 + a[0]; i = np.clip(np.searchsorted(a, u, "right") - 1, 0, len(a) - 1); return np.clip(np.minimum(u - a[i], z[i] - u) * long + 0.5, 0, 1).astype(np.float32)
    return show


def _both(a, b): return a if b is None else b if a is None else lambda u, long: a(u, long) * b(u, long)


def still(shape, k, seed):
    """(share, sheet) for motion/edges/bands.py: the bands as a still edge."""
    w = k("width"); around = k("side") == "around"; cs = parse(k("colors")) or parse(SUNSET); n = len(cs); out = -(shape.depth if shape.framed else _precise(shape.mask)).astype(np.float32); show = [None] * n; way = None; long = 1.0; base = 0 if around else -w
    if k("pieces") >= 1:
        f = Field(-out, shape.pad, base + w / 2, w * 0.5); c, s = f.way; way = (np.arctan2(s, c) / (2 * np.pi) % 1.0).ravel(); long = f.long; show = [_cuts(*p, 1.0, 0.0) for p in _pieces(k, seed, n)]
    rings = [(base + w * i / n, base + w * (i + 1) / n, c, show[i]) for i, c in enumerate(cs)]
    a, z, *more = rings[0]; rings[0] = (a - 1, z, *more)
    if not around: a, z, *more = rings[-1]; rings[-1] = (a, z + 2, *more)      # no line of the picture beside it
    got = cover(out.ravel(), rings, way, long).reshape(*out.shape, 4); a = got[..., 3:]; px = np.concatenate([np.clip(got[..., :3] / np.maximum(a, 1e-4), 0, 1) * 255 + 0.5, np.where(a > 0, 255, 0)], 2).astype(np.uint8)
    return 1 - a[..., 0], Image.fromarray(px, "RGBA")


def _pieces(k, seed, n, least=0):
    """[(starts, ends)] of the pieces of every band, no two bands alike."""
    out = []
    for i in range(n):
        r = rng(seed, "bands", i); many = max(int(round(k("pieces"))) or least, 1); cut = np.cumsum([1 + (r.random() - 0.5) * 0.9 for _ in range(many)]); cut = np.concatenate([[0], cut / cut[-1]]) + r.random(); g = k("gap") * np.diff(cut) / 2
        out.append((cut[:-1] + g, cut[1:] - g))
    return out


# ---------- around a thing ----------

class Around:
    """The bands around one layer, at any second of it."""
    def __init__(self, spec, sprite, mask=None, clock=None, start=0.0, end=None):
        from . import edges, form
        self.k = k = edges.setting(spec["edge"]); w, h = self.size = tuple(sprite.pixels()[1]); o = spec.get("outline") or {}; grow = float(spec.get("scale", 1.0)) if spec["type"] == "slide" else 1.0
        self.w, self.seed = k("width") * grow, int(spec["edge"].get("seed", 1)); self.colors = parse(k("colors")) or parse(SUNSET); a = None; self.radius = k("radius") * grow
        cut = form.cut_out(o, (w, h)); self.trims = cut is not None and spec["type"] == "slide"
        if cut is not None: a = np.asarray(cut)
        elif o.get("mask") == "points" and len(o.get("points") or []) >= 3:
            import cv2
            a = np.zeros((h, w), np.uint8); cv2.fillPoly(a, [np.round(np.array(o["points"], float) * (w, h)).astype(np.int32)], 255)
        elif spec["type"] not in ("slide", "video"):
            a = np.asarray(mask or sprite.img.getchannel("A"))      # mask: the form of a shape, which may be empty
            if a.min() > 250: a = None
        self.form = None if a is None else a.tobytes(); self.base = 0.0 if k("side") == "around" else -self.w
        self.clock, self.start, self.end = clock, start, None if end is None else end - start
        self.until = None      # from this second of the layer on the transition draws them
        self.since = None      # before it they are those of the transition that brings them

    @property
    def field(self): return _field(self.form, self.size, self.w, self.k("side"), self.radius)

    # ---------- when ----------
    def coming(self, t): return 1.0 if self.since is not None or self.k("comes") == "at once" else min(max(t / self.k("comes_in"), 0.0), 1.0)

    def going(self, t):
        """0..1, how far it is gone."""
        if self.until is not None or self.end is None or self.k("goes") == "at once": return 0.0
        long = min(self.k("goes_in"), self.end); return min(max((t - self.end + long) / long, 0.0), 1.0)

    def count(self, t):
        """How far it has moved while it stands: beats, or half seconds; begins with 0 when it is there."""
        begin = self.since if self.since is not None else 0.0 if self.k("comes") == "at once" or self.k("stands") == "turning" else self.k("comes_in"); song = self.clock and self.clock.count(self.start + t); pace = self.k("speed")
        def at(t):
            if self.k("moves") == "evenly": return max(t - begin, 0.0) * 2 * pace
            if song is None: b = (t - begin) * 2
            else: b = self.clock.count(self.start + t) - math.ceil(self.clock.count(self.start + begin) - 1e-6)
            if b < 0: return 0.0
            b *= pace; return math.floor(b) + _soft((b % 1.0) / min(0.5 * pace, 1.0))
        if self.until is None or t < self.until - SETTLE: return at(t)
        a = at(self.until - SETTLE); return _mix(a, math.ceil(a), _soft((t - self.until + SETTLE) / SETTLE))      # to rest, on a whole step

    # ---------- what ----------
    def rings(self, t, rest=False):
        """[(from, to, color, turned pieces)] in px of the form while it simply stands."""
        n = len(self.colors); one = self.w / n; stands = "still" if rest else self.k("stands"); go = 0.0; shows = [None] * n
        if stands == "running colors": go = self.count(t)
        j, part = math.floor(go), go % 1.0; out = []
        if stands == "turning" or self.k("pieces") >= 1:
            way = 0.0 if stands != "turning" else self.count(t) / 16; open_ = 1.0 if self.k("pieces") >= 1 else _soft(t / 0.5) if self.since is None else _soft((t - self.since) / 0.5)
            if self.until is not None: open_ *= _soft((self.until - t) / SETTLE)
            if self.since is not None and self.k("pieces") >= 1: open_ *= _soft((t - self.since) / 0.5)
            shows = [_cuts(a, z, open_, way * (1 if i % 2 else -1) * (0.75 + 0.5 * rng(self.seed, "pace", i).random())) for i, (a, z) in enumerate(_pieces(self.k, self.seed, n, 5))]
        for i in range(-1 if part > 1e-4 else 0, n):      # one is born beside the picture while the outermost goes
            a, z = max((i + part) * one, 0.0), min((i + 1 + part) * one, self.w); out.append((self.base + a, self.base + z, self.colors[(i - j) % n], shows[max(i, 0)]))
        return self._over(out)

    def _over(self, rings):
        """The innermost lies over the last pixels of the picture, no light line is left between them."""
        a, z, *more = rings[0]; rings[0] = (a - 1.0, z, *more)
        if self.base < 0: a, z, *more = rings[-1]; rings[-1] = (a, z + 1.5, *more)
        return rings

    def at_the_end(self):
        """Their colors, from the picture outwards, when the transition takes them over."""
        n = len(self.colors); j = int(round(self.count(self.until))) if self.k("stands") == "running colors" else 0; return [self.colors[(i - j) % n] for i in range(n)]

    def opening(self, t, rest=False):
        """The picture is seen up to so many px from its outline; None: all of it."""
        end = 0.0 if self.radius or self.trims else None
        if rest or self.k("picture") == "is always there": return end
        c, g = self.coming(t), self.going(t); deep = self.field.deep
        if c < 1: return self._borders(c)[0] if self.k("comes") == "from the middle" else _mix(-deep - 2, 0.0, _soft(_part(c, 0.35, 1.0)))
        if g > 0: return self._borders(1 - g)[0] if self.k("goes") == "from the middle" else _mix(0.0, -deep - 2, _soft(_part(g, 0.0, 0.6)))
        return end

    def _borders(self, p):
        """Where the bands meet while they open from the middle: the outermost goes first."""
        n = len(self.colors); return [_mix(-self.field.deep - 2, self.base + self.w * i / n, _late(_part(p, 0.4 * (1 - i / n), 0.6 + 0.4 * (1 - i / n)))) for i in range(n + 1)]

    def veil(self, sprite, t, rest=False):
        """The picture of the layer as far as it is open."""
        upto = self.opening(t, rest)
        if upto is None: return sprite
        f = self.field; p = f.pad; img, size = sprite.pixels(); m = Image.fromarray((np.clip(upto - f.out[p:-p, p:-p] + 0.5, 0, 1) * 255).astype(np.uint8))
        if m.size != img.size: m = m.resize(img.size, Image.BILINEAR)
        img = img.convert("RGBA") if img.mode != "RGBA" else img.copy(); img.putalpha(ImageChops.multiply(img.getchannel("A"), m)); return _Seen(img, size, sprite)

    def draw(self, canvas, t, m, alpha, rest):
        if not rest and (self.until is not None and t >= self.until - 1e-6 or self.since is not None and t < self.since - 1e-6): return
        c, g = (1.0, 0.0) if rest else (self.coming(t), self.going(t)); how, p = (self.k("comes"), c) if c < 1 else (self.k("goes"), 1 - g); going = c >= 1; rings = self.rings(t, rest)
        if p >= 1: return _ring_picture(canvas, self.field, m, rings, alpha)
        if p <= 0: return
        if how == "drawn":
            n = len(rings); lag = 0.35 / max(n, 1); draw = lambda i: _part(p if not going else 1 - p, lag * i, 0.65 + lag * i)
            arcs = [(_soft(draw(i)), 1.0) if going else (0.0, _soft(draw(i))) for i in range(n)]; _ring_picture(canvas, self.field, m, [(a, z, col, _both(s, _arc(*arc))) for (a, z, col, s), arc in zip(rings, arcs) if arc[1] > arc[0]], alpha)
        elif how == "from the middle":
            b = self._borders(p); _ring_picture(canvas, self.field, m, [(max(b[i] - (i == 0), -self.field.deep - 2), b[i + 1], col, None) for i, col in enumerate(self.colors)], alpha)
        elif how == "in pieces": self._apart(canvas, t, m, alpha, p, going)
        else: self._ribbon(canvas, m, alpha, p, going, rings)

    def _apart(self, canvas, t, m, alpha, p, going):
        """Every band breaks into pieces, they fly off or come together."""
        f = self.field; n = len(self.colors); one = self.w / n; far = 1.15 * math.hypot(*canvas.size) / max(_grow(m), 1e-3); cx, cy = self.size[0] / 2, self.size[1] / 2
        for i, (starts, ends) in enumerate(_pieces(self.k, self.seed, n, 6)):
            if self.colors[i] is None: continue
            if self.k("pieces") < 1: more = (np.roll(starts, -1) + (np.arange(len(starts)) == len(starts) - 1) - ends) / 2; starts, ends = starts - np.roll(more, 1), ends + more
            lo, hi = self.base + one * i, self.base + one * (i + 1); off = (lo + hi) / 2 - f.middle
            turn = self.count(t) / 16 * (1 if i % 2 else -1) * (0.75 + 0.5 * rng(self.seed, "pace", i).random()) if self.k("stands") == "turning" else 0.0
            for j, (a, z) in enumerate(zip(starts + turn, ends + turn)):
                r = rng(self.seed, "fly", i, j); dice = [r.random() for _ in range(5)]; late = 0.3 * dice[0]; q = _part(1 - p, late, 0.7 + late); go = q ** 1.7 if going else 1 - _late(1 - q)
                if go >= 0.999: continue
                x, y = f.point((a + z) / 2, off); way = math.atan2(y - cy, x - cx) + (dice[1] - 0.5) * 0.8; run = go * far * (0.75 + 0.5 * dice[2]); s = 1 - 0.35 * go; spin = go * (dice[3] - 0.5) * 9
                co, si = math.cos(spin) * s, math.sin(spin) * s; dx, dy = x + math.cos(way) * run, y + math.sin(way) * run + (0.12 * far * q * q if going else 0.0)
                pts = [f.point(u, off + e) for u in np.linspace(a, z, 9) for e in (-one / 2, one / 2)]; room = one * 0.6 + 4; b = (min(v[0] for v in pts) - room, min(v[1] for v in pts) - room, max(v[0] for v in pts) + room, max(v[1] for v in pts) + room)
                by = a // 1.0; show = (lambda u, long, a=a - by, z=z - by: np.clip(np.maximum(np.minimum(u - a, z - u), np.minimum(u + 1 - a, z - u - 1)) * long + 0.5, 0, 1).astype(np.float32)); show = show if z - a < 0.999 else None
                _ring_picture(canvas, f, mul(m, (co, -si, dx - co * x + si * y, si, co, dy - si * x - co * y)), [(lo, hi, self.colors[i], show)], alpha, b)

    def _ribbon(self, canvas, m, alpha, p, going, rings):
        """They are one ribbon that comes along the ground, goes round and closes, or runs on and away."""
        f = self.field; L = f.long; x0 = f.point(0.0)[0]; ground = float(f.exact[:, 1].max()) - f.pad - f.middle; g = _grow(m); left = self.k("from") == "left"; X = 1.02 * math.hypot(*canvas.size) / max(g, 1e-3)
        if going: tail = (1 - p) ** 1.5 * (L + X); lines = (max(tail, L) - L, tail); arc = (tail / L, 1.0)
        else: front = -X + (L + X) * (1 - (1 - p) ** 1.6); lines = (front - L, min(front, 0.0)); arc = (0.0, front / L)
        a, z = max(lines[0], -X), min(lines[1], X); a, z = a - 2 * (going and a == 0 < z), z + 2 * (not going and z == 0 > a); flip = 1 if left else -1
        if z > a:
            lo, hi = rings[0][0], rings[-1][1]; xs = sorted((x0 + flip * a, x0 + flip * z)); b = _box(m, xs[0], ground + lo - 1, xs[1], ground + hi + 1, canvas.size)
            if b:
                det = m[0] * m[4] - m[1] * m[3]; u, v = np.arange(b[0], b[2]) + 0.5 - m[2], np.arange(b[1], b[3])[:, None] + 0.5 - m[5]; x, y = (m[4] * u - m[1] * v) / det, (m[0] * v - m[3] * u) / det; out = ((y - ground) * g).ravel().astype(np.float32); along = np.clip(np.minimum(x - xs[0], xs[1] - x) * g + 0.5, 0, 1).ravel()
                on = np.nonzero((out > lo * g - 1) & (out < hi * g + 1) & (along > 0))[0]
                if len(on): _lay(canvas, cover(out[on], [(r[0] * g, r[1] * g, r[2], None) for r in rings]) * along[on, None].astype(np.float32), on, b, alpha)
        if arc[1] > 0 and arc[0] < 1:
            if not left: arc = (1 - arc[1], 1 - arc[0])
            _ring_picture(canvas, f, m, [(a, z, col, _both(s, _arc(*arc))) for a, z, col, s in rings], alpha)


class _Seen(Sprite):
    """A picture that is open only in part, with as many pixels as it was drawn with."""
    def __init__(self, img, size, of): super().__init__(img, of.pivot, of.pos); self._small, self._size = img, size
    @property
    def img(self): return self._small if self._small.size == tuple(self._size) else self._small.resize([max(1, round(v)) for v in self._size], Image.BILINEAR)
    @img.setter
    def img(self, v): self._small = v
    def pixels(self): return self._small, self._size


# ---------- over everything ----------

def moments(k): c = min(max(float(k.get("covered", TRANSITION["covered"].default)), 0.2), 0.8); return c, c


def hand_over(b):
    """The transition of layer b draws the bands of the frame before it from its start on, and those of the frame it brings until it is over."""
    from . import filler, transitions
    for a in b.after_whom + b.beside:
        for l, s in filler.within(a, b.start - a.start - 1e-3):
            if l.bands: l.bands.until = s + 1e-3
    if (b.spec["transition"].get("params") or {}).get("lands") == "nowhere": return
    d = transitions.length(b.spec["transition"])
    for l, s in filler.within(b, d):
        if l.bands and _there(l, s): l.bands.since = s; break      # only one can be the next


def _there(l, s): return s >= 0 and (l.end is None or s < l.end - l.start)


def _first(layers, at, want):
    """(its Around, matrix to the page) of the first frame of bands in these layers that `want` says yes to."""
    from . import filler
    for a in layers:
        for l, m, _ in filler.own(a, at - a.start, "bands"):
            if want(l.bands): return l.bands, m
    return None


def _map(found, W, H, scale):
    """px of the page from the outline, for all of the page, and how deep the form is; without a frame it is the middle of the screen."""
    w, h = max(1, round(W * scale)), max(1, round(H * scale)); got = found and _spread(found[0].field, tuple(round(v, 4) for v in mul((scale, 0, 0, 0, scale, 0), found[1])), w, h)
    return got or (np.hypot(np.arange(w) + 0.5 - w / 2, np.arange(h)[:, None] + 0.5 - h / 2).astype(np.float32), 0.0)


@lru_cache(4)
def _spread(f, m, w, h):
    """The map of a form over all of a page, or None when nothing of it is near."""
    import cv2
    g = _grow(m); near = f.seen(m, (0, 0, w, h))[0]; q = 6; W, H = math.ceil(w / q) + 1, math.ceil(h / q) + 1; c = f.exact - f.pad; c = np.stack([m[0] * c[:, 0] + m[1] * c[:, 1] + m[2], m[3] * c[:, 0] + m[4] * c[:, 1] + m[5]], 1); room = 150
    i, j = np.floor(c / q).astype(int).T + room; on = (i >= 0) & (j >= 0) & (i < W + 2 * room) & (j < H + 2 * room)      # the form may lie partly out of the page
    if not on.any(): return None
    line = np.ones((H + 2 * room, W + 2 * room), np.uint8); at = np.zeros(line.shape, np.int32); line[j[on], i[on]] = 0; at[j[on], i[on]] = np.nonzero(on)[0]
    _, which = cv2.distanceTransformWithLabels(line, cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL); own = np.zeros(which.max() + 1, np.int32); own[which[j[on], i[on]]] = at[j[on], i[on]]; own = own[which[room:room + H, room:room + W]]
    x, y = np.arange(W) * q, np.arange(H)[:, None] * q
    _, far = _nearest(c, own, x, y, (max(round(18 / g), 1), max(round(3 / g), 1)))
    far = cv2.warpAffine((np.sqrt(far) + f.middle * g).astype(np.float32), np.float32([[q, 0, -0.5], [0, q, -0.5]]), (w, h), flags=cv2.INTER_LINEAR); lim = max(f.pad - 3, 1); k = np.clip((near - lim * 0.4) / (lim * 0.6), 0, 1)
    return np.where(near < lim, near * g * (1 - k) + np.maximum(far, 0) * k, far).astype(np.float32), f.deep * g


def _borders(found, n, scale):
    """Where the bands of a frame meet, px of the page; without a frame they have no width yet."""
    if not found: return [0.0] * (n + 1)
    b, g = found[0], _grow(found[1]) * scale; return [(b.base + b.w * i / n) * g for i in range(n + 1)]


def overgrow(canvas, b, p, size, scale):
    """The rings of the transition of layer b at p, over everything that is on the canvas."""
    k = b.spec["transition"].get("params") or {}; W, H = size
    if p >= 1: return
    full = moments(k)[0]; old = _first(b.after_whom + b.beside, b.start, lambda x: x.until is not None); new = _first([b], b.start, lambda x: x.since is not None)
    given, rounds = parse(k.get("colors")), max(int(round(float(k.get("rounds", 1)))), 1); two = list(new[0].colors) if new else []; one = old[0].at_the_end() if old else given or two or parse(SUNSET)
    same = one == two and rounds == 1 and (not old or not given)      # the very rings that went out land as the next frame; else those of the next one come from inside, and the others run out over the border
    inner = [] if same else two; others = (given or one) * (rounds if given and old else rounds - 1) + one; n, many = len(inner), len(inner) + len(others)
    from_, deep = _map(old, W, H, scale); turn = _soft(_part(p, full * 0.55, full + (1 - full) * 0.35)) if new else 0.0
    if turn > 0: to, d2 = _map(new, W, H, scale); out = from_ + (to - from_) * turn; deep = _mix(deep, d2, turn)
    else: out = from_
    far = float(out.max()) + 2; low = min(float(out.min()), -deep) - 2; wide = [_mix(low, far, i / many) for i in range(many + 1)]
    if p < full:
        q = _part(p, 0, full); e = 0.45 * q * q + 0.55 * _soft(q); first = _borders(old, len(one), scale); first = [first[0]] * (many - len(one)) + first; at = [_mix(x, y, e) for x, y in zip(first, wide)]; groups = [(at, inner + others)]
    else:
        q = _part(p, full, 1); land = 1 - (0.45 * (1 - q) ** 2 + 0.55 * _soft(1 - q)); go = 0.4 * q + 0.6 * _soft(q); groups = []
        if new: groups.append(([_mix(x, y, land) for x, y in zip(wide, _borders(new, len(two), scale))], two))
        if not same or not new: groups.append(([v + (far - low) * go for v in wide[n:]], others))
    if len(groups) > 1: z = groups[0][0][-1]; groups[1] = ([max(v, z) for v in groups[1][0]], others)      # none over another
    rings = [(at[i] - (1.0 if i == 0 else 0), at[i + 1], c or "#FFF6E2", None) for at, cs in groups for i, c in enumerate(cs)]
    w, h = canvas.size; out = out.ravel(); on = np.nonzero((out > rings[0][0] - 1) & (out < rings[-1][1] + 1))[0]
    if len(on): _lay(canvas, cover(out[on], rings), on, (0, 0, w, h), 1.0)
