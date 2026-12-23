"""An inset: a slide seen through a window of its own that lies over the page. The boss in a circle while the others talk, a thought with a
clip in it, a magnifying glass, a screen that shows another panel.

    - type: slide
      name: Boss
      position: [1500, 260]      # the middle of the window
      scale: 1.6                 # closer, 1 = the picture just fills the window; `focus: [0.5, 0.2]` = the part that is seen. As in a panel
      visit: The call            # it comes and goes with that visit (motion/route.py); without a `duration` it stays until the visit is over
      edge: {kind: comic}        # any edge (motion/edges), the one of the page when it says nothing
      inset:
        of: Office               # what is seen: a panel, [Row, Office] when the name is not enough. Without it: the layers of this slide itself
        size: [320, 320]
        shape: circle            # box | circle | cloud | burst, or a figure of the library (motion/shapes.py)
        clock: scene             # scene: the time of the panel it shows, which goes on while the inset is there | own
        begin: start             # with a clock of its own: start | seconds | a marker of what is seen
        plays: true              # with a clock of its own: false = one still moment
        clip_end: hold           # a clip that is over: hold | loop | bounce; as on the page when it says nothing
        tail: {to: [Bar, Nova], point: head}     # small clouds that lead to the one who thinks it

The picture and the clock belong to what is seen, the window only looks at it. So one panel can be seen in several places at once, and
two windows with the time of the scene always show the same moment. The panel moves on with it, on the page too, for as long as the
inset is there. A song in it is heard from the panel only."""
import json
from functools import lru_cache
import numpy as np
from PIL import Image, ImageOps
from . import edges, shapes
from .graphics import rgba
from .presets import P, SCHEMA
from .route import Route, Times

FORMS = ["box", "circle", "cloud", "burst"]
SCHEMA["inset"] = {"shape": P("circle", doc="box, circle, cloud, burst or a figure of the library"), "clock": P("scene", doc="scene: the time of the panel it shows; own: a time of its own", choices=["scene", "own"]),
                   "clip_end": P("hold", doc="what a clip in it does when it is over", choices=["hold", "loop", "bounce"])}
TAIL = ("color", "line", "line_color", "reach")      # settings that the small clouds share with a bubble
SIZE = (320, 320)
CONTENT = ("use", "layers", "markers", "size", "styles", "panels", "living_frame", "carousel", "relay", "inside_effects", "music", "inside_off")


def is_inset(layer): return isinstance(layer.get("inset"), dict)


def _size(o): s = o.get("size") or SIZE; return tuple(max(8, round(float(v))) for v in s)


# ---------- its form ----------

def mask(shape, size, seed=1):
    """The form of the window, 255 inside; None = the whole box."""
    import cv2
    from .bubble import outline
    w, h = size; q = 4
    if shape == "box": return None
    if shape in ("cloud", "burst"): cs = [outline("thought" if shape == "cloud" else "shout", w / 2, h / 2, seed)]
    else:
        path = shapes.files().get(shape); a = np.linspace(0, 2 * np.pi, 240, endpoint=False)
        cs = shapes.outlines(path) if path and shape != "circle" else [np.stack([np.cos(a), np.sin(a)], 1)]
    pts = np.concatenate(cs); lo, hi = pts.min(0), pts.max(0); big = np.zeros((h * q, w * q), np.uint8)
    cv2.fillPoly(big, [np.round((c - lo) / (hi - lo) * (w * q - 1, h * q - 1)).astype(np.int32) for c in cs], 255)
    return Image.fromarray(big).resize((w, h), Image.BOX)


@lru_cache(48)
def _frame(edge, size, shape, seed, paper):
    o = json.loads(edge); m = mask(shape, size, seed); whole = m is None; more = 0 if whole else 2      # with nothing around it the form would have no side where it touches the box
    m = Image.new("L", size, 255) if whole else ImageOps.expand(m, more); made = edges.make(o, m, whole); pad = made.pad + more
    if paper and getattr(edges.EDGES.get((o or {}).get("kind")), "open", False):      # between the lines lies its own paper, not the picture under it
        back = Image.new("RGBA", made.sheet.size, rgba(paper)); back.putalpha(ImageOps.expand(m, made.pad)); back.alpha_composite(made.sheet); made.sheet = back
    return edges.Made(size, pad, made.share, made.sheet, None, made.mask)


