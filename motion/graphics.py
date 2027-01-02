"""Raster primitives: fonts, sprites for glyphs/images/shapes, affine compositing."""
import math, os, glob
from contextlib import contextmanager
from functools import lru_cache
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageColor, ImageChops

FONT_DIRS = ["fonts", os.path.expanduser("~/Library/Fonts"), "/Library/Fonts",
             "/System/Library/Fonts", "/usr/share/fonts", "C:/Windows/Fonts"]

@lru_cache(None)
def find_font(name):
    if os.path.isfile(name): return name
    for d in FONT_DIRS:
        for ext in ("ttf", "otf", "ttc"):
            hits = glob.glob(os.path.join(d, "**", f"{name}.{ext}"), recursive=True)
            if hits: return hits[0]
    raise FileNotFoundError(f"Font '{name}' not found (searched {FONT_DIRS}); pass a path to the file")

@lru_cache(None)
def variable_fonts():
    """Named styles of variable fonts, by the name a static file would have:
    Montserrat[wght].ttf -> Montserrat-Thin … Montserrat-Black; Montserrat-Italic[wght].ttf -> Montserrat-BlackItalic …
    Returns {name: (path, style)}."""
    out = {}
    for d in FONT_DIRS:
        if not os.path.isdir(d): continue
        for p in glob.glob(os.path.join(d, "**", "*[[]*[]].*"), recursive=True):
            if not p.lower().endswith((".ttf", ".otf")): continue
            base = os.path.basename(p).split("[")[0]
            fam, italic = (base[:-7], True) if base.endswith("-Italic") else (base, False)
            try: styles = [v.decode() for v in ImageFont.truetype(p, 12).get_variation_names()]
            except Exception: continue
            for st in styles:
                if italic: st_name = st.replace("Italic", "").strip() or "Regular"
                else: st_name = st
                key = f"{fam}-{'' if st_name == 'Regular' and italic else st_name}{'Italic' if italic else ''}".replace(" ", "")
                out.setdefault(key, (p, st))
            if not italic and styles:
                out.setdefault(fam, (p, "Regular" if "Regular" in styles else styles[0]))
    return out


def _candidates(name):
    """'Bowlby One' also finds BowlbyOne-Regular.ttf; 'Montserrat Black' finds the Black style of Montserrat[wght]."""
    n = name.replace(" ", "")
    out = [name, n, n + "-Regular"]
    parts = name.rsplit(" ", 1)
    if len(parts) == 2: out.append(parts[0].replace(" ", "") + "-" + parts[1])
    return out


@lru_cache(None)
def resolve_font(name):
    """(path, variable style or None) for a font name, or None."""
    for c in _candidates(name):
        try: return find_font(c), None
        except FileNotFoundError: pass
        if c in variable_fonts(): return variable_fonts()[c]
    return None


@lru_cache(None)
def load_font(name, size):
    r = resolve_font(name)
    if not r: find_font(name)   # raises the usual "not found" error
    f = ImageFont.truetype(r[0], size)
    if r[1]: f.set_variation_by_name(r[1])
    return f


def font_exists(name): return resolve_font(name) is not None

def rgba(c, a=255):
    if isinstance(c, (list, tuple)): return tuple(c) + ((a,) if len(c) == 3 else ())
    r = ImageColor.getrgb(c)
    return r if len(r) == 4 else r + (a,)

def gradient(size, colors):
    """Vertical linear gradient from a list of colors (top to bottom)."""
    import numpy as np
    w, h = size; cols = np.array([rgba(c) for c in colors], dtype=float)
    f = np.linspace(0, len(cols) - 1, h); i = np.minimum(f.astype(int), len(cols) - 2); t = (f - i)[:, None]
    rows = cols[i] + (cols[i + 1] - cols[i]) * t
    return Image.fromarray(np.repeat(rows[:, None, :], w, axis=1).astype("uint8"), "RGBA")

