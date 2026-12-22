"""Slides: a slide is a layer that holds layers of its own, slides included. The project itself is the root slide.

    - type: slide
      name: Dancers
      start: 44.1            # when it begins on the timeline of the slide it lies in
      gap: 0                 # instead of start: right after the slide before it (+ pause, - overlap)
      duration: 7            # it is on screen for this long
      from: 0                # its own time at that moment (more than 0 = its beginning is trimmed off)
      layers: [...]

A slide draws like any other layer, so `position`, `scale`, `in`, `idle`, `out`, `move` and `effects` work on it.
It has two clocks: its own time starts at `from`, but the song is heard where the slide really stands, at any depth.

Files written before nesting had a top-level `slides:` list; `upgrade` turns them into this form."""
import copy
from PIL import Image
from .graphics import Sprite

SHARED = ("width", "height", "fps", "preview_bg", "styles")   # the same for every slide of a project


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


def place(layers):
    """Start times of the slides in a list of layers: {index: start}. `gap` counts from the end of the slide before it."""
    out, t = {}, 0.0
    for i, l in enumerate(layers):
        if l.get("type") != "slide": continue
        out[i] = max(0.0, t + l["gap"]) if "gap" in l else float(l.get("start", 0.0))
        t = out[i] + l.get("duration", 3.0)
    return out


def length(layers):
    """Where the last slide ends."""
    return max([a + layers[i].get("duration", 3.0) for i, a in place(layers).items()] or [0.0])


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


def inner(layer, scene):
    """The scene inside a slide layer, hearing the song from where the slide stands."""
    sub = {k: scene[k] for k in SHARED if k in scene}
    by = layer.get("start", 0.0) - layer.get("from", 0.0)
    sub["_clock"], sub["_song"] = shift_clock(scene.get("_clock"), by), shift_song(scene.get("_song"), by)
    # the scene must reach the slide's end even when its beginning is trimmed off
    sub.update(duration=layer.get("from", 0.0) + layer.get("duration", 3.0), layers=layer.get("layers") or [])
    return sub


class SlideSprite(Sprite):
    """The picture of a slide at its own time. `scene` draws straight at the wanted size, so an enlarged slide stays sharp."""
    def __init__(self, scene, first, scale, pivot, pos):
        self.scene, self.first, self.k = scene, first, scale
        self.size = (max(1, round(scene.w * scale)), max(1, round(scene.h * scale)))
        super().__init__(None, pivot, pos)

    @property
    def img(self):
        if self._img is None: self._img = Image.new("RGBA", self.size)   # only its size is asked before the first frame
        return self._img

    @img.setter
    def img(self, v): self._img = v

    def time(self, t):
        return self.first + min(max(t, 0.0), self.scene.duration - self.first - 1e-6)

    def at(self, t, rest=False):
        self.img = self.scene.render(self.time(t), rest, self.k)
