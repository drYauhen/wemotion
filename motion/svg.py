"""SVG layer: the animation lives in our model, not in the SVG.

    SVG file --parse--> node graph (elements addressed by #id, .class or tag)
    tracks / behaviours --evaluate(t)--> per-element properties (x, y, rotate, scale, opacity, fill, ...)
    properties written into a copy of the graph --> SVG text --renderer--> RGBA image

The renderer is swappable (see Renderer); resvg (resvg_py) is the default. SMIL/CSS animation inside the file is
ignored on purpose: one source of truth for time, so the frame at t is always the same.

Layer spec:
    - type: svg
      src: assets/shapes.svg
      width: 900                       # rendered size; vector, so it stays crisp
      animate:
        - {target: "#ball", behavior: bounce, params: {height: 260, period: 1.0}}
        - {target: "#tri", behavior: spin, params: {speed: 120}}
        - target: ".dot"
          prop: opacity                # keyframe track: [time, value, easing to this key]
          keys: [[0, 0], [0.4, 1, outCubic]]
          stagger: 0.1                 # each matched element starts a bit later
        - {target: "#title", prop: fill, keys: [[0, "#FFFFFF"], [1, "#FFD23F"]], loop: 2, yoyo: true}

Transform props (x, y, rotate, scale, sx, sy) act around the element's own box (`origin: center|bottom|top|left|
right` or `[x, y]` in SVG units). Any other numeric prop (r, stroke-width, ...) sets that attribute;
fill / stroke / stop-color interpolate colors. Elements are assumed to have no transformed ancestors (v1).
"""
import copy, io, math, re
import xml.etree.ElementTree as ET
from PIL import Image
from . import easing
from .graphics import FONT_DIRS, rgba

SVG_NS = "http://www.w3.org/2000/svg"
ET.register_namespace("", SVG_NS)
ET.register_namespace("xlink", "http://www.w3.org/1999/xlink")

TRANSFORM_PROPS = {"x", "y", "rotate", "scale", "sx", "sy"}
COLOR_PROPS = {"fill", "stroke", "stop-color", "color"}


def _local(tag): return tag.rsplit("}", 1)[-1]


def _num(s, default=None):
    m = re.match(r"\s*(-?[\d.]+(?:e-?\d+)?)", str(s or ""))
    return float(m.group(1)) if m else default


# ---------------------------------------------------------------- renderers

class Renderer:
    """Turns SVG text into an RGBA image of the given size. Swap for another backend (Skia, a browser...)."""
    def render(self, svg_text, size): raise NotImplementedError


class ResvgRenderer(Renderer):
    def __init__(self):
        import os
        import resvg_py
        self._r = resvg_py
        # resvg already loads the system font folders (incl. ~/Library/Fonts); add only our own ones
        system = ("/System/", "/Library/Fonts", os.path.expanduser("~/Library/Fonts"), "/usr/share/fonts", "C:/Windows")
        self.font_dirs = [d for d in FONT_DIRS if os.path.isdir(d) and not d.startswith(system)]

    def render(self, svg_text, size, fonts=True):
        kw = dict(width=int(size[0]), height=int(size[1]))
        if not fonts: kw["skip_system_fonts"] = True
        elif self.font_dirs: kw["font_dirs"] = self.font_dirs
        png = self._r.svg_to_bytes(svg_string=svg_text, **kw)
        return Image.open(io.BytesIO(bytes(png))).convert("RGBA")


_RENDERER = None

def renderer():
    global _RENDERER
    if _RENDERER is None: _RENDERER = ResvgRenderer()
    return _RENDERER


# ---------------------------------------------------------------- node graph

class Node:
    """One SVG element we can animate: the element, its original attributes, its box in SVG units."""
    def __init__(self, el, uid):
        self.el, self.uid = el, uid
        self.base = dict(el.attrib)
        self.box = None   # (x0, y0, x1, y1) in SVG user units, measured on first use

    def origin(self, mode):
        if isinstance(mode, (list, tuple)): return float(mode[0]), float(mode[1])
        x0, y0, x1, y1 = self.box or (0, 0, 0, 0)
        return {"center": ((x0 + x1) / 2, (y0 + y1) / 2), "bottom": ((x0 + x1) / 2, y1), "top": ((x0 + x1) / 2, y0),
                "left": (x0, (y0 + y1) / 2), "right": (x1, (y0 + y1) / 2)}[mode]