class Sprite:
    """An image + its pivot point in image coordinates + the pivot's position on the canvas.
    Static sprites (text, raster, shapes) keep one image; a LiveSprite redraws it for every frame."""
    def __init__(self, img, pivot, pos):
        self.img, self.pivot, self.pos = img, pivot, pos
        self.finer = None      # fn(times) -> the same picture with so many times the pixels, for when it is seen from near

    def at(self, t, rest=False):
        """Prepare the image for layer-local time t (static sprites have nothing to do)."""

    def pixels(self):
        """(the picture as it was drawn, its full size)."""
        q = sharp(); return self.finer(q) if q > 1 and self.finer else self.img, self.img.size


class MovingSprite(Sprite):
    """A sprite with a new picture for every frame. In a rough preview (`quick`) the picture is drawn smaller than its `size`;
    `place` takes it as it is, and whoever asks for `img` gets it at full size."""
    def __init__(self, size, pivot, pos):
        self.size, self._img, self._rough = size, None, None
        self.pivot, self.pos, self.finer = pivot, pos, None

    def show(self, im):
        if (detail() < 1 or _zoom > 1 or _sharp > 1) and im.size != self.size: self._img, self._rough = None, im
        else: self.img = im

    @property
    def img(self):
        if self._img is None and self._rough is None: self.draw_first()
        if self._img is None: self._img = self._rough.resize([max(1, round(v)) for v in self.size], Image.BILINEAR) if self._rough else Image.new("RGBA", self.size)   # only its size is asked before the first frame
        return self._img

    @img.setter
    def img(self, v): self._img, self._rough = v, None

    def draw_first(self):
        """Somebody asks for the picture before a frame was drawn."""

    def pixels(self):
        if self._img is None and self._rough is None: self.draw_first()
        return (self._rough, self.size) if self._rough else (self.img, self.img.size)


class LiveSprite(MovingSprite):
    """A sprite whose pixels come from a time-varying source: anything with .size and .frame(t) -> RGBA
    (an animated SVG today; an HTML page or a Lottie file later). The layer's in/out still move the
    whole sprite on top of what the source draws."""
    def __init__(self, source, pivot, pos):
        super().__init__(source.size, pivot, pos)
        self.source = source      # its first picture is drawn when it is asked for: a long project has dozens of clips

    def draw_first(self): self.at(0.0)

    def at(self, t, rest=False):
        self.show(self.source.frame(0.0 if rest else max(t, 0.0)))

def overhang(font, text, stroke=0):
    """How far the ink of a text goes out over its own space (its length, its ascent and descent): px on the widest side. Letters of slanted fonts do."""
    l, t, r, b = font.getbbox(text, stroke_width=stroke); return math.ceil(max(0, -l, r - font.getlength(text), -t, b - sum(font.getmetrics())))

