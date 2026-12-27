"""Growing figures: a picture comes or goes through a hole in the shape of a figure, or of a whole scatter of them.

    in:         {preset: shapes, duration: 1.6, params: {figures: [star]}}
    out:        {preset: shapes, at: 4, params: {figures: [turtle, shark, starfish, jellyfish], count: 30, begin: from_left, rim: 8}}
    transition: {preset: shapes, params: {figures: [heart], count: 1}}

The figures pop up small and grow until nothing is left between them. Coming in, the picture is seen inside them; going out,
they are holes in it. Only the figures and their number are given, the map is made here: places spread evenly but not in line,
every figure used equally often, the same ones not next to each other, each turned a little and starting at a slightly
different time. The same settings always give the same map; another `seed` gives another one.

A figure is a file: motion/shapes/<name>.svg or <library>/Shapes/<name>.svg|png (the user's one wins). What is not transparent is
the figure; in a picture without transparency it is what is dark. Nothing here depends on the size in pixels: a map is made for a
box of height 1, so a small preview shows the same as the finished video."""
import glob, math, os, shutil
from functools import lru_cache
import numpy as np
from PIL import Image, ImageChops
from .graphics import Sprite, rgba
from .presets import P, enter
from .rand import rng

BUILTIN = os.path.join(os.path.dirname(os.path.abspath(__file__)), "shapes")
BEGIN = ["at_random", "from_center", "from_left", "from_right", "from_top", "from_bottom"]
PARAMS = {
    "figures": P(["star"], doc="names of figures of the library"),
    "count": P(24, 1, 200, "how many figures; 1 = a single one"),
    "x": P(0.5, 0.0, 1.0, "a single figure, or the center they begin from: part of the width"),
    "y": P(0.5, 0.0, 1.0, "the same, part of the height"),
    "size": P(1.0, 0.1, 3.0, "how large they are when they pop up"),
    "turn": P(14.0, 0.0, 180.0, "each is turned by up to this much", "deg"),
    "begin": P("at_random", choices=BEGIN, doc="which figures begin first"),
    "spread": P(0.35, 0.0, 0.8, "how much later the last one begins, part of the time"),
    "rim": P(0.0, 0.0, 80.0, "paper around the holes", "px"),
    "paper": P("#F4EFE4", doc="color of the paper"),
    "seed": P(1, 1, 9999, "another number, another map")}


# ---------- the library of figures ----------

def user_dir():
    d = os.environ.get("WEMOTION_SHAPES")
    if d: return d
    looks = os.environ.get("WEMOTION_LOOKS")
    return os.path.join(os.path.dirname(looks), "Shapes") if looks else None


def files():
    """{name: path}: the ready ones, then the user's."""
    out = {}
    for d in (BUILTIN, user_dir()):
        if not d: continue
        for p in sorted(glob.glob(os.path.join(glob.escape(d), "*"))):
            n, ext = os.path.splitext(os.path.basename(p))
            if ext.lower() in (".svg", ".png") and not n.startswith("."): out[n] = p
    return out


def picture(path, side, color="#000000"):
    """The figure as it is drawn in its file, its longer side `side` px. color: what `currentColor` in an SVG becomes."""
    if path.lower().endswith(".svg"):
        from . import svg
        with open(path, encoding="utf-8") as f: text = f.read()
        d = svg.SvgDoc(text); w, h = (max(v, 1.0) for v in d.size); k = side / max(w, h)
        return svg.renderer().render(text.replace("currentColor", color), (max(1, round(w * k)), max(1, round(h * k))))
    img = Image.open(path).convert("RGBA"); img.thumbnail((side, side), Image.LANCZOS); return img


def silhouette(img):
    """Where the figure is in its picture."""
    a = np.asarray(img.getchannel("A"))
    if a.min() > 250: a = 255 - np.asarray(img.convert("L"))   # nothing is transparent: the figure is what is dark
    return a


@lru_cache(maxsize=256)
def _measured(path, stamp):
    """(outlines around the point deepest inside the figure, of the size where the figure has the area of a circle of radius 1;
    that point and that radius in the picture, all parts of its width)."""
    import cv2
    img = picture(path, 640); m = cv2.copyMakeBorder((silhouette(img) > 127).astype(np.uint8), 3, 3, 3, 3, cv2.BORDER_CONSTANT)
    if m.sum() < 50: raise ValueError(f"{os.path.basename(path)}: no figure in it")
    d = cv2.distanceTransform(m, cv2.DIST_L2, 5); y, x = np.unravel_index(int(d.argmax()), d.shape); r = math.sqrt(m.sum() / math.pi)
    cs, _ = cv2.findContours(m, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE); big = max(map(cv2.contourArea, cs)); w = img.width
    return [(cv2.approxPolyDP(c, 0.7, True)[:, 0] - (x, y)) / r for c in cs if cv2.contourArea(c) >= big * 0.002], ((x - 2.5) / w, (y - 2.5) / w, r / w)


