"""Behaviours that place the slides inside a slide. They see one level down only: what is inside those slides is their own.

    panels:                    # the slides stand side by side, all at once
      gap: 26                  # px between them
      margin: 26               # px around them
      direction: across        # across | down
      widths: [1.15, 0.9, 1]   # their shares, 1 when not said
      color: "#000000"         # what is seen between them (default: nothing)
      shadow: true
      edge: {kind: torn}       # one edge for all (motion/edges); a slide's own `edge` wins

A page with rows of different panels is panels in panels: `direction: down` outside, a slide with `panels` of its own for every row.
A slide in it can say `in_panels: over` (it is no panel but lies over them) or `in_panels: behind`: seen only through the
panels, under their frames. Other layers are never panels, and can be `behind` too. A panel shows its slide as large as it
takes to fill the panel; `focus: [0.5, 0.5]` is the part that is seen, `scale` more than 1 comes closer.

    comic:                     # a page of a comic: panels, and a camera that goes from one to the next like eyes that read
      gap: 22                  # gap, margin, direction, widths, color, shadow and edge as in `panels`, only that a page begins as paper
      color: "#F3EAD6"         # with ink frames around its panels
      edge: {kind: comic, params: {width: 5, style: double, shadow: 0.35}}

      camera:                  # it comes close to one panel after another; without it the whole page is seen
        time: 0.9              # s, a move
        room: 0.03             # how much is seen around the panel, a part of it
        close: 0.4             # 0 = the whole panel is seen, 1 = it fills the frame and is cut off: for a high panel in a wide frame
        frame: true            # (default) the panel it comes to keeps its whole frame on the screen: the sides that would be cut off move in. The picture
                               # in it stays where it is, bubbles are pushed along. The other panels stay as they are
        dim: 0.45              # how much darker the other panels are while it is on one of them, 0 = not at all
        stops:
          - {to: Bar, at: 1.5, focus: [0.5, 0.3]}     # when it leaves for that panel, own time of the slide. focus: the part of it that is seen when it is
                                                        # too large; a stop may have its own `close` and `time`. A panel in a row goes by its name too
          - {to: [Row 2, Safe], at: 5, time: 1.2, easing: inOutQuint}
          - {to: page, at: 9}                # all of it again

A bubble of the page itself (`to: [Bar, Nova]`) lies over the panels and may cross their frames. Without an `out` of its own it
goes back into the mouth when the camera leaves its panel.
The camera belongs to the page: everything in the slide moves with it, layers of the slide around it do not.
A row of a page is a slide with `panels` of its own; it takes the gap and the frames of the page, if it says nothing else, and is
always as large as its place.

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
from . import easing, events
from .graphics import transform
from .presets import P, SCHEMA

WAYS = ["across", "down"]
SCHEMA["panels"] = {"gap": P(26, 0, 600, "between the panels", "px"), "margin": P(26, 0, 600, "around the panels", "px"),
                    "direction": P("across", choices=WAYS)}
SCHEMA["comic"] = {**SCHEMA["panels"], "gap": P(22, 0, 600, "between the panels", "px")}
SCHEMA["camera"] = {"time": P(0.9, 0, 10, "how long a move takes", "s"), "room": P(0.03, 0, 1, "seen around the panel, a part of it"),
                    "close": P(0.4, 0, 1, "0 = the whole panel is seen, 1 = the panel fills the frame; matters for a high panel in a wide frame"),
                    "dim": P(0.45, 0, 1, "how much darker the other panels are while it is on one of them")}
SCHEMA["carousel"] = {"time": P(3.4, 0.4, 20, "how long a change takes", "s"), "front": P(0.66, 0.1, 1, "size of the current screen in the row"),
                      "side": P(0.46, 0.05, 1, "size of its neighbours"), "shade": P(0.38, 0, 1, "how bright the neighbours are"),
                      "gap": P(70, 0, 600, "between the screens", "px"), "direction": P("across", choices=WAYS),
                      "begin": P("front", doc="when a screen starts to play", choices=["front", "seen"])}


events.role("front", "Center"); events.role("side", "Neighbors")
events.behaviour("panels"); events.behaviour("comic")
events.behaviour("carousel", says=["in", "out", "moves", "starts", "stops", "grows", "grown", "shrinks"], roles=["front", "side"])


def _get(kind, o, key):
    d = SCHEMA[kind][key]; v = o.get(key, d.default)
    if d.choices: return v if v in d.choices else d.default
    return min(max(float(v), d.min), d.max)


# ---------- panels ----------

PAGE = {"gap": 22, "color": "#F3EAD6", "shadow": False, "edge": {"kind": "comic"}}


def laid(spec):
    """The settings of what places slides side by side: `comic`, a page with paper and ink frames, or `panels`; None without."""
    o = spec.get("comic")
    return {**PAGE, **o} if isinstance(o, dict) else spec.get("panels")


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
    o = laid(scene)
    if not isinstance(o, dict): return layers
    mine = [i for i, l in enumerate(layers) if is_panel(l)]; out = list(layers)
    for k, (i, (x, y, w, h)) in enumerate(zip(mine, boxes(o, len(mine), (scene["width"], scene["height"])))):
        l = {k_: v for k_, v in out[i].items() if k_ != "strip"}
        l.update(_box=(w, h), position=[x + w / 2, y + h / 2])
        if o.get("shadow", True): l.setdefault("ground_shadow", {})
        if isinstance(l.get("panels"), dict):      # a row: its panels have edges, not the row itself
            if "comic" in scene:
                l["size"] = [w, h]     # nothing of it is cut off, its frames neither
                l["panels"] = {"margin": 0, **{k_: o[k_] for k_ in ("gap", "shadow", "edge")}, **l["panels"]}
            if l["panels"].get("edge"): out[i] = l; continue
        if isinstance(o.get("edge"), dict) and "edge" not in l:
                l["edge"] = {**o["edge"], "seed": int(o["edge"].get("seed", 1)) + 7 * k}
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


# ---------- the camera of a page ----------

def leaves(scene, way=()):
    """The panels of a page, those of its rows too: (numbers of the layers that lead there, sprite)."""
    for i, l in enumerate(scene.layers):
        if not is_panel(l.spec) or not l.units: continue
        sp, n = l.units[0].sprite, (*way, i)
        if isinstance(laid(sp.scene.spec), dict): yield from leaves(sp.scene, n)
        else: yield n, sp


def numbers(scene, path):
    """A way of names as numbers of layers."""
    from .bubble import _inner, named
    out = []
    for n in path: l = named(scene, n); out.append(next(i for i, x in enumerate(scene.layers) if x is l)); scene = _inner(l)
    return tuple(out)


def same(a, b):
    """One way leads into the other."""
    return all(x == y for x, y in zip(a, b))


class Camera:
    """Comes close to what the stops name: panels, panels in panels, or any other layer of the page."""
    MOST = 8.0

    def __init__(self, o, scene, warn):
        from .bubble import at_end, rect, way
        g = lambda k: _get("camera", o, k); W, H = self.size = (scene.w, scene.h); self.stops, self.framed = [], {}
        self.dim, self.all = g("dim"), list(leaves(scene)) if g("dim") else []
        gap = _get("panels", laid(scene.spec), "gap")
        for s in sorted((s for s in o.get("stops") or [] if isinstance(s, dict)), key=lambda s: float(s.get("at", 0))):
            to = s.get("to", "page"); path = None if to == "page" else way(scene, to)
            if to != "page" and path is None: warn(f"Camera: there is no panel “{to if isinstance(to, str) else ' > '.join(map(str, to))}”"); continue
            z, x, y = 1.0, W / 2, H / 2; frame = {}
            if path:
                a, b, w, h = rect(scene, path); whole, full = sorted((W / w, H / h)); f = s.get("focus") or [0.5, 0.3]
                z = min(max(whole / (1 + 2 * g("room")) * (full / whole) ** _get("camera", {"close": s.get("close", o.get("close", 0.4))}, "close"), 1.0), self.MOST)
                # what is seen lies inside the panel where the panel is larger, in its middle where it is smaller, and never past the page
                see = lambda p, d, L, k: min(max(p + d / 2 if L / z >= d else p + L / z / 2 + (d - L / z) * min(max(float(k), 0), 1), L / z / 2), L - L / z / 2)
                x, y = see(a, w, W, f[0]), see(b, h, H, f[1])
                sp = at_end(scene, path).units[0].sprite if o.get("frame", True) else None
                if hasattr(sp, "inset"):     # how far each side moves in, parts of the panel; outside of it as much is seen as between the panels
                    l, u = x - W / z / 2 + gap, y - H / z / 2 + gap; r, d = l + W / z - 2 * gap, u + H / z - 2 * gap; self.framed[numbers(scene, path)] = sp
                    frame = {numbers(scene, path): tuple(min(max(v, 0.0), 0.45) for v in ((l - a) / w, (u - b) / h, (a + w - r) / w, (b + h - d) / h))}
            self.stops.append((float(s.get("at", 0)), max(float(s.get("time", g("time"))), 0.0), easing.get(s.get("easing", "inOutCubic")), (z, x, y), frame, {numbers(scene, path): 1.0} if path else {}))

    def view(self, t):
        """(how close, the middle of what is seen, {panel: how far its sides are moved in}, {panel: how much it is the one, 0..1})"""
        now = (1.0, *(v / 2 for v in self.size), {}, {})
        for at, time, ease, to, frame, one in self.stops:
            if t < at: break
            p = 1.0 if t >= at + time else ease((t - at) / time)
            if p >= 1: now = (*to, frame, one); continue
            z = now[0] * (to[0] / now[0]) ** p
            # the picture slides as evenly as it grows: the way is measured in what is seen, not in what lies on the page
            k = p if abs(to[0] - now[0]) < 1e-3 else (1 / now[0] - 1 / z) / (1 / now[0] - 1 / to[0])
            # so do the sides of the frames, and what is on the screen at both ends of the way stays on it in between
            sides = {n: tuple(a + (b - a) * k for a, b in zip(now[3].get(n, (0.0,) * 4), frame.get(n, (0.0,) * 4))) for n in {*now[3], *frame}}
            now = (z, now[1] + (to[1] - now[1]) * k, now[2] + (to[2] - now[2]) * k, sides, {n: now[4].get(n, 0.0) * (1 - k) + one.get(n, 0.0) * k for n in {*now[4], *one}})
        return now

    def at(self, t):
        """(how close, matrix of the page)"""
        z, x, y = self.view(t)[:3]; W, H = self.size
        return z, (z, 0.0, W / 2 - z * x, 0.0, z, H / 2 - z * y)

    def hold(self, t):
        """Tells the panels how far their sides are moved in at t, and how bright they are; None = as they lie on the page."""
        sides, one = ({}, {}) if t is None else self.view(t)[3:]
        for n, sp in self.all: sp.shade = 1 - self.dim * sum(v for m, v in one.items() if not same(m, n))
        for n, sp in self.framed.items(): sp.inset = sides.get(n) if max(sides.get(n, (0,))) > 1e-4 else None

    def leaves(self, way, since):
        """When it goes from the panel that `way` leads into somewhere else, or None."""
        return next((s[0] for s in self.stops if s[0] > since and not any(same(n, way) for n in s[5])), None)

    def misses(self, layer, m, around=70):
        """The panel is out of what is seen with the matrix `m`."""
        (w, h), (x, y) = layer.spec["_box"], layer.spec["position"]
        x0, x1, y0, y1 = (m[0] * (x - w / 2 - around) + m[2], m[0] * (x + w / 2 + around) + m[2], m[4] * (y - h / 2 - around) + m[5], m[4] * (y + h / 2 + around) + m[5])
        return x1 <= 0 or y1 <= 0 or x0 >= self.size[0] or y0 >= self.size[1]


def camera(scene, warn):
    o = scene.spec["comic"].get("camera") if isinstance(scene.spec.get("comic"), dict) else None
    c = Camera(o, scene, warn) if isinstance(o, dict) else None
    return c if c and c.stops else None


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
