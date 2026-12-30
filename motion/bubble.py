"""The `bubble` layer: words in a shape that grows with them, with a tail to the one who speaks.

    - type: bubble
      line: d1                         # its words from the script (motion/script.py), or `text`
      position: [620, 240]             # the middle of the bubble
      size: 46                         # of the letters; `font`, `color`, `align` and `line_height` as for a text
      kind: speech                     # speech | thought | shout | whisper | caption (a box of the storyteller) | sound (KRAK!); these two have no tail, `to` = the panel they go with
      to: Nova                         # whose words: a layer of this slide or of one in it; [Bar, Nova] = the one in the slide Bar
      point: mouth                     # a point of that layer (motion/points.py); [x, y] = a place on this canvas, without `to`
      width: 420                       # the longest row, px; without it the bubble finds a good form by itself
      paper: "#FFFDF6"
      stroke: {width: 5, color: "#1B1714"}
      padding: 26
      reach: 0.8                       # how far the tail goes towards the point, 1 = all the way; a long tail ends about a letter before it
      in: {preset: pop, duration: 0.3}

The end of the tail follows the point: through poses, a moving clip, a moving figure and slides around it. The bubble grows out of
that end (`pivot`), so `pop` lets it come out of the mouth. It is drawn finer than the canvas, a camera can come close to it."""
import math
import numpy as np
from PIL import Image, ImageDraw
from . import points, script
from .graphics import MovingSprite, font_exists, load_font, mul, rgba, transform
from .presets import P, SCHEMA
from .rand import rng

FINE = 2           # drawn this much finer than the canvas
KINDS = ["speech", "thought", "shout", "whisper", "caption", "sound"]
STROKE = {"width": 5, "color": "#1B1714"}      # the line around it
SILENT = ("caption", "sound")      # nobody says them
SCHEMA["bubble"] = {"kind": P("speech", choices=KINDS), "width": P(0, 0, 3000, "the longest row; 0 = by itself", "px"), "paper": P("#FFFDF6"),
                    "padding": P(26, 0, 200, "between the words and the line", "px"), "reach": P(0.8, 0.1, 1, "how far the tail goes towards the point")}
FONTS = ("Comic Neue Bold", "Comic Sans MS Bold", "ChalkboardSE", "Inter-ExtraBold")
SPEAKS = {"speech": "says", "thought": "thinks", "shout": "shouts", "whisper": "whispers", "caption": "tells", "sound": "sounds"}


def font_name(): return next((f for f in FONTS if font_exists(f)), FONTS[-1])


def rows(text, font, width, lh):
    """The words in rows. Written breaks stay; else no row is longer than `width`, or, without one, rows make a form about twice as
    wide as high. All rows are about equally long."""
    if "\n" in text: return text.split("\n")
    ws = text.split()
    if not ws: return [""]
    gap = font.getlength(" "); ls = [font.getlength(w) for w in ws]
    def fill(top):
        out, row, long = [], [], 0.0
        for w, l in zip(ws, ls):
            if row and long + gap + l > top: out.append(row); row, long = [], 0.0
            long += l + (gap if row else 0); row.append(w)
        return [*out, row]
    whole = sum(ls) + gap * (len(ws) - 1); least = max(ls)
    n = len(fill(max(width, least))) if width else min(range(1, len(ws) + 1), key=lambda n: abs(math.log(max(whole / n, least) / (n * lh) / 2.1)))
    lo, hi = least, whole + 1      # the shortest rows that still make n of them
    for _ in range(24):
        m = (lo + hi) / 2
        if len(fill(m)) <= n: hi = m
        else: lo = m
    return [" ".join(r) for r in fill(hi)]


def _oval(rx, ry, n=2.5, count=160):
    a = np.linspace(0, 2 * np.pi, count, endpoint=False); c, s = np.cos(a), np.sin(a)
    return np.stack([np.sign(c) * np.abs(c) ** (2 / n) * rx, np.sign(s) * np.abs(s) ** (2 / n) * ry], 1)


