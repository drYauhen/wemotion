"""A drawn figure with named parts: several poses in one SVG file, and fills, colours and moves that find a part by its name.

The file. A part is named by its id or by a class: one word for what it is, always singular, then what tells it from the others.
    leg, leg-left              `leg` in a score takes every leg there is, `leg-left` one; a pair drawn as one shape is only `leg`
    leg-front-left             more words for more legs: a cat's `leg-left` is both left ones, its `leg-front` both front ones
    left, right                those of the figure, not of who looks at it
    coco-leg-left              in a group with the id `coco` the id of a part begins with it; the name is what comes after
    main, foot, head           general names. A figure that has none of its own takes GENERAL: `main` finds clothes, `foot` finds shoes
    c1, c2, c3                 classes: which colour of the palette the path gets when a part takes the plain colours of its outfit
    part-1, part-2 ...         numbered parts, for `parts one by one` in a score (motion/score.py)
    pose-1, coco-pose-1        a group with one pose (or class="pose"); all but the first have display="none", so any viewer shows the
                               first one. Ids are unique in a file, so a part of it is `coco-pose-1-leg-left`, the name stays `leg-left`
A part inside a part (an eye in the head) moves with it and can also be asked for itself. It is not painted with it: a net on the `leg`
leaves the shoe and the shadow in the same group alone.
    data-pivot="384,233"       the joint a part turns around, in the units of the file (WeVector writes it); without it, its middle

An outfit, in `outfits:` of the project: a palette for a light and for a dark background, and what the parts wear.
    Go Go:
      light: {main: "#FF5A3C", second: "#FFD23F", accent: "#FFF6ED"}
      dark: {main: "#7A5CFF", second: "#00E5D0", accent: "#FF4FA3"}
      wear: {clothes: colors, shoes: accent, legs: running net}
What a part wears: the name of a fill, a colour of the palette, "#RRGGBB", `colors` (c1 c2 c3) or {fill: stripes, size: 40, ...}."""
import functools, math, re
import xml.etree.ElementTree as ET
from . import graphics
from .graphics import rgba
from .svg import SvgSource, SvgDoc, _local, _fmt, renderer

ROLES = ("main", "second", "accent")
GENERAL = {"main": ("clothes", "body"), "foot": ("shoe", "paw")}
WORDS = {"main", "foot", "head", "clothes", "body", "shoe", "paw", "leg", "arm", "hand", "eye", "brow", "ear", "nose", "mouth", "hair", "tail", "skin", "part"}     # one of these makes a drawing a figure; it can have other parts too
RAINBOW = ["#ff4b4b", "#ff9f2e", "#ffe14d", "#3fd07a", "#3aa0ff", "#a35cff"]


def hexed(c): return "#%02x%02x%02x" % tuple(round(v) for v in c[:3])
def between(a, b, p): return a if p <= 0 else b if p >= 1 else hexed([x + (y - x) * p for x, y in zip(rgba(a), rgba(b))])


def palette(outfit, dark):
    """The colours of an outfit on a background that is so dark (0..1). Without a dark palette the light one stays."""
    a = outfit.get("light") or outfit.get("dark") or {}; b = outfit.get("dark") or a
    return {r: between(a.get(r) or b.get(r) or "#888888", b.get(r) or a.get(r) or "#888888", dark) for r in ROLES}


# ---------- fills: what is drawn on a part. fn(palette, its own colour, settings, beat) -> (tile width, height, angle, shift x, y, SVG of the tile) ----------

FILLS = {}
def fill(name, about, **k):
    def deco(fn): FILLS[name] = (fn, about, k); return fn
    return deco


def _rects(colors, size): return "".join(f'<rect x="{_fmt(i * size)}" y="-1" width="{_fmt(size + 0.6)}" height="{size * len(colors) + 2}" fill="{c}"/>' for i, c in enumerate(colors))


@fill("stripes", "two colours of the palette in stripes", size=26, angle=20, speed=0)
@fill("running stripes", "stripes that move, one a beat", size=26, angle=20, speed=1)
def _stripes(p, own, o, beat): s = o["size"]; return 2 * s, 2 * s, o["angle"], beat * o["speed"] * s, 0, _rects([p["main"], p["second"]], s)

