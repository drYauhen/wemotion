"""Slides: a slide is a layer that holds layers of its own, slides included. The project itself is the root slide.

    - type: slide
      name: Dancers
      start: 44.1            # when it begins on the timeline of the slide it lies in
      gap: 0                 # instead of start: right after the slide before it (+ pause, - overlap)
      duration: 7            # it is on screen for this long
      from: 0                # its own time at that moment (more than 0 = its beginning is trimmed off)
      pin:                   # instead of numbers: its start and / or end stand on marks and move with them
        start: {section: Chorus, n: 2, plus: -0.3}    # the 2nd Chorus of the song, 0.3 s earlier
        end: {section: Chorus, n: 2, edge: end}       # or {marker: Drop}, a marker of the slide around it, or a word or a beat (motion/words.py)
      transition: {preset: tear, duration: 0.6}       # how it takes over from the slide before (motion/transitions.py)
      size: [600, 900]       # a small canvas of its own (default: the project's). What is outside of it is not seen
      edge: {kind: torn}                              # torn paper, a line, flowers around it (motion/edges)
      panels: {gap: 26} / carousel: {time: 3.4}       # how it places the slides in it (motion/arrange.py)
      relay: {every: beat}                            # or lets them appear one after another (motion/relay.py)
      inside_effects: [{effect: flash}]               # effects for everything in it but the base (motion/lights.py)
      inset: {of: Office, shape: circle}              # a window over the page (motion/inset.py)
      strip: {gap: 40, speed: 150}                    # repeated in an endless running row, see StripSprite
      active_until: 8        # its own second at which its active zone ends: what lies later is kept aside and never seen outside, see `aside`
      music: {audio: ..., offset: -30}                # a song of its own (motion/music.py), else the one heard around it
      layers: [...]

One slide in several places: its content lies once in the project and every place names it with `use`.

    shared:
      dancer: {size: [600, 900], layers: [...], markers: [...]}
    layers:
      - {type: slide, use: dancer, start: 44.1, duration: 7}
      - {type: slide, use: dancer, start: 107.7, duration: 7, position: [400, 540], scale: 0.5}

`size`, `layers`, `markers` and what is in CONTENT are shared; everything else belongs to the place. Each place hears the song where it stands.

A slide draws like any other layer, so `position`, `scale`, `in`, `idle`, `out`, `move` and `effects` work on it.
It has two clocks: its own time starts at `from`, but the song is heard where the slide really stands, at any depth.

Every slide listens to the nearest song above it: its own `music`, else the one of the slide it lies in, and so on up to the
project. A song of its own runs on the slide's own time, so it moves with the slide. `styles` are found the same way.
What is really heard when several songs meet is in motion/sound.py.

Files written before nesting had a top-level `slides:` list; `upgrade` turns them into this form."""
import copy, math
from PIL import Image
from . import edges, music, palette, words
from .graphics import MovingSprite, detail, mix, own_part, part_twin, place, scale_matrix, sharper, with_part, zoom
from .window import fine

CONTENT = ("panels", "living_frame", "carousel", "relay", "inside_effects", "music", "styles", "colors", "inside_off", "clip_sound", "tracks", "active_until", "score")   # part of a slide's content, like its layers
SHARED = ("width", "height", "fps", "preview_bg", "styles", "colors", "shared", "effect_sets", "outfits", "script", "_base")   # a slide has them from the one around it


def upgrade(spec):
    """The scene as it is written now, from any older form."""
    return _edges(_nested(spec))


def _edges(d):
    """A layer or scene from before the library of edges: `cutout` held the shape and the edge together, a slide had a `frame`."""
    d = dict(d)
    if isinstance(d.get("layers"), list): d["layers"] = [_edges(l) for l in d["layers"]]
    if isinstance(d.get("shared"), dict): d["shared"] = {n: _edges(v) for n, v in d["shared"].items()}
    if isinstance(d.get("panels"), dict): d["panels"] = _edges(d["panels"])
    if "frame" in d:
        o = d.pop("frame")
        if isinstance(o, dict): d.setdefault("edge", {**o, "params": {"rim": 10, "rough": 0.7, "paper": "#FBF5E6", **(o.get("params") or {})}} if o.get("kind") == "torn" else o)
    if "cutout" in d:
        o = d.pop("cutout")
        if isinstance(o, dict):
            d["outline"] = {"mask": o.get("mask", "auto"), **({"points": o["points"]} if o.get("points") else {})}
            kind = o.get("edge", "scissors"); kind = kind if kind in ("torn", "mixed", "clean") else "scissors"
            names = {"torn_side": "side", "torn_part": "part"}; has = edges.EDGES[kind].params if kind != "clean" else ()
            ps = {names.get(k, k): v for k, v in o.items() if names.get(k, k) in has}
            if has: d["edge"] = {"kind": kind, **({"params": ps} if ps else {}), **({"seed": o["seed"]} if "seed" in o else {})}
    return d


