from .. import paper
from ..presets import P
from . import edge
from .scissors import PAPER, RIM

ROUGH = P(1.0, 0, 3, "How ragged", label="Raggedness")


def room(k, whole): return k("rim") * 3 + 24 * k("rough") + 8


@edge("torn", "Torn paper", {"rim": RIM, "rough": ROUGH, "paper": PAPER}, room, back="paper")
def torn(shape, k, seed):
    """Torn by hand, with a rim of bare paper"""
    return paper.finish(*paper.torn(shape.mask, k("rim"), k("rough"), seed), k("paper"), seed)
