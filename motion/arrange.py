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
A slide with `inset` is a window that lies over them (motion/inset.py). A slide in it can say `in_panels: over` (it is no panel but lies over them) or `in_panels: behind`: seen only through the
panels, under their frames. Other layers are never panels, and can be `behind` too. A panel shows its slide as large as it
takes to fill the panel; `focus: [0.5, 0.5]` is the part that is seen, `scale` more than 1 comes closer.

    living_frame:              # a page of panels that live: a route leads from one to the next, a camera follows it. A comic, or a living collage
      gap: 22                  # gap, margin, direction, widths, color, shadow and edge as in `panels`, only that a page begins as paper
      color: "#F3EAD6"         # with ink frames around its panels
      edge: {kind: comic, params: {width: 5, style: double, shadow: 0.35}}

      route: [{active: Bar, at: 1.5, stay: 6}, ...]   # who is active and when; `states`, `begin` and `stay` belong to it: motion/route.py
      clip_end: hold           # what a clip in a panel does when it is over and says nothing itself: hold (its last frame) | loop | bounce
      enlarge: 2               # frames open and the camera comes close until a picture is that many times larger than its own pixels; 0 = no limit
      bubbles: close           # a bubble over the panels goes back into the mouth when its panel is not active any more: close | stay

      camera:                  # what is seen of the page
        follow: true           # it goes to what is active; false: the whole page is seen
        time: 0.9              # s, a move
        room: 0.03             # how much is seen around the panel, a part of it
        close: 0.4             # 0 = the whole panel is seen, 1 = it fills the frame and is cut off: for a high panel in a wide frame

A visit of the route may have its own `time`, `easing`, `close` and `focus: [0.5, 0.3]`, the part of the panel that is seen when it is too large.
`camera: page`, or a name or a list of names, looks somewhere else than at what is active. Of several panels the camera shows all.

The lines between the panels can lean (`slant`), and move when a frame opens (`neighbors`): motion/lines.py. A panel can have another form
than its place, too: `shape: circle` in the slide, or box, cloud, burst, a figure of the library (motion/form.py).

An active panel is `held` (`states: {active: {frame: held}}`): its whole frame stays on the screen, the sides that would be cut off move in.
The picture in it stays where it is, bubbles are pushed along. `own`: the frame stays as it lies on the page.

A frame can open over its neighbours, and show a small part of its picture first (`states: {active: {open: 1}}`): motion/window.py.

A layer of the page with `visit: The call` counts its time from the beginning of that visit and moves along with it; a bubble goes at its end.
A bubble of the page itself (`to: [Bar, Nova]`) lies over the panels and may cross their frames.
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
from PIL import Image
from . import easing, events, form, frames, inset, lines
from .route import STAY, Route, covers
from .window import ENLARGE, Window, get as of_state
from .graphics import rgba, transform
from .lights import Moment
from .presets import P, SCHEMA

WAYS = ["across", "down"]
SCHEMA["panels"] = {"gap": P(26, 0, 600, "between the panels", "px"), "margin": P(26, 0, 600, "around the panels", "px"),
                    "direction": P("across", choices=WAYS)}
SCHEMA["living_frame"] = {**SCHEMA["panels"], "gap": P(22, 0, 600, "between the panels", "px"), "stay": P(STAY, 0, 600, "how long a visit is when it does not say so", "s"),
                          "enlarge": ENLARGE, "neighbors": P("shrink", doc="while a frame is open its neighbors shrink and stay whole, leave over the border of the page as they are, or lie under it; a visit can say it for itself", choices=["shrink", "leave", "under"]),
                          "clip_end": P("hold", doc="what a clip in a panel does when it is over", choices=["hold", "loop", "bounce"]),
                          "bubbles": P("close", doc="a bubble over the panels when its panel is not active any more", choices=["close", "stay"])}
SCHEMA["camera"] = {"time": P(0.9, 0, 10, "how long a move takes", "s"), "room": P(0.03, 0, 1, "seen around the panel, a part of it"),
                    "close": P(0.4, 0, 1, "0 = the whole panel is seen, 1 = the panel fills the frame; matters for a high panel in a wide frame")}
SCHEMA["carousel"] = {"time": P(3.4, 0.4, 20, "how long a change takes", "s"), "front": P(0.66, 0.1, 1, "size of the current screen in the row"),
                      "side": P(0.46, 0.05, 1, "size of its neighbours"), "shade": P(0.38, 0, 1, "how bright the neighbours are"),
                      "gap": P(70, 0, 600, "between the screens", "px"), "direction": P("across", choices=WAYS),
                      "begin": P("front", doc="when a screen starts to play", choices=["front", "seen"])}


