"""Flash, an effect of the library (motion/effects/flash.yaml, motion/lights.py).

The blurred outline of the figure lights up, she comes in brighter than she is and cools down to exactly her picture; when she
goes she melts, and the halo dies after her. The halo is made from the outline of what is drawn, so it needs no settings per
figure. On a dark ground it is light, on a light one it turns into paint by itself: it covers the ground as much as it shines."""
import math
from functools import lru_cache
import numpy as np
from PIL import Image
from .graphics import Sprite, mul, rgba, transform

LEAD, FADE = 0.19, 0.24     # s: the outline lights up before the figure; the figure fades out
ONCE = False                # it shines both when a pose goes and when the next one comes
WHITE = np.array([1.0, 0.93, 0.80], np.float32)


def color(o, n=0):
    c = o["color"]
    if isinstance(c, (list, tuple)) and not isinstance(c[0], (int, float)): c = c[int(n) % len(c)]
    return np.array(rgba(c)[:3], np.float32) / 255


# ---------- time ----------

def _soft(x): x = min(max(x, 0.0), 1.0); return x * x * (3 - 2 * x)
def _dies(u, tau): return math.exp(-u / tau) * (1 - _soft((u - 2.5 * tau) / (2 * tau)))   # exactly 0 after 4.5 tau


def arrive(u, o, k=1.0):
    """(figure, over-brightness, ring, halo) u seconds after the moment she is there; k < 1 = hurried."""
    lead, tau = LEAD * k, max(o["cool"], 0.02) / 4.5
    if u < -lead: return 0.0, 0.0, 0.0, 0.0
    q = _soft((u + lead) / lead)
    if u < 0: return _soft((u + 0.02) / 0.07), 0.0, q ** 1.6 * o["strength"], 0.75 * q * q * o["strength"]
    return _soft((u + 0.02) / 0.07), _dies(u, tau) * o["bright"], 1.15 * _dies(u, 1.3 * tau) * o["strength"], 1.25 * _dies(u, 1.9 * tau) * o["strength"]


def leave(v, o, k=1.0):
    """The same v seconds after she begins to go; the figure's part is multiplied, the light is added."""
    if v <= -0.04: return 1.0, 0.0, 0.0, 0.0
    a = _soft((v + 0.04) / 0.14); x = max(v - 0.1, 0.0) / o["trail"]
    b = math.exp(-4.5 * x) * (1 - _soft((x - 0.62) / 0.38))
    return 1 - _soft(v / (FADE * k)), 0.22 * _soft(v / 0.08) * o["bright"], 0.62 * a * b ** 1.5 * o["strength"], 0.7 * a * b * o["strength"]


def span(o): return LEAD, max(o["trail"] + FADE, 1.9 * o["cool"]) + 0.1
def lit(s): return s["ring"] > 0 or s["halo"] > 0 or s["hot"] > 0
def steady(o, t): return [t - 0.02]    # always: it glows as it does in the moment itself


def at(o, hits, t):
    s = {"hot": 0.0, "ring": 0.0, "halo": 0.0}
    for m, u in hits:
        if m.leaving: a, *light = leave(u, o, m.k)
        else: a, *light = arrive(u, {**o, "cool": o["cool"] * m.k}, m.k)
        if m.cut: s["soft_off" if m.leaving else "soft_on"] = a
        w = m.weight if "always" in m.kinds else 1.0
        for k, v in zip(("hot", "ring", "halo"), light): s[k] += v * w
    return s


# ---------- light ----------

RES = 30.0    # px the halo's width takes in the small picture its light is made in
ROOM = 3.4    # widths of room around the figure


