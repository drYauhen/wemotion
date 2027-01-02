"""The edge of a thing: what it is made of where it ends. Torn paper, scissors, a line, a film strip, flowers, scattered figures.

    - type: image            # or video, svg, shape, slide; also `panels: {edge: ...}` and `pieces: {edge: ...}`
      src: assets/band.jpg
      outline: {mask: auto}  # which shape it has: auto = the main figure | points = your outline | full. Not given = all of it
      edge: {kind: torn, params: {rim: 10, rough: 0.7}, seed: 1}     # which edge that shape has

The two do not know of each other: any edge goes around any shape. An edge is a file in this folder, found by itself; nothing
else has to be told about a new one, the editor gets its title and settings from here.

An edge is a function (shape, k, seed) -> (share, sheet). `shape` is what it goes around (see Shape), k("rim") a setting. `sheet`
(RGBA) is the edge itself, `share` (0..1) how much of the picture is seen over it; a half covering flower is an opaque sheet with
half a share. Both have the size of `shape.mask`. Neither knows the picture, so one edge serves a whole clip.
`kind: none` is no edge at all: a panel says it to have none on a page whose panels have one. Edges with several views are in
motion/frames.py; what they bring here is `room` (all views leave the same room around the picture) and `mix` (one on the way to another).
Sizes are pixels of the scene. The same settings always give the same edge."""
import importlib, json, pkgutil
from functools import cached_property, lru_cache
import numpy as np
from PIL import Image, ImageChops, ImageOps
from .. import backing, paper
from ..graphics import rgba, sharp, sharper, with_part
from ..presets import P

EDGES = {}
ROUND = P(0, 0, 400, "Rounds the corners; on a figure it smooths the outline", "px", label="Round corners, px")      # an edge that has this setting gets a shape that is round already


def edge(name, title, params, margin=lambda k, whole: 0, back=None):
    """margin(k, whole): how far it reaches out of the shape, px; whole: the shape is a full rectangle.
    back: the setting with the color that is seen where the picture itself is transparent (paper has no holes)."""
    def deco(fn): fn.name, fn.title, fn.params, fn.margin, fn.back = name, title, params, margin, back; EDGES[name] = fn; return fn
    return deco


class Shape:
    """What an edge goes around. mask: uint8, 255 inside, with room for the edge; whole: it is the full rectangle, `pad` px in.
    depth: its px to the outline, when somebody knows them better than the mask does."""
    def __init__(self, mask, pad, whole, depth=None):
        self.mask, self.pad, self.whole = mask, pad, whole
        if depth is not None: self.depth = depth

    @cached_property
    def depth(self): return paper.sdf(self.mask)     # px to the outline, more than 0 inside

    @property
    def framed(self): return self.whole or "depth" in self.__dict__      # a frame, not a figure that was cut out

    def round_depth(self, r):
        """The depth when the corners are rounded."""
        import cv2
        if self.whole:
            H, W = self.mask.shape; w, h = W - 2 * self.pad, H - 2 * self.pad; r = min(r, min(w, h) / 2)
            x, y = np.arange(W, dtype=np.float32) + 0.5 - self.pad, np.arange(H, dtype=np.float32)[:, None] + 0.5 - self.pad; a, b = r - np.minimum(x, w - x), r - np.minimum(y, h - y)
            return r - np.hypot(np.maximum(a, 0), np.maximum(b, 0)) - np.minimum(np.maximum(a, b), 0)
        d = self.depth; r = min(r, d.max() * 0.9)
        if r <= 0: return d
        far = cv2.distanceTransform((d < r).astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE); return np.where(d >= r, d, cv2.GaussianBlur(r - far, (0, 0), 0.8))

    def rounded(self, r):
        """The same shape with round corners. A figure is only smoothed, its thin parts stay."""
        if self.framed: d = self.round_depth(r); return Shape((np.clip(d + 0.5, 0, 1) * 255).round().astype(np.uint8), self.pad, False, d)
        import cv2
        return Shape((cv2.GaussianBlur(self.mask, (0, 0), min(r, 60) / 2) > 127).astype(np.uint8) * 255, self.pad, False)