events.role("front", "Center"); events.role("side", "Neighbors")
events.behaviour("panels"); events.behaviour("living_frame", says=["active"])
events.behaviour("carousel", says=["in", "out", "moves", "starts", "stops", "grows", "grown", "shrinks"], roles=["front", "side"])


def _get(kind, o, key):
    d = SCHEMA[kind][key]; v = o.get(key, d.default)
    if d.choices: return v if v in d.choices else d.default
    return min(max(float(v), d.min), d.max)


# ---------- panels ----------

PAGE = {"gap": 22, "color": "#F3EAD6", "shadow": False, "edge": {"kind": "comic"}}


def laid(spec):
    """The settings of what places slides side by side: `living_frame`, a page with paper and ink frames, or `panels`; None without."""
    o = spec.get("living_frame")
    return {**PAGE, **o} if isinstance(o, dict) else spec.get("panels")


def is_panel(layer): return layer.get("type") == "slide" and layer.get("in_panels") not in ("over", "behind") and not inset.is_inset(layer)


def divided(o, n):
    """What the lines between n panels need to know: (down, shares, gap, margin, how they lean)."""
    ws = [max(float(v), 0.05) if isinstance(v, (int, float)) else 1.0 for v in (o.get("widths") or [])[:n]]
    return _get("panels", o, "direction") == "down", ws + [1.0] * (n - len(ws)), _get("panels", o, "gap"), _get("panels", o, "margin"), lines.leans(o, max(n - 1, 0))


def boxes(o, n, size):
    """[(x, y, w, h)] of n panels: where the middles of their sides are."""
    return [(x0, y0, x1 - x0, y1 - y0) for x0, y0, x1, y1 in map(lines.box, placed(o, n, lines.sides((0, 0, *size))))] if n else []


def placed(o, n, sides):
    """The sides of n panels between the lines around them (motion/lines.py)."""
    down, shares, gap, margin, leans = divided(o, n); return lines.split(lines.inside(sides, margin), down, shares, gap, leans)


def is_row(layer): return is_panel(layer) and isinstance(layer.get("panels"), dict)


def leaves(layers, scene, way=(), names=()):
    """The panels of a page, those of its rows too: (way of numbers, way of names, the slide)."""
    from .slides import content
    for i, l in enumerate(layers):
        if not isinstance(l, dict) or not is_panel(l): continue
        l = content(l, scene)[0]; n, m = (*way, i), (*names, str(l.get("name")))
        if is_row(l): yield from leaves(l.get("layers") or [], scene, n, m)
        else: yield n, m, l


def opens(route):
    """Does any frame of the page open?"""
    said = [route.o.get("states"), *(l.get("states") for *_, l in route.leaves), *(v.spec.get("states") for v in route.visits)]
    return any(isinstance(s, dict) and s.get("open") for o in said if isinstance(o, dict) for s in o.values())


def row_of(o, l): return {"margin": 0, **{k: o[k] for k in ("gap", "shadow", "edge", "neighbors") if k in o}, **l["panels"]}


def slants(o, layers, scene):
    """Does any line of the page lean, those of its rows too?"""
    from .slides import content
    mine = [content(l, scene)[0] for l in layers if isinstance(l, dict) and is_panel(l)]; return any(lines.leans(o, len(mine) - 1)) or any(slants(l["panels"], l.get("layers") or [], scene) for l in mine if is_row(l))