class SvgDoc:
    """A parsed SVG: the element tree plus an index of the elements by id, class and tag."""
    def __init__(self, text):
        self.root = ET.fromstring(text)
        self.nodes = []
        for i, el in enumerate(self.root.iter()):
            if not isinstance(el.tag, str): continue
            el.set("data-wm", str(i))
            self.nodes.append(Node(el, str(i)))
        self.by_el = {n.el: n for n in self.nodes}
        self.size, self.view = self._geometry()
        self.has_text = any(_local(n.el.tag) == "text" for n in self.nodes)

    def _geometry(self):
        vb = [float(v) for v in re.split(r"[\s,]+", self.root.get("viewBox", "").strip()) if v] or None
        w, h = self.root.get("width"), self.root.get("height")
        w = _num(w) if w and "%" not in w else None
        h = _num(h) if h and "%" not in h else None
        if vb and len(vb) == 4:
            w = w or vb[2]; h = h or vb[3]
        w, h = w or 300.0, h or 150.0
        return (w, h), (vb if vb and len(vb) == 4 else [0, 0, w, h])

    def select(self, selector):
        """#id, .class, tag, or a comma-separated list of those. Returns nodes in document order."""
        out = []
        for part in str(selector).split(","):
            s = part.strip()
            for n in self.nodes:
                el = n.el
                hit = (s.startswith("#") and n.base.get("id") == s[1:]) or \
                      (s.startswith(".") and s[1:] in n.base.get("class", "").split()) or \
                      (s == "*" and n.el is not self.root) or _local(el.tag) == s
                if hit and n not in out: out.append(n)
        return out

    def ids(self):
        return [n.base["id"] for n in self.nodes if "id" in n.base]

    def measure(self, nodes):
        """Each node's box in SVG units, found by rendering it alone (works for paths and text too)."""
        r = renderer()
        vx, vy, vw, vh = self.view
        k = 4.0 if max(vw, vh) < 400 else 1.0      # small viewBoxes get a finer measuring grid
        size = (max(1, round(vw * k)), max(1, round(vh * k)))
        for n in nodes:
            if n.box is not None: continue
            root = copy.deepcopy(self.root)
            root.set("visibility", "hidden")
            for el in root.iter():
                if el.get("data-wm") == n.uid: el.set("visibility", "visible"); el.set("opacity", "1")
            img = r.render(ET.tostring(root, encoding="unicode"), size, fonts=self.has_text)
            bb = img.getchannel("A").getbbox()
            if bb:
                n.box = (vx + bb[0] / k, vy + bb[1] / k, vx + bb[2] / k, vy + bb[3] / k)
            else:
                n.box = (vx, vy, vx + vw, vy + vh)


# ---------------------------------------------------------------- tracks and behaviours

BEHAVIORS = {}

def behavior(name):
    def deco(fn): BEHAVIORS[name] = fn; return fn
    return deco


@behavior("bounce")
def _bounce(t, k):
    """Hops up and lands, like a ball. squash > 0 flattens it at each landing (use origin: bottom)."""
    period = k.get("period", 1.0); h = k.get("height", 120); sq = k.get("squash", 0.0)
    f = (t / period) % 1.0
    out = {"y": -h * 4 * f * (1 - f)}
    if sq:
        near = max(0.0, 1 - min(f, 1 - f) / 0.12)    # 1 at the landing, 0 a bit after
        out["sx"] = 1 + sq * near; out["sy"] = 1 - sq * near
    return out

@behavior("spin")
def _spin(t, k):
    """Turns at a steady speed, degrees per second."""
    return {"rotate": k.get("speed", 90) * t}

@behavior("swing")
def _swing(t, k):
    """Rocks back and forth (use origin: top for a pendulum)."""
    return {"rotate": k.get("angle", 15) * math.sin(2 * math.pi * t / k.get("period", 1.6))}

@behavior("pulse")
def _pulse(t, k):
    """Grows and shrinks."""
    s = 1 + k.get("amount", 0.12) * (0.5 - 0.5 * math.cos(2 * math.pi * t / k.get("period", 1.0)))
    return {"sx": s, "sy": s}

@behavior("float")
def _float(t, k):
    """Drifts up and down."""
    return {"y": k.get("distance", 12) * math.sin(2 * math.pi * t / k.get("period", 2.4))}

@behavior("blink")
def _blink(t, k):
    """Fades in and out."""
    lo = k.get("min", 0.2)
    return {"opacity": lo + (1 - lo) * (0.5 + 0.5 * math.cos(2 * math.pi * t / k.get("period", 1.2)))}


def _lerp(a, b, q):
    if isinstance(a, str) or isinstance(b, str):
        ca, cb = rgba(a), rgba(b)
        return "#%02X%02X%02X" % tuple(round(ca[i] + (cb[i] - ca[i]) * q) for i in range(3))
    return a + (b - a) * q


