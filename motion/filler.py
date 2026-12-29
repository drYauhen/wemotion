"""Scattered figures: what lies in a frame made of figures (motion/edges/scatter.py), how they move, and how they grow over the
whole screen (the transition `overgrow`).

    - type: video
      edge: {kind: scatter, params: {fill: "blossom #F48FB1 #FFF6EC 70%, circle #F6B93B 30%", count: 36, size: 90, spin: 20, appear: 0.8}}
    - type: slide                      # starts where the video ends
      transition: {preset: overgrow, duration: 2.4, params: {end: burst}}

`fill` says which figures, in words: the name of a figure of the library (motion/shapes.py, the user's SVG and PNG too), its colors,
its part of all. Several are parted by commas. Without colors a silhouette gets colors of ours and a drawing keeps its own; what is
`currentColor` in an SVG takes the color, the rest of the drawing stays.

`where: all over` spreads them over the whole form instead of along its edge. A shape with `clear: true` is not seen and no figure lies on it, over a
face for example, until they grow over the screen. `line: [[x, y], ...]` of an empty shape is a line that need not be closed.

Every figure has a place of its own for good: a part of the way along the outline, not a pixel. So nothing jumps when the frame gets
another size, and the transition takes over the very figures that lie around the thing before it, wherever they are at that moment.
A picture, a clip, an SVG, a shape or a slide has its figures drawn one by one over it (`Around`), they turn and may leave the frame.
Panels, torn pieces, strips and cut-out figures that move get them as a still edge.
All figures are made anew from their vectors at the size they are seen at. The same settings always give the same picture."""
import math, os, re
from functools import lru_cache
import numpy as np
from PIL import Image
from . import shapes
from .graphics import IDENTITY, mul, rgba
from .presets import P
from .rand import rng

COLORS = ["#F48FB1", "#F6B93B", "#5EB1BF", "#E2725B", "#8E7CC3"]      # for silhouettes that nobody gave a color
FILL = P("blossom", doc="Figures of the library, their colors and their part of all: blossom #F48FB1 #FFF6EC 70%, circle 30%", label="Figures")
TURN = P(180, 0, 180, "How far they lean: 180 = any way round, 0 = the top is always up", "deg", label="Lean, up to °")
HALO = P(0.3, 0, 1, "A soft shadow around each, keeps them apart", label="Shadow between")
OVERGROW = {
    "end": P("burst", choices=["burst", "vanish"], doc="what they do when the screen is full: fly apart, or are gone at once"),
    "covered": P(0.55, 0.2, 0.9, "burst: when the screen is full, part of the time"),
    "travel": P(0.85, 0, 1, "0 = each grows where it is, 1 = they spread evenly over the screen"),
    "spin": P(140, 0, 720, "how far they turn while they grow", "deg"),
    "flash": P(0.35, 0, 1, "a flash of light when they burst"),
    "fill": P("", doc="other figures than those of the frame before it; without a frame it is these, thrown over the screen"),
    "count": P(7, 1, 80, "how many, without a frame"), "size": P(230, 20, 900, "how large, without a frame", "px"),
    "turn": TURN, "halo": HALO, "seed": P(1, 1, 9999, "another number, another map")}


# ---------- what it is filled with ----------

def parse(text):
    """[(name, [colors], part)] from the words in `fill`."""
    out = []
    for one in str(text or "").split(","):
        colors = re.findall(r"#[0-9A-Fa-f]{6}\b|#[0-9A-Fa-f]{3}\b", one); part = re.search(r"(\d+(?:\.\d+)?)\s*%", one)
        name = " ".join(re.sub(r"#[0-9A-Fa-f]+|\d+(?:\.\d+)?\s*%", " ", one).split())
        if name: out.append((name, tuple(colors), float(part[1]) if part else None))
    left = [o for o in out if o[2] is None]; rest = max(100.0 - sum(o[2] or 0 for o in out), 0.0) / max(len(left), 1)
    return [(n, c, (rest or 1.0) if p is None else p) for n, c, p in out] or [(FILL.default, (), 100.0)]


def missing(text): there = shapes.files(); return [n for n, _, _ in parse(text) if n not in there]