@fill("rainbow", "six bright stripes that move; its colours are its own", size=22, angle=70, speed=1)
def _rainbow(p, own, o, beat): s = o["size"]; return 6 * s, 6 * s, o["angle"], beat * o["speed"] * s, 0, _rects(RAINBOW, s)

@fill("net", "a net in the accent colour, the part is seen through it", size=20, angle=0, speed=0, line=2.2)
@fill("running net", "a net that slides down", size=20, angle=0, speed=0.5, line=2.2)
def _net(p, own, o, beat):
    w, h = o["size"], o["size"] * 1.5
    return w, h, o["angle"], 0, beat * o["speed"] * h, (f'<rect x="-1" y="-1" width="{w + 2}" height="{h + 2}" fill="{own}"/>'
        f'<path d="M0 0L{w} {h}M0 {h}L{w} 0" stroke="{p["accent"]}" stroke-width="{o["line"]}" fill="none"/>')

@fill("dots", "dots of the second colour on the first", size=30, angle=0, speed=0)
def _dots(p, own, o, beat):
    s = o["size"]; dot = lambda x, y: f'<circle cx="{x}" cy="{y}" r="{s * 0.2}" fill="{p["second"]}"/>'
    return s, s, o["angle"], 0, beat * o["speed"] * s, f'<rect x="-1" y="-1" width="{s + 2}" height="{s + 2}" fill="{p["main"]}"/>' + dot(s / 4, s / 4) + dot(s * 3 / 4, s * 3 / 4)


def worn(v):
    """(kind, name, settings) of what a part wears, or None when there is no such thing."""
    o = {k: x for k, x in v.items() if k != "fill"} if isinstance(v, dict) else {}; name = v.get("fill") if isinstance(v, dict) else v
    if name in FILLS: return "fill", name, {**FILLS[name][2], **o}
    if name in ROLES or name == "colors" or isinstance(name, str) and re.fullmatch(r"#[0-9A-Fa-f]{6}", name): return "color", name, o
    return None


# ---------- moves of a part: fn(settings, beats since it began) -> what is added to it ----------

MOVES = {}
def move(name, about, **k):
    def deco(fn): MOVES[name] = (fn, about, k); return fn
    return deco

def _up(u, long): return math.sin(math.pi * u / long) if 0 <= u < long else 0.0

@move("bounce", "jumps up and comes back", height=26, long=0.8)
def _bounce(o, u): return {"y": -o["height"] * _up(u, o["long"])}
@move("swell", "gets larger for a moment", by=0.14, long=0.8)
def _swell(o, u): s = 1 + o["by"] * _up(u, o["long"]); return {"sx": s, "sy": s}
@move("blink", "closes and opens again, for eyes: one of a pair winks", long=0.5)
def _blink(o, u): return {"sy": 1 - 0.92 * _up(u, o["long"])}
@move("swing", "swings to one side and back", angle=12, long=0.9)
def _swing(o, u): return {"rotate": o["angle"] * math.sin(2 * math.pi * u / o["long"]) if 0 <= u < o["long"] else 0.0}
@move("turn", "turns to an angle and stays there until the next turn; 0 = as it is drawn, more = clockwise. Not the same in every pose", to=30, by=1.0)
def _turn(o, u): p = min(max(u / max(o["by"], 1e-6), 0.0), 1.0); return {"to": o["to"], "part": p * p * (3 - 2 * p)}


# ---------- names ----------

def _pivot(n):
    v = re.findall(r"-?[\d.]+", n.base.get("data-pivot", "")); return (float(v[0]), float(v[1])) if len(v) == 2 else None
def _is_pose(el): return "pose" in el.get("class", "").split() or bool(re.search(r"(^|-)pose-\d+$", _plain(el.get("id", ""))))
def _plain(id): return re.sub(r"[_\s]+", "-", id.strip().lower()).strip("-")      # editors write spaces and copies as `Shoe_left_1_`