def _keys(keys, t):
    """Value at t from [[t, v], [t, v, easing], ...] or [{t, v, easing}]; the easing shapes the move into a key."""
    ks = [(k["t"], k["v"], k.get("easing", "inOutSine")) if isinstance(k, dict)
          else (k[0], k[1], k[2] if len(k) > 2 else "inOutSine") for k in keys]
    if not ks: return None
    if t <= ks[0][0]: return ks[0][1]
    for (t0, v0, _), (t1, v1, e) in zip(ks, ks[1:]):
        if t <= t1:
            q = (t - t0) / (t1 - t0) if t1 > t0 else 1.0
            return _lerp(v0, v1, easing.get(e)(q))
    return ks[-1][1]


class Track:
    """One `animate` entry: a behaviour or a keyframe track on the elements a selector matches."""
    def __init__(self, spec, doc):
        self.spec = spec
        self.nodes = doc.select(spec.get("target", "*"))
        self.origin = spec.get("origin", "center")

    def value(self, t, i):
        s = self.spec
        t = t - s.get("delay", 0) - i * s.get("stagger", 0)
        if t < 0 and "keys" not in s: return {}
        if "behavior" in s:
            fn = BEHAVIORS.get(s["behavior"])
            return fn(max(t, 0), s.get("params") or {}) if fn else {}
        if "keys" in s and s.get("prop"):
            loop = s.get("loop")
            if loop and t > 0:
                n, f = divmod(t, loop)
                t = loop - f if s.get("yoyo") and int(n) % 2 else f
            v = _keys(s["keys"], t)
            return {} if v is None else {s["prop"]: v}
        return {}


def _combine(acc, d):
    for k, v in d.items():
        if k in ("scale", "sx", "sy", "opacity"): acc[k] = acc.get(k, 1.0) * v
        elif k in ("x", "y", "rotate"): acc[k] = acc.get(k, 0.0) + v
        else: acc[k] = v     # colors and attributes: the last track wins


def _fmt(v): return ("%.3f" % v).rstrip("0").rstrip(".") if isinstance(v, float) else str(v)


class SvgSource:
    """A time-varying RGBA source for the compositor: frame(t) renders the SVG as the tracks say at t."""
    def __init__(self, text, width=None, scale=1.0, animate=None, render_scale=1.0):
        self.doc = SvgDoc(text)
        w, h = self.doc.size
        k = (width / w) if width else scale
        self.size = (max(1, round(w * k)), max(1, round(h * k)))
        self.tracks = [Track(a, self.doc) for a in (animate or []) if isinstance(a, dict)]
        self.doc.measure({n for tr in self.tracks for n in tr.nodes
                          if any(p in TRANSFORM_PROPS for p in self._props(tr))})
        self._cache = {}

    @staticmethod
    def _props(tr):
        if "behavior" in tr.spec: return TRANSFORM_PROPS | {"opacity"}
        return {tr.spec.get("prop")}

    def evaluate(self, t):
        """{node: (props, origin)} for time t."""
        out = {}
        for tr in self.tracks:
            for i, n in enumerate(tr.nodes):
                props, origin = out.setdefault(n, ({}, tr.origin))
                _combine(props, tr.value(t, i))
        return out

    def svg_at(self, t):
        root = self.doc.root
        state = self.evaluate(t)
        for n in self.doc.nodes:          # start every frame from the original attributes
            n.el.attrib.clear(); n.el.attrib.update(n.base)
        for n, (p, origin) in state.items():
            el = n.el
            if any(k in p for k in TRANSFORM_PROPS):
                cx, cy = n.origin(origin)
                sx = p.get("scale", 1.0) * p.get("sx", 1.0); sy = p.get("scale", 1.0) * p.get("sy", 1.0)
                tf = (f"translate({_fmt(p.get('x', 0.0) + cx)} {_fmt(p.get('y', 0.0) + cy)}) "
                      f"rotate({_fmt(p.get('rotate', 0.0))}) scale({_fmt(sx)} {_fmt(sy)}) "
                      f"translate({_fmt(-cx)} {_fmt(-cy)})")
                if n.base.get("transform"): tf += " " + n.base["transform"]
                el.set("transform", tf)
            if "opacity" in p:
                el.set("opacity", _fmt(max(0.0, min(1.0, p["opacity"] * _num(n.base.get("opacity"), 1.0)))))
            for k, v in p.items():
                if k in TRANSFORM_PROPS or k == "opacity": continue
                el.set(k, v if isinstance(v, str) else _fmt(float(v)))
        return ET.tostring(root, encoding="unicode")

    def frame(self, t):
        key = round(t, 4)
        if key not in self._cache:
            if len(self._cache) > 8: self._cache.clear()
            self._cache[key] = renderer().render(self.svg_at(t), self.size, fonts=self.doc.has_text)
        return self._cache[key]


def catalog():
    import inspect
    from .tools import _params
    return [{"name": n, "params": _params(fn), "doc": (inspect.getdoc(fn) or "").split("\n")[0]}
            for n, fn in BEHAVIORS.items()]