class Made:
    """An edge that is ready to go around pictures of one size, `pad` px larger on every side."""
    def __init__(self, size, pad, share, sheet, back=None, mask=None):
        self.size, self.pad, self.share, self.sheet, self.back, self.mask = tuple(size), pad, share, sheet, back, mask

    def sized(self, size):
        """The same for a picture of another size: an edge keeps its form when the thing is made smaller."""
        k = size[0] / self.size[0]; pad = round(self.pad * k); to = (size[0] + 2 * pad, size[1] + 2 * pad)
        small = lambda x: x and x.resize(to, Image.LANCZOS if k > 0.3 else Image.BILINEAR)
        return Made(size, pad, small(self.share), small(self.sheet), self.back, small(self.mask))

    def shorter(self, size):
        """The same for a smaller part of the picture: the corners stay as they are, what is missing is taken out of the middle of the sides."""
        def cut(x):
            if x is None: return None
            a = np.asarray(x)
            for axis, n in ((0, size[1]), (1, size[0])):
                n += 2 * self.pad; one = n // 2; many = a.shape[axis]
                a = np.concatenate([np.take(a, range(one), axis), np.take(a, range(many - (n - one), many), axis)], axis)
            return Image.fromarray(a)
        return Made(size, self.pad, cut(self.share), cut(self.sheet), self.back, cut(self.mask))

    def with_room(self, pad):
        """The same with more empty room around it, `pad` px in all."""
        n = pad - self.pad; more = lambda x: x and ImageOps.expand(x, n, 0 if x.mode == "L" else (0, 0, 0, 0)); own = self.mask or Image.new("L", [v + 2 * self.pad for v in self.size], 255)
        return Made(self.size, pad, more(self.share or own), more(self.sheet or Image.new("RGBA", own.size)), self.back, more(own))

    def only_hole(self): return Made(self.size, self.pad, None, None, None, self.hole)

    @property
    def hole(self):
        """Where the picture itself is seen."""
        return ImageChops.darker(self.share, self.mask) if self.mask else self.share

    def put(self, img):
        """The picture with its edge."""
        if img.size != self.size: return self.sized(img.size).put(img)   # a rough preview
        part = self.share
        if part and img.mode == "RGBA" and img.getextrema()[3][0] < 255: part = ImageChops.darker(part, paper.spread(img.getchannel("A"), self.pad))
        return with_part(self._put(img), part)

    def _put(self, img):
        if self.back:
            if img.mode == "RGBA" and img.getextrema()[3][0] < 255:
                flat = Image.new("RGBA", img.size, rgba(self.back)); flat.alpha_composite(img); img = flat
            out = Image.composite(paper.spread(img.convert("RGB"), self.pad), self.sheet.convert("RGB"), self.share)
            out.putalpha(self.sheet.getchannel("A")); return out
        img = paper.spread(img.convert("RGBA"), self.pad)
        if self.mask: img.putalpha(ImageChops.darker(img.getchannel("A"), self.mask))
        if not self.sheet: return img
        return Image.composite(img.convert("RGBa"), self.sheet.convert("RGBa"), self.share).convert("RGBA")


def known(o): return isinstance(o, dict) and o.get("kind") in EDGES


def setting(o):
    """k(name) -> the value of a setting of the edge `o`, inside its limits."""
    ps, given = EDGES[o["kind"]].params, o.get("params") or {}
    def k(name):
        d = ps[name]; v = given.get(name, d.default)
        if name == "sheet" and "pictured" not in o: return d.default      # nothing with a background of its own
        if d.choices: return v if v in d.choices else d.default
        if isinstance(d.default, str): return v if isinstance(v, str) else d.default
        return min(max(float(v), d.min), d.max)
    return k


def pictured(o):
    """The edge `o` for a picture that has a background: its paper may be that background."""
    return {**o, "pictured": True} if known(o) and "sheet" in EDGES[o["kind"]].params else o


def backed(o):
    """Whether the edge `o` shows the background of the picture as its paper."""
    return known(o) and "pictured" in o and setting(o)("sheet") != "color"


