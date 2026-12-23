"""Behaviours that place the slides inside a slide. They see one level down only: what is inside those slides is their own.

    panels:                    # the slides stand side by side, all at once
      gap: 26                  # px between them
      margin: 26               # px around them
      direction: across        # across | down
      widths: [1.15, 0.9, 1]   # their shares, 1 when not said
      color: "#000000"         # what is seen between them (default: nothing)
      shadow: true
      frame: {kind: torn}      # one frame for all (motion/frames.py); a slide's own `frame` wins

A slide in it can say `in_panels: over` (it is no panel but lies over them) or `in_panels: behind`: seen only through the
panels, under their frames. Other layers are never panels, and can be `behind` too. A panel shows its slide as large as it
takes to fill the panel; `focus: [0.5, 0.5]` is the part that is seen, `scale` more than 1 comes closer.

    carousel:                  # the slides are whole screens in a row that scrolls from one to the next
      time: 3.4                # s, a change: out of the screen, along the row, into the next. Its middle is the next one's start
      fill: true               # between the changes the screen fills the frame; false: the row is always seen
      front: 0.66              # size of the current screen in the row
      side: 0.46               # and of its neighbours
      shade: 0.38              # how bright they are
      gap: 70                  # px between them
      direction: across        # across | down
      ring: true               # the last one stands before the first
      begin: front             # front: a screen starts to play when it comes to the front | seen: as soon as it is seen

Both are part of the slide's content, like its layers, and work in the project itself as well."""
import math
from . import easing, events, frames
from .graphics import transform
from .presets import P, SCHEMA

WAYS = ["across", "down"]
SCHEMA["panels"] = {"gap": P(26, 0, 600, "between the panels", "px"), "margin": P(26, 0, 600, "around the panels", "px"),
                    "direction": P("across", choices=WAYS)}
SCHEMA["carousel"] = {"time": P(3.4, 0.4, 20, "how long a change takes", "s"), "front": P(0.66, 0.1, 1, "size of the current screen in the row"),
                      "side": P(0.46, 0.05, 1, "size of its neighbours"), "shade": P(0.38, 0, 1, "how bright the neighbours are"),
                      "gap": P(70, 0, 600, "between the screens", "px"), "direction": P("across", choices=WAYS),
                      "begin": P("front", doc="when a screen starts to play", choices=["front", "seen"])}


events.role("front", "Center"); events.role("side", "Neighbors")
events.behaviour("panels")
events.behaviour("carousel", says=["in", "out", "moves", "starts", "stops", "grows", "grown", "shrinks"], roles=["front", "side"])


def _get(kind, o, key):
    d = SCHEMA[kind][key]; v = o.get(key, d.default)
    if d.choices: return v if v in d.choices else d.default
    return min(max(float(v), d.min), d.max)


# ---------- panels ----------

def is_panel(layer): return layer.get("type") == "slide" and layer.get("in_panels") not in ("over", "behind")


def boxes(o, n, size):
    """[(x, y, w, h)] of n panels."""
    gap, margin = _get("panels", o, "gap"), _get("panels", o, "margin"); down = _get("panels", o, "direction") == "down"
    long, across = (size[1], size[0]) if down else size
    ws = [max(float(v), 0.05) if isinstance(v, (int, float)) else 1.0 for v in (o.get("widths") or [])[:n]]; ws += [1.0] * (n - len(ws))
    room = max(long - 2 * margin - gap * (n - 1), n * 8.0); a, out = margin, []
    for w in ws:
        d = room * w / sum(ws); lo, hi = round(a), round(a + d); a += d + gap
        c0, c1 = round(margin), max(round(across - margin), round(margin) + 8)
        out.append((c0, lo, c1 - c0, hi - lo) if down else (lo, c0, hi - lo, c1 - c0))
    return out


def panels(layers, scene):
    """The layers with every panel told its box, or the same list when the slide has no panels."""
    o = scene.get("panels")
    if not isinstance(o, dict): return layers
    mine = [i for i, l in enumerate(layers) if is_panel(l)]; out = list(layers)
    for k, (i, (x, y, w, h)) in enumerate(zip(mine, boxes(o, len(mine), (scene["width"], scene["height"])))):
        l = {k_: v for k_, v in out[i].items() if k_ != "strip"}
        l.update(_box=(w, h), position=[x + w / 2, y + h / 2])
        if o.get("shadow", True): l.setdefault("ground_shadow", {})
        if isinstance(o.get("frame"), dict) and "frame" not in l: l["frame"] = {**o["frame"], "seed": int(o["frame"].get("seed", 1)) + 7 * k}
        out[i] = l
    return out


def order(layers):
    """The order to draw in: what goes behind the frames comes right after the last panel."""
    last = max((i for i, l in enumerate(layers) if is_panel(l)), default=-1)
    behind = [i for i, l in enumerate(layers) if l.get("in_panels") == "behind"]
    return [i for i in range(last + 1) if i not in behind] + behind + [i for i in range(last + 1, len(layers)) if i not in behind]


