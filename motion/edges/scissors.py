from .. import paper
from ..presets import P
from . import ROUND, edge

RIM = P(12, 0, 120, "White paper left around the picture", "px", label="White rim, px")
PAPER = P(paper.COLOR, doc="Color of the paper", label="Paper")
SHEET = P("color", choices=["color", "background", "bright background"], doc="What the paper is. color: one color, the figure is cut out along its outline; background: the background of the picture or clip itself, hair and fingers stay as they are; bright background: the same, brightened to white. For a figure before one plain pale wall", label="Paper is")
BORDER = P(0, 0, 60, "A second sheet under the first one, seen all around it. 0: none", "px", label="Outline, px")
GAPS = P("open", choices=["open", "closed"], doc="Gaps inside a figure, such as between an arm and the body. open: they are cut out too and get the same edge; closed: cut only around the figure, the picture stays in them", label="Gaps inside")
LEAST = P(16, 0, 300, "Gaps narrower than this stay closed, up to twice as wide they open little by little", "px", label="Smallest gap, px")
SNIP = P(9, 0, 60, "Longer straight snips look rougher", "px", label="Snip length")

SMOOTH = P(0.0, 0, 1, "0: chopped, straight snips with corners; 1: the scissors go round in one soft flowing line. The figure stays whole", label="Smooth cut")


def least(k): return k("least") if k("gaps") == "open" else None


@edge("scissors", "Scissors", {"rim": RIM, "sheet": SHEET, "paper": P(paper.COLOR, doc=PAPER.doc, label="Color of the paper", when={"sheet": ["color"]}),
                              "border": BORDER, "border_color": P("#FFFFFF", doc="Color of the outline around the paper", label="Color of the outline"),
                              "snip": SNIP, "smooth": SMOOTH, "gaps": GAPS, "least": LEAST, "radius": ROUND}, lambda k, whole: k("rim") * 3 + 32 + k("border") * 2, back="paper")
def scissors(shape, k, seed):
    """Cut out by hand with straight snips, some paper left around: of one color, or the background of the clip itself"""
    sheet, photo = paper.scissors(shape.mask, k("rim"), k("snip"), least(k), k("smooth"))
    share, out = paper.finish(sheet, photo if k("sheet") == "color" or shape.whole else sheet, k("paper"), seed)
    return share, paper.bordered(out, sheet, k("border"), k("snip"), None if least(k) is None else 0, k("smooth"), k("border_color"), seed) if k("border") else out
