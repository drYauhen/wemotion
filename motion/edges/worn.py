from functools import lru_cache
import numpy as np
from .. import paper
from ..presets import P
from . import ROUND, edge
from .scissors import PAPER


@lru_cache(16)
def _tile(cell, n, seed): return paper.noise((n, n), cell, seed)


def _grain(shape, cell, seed, n):
    """Noise that does not change when the frame gets larger: a mirrored tile of n px."""
    t = _tile(cell, n, seed); at = lambda size: (lambda i: np.where(i < n, i, 2 * n - 1 - i))(np.arange(size) % (2 * n)); return t[np.ix_(at(shape[0]), at(shape[1]))]


def _corners(d):
    """0 along a side, up to 1 where the shape comes to a point: less of it lies around such a place than along a straight side."""
    import cv2
    H, W = d.shape; s = cv2.resize(d, (max(W // 4, 1), max(H // 4, 1)), interpolation=cv2.INTER_AREA); q = float(np.clip(d.max() / 4, 4, 70))
    around = cv2.GaussianBlur((s > 0).astype(np.float32), (0, 0), q / 4, borderType=cv2.BORDER_CONSTANT); side = 1 / (1 + np.exp(-1.7 * np.clip(s, 0, None) / q))
    return cv2.resize(np.clip((side - around) * 4, 0, 1) ** 1.5, (W, H))


@edge("worn", "Worn", {"wear": P(0.5, 0, 1, "How much of the picture is rubbed off along the edge", label="Wear"),
      "reach": P(16, 2, 150, "How far it goes into the picture", "px", label="Reaches in, px"),
      "size": P(1.0, 0.3, 5, "How large the specks are: small ones look as if seen from far away", "x", label="Size of the specks, ×"),
      "corners": P(0.6, 0, 1, "How much stronger it is in the corners; 0: as along the sides", label="More in the corners"), "radius": ROUND, "paper": PAPER}, back="paper")
def worn(shape, k, seed):
    """An old print: the outline stays, the ink is rubbed off in patches and specks, more in the corners, and the bare paper is seen"""
    size, turned = shape.mask.shape, k("size"); N = lambda cell, i, n: _grain(size, cell * turned, seed + i, n); cover = np.asarray(shape.mask, np.float32) / 255
    if shape.whole:
        H, W = size; x, y = np.arange(W, dtype=np.float32) + 0.5, np.arange(H, dtype=np.float32)[:, None] + 0.5; d = np.minimum(np.minimum(x, W - x), np.minimum(y, H - y))
    else: d = np.asarray(shape.depth, np.float32)
    corner = _corners(np.pad(d, 8, constant_values=-1))[8:-8, 8:-8] * k("corners"); patches = np.clip(0.55 + 0.55 * N(110, 1, 1500) + 0.25 * N(30, 2, 1000), 0, 1.6)
    much = k("wear") * (patches + 2.4 * corner); far = k("reach") * (0.5 + much + 2 * corner)
    level = much * 2.6 * np.exp(-1.6 * np.clip(d, 0, None) / far) - 1.15      # how near the ink is to being gone
    gone = np.clip((level + 0.34 * N(1.7, 3, 700) + 0.34 * N(5, 4, 850) + 0.26 * N(16, 5, 950)) * 2.2, 0, 1) * np.clip(1.5 - d / (far * 3 + 1), 0, 1) * (level > -1.1)
    return cover * (1 - gone), paper.bare(cover, k("paper"), N(2.2, 6, 700), N(9, 7, 850))
