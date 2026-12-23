import math
import numpy as np
from PIL import Image, ImageDraw
from ..graphics import rgba
from ..presets import P
from . import edge


def _strip(size, s, q=3):
    """(opening, film) of a straight strip with holes along the long sides."""
    w, h = size; tall = h >= w; long, across = (h, w) if tall else (w, h)
    s = min(s, across * 0.3); n = max(1, round(long / (s * 0.92))); step = long / n
    m = Image.new("L", (w * q, h * q), 255); d = ImageDraw.Draw(m)
    for side in (s / 2, across - s / 2):
        for i in range(n):
            c = (i + 0.5) * step; a, b = (side, s * 0.25), (c, step * 0.28)   # (middle, half) across and along
            x, y = (a, b) if tall else (b, a)
            d.rounded_rectangle([round(v * q) for v in (x[0] - x[1], y[0] - y[1], x[0] + x[1], y[0] + y[1])], round(s * 0.09 * q), fill=0)
    opening = Image.new("L", size); e = round(s)
    opening.paste(255, (e, 0, w - e, h) if tall else (0, e, w, h - e))
    return np.asarray(opening) / 255, m.resize(size, Image.LANCZOS)


def _band(shape, s):
    """The same strip laid around a figure, its holes turned along the outline."""
    import cv2
    d = shape.depth; band = np.clip(d + s + 0.5, 0, 1) * 255; size = d.shape[::-1]
    smooth = cv2.GaussianBlur(d.astype(np.float32), (0, 0), s * 0.3)
    holes = np.zeros(d.shape, np.uint8); q = 16
    for c in cv2.findContours((smooth > -s / 2).astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)[0]:
        c = c[:, 0].astype(np.float32); run = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(np.vstack([c, c[:1]]), axis=0).T))])
        n = max(1, round(run[-1] / (s * 0.92))); step = run[-1] / n; at = lambda v: c[np.searchsorted(run, v % run[-1], "right") - 1]
        for i in range(n):
            p, u = at(i * step), at(i * step + step * 0.4) - at(i * step - step * 0.4); u = u / (math.hypot(*u) + 1e-6); v = np.array([-u[1], u[0]])
            box = [p + u * a * step * 0.28 + v * b * s * 0.25 for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
            cv2.fillConvexPoly(holes, (np.array(box) * q).round().astype(np.int32), 255, cv2.LINE_AA, 4)
    return np.clip(d - 1, 0, 1), Image.fromarray(np.minimum(band, np.where(d > 0, 255, 255 - holes)).astype(np.uint8))


@edge("film", "Film strip", {"width": P(56, 12, 300, "Width of the strip with the holes", "px", label="Width, px"),
      "color": P("#15120F", doc="Color of the film", label="Color")}, lambda k, whole: 0 if whole else k("width") + 3)
def film(shape, k, seed):
    """Film with perforations: along the long sides of a picture or a slide, all around a figure"""
    size = shape.mask.shape[::-1]
    share, solid = _strip(size, k("width")) if shape.whole else _band(shape, k("width"))
    sheet = Image.new("RGBA", size, rgba(k("color"))); sheet.putalpha(solid)
    return share, sheet