def backing_of(o, img, figure, others=None):
    """The picture made ready for the edge `o`: figure (L) on its own background, when that is the paper."""
    return backing.ready(img, figure, int(o.get("seed", 1)), setting(o)("sheet") == "bright background", others) if backed(o) else img


def gapped(o):
    """From which width on the edge `o` cuts out the gaps inside a figure, px; None: it leaves them as they are."""
    if not known(o) or "gaps" not in EDGES[o["kind"]].params: return None
    k = setting(o); return max(k("least"), 1) if k("gaps") == "open" else None


def rim(o):
    """How wide the edge `o` stands around a figure, px."""
    k = setting(o); return next((k(n) for n in ("rim", "width") if n in EDGES[o["kind"]].params), 12)


def easy(o):
    """The edge `o` for a cut that is held: snips so long that they would go through the figure are made shorter."""
    k = setting(o); return {**o, "params": {**(o.get("params") or {}), "snip": min(k("snip"), k("rim") * 0.6)}} if {"snip", "rim"} <= set(EDGES[o["kind"]].params) else o


def moving_in(made, o, figure):
    """The picture of one moment for an edge that stays while the figure (L, as large as the picture) moves inside it: around the figure the bare paper is seen."""
    f = ImageOps.expand(figure, made.pad); paper_ = "rim" in EDGES[o["kind"]].params      # what is torn or cut lets all of the figure be seen that lies on the paper
    if backed(o): return made      # all that lies on the paper is seen, the background too
    return Made(made.size, made.pad, ImageChops.darker(f, made.sheet.getchannel("A") if paper_ else made.share), made.sheet, made.back, made.mask)


def _radius(o):
    """How round the shape is before the edge `o` gets it, px."""
    return setting(o)("radius") if known(o) and EDGES[o["kind"]].params.get("radius") is ROUND else 0


def margin(o, whole=False):
    """How much larger a picture gets on every side by the edge `o`, px."""
    return max(int(np.ceil(EDGES[o["kind"]].margin(setting(o), whole))) if known(o) else 0, o.get("room", 0) if isinstance(o, dict) else 0)


def open_(o):
    """The page is seen between its lines."""
    return isinstance(o, dict) and any(getattr(EDGES.get(x.get("kind")), "open", False) for x in (o, *o.get("mix", ())[:1]))


def _mixed(a, b, p):
    """Two edges around the same shape, one appears over the other."""
    s, t = (np.asarray(x.share, np.float32) / 255 for x in (a, b)); share = s + (t - s) * p; out = 0
    for x, part, q in ((a, s, 1 - p), (b, t, p)):
        c = np.asarray(x.sheet, np.float32) / 255; c = np.concatenate([c[..., :3] * c[..., 3:], c[..., 3:]], 2); out = out + c * ((1 - part) * q)[..., None]
    out = out / np.maximum(1 - share, 1e-4)[..., None]; out[..., :3] /= np.maximum(out[..., 3:], 1e-4); to = lambda x: Image.fromarray((np.clip(x, 0, 1) * 255).round().astype(np.uint8))
    return Made(a.size, a.pad, to(share), to(out), a.back, a.mask or b.mask)


def make(o, mask, whole=False, depth=None):
    """The edge `o` around `mask` (L); without a known edge just the shape. depth(pad) -> px to the outline, more than 0 inside, with `pad` px around."""
    if isinstance(o, dict) and o.get("mix"): b, p = o["mix"]; return _mixed(*(make(x, mask, whole, depth) for x in ({k: v for k, v in o.items() if k != "mix"}, b)), p)
    if isinstance(o, dict) and "room" in o: return make({k: v for k, v in o.items() if k != "room"}, mask, whole, depth).with_room(o["room"])
    if not known(o): return Made(mask.size, 0, None, None, mask=mask)
    fn, k, pad = EDGES[o["kind"]], setting(o), margin(o, whole)
    shape = Shape(np.pad(np.asarray(mask), pad), pad, whole, depth and depth(pad))
    if _radius(o): shape = shape.rounded(_radius(o))
    share, sheet = fn(shape, k, int(o.get("seed", 1)))
    share = Image.fromarray((np.clip(share, 0, 1) * 255).round().astype(np.uint8))
    return Made(mask.size, pad, share, sheet, k(fn.back) if fn.back else None, None if fn.back or (whole and not pad) else Image.fromarray(shape.mask))