def _light(img, f):
    """(ring, halo) as one small two-channel picture of the figure's outline, at `f` of its size, with `pad` px around it."""
    import cv2
    pad = round(RES * ROOM); a = img.getchannel("A")
    size = (max(1, round(a.width * f)), max(1, round(a.height * f)))
    a = np.asarray(a.resize(size, Image.BOX if f < 1 else Image.BICUBIC), np.float32) / 255
    a = cv2.copyMakeBorder(a, pad, pad, pad, pad, cv2.BORDER_CONSTANT)
    blur = lambda m, s: cv2.GaussianBlur(m, (0, 0), s * RES / 30)
    k = np.ones((3, 3), np.uint8); ring = cv2.dilate(a, k) - cv2.erode(a, k)
    near = 0.75 * blur(ring, 3) + 1.5 * blur(ring, 6.5) + 1.7 * blur(ring, 15)
    q = 4; small = lambda m: cv2.resize(m, (max(1, m.shape[1] // q), max(1, m.shape[0] // q)), interpolation=cv2.INTER_AREA)
    r, s = small(ring), small(a)
    far = 1.5 * blur(r, 30 / q) + 0.55 * blur(s, 30 / q) + 0.5 * blur(s, 46 / q)
    far = np.maximum(cv2.resize(far, (a.shape[1], a.shape[0]), interpolation=cv2.INTER_CUBIC), 0)
    edge = lambda n: np.clip(np.minimum(np.arange(n), np.arange(n)[::-1]) / (0.7 * pad), 0, 1)
    far *= (edge(a.shape[0])[:, None] * edge(a.shape[1])[None, :]).astype(np.float32)   # never a border line
    return np.dstack([near, far]), pad


@lru_cache(1)
def _grain(): return (np.random.default_rng(7).random((256, 256), np.float32) - 0.5)


def lay(canvas, shone, x0, y0):
    """Light (h, w, 3) 0..1 as a picture with transparency: on black it is exactly this light, on paper it is paint."""
    cover = shone.max(2); out = np.empty((*cover.shape, 4), np.uint8)
    out[..., :3] = np.clip(shone / np.maximum(cover, 1e-4)[..., None] * 255 + 0.5, 0, 255)
    noise = np.tile(_grain(), (cover.shape[0] // 256 + 1, cover.shape[1] // 256 + 1))[:cover.shape[0], :cover.shape[1]]
    out[..., 3] = np.clip(cover * 255 + 0.5 + noise * (cover > 0.002), 0, 255)      # no bands in a dark ground
    canvas.alpha_composite(Image.fromarray(out), (x0, y0))


def shine(canvas, sprite, st, parent, alpha, c, width, scale=1.0, over=False):
    """Lays the figure's halo on the canvas: under the figure, or (`over`) the bloom of an over-bright figure on top of it."""
    import cv2
    ring, halo = max(st.get("ring", 0.0), 0.0) * alpha, max(st.get("halo", 0.0), 0.0) * alpha
    if over:
        hot = 0.38 * min(st.get("hot", 0.0), 1.6) * alpha * st.get("opacity", 1.0); ring, halo = 0.8 * hot, 0.5 * hot
    if ring < 0.004 and halo < 0.004: return
    img = sprite.img; m = transform(st, sprite.pivot, sprite.pos)
    if parent is not None: m = mul(parent, m)
    det = abs(m[0] * m[4] - m[1] * m[3])
    if det < 1e-8: return
    z = math.exp(round(math.log(math.sqrt(det)) / 0.05) * 0.05)      # a figure that grows a little keeps its small picture
    f = min(z * RES / max(width * scale, 1.0), 4.0)
    if max(img.size) * f < 2: return
    kept = sprite.__dict__.setdefault("_glow", {}); key = (id(img), round(f, 5))
    if key not in kept:
        while len(kept) > 11: kept.pop(next(iter(kept)))
        kept[key] = (img, *_light(img, f))     # the image is kept too, so that its id stays its own
    _, light, pad = kept[key]
    sx, sy = (light.shape[1] - 2 * pad) / img.width, (light.shape[0] - 2 * pad) / img.height
    a, b, cc, d, e, g = mul(m, (1 / sx, 0, -pad / sx, 0, 1 / sy, -pad / sy)); W, H = canvas.size
    pts = [(a * u + b * v + cc, d * u + e * v + g) for u in (0, light.shape[1]) for v in (0, light.shape[0])]
    x0, y0 = max(math.floor(min(p[0] for p in pts)), 0), max(math.floor(min(p[1] for p in pts)), 0)
    x1, y1 = min(math.ceil(max(p[0] for p in pts)), W), min(math.ceil(max(p[1] for p in pts)), H)
    if x1 <= x0 or y1 <= y0: return
    # pixel centers: +0.5 on both sides
    M = np.array([[a, b, cc - x0 + 0.5 * (a + b) - 0.5], [d, e, g - y0 + 0.5 * (d + e) - 0.5]], np.float64)
    near, far = cv2.split(cv2.warpAffine(light, M, (x1 - x0, y1 - y0), flags=cv2.INTER_LINEAR))
    near, far = near * (1.12 * ring), far * (0.9 * halo)
    edge = c * 0.82 + 0.18 * WHITE
    shone = np.dstack([1 - np.exp(-1.35 * (near * edge[i] + far * c[i])) for i in range(3)])
    lay(canvas, shone, x0, y0)


def heated(sprite, hot, c):
    """The figure brighter than its picture; at 0 it is the picture itself."""
    if hot < 0.004: return sprite
    p = np.asarray(sprite.img, np.float32) / 255; tint = c * 0.35 + 0.65 * WHITE
    rgb = 1 - (1 - p[..., :3]) * np.exp(-hot * (0.55 + 2.6 * p[..., :3]) * tint)
    img = Image.fromarray((np.dstack([rgb, p[..., 3]]) * 255 + 0.5).astype(np.uint8))
    return Sprite(img, sprite.pivot, sprite.pos)


# ---------- the parts it is drawn in ----------

def under(canvas, l): shine(canvas, l.sprite, {**l.st, **_light_of(l)}, l.parent, l.alpha, color(l.o, l.n), l.o["width"], l.scale)
def figure(l): return heated(l.sprite, l.state["hot"], color(l.o, l.n))


def over(canvas, l):
    if l.state["hot"]: shine(canvas, l.sprite, {**l.st, **_light_of(l)}, l.parent, l.alpha, color(l.o, l.n), l.o["width"], l.scale, over=True)


def _light_of(l): return {k: l.state[k] for k in ("hot", "ring", "halo")}