def named(root):
    """{element: its names} of a drawing."""
    out = {}
    def walk(el, owner):
        own = _plain(el.get("id", "")); name = own[len(owner) + 1:] if owner and own.startswith(owner + "-") else own; name = re.sub(r"^pose-\d+-?", "", name)
        names = {c for c in el.get("class", "").split() if c != "pose"}
        whole = not owner and own and _local(el.tag) == "g" and own.split("-")[0] not in WORDS and not _is_pose(el)      # the group of the whole figure, no part of it
        if name and not whole and not _is_pose(el) and _local(el.tag) in SHAPES: names.add(name)
        if names: out[el] = names
        for c in el: walk(c, own if whole else owner)
    if isinstance(root.tag, str): walk(root, "")
    return out

SHAPES = ("g", "path", "rect", "circle", "ellipse", "polygon", "polyline", "line", "text", "use", "image")


def fits(asked, name):
    """Whether a part with this name is meant: the same first word, and every other word that was asked for."""
    a, n = str(asked).split("-"), name.split("-"); return a[0] == n[0] and set(a[1:]) <= set(n[1:])


def meant(asked, names):
    """What was asked for, in the words of a figure with these names: a general name may stand for another one. None: there is no such part."""
    word, *rest = str(asked).split("-")
    return next((x for w in (word, *GENERAL.get(word, ())) if any(fits(x := "-".join([w, *rest]), n) for n in names)), None)


# ---------- the figure ----------

@functools.lru_cache(maxsize=64)
def split(text):
    """The poses of a file as SVG texts of their own; a file without poses is one."""
    root = ET.fromstring(text); n = sum(map(_is_pose, root.iter()))
    out = []
    for k in range(n):
        r = ET.fromstring(text); i = 0
        for parent in list(r.iter()):
            for el in list(parent):
                if not _is_pose(el): continue
                if i == k: el.attrib.pop("display", None)
                else: parent.remove(el)
                i += 1
        out.append(ET.tostring(r, encoding="unicode"))
    return out or [text]


@functools.lru_cache(maxsize=128)
def parts(text):
    """The names of the parts in a file; none when it is a drawing without parts of a figure."""
    all_ = frozenset().union(*named(ET.fromstring(text)).values()); return all_ if any(n.split("-")[0] in WORDS for n in all_) else frozenset()


