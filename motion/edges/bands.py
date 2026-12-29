from .. import bands as made
from ..presets import P
from . import ROUND, edge

MOVES = {"stands": ["turning", "running colors"]}


@edge("bands", "Color bands", {
    "colors": P(made.SUNSET, doc="From the picture outwards; `none` = the ground is seen through this one", label="Colors", kind="colors"),
    "width": P(96, 6, 900, "All bands together", "px", label="Width, px"),
    "side": P("around", choices=["around", "inside"], doc="Around the picture, or over its border: for what fills the screen", label="Where"), "radius": ROUND,
    "comes": P("at once", choices=made.WAYS, doc="Drawn: the bands run along the outline one after another and close. From the middle: rings open out of it. In pieces: they fly together. As a ribbon: it runs in along the ground and goes round", label="Comes"),
    "comes_in": P(1.2, 0.1, 10, "How long that takes", "s", label="Comes in, s", when={"comes": made.WAYS[1:]}),
    "stands": P("still", choices=["still", "turning", "running colors"], doc="Turning: in pieces, every other band the other way. Running colors: they go outwards band by band", label="Meanwhile"),
    "moves": P("on the beat", choices=["on the beat", "evenly"], doc="With the beats of the song, without one every half second", label="Moves", when=MOVES),
    "speed": P(1.0, 0.1, 4, "A step on every beat; 0.5 = on every second one", label="Speed, times", when=MOVES),
    "pieces": P(0, 0, 24, "Into how many pieces a band is cut, about; 0 = whole, only to turn it is cut", label="Pieces in a band"),
    "gap": P(0.12, 0, 0.8, "Between the pieces, part of them", label="Gap between pieces"),
    "goes": P("at once", choices=made.WAYS, doc="The same at its end. In pieces: it flies apart. As a ribbon: it comes undone and runs away", label="Goes"),
    "goes_in": P(1.0, 0.1, 10, "How long that takes", "s", label="Goes in, s", when={"goes": made.WAYS[1:]}),
    "from": P("left", choices=["left", "right"], doc="Where the ribbon comes from; it runs away to the other side", label="Ribbon from", when={"comes|goes": ["as a ribbon"]}),
    "picture": P("opens with it", choices=["opens with it", "is always there"], doc="Whether the picture opens and closes with its frame", label="The picture", when={"comes|goes": made.WAYS[1:]})},
      lambda k, whole: k("width") + 2 if k("side") == "around" else 0 if whole else 3)
def bands(shape, k, seed):
    """Colored bands around it: they can be drawn, turn, fly apart, run away as a ribbon, or grow over the screen"""
    return made.still(shape, k, seed)