def outlines(path): return _measured(path, os.path.getmtime(path))[0]
def measure(path): return _measured(path, os.path.getmtime(path))[1]


@lru_cache(maxsize=256)
def _paint(path, stamp):
    """How a figure takes a color: "part" of it does, "all" of it (a dark silhouette), or a flat one when it is told to ("asked"), or "none"."""
    if path.lower().endswith(".svg"):
        with open(path, encoding="utf-8") as f:
            if "currentColor" in f.read(): return "part"
    im = picture(path, 96); a = np.asarray(im); px = a[a[..., 3] > 200][:, :3].astype(int)
    if a[..., 3].min() > 250: return "all"
    return "none" if not len(px) or np.ptp(px, axis=0).max() > 14 else "all" if px.max() < 40 else "asked"


def paint(path): return _paint(path, os.path.getmtime(path))


def listing():
    """For the app: every figure with its outlines, each a flat list x, y, x, y, ... from 0 to 1."""
    out = []; own = user_dir()
    for n, p in files().items():
        try: cs = outlines(p)
        except Exception: continue      # not a figure: a broken file in the user's folder
        a = np.concatenate(cs); lo, hi = a.min(0), a.max(0); k = (hi - lo).max(); shift = (1 - (hi - lo) / k) / 2
        out.append({"name": n, "path": p, "own": bool(own) and os.path.dirname(p) == own, "color": paint(p) != "none",
                    "outlines": [[round(float(v), 4) for v in ((c - lo) / k + shift).ravel()] for c in cs]})
    return out


def add(paths):
    """Copies files into the user's library; returns the names they have there."""
    d = user_dir()
    if not d: raise ValueError("no library folder")
    os.makedirs(d, exist_ok=True); names = []
    for p in paths:
        n, ext = os.path.splitext(os.path.basename(p)); ext = ext.lower()
        if ext not in (".svg", ".png"): raise ValueError(f"{os.path.basename(p)}: an SVG or a PNG is needed")
        outlines(p)                     # says so when there is no figure in it
        name, i, there = n, 2, files()
        while name in there: name = f"{n} {i}"; i += 1
        shutil.copy(p, os.path.join(d, name + ext)); names.append(name)
    return names


def chosen(k):
    v = k.get("figures", ["star"]); v = [v] if isinstance(v, str) else v
    return [str(n) for n in v or []] or ["star"]


def missing(k):
    there = files(); return [n for n in chosen(k) if n not in there]


# ---------- the map ----------

