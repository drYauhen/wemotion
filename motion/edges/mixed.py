import numpy as np
from .. import paper
from ..presets import P
from . import ROUND, edge
from .scissors import GAPS, LEAST, PAPER, RIM, SMOOTH, SNIP, least
from .torn import ROUGH, room


def _share(m, side, part):
    """1 where the edge is torn, 0 where it is cut, with a short change-over."""
    ys, xs = np.nonzero(m > 127); h, w = m.shape
    axis = np.linspace(0, h - 1, h)[:, None] if side in ("top", "bottom") else np.linspace(0, w - 1, w)[None, :]
    v = ys if side in ("top", "bottom") else xs
    a, b = (float(v.min()), float(v.max())) if len(v) else (0.0, 1.0)
    q = (axis - a) / max(b - a, 1.0)
    if side in ("bottom", "right"): q = 1 - q
    return (np.clip((part - q) / 0.05 + 0.5, 0, 1) * np.ones((h, w))).astype(np.float32)


@edge("mixed", "Partly torn", {"rim": RIM, "snip": SNIP, "smooth": SMOOTH, "rough": ROUGH,
      "side": P("bottom", choices=["top", "bottom", "left", "right"], doc="Which side is torn, the rest is cut", label="Torn side"),
      "part": P(0.5, 0, 1, "How much of it is torn", label="Torn part"), "gaps": GAPS, "least": LEAST, "radius": ROUND, "paper": PAPER}, room, back="paper")
def mixed(shape, k, seed):
    """Cut with scissors, one side of it torn"""
    m = shape.mask; q = _share(m, k("side"), k("part"))
    both = zip(paper.scissors(m, k("rim"), k("snip"), least(k), k("smooth")), paper.torn(m, k("rim"), k("rough"), seed, least=least(k)))
    return paper.finish(*(a * (1 - q) + b * q for a, b in both), k("paper"), seed)