def text_sprite(text, style, pivot_mode):
    """-> (picture, its pivot, room around the letters' own space, base line, (what lies under the letters, only the letters) or None).
    A letter reaches into the space of its neighbors, so the edges and shadows of all have to lie under the letters of all."""
    font = load_font(style["font"], style["size"])
    sw = style.get("stroke", {}).get("width", 0)
    sh = style.get("shadow")
    pad = sw + 4 + (int(sh.get("blur", 0) * 3 + max(map(abs, sh.get("offset", [0, 0])))) if sh else 0)
    pad += overhang(font, text)
    asc, desc = font.getmetrics()
    w = int(font.getlength(text)) + 2 * pad; h = asc + desc + 2 * pad
    img = Image.new("RGBA", (w, h))
    mask = Image.new("L", (w, h)); ImageDraw.Draw(mask).text((pad, pad), text, font=font, fill=255)
    if sw:
        smask = Image.new("L", (w, h))
        ImageDraw.Draw(smask).text((pad, pad), text, font=font, fill=255, stroke_width=sw, stroke_fill=255)
    else:
        smask = mask
    if sh:
        a = smask.point(lambda v: int(v * sh.get("opacity", 0.6)))
        shadow = Image.new("RGBA", (w, h), rgba(sh.get("color", "#000000")))
        shadow.putalpha(a)
        if sh.get("blur"): shadow = shadow.filter(ImageFilter.GaussianBlur(sh["blur"]))
        ox, oy = sh.get("offset", [6, 8])
        shifted = Image.new("RGBA", (w, h)); shifted.paste(shadow, (ox, oy))
        img.alpha_composite(shifted)
    if sw:
        img.alpha_composite(_fill(smask, style["stroke"].get("color", "#000000")))
    baseline = pad + asc
    if style.get("gradient_bands") and style.get("gradient"): face = _banded(mask, style["gradient"], baseline + font.getbbox("H", anchor="ls")[1], baseline)
    else: face = _fill(mask, style.get("gradient") or style.get("color", "#FFFFFF"))
    under = img.copy() if sw or sh else None; img.alpha_composite(face)
    px = {"center": (w / 2, pad + (asc + desc) / 2), "bottom": (w / 2, baseline),
          "left": (pad, pad + (asc + desc) / 2), "top": (w / 2, pad)}[pivot_mode]
    return img, px, pad, baseline, (under, face) if under else None

def _banded(mask, colors, top, foot):
    """The colors as flat bands, one under another over the height of the capitals: they meet from letter to letter."""
    layer = Image.new("RGBA", mask.size, rgba(colors[0])); d = ImageDraw.Draw(layer)
    for i, c in enumerate(colors[1:], 1): d.rectangle((0, round(top + (foot - top) * i / len(colors)), *mask.size), fill=rgba(c))
    layer.putalpha(ImageChops.multiply(layer.getchannel("A"), mask)); return layer

def _fill(mask, color):
    if isinstance(color, list):
        layer = gradient(mask.size, color)
    else:
        layer = Image.new("RGBA", mask.size, rgba(color))
    layer.putalpha(ImageChops.multiply(layer.getchannel("A"), mask)); return layer

IDENTITY = (1.0, 0.0, 0.0, 0.0, 1.0, 0.0)


def mul(m, n):
    """Affine m∘n (apply n first). A matrix (a, b, c, d, e, f) maps (u, v) to (a*u + b*v + c, d*u + e*v + f)."""
    a, b, c, d, e, f = m; A, B, C, D, E, F = n
    return (a * A + b * D, a * B + b * E, a * C + b * F + c, d * A + e * D, d * B + e * E, d * C + e * F + f)


def transform(st, pivot, pos):
    """The matrix of a transform dict: canvas = T(pos + (x, y)) · R(rot) · S(sx, sy) · T(-pivot).
    Used for sprites (pivot in image coordinates) and for groups (pivot = pos, a point on the canvas)."""
    sx, sy = st.get("sx", 1.0), st.get("sy", 1.0)
    a = math.radians(-st.get("rot", 0.0)); ca, sa = math.cos(a), math.sin(a)
    tx, ty = pos[0] + st.get("x", 0.0), pos[1] + st.get("y", 0.0)
    pvx, pvy = pivot
    return (sx * ca, -sy * sa, tx - pvx * sx * ca + pvy * sy * sa,
            sx * sa, sy * ca, ty - pvx * sx * sa - pvy * sy * ca)


def mix(a, b, q):
    """From picture a (q 0) to picture b (q 1), also where one of them is transparent."""
    return Image.blend(a.convert("RGBa"), b.convert("RGBa"), q).convert("RGBA")


def scale_matrix(k): return (k, 0.0, 0.0, 0.0, k, 0.0)


_PAD = 2


