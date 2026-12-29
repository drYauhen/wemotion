"""The form of a frame that is not a straight box: a panel between slanted lines (motion/lines.py), a circle, a cloud, a figure of the
library. The edge goes around it (motion/edges), whatever it is."""
import json
from functools import lru_cache
import numpy as np
from PIL import Image, ImageDraw, ImageOps
from . import edges, lines, paper, shapes
from .graphics import rgba

FORMS = ["box", "circle", "cloud", "burst"]
CUTS = ["circle", "ellipse", "cloud", "burst"]      # what a picture can be cut out as, with the figures of the library (cut_out)


def known(shape): return shape in FORMS or shape in shapes.files()


def outlines(shape, size, seed=1):
    """A figure that fills `size`, as curves; None = the whole box."""
    from .bubble import outline
    w, h = size
    if shape == "box": return None
    if shape in ("cloud", "burst"): cs = [outline("thought" if shape == "cloud" else "shout", w / 2, h / 2, seed)]
    else:
        path = shapes.files().get(shape); a = np.linspace(0, 2 * np.pi, 240, endpoint=False)
        cs = shapes.outlines(path) if path and shape != "circle" else [np.stack([np.cos(a), np.sin(a)], 1)]
    pts = np.concatenate(cs); lo, hi = pts.min(0), pts.max(0); return [(c - lo) / (hi - lo) * (w, h) for c in cs]


def _drawn(cs, size, at, q):
    """The curves `q` times larger, with their left top at `at`."""
    import cv2
    big = np.zeros((size[1] * q, size[0] * q), np.uint8); cv2.fillPoly(big, [np.round((c + at) * q - 0.5).astype(np.int32) for c in cs], 255); return big


def drawn(shape, size, seed=1):
    """The figure that fills `size` as a mask (L)."""
    return Image.fromarray(_drawn(outlines(shape, size, seed), size, (0, 0), 4)).resize(size, Image.BOX)


