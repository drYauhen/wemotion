"""The frame of a slide: how its edge looks. Any slide can have one, whatever is in it and however it moves.

    - type: slide
      frame: {kind: torn, params: {rim: 10, rough: 0.7, paper: "#FBF5E6"}, seed: 1}
      layers: [...]

A frame belongs to the place, like effects. Sizes are pixels of the slide. The same settings always give the same frame."""
from functools import lru_cache
import json
import numpy as np
from PIL import Image, ImageDraw
from . import paper
from .graphics import MovingSprite, detail, rgba
from .presets import P, SCHEMA

FRAMES = {}


def frame(name, params):
    def deco(fn): FRAMES[name] = fn; SCHEMA["frame:" + name] = params; return fn
    return deco


# A frame is drawn once for a size: (pad, opening, sheet). `sheet` is the frame itself, `pad` px larger than the slide on
# every side; `opening` (L) says how much of the slide is seen; outside the sheet and the opening there is nothing.

@frame("torn", {"rim": P(10, 0, 80, "width of the bare paper", "px"), "rough": P(0.7, 0, 2, "how ragged"), "paper": P("#FBF5E6", doc="color of the paper")})
def _torn(size, k, seed):
    """Torn by hand, with a rim of bare paper"""
    full = Image.new("L", size, 255); o = {"mask": "full", "edge": "torn", "rim": k("rim"), "rough": k("rough"), "paper": k("paper"), "seed": seed}
    (a, pad), (b, _) = (paper.cut(Image.new("RGBA", size, (v, v, v, 255)), full, o) for v in (0, 255))   # what differs is the picture's share
    a, b = np.asarray(a).astype(np.float32), np.asarray(b).astype(np.float32)
    share = np.clip((b[..., 0] - a[..., 0]) / 255, 0, 1); alpha = a[..., 3] / 255
    rgb = np.where(share[..., None] < 0.9, a[..., :3] / np.maximum(1 - share[..., None], 0.1), np.array(rgba(k("paper"))[:3], np.float32))
    sheet = np.dstack([np.clip(rgb, 0, 255), a[..., 3]]).astype(np.uint8)
    return pad, Image.fromarray((share * alpha * 255).round().astype(np.uint8)), Image.fromarray(sheet, "RGBA")


@frame("line", {"width": P(12, 1, 200, "width of the line", "px"), "radius": P(0, 0, 400, "round corners", "px"), "color": P("#FFFFFF", doc="color of the line")})
def _line(size, k, seed):
    """A plain line around the slide"""
    q = 3; w, h = size; big = (w * q, h * q); r, lw = k("radius") * q, max(1, round(k("width") * q))
    def shape(inset, radius):
        m = Image.new("L", big)
        if big[0] > 2 * inset + 1 and big[1] > 2 * inset + 1: ImageDraw.Draw(m).rounded_rectangle((inset, inset, big[0] - 1 - inset, big[1] - 1 - inset), max(radius, 0), fill=255)
        return m.resize(size, Image.LANCZOS)
    sheet = Image.new("RGBA", size, rgba(k("color"))); sheet.putalpha(shape(0, r))
    return 0, shape(lw, r - lw), sheet


@frame("film", {"width": P(56, 12, 300, "width of the strip with the holes", "px"), "color": P("#15120F", doc="color of the film")})
def _film(size, k, seed):
    """A film strip with perforations, along the long sides"""
    q = 3; w, h = size; tall = h >= w; long, across = (h, w) if tall else (w, h)
    s = min(k("width"), across * 0.3); n = max(1, round(long / (s * 0.92))); step = long / n
    m = Image.new("L", (w * q, h * q), 255); d = ImageDraw.Draw(m)
    for side in (s / 2, across - s / 2):
        for i in range(n):
            c = (i + 0.5) * step; a, b = (side, s * 0.25), (c, step * 0.28)   # (middle, half) across and along
            x, y = (a, b) if tall else (b, a)
            d.rounded_rectangle([round(v * q) for v in (x[0] - x[1], y[0] - y[1], x[0] + x[1], y[0] + y[1])], round(s * 0.09 * q), fill=0)
    sheet = Image.new("RGBA", size, rgba(k("color"))); sheet.putalpha(m.resize(size, Image.LANCZOS))
    opening = Image.new("L", size); e = round(s)
    opening.paste(255, (e, 0, w - e, h) if tall else (0, e, w, h - e))
    return 0, opening, sheet