def panels(layers, scene, warn=lambda m: None):
    """The layers with every panel told its box and its clock, or the same list when the slide has no panels."""
    from .slides import content
    o = laid(scene)
    mine = [l for l in layers if inset.is_inset(l)]; find = Route({}, list(leaves(layers, scene)), warn) if mine else None
    if not isinstance(o, dict): return inset.fill(layers, scene, find, {}, warn) if mine else layers
    living = isinstance(scene.get("living_frame"), dict)
    if living and o.get("route"): scene["_route"] = Route(o, list(leaves(layers, scene)), warn, [((i,), (str(l.get("name")),), l) for i, l in enumerate(layers) if inset.is_inset(l)]), (), 0.0
    route, way, zero = scene.get("_route") or (None, (), 0.0)      # zero: when the time 0 of this slide is on the page
    mine = [i for i, l in enumerate(layers) if is_panel(l)]; out = list(layers); W, H = scene["width"], scene["height"]
    ax, ay, aw, ah = area = scene.get("_area") or (0, 0, W, H)      # a row whose frames open is as large as the page, its panels stand in their part of it
    if "_area" in scene: out = [l if i in mine else {**l, "position": [(p := l.get("position") or [aw / 2, ah / 2])[0] + ax, p[1] + ay]} for i, l in enumerate(layers)]
    wide = "_area" in scene or living and (route and opens(route) or slants(o, layers, scene)); around = scene.get("_sides") or lines.sides((ax, ay, ax + aw, ay + ah))
    for i, l in enumerate(layers):
        if not living or l.get("visit") is None or i in mine: continue
        v = route and route.visit(l["visit"])
        if v is None: warn(f"Route: there is no visit “{l['visit']}”"); continue
        out[i] = {**out[i], "start": float(l.get("start", 0.0)) + v.at, "_leaves": v.end}
        if inset.is_inset(l): out[i] = inset.lasts(out[i], route.stays((i,), v), scene["duration"])
    if living and route and find: route.looks = inset.looks(out, find)
    for k, (i, sides) in enumerate(zip(mine, placed(o, len(mine), around) if mine else [])):
        at = lines.box(sides); leans = tuple(b for _, b in sides); shape = out[i].get("shape")
        if shape is not None and not form.known(str(shape)): warn(f"{out[i].get('name', 'Panel')}: no figure “{shape}” in the library, its frame stays straight"); shape = None
        if shape == "box": leans = lines.STRAIGHT
        x, y, x1, y1 = (f(v - e) for f, v, e in zip((math.floor, math.floor, math.ceil, math.ceil), at if shape else lines.outer(at, leans), (-1e-6, -1e-6, 1e-6, 1e-6))); w, h = x1 - x, y1 - y      # what its picture fills
        l = {k_: v for k_, v in out[i].items() if k_ != "strip"}
        l.update(_box=(w, h), position=[x + w / 2, y + h / 2])
        if shape and shape != "box" or not shape and any(leans): l["_form"] = {"shape": shape, "leans": leans, "box": tuple(v - (y if q % 2 else x) for q, v in enumerate(at))}
        n = (*way, i); first = float(l.get("from", 0.0))
        if living: l["_clip_end"] = _get("living_frame", o, "clip_end")
        elif "_clip_end" in scene: l["_clip_end"] = scene["_clip_end"]
        if route and is_row(l): l["_route"] = route, n, zero + l["start"] - first
        elif route: l["_times"] = route.times(n, zero + l["start"], first, content(l, scene)[0].get("markers")), zero + l["start"]
        if o.get("shadow", True): l.setdefault("ground_shadow", {})
        if isinstance(l.get("panels"), dict):      # a row: its panels have edges, not the row itself
            if living or "_area" in scene:
                l.pop("_form", None)
                if wide: l.update(_area=(at[0], at[1], at[2] - at[0], at[3] - at[1]), _sides=sides, _box=(W, H), position=[W / 2, H / 2]); w, h = W, H
                l["size"] = [w, h]     # nothing of it is cut off, its frames neither
                l["panels"] = row_of(o, l)
            if l["panels"].get("edge"): out[i] = l; continue
        if o.get("edge") and "edge" not in l:
                l["edge"] = {**o["edge"], "seed": int(o["edge"].get("seed", 1)) + 7 * k}
        out[i] = l
    return inset.fill(out, scene, find, o, warn, route, way, zero) if find else out


def order(layers):
    """The order to draw in: what goes behind the frames comes right after the last panel."""
    last = max((i for i, l in enumerate(layers) if is_panel(l)), default=-1)
    behind = [i for i, l in enumerate(layers) if l.get("in_panels") == "behind"]
    return [i for i in range(last + 1) if i not in behind] + behind + [i for i in range(last + 1, len(layers)) if i not in behind]


def lifted(scene):
    """The same with the frames that are open on top of the other panels."""
    over = {i: (getattr(sp := scene.layers[i].units[0].sprite, "over", 0), getattr(sp, "up", 0)) for i in scene.order if is_panel(scene.layers[i].spec) and scene.layers[i].units}
    if not any(map(any, over.values())): return scene.order
    up = iter(sorted(over, key=over.get)); return [next(up) if i in over else i for i in scene.order]


