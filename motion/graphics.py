"""Растровые примитивы: шрифты, спрайты букв/картинок/фигур, аффинная композиция."""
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
    raise FileNotFoundError(f"Шрифт '{name}' не найден (ищу в {FONT_DIRS}); укажите путь к файлу")

@lru_cache(None)
def load_font(name, size): return ImageFont.truetype(find_font(name), size)

def rgba(c, a=255):
    if isinstance(c, (list, tuple)): return tuple(c) + ((a,) if len(c) == 3 else ())
    r = ImageColor.getrgb(c)
    return r if len(r) == 4 else r + (a,)

def gradient(size, colors):
    """Вертикальный линейный градиент из списка цветов (сверху вниз)."""
    import numpy as np
    w, h = size; cols = np.array([rgba(c) for c in colors], dtype=float)
    f = np.linspace(0, len(cols) - 1, h); i = np.minimum(f.astype(int), len(cols) - 2); t = (f - i)[:, None]
    rows = cols[i] + (cols[i + 1] - cols[i]) * t
    return Image.fromarray(np.repeat(rows[:, None, :], w, axis=1).astype("uint8"), "RGBA")

class Sprite:
    """Картинка + точка привязки (pivot) в её координатах + позиция pivot'а на холсте."""
    def __init__(self, img, pivot, pos):
        self.img, self.pivot, self.pos = img, pivot, pos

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

def place(canvas, sprite, st):
    """Нарисовать спрайт с трансформацией st (x, y, sx, sy, rot, opacity, blur)."""
    op = max(0.0, min(1.0, st.get("opacity", 1.0)))
    if op <= 0.003: return
    img = sprite.img
    if st.get("blur", 0) > 0.5:
        b = int(st["blur"]) + 2
        big = Image.new("RGBA", (img.width + 2 * b, img.height + 2 * b)); big.paste(img, (b, b))
        img = big.filter(ImageFilter.GaussianBlur(st["blur"])); pvx, pvy = sprite.pivot[0] + b, sprite.pivot[1] + b
    else:
        pvx, pvy = sprite.pivot
    sx, sy = st.get("sx", 1.0), st.get("sy", 1.0)
    if abs(sx) < 1e-3 or abs(sy) < 1e-3: return
    a = math.radians(-st.get("rot", 0.0)); ca, sa = math.cos(a), math.sin(a)
    tx, ty = sprite.pos[0] + st.get("x", 0.0), sprite.pos[1] + st.get("y", 0.0)
    # прямое преобразование: canvas = T(tx,ty) * R * S * T(-pivot) * src
    def fwd(u, v):
        u, v = (u - pvx) * sx, (v - pvy) * sy
        return tx + u * ca - v * sa, ty + u * sa + v * ca
    corners = [fwd(0, 0), fwd(img.width, 0), fwd(0, img.height), fwd(img.width, img.height)]
    x0 = math.floor(min(c[0] for c in corners)); y0 = math.floor(min(c[1] for c in corners))
    x1 = math.ceil(max(c[0] for c in corners)); y1 = math.ceil(max(c[1] for c in corners))
    W, H = canvas.size
    if x1 <= 0 or y1 <= 0 or x0 >= W or y0 >= H: return
    ow, oh = x1 - x0, y1 - y0
    # обратное преобразование для Image.transform: src = f(dst)
    ia, ib = ca / sx, sa / sx      # строка для u
    ic, id_ = -sa / sy, ca / sy    # строка для v
    ox, oy = x0 - tx, y0 - ty
    coeffs = (ia, ib, ia * ox + ib * oy + pvx, ic, id_, ic * ox + id_ * oy + pvy)
    out = img.transform((ow, oh), Image.AFFINE, coeffs, resample=Image.BICUBIC)
    if op < 1: out.putalpha(out.getchannel("A").point(lambda v: int(v * op)))
    # обрезка по холсту
    cx0, cy0 = max(0, -x0), max(0, -y0)
    out = out.crop((cx0, cy0, min(ow, W - x0), min(oh, H - y0)))
    canvas.alpha_composite(out, (x0 + cx0, y0 + cy0))