@lru_cache(96)
def _pixels(path, stamp, color, side, halo):
    """(premultiplied RGBA, x, y, r): the figure `side` px large with its shadow; its middle and its radius in it."""
    import cv2
    how = shapes.paint(path); img = shapes.picture(path, side, color or "#000000"); x, y, r = (v * img.width for v in shapes.measure(path)); a = np.array(img)
    if how == "all" or how == "asked" and color: a[..., 3] = shapes.silhouette(img); a[..., :3] = rgba(color or COLORS[0])[:3]
    n = max(3, math.ceil(r * 0.4)); a = np.pad(a, ((n, n), (n, n), (0, 0))).astype(np.float32); al = a[..., 3:] / 255
    dark = cv2.GaussianBlur(al, (0, 0), max(r * 0.12, 0.6))[..., None] * halo; out = np.concatenate([a[..., :3] * al, 255 * (al + dark * (1 - al))], 2)
    return np.clip(out + 0.5, 0, 255).astype(np.uint8), x + n, y + n, r


class Figure:
    """One of them. x, y, size (the radius): its place at rest, px; angle in radians."""
    __slots__ = ("path", "color", "x", "y", "size", "angle", "dice")
    def __init__(self, path, color, x, y, size, angle, dice): self.path, self.color, self.x, self.y, self.size, self.angle, self.dice = path, color, x, y, size, angle, dice


def _dealt(text, n, r):
    """n times (path, color), every kind as often as its part says, in a random order."""
    there = shapes.files(); kinds = parse(text); whole = sum(p for _, _, p in kinds) or 1; want = [p / whole * n for _, _, p in kinds]
    many = [int(w) for w in want]
    for i in sorted(range(len(kinds)), key=lambda i: many[i] - want[i])[:n - sum(many)]: many[i] += 1
    out = []
    for (name, colors, _), m in zip(kinds, many):
        path = there.get(name) or os.path.join(shapes.BUILTIN, "circle.svg"); how = shapes.paint(path)
        cs = list(colors) or (COLORS if how in ("part", "all") else [None]); k = r.randrange(len(cs))
        out += [(path, cs[(k + i) % len(cs)]) for i in range(m)]
    r.shuffle(out); return out


def paint(size, items, halo):
    """The figures on an empty page: premultiplied RGBA. items, the lowest first: (Figure, matrix from the figure, radius 1, to the page)."""
    import cv2
    W, H = size; page = np.zeros((H, W, 4), np.uint8)
    for f, m in reversed(items):       # from the top down: what is covered already is not drawn at all
        k = math.sqrt(abs(m[0] * m[4] - m[1] * m[3])); stamp = os.path.getmtime(f.path); part = shapes.measure(f.path)[2]
        if k < 0.3: continue
        side = 64
        while side < 2048 and side * part < k * 0.95: side *= 2
        px, cx, cy, r = _pixels(f.path, stamp, f.color, side, round(halo, 2)); h, w = px.shape[:2]
        q = mul(m, (1 / r, 0, -cx / r, 0, 1 / r, -cy / r)); xs = [q[0] * u + q[1] * v + q[2] for u in (0, w) for v in (0, h)]; ys = [q[3] * u + q[4] * v + q[5] for u in (0, w) for v in (0, h)]
        x0, y0, x1, y1 = max(math.floor(min(xs)), 0), max(math.floor(min(ys)), 0), min(math.ceil(max(xs)), W), min(math.ceil(max(ys)), H)
        if x0 >= x1 or y0 >= y1: continue
        under = page[y0:y1, x0:x1]; free = 255 - under[..., 3]
        if not free.any(): continue
        at = np.float32([[q[0], q[1], q[2] - x0 + (q[0] + q[1] - 1) / 2], [q[3], q[4], q[5] - y0 + (q[3] + q[4] - 1) / 2]])
        got = cv2.warpAffine(px, at, (x1 - x0, y1 - y0), flags=cv2.INTER_LINEAR)
        cv2.add(under, cv2.multiply(got, cv2.merge([free] * 4), scale=1 / 255), dst=under)
    return page


def _lay(canvas, items, halo, alpha=1.0):
    page = paint(canvas.size, items, halo)
    if alpha < 1: page = (page * alpha).astype(np.uint8)
    canvas.alpha_composite(Image.frombuffer("RGBa", canvas.size, page.tobytes(), "raw", "RGBa", 0, 1).convert("RGBA"))


