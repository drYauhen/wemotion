"""Slides: a slide is a layer that holds layers of its own, slides included. The project itself is the root slide.

    - type: slide
      name: Dancers
      start: 44.1            # when it begins on the timeline of the slide it lies in
      gap: 0                 # instead of start: right after the slide before it (+ pause, - overlap)
      duration: 7            # it is on screen for this long
      from: 0                # its own time at that moment (more than 0 = its beginning is trimmed off)
      pin:                   # instead of numbers: its start and / or end stand on marks and move with them
        start: {section: Chorus, n: 2, plus: -0.3}    # the 2nd Chorus of the song, 0.3 s earlier
        end: {section: Chorus, n: 2, edge: end}       # or {marker: Drop}, a marker of the slide around it
      transition: {preset: tear, duration: 0.6}       # how it takes over from the slide before (motion/transitions.py)
      size: [600, 900]       # a small canvas of its own (default: the project's). What is outside of it is not seen
      frame: {kind: torn}                             # torn paper, a line or film around it (motion/frames.py)
      panels: {gap: 26} / carousel: {time: 3.4}       # how it places the slides in it (motion/arrange.py)
      zones: {Left: {box: [0, 0, 0.5, 1]}}            # where lyric lines may stand; text_zone: Left = they do (motion/zones.py)
      relay: {every: beat}                            # or lets them appear one after another (motion/relay.py)
      inside_effects: [{effect: flash}]               # effects for everything in it but the base (motion/lights.py)
      strip: {gap: 40, speed: 150}                    # repeated in an endless running row, see StripSprite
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
from . import frames, music
from .graphics import Sprite, place

CONTENT = ("panels", "carousel", "relay", "inside_effects", "music", "styles", "zones", "text_zone")   # part of a slide's content, like its layers
SHARED = ("width", "height", "fps", "preview_bg", "styles", "shared", "effect_sets", "_base")   # a slide has them from the one around it


def upgrade(spec):
    """The scene in the nested form. One old slide becomes the root itself; several become slides in the root."""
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
    `edge: end`) or a marker of the scene; `plus` seconds are added."""
    if not isinstance(mark, dict): return None
    t = None
    if "marker" in mark:
        t = next((m.get("t") for m in scene.get("markers") or [] if m.get("name") == mark["marker"]), None)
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
    """Layers with every slide's start and duration worked out: (layers, warnings). A pin whose mark is gone keeps the
    numbers the file has (the editor stores the last known ones)."""
    out, warns, t = [], [], 0.0
    for l in layers:
        if l.get("type") != "slide": out.append(l); continue
        pin = l.get("pin") if isinstance(l.get("pin"), dict) else {}
        at = {}
        for side in ("start", "end"):
            if side not in pin: continue
            at[side] = mark_time(pin[side], scene)
            if at[side] is None: warns.append(f"{l.get('name', 'Slide')}: the mark its {side} is pinned to is not found")
        dur = float(l.get("duration", 3.0))
        if at.get("start") is not None: a = max(0.0, at["start"])
        else: a = max(0.0, t + l["gap"]) if "gap" in l else float(l.get("start", 0.0))
        if at.get("end") is not None:
            dur = at["end"] - a
            if dur < 0.1: warns.append(f"{l.get('name', 'Slide')}: it ends before it starts, check its pins"); dur = 0.1
        out.append({**{k: v for k, v in l.items() if k != "gap"}, "start": a, "duration": dur}); t = a + dur
    return out, warns


def length(layers):
    """Where the last of the settled slides ends."""
    return max([l["start"] + l["duration"] for l in layers if l.get("type") == "slide"] or [0.0])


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
    c = copy.copy(clock); c.offset = clock.offset - by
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
    return not layer.get("layers") if layer["type"] == "slide" else layer["type"] in ("image", "video", "svg") and not layer.get("src")


def inner(layer, scene):
    """The scene inside a slide layer, hearing the song from where the slide stands."""
    layer, _ = content(layer, scene)
    sub = {k: scene[k] for k in SHARED if k in scene}
    by = layer.get("start", 0.0) - layer.get("from", 0.0)
    sub["_clock"], sub["_song"] = shift_clock(scene.get("_clock"), by), shift_song(scene.get("_song"), by)
    # the scene must reach the slide's end even when its beginning is trimmed off
    sub.update(duration=layer.get("from", 0.0) + layer.get("duration", 3.0), layers=layer.get("layers") or [],
               markers=layer.get("markers") or [], _inside=(*scene.get("_inside", ()), layer.get("use")))
    sub.update({k: layer[k] for k in CONTENT if layer.get(k) is not None})
    if layer.get("styles"): sub["styles"] = {**(scene.get("styles") or {}), **layer["styles"]}
    if layer.get("music"):   # a song of its own, on its own time
        del sub["_clock"], sub["_song"]; music.tune(sub)
    if layer.get("size"): sub["width"], sub["height"] = (max(1, round(v)) for v in layer["size"])
    if not layer.get("use") and layer["type"] == "slide" and is_empty_place(layer):
        sub["layers"] = [{"type": "image", "place": {"name": layer["place"].get("name") or layer.get("name"), "size": [sub["width"], sub["height"]]}}]
    return sub