def _walk(pts, count):
    """`count` places at equal distances along a closed line."""
    d = np.hypot(*(np.roll(pts, -1, 0) - pts).T); s = np.concatenate([[0], np.cumsum(d)]); at = np.linspace(0, s[-1], count, endpoint=False)
    loop = np.vstack([pts, pts[:1]]); return np.stack([np.interp(at, s, loop[:, 0]), np.interp(at, s, loop[:, 1])], 1), s[-1]


def outline(kind, rx, ry, seed):
    """The form of a bubble around its middle."""
    if kind == "caption": return np.array([[-rx, -ry], [rx, -ry], [rx, ry], [-rx, ry]])
    if kind in ("shout", "sound"):
        r = rng(seed, "shout"); base, long = _walk(_oval(rx, ry), 2 * max(8, round((rx + ry) / 26)))
        spike = min(rx, ry) * 0.34; k = np.array([1 + spike * r.uniform(0.7, 1.25) / math.hypot(*p) if i % 2 else 1.0 for i, p in enumerate(base)]); return base * k[:, None]
    if kind == "thought":
        r = rng(seed, "thought"); base, long = _walk(_oval(rx, ry, 2.2), max(9, round((rx + ry) / 34))); out = []
        for a, b in zip(base, np.roll(base, -1, 0)):      # a bow outwards from each place to the next
            m, d = (a + b) / 2, b - a; high = np.array([d[1], -d[0]]) * r.uniform(0.34, 0.46)
            if high @ m < 0: high = -high
            q = np.linspace(0, np.pi, 14, endpoint=False); out.append(m - d / 2 * np.cos(q)[:, None] + high * np.sin(q)[:, None])
        return np.vstack(out)
    return _oval(rx, ry)