def _at(x, y, size, angle): c, s = math.cos(angle) * size, math.sin(angle) * size; return (c, -s, x, s, c, y)


# ---------- around a thing ----------

def outline(mask):
    """The curves around what is in a mask (uint8), each closed, beginning at its top."""
    import cv2
    cs, _ = cv2.findContours((mask > 127).astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE); big = max(map(len, cs), default=0); out = []
    for c in sorted((c[:, 0].astype(float) + 0.5 for c in cs if len(c) > max(big * 0.1, 8)), key=lambda c: c[:, 0].min()):
        d = c - c.mean(0); out.append(np.roll(c, -int(np.argmin(np.abs(np.arctan2(d[:, 0], -d[:, 1])))), 0))
    return out


def box(x, y, w, h): return [np.array([[x, y], [x + w, y], [x + w, y + h], [x, y + h]], float)]


def kept_clear(spec, scene):
    """fn(x, y, r) -> is a figure of the radius r at x, y of the layer's picture out of every shape with `clear: true` around it? None without such a shape."""
    import cv2
    from . import form
    span = lambda s: (float(s.get("start", 0)), float(s.get("start", 0)) + float(s.get("duration") or 1e9)); a, b = span(spec); middle = [scene["width"] / 2, scene["height"] / 2]; maps = []
    for s in scene.get("layers") or []:
        if s.get("type") != "shape" or not s.get("clear") or s.get("off") or span(s)[0] >= b or span(s)[1] <= a: continue
        m = np.asarray(form.of_shape(s)); h, w = m.shape; n = 400; far = cv2.distanceTransform((np.pad(m, n) < 128).astype(np.uint8), cv2.DIST_L2, 5); x, y = s.get("position", middle); maps.append((far, x - w / 2 - n, y - h / 2 - n))
    if not maps: return None
    def free(x, y, r):
        for far, x0, y0 in maps:
            i, j = int(y - y0), int(x - x0)
            if 0 <= i < far.shape[0] and 0 <= j < far.shape[1] and far[i, j] < min(r * 1.2, 390): return False
        return True
    return free


def all_over(curves, k, seed, free=None):
    """The figures spread over all that lies in the curves, none on another as long as there is room, out of what is kept clear."""
    import cv2
    if not curves: return []
    r = rng(seed, "all over"); size = k("size") / 2; turn = math.radians(k("turn")); a = np.concatenate(curves); lo, hi = a.min(0), a.max(0); wide = max(hi - lo); cs = [c.astype(np.float32).reshape(-1, 1, 2) for c in curves]
    spots = [(lo[0] + r.random() * (hi[0] - lo[0]), lo[1] + r.random() * (hi[1] - lo[1])) for _ in range(2500)]; tried = len(spots)
    spots = [p for p in spots if any(cv2.pointPolygonTest(c, p, False) >= 0 for c in cs) and (free is None or free(*p, size))]
    if not spots: return []
    n = min(max(1, round(k("count") or np.prod(hi - lo) * len(spots) / tried / (size * 2.6) ** 2)), 300, len(spots)); pts = np.array(spots); far = np.full(len(pts), wide, float); out = []; i = 0
    for path, color in _dealt(k("fill"), n, r):      # the next one goes to the emptiest place, not quite: a perfect order looks laid by hand
        dice = [r.random() for _ in range(6)]; out.append(Figure(path, color, *pts[i], size * (1 - k("uneven") * 0.75 * dice[2]), (dice[3] * 2 - 1) * turn, dice))
        far = np.minimum(far, np.hypot(*(pts - pts[i]).T)); good = np.nonzero(far >= far.max() * 0.8)[0]; i = int(good[r.randrange(len(good))])
    return sorted(out, key=lambda f: f.dice[4])


def placed(curves, k, seed, free=None, closed=True):
    return all_over(curves, k, seed, free) if k("where") == "all over" else around(curves, k, seed, free, closed)


