import numpy as np
from PIL import Image, ImageDraw
from .. import paper
from ..graphics import rgba
from ..presets import P
from . import edge


def _box(size, inset, radius, q=3):
    big = (size[0] * q, size[1] * q); m = Image.new("L", big); inset, radius = max(0, round(inset * q)), max(radius * q, 0)
    if min(big) > 2 * inset + 1: ImageDraw.Draw(m).rounded_rectangle((inset, inset, big[0] - 1 - inset, big[1] - 1 - inset), radius, fill=255)
    return np.asarray(m.resize(size, Image.LANCZOS)) / 255


@edge("line", "Line", {"width": P(12, 1, 200, "Around a figure it runs outside, like on a sticker; on a full picture or a slide inside", "px", label="Width, px"),
      "radius": P(0, 0, 400, "Rounds the corners; on a figure it smooths the outline", "px", label="Round corners, px"),
      "color": P("#FFFFFF", doc="Color of the line", label="Color")}, lambda k, whole: 0 if whole else k("width") + 3)
def line(shape, k, seed):
    """A plain line in any color"""
    m, w, r = shape.mask, k("width"), k("radius")
    if shape.whole: size = m.shape[::-1]; share, out = _box(size, w, r - w), _box(size, 0, r)
    else:
        import cv2
        if r and shape.framed: shape = shape.rounded(r); m, r = shape.mask, 0
        if r: m = (cv2.GaussianBlur(m, (0, 0), min(r, 60) / 2) > 127).astype(np.uint8) * 255
        out = np.clip(paper.sdf(np.maximum(m, shape.mask) if r else m) + w + 0.5, 0, 1)
        share = np.clip(shape.depth - 1, 0, 1)        # over the outermost pixels, no light seam between the figure and its line
    sheet = Image.new("RGBA", m.shape[::-1], rgba(k("color"))); sheet.putalpha(Image.fromarray((out * 255).round().astype(np.uint8)))
    return share, sheet