def param(name, params, key):
    d = SCHEMA["frame:" + name][key]; v = (params or {}).get(key, d.default)
    if isinstance(d.default, str): return v if isinstance(v, str) else d.default
    return min(max(float(v), d.min), d.max)


@lru_cache(48)
def _made(kind, params, seed, size, scale):
    """The frame at its own size, then brought to `scale`: a tear keeps its shape when the slide is made smaller."""
    p = json.loads(params); pad, opening, sheet = FRAMES[kind](size, lambda key: param(kind, p, key), seed)
    if scale != 1.0:
        w, h = (max(1, round(v * scale)) for v in size); pad2 = round(pad * scale); to = (w + 2 * pad2, h + 2 * pad2)
        pad, opening, sheet = pad2, opening.resize(to, Image.LANCZOS), sheet.resize(to, Image.LANCZOS)
    return pad, opening, sheet


def make(o, size, scale=1.0):
    """(pad, opening, sheet) for `frame: o`, or None when there is no such frame."""
    if not isinstance(o, dict) or o.get("kind") not in FRAMES: return None
    return _made(o["kind"], json.dumps(o.get("params") or {}, sort_keys=True), int(o.get("seed", 1)), tuple(size), scale)


def put(img, made):
    """The picture in its frame, `pad` px larger on every side."""
    if made is None: return img
    pad, opening, sheet = made
    q = img.width / (opening.width - 2 * pad)
    if q != 1:   # a rough preview: a smaller picture, and a smaller frame for it
        pad = round(pad * q); size = (img.width + 2 * pad, img.height + 2 * pad); opening, sheet = (x.resize(size, Image.BILINEAR) for x in (opening, sheet))
    return Image.composite(paper.spread(img, pad), sheet, opening)


class ViewSprite(MovingSprite):
    """A slide seen through a window: a part of it (`window`, a box in its picture), in a frame, darker when it stands aside.
    `still`: it always shows the same moment, drawn once."""
    def __init__(self, slide, frame=None, window=None, still=False):
        self.slide, self.made, self.window, self.shade, self.bare = slide, frame, window, 1.0, False
        self.still, self.kept = still, None
        self.pad = p = frame[0] if frame else 0
        w, h = (window[2] - window[0], window[3] - window[1]) if window else slide.size
        size = (w + 2 * p, h + 2 * p)
        fx, fy = slide.pivot[0] / slide.size[0], slide.pivot[1] / slide.size[1]
        # the middle of the window stands where the middle of the slide would
        mid = (slide.pos[0] - slide.pivot[0] + slide.size[0] / 2, slide.pos[1] - slide.pivot[1] + slide.size[1] / 2)
        pv = (p + fx * w, p + fy * h)
        super().__init__(size, pv, (mid[0] - size[0] / 2 + pv[0], mid[1] - size[1] / 2 + pv[1]))

    @property
    def scene(self): return self.slide.scene

    def time(self, t): return self.slide.time(t)
    def play_on(self, seconds): self.slide.play_on(seconds)

    def at(self, t, rest=False):
        if self.bare:   # only where the slide is seen: for a figure that goes behind the frames
            hole = self.made[1] if self.made else Image.new("L", self.size, 255)
            self.img = Image.merge("RGBA", (hole, hole, hole, hole)); return
        im = self.kept[1] if self.kept and self.kept[0] == detail() else None
        if im is None:
            self.slide.at(t, rest); im, (w, _) = self.slide.pixels()
            if self.window: im = im.crop([round(v * im.width / w) for v in self.window])
            im = put(im, self.made)
            if self.still: self.kept = (detail(), im)
        if self.shade < 0.999 and not rest: im = im.point([round(v * self.shade) for v in range(256)] * 3 + list(range(256)))
        self.show(im)