def _prepared(sprite, img, k, cache=True):
    """img scaled by k (Lanczos), padded with a transparent border, premultiplied (RGBa). Cached per sprite."""
    key = (id(img), k)
    c = sprite.__dict__.get("_prep") if cache else None
    if c and key in c: return c[key][1], _PAD
    src = img if k == 1.0 else img.resize((max(1, round(img.width * k)), max(1, round(img.height * k))), Image.LANCZOS)
    out = Image.new("RGBA", (src.width + 2 * _PAD, src.height + 2 * _PAD))
    out.paste(src, (_PAD, _PAD))
    out = out.convert("RGBa")
    if cache:
        if c is None or len(c) > 3: c = {}
        c[key] = (img, out)   # the image is kept too: a freed one would give its id to the next video frame
        sprite.__dict__["_prep"] = c
    return out, _PAD


_quick = None


@contextmanager
def quick(part=1.0):
    """For the editor's preview, never for a finished video: inside it slides and clips, however deep, are drawn at this
    part of their size, and sprites are laid down with OpenCV. The same places and colors, less fine detail."""
    global _quick
    was, _quick = _quick, part
    try: yield
    finally: _quick = was


def detail():
    """The part of its size that a slide or a clip is drawn at now."""
    return _quick or 1.0


class GaveWay(Exception):
    """A frame was left half done, because somebody waits for another one."""


_waits = None


@contextmanager
def giving_way(waits):
    """The full frame that the editor draws while nothing moves: once waits() says that something else is asked for, it is left. What is ready of it stays in paper.memo, the next try goes on from there."""
    global _waits
    was = _waits; _waits = waits
    try: yield
    finally: _waits = was


def give_way():
    """Said before something slow that is remembered afterwards."""
    if _waits and _waits(): raise GaveWay


_zoom = 1.0


@contextmanager
def closer(k):
    """While a camera is close to a page (motion/arrange.py): slides, however deep, are drawn so much finer than their size."""
    global _zoom
    was = _zoom; _zoom = was * k
    try: yield
    finally: _zoom = was


def zoom(): return _zoom


_sharp = 1.0


@contextmanager
def sharper(k):
    """Inside a slide that is drawn at k times its size: pictures and clips that have more pixels than they need give them now."""
    global _sharp
    was = _sharp; _sharp = k
    try: yield
    finally: _sharp = was


def sharp():
    """In steps, so that a slow move does not ask for a new size with every frame."""
    return max(1.0, math.ceil(_sharp * 4 - 0.01) / 4)


def _warp(img, size, c):
    """What `img.transform(size, AFFINE, c, BICUBIC)` does for a premultiplied picture, fast."""
    import cv2, numpy as np
    a, b, x, d, e, y = c
    m = np.array([[a, b, x + (a + b - 1) / 2], [d, e, y + (d + e - 1) / 2]])   # PIL counts from the pixels' corners, OpenCV from their centers
    out = cv2.warpAffine(np.asarray(img), m, size, flags=cv2.INTER_CUBIC | cv2.WARP_INVERSE_MAP, borderMode=cv2.BORDER_CONSTANT)
    return Image.frombuffer("RGBa", size, out.tobytes(), "raw", "RGBa", 0, 1)


def own_part(img):
    """Where the picture itself is in a picture with an edge around it (L), or None: all of it is the picture (edges.Made.put says it)."""
    return getattr(img, "picture", None)


def with_part(img, part):
    """img, and which part of it is the picture itself."""
    if part is not None: img.picture = part
    return img


def cut_out(img, box):
    """A part of a picture that still knows what in it is its edge."""
    p = own_part(img); return with_part(img.crop(box), p and p.crop(box))


def part_twin(sprite):
    """The sprite with white in place of its picture and black in place of its edge."""
    img, size = sprite.pixels(); had = getattr(sprite, "_twin", None)
    if had and had[0] is img: return had[1]
    p = own_part(img) or Image.new("L", img.size, 255); twin = MovingSprite(size, sprite.pivot, sprite.pos); twin.show(Image.merge("RGBA", (p, p, p, img.getchannel("A"))))
    if not isinstance(sprite, MovingSprite): sprite._twin = img, twin      # a moving one has another picture in a moment
    return twin