def frame(edge, size, shape, seed=1, paper=None):
    """Its edge, ready to go around the picture (edges.Made); None for a box without one. paper: the color of the page."""
    return None if shape == "box" and not edges.known(edge) else _frame(json.dumps(edge, sort_keys=True), size, shape, seed, paper)


# ---------- what is seen in it, and when ----------

def _of(o, find): return find.way(o["of"]) if o.get("of") is not None else None


def looks(layers, find):
    """{way of a panel: [(from, to)]} of when an inset shows it with the time of the scene: the panel does not stand still then."""
    out = {}
    for l in layers:
        if not is_inset(l) or l["inset"].get("clock") == "own" or l.get("visit") is not None and "_leaves" not in l: continue
        n = _of(l["inset"], find)
        if n: out.setdefault(n, []).append((l["start"], l["start"] + l["duration"]))
    return out


def lasts(l, end, whole):
    """An inset of a visit that does not say how long: until the visit is over, and it leaves as a bubble does."""
    if not l.get("_open"): return l
    l = {**l, "duration": max(min(end + 0.3, whole) - l["start"], 0.1)}
    return l if l.get("out") or end >= whole else {**l, "out": {"preset": "pop", "duration": 0.3}}


def _seen(layers, scene, n, zero):
    """The panel at the end of the way: (the slide, when it begins on the page, its own time then, the size of its canvas or None)."""
    from .slides import content
    size = None
    for k, i in enumerate(n):
        l = content(layers[i], scene)[0]; first = float(l.get("from", 0.0)); at = zero + float(l.get("start", 0.0))
        if k + 1 < len(n): layers, zero, size = l.get("layers") or [], at - first, l.get("size") or size
    return l, at, first, l.get("size") or size


def fill(layers, scene, find, page, warn, route=None, way=(), zero=0.0):
    """The layers with every inset told its window, what is in it and its clock. find: a Route that knows the panels of this slide by name;
    route: the one of the page, where this slide is at `way` and its time 0 is at `zero`."""
    out = list(layers)
    for i, l in enumerate(layers):
        if not is_inset(l) or l.get("type") != "slide": continue
        o = l["inset"]; called = f"{l.get('name', 'Inset')}"; l = {k: v for k, v in l.items() if k != "strip"}; at = l["start"]; first = float(l.get("from", 0.0)); n = _of(o, find); scene_time = None
        shape = str(o.get("shape", "circle"))
        if shape not in FORMS and shape not in shapes.files(): warn(f"{called}: no figure “{shape}” in the library, a circle stands in for it"); shape = "circle"
        l.update(_box=_size(o), _shape=(shape, int(l.get("seed", 1)), page.get("color")))
        if o.get("of") is not None and n is None: warn(f"{called}: there is no panel “{o['of'] if isinstance(o['of'], str) else ' > '.join(map(str, o['of']))}” to show"); l["layers"] = []
        if n:
            seen, begins, first, size = _seen(layers, scene, n, 0.0)
            l = {**{k: v for k, v in l.items() if k not in CONTENT}, **{k: seen[k] for k in CONTENT if seen.get(k) is not None}, "_mute": True}
            if size: l["size"] = size
            if o.get("clock") != "own": scene_time = route.times((*way, *n), zero + begins, first, seen.get("markers")) if route else Times([(begins, first, True)])
        if scene_time: l["_times"] = scene_time, (zero if route else 0.0) + at
        else:
            b = o.get("begin", "start"); marks = {m.get("name"): m.get("t") for m in l.get("markers") or [] if isinstance(m, dict)}
            if isinstance(b, str) and b != "start" and marks.get(b) is None: warn(f"{called}: there is no marker “{b}” to begin with")
            own = float(b if isinstance(b, (int, float)) else first if b == "start" or marks.get(b) is None else marks[b]); l["_times"] = Times([(at, own, o.get("plays") is not False)]), at
        if "edge" not in l and isinstance(page.get("edge"), dict): l["edge"] = page["edge"]
        if o.get("clip_end") in ("hold", "loop", "bounce"): l["_clip_end"] = o["clip_end"]
        elif "clip_end" in page or "_clip_end" not in scene: l["_clip_end"] = page.get("clip_end", "hold")
        out[i] = l
    return out