class Scatter:
    """The figures in a box `wide` x 1."""
    def __init__(self, paths, wide, count, x, y, size, turn, begin, spread, seed):
        self.figs, self.wide = [outlines(p) for p in paths], wide; r = rng(seed, "shapes"); n = count
        if n == 1: pts = [(x * wide, y)]
        else:
            rows = max(1, min(n, round(math.sqrt(n / wide)))); pts = []
            for j in range(rows):       # rows of nearly the same length, shifted against each other: random, but without bald spots
                m = n * (j + 1) // rows - n * j // rows; off = (0.2 if j % 2 else -0.2) if m > 1 and rows > 1 else 0.0
                pts += [((i + 0.5 + off + r.uniform(-0.24, 0.24)) * wide / m, (j + 0.5 + r.uniform(-0.25, 0.25)) / rows) for i in range(m)]
        self.pts = np.array(pts, float); self.kind = self._kinds(r); self.first = 0.15 * size * math.sqrt(wide / n)
        turns = [math.radians(r.uniform(-turn, turn)) if n > 1 else 0.0 for _ in range(n)]
        self.at = []                    # the outlines, already turned
        for k, a in zip(self.kind, turns):
            c, s = math.cos(a), math.sin(a); self.at.append([p @ np.array([[c, s], [-s, c]]) for p in self.figs[k]])
        px, py = self.pts[:, 0] / wide, self.pts[:, 1]; far = np.hypot((px - x) * wide, py - y)
        late = {"from_left": px, "from_right": 1 - px, "from_top": py, "from_bottom": 1 - py, "from_center": far / max(far.max(), 1e-6)}.get(begin)
        if late is None: late = np.array([r.random() for _ in range(n)])
        self.spread = min(max(spread, 0.0), 0.95) if n > 1 else 0.0; self.late = np.clip(late, 0, 1) * self.spread
        z = 240 / max(wide, 1.0); small = (max(2, round(wide * z)), max(2, round(z))); step = 1.09
        full = max(float(self.first), 60.0 * max(wide, 1.0))
        while full > self.first:        # from very large down to the size at which something is left between them: a gap can open
            if self.draw(np.full(n, full / step), small).min() < 255: break     # again while they grow, so not by halving
            full /= step
        self.full = full * 1.03

    def _kinds(self, r):
        """Which figure stands where: all equally often, and not the same as its neighbours when that can be."""
        n, m = len(self.pts), len(self.figs); left = [n // m + (i < n % m) for i in range(m)]; names = list(range(m)); r.shuffle(names)
        left = {k: c for k, c in zip(names, left)}; out = []
        for i in range(n):
            d = np.hypot(*(self.pts[:i] - self.pts[i]).T) if i else []
            near = [out[j] for j in np.argsort(d)[:3]] if i else []
            out.append(max((k for k in names if left[k]), key=lambda k: (-near.count(k) * 2 + left[k] * m / n + r.random() * 0.5)))
            left[out[-1]] -= 1
        return out

    def draw(self, sizes, size, more=0.0):
        """The "L" array of the figures; more: px added around each."""
        import cv2
        w, h = size; m = np.zeros((h, w), np.uint8); sx, sy = w / self.wide, float(h)
        for at, cs, s in zip(self.pts, self.at, sizes):
            if s * sy < 0.2: continue
            pts = [np.round((c * s + at) * (sx, sy) * 16 - 8).clip(-2e8, 2e8).astype(np.int32) for c in cs]
            cv2.fillPoly(m, pts, 255, cv2.LINE_AA, 4)
            if more > 0: cv2.polylines(m, pts, True, 255, max(1, round(2 * more)), cv2.LINE_AA, 4)
        return m

    def sizes(self, p):
        """First every figure pops up small, then it grows."""
        q = np.clip((p - self.late) / (1 - self.spread), 0, 1); a, b = np.clip(q / 0.22, 0, 1), np.clip((q - 0.22) / 0.78, 0, 1)
        pop = 1 + 2.2 * (a - 1) ** 3 + 1.2 * (a - 1) ** 2
        return self.first * pop * (self.full / self.first) ** (0.35 * b * b * (3 - 2 * b) + 0.65 * b * b)

    def mask(self, p, size, more=0.0):
        if p <= 0 or p >= 1: return Image.new("L", size, 255 if p >= 1 else 0)
        return Image.fromarray(self.draw(self.sizes(p), size, more))


@lru_cache(maxsize=64)
def _scatter(paths, stamps, *rest): return Scatter(paths, *rest)


def scatter(k, size):
    """The map for these params and a picture of this size."""
    there = files(); paths = tuple(there.get(n) or os.path.join(BUILTIN, "circle.svg") for n in chosen(k))
    v = {n: k.get(n, p.default) for n, p in PARAMS.items()}
    wide = round(math.log(max(size[0], 1) / max(size[1], 1)) * 50) / 50     # the same map when a preview rounds its size
    return _scatter(paths, tuple(map(os.path.getmtime, paths)), math.exp(wide), max(1, min(int(v["count"]), 200)), float(v["x"]), float(v["y"]),
                    max(float(v["size"]), 0.05), float(v["turn"]), v["begin"], float(v["spread"]), int(v["seed"]))


# ---------- a way in and out ----------

@enter("shapes", easing="linear", out_easing="linear", duration=1.6, touch=0.6, params=PARAMS)
def shapes(p, k, ctx=None):
    """Through growing figures: one, or a whole scatter of them"""
    return {"opacity": 1.0 if p > 0 else 0.0}       # the figures are cut in `cut`, which has the picture


def cut(sprite, cuts):
    """The sprite with its picture seen only in the figures (coming) or without them (going). cuts: [(params, p 0..1, going)]."""
    img = sprite.img; al = img.getchannel("A")
    for k, p, going in cuts:
        s = scatter(k, img.size); rim = float(k.get("rim", 0)); m = s.mask(p, img.size)
        wide = s.mask(p, img.size, rim) if rim > 0 and 0 < p < 1 else m
        if wide is not m:               # bare paper between the edge of the figure and that of the rim
            r, g, b, _ = rgba(k.get("paper", PARAMS["paper"].default)); img = Image.composite(img, Image.new("RGBA", img.size, (r, g, b, 255)), m if not going else ImageChops.invert(wide))
        al = ImageChops.multiply(al, ImageChops.invert(m) if going else wide)
    img = img.copy() if img is sprite.img else img
    img.putalpha(al); return Sprite(img, sprite.pivot, sprite.pos)