def place(canvas, sprite, st, parent=None, alpha=1.0):
    """Draw a sprite with transform st (x, y, sx, sy, rot, opacity, blur).
    parent: a matrix applied after the sprite's own (its group, the layer's move, the render scale).
    alpha: opacity inherited from the parents."""
    op = max(0.0, min(1.0, st.get("opacity", 1.0) * alpha))
    if op <= 0.003: return
    img, (w0, h0) = sprite.pixels()
    if st.get("blur", 0) > 0.5:
        img = sprite.img; b = math.ceil(st["blur"] * 3) + 2      # a blur is seen three times as far as its number
        big = Image.new("RGBA", (img.width + 2 * b, img.height + 2 * b)); big.paste(img, (b, b))
        img = big.filter(ImageFilter.GaussianBlur(st["blur"])); pv = (sprite.pivot[0] + b, sprite.pivot[1] + b); w0, h0 = img.size
    else:
        pv = sprite.pivot
    if abs(st.get("sx", 1.0)) < 1e-3 or abs(st.get("sy", 1.0)) < 1e-3: return
    m = transform(st, pv, sprite.pos)
    if parent is not None: m = mul(parent, m)
    det = m[0] * m[4] - m[1] * m[3]
    if abs(det) < 1e-8: return
    # smooth edges: premultiplied alpha, a transparent border to blend into, and a proper
    # (Lanczos) downscale first when the sprite is drawn much smaller than its pixels
    k = math.sqrt(abs(det)) * w0 / img.width
    k = 1.0 if k > 0.8 else max(round(k / 0.05) * 0.05, 0.05)
    img, pad = _prepared(sprite, img, k, cache=st.get("blur", 0) <= 0.5)
    kx, ky = (img.width - 2 * pad) / w0, (img.height - 2 * pad) / h0
    m = mul(m, (1 / kx, 0, -pad / kx, 0, 1 / ky, -pad / ky))
    a, b_, c, d, e, f = m
    det = a * e - b_ * d
    corners = [(a * u + b_ * v + c, d * u + e * v + f) for u, v in ((0, 0), (img.width, 0), (0, img.height), (img.width, img.height))]
    x0 = math.floor(min(p[0] for p in corners)); y0 = math.floor(min(p[1] for p in corners))
    x1 = math.ceil(max(p[0] for p in corners)); y1 = math.ceil(max(p[1] for p in corners))
    W, H = canvas.size
    if x1 <= 0 or y1 <= 0 or x0 >= W or y0 >= H: return
    # only compute the part that lands on the canvas (big backgrounds, plates half off screen)
    x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, W), min(y1, H)
    ow, oh = x1 - x0, y1 - y0
    # inverse for Image.transform: src = m^-1(dst), with dst offset by (x0, y0)
    ia, ib, id_, ie = e / det, -b_ / det, -d / det, a / det
    ic, if_ = -(ia * c + ib * f), -(id_ * c + ie * f)
    coeffs = (ia, ib, ia * x0 + ib * y0 + ic, id_, ie, id_ * x0 + ie * y0 + if_)
    big = max(img.size) >= 32767 or max(ow, oh) >= 32767   # more than OpenCV can take
    out = (_warp(img, (ow, oh), coeffs) if _quick and not big else img.transform((ow, oh), Image.AFFINE, coeffs, resample=Image.BICUBIC)).convert("RGBA")
    if op < 1: out.putalpha(out.getchannel("A").point(lambda v: int(v * op)))
    canvas.alpha_composite(out, (x0, y0))


GROUND_SHADOW = {"rest": 0.4, "air": 0.46, "after": "keep", "distance": 1.0, "softness": 1.0, "color": "#120C08"}