def clear(canvas, layer, root):
    """An open frame brings the space between the panels along: its neighbours do not touch it."""
    sp = layer.units[0].sprite if layer.units else None; around = getattr(sp, "over", 0) and getattr(sp, "around", None)
    if not around: return
    color, d = around; x, y = sp.pos[0] - sp.pivot[0] + sp.pad, sp.pos[1] - sp.pivot[1] + sp.pad; m = root or (1, 0, 0, 0, 1, 0)
    mask, (a, b) = (sp.form or form.Form(shape="box")).grown(sp.box, d); x += a; y += b
    at = [round(v) for v in (m[0] * x + m[2], m[4] * y + m[5], m[0] * (x + mask.width) + m[2], m[4] * (y + mask.height) + m[5])]; mask = mask.resize((max(at[2] - at[0], 1), max(at[3] - at[1], 1)))
    ink = Image.new("RGBA", mask.size, rgba(color)); ink.putalpha(mask.point(lambda v, a=rgba(color)[3]: v * a // 255)); over = Image.new("RGBA", canvas.size); over.paste(ink, at[:2]); canvas.alpha_composite(over)


def window(layer, size):
    """(scale, box in the scaled picture) that fills the panel with a slide of `size`."""
    w, h = layer["_box"]; k = max(w / size[0], h / size[1]) * max(float(layer.get("scale", 1.0)), 1.0)
    if abs(k - 1) < 0.004 and size[0] >= w and size[1] >= h: k = 1.0
    f = layer.get("focus") or [0.5, 0.5]; big = (max(w, round(size[0] * k)), max(h, round(size[1] * k)))
    x, y = (round((b - s) * min(max(float(v), 0.0), 1.0)) for b, s, v in zip(big, (w, h), f))
    return k, (x, y, x + w, y + h)


# ---------- the camera of a page ----------

def numbers(scene, path):
    """A way of names as numbers of layers."""
    from .bubble import _inner, named
    out = []
    for n in path: l = named(scene, n); out.append(next(i for i, x in enumerate(scene.layers) if x is l)); scene = _inner(l)
    return tuple(out)


class Camera:
    """What is seen of the page: it goes where the route leads, and tells the panels how bright they are and where their sides are."""
    MOST = 8.0

    def __init__(self, route, scene, warn):
        o = self.o = route.o.get("camera") if isinstance(route.o.get("camera"), dict) else {}; self.route, self.size, self.page = route, (scene.w, scene.h), laid(scene.spec)
        self.panels = {n: self._at_end(scene, n).units[0].sprite for n, *_ in route.leaves}
        self.rows = {n[:d]: self._at_end(scene, n[:d]).units[0].sprite for n in self.panels for d in range(1, len(n))}
        self.windows = {n: self._window(n, l, scene) for n, _, l in route.leaves}
        self._make_room(scene); at = {n: self._at_end(scene, n) for n in self.panels}
        self.looks_of = {n: (l, l.spec["edge"], l.shadow) for n, l in at.items() if (l.spec.get("edge") or {}).get("views")}
        for n, _, l in route.insets:      # one that the route leads to grows over the page
            if any(n in v.active for v in route.visits):
                at = self._at_end(scene, n)
                if at.units: self.windows[n] = self._window(n, l, scene, at.units[0].sprite)
        self.looks = [self._look(v, k, scene, warn) for k, v in enumerate(route.visits)]
        for n in self.windows: self._tell(scene, n)

    def _tell(self, scene, n):
        """Says to a panel or an inset when it becomes active."""
        is_on = lambda k: self.route.state(n, k) == "active"; above = [self._at_end(scene, n[:d]) for d in range(1, len(n))]; layer = self._at_end(scene, n)
        for k, v in enumerate(self.route.visits):
            if not is_on(k) or k and is_on(k - 1): continue
            t = v.at
            for l in above: t = l.units[0].sprite.time(t - l.start)      # the time of the row it lies in
            layer.events.append(Moment(t, {"active"}))

    @staticmethod
    def _at_end(scene, n):
        from .bubble import at_end
        return at_end(scene, n)

    def _window(self, n, spec, scene, over=None):
        from .bubble import rect
        x, y, w, h = rect(scene, n); o = laid(scene.spec); sp = over or self.panels[n]
        return Window(sp, spec, tuple(v + (y if q % 2 else x) for q, v in enumerate(sp.box)) if sp.form else (x, y, x + w, y + h), (*self.size, _get("panels", o, "margin")), [self.route.settings(n, k) for k in range(-1, len(self.route.visits))], _get("living_frame", o, "enlarge"), bool(over))

    def _make_room(self, scene):
        """Active panels that open share the page. The lines around them move, and the panels beside them get smaller, if they do not lie under them."""
        def row(o, spec, way):
            mine = [i for i, l in enumerate(spec) if is_panel(l)]; at = [content(spec[i], scene.spec)[0] for i in mine]
            return lines.Row([row(row_of(o, l), l.get("layers") or [], (*way, i)) if is_row(l) else (*way, i) for i, l in zip(mine, at)], *divided(o, len(mine)))
        from .slides import content
        page = row(self.page, scene.spec["layers"], ()); W, H = self.size
        for k in range(len(self.route.visits) + 1):
            both = [n for n in self.windows if self.route.state(n, k - 1) == "active"]; q = max((of_state(self.windows[n].states[k], "open") for n in both), default=0)
            if len(both) > 1 and q:
                for n, s in lines.share(page, lines.sides((0, 0, W, H)), {n: self.windows[n].wish(k) for n in both}).items(): self.windows[n].share(k, lines.box(s), q)
            way = (self.route.visits[k - 1].spec if k else {}).get("neighbors", _get("living_frame", self.page, "neighbors"))
            if way == "under": continue
            wide = {n: lines.sides(w.spots[k][:4], w.leans) for n, w in self.windows.items() if w.spots[k][7]}
            for n, s in lines.lay(page, lines.sides((0, 0, W, H)), wide, way == "leave").items() if wide else ():
                if n not in wide: self.windows[n].squeeze(k, lines.box(s))
        for w in self.windows.values(): w.ready()

    def _targets(self, v, scene, warn):
        """The ways to what the camera shows during a visit, none = the whole page."""
        from .bubble import way
        c = v.spec.get("camera")
        if c is None: return list(v.active) if self.o.get("follow", True) and v.spec.get("active") != "all" else []
        out = []
        for n in c if isinstance(c, (list, tuple)) else [] if c == "page" else [c]:
            w = self.route.way(n) or way(scene, n)      # a panel, or any other layer of the page
            if w is None: warn(f"Camera: there is nothing called “{n if isinstance(n, str) else ' > '.join(map(str, n))}”")
            else: out.append(tuple(w))
        return out

    def _look(self, v, k, scene, warn):
        """(how close, the middle of what is seen, {panel: how far its sides move in}) of a visit."""
        from .bubble import rect
        W, H = self.size; to = self._targets(v, scene, warn)
        if not to: return 1.0, W / 2, H / 2, {}
        shown = {n: self.windows[n] for n in self.windows if any(covers(w, n) for w in to)}
        rs = [r for w in to for r in ([x.box(k) for n, x in shown.items() if covers(w, n)] or [rect(scene, w)])]; a, b = min(r[0] for r in rs), min(r[1] for r in rs); w, h = max(r[0] + r[2] for r in rs) - a, max(r[1] + r[3] for r in rs) - b
        s = v.spec; g = lambda key: _get("camera", self.o, key); whole, full = sorted((W / w, H / h)); f = s.get("focus") or [0.5, 0.3]
        close = _get("camera", {"close": s.get("close", self.o.get("close", 0.4) if len(rs) == 1 and not (to[0] in self.windows and self.windows[to[0]].turns) else 0)}, "close")      # of several panels all is seen, of an inset, too
        z = min(max(whole / (1 + 2 * g("room")) * (full / whole) ** close, 1.0), self.MOST)
        z = max(min(z, *(x.closest(k) for x in shown.values())), 1.0) if shown else z      # what is seen stays sharp
        # what is seen lies inside the panel where the panel is larger, in its middle where it is smaller, and never past the page
        see = lambda p, d, L, k: min(max(p + d / 2 if L / z >= d else p + L / z / 2 + (d - L / z) * min(max(float(k), 0), 1), L / z / 2), L - L / z / 2)
        x, y = see(a, w, W, f[0]), see(b, h, H, f[1]); sides = {}
        # how far each side moves in, parts of the panel; outside of it as much is seen as between the panels
        gap = _get("panels", laid(scene.spec), "gap"); l, u = x - W / z / 2 + gap, y - H / z / 2 + gap; r, d = l + W / z - 2 * gap, u + H / z - 2 * gap
        for n, *_ in self.route.leaves:
            if self.route.state(n, k) != "active" or self.route.settings(n, k).get("frame") != "held": continue
            a, b, w, h = self.windows[n].box(k)
            if a < r and a + w > l and b < d and b + h > u: sides[n] = tuple(min(max(q, 0.0), 0.45) for q in ((l - a) / w, (u - b) / h, (a + w - r) / w, (b + h - d) / h))
        return z, x, y, sides

    def view(self, t):
        """(how close, the middle of what is seen, {panel: how far its sides are moved in})"""
        now = (1.0, *(v / 2 for v in self.size), {})
        for i, p in self.route.moves(t):
            to = self.looks[i]
            if p >= 1: now = to; continue
            z = now[0] * (to[0] / now[0]) ** p
            # the picture slides as evenly as it grows: the way is measured in what is seen, not in what lies on the page
            k = p if abs(to[0] - now[0]) < 1e-3 else (1 / now[0] - 1 / z) / (1 / now[0] - 1 / to[0])
            # so do the sides of the frames, and what is on the screen at both ends of the way stays on it in between
            sides = {n: tuple(a + (b - a) * k for a, b in zip(now[3].get(n, (0.0,) * 4), to[3].get(n, (0.0,) * 4))) for n in {*now[3], *to[3]}}
            now = (z, now[1] + (to[1] - now[1]) * k, now[2] + (to[2] - now[2]) * k, sides)
        return now

    def at(self, t):
        """(how close, matrix of the page)"""
        z, x, y = self.view(t)[:3]; W, H = self.size
        return z, (z, 0.0, W / 2 - z * x, 0.0, z, H / 2 - z * y)

    def hold(self, t):
        """Tells the panels how far their sides are moved in at t, and how bright they are; None = as they lie on the page."""
        z, _, _, sides = (1.0, 0, 0, {}) if t is None else self.view(t); self.open(t, z)
        for n, (l, o, own) in self.looks_of.items():      # frames with several views (motion/frames.py)
            a, b, p = self.route.wears(n, t, o); a, b = frames.view(o, a), frames.view(o, b); up = frames.lifted(a, b, p)
            l.shadow = up or own; self.panels[n].wear(frames.between(a, b, p)); self.panels[n].up = up["rest"] if up else 0.0
        for n, sp in self.panels.items():
            sp.shade = 1.0 if t is None else self.route.bright(n, t)
            sp.inset = sides.get(n) if max(sides.get(n, (0,))) > 1e-4 else None

    def open(self, t, z=1.0):
        """Every frame as open as it is at t."""
        moves = None if t is None else self.route.moves(t); gap, color = _get("panels", self.page, "gap"), self.page.get("color")
        for w in self.windows.values(): w.stand(moves, math.ceil(z * 4) / 4 if z > 1.001 else 1.0); w.sprite.around = (color, gap * min(4 * w.sprite.over, 1)) if color and not w.turns else None
        for n, sp in self.rows.items(): sp.over = max(getattr(p, "over", 0) for m, p in self.panels.items() if covers(n, m))

    def misses(self, layer, m, around=70):
        """The panel is out of what is seen with the matrix `m`."""
        sp = layer.units[0].sprite; w, h = sp.size; x, y = sp.pos[0] - sp.pivot[0] + w / 2, sp.pos[1] - sp.pivot[1] + h / 2
        if layer.spec.get("_area") and not sp.over: x, y, w, h = layer.spec["_area"]; x, y = x + w / 2, y + h / 2
        x0, x1, y0, y1 = (m[0] * (x - w / 2 - around) + m[2], m[0] * (x + w / 2 + around) + m[2], m[4] * (y - h / 2 - around) + m[5], m[4] * (y + h / 2 + around) + m[5])
        return x1 <= 0 or y1 <= 0 or x0 >= self.size[0] or y0 >= self.size[1]


def bubbles_go(scene): return _get("living_frame", laid(scene.spec), "bubbles") == "close"


def camera(scene, warn):
    """The camera of a page with a route, or None."""
    route = scene.spec["_route"][0] if isinstance(scene.spec.get("living_frame"), dict) and scene.spec.get("_route") else None
    return Camera(route, scene, warn) if route and route.visits else None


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
    mine = sorted((i for i, l in enumerate(layers) if l.get("type") == "slide" and l.get("in_carousel") != "over" and not inset.is_inset(l)), key=lambda i: layers[i]["start"])
    if not mine: return None, []
    return Carousel(o, [(layers[i]["start"], layers[i]["start"] + layers[i]["duration"]) for i in mine], (scene["width"], scene["height"])), mine