def _nested(spec):
    """One old slide becomes the root itself; several become slides in the root."""
    if "slides" not in spec: return spec
    out = {k: v for k, v in spec.items() if k not in ("slides", "duration", "layers")}
    slides = spec["slides"] or []
    if len(slides) == 1 and slides[0].get("gap", 0) <= 0:
        one = {k: v for k, v in slides[0].items() if k != "gap"}
        one.setdefault("duration", 3.0); one.setdefault("layers", [])
        return {**out, **one}
    # no duration: the project ends with its last slide
    out["layers"] = [{"type": "slide", "name": f"Slide {i + 1}", "gap": 0, "duration": 3.0, "layers": [], **sl} for i, sl in enumerate(slides)]
    return out


def mark_time(mark, scene):
    """When a mark is, on the timeline of `scene`, or None: a section of the song (`n`-th of its name, its start or
    `edge: end`), a word or a beat of it, or a marker of the scene; `plus` seconds are added."""
    if not isinstance(mark, dict): return None
    t = None
    if "marker" in mark:
        t = next((m.get("t") for m in scene.get("markers") or [] if m.get("name") == mark["marker"]), None)
    elif "word" in mark or "beat" in mark: t = words.time(mark, scene)
    elif "cue" in mark:      # a moment that whoever put this slide somewhere has bound (motion/score.py)
        pl = scene.get("_place") or Place(cues=scene.get("cues"), own=scene); c = (pl.cues or {}).get(mark["cue"]) or {}; t = pl.mark(c.get("end" if mark.get("edge") == "end" else "start"))
        if t is not None: t = pl.mine(t)
    elif "section" in mark:
        same = [s for s in (scene.get("_song") or {}).get("sections") or [] if s.get("name") == mark["section"]]
        n = int(mark.get("n", 1))
        if 1 <= n <= len(same):
            t = same[n - 1].get("start_s")
            if mark.get("edge") == "end":   # a section ends where the next one begins, not in the hair's breadth before it
                t = same[n - 1].get("end_s")
                t = next((s["start_s"] for s in scene["_song"]["sections"] if t is not None and t <= s.get("start_s", -1) < t + 0.25), t)
    return None if t is None else float(t) + float(mark.get("plus", 0))


def settle(layers, scene):
    """Layers with the start and the duration of everything worked out: (layers, warnings). A slide without a duration lasts 3 s, any
    other thing until the scene is over. A pin whose mark is gone keeps the numbers the file has (the editor stores the last known ones)."""
    out, warns, t = [], [], 0.0
    for l in layers:
        slide = l.get("type") == "slide"; pin = l.get("pin") if isinstance(l.get("pin"), dict) else {}
        if not slide and not pin: out.append(l); continue
        called = l.get("name") or str(l.get("type", "layer")).capitalize()
        at = {}
        for side in ("start", "end"):
            if side not in pin: continue
            at[side] = mark_time(pin[side], scene)
            if at[side] is None: warns.append(f"{called}: the mark its {side} is pinned to is not found" + (f", {words.missing(pin[side], scene)}. It keeps its last known time" if isinstance(pin[side], dict) and ("word" in pin[side] or "beat" in pin[side]) else ""))
        dur = float(l["duration"]) if "duration" in l else 3.0 if slide else None
        if at.get("start") is not None: a = max(0.0, at["start"])
        else: a = max(0.0, t + l["gap"]) if slide and "gap" in l else float(l.get("start", 0.0))
        if at.get("end") is not None:
            dur = at["end"] - a
            if dur < 0.1: warns.append(f"{called}: it ends before it starts, check its pins"); dur = 0.1
        if not slide: out.append({**l, "start": a, **({} if dur is None else {"duration": dur})}); continue
        out.append({**{k: v for k, v in l.items() if k != "gap"}, "start": a, "duration": dur, **({"_open": True} if "inset" in l and "duration" not in l else {})}); t = a + dur
    return out, warns