class Figure:
    """A source for the compositor, like SvgSource, that is dressed: `dress(t)` says what its parts wear and do at t (motion/score.py),
    `pose(t)` which pose it is in."""
    def __init__(self, text, width=None, scale=1.0, animate=None):
        self.names = parts(text); self.poses = [SvgSource(p, width, scale, animate) for p in split(text)]; self.size = self.poses[0].size
        self.pose, self.dress, self._last = (lambda t: 0), None, None
        self.rough = False               # in the preview of the editor it may be drawn smaller than it is (graphics.MovingSprite)
        self.keep = ()                   # parts that the score leaves alone, also when it asks for more than them: `leg` without `leg-left`
        self._names = {id(p): {p.doc.by_el[el]: n for el, n in named(p.doc.root).items() if el in p.doc.by_el} for p in self.poses}

    def frame(self, t):
        look = self.dress(t) if self.dress else None; k = self.pose(t) % len(self.poses); part = graphics.detail() if self.rough and graphics.detail() < 1 else self.poses[k].finer(); key = (k, round(t, 4), repr(look), part)
        if self._last is None or self._last[0] != key: self._last = key, self._draw(self.poses[k], t, look, part)
        return self._last[1]

    def push(self, part, fn):
        """Like SvgSource.push, in every pose; a part goes by its name in the figure, too, and turns in its joint."""
        return any([p.push(part, fn, None if str(part)[:1] in "#.*" else self._find(p, part), _pivot) for p in self.poses])

    def _find(self, src, asked, keep=()):
        """The nodes of a part, the outermost ones; those of `keep` stay out."""
        names = self._names[id(src)]; want = meant(asked, {x for n in names.values() for x in n})
        if want is None: return []
        at = src.doc.by_el; not_ = {n for n, ns in names.items() for k in keep if any(fits(meant(k, self.names) or k, x) for x in ns)}; out = []
        def walk(el, inside):
            n = at.get(el)
            if n in not_: return
            inside = inside or any(fits(want, x) for x in names.get(n, ()))
            if inside and not (not_ and any(at.get(e) in not_ for e in el.iter())): out.append(n); return
            for c in el: walk(c, inside)
        walk(src.doc.root, False); return out

    def _own(self, src, n, asked):
        """The elements that are painted with a part: other parts that lie in it keep what they wear."""
        names = self._names[id(src)]; want = meant(asked, {x for ns in names.values() for x in ns}); at = src.doc.by_el; out = []
        def walk(el):
            m = at.get(el); mine = {x for x in names.get(m, ()) if not re.fullmatch(r"c\d", x)}
            if m is None or m is not n and mine and not any(fits(want, x) for x in mine): return
            out.append(m.uid)
            for c in el: walk(c)
        walk(n.el); return out

    def _draw(self, src, t, look, part=1.0):
        if not look: return src.frame(t)
        colors, wear, moves, beat = look; doc = src.doc; root = ET.fromstring(src.svg_at(t)); els = {e.get("data-wm"): e for e in root.iter()}; defs = {}
        for name, v, score in wear:               # the later one lies over the earlier one; score: from a line, not from the outfit
            got = worn(v)
            for n in self._find(src, name, self.keep if score else ()) if got else ():
                for e in map(els.get, self._own(src, n, name)):
                    if _local(e.tag) in ("g", "defs"): continue
                    base = doc.nodes[int(e.get("data-wm"))].base; own = base.get("fill", "#000000")
                    if own == "none": continue
                    paint = self._paint(got, colors, own, set(base.get("class", "").split()) | set(n.base.get("class", "").split()), beat, defs)
                    if base.get("stroke") == own: e.set("stroke", paint)      # a hairline of the same colour closes the gaps between the paths
                    e.set("fill", paint)
        todo = {}
        for asked, name, o, u in moves:
            fn, _, usual = MOVES[name]
            for n in self._find(src, asked, self.keep): todo.setdefault(n.uid, (n, []))[1].append(fn({**usual, **o}, u))
        doc.measure([n for n, _ in todo.values() if _pivot(n) is None])
        for uid, (n, ds) in todo.items():
            x, y, r = (sum(d.get(k, 0.0) for d in ds) for k in ("x", "y", "rotate")); sx, sy = (math.prod(d.get(k, 1.0) for d in ds) for k in ("sx", "sy"))
            a = 0.0
            for d in ds:                          # turns, the earlier ones first (motion/score.py)
                if "to" in d: a += (d["to"] - a) * d["part"]
            r += a
            if (x, y, r, sx, sy) == (0, 0, 0, 1, 1): continue
            cx, cy = _pivot(n) or n.origin("center"); e = els[uid]
            e.set("transform", f"translate({_fmt(cx + x)} {_fmt(cy + y)}) rotate({_fmt(float(r))}) scale({_fmt(sx)} {_fmt(sy)}) translate({_fmt(-cx)} {_fmt(-cy)}) " + e.get("transform", ""))
        text = ET.tostring(root, encoding="unicode")
        if defs:
            made = "".join(f'<pattern id="{i}" patternUnits="userSpaceOnUse" width="{_fmt(float(w))}" height="{_fmt(float(h))}" patternTransform="rotate({a}) translate({_fmt(float(x % w))} {_fmt(float(y % h))})">{body}</pattern>' for i, (w, h, a, x, y, body) in defs.values())
            at = text.index(">", text.index("<svg")) + 1; text = text[:at] + f"<defs>{made}</defs>" + text[at:]
        return renderer().render(text, [max(1, round(v * part)) for v in src.size], fonts=doc.has_text)

    @staticmethod
    def _paint(got, colors, own, classes, beat, defs):
        kind, name, o = got
        if kind == "color": return name if name.startswith("#") else colors["accent" if "c3" in classes else "second" if "c2" in classes else "main"] if name == "colors" else colors[name]
        key = (name, repr(o), own if "net" in name else None)
        if key not in defs: defs[key] = f"wm-fill-{len(defs)}", FILLS[name][0](colors, own, o, beat)
        return f"url(#{defs[key][0]})"