def around(curves, k, seed, free=None, closed=True):
    """The figures along curves, each in its place. k(name): a setting of the edge."""
    if not curves: return []
    r = rng(seed, "scatter"); size = k("size") / 2; loose = k("loose"); turn = math.radians(k("turn")); out = []
    ends = [np.concatenate([c, c[:1]]) if closed else c for c in curves]; ways = [np.hypot(*np.diff(c, axis=0).T) for c in ends]; whole = sum(w.sum() for w in ways); first = r.random()
    n = max(1, round(k("count") or min(whole / (size * 1.3), 300)))
    for i, (path, color) in enumerate(_dealt(k("fill"), n, r)):
        dice = [r.random() for _ in range(6)]; way = (first + i + (dice[0] - 0.5) * min(0.5 + loose * 0.4, 1.0)) / n % 1.0 * whole
        for c, w in zip(ends, ways):
            if way <= w.sum() or c is ends[-1]: break
            way -= w.sum()
        go = np.concatenate([[0], np.cumsum(w)]); j = min(int(np.searchsorted(go, way, "right")) - 1, len(w) - 1); q = (way - go[j]) / max(w[j], 1e-6)
        x, y = c[j] + (c[j + 1] - c[j]) * min(q, 1.0); a, b = c[(j + 2) % len(w)] - c[j - 1] if len(w) > 8 and closed else c[j + 1] - c[j]; far = math.hypot(a, b) or 1.0
        off = (dice[1] * 2 - 1) * loose * size * 2
        out.append(Figure(path, color, x + b / far * off, y - a / far * off, size * (1 - k("uneven") * 0.75 * dice[2]), (dice[3] * 2 - 1) * turn, dice))
    return sorted([f for f in out if free is None or free(f.x, f.y, f.size)], key=lambda f: f.dice[4])


def lives(spec):
    """Are the figures of its edge drawn one by one, its bands anew for every moment? Else they are a still picture, as any edge."""
    o = spec.get("edge")
    if not isinstance(o, dict) or o.get("kind") not in ("scatter", "bands") or o.get("views") or spec["type"] not in ("image", "video", "svg", "shape", "slide"): return False
    cut = (spec.get("outline") or {}).get("mask", "auto") == "auto" and spec["type"] == "video" and "outline" in spec
    return not cut and not any(spec.get(k) for k in ("_box", "_row", "strip", "pieces", "figures", "poses", "pose_beats", "collage", "inset")) and not any((spec.get("guides") or {}).values())


class Around:
    """The figures around one layer."""
    def __init__(self, spec, sprite, mask=None, free=None):
        from . import edges, form
        self.k = edges.setting(spec["edge"]); self.until = None; w, h = sprite.pixels()[1]; o = spec.get("outline") or {}; grow = float(spec.get("scale", 1.0)) if spec["type"] == "slide" else 1.0
        line = spec.get("line") if spec["type"] == "shape" else None      # a line that need not be closed
        if line: curves = [np.array(line, float) * (w, h)]
        elif o.get("mask") == "form": curves = outline(np.asarray(form.cut_out(o, (w, h))))
        elif o.get("mask") == "points" and len(o.get("points") or []) >= 3: curves = [np.array(o["points"], float) * (w, h)]
        elif spec["type"] in ("slide", "video"): curves = box(0, 0, w, h)
        else:
            a = np.asarray(mask or sprite.img.getchannel("A"))      # mask: the form of a shape, which may be empty
            curves = box(0, 0, w, h) if a.min() > 250 else outline(a)
        k = self.k; left, top = sprite.pos[0] - sprite.pivot[0], sprite.pos[1] - sprite.pivot[1]; out = free and (lambda x, y, r: free(x + left, y + top, r))
        self.all = placed(curves, lambda n: k(n) * grow if n == "size" else k(n), int(spec["edge"].get("seed", 1)), out, not line)

    def angle(self, f, t):
        """How far round it is after t seconds: all the way when they may lie any way round, else it rocks and stays upright."""
        spin, turn = math.radians(self.k("spin")), math.radians(self.k("turn"))
        if self.k("turn") >= 179: return f.angle + spin * t * (1 if f.dice[5] < 0.5 else -1) * (0.6 + 0.8 * f.dice[1])
        return f.angle * (math.cos(spin * t / max(turn, 0.05) + f.dice[5] * 6.28) if spin else 1.0)

    def now(self, t, m, rest=False):
        """[(Figure, x, y, size, angle)] at t seconds of the layer, m: from its picture to the page."""
        long, out = self.k("appear"), []; g = math.sqrt(abs(m[0] * m[4] - m[1] * m[3])); lean = math.atan2(m[3], m[0])
        for f in self.all:
            pop = 1.0
            if long > 0 and not rest:
                q = min(max((t - f.dice[0] * long * 0.6) / (long * 0.4), 0.0), 1.0); pop = 1 + 2.7 * (q - 1) ** 3 + 1.7 * (q - 1) ** 2
            if pop > 0.01: out.append((f, m[0] * f.x + m[1] * f.y + m[2], m[3] * f.x + m[4] * f.y + m[5], f.size * g * pop, lean + (f.angle if rest else self.angle(f, t))))
        return out

    def draw(self, canvas, t, m, alpha, rest):
        if self.until is None or t < self.until - 1e-6 or rest: _lay(canvas, [(f, _at(*p)) for f, *p in self.now(t, m, rest)], self.k("halo"), alpha)


