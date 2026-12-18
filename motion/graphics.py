"""Raster primitives: fonts, sprites for glyphs/images/shapes, affine compositing."""
import math, os, glob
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

    def at(self, t, rest=False):
        """Prepare the image for layer-local time t (static sprites have nothing to do)."""


class LiveSprite(Sprite):
    """A sprite whose pixels come from a time-varying source: anything with .size and .frame(t) -> RGBA
    (an animated SVG today; an HTML page or a Lottie file later). The layer's in/idle/out still move the
    whole sprite on top of what the source draws."""
    def __init__(self, source, pivot, pos):
        super().__init__(source.frame(0.0), pivot, pos)
        self.source = source

    def at(self, t, rest=False):
        self.img = self.source.frame(0.0 if rest else max(t, 0.0))

def text_sprite(text, style, pivot_mode):
    font = load_font(style["font"], style["size"])
    sw = style.get("stroke", {}).get("width", 0)
    sh = style.get("shadow")
    pad = sw + 4 + (int(sh.get("blur", 0) * 3 + max(map(abs, sh.get("offset", [0, 0])))) if sh else 0)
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
    img.alpha_composite(_fill(mask, style.get("gradient") or style.get("color", "#FFFFFF")))
    baseline = pad + asc
    px = {"center": (w / 2, pad + (asc + desc) / 2), "bottom": (w / 2, baseline),
          "left": (pad, pad + (asc + desc) / 2), "top": (w / 2, pad)}[pivot_mode]
    return img, px, pad, baseline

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


def scale_matrix(k): return (k, 0.0, 0.0, 0.0, k, 0.0)


_PAD = 2


def _prepared(sprite, img, k, cache=True):
    """img scaled by k (Lanczos), padded with a transparent border, premultiplied (RGBa). Cached per sprite."""
    key = (id(img), k)
    c = sprite.__dict__.get("_prep") if cache else None
    if c and key in c: return c[key], _PAD
    src = img if k == 1.0 else img.resize((max(1, round(img.width * k)), max(1, round(img.height * k))), Image.LANCZOS)
    out = Image.new("RGBA", (src.width + 2 * _PAD, src.height + 2 * _PAD))
    out.paste(src, (_PAD, _PAD))
    out = out.convert("RGBa")
    if cache:
        if c is None or len(c) > 3: c = {}
        c[key] = out
        sprite.__dict__["_prep"] = c
    return out, _PAD


def place(canvas, sprite, st, parent=None, alpha=1.0):
    """Draw a sprite with transform st (x, y, sx, sy, rot, opacity, blur).
    parent: a matrix applied after the sprite's own (its group, the layer's move, the render scale).
    alpha: opacity inherited from the parents."""
    op = max(0.0, min(1.0, st.get("opacity", 1.0) * alpha))
    if op <= 0.003: return
    img = sprite.img
    if st.get("blur", 0) > 0.5:
        b = int(st["blur"]) + 2
        big = Image.new("RGBA", (img.width + 2 * b, img.height + 2 * b)); big.paste(img, (b, b))
        img = big.filter(ImageFilter.GaussianBlur(st["blur"])); pv = (sprite.pivot[0] + b, sprite.pivot[1] + b)
    else:
        pv = sprite.pivot
    if abs(st.get("sx", 1.0)) < 1e-3 or abs(st.get("sy", 1.0)) < 1e-3: return
    m = transform(st, pv, sprite.pos)
    if parent is not None: m = mul(parent, m)
    det = m[0] * m[4] - m[1] * m[3]
    if abs(det) < 1e-8: return
    # smooth edges: premultiplied alpha, a transparent border to blend into, and a proper
    # (Lanczos) downscale first when the sprite is drawn much smaller than its pixels
    k = math.sqrt(abs(det))
    k = 1.0 if k > 0.8 else max(round(k / 0.05) * 0.05, 0.05)
    w0, h0 = img.size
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
    out = img.transform((ow, oh), Image.AFFINE, coeffs, resample=Image.BICUBIC).convert("RGBA")
    if op < 1: out.putalpha(out.getchannel("A").point(lambda v: int(v * op)))
    canvas.alpha_composite(out, (x0, y0))