def grown(o, mask, g, pad):
    """The edge `o` as if a figure cut out once came `g` times nearer: made around the figure at its first size, then enlarged with
    its rim, snips and grain. pad: room on every side of the result, px."""
    import cv2
    if g == 1 and pad == margin(o): return make(o, mask)
    w, h = mask.size; to = (w + 2 * pad, h + 2 * pad)
    small = cv2.warpAffine(np.asarray(mask), np.float32([[g, 0, (g - 1) / 2], [0, g, (g - 1) / 2]]), (int(np.ceil(w / g)), int(np.ceil(h / g))),
                           flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP, borderMode=cv2.BORDER_REPLICATE)
    made = make(o, Image.fromarray(small)); at = (0.5 - pad) / g - 0.5 + made.pad
    def near(x): return cv2.warpAffine(np.asarray(x), np.float32([[1 / g, 0, at], [0, 1 / g, at]]), to, flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP)
    share, sheet = near(made.share), near(made.sheet.convert("RGBa"))
    sheet = np.array(Image.fromarray(sheet, "RGBa").convert("RGBA"))
    if made.back and g > 1:      # paper ends sharply, also when it is near
        crisp = lambda a: (np.clip((a / 255.0 - 0.5) * g + 0.5, 0, 1) * 255).round().astype(np.uint8)
        share, sheet[..., 3] = crisp(share), crisp(sheet[..., 3])
    return Made((w, h), pad, Image.fromarray(share), Image.fromarray(sheet), made.back, made.mask and Image.fromarray(near(made.mask) if _radius(o) else np.pad(np.asarray(mask), pad)))


def cut(img, mask, o):
    """(piece, pad): the picture (RGBA) in the shape of `mask` (L; None = all of it), with the edge `o`."""
    own = img.convert("RGBA").getchannel("A"); m = ImageChops.darker(mask, own) if mask else own
    if own.getextrema()[0] == 255: o = pictured(o); img = backing_of(o, img, m)
    made = make(o, m, m.getextrema()[0] == 255); return made.put(img), made.pad


@lru_cache(48)
def _around(o, size, scale):
    o = json.loads(o); made = make(o, Image.new("L", size, 255), True); made.back = None   # what is empty in a slide stays empty
    return made if scale == 1.0 else made.sized([max(1, round(v * scale)) for v in size])


def around(o, size, scale=1.0):
    """The edge `o` around a slide or a panel of this size, made at its own size and brought to `scale`; None without one."""
    return _around(json.dumps(o, sort_keys=True), tuple(size), scale) if known(o) or isinstance(o, dict) and "room" in o else None


class Edged:
    """A source of moving pictures (graphics.LiveSprite) with an edge around whatever is in each of them."""
    def __init__(self, source, o): self.source, self.o, self.pad = source, o, margin(o); self.size = tuple(v + 2 * self.pad for v in source.size); self.kept = None

    def frame(self, t):
        if getattr(self.source, "still", False):      # a drawing in which nothing moves is cut out once
            if self.kept is None or self.kept[0] != sharp(): self.kept = sharp(), self._frame(0.0)
            return self.kept[1]
        self.kept = None; return self._frame(t)

    def _frame(self, t):
        im = shape = self.source.frame(t)
        if im.size != tuple(self.source.size):      # seen from near: the same edge, only larger
            with sharper(1.0): shape = self.source.frame(t)
        return make(self.o, shape.convert("RGBA").getchannel("A")).put(im)


def listing():
    """For the editor: title, what it is, settings in their order."""
    return [{"name": n, "title": f.title, "doc": (f.__doc__ or "").strip().split("\n")[0], "params": [{"key": key, **p.to_json()} for key, p in f.params.items()]} for n, f in EDGES.items()]


for _m in sorted(m.name for m in pkgutil.iter_modules(__path__)): importlib.import_module(f"{__name__}.{_m}")
