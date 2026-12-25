from .. import paper
from ..presets import P
from . import ROUND, edge

RIM = P(12, 0, 120, "White paper left around the picture", "px", label="White rim, px")
PAPER = P(paper.COLOR, doc="Color of the paper", label="Paper")
SNIP = P(9, 0, 60, "Longer straight snips look rougher", "px", label="Snip length")


@edge("scissors", "Scissors", {"rim": RIM, "snip": SNIP, "radius": ROUND, "paper": PAPER}, lambda k, whole: k("rim") * 3 + 32, back="paper")
def scissors(shape, k, seed):
    """Cut out by hand with straight snips, some white paper left around"""
    return paper.finish(*paper.scissors(shape.mask, k("rim"), k("snip")), k("paper"), seed)