def window(layer, size):
    """(scale, box in the scaled picture) that fills the panel with a slide of `size`."""
    w, h = layer["_box"]; k = max(w / size[0], h / size[1]) * max(float(layer.get("scale", 1.0)), 1.0)
    if abs(k - 1) < 0.004 and size[0] >= w and size[1] >= h: k = 1.0
    f = layer.get("focus") or [0.5, 0.5]; big = (max(w, round(size[0] * k)), max(h, round(size[1] * k)))
    x, y = (round((b - s) * min(max(float(v), 0.0), 1.0)) for b, s, v in zip(big, (w, h), f))
    return k, (x, y, x + w, y + h)


# ---------- carousel ----------

class Carousel:
    """The row of screens. `spans`: [(start, end)] of the screens in the order they come."""
    OUT, ALONG, INTO = (0.0, 0.27), (0.36, 0.64), (0.73, 1.0)   # parts of a change

    def __init__(self, o, spans, size):
        g = lambda key: _get("carousel", o, key)
        self.spans, self.size, self.n = spans, size, len(spans)
        self.fill, self.ring, self.begin = bool(o.get("fill", True)), bool(o.get("ring", True)) and self.n > 1, g("begin")
        self.front, self.side, self.shade, self.gap, self.down = g("front"), g("side"), g("shade"), g("gap"), g("direction") == "down"
        self.changes = []   # [(from, to)]: change i leads from screen i to the next
        for (a0, b0), (a1, b1) in zip(spans, spans[1:]):
            half = min(g("time") / 2, 0.48 * max(a1 - a0, 0.02), 0.48 * max(b1 - a1, 0.02)); self.changes.append((a1 - half, a1 + half))

    def where(self, t):
        """(which screen is in the middle, a fraction on the way; how much it fills the frame 0..1)"""
        ease = easing.get("inOutCubic"); part = lambda p, ab: ease(min(max((p - ab[0]) / (ab[1] - ab[0]), 0.0), 1.0))
        c = 0.0
        for i, (a, b) in enumerate(self.changes):
            if t >= b: c = i + 1.0; continue
            if t <= a: break
            p = (t - a) / (b - a)
            return (i + part(p, self.ALONG), 1 - part(p, self.OUT) + part(p, self.INTO)) if self.fill else (i + ease(p), 0.0)
        return c, 1.0 if self.fill else 0.0

    def place(self, i, t):
        """(shift along the row, scale, brightness) of the screen at place i, or None when it is out of the frame."""
        c, z = self.where(t); d = i - c; L = self.size[1 if self.down else 0]
        near = max(0.0, 1 - abs(d)); hop = near * near * (3 - 2 * near)
        k = self.side + (self.front - self.side) * hop; light = self.shade + (1 - self.shade) * hop
        row = min(abs(d), 1) * ((self.front + self.side) / 2 * L + self.gap) + max(abs(d) - 1, 0) * (self.side * L + self.gap)
        x = math.copysign(row, d) * (1 - z) + d * (L + self.gap) * z
        k += (1 - k) * z; light += (1 - light) * z
        return None if abs(x) - k * L / 2 >= L / 2 else (x, k, light)

    def cast(self, i):
        """What the screen at place i is at a time: the one in front or a neighbor of it, in between a part of both."""
        def front(t): near = max(0.0, 1 - abs(i - self.where(t)[0])); return near * near * (3 - 2 * near)
        return {"front": front, "side": lambda t: 1 - front(t)}

    def tell(self, layer, i):
        """Says what lasts for the screen at place i: the row moves for all that are seen, one gets smaller, the next one grows."""
        speed = lambda p: 4 * min(p, 1 - p) ** 2
        for j, (a, b) in enumerate(self.changes):
            part = lambda ab: (a + (b - a) * ab[0], a + (b - a) * ab[1]); x, y = part(self.ALONG) if self.fill else (a, b)
            if any(self.place(i, x + (y - x) * q / 8) for q in range(9)): layer.during("moves", x, y, speed)
            if self.fill and i == j: layer.during("shrinks", *part(self.OUT), speed)
            if self.fill and i == j + 1: layer.during("grows", *part(self.INTO), speed)

    def arrives(self, i):
        """When change i has brought the next screen to the middle."""
        a, b = self.changes[i]
        return a + (b - a) * (self.ALONG[1] if self.fill else 1.0)

    def seen_from(self, i):
        """The first moment the screen at place i can be seen."""
        if i <= 0 or (i == 1 and not self.fill): return min(0.0, self.spans[0][0])
        return self.changes[max(i - 2, 0)][0]

    def stage(self, i):
        """fn(t) -> (matrix or None, brightness), or None when it is out of the frame."""
        mid = (self.size[0] / 2, self.size[1] / 2)
        def at(t):
            p = self.place(i, t)
            if p is None: return None
            x, k, light = p
            if abs(x) < 1e-6 and abs(k - 1) < 1e-6: return None, light
            return transform({"y" if self.down else "x": x, "sx": k, "sy": k}, mid, mid), light
        return at


def row(layers, scene):
    """The carousel of a scene and the indexes of its screens in the order they come, or (None, [])."""
    o = scene.get("carousel")
    if not isinstance(o, dict): return None, []
    mine = sorted((i for i, l in enumerate(layers) if l.get("type") == "slide" and l.get("in_carousel") != "over"), key=lambda i: layers[i]["start"])
    if not mine: return None, []
    return Carousel(o, [(layers[i]["start"], layers[i]["start"] + layers[i]["duration"]) for i in mine], (scene["width"], scene["height"])), mine