# ---------- over everything ----------

def own(layer, t, what="figures"):
    """(layer, matrix from its picture to the scene `layer` lies in, its seconds) of every one with such a frame: `layer` at its second t and what is in it."""
    if layer.placed is None: return
    if getattr(layer, what): yield layer, layer.placed, t
    for l, s in _inside(layer, t):
        k = layer.units[0].sprite.k
        for x, m, its in own(l, s, what): yield x, mul(layer.placed, mul((k, 0, 0, 0, k, 0), m) if layer.placed != IDENTITY else m), its


def within(layer, t):
    """[(layer, its seconds)] of a layer and all that is on in it, at its second t."""
    return [(layer, t), *(x for l, s in _inside(layer, t) for x in within(l, s))]


def _inside(layer, t):
    """[(layer, its seconds)] that are on in a slide at its second t; nothing for anything else."""
    if not layer.is_slide or not layer.units or layer.spec.get("strip") or not hasattr(layer.units[0].sprite, "k"): return []
    sp = layer.units[0].sprite; own = sp.time(t); return [(l, own - l.start) for l in sp.scene.layers if not l.spec.get("off") and l.start <= own and (l.end is None or l.end + 0.06 >= own)]


def hand_over(b):
    """From its start on the transition of layer b draws the figures of the layers before it and of what is in them."""
    for a in b.after_whom + b.beside:
        for l, s in within(a, b.start - a.start):
            if l.figures: l.figures.until = s


def moments(k):
    """(when the screen is full, when they burst or are gone), parts of the transition."""
    if k.get("end") == "vanish": return 0.93, 1.0
    c = min(max(float(k.get("covered", OVERGROW["covered"].default)), 0.2), 0.9); return c, c + 0.05


def _evenly(n, W, H, r):
    """n places spread over the screen, none in line."""
    rows = max(1, min(n, round(math.sqrt(n * H / W)))); out = []
    for j in range(rows):
        m = n * (j + 1) // rows - n * j // rows; off = (0.2 if j % 2 else -0.2) if m > 1 and rows > 1 else 0.0
        out += [((i + 0.5 + off + r.uniform(-0.2, 0.2)) * W / m, (j + 0.5 + r.uniform(-0.2, 0.2)) * H / rows) for i in range(m)]
    return out


@lru_cache(32)
def _full(shape, W, H):
    """How large the figures must be, times their own share, for nothing to be left between them. shape: ((path, x, y, angle, share), ...)."""
    import cv2
    z = 200 / max(W, H); w, h = round(W * z), round(H * z); full = 3.0 * max(W, H); step = 1.06
    curves = [[c @ np.array([[math.cos(a), math.sin(a)], [-math.sin(a), math.cos(a)]]) for c in shapes.outlines(p)] for p, _, _, a, _ in shape]
    def whole(size):
        page = np.zeros((h, w), np.uint8)
        for (_, x, y, _, share), cs in zip(shape, curves): cv2.fillPoly(page, [np.round((c * size * share + (x, y)) * z * 16 - 8).clip(-2e8, 2e8).astype(np.int32) for c in cs], 255, cv2.LINE_8, 4)
        return page.min() == 255
    while full > 10 and whole(full / step): full /= step
    return full * 1.1