def aside(layers, until):
    """Nothing after the end of the active zone (`active_until`) gets out of a slide, also not under the transition of the next one: what begins
    there is as good as turned off. What goes on past it stands still from then on (Layer.stands)."""
    if not isinstance(until, (int, float)): return layers
    return [{**l, "off": True} if l.get("visit") is None and l.get("type") != "lyrics" and float(l.get("start", 0.0)) >= until - 1e-3 else l for l in layers]


def length(layers):
    """Where the last of the settled things ends; what has no duration goes with the scene and says nothing."""
    return max([float(l.get("start", 0.0)) + float(l["duration"]) for l in layers if l.get("duration") is not None and l.get("type") != "zone"] or [0.0])


def shift_song(song, by):
    """The song's words and sections on a timeline that starts `by` seconds into it."""
    if not song or not by: return song
    def move(x):
        if isinstance(x, list): return [move(v) for v in x]
        if isinstance(x, dict):
            return {k: v - by if k in ("start_s", "end_s") and isinstance(v, (int, float)) else move(v) if k in ("lines", "words", "sections") else v
                    for k, v in x.items()}
        return x
    return move(song)


def shift_clock(clock, by):
    if not clock or not by: return clock
    c = copy.copy(clock); c.up, c.by = clock, by      # it stays that far from the clock it hears, which may move (SlideSprite.time)
    return c


def content(layer, scene):
    """The slide with its shared content filled in: (layer, warning or None)."""
    name = layer.get("use")
    if name is None: return layer, None
    made = (scene.get("shared") or {}).get(name)
    empty = {**layer, "layers": [], "markers": []}
    if not isinstance(made, dict): return empty, f"the shared slide \"{name}\" is not in the project"
    if name in scene.get("_inside", ()): return empty, f"the shared slide \"{name}\" is used inside itself"
    return {**layer, "layers": made.get("layers") or [], "markers": made.get("markers") or [], "size": made.get("size"),
            **{k: made.get(k) for k in CONTENT}}, None


def used(spec):
    """Names of the shared slides that are really seen from the project."""
    out, todo = set(), [spec.get("layers") or []]
    while todo:
        for l in todo.pop():
            if not isinstance(l, dict): continue
            if l.get("layers"): todo.append(l["layers"])
            n = l.get("use")
            if n is not None and n not in out:
                out.add(n); todo.append(((spec.get("shared") or {}).get(n) or {}).get("layers") or [])
    return out


def is_empty_place(layer):
    """A place of a template (`place: {name, size}`) that nothing was put into yet."""
    if not isinstance(layer.get("place"), dict): return False
    return not layer.get("layers") if layer["type"] == "slide" else layer["type"] in ("image", "video", "svg") and not layer.get("src") and not layer.get("page")


class Place:
    """Where the time of a slide is in the slide around it: own time + by. runs: [(from, to)] there while it plays, a panel can stand
    still (motion/route.py). cues: the moments its score waits for, bound by the slide around it (motion/score.py)."""
    def __init__(self, by=0.0, up=None, runs=((float("-inf"), float("inf")),), cues=None, own=None, mine=None):
        self.by, self.up, self.runs, self.cues, self.own = by, up, list(runs), cues, own
        self.mine = mine or (lambda t: t - by)      # a time of the slide around in the slide itself

    def mark(self, m):
        """When a mark is, in the time around: like a pin, or `{visit: name}` of the page."""
        around = self.up if self.up is not None else self.own
        if not isinstance(m, dict): return None
        if "visit" not in m: return mark_time(m, around)
        route, _, zero = around.get("_route") or (None, (), 0.0); v = route.visit(m["visit"]) if route else None
        return None if v is None else (v.end if m.get("edge") == "end" else v.at) - zero + float(m.get("plus", 0))


