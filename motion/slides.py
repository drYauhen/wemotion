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


def inner(layer, scene):
    """The scene inside a slide layer, hearing the song from where the slide stands."""
    sub = {k: scene[k] for k in SHARED if k in scene}
    by = layer.get("start", 0.0) - layer.get("from", 0.0)
    sub["_clock"], sub["_song"] = shift_clock(scene.get("_clock"), by), shift_song(scene.get("_song"), by)
    # the scene must reach the slide's end even when its beginning is trimmed off
    sub.update(duration=layer.get("from", 0.0) + layer.get("duration", 3.0), layers=layer.get("layers") or [],
               markers=layer.get("markers") or [])
    return sub


class SlideSprite(Sprite):
    """The picture of a slide at its own time. `scene` draws straight at the wanted size, so an enlarged slide stays sharp."""
    def __init__(self, scene, first, scale, pivot, pos):
        self.scene, self.first, self.k = scene, first, scale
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
        return self.first + min(max(t, 0.0), self.scene.duration + self.tail - self.first - 1e-6)

    def at(self, t, rest=False):
        self.img = self.scene.render(self.time(t), rest, self.k)