def _plan(b, k, W, H):
    """[(Figure, x, y, size, angle, x1, y1, size1, angle1)] of the transition of layer b, and its shadow between them. A frame may move, so this is made for every picture."""
    v = lambda n: k.get(n, OVERGROW[n].default); start = []; halo = float(v("halo")); turn = math.radians(float(v("turn"))); r = rng(v("seed"), "overgrow")
    if not k.get("fill"):
        for a in b.after_whom + b.beside:
            for x, m, s in own(a, b.start - a.start):
                start += x.figures.now(s, m); halo = x.figures.k("halo"); turn = math.radians(x.figures.k("turn"))
    alone = not start
    if alone:
        n = max(1, round(float(v("count")))); size = float(v("size")) / 2
        for (path, color), (x, y) in zip(_dealt(v("fill") or FILL.default, n, r), _evenly(n, W, H, r)):
            dice = [r.random() for _ in range(6)]; start.append((Figure(path, color, x, y, size, 0.0, dice), x, y, size * (1 - 0.35 * dice[2]), (dice[3] * 2 - 1) * turn))
    travel = min(max(float(v("travel")), 0.0), 1.0); spots = _evenly(len(start), W, H, r); out = []; spin = math.radians(float(v("spin"))); free = turn > 3.1
    for f, x, y, size, a in sorted(start, key=lambda s: -math.hypot(s[1] - W / 2, s[2] - H / 2)):      # those far out choose first
        i = min(range(len(spots)), key=lambda i: math.hypot(spots[i][0] - x, spots[i][1] - y)); u, w = spots.pop(i)
        out.append((f, x, y, size, a, x + (u - x) * travel, y + (w - y) * travel, 0.8 + 0.4 * f.dice[2], a + (spin * (1 if f.dice[5] < 0.5 else -1) * (0.6 + 0.8 * f.dice[1]) if free else 0.0)))
    out.sort(key=lambda o: o[0].dice[4]); full = _full(tuple((o[0].path, round(o[5]), round(o[6]), round(o[8], 2), round(o[7], 2)) for o in out), W, H)
    return [(*o[:7], full * o[7], o[8]) for o in out], halo, alone, free, turn


def overgrow(canvas, b, p, size, scale):
    """The figures of the transition of layer b at p, over everything that is on the canvas."""
    k = b.spec["transition"].get("params") or {}; W, H = size; covered, gone = moments(k)
    if p >= gone and k.get("end") == "vanish" or p >= 1: return
    plan, halo, own, free, turn = _plan(b, k, W, H); items = []; q = min(p / covered, 1.0); late = max((p - gone) / (1 - gone), 0.0) if gone < 1 else 0.0; far = math.hypot(W, H) / 2
    for f, x, y, s, a, x1, y1, s1, a1 in plan:
        pop = 1.0; g = q
        if own: pop = min(max((q - 0.12 * f.dice[0]) / 0.16, 0.0), 1.0); pop = 1 + 2.7 * (pop - 1) ** 3 + 1.7 * (pop - 1) ** 2; g = min(max((q - 0.36) / 0.64, 0.0), 1.0)
        if pop <= 0.01: continue
        soft = g * g * (3 - 2 * g); e = 0.35 * g * soft + 0.65 * g * g
        x, y, s, a = x + (x1 - x) * soft, y + (y1 - y) * soft, s * pop * (s1 / s) ** e, a + (a1 - a) * soft + (0.0 if free else 0.5 * turn * math.sin(q * 2 * math.pi) * (f.dice[5] - 0.5) * 2)
        if late:      # apart, from the middle of the screen, those near to it a little later
            d = math.hypot(x - W / 2, y - H / 2); way = math.atan2(y - H / 2, x - W / 2) if d > 1 else f.dice[0] * 6.28; way += (f.dice[3] - 0.5) * 0.7
            v = min(max((late - 0.12 * f.dice[0]) / 0.88, 0.0), 1.0); go = 1 - (1 - v) ** 1.6; run = go * (far + s * 1.1) * (1.05 + 0.5 * f.dice[1])
            x, y, s = x + math.cos(way) * run, y + math.sin(way) * run + H * 0.12 * v * v, s * (1 - 0.6 * go); a += (f.dice[5] - 0.5) * (7 if free else 2 * turn) * go
        items.append((f, _at(x * scale, y * scale, s * scale, a)))
    _lay(canvas, items, halo)