def inner(layer, scene):
    """The scene inside a slide layer, hearing the song from where the slide stands."""
    layer, _ = content(layer, scene)
    sub = {k: scene[k] for k in SHARED if k in scene}
    by = layer.get("start", 0.0) - layer.get("from", 0.0); times, at = layer.get("_times") or (None, 0.0)
    if times: by = layer.get("start", 0.0) - at - times.ahead(at)      # its clock can stand still (motion/route.py): the song of its first visit
    sub["_clock"], sub["_song"] = shift_clock(scene.get("_clock"), by), shift_song(scene.get("_song"), by)
    # the scene must reach the slide's end even when its beginning is trimmed off
    sub["_place"] = Place(by, scene, [(a + layer.get("start", 0.0) - at, b + layer.get("start", 0.0) - at) for a, b, _ in times.runs()] if times else [(layer.get("start", 0.0), float("inf"))], layer.get("cues"),
                          mine=(lambda t: times.own(t - layer.get("start", 0.0) + at)) if times else None)
    if times and sub["_clock"]: c = copy.copy(scene["_clock"]); c.up, c.by, c.lives = scene["_clock"], by, True; sub["_clock"] = c      # one of its own, `lives` moves it
    long = layer.get("duration", 3.0); sub.update(duration=max(layer.get("from", 0.0) + long, times.own(at + long) if times else 0.0), layers=layer.get("layers") or [],
               markers=layer.get("markers") or [], _inside=(*scene.get("_inside", ()), layer.get("use")))
    sub.update({k: layer[k] for k in CONTENT if layer.get(k) is not None})
    for k in ("_route", "_area", "_sides"):
        if layer.get(k): sub[k] = layer[k]
    if "_clip_end" in layer or "_clip_end" in scene: sub["_clip_end"] = layer.get("_clip_end", scene.get("_clip_end"))
    if layer.get("styles"): sub["styles"] = {**(scene.get("styles") or {}), **layer["styles"]}
    if layer.get("colors"): sub["colors"] = palette.of(layer, scene.get("colors"))
    if layer.get("music"):   # a song of its own, on its own time
        del sub["_clock"], sub["_song"]; music.tune(sub)
    if layer.get("size"): sub["width"], sub["height"] = (max(1, round(v)) for v in layer["size"])
    if not layer.get("use") and layer["type"] == "slide" and is_empty_place(layer):
        sub["layers"] = [{"type": "image", "place": {"name": layer["place"].get("name") or layer.get("name"), "size": [sub["width"], sub["height"]]}}]
    return sub


class SlideSprite(MovingSprite):
    """The picture of a slide at its own time. `scene` draws straight at the wanted size, so an enlarged slide stays sharp."""
    def __init__(self, scene, first, scale, pivot, pos):
        self.scene, self.first, self.k = scene, first, scale
        self.ahead = 0.0  # it plays for this long before its start already (motion/arrange.py)
        self.fine = None  # how much finer than its own canvas it can be drawn
        self.times, self.song, self._same = None, None, None     # a clock that can stand still, see `lives`
        self.melts = None # (how much of what is new there is, its time when it still showed the old): motion/crossfade.py
        self.tail = 0.0   # it plays on for this long after its end, under the transition of the next slide
        super().__init__((max(1, round(scene.w * scale)), max(1, round(scene.h * scale))), pivot, pos)

    def play_on(self, seconds):
        """Keeps the slide, and the slides inside that last to its end, moving for a while after it is over."""
        if seconds <= self.tail: return
        self.tail = seconds
        for l in self.scene.layers:
            if l.end is None or l.end < self.scene.duration - 0.05: continue
            l.tail = max(l.tail, seconds)
            if l.is_slide: l.units[0].sprite.play_on(seconds)
            elif hasattr(l.source, "over"): l.source.over = l.end - l.start      # as in Scene._hand_over

    def lives(self, times, at):
        """It gets the clock of a panel (route.Times); `at`: when it comes onto the page."""
        self.times, self.zero = times, at; own = self.scene.clock; self.placed = self.scene.place.by + times.ahead(at)
        if own and not self.scene.spec.get("music"): self.song = own, own.by + times.ahead(at)

    def time(self, t):
        if self.times:
            p = t + self.zero
            if self.song: self.song[0].by = self.song[1] - self.times.ahead(p)
            self.scene.place.by = self.placed - self.times.ahead(p)
            return min(self.times.own(p), self.scene.duration + self.tail - 1e-6)
        return self.first + min(max(t + self.ahead, 0.0), self.scene.duration + self.tail - self.first - 1e-6)

    def when(self, own):
        """The moment, from its start, when it shows its own time `own`."""
        return self.times.when(own) - self.zero if self.times else own - self.first - self.ahead

    def at(self, t, rest=False):
        if self.fine is None: self.fine = max(fine(self.scene) or 1.0, 1.3)
        k = self.k if zoom() == 1 else max(self.k, min(self.k * zoom(), self.fine))      # finer than the pictures in it makes no sense
        old = None if self.melts is None or rest else self.time(self.melts[1])
        now = self.time(t); same = (now, old, self.melts and self.melts[0], rest, k * detail(), zoom(), str(getattr(self.scene, "seen", None)))
        if self.times and same == self._same: return       # it stands still: the picture is there
        self._same = same
        def drawn(own):
            with sharper(k * detail()): return self.scene.render(own, rest, k * detail())
        if old is None or old == now: self.show(drawn(now)); return
        self.time(self.melts[1]); was = drawn(old); self.time(t)      # `time` sets the clock of the song, too
        self.show(mix(was, drawn(now), self.melts[0]))