class BubbleSprite(MovingSprite):
    """body: [x, y, w, h] of the bubble itself on the canvas, without its tail. around: (width, height) of something else that stands
    where the bubble would (motion/inset.py); then only the tail is drawn."""
    def __init__(self, layer, s, scene, around=None):
        o = s; self.only_tail = around is not None; ps = SCHEMA["bubble"]; self.layer, self.scene, self.o = layer, None, o
        def get(k):
            d = ps[k]; v = o.get(k, d.default)
            if d.choices: return v if v in d.choices else d.default
            return min(max(float(v), d.min), d.max) if isinstance(d.default, (int, float)) else v
        ink = {**STROKE, **(o["stroke"] if isinstance(o.get("stroke"), dict) else {})}
        self.kind, self.line, self.pad, self.reach = get("kind"), min(max(float(ink["width"]), 0.0), 30.0), get("padding"), get("reach")
        self.fill, self.ink, self.seed = rgba(get("paper")), rgba(ink["color"]), s.get("seed", 1)
        text = script.words(s, scene, lambda m: layer._warn(scene, m)); size = float(s.get("size", 46)); self.near = size * 0.75; lh = size * s.get("line_height", 1.12)
        name = s.get("font") or font_name(); one = load_font(name, 100)
        width = get("width"); rs = rows(text, _Scaled(one, size / 100), width, lh); fine = load_font(name, round(size * FINE)); asc, desc = fine.getmetrics()
        tw = max(fine.getlength(r) for r in rs) / FINE; th = lh * (len(rs) - 1) + (asc + desc) / FINE * 0.82
        self.words = (rs, fine, lh, s.get("color", "#1B1714"), s.get("align", "center"), tw)
        w, h = tw + 2 * self.pad, th + 2 * self.pad * (0.72 if self.kind != "caption" else 0.8)
        # the words lie inside the oval, so it is larger than their box
        grow = {"caption": 1.0, "shout": 1.24, "sound": 1.24, "thought": 1.2}.get(self.kind, 2 ** (1 / 2.5)); self.rx, self.ry = (v / 2 for v in around) if around else (w / 2 * grow, h / 2 * grow)
        self.mid = tuple(float(v) for v in s.get("position", [scene["width"] / 2, scene["height"] / 2]))
        self.shape = outline(self.kind, self.rx, self.ry, self.seed); m = np.abs(self.shape).max(0) + self.line; self.out = (float(m[0]), float(m[1]))
        self.body = [self.mid[0] - self.out[0], self.mid[1] - self.out[1], 2 * self.out[0], 2 * self.out[1]]
        self.home = self.mid; self.own = s.get("pivot"); self.way = None; self.tip, self._drawn = None, {}
        super().__init__((1, 1), (0, 0), (0, 0)); self._put(None)

    def meet(self, scene, warn):
        """Told by the finished slide: who is in it."""
        self.scene, self.way = scene, None; to, p = self.o.get("to"), self.o.get("point")
        if to is None: return
        self.way = way(scene, to)
        if self.way is None: warn(f"Bubble: there is no layer “{to if isinstance(to, str) else ' > '.join(map(str, to))}” to point at"); return
        L = at_end(scene, self.way)
        if isinstance(p, str) and p not in points.SIDES and p not in (L.spec.get("points") or {}): warn(f"Bubble: “{to if isinstance(to, str) else to[-1]}” has no point “{p}”")

    # ---------- the tail ----------
    def aim(self, t, rest):
        """The point the tail looks at, on the canvas of the slide, or None."""
        if self.kind in SILENT: return None
        to, p = self.o.get("to"), self.o.get("point")
        if to is None: return tuple(map(float, p)) if isinstance(p, (list, tuple)) and len(p) == 2 else None
        return where(self.scene, self.way, p if isinstance(p, str) else None, t, rest) if self.scene and self.way else None

    def span(self):
        """(from, to) on the clock of its slide: when it stands there, come and not yet leaving."""
        L = self.layer; a = L.anim_in or {}; t = L.start + float(a.get("delay") or 0) + float(a.get("duration") or 0) + 0.5; end = L._out_time(L.units[0])[0] if L.anim_out else self.scene.duration if self.scene else t
        return t, max(t, min(end, self.scene.duration if self.scene else end) - 0.05)

    def short(self, t):
        """(how far from the point its tail ends, how far it would with the usual `reach`) in px, 0 = the bubble lies on the point; None = there is no tail."""
        tip = self.aim(t, False)
        if tip is None: return None
        d = (tip[0] - self.mid[0], tip[1] - self.mid[1]); end = self._end(d)
        if end is None: return 0.0, 0.0
        gap = math.hypot(d[0] - end[0], d[1] - end[1]); return gap, gap * (1 - SCHEMA["bubble"]["reach"].default) / max(1 - self.reach, 1e-6)

    def covers(self, t):
        """The boxes [x, y, w, h] that the bubble and its tail take at t."""
        tip = self.aim(t, False); end = self._end((tip[0] - self.mid[0], tip[1] - self.mid[1])) if tip else None; r = 14
        return [self.body, *([self.mid[0] + end[0] * k - r, self.mid[1] + end[1] * k - r, 2 * r, 2 * r] for k in (np.linspace(0.3, 1, 9) if end is not None else ()))]

    def _pushed(self):
        """Where the bubble stands when the frame of its panel moves in: it is pushed along and stays whole."""
        seen = getattr(self.scene, "seen", None); x, y = self.home
        if not seen: return self.home
        room = 14; (a0, b0, c0, d0), (a, b, c, d) = seen; w, h = self.out
        by = lambda lo0, lo, hi0, hi, m, r: (max(lo + room - (m - r), 0) - max(lo0 + room - (m - r), 0)) - (max(m + r + room - hi, 0) - max(m + r + room - hi0, 0))
        return x + by(a0, a, c0, c, x, w), y + by(b0, b, d0, d, y, h)

    def at(self, t, rest=False):
        self.mid = self.home if rest else self._pushed(); now = t + self.layer.start; tip = self.aim(now, rest)
        if tip and not rest:        # a bubble that sways or is moved keeps the end of its tail at the mouth
            u = self.layer.units[0]; st = self.layer.state(u, now); m = self.layer.move_matrix(now)[0]
            if m:
                det = m[0] * m[4] - m[1] * m[3]
                if abs(det) > 1e-6: x, y = tip[0] - m[2], tip[1] - m[5]; tip = ((m[4] * x - m[1] * y) / det, (m[0] * y - m[3] * x) / det)
            o = self.layer.anim_out
            if st.get("age", 0) >= 0 and not (o and now >= self.layer._out_time(u)[0]): tip = (tip[0] - st.get("x", 0), tip[1] - st.get("y", 0))
        self._put(tip)

    def _put(self, tip):
        if tip is not None: tip = (round(tip[0] - self.mid[0]), round(tip[1] - self.mid[1]))
        if self.tip == (tip, self.mid): return
        self.tip = (tip, self.mid); end = self._end(tip)
        x0, y0, x1, y1 = -self.out[0], -self.out[1], self.out[0], self.out[1]
        if end is not None: x0, y0, x1, y1 = min(x0, end[0] - 12), min(y0, end[1] - 12), max(x1, end[0] + 12), max(y1, end[1] + 12)
        x0, y0, x1, y1 = math.floor(x0) - 3, math.floor(y0) - 3, math.ceil(x1) + 3, math.ceil(y1) + 3
        self.size = (x1 - x0, y1 - y0)
        if tip not in self._drawn:
            while len(self._drawn) > 24: self._drawn.pop(next(iter(self._drawn)))
            self._drawn[tip] = self._draw((x0, y0), end)
        big = self._drawn[tip]; self._img, self._rough = None, big
        pv = {"center": (0, 0), "left": (-self.out[0], 0), "right": (self.out[0], 0), "top": (0, -self.out[1]), "bottom": (0, self.out[1])}.get(self.own, end if end is not None else (0, 0))
        self.pivot = (pv[0] - x0, pv[1] - y0); self.pos = (self.mid[0] + pv[0], self.mid[1] + pv[1])

    def _end(self, tip):
        """Where the tail ends, from the middle of the bubble; None when the point is inside it."""
        if tip is None: return None
        far = math.hypot(*tip)
        if far < 1: return None
        d = np.array(tip) / far; edge = 1 / ((abs(d[0]) / self.rx) ** 2.5 + (abs(d[1]) / self.ry) ** 2.5) ** 0.4
        if far < edge + 14: return None
        return d * (far - min((far - edge) * (1 - self.reach), self.near * (1 - self.reach) / 0.2))

    def _draw(self, zero, end):
        q = FINE; img = Image.new("RGBA", (self.size[0] * q, self.size[1] * q), self.ink[:3] + (0,)); d = ImageDraw.Draw(img); w = self.line
        to = lambda pts: [((x - zero[0]) * q, (y - zero[1]) * q) for x, y in pts]
        parts = [] if self.only_tail else [self.shape]; dots = []
        if end is not None:
            dirn = end / np.hypot(*end); side = np.array([-dirn[1], dirn[0]]); half = min(max(min(self.rx, self.ry) * 0.24, 13), 34)
            if self.kind == "thought":      # small clouds on the way
                edge = 1 / ((abs(dirn[0]) / self.rx) ** 2.5 + (abs(dirn[1]) / self.ry) ** 2.5) ** 0.4 + half * 0.5; far = np.hypot(*end)
                dots = [(dirn * (edge + (far - edge) * k), half * r) for k, r in ((0.3, 0.62), (0.68, 0.42), (1.0, 0.26))]
            else:       # it leaves the bubble broad and bends a little to its end
                root = dirn * min(self.rx, self.ry) * 0.45; k = np.linspace(0, 1, 18)[:, None]; bend = side * np.hypot(*(end - root)) * (0.10 if end[0] * end[1] > 0 else -0.10)
                line = root + (end - root) * k + bend * 4 * k * (1 - k) * k; thick = half * (1 - k) ** 0.85
                parts.append(np.vstack([line + side * thick, (line - side * thick)[::-1]]))
        def around(pts, r):     # a line around a form, drawn outside and inside of its edge
            p = to(pts); d.line([*p, p[0], p[1]], fill=self.ink, width=max(1, round(r * 2 * q)), joint="curve")
            if self.kind in ("shout", *SILENT):
                for x, y in p: d.ellipse((x - r * q, y - r * q, x + r * q, y + r * q), fill=self.ink)
        if w > 0:
            if self.kind == "whisper":      # a broken line
                for pts in parts:
                    pts, long = _walk(np.asarray(pts, float), 400); n = max(8, round(long / (w * 5.5)))
                    p = to(pts); per = 400 / n
                    for i in range(n): a, b = int(i * per), int((i + 0.58) * per); d.line(p[a:b + 1], fill=self.ink, width=max(1, round(2 * w * q)), joint="curve")
            else:
                for pts in parts: around(pts, w)
            for c, r in dots: x, y = to([c])[0]; r = (r + w) * q; d.ellipse((x - r, y - r, x + r, y + r), fill=self.ink)
        for pts in parts: d.polygon(to(pts), fill=self.fill)
        for c, r in dots: x, y = to([c])[0]; r *= q; d.ellipse((x - r, y - r, x + r, y + r), fill=self.fill)
        if self.only_tail: return img
        rs, font, lh, color, align, tw = self.words; asc, desc = font.getmetrics(); high = lh * (len(rs) - 1) * q + asc + desc
        cx, y = -zero[0] * q, -zero[1] * q - high / 2 + 0.04 * asc
        for r in rs:
            long = font.getlength(r); x = {"left": cx - tw * q / 2, "right": cx + tw * q / 2 - long}.get(align, cx - long / 2)
            d.text((x, y), r, font=font, fill=rgba(color)); y += lh * q
        return img

    @property
    def img(self):
        """In the pixels of the canvas, for effects."""
        if self._img is None: self._img = self._rough.resize(self.size, Image.LANCZOS)
        return self._img
    @img.setter
    def img(self, v): self._img, self._rough = v, None


