from .. import paper
from ..presets import P
from . import ROUND, edge

RIM = P(12, 0, 120, "White paper left around the picture", "px", label="White rim, px")
PAPER = P(paper.COLOR, doc="Color of the paper", label="Paper")
GAPS = P("open", choices=["open", "closed"], doc="Gaps inside a figure, such as between an arm and the body. open: they are cut out too and get the same edge; closed: cut only around the figure, the picture stays in them", label="Gaps inside")
LEAST = P(16, 0, 300, "Gaps narrower than this stay closed, up to twice as wide they open little by little", "px", label="Smallest gap, px")
SNIP = P(9, 0, 60, "Longer straight snips look rougher", "px", label="Snip length")

SMOOTH = P(0.0, 0, 1, "0: chopped, straight snips with corners; 1: the scissors go round in one soft flowing line. The figure stays whole", label="Smooth cut")


def least(k): return k("least") if k("gaps") == "open" else None


@edge("scissors", "Scissors", {"rim": RIM, "snip": SNIP, "smooth": SMOOTH, "gaps": GAPS, "least": LEAST, "radius": ROUND, "paper": PAPER}, lambda k, whole: k("rim") * 3 + 32, back="paper")
def scissors(shape, k, seed):
    """Cut out by hand with straight snips, some white paper left around"""
    return paper.finish(*paper.scissors(shape.mask, k("rim"), k("snip"), least(k), k("smooth")), k("paper"), seed)