class ViewSprite(MovingSprite):
    """A slide seen through a window: a part of it (`window`, a box in its picture), with an edge, darker when it stands aside.
    `still`: it always shows the same moment, drawn once."""
    def __init__(self, slide, made=None, window=None, still=False, edge=None, form=None, box=None):
        self.form, self.gone = form, False      # a frame that is no straight box (motion/form.py); there is no room for it now
        self.edge, self.first, self.over, self.around = edge, edge, 0.0, None      # the setting its edge is made from; how far it is open over its neighbours (motion/window.py)
        self.slide, self.made, self.window, self.shade, self.bare = slide, made, window, 1.0, False
        self.still, self.kept = still, None
        self.inset = None     # how far each side is moved in: left, top, right, bottom, parts of the window (the camera of a page, motion/arrange.py)
        self.pad = p = made.pad if made else 0
        w, h = (window[2] - window[0], window[3] - window[1]) if window else slide.size
        size = (w + 2 * p, h + 2 * p); self.box = tuple(box or (0, 0, w, h))      # where the middles of its sides are, in what is seen
        fx, fy = slide.pivot[0] / slide.size[0], slide.pivot[1] / slide.size[1]
        # the middle of the window stands where the middle of the slide would
        mid = (slide.pos[0] - slide.pivot[0] + slide.size[0] / 2, slide.pos[1] - slide.pivot[1] + slide.size[1] / 2)
        pv = (p + fx * w, p + fy * h)
        super().__init__(size, pv, (mid[0] - size[0] / 2 + pv[0], mid[1] - size[1] / 2 + pv[1]))
        self.built, self.mid, self.turn = (slide.k, slide.size, window, made, size, pv, self.pos, self.box), mid, (fx, fy)

    def widest(self, size):
        """How large its frame gets: the edge is made for that, a smaller frame takes parts of it."""
        self.large = edges.around(self.edge, [round(v) for v in size]) if self.made and not self.form else None

    def _as_worn(self, made):
        """The edge that was made for its place on the page, or the one it has now in that place."""
        if self.edge is self.first: return made
        size = tuple(round(v - 2 * self.pad) for v in self.size); return self.form.made(size, self.box) if self.form else edges.around(self.edge, size)

    def wear(self, edge):
        """Another edge around the frame as it stands now, with the same room for it (motion/frames.py)."""
        if edge == self.edge: return
        self.edge = edge; size = tuple(round(v - 2 * self.pad) for v in self.size)
        if self.form: self.form.edge = edge; self.made = self.form.made(size, self.box); return
        if getattr(self, "large", None): self.widest(self.large.size)
        self.made = edges.around(edge, size) if self.window == self.built[2] else self.large.shorter(size)

    def stand(self, now):
        """now: (how large the picture is drawn, the part of it in the frame, how far the middle of the frame is from its place, its box in it) | None = in its place."""
        if now is None: self.slide.k, self.slide.size, self.window, self.made, self.size, self.pivot, self.pos, self.box = self.built; self.made = self._as_worn(self.made); return
        k, w, by, self.box = now; size = (w[2] - w[0], w[3] - w[1]); p = self.pad; whole = tuple(round(v) for v in size); s = self.slide.scene
        self.slide.k, self.slide.size, self.window = k, (max(1, round(s.w * k)), max(1, round(s.h * k))), w
        if self.form: self.made = self.form.made(whole, self.box)
        elif self.large and self.made.size != whole: self.made = self.large.shorter(whole)
        self.size = (size[0] + 2 * p, size[1] + 2 * p); self.pivot = (p + self.turn[0] * size[0], p + self.turn[1] * size[1])
        self.pos = tuple(m + b - s / 2 + v for m, b, s, v in zip(self.mid, by, self.size, self.pivot))

    @property
    def scene(self): return self.slide.scene

    @property
    def melts(self): return self.slide.melts
    @melts.setter
    def melts(self, v): self.slide.melts = v

    def time(self, t): return self.slide.time(t)
    def when(self, own): return self.slide.when(own)
    def play_on(self, seconds): self.slide.play_on(seconds)

    def _part(self):
        """Its box with the sides moved in."""
        x0, y0, x1, y1 = self.box; l, u, r, d = self.inset or (0.0,) * 4; w, h = x1 - x0, y1 - y0; return x0 + l * w, y0 + u * h, x1 - r * w, y1 - d * h

    def _formed(self): return self.form.made([round(v - 2 * self.pad) for v in self.size], self._part()) if self.inset else self.made

    def _moved_in(self, im, made):
        """The picture with its edge around a smaller part of it, everything where it was."""
        w, h = im.size; l, u, r, d = self.inset; box = (round(l * w), round(u * h), w - round(r * w), h - round(d * h)); size = (box[2] - box[0], box[3] - box[1])
        p = 0
        if made: made = made if made.size == im.size else made.sized(im.size); p = made.pad; made = made.shorter(size)
        part = im.crop(box); part = made.put(part) if made else part
        out = Image.new(part.mode, (w + 2 * p, h + 2 * p)); out.paste(part, box[:2]); own = own_part(part)
        if own: out.picture = Image.new("L", out.size); out.picture.paste(own, box[:2])
        return out

    def at(self, t, rest=False):
        w, k = self.window or (0, 0, *self.slide.size), self.slide.k      # what is seen of the slide, on its own canvas: without and with the sides moved in
        on = lambda b: [(v + w[q % 2]) / k for q, v in enumerate(b)]
        self.slide.scene.seen = (on(self.box), on(self._part())) if self.inset and not rest else None
        if self.bare:   # only where the slide is seen: for a figure that goes behind the edges
            made = self._formed() if self.form else self.made; hole = made.hole if made else Image.new("L", [round(v) for v in self.size], 255)
            if self.inset and not self.form: hole = self._moved_in(Image.new("RGBA", [round(v - 2 * self.pad) for v in self.size], "white"), self.made and self.made.only_hole()).getchannel("A")
            self.img = Image.merge("RGBA", (hole, hole, hole, hole)); return
        im = self.kept[1] if self.kept and self.kept[0] == (detail(), zoom()) else None
        if im is None:
            self.slide.at(t, rest); im, (w, _) = self.slide.pixels()
            if self.window: im = im.crop([round(v * im.width / w) for v in self.window])
            made = self._formed() if self.form else self.made; im = self._moved_in(im, made) if self.inset and not self.form else made.put(im) if made else im
            if self.still: self.kept = ((detail(), zoom()), im)
        if self.shade < 0.999 and not rest: im = with_part(im.point([round(v * self.shade) for v in range(256)] * 3 + list(range(256))), own_part(im))
        self.show(im)