class _Scaled:
    def __init__(self, font, k): self.font, self.k = font, k
    def getlength(self, s): return self.font.getlength(s) * self.k


# ---------- where a point of a layer is ----------

def named(scene, name):
    """The layer of that name: a slide or a figure; a picture without a name goes by its file. A number is its place in the list."""
    import os
    if isinstance(name, int): return scene.layers[name]
    for own in (lambda l: l.spec.get("name"), lambda l: os.path.basename(str(l.spec.get("src") or ""))):
        hit = next((l for l in scene.layers if l.units and own(l) == name), None)
        if hit: return hit


def _inner(L): sp = L.units[0].sprite if L.units else None; return sp.scene if L.spec["type"] == "slide" and hasattr(sp, "scene") and not L.spec.get("strip") else None


def way(scene, to):
    """The names that lead to a layer: a name is looked for here, then in the slides of this one, and so on down; None = there is none."""
    names = [str(n) for n in to] if isinstance(to, (list, tuple)) else [str(to)]
    here = named(scene, names[0]) if names else None
    if here is not None:
        if len(names) == 1: return names
        rest = _inner(here) and way(_inner(here), names[1:])
        return [names[0], *rest] if rest else None
    level = [([], scene)]
    while level and len(names) == 1:
        level = [([*w, i], s) for w, sc in level for i, l in enumerate(sc.layers) if (s := _inner(l))]
        for w, s in level:
            if named(s, names[0]) is not None: return [*w, names[0]]


