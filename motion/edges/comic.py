import cv2
import numpy as np
from PIL import Image
from ..graphics import rgba
from ..presets import P
from ..rand import rng
from . import edge

STYLES = ["plain", "double", "corners", "hand"]


def _round(d, r):
    """The depth of a form whose corners are rounded."""
    far = cv2.distanceTransform((d < r).astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE); return np.where(d >= r, d, cv2.GaussianBlur(r - far, (0, 0), 0.8))


@edge("comic", "Comic frame", {"width": P(5, 0, 60, "How thick the line is; 0: no line, the picture ends where the paper begins", "px", label="Width, px"),
      "color": P("#1B1714", doc="Color of the line", label="Color"),
      "style": P("double", doc="plain: one line; double: a thin one inside it; corners: the corners are cut off, rounded where the lines lean; hand: drawn by hand, a little uneven", choices=STYLES, label="Decoration"),
      "radius": P(0, 0, 200, "Rounds the corners", "px", label="Round corners, px"),
      "shadow": P(0.35, 0, 1, "The picture gets darker towards its frame, as if it lay deeper", label="Shadow inside"),
      "deep": P(36, 4, 300, "How far the shadow reaches into the picture", "px", label="Shadow reaches, px")})
def comic(shape, k, seed):
    """An ink line around the picture, a shadow inside it and small decorations; between their lines the page is seen"""
    H, W = shape.mask.shape; w, style = k("width"), k("style"); step = lambda v: np.clip(v + 0.5, 0, 1)
    x, y = np.arange(W, dtype=np.float32) + 0.5, np.arange(H, dtype=np.float32)[:, None] + 0.5; x, y = np.minimum(x, W - x), np.minimum(y, H - y)     # px to the nearest side
    if shape.whole:
        r = min(k("radius"), min(W, H) / 2); a, b = r - x, r - y; d = r - np.hypot(np.maximum(a, 0), np.maximum(b, 0)) - np.minimum(np.maximum(a, b), 0)
    else:
        d = shape.depth; r = k("radius") or (w * 2 + 7 if style == "corners" else 0)
        if r: d = _round(d, min(r, d.max() * 0.9))
        if style == "hand": d = d - cv2.resize(np.random.default_rng(seed).uniform(0, 1.1, (H // 60 + 2, W // 60 + 2)).astype(np.float32), (W, H), interpolation=cv2.INTER_CUBIC) * w
    more = 0.0      # ink outside of the frame itself
    if style == "hand" and shape.whole:      # the same from both ends of a side, so a shorter frame (Made.shorter) still meets in the middle
        def along(n, name): r = rng(seed, name); at = np.arange(0, n + 60, 60); return np.interp(np.minimum(np.arange(n), n - 1 - np.arange(n)), at, [r.uniform(0, 1.1) for _ in at]).astype(np.float32) * w
        up, left = np.arange(H)[:, None] < H / 2, np.arange(W) < W / 2
        d = np.minimum(d, np.minimum(y - np.where(up, along(W, "top"), along(W, "bottom")), x - np.where(left, along(H, "left")[:, None], along(H, "right")[:, None])))
    elif style == "corners" and shape.whole: cut = w * 4 + 14; more = step((cut * 0.5 - x - y) / 1.414); d = np.minimum(d, (x + y - cut) / 1.414)
    elif style == "double": more = step(d) * step(w - d); d = d - w * 1.8 - 2; w = max(w * 0.4, 1.2)
    cover = step(d) if shape.whole or style != "plain" or r else np.asarray(shape.mask, np.float32) / 255      # the frame and what is in it
    pic = step(d - w); ink = np.maximum(cover - pic, 0) + more; cover = np.clip(cover + more, 0, 1)
    share = pic * (1 - k("shadow") * np.clip(1 - (d - w) / k("deep"), 0, 1) ** 2)
    rest = np.maximum(cover - share, 1e-4)
    sheet = np.zeros((H, W, 4), np.uint8); sheet[..., :3] = np.round(np.asarray(rgba(k("color"))[:3], np.float32) * np.clip(ink / rest, 0, 1)[..., None])
    sheet[..., 3] = np.round(np.clip(rest / np.maximum(1 - share, 1e-4), 0, 1) * 255)
    return share, Image.fromarray(sheet)


comic.open = True     # the page is seen between its lines
