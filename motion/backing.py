"""The paper of a cutout is the background of its own picture or clip: nothing is cut along the hair, the scissors go around figure and background together.

    edge: {kind: scissors, params: {rim: 18, sheet: background, border: 7}}      # the background as it is, a white outline around it
    edge: {kind: scissors, params: {rim: 18, sheet: bright background}}          # the background brightened to white

For a figure before one plain pale wall. The cut itself is made by the edge (motion/edges/scissors.py); here the picture is made ready for it: a little grain
where the figure is not, the wall brightened, a neighbour that reaches into the cut covered with the wall. The mask only says where that is done, so it need not be exact."""
from functools import lru_cache
import cv2
import numpy as np
from PIL import Image
from . import paper

WHITE = 250        # how bright the paper of `bright background` is, 0..255


def ready(pic, figure, seed=1, bright=False, others=None):
    """`pic` (RGB) for a cut that shows its background. figure, others (L, its size): the figure; what else is seen there and has to go."""
    m = np.asarray(figure); gone = np.asarray(others) if others is not None and others.getbbox() else None
    if m.min() > 127: return pic      # no background is left
    im = np.asarray(pic.convert("RGB"), np.float32); body = (m > 127).astype(np.uint8)
    out = cv2.distanceTransform(1 - body, cv2.DIST_L2, 5) - cv2.distanceTransform(body, cv2.DIST_L2, 5)      # px from the outline, more than 0 outside
    empty = wall(im, m if gone is None else np.maximum(m, gone)) if bright or gone is not None else None
    if gone is not None and empty is not None:
        far = cv2.distanceTransform((gone <= 127).astype(np.uint8), cv2.DIST_L2, 5); a = ((1 - _smooth(6, 12, far)) * _smooth(1, 4, out))[..., None]; im = im * (1 - a) + empty * a
    if bright and empty is not None:
        alike = 1 - _smooth(8, 36, np.abs(im - empty).max(-1))      # skin and clothes keep their color, also where the mask is not exact
        a = (_smooth(-12, -2, out) * np.maximum(alike, _smooth(6, 14, out)))[..., None]; im = im * (1 + (WHITE / np.maximum(empty, 60) - 1) * a)
    im = im * (1 + _grain(m.shape, seed) * _smooth(2, 16, out))[..., None]
    return Image.fromarray(np.clip(im, 0, 255).round().astype(np.uint8))


def wall(im, figure):
    """The empty wall behind the figures, smooth, as large as the picture (RGB, float32); None when too little of it is seen."""
    h, w = figure.shape; k = max(1, min(w, h) // 120); s = (max(w // k, 1), max(h // k, 1)); im = cv2.resize(im, s, interpolation=cv2.INTER_AREA); m = cv2.resize(figure.astype(np.float32) / 255, s, interpolation=cv2.INTER_AREA)
    free = (cv2.dilate(m, np.ones((7, 7))) < 0.02).astype(np.float32)
    if free.mean() < 0.01: return None
    soft = lambda x, by: cv2.GaussianBlur(x, (0, 0), by, borderType=cv2.BORDER_REFLECT); mean = (im * free[..., None]).sum((0, 1)) / free.sum()
    def around(by): n = soft(free, by); return (soft(im * free[..., None], by) + mean * 1e-3) / (n + 1e-3)[..., None], n
    near, n = around(6); far, _ = around(40); a = np.clip(n * 4, 0, 1)[..., None]
    return cv2.resize(soft(near * a + far * (1 - a), 3), (w, h), interpolation=cv2.INTER_CUBIC)


def _smooth(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)


@lru_cache(8)
def _grain(shape, seed): return (0.008 * paper.noise(shape, 2.2, seed + 9) + 0.011 * paper.noise(shape, 9, seed + 5)).astype(np.float32)
