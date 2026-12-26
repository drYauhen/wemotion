import numpy as np
from .. import paper
from ..presets import P
from . import ROUND, edge
from .scissors import GAPS, LEAST, PAPER, RIM, least

ROUGH = P(1.0, 0, 3, "How ragged", label="Raggedness")


def room(k, whole): return k("rim") * 3 + 24 * k("rough") + 8


@edge("torn", "Torn paper", {"rim": RIM, "rough": ROUGH, "size": P(1.0, 0.1, 4, "How large the tear is: small as on a poster seen from far away, large as if held before the eyes. The rim keeps its width", "x", label="Size of the tear, ×"),
      "solid": P(1.0, 0, 1, "1: bare paper; less: the picture is seen through its white rim", label="How white the rim is"), "gaps": GAPS, "least": LEAST, "radius": ROUND, "paper": PAPER},
      lambda k, whole: k("rim") * 3 + 24 * k("rough") * k("size") + 8 * max(k("size"), 1), back="paper")
def torn(shape, k, seed):
    """Torn by hand, with a rim of bare paper"""
    sheet, photo = paper.torn(shape.mask, k("rim"), k("rough"), seed, k("size"), least(k)); share, out = paper.finish(sheet, photo, k("paper"), seed)
    return share + (np.clip(sheet + 0.5, 0, 1) - share) * (1 - k("solid")), out
