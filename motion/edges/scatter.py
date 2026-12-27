import numpy as np
from PIL import Image
from .. import filler
from ..presets import P
from . import edge


@edge("scatter", "Scattered figures", {
    "fill": filler.FILL, "where": P("along the edge", choices=["along the edge", "all over"], doc="Along the outline, or spread over all of it", label="Where"), "count": P(0, 0, 300, "How many there are in all; 0 = as many as lie side by side", label="How many"), "size": P(48, 8, 600, "How large the largest are", "px", label="Size, px"),
    "uneven": P(0.5, 0, 1, "How much smaller some are", label="Uneven sizes"), "loose": P(0.1, 0, 3, "How far they lie off the outline, in sizes", label="Off the line"),
    "turn": filler.TURN, "spin": P(0, 0, 360, "They turn all the time, or rock when the top stays up. Not in panels and pieces", "deg/s", label="Turning, °/s"),
    "appear": P(0, 0, 10, "They pop up one after another in so many seconds. Not in panels and pieces", "s", label="Pop up in, s"), "halo": filler.HALO},
      lambda k, whole: k("size") * (0.85 + k("loose")) + 2)
def scatter(shape, k, seed):
    """Flowers, circles, ducks or any figures of the library lie along the outline"""
    h, w = shape.mask.shape; p = shape.pad; curves = filler.box(p, p, w - 2 * p, h - 2 * p) if shape.whole else filler.outline(shape.mask)
    page = filler.paint((w, h), [(f, filler._at(f.x, f.y, f.size, f.angle)) for f in filler.placed(curves, k, seed)], k("halo")); px = np.array(Image.frombuffer("RGBa", (w, h), page.tobytes(), "raw", "RGBa", 0, 1).convert("RGBA"))
    share = 1 - px[..., 3] / 255; px[..., 3] = np.where(px[..., 3] > 0, 255, 0); return share, Image.fromarray(px, "RGBA")