def cut_out(o, size, seed=1):
    """The mask (L) of an `outline: {mask: form, form: circle}` in a picture of `size`: the largest one that lies in its middle, not stretched; a box, an ellipse, a cloud and a burst fill all of it. None for any other outline."""
    if not isinstance(o, dict) or o.get("mask") != "form": return None
    name = o.get("form", "circle"); w, h = size
    if name == "ellipse": name = "circle"
    elif name in FORMS[2:] or name not in shapes.files() and name != "circle": return Image.new("L", size, 255) if name not in FORMS[2:] else drawn(name, size, seed)
    else:
        a = np.concatenate(shapes.outlines(shapes.files()[name])) if name != "circle" else np.array([[0, 0], [1, 1]]); a = a.max(0) - a.min(0); k = min(size[0] / a[0], size[1] / a[1]); w, h = max(1, round(a[0] * k)), max(1, round(a[1] * k))
    out = Image.new("L", size); out.paste(drawn(name, (w, h), seed), ((size[0] - w) // 2, (size[1] - h) // 2)); return out


def of_shape(s):
    """The form of a `shape` layer as a mask (L)."""
    w, h = (max(1, round(v)) for v in s.get("size", [400, 40])); kind = s.get("shape", "rect")
    if kind not in ("rect", "box", "ellipse") and known(kind): return drawn(kind, (w, h), s.get("seed", 1))
    mask = Image.new("L", (w, h)); d = ImageDraw.Draw(mask)
    if kind == "ellipse": d.ellipse((0, 0, w - 1, h - 1), fill=255)
    else: d.rounded_rectangle((0, 0, w - 1, h - 1), s.get("radius", 0), fill=255)
    return mask


def _depth(shape, leans, seed, size, box, pad=0):
    """px to the outline of the form, more than 0 inside, with `pad` px around `size`."""
    W, H = size[0] + 2 * pad, size[1] + 2 * pad
    if shape is None:      # what lies between four lines
        x, y = np.arange(W, dtype=np.float32) + 0.5 - pad, np.arange(H, dtype=np.float32)[:, None] + 0.5 - pad; out = None
        for q, (at, k) in enumerate(lines.sides(box, leans)):
            d = ((x - at - k * y) if q % 2 == 0 else (y - at - k * x)) * (1 if q < 2 else -1) / np.hypot(1, k); out = np.broadcast_to(d, (H, W)) if out is None else np.minimum(out, d)
        return out.astype(np.float32)
    x0, y0, x1, y1 = box; big = _drawn(outlines(shape, (x1 - x0, y1 - y0), seed), (W, H), (x0 + pad, y0 + pad), 3)
    return np.asarray(Image.fromarray(paper.sdf(big)).resize((W, H), Image.BOX)) / 3


def _mask(depth): return Image.fromarray((np.clip(depth + 0.5, 0, 1) * 255).round().astype(np.uint8))


def _turned(shape, leans, seed, size, box, turn, pad=0):
    """The same on the way to a straight frame: turn 0 = the form, 1 = the box around it."""
    straight = _depth(None, lines.STRAIGHT, seed, size, box, pad) if turn else 0.0
    return straight if turn >= 1 else _depth(shape, leans, seed, size, box, pad) * (1 - turn) + straight * turn


@lru_cache(48)
def _made(edge, shape, leans, seed, ground, size, box, turn=0.0):
    o = json.loads(edge); whole = shape == "box"; more = 0 if whole else 2      # with nothing around it the form would have no side where it touches the box
    depth = None if whole else lambda pad: _turned(shape, leans, seed, size, box, turn, pad + more)
    m = Image.new("L", size, 255) if whole else _mask(depth(0)); made = edges.make(o, m, whole, depth); pad = made.pad + more
    if ground and edges.open_(o):      # between the lines lies its own paper, not the picture under it
        back = Image.new("RGBA", made.sheet.size, rgba(ground)); back.putalpha(ImageOps.expand(m, made.pad)); back.alpha_composite(made.sheet); made.sheet = back
    return edges.Made(size, pad, made.share, made.sheet, None, made.mask)


class Form:
    """shape: a figure that fills the box of the frame; without it the frame lies between lines that lean."""
    def __init__(self, edge=None, shape=None, leans=lines.STRAIGHT, seed=1, ground=None):      # ground: the color of the page
        self.edge, self.shape, self.leans, self.seed, self.ground = edge, shape, lines.STRAIGHT if shape else tuple(leans), seed, ground; self.turn = 0.0      # how far it is on the way to a straight frame

    def outer(self, box): return lines.outer(box, self.leans)

    def made(self, size, box=None):
        """Its edge, ready to go around a picture of `size` (edges.Made); box: where the middles of its sides are in it. None for a box without an edge."""
        if self.shape == "box" and not edges.known(self.edge) and "room" not in (self.edge or {}): return None
        return _made(json.dumps(self.edge, sort_keys=True), self.shape, self.leans, self.seed, self.ground, tuple(size), tuple(round(v * 2) / 2 for v in box or (0, 0, *size)), self.turn)

    def grown(self, box, by):
        """(mask, its left top) of the form `by` px larger on every side."""
        b = lines.box(lines.inside(lines.sides(box, self.leans), -by)); o = self.outer(b); at = [int(np.floor(v)) for v in o[:2]]; size = [int(np.ceil(v)) - a for v, a in zip(o[2:], at)]
        b = tuple(v - at[q % 2] for q, v in enumerate(b)); return Image.new("L", size, 255) if self.shape == "box" else _mask(_depth(self.shape, self.leans, self.seed, size, b)), at


def of(layer):
    """The form of a panel or an inset, or None for a straight box."""
    o = layer.get("_form"); return o and Form(layer.get("edge"), o.get("shape"), o.get("leans", lines.STRAIGHT), int(layer.get("seed", 1)), o.get("ground"))