def at_end(scene, path):
    for n in path[:-1]: scene = _inner(named(scene, n))
    return named(scene, path[-1])


def on_canvas(scene, L, t, rest=False):
    """The matrix from the pixels of a layer's picture to the canvas of its slide at t, or None when it is out of the frame."""
    u = L.units[0]; sp = u.sprite; st = {} if rest else L.state(u, L.posed(t, u)[0], t); m = transform(st, sp.pivot, sp.pos)
    lm = L.move_matrix(t, rest)[0]; stage = L.stage(t) if L.stage and not rest else (None, 1)
    if stage is None: return None
    if L.carry and not rest: c = L.carry(t)[0]; lm = c if lm is None else mul(c, lm) if c is not None else lm
    for x in (lm, stage[0]):
        if x is not None: m = mul(x, m)
    return m


def through(L, p):
    """A place on the canvas inside a slide layer -> in the pixels of the slide's picture."""
    sp = L.units[0].sprite; slide = getattr(sp, "slide", sp); x, y = p[0] * slide.k, p[1] * slide.k
    if slide is sp: return x, y
    w = sp.window or (0, 0); return x - w[0] + sp.pad, y - w[1] + sp.pad


def where(scene, path, name=None, t=0.0, rest=False):
    """The place of a point of the layer at the end of `path` (names from this slide down) on the canvas of `scene`, or None."""
    L = named(scene, path[0])
    if L is None: return None
    u = L.units[0]; sp = u.sprite
    if len(path) > 1:
        inner = _inner(L)
        if inner is None: return None
        tt = sp.time(t - L.start); p = where(inner, path[1:], name, tt, rest)
        if p is None: return None
        if not rest and inner.camera: m = inner.camera.at(tt)[1]; p = (m[0] * p[0] + m[2], m[4] * p[1] + m[5])
        p = through(L, p)
    else: p = _point(L, u, name, t)
    m = on_canvas(scene, L, t, rest) if p else None
    return (m[0] * p[0] + m[1] * p[1] + m[2], m[3] * p[0] + m[4] * p[1] + m[5]) if m else None