STRIP = {"direction": "left", "speed": 150, "gap": 40, "rows": 1, "row_gap": 20, "counter": True, "stagger": True, "offset": 0.0}


class StripSprite(SlideSprite):
    """One slide repeated in a row that runs across the whole canvas and never ends.

        strip:
          direction: left     # right, up, down
          speed: 150          # px a second; 0 = the row stands still
          gap: 40             # px between the figures (0 = one endless picture, less than 0 = they overlap)
          rows: 1             # several rows (columns when it runs up or down), `row_gap` px apart
          counter: true       # every other row runs the other way
          stagger: true       # every other row is shifted by half a step
          offset: 0.4         # each figure is this many seconds ahead of the one before it, so they do not move as one

    Only the figures in view are drawn. All of them are at most `KINDS` pictures: the slide is rendered once for each
    different moment it is seen at (once in all without `offset`), the rest is laying that picture down again."""
    KINDS = 8

    def __init__(self, scene, first, scale, strip, canvas, pos, pv, edge=None):
        super().__init__(scene, first, scale, (0, 0), (0, 0)); self.made = edges.around(edge, (scene.w, scene.h), scale)
        o = self.o = {**STRIP, **strip}; fw, fh = self.fig = self.size
        self.flat = o["direction"] not in ("up", "down"); self.rows = max(1, int(o["rows"]))
        along, across = (fw, fh) if self.flat else (fh, fw)
        self.step = max(along + float(o["gap"]), along * 0.1, 4.0); self.pitch = across + float(o["row_gap"])
        self.joined = float(o["gap"]) == 0 and not self.made   # edge to edge: one endless picture
        thick = max(1, math.ceil(across + (self.rows - 1) * max(self.pitch, 1)))
        self.len = canvas[0 if self.flat else 1]
        self.size = (self.len, thick) if self.flat else (thick, self.len)
        x, y = pos; mid = canvas[0 if self.flat else 1] / 2
        # the row covers the canvas whatever the position is; the position along it moves the figures in it
        self.phase = (x if self.flat else y) - mid
        cx, cy = (canvas[0] / 2, y) if self.flat else (x, canvas[1] / 2)
        self.pivot = pv(self.size); self.pos = (cx - self.size[0] / 2 + self.pivot[0], cy - self.size[1] / 2 + self.pivot[1])
        self.heads = [i * float(o["offset"]) for i in range(self.KINDS if o["offset"] else 1)]
        low = min(self.heads); self.heads = [a - low for a in self.heads]
        super().play_on(max(self.heads))   # a figure ahead of the others goes on after the slide's end

    def play_on(self, seconds): super().play_on(seconds + max(self.heads))

    def at(self, t, rest=False):
        o, made, q = self.o, {}, detail()
        img = Image.new("RGBA", [max(1, round(v * q)) for v in self.size]); own = Image.new("RGBA", img.size) if self.made else None; fw, fh = self.fig; p = 2 * self.made.pad if self.made else 0
        for r in range(self.rows):
            back = (o["direction"] in ("left", "up")) != bool(o["counter"] and r % 2)
            run = (0 if rest else t * float(o["speed"])) * (-1 if back else 1)
            x0 = self.len / 2 + self.phase + run + (self.step / 2 if o["stagger"] and r % 2 else 0)   # center of figure 0
            half = (fw if self.flat else fh) / 2
            first, last = math.ceil((-half - x0) / self.step), math.floor((self.len + half - x0) / self.step)
            if self.joined: first, last = first - 1, last + 1; row = []   # its own ends stay out of sight
            for i in range(first, last + 1):
                k = (i + 3 * r) % len(self.heads)
                if k not in made:
                    im = self.scene.render(self.time(max(t, 0.0) + self.heads[k]), rest, self.k * q); im = self.made.put(im) if self.made else im
                    made[k] = MovingSprite((fw + p, fh + p), (fw / 2 + p / 2, fh / 2 + p / 2), (0, 0)); made[k].show(im)
                if self.joined: row.append(made[k].img); continue
                a, b = x0 + i * self.step, r * max(self.pitch, 1) + (fh if self.flat else fw) / 2
                made[k].pos = (a, b) if self.flat else (b, a)
                for c, s in ((img, made[k]), *([(own, part_twin(made[k]))] if own else ())): place(c, s, {}, None if q == 1 else scale_matrix(q))
            if self.joined: place(img, self._row(row, x0 + (first + last) / 2 * self.step, r * max(self.pitch, 1) + (fh if self.flat else fw) / 2, q), {}, None if q == 1 else scale_matrix(q))
        self.show(with_part(img, own and own.getchannel("R")))

    def _row(self, figures, a, b, q):
        """Figures that stand edge to edge as one picture with its middle at (a, b): laid pixel to pixel and moved together. Moved one by one,
        each has soft edges between two pixels, and what lies behind shows through there as a thin line."""
        ends = [round(i * self.step * q) for i in range(len(figures) + 1)]; thick = max(im.size[1 if self.flat else 0] for im in figures)
        whole = Image.new("RGBA", (ends[-1], thick) if self.flat else (thick, ends[-1]))
        for im, x, end in zip(figures, ends, ends[1:]):
            size = (end - x, thick) if self.flat else (thick, end - x)
            whole.paste(im if im.size == size else im.resize(size, Image.LANCZOS), (x, 0) if self.flat else (0, x))
        long = len(figures) * self.step; size = (long, self.fig[1]) if self.flat else (self.fig[0], long)
        out = MovingSprite(size, (size[0] / 2, size[1] / 2), (a, b) if self.flat else (b, a)); out.show(whole); return out