def ground_shadow(canvas, sprite, st, options, parent=None, alpha=1.0, scale=1.0, age=1e9):
    """The shadow a piece of paper throws on what lies below it, from its height st["h"] (0 = lying, 1 = where a fall
    starts): high up it is pale, soft and far from the piece, on the table thin and tight.
    options: rest / air = darkness lying / in the air; after: keep | fade (the lying shadow dies out, `age` = seconds
    since the landing); distance and softness are factors. Drawn at a quarter of the size, it is blurred anyway."""
    o = {**GROUND_SHADOW, **options}
    h = max(0.0, st.get("h", 0.0)); near = min(h * 6, 1.0)
    rest = o["rest"]
    if o["after"] == "fade":
        q = min(max((age - 0.15) / 0.45, 0.0), 1.0); rest *= 1 - q * q * (3 - 2 * q)
    dark = rest * (1 - near) + o["air"] * max(0.0, 1 - h) ** 1.3 * near
    dark *= max(0.0, min(1.0, st.get("opacity", 1.0) * alpha))
    img, (iw, ih) = sprite.pixels()
    if dark < 0.01 or abs(st.get("sx", 1.0)) < 1e-3 or abs(st.get("sy", 1.0)) < 1e-3: return
    m = transform(st, sprite.pivot, sprite.pos)
    if parent is not None: m = mul(parent, m)
    det = abs(m[0] * m[4] - m[1] * m[3])
    if det < 1e-8: return
    Q = 4 if scale > 0.6 else 2
    dx, dy = (6 + 190 * h) * o["distance"] * scale, (8 + 230 * h) * o["distance"] * scale
    blur = max((3.5 + 46 * h) * o["softness"] * scale, 0.1)
    m = (m[0], m[1], m[2] + dx, m[3], m[4], m[5] + dy)
    xs = [m[0] * u + m[1] * v + m[2] for u in (0, iw) for v in (0, ih)]
    ys = [m[3] * u + m[4] * v + m[5] for u in (0, iw) for v in (0, ih)]
    room = 3 * blur + Q; W, H = canvas.size
    x0, y0 = max(math.floor((min(xs) - room) / Q), 0), max(math.floor((min(ys) - room) / Q), 0)
    x1, y1 = min(math.ceil((max(xs) + room) / Q), math.ceil(W / Q)), min(math.ceil((max(ys) + room) / Q), math.ceil(H / Q))
    if x1 <= x0 or y1 <= y0: return
    # the piece's outline, small: cached per image
    f = max(min(round(math.sqrt(det) / Q / 0.05) * 0.05, 1.0), 0.05)
    c = sprite.__dict__.get("_shade")
    if not c or c[0] is not img or c[1] != f:
        a = img.getchannel("A").resize((max(1, round(iw * f)), max(1, round(ih * f))), Image.BOX)
        small = Image.new("L", (a.width + 4, a.height + 4)); small.paste(a, (2, 2))
        c = sprite.__dict__["_shade"] = (img, f, small, a.width / iw, a.height / ih)
    _, _, small, kx, ky = c
    a, b, cc, d, e, g = mul((1 / Q, 0, -x0, 0, 1 / Q, -y0), mul(m, (1 / kx, 0, -2 / kx, 0, 1 / ky, -2 / ky)))
    det = a * e - b * d
    ia, ib, id_, ie = e / det, -b / det, -d / det, a / det
    shade = small.transform((x1 - x0, y1 - y0), Image.AFFINE, (ia, ib, -(ia * cc + ib * g), id_, ie, -(id_ * cc + ie * g)), resample=Image.BILINEAR)
    shade = shade.filter(ImageFilter.GaussianBlur(blur / Q)).resize(((x1 - x0) * Q, (y1 - y0) * Q), Image.BILINEAR)
    shade = shade.point(lambda v: int(v * dark + 0.5)).crop((0, 0, min(shade.width, W - x0 * Q), min(shade.height, H - y0 * Q)))
    out = Image.new("RGBA", shade.size, rgba(o["color"])); out.putalpha(shade)
    canvas.alpha_composite(out, (x0 * Q, y0 * Q))