def _point(L, u, name, t):
    sp = u.sprite; own = L.spec.get("points") or {}
    if name is None: name = "mouth" if "mouth" in own else "top"
    if name not in own:
        if name not in points.SIDES: return None
        if hasattr(sp, "source"): L.show(u, t, t - L.start)
        return points.inside(L, sp, name) or None
    if L.spec["type"] == "video" and not L.pose_list():      # it plays: the place on its way through the clip
        i = sp.source.index(t - L.start); at = points.along(own[name], (i or 0) / sp.source.clip.info["fps"])
        if at is None: return None
        x, y, w, h = L.part(); fx, fy, fw, fh = L.frame; ox, oy = sp.pos[0] - sp.pivot[0], sp.pos[1] - sp.pivot[1]
        return fx - ox + (at[0] - x) / w * fw, fy - oy + (at[1] - y) / h * fh
    pose = L.pose_number(L.pose_time.at(t)[0]) if L.pose_list() else None
    return points.inside(L, sp, name, pose) or None


def rect(scene, path):
    """The box [x, y, w, h] of a layer at rest on the canvas of `scene`."""
    L = named(scene, path[0]); m = on_canvas(scene, L, 0.0, True); sp = L.units[0].sprite
    if len(path) > 1:
        x, y, w, h = rect(_inner(L), path[1:]); a, b = through(L, (x, y)), through(L, (x + w, y + h))
        p = getattr(sp, "pad", 0); W, H = sp.size; a, b = (max(a[0], p), max(a[1], p)), (min(b[0], W - p), min(b[1], H - p))     # what the panel shows of it
    elif L.frame: x, y, w, h = L.frame; return [x, y, w, h]
    elif hasattr(sp, "body"): return list(sp.body)
    else: p = getattr(sp, "pad", 0); W, H = sp.pixels()[1]; a, b = (p, p), (W - p, H - p)
    x0, y0 = m[0] * a[0] + m[2], m[4] * a[1] + m[5]; return [x0, y0, max(m[0] * b[0] + m[2] - x0, 1), max(m[4] * b[1] + m[5] - y0, 1)]
