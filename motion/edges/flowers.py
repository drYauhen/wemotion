import math
from functools import lru_cache
import numpy as np
from PIL import Image, ImageDraw
from ..graphics import rgba
from ..presets import P
from . import ROUND, edge


@lru_cache(512)
def _flower(size, color, middle, leaf, turn):
    """One flower from above, `size` px wide, on two leaves or none."""
    q = 4; n = size * q; im = Image.new("RGBA", (n, n)); d = ImageDraw.Draw(im); c, r = n / 2, n / 2
    dark = lambda col, v: tuple(int(x * v) for x in rgba(col)[:3]) + (255,)
    dot = lambda a, far, rad, fill: d.ellipse([c + math.cos(a) * far - rad, c + math.sin(a) * far - rad, c + math.cos(a) * far + rad, c + math.sin(a) * far + rad], fill=fill)
    if leaf:
        for a in (turn + 0.5, turn + 2.9):
            tip = (c + math.cos(a) * r * 0.98, c + math.sin(a) * r * 0.98)
            side = [(c + math.cos(a + s) * r * 0.62, c + math.sin(a + s) * r * 0.62) for s in (-0.42, 0.42)]
            d.polygon([(c, c), side[0], tip, side[1]], fill=dark(leaf, 1)); d.line([(c, c), tip], fill=dark(leaf, 0.75), width=q)
    petals = [turn + i * math.tau / 5 for i in range(5)]
    for a in petals: dot(a, r * 0.40, r * 0.335, dark(color, 0.72))      # a thin darker rim keeps the petals apart
    for a in petals: dot(a, r * 0.40, r * 0.30, dark(color, 1))
    for a in petals: dot(a, r * 0.27, r * 0.07, dark(color, 0.8))
    dot(0, 0, r * 0.2, dark(middle, 0.8)); dot(0, 0, r * 0.16, dark(middle, 1))
    return im.convert("RGBa").resize((size, size), Image.LANCZOS).convert("RGBA")


@edge("flowers", "Little flowers", {"size": P(44, 8, 200, "How large the largest are", "px", label="Size, px"),
      "count": P(1.0, 0.3, 2.5, "How close they sit", label="How many"),
      "radius": ROUND, "color": P("#F48FB1", doc="Most of the flowers", label="Flowers"), "second": P("#FFF6EC", doc="The others", label="Other flowers"),
      "middle": P("#F6B93B", doc="Their middles", label="Middles"), "leaf": P("#5E8C4A", doc="Color of the leaves", label="Leaves")},
      lambda k, whole: k("size") * 0.85 + 2)
def flowers(shape, k, seed):
    """Small flowers sit all along the outline"""
    # Seeds lie on a fixed grid and go to the nearest point of the outline, the nearer the larger. So on a moving figure
    # the flowers go along with it, and grow or shrink instead of jumping.
    size, cell = k("size"), k("size") * 0.6 / k("count"); d = shape.depth; h, w = d.shape
    gy, gx = np.gradient(d.astype(np.float32)); r = np.random.default_rng(seed); ny, nx = int(h / cell) + 1, int(w / cell) + 1
    dice = r.random((ny * nx, 6)); jy, jx = np.divmod(np.arange(ny * nx), nx)
    x = np.clip((jx + dice[:, 0]) * cell, 0, w - 1); y = np.clip((jy + dice[:, 1]) * cell, 0, h - 1)
    i, j = y.astype(int), x.astype(int); far = d[i, j]; near = 1 - np.abs(far) / (cell * 0.95)
    sheet = Image.new("RGBA", (w, h))
    for n in sorted(np.nonzero(near > 0.1)[0], key=lambda n: dice[n, 2]):
        big = round(size * (0.55 + 0.45 * dice[n, 3]) * min(1.0, near[n] * 2.2) ** 0.7)
        if big < 5: continue
        a, b = gx[i[n], j[n]], gy[i[n], j[n]]; q = math.hypot(a, b) + 1e-6; go = far[n] / q + (dice[n, 4] - 0.1) * size * 0.3      # more of it outside than on the figure
        im = _flower(big, k("color") if dice[n, 5] < 0.62 else k("second"), k("middle"), k("leaf") if dice[n, 4] < 0.4 else None, round(dice[n, 0] * 12) / 12 * math.tau / 5)
        at = (round(x[n] - a / q * go - big / 2), round(y[n] - b / q * go - big / 2))
        cut = (max(-at[0], 0), max(-at[1], 0)); sheet.alpha_composite(im, (at[0] + cut[0], at[1] + cut[1]), cut)
    px = np.array(sheet); share = 1 - px[..., 3] / 255; px[..., 3] = np.where(px[..., 3] > 0, 255, 0)
    return share, Image.fromarray(px, "RGBA")