class SlideSprite(Sprite):
    """The picture of a slide at its own time. `scene` draws straight at the wanted size, so an enlarged slide stays sharp."""
    def __init__(self, scene, first, scale, pivot, pos):
        self.scene, self.first, self.k = scene, first, scale
        self.ahead = 0.0  # it plays for this long before its start already (motion/arrange.py)
        self.tail = 0.0   # it plays on for this long after its end, under the transition of the next slide
        self.size = (max(1, round(scene.w * scale)), max(1, round(scene.h * scale)))
        super().__init__(None, pivot, pos)

    def play_on(self, seconds):
        """Keeps the slide, and the slides inside that last to its end, moving for a while after it is over."""
        if seconds <= self.tail: return
        self.tail = seconds
        for l in self.scene.layers:
            if l.end is not None and l.end >= self.scene.duration - 0.05: l.tail = max(l.tail, seconds); l.units[0].sprite.play_on(seconds)

    @property
    def img(self):
        if self._img is None: self._img = Image.new("RGBA", self.size)   # only its size is asked before the first frame
        return self._img

    @img.setter
    def img(self, v): self._img = v

    def time(self, t):
        return self.first + min(max(t + self.ahead, 0.0), self.scene.duration + self.tail - self.first - 1e-6)

    def at(self, t, rest=False):
        self.img = self.scene.render(self.time(t), rest, self.k)


STRIP = {"direction": "left", "speed": 150, "gap": 40, "rows": 1, "row_gap": 20, "counter": True, "stagger": True, "offset": 0.0}


class StripSprite(SlideSprite):
    """One slide repeated in a row that runs across the whole canvas and never ends.

        strip:
          direction: left     # right, up, down
          speed: 150          # px a second; 0 = the row stands still
          gap: 40             # px between the figures (less than 0 = they overlap)
          rows: 1             # several rows (columns when it runs up or down), `row_gap` px apart
          counter: true       # every other row runs the other way
          stagger: true       # every other row is shifted by half a step
          offset: 0.4         # each figure is this many seconds ahead of the one before it, so they do not move as one

    Only the figures in view are drawn. All of them are at most `KINDS` pictures: the slide is rendered once for each
    different moment it is seen at (once in all without `offset`), the rest is laying that picture down again."""
    KINDS = 8

    def __init__(self, scene, first, scale, strip, canvas, pos, pv, frame=None):
        super().__init__(scene, first, scale, (0, 0), (0, 0)); self.made = frames.make(frame, (scene.w, scene.h), scale)
        o = self.o = {**STRIP, **strip}; fw, fh = self.fig = self.size
        self.flat = o["direction"] not in ("up", "down"); self.rows = max(1, int(o["rows"]))
        along, across = (fw, fh) if self.flat else (fh, fw)
        self.step = max(along + float(o["gap"]), along * 0.1, 4.0); self.pitch = across + float(o["row_gap"])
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
        o, made = self.o, {}
        img = Image.new("RGBA", self.size); fw, fh = self.fig
        for r in range(self.rows):
            back = (o["direction"] in ("left", "up")) != bool(o["counter"] and r % 2)
            run = (0 if rest else t * float(o["speed"])) * (-1 if back else 1)
            x0 = self.len / 2 + self.phase + run + (self.step / 2 if o["stagger"] and r % 2 else 0)   # center of figure 0
            half = (fw if self.flat else fh) / 2
            for i in range(math.ceil((-half - x0) / self.step), math.floor((self.len + half - x0) / self.step) + 1):
                k = (i + 3 * r) % len(self.heads)
                if k not in made:
                    im = frames.put(self.scene.render(self.time(max(t, 0.0) + self.heads[k]), rest, self.k), self.made)
                    made[k] = Sprite(im, (im.width / 2, im.height / 2), (0, 0))
                a, b = x0 + i * self.step, r * max(self.pitch, 1) + (fh if self.flat else fw) / 2
                made[k].pos = (a, b) if self.flat else (b, a)
                place(img, made[k], {})
        self.img = img
