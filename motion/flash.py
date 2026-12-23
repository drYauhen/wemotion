"""Flash: a way to appear, to disappear and to change the pose, for any layer.

The blurred outline of the figure lights up, she comes in brighter than she is, cools down to exactly her picture, fades,
and the halo dies after her.

    - type: image
      in: {preset: flash}            # she is there at the layer's start (+ delay); the outline lights up a little before
      out: {preset: flash, at: 4}
      pose_change: flash             # and with every new pose (poses of a picture or of a video)
      flash:                         # one light for all three, all of it optional
        color: "#FFA83D"             # or a list: every pose, letter or turn takes the next one
        width: 60                    # px, how wide the halo is
        strength: 1                  # how bright the halo is, 0 = none
        bright: 1                    # how much brighter than her picture she comes in, 0 = not at all
        cool: 0.45                   # s until she looks as in the picture
        trail: 1.4                   # s the halo lives after she is gone

The halo is made from the outline of what is drawn, so it needs no settings per figure. On a dark ground it is light, on a
light one it turns into paint by itself: it covers the ground as much as it shines."""
import math
from functools import lru_cache
import numpy as np
from PIL import Image
from . import presets
from .graphics import Sprite, mul, rgba, transform
from .presets import P, SCHEMA

SCHEMA["flash"] = {
    "color": P("#FFA83D", doc="color of the halo; a list is taken in turn"),
    "width": P(60, 8, 240, "how wide the halo is", "px"),
    "strength": P(1.0, 0, 3, "how bright the halo is"),
    "bright": P(1.0, 0, 3, "how much brighter than the picture the figure comes in"),
    "cool": P(0.45, 0.05, 3, "until the figure looks as in the picture", "s"),
    "trail": P(1.4, 0.1, 8, "how long the halo lives after the figure", "s")}
LOOKS = {"Golden": {}, "Soft": {"strength": 0.5, "bright": 0.55, "trail": 1.0},
         "Strong": {"color": "#FFBD5C", "strength": 1.6, "bright": 1.7, "trail": 1.8},
         "In Color": {"color": ["#FF2E80", "#1FBFFF", "#8C40FF"], "strength": 1.15}}
LEAD, FADE = 0.19, 0.24     # s: the outline lights up before the figure; the figure fades out
EARLY = 0.17                # s: a pose begins to fade before the next one is there
WHITE = np.array([1.0, 0.93, 0.80], np.float32)


def options(*given):
    """The settings with their defaults; a later dict wins."""
    o = {k: p.default for k, p in SCHEMA["flash"].items()}
    for g in given:
        for k, v in (g if isinstance(g, dict) else {}).items():
            if k not in o or v is None: continue
            p = SCHEMA["flash"][k]
            if k == "color": o[k] = v or p.default
            elif isinstance(v, (int, float)): o[k] = min(max(float(v), p.min), p.max)
    return o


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


def hurried(gap): return min(1.0, max(gap / 0.65, 0.3))


def life(on, off, t, o, k=1.0):
    """The state of a figure that is there from `on` to `off` (None = from ever / for ever), or None when nothing is seen."""
    if on is not None and t < on - LEAD * k or off is not None and t > off + o["trail"] + 0.1: return None
    a = arrive(t - on, {**o, "cool": o["cool"] * k}, k) if on is not None else (1.0, 0.0, 0.0, 0.0)
    b = leave(t - off, o, k) if off is not None else (1.0, 0.0, 0.0, 0.0)
    return {"opacity": a[0] * b[0], "hot": a[1] + b[1], "ring": a[2] + b[2], "halo": a[3] + b[3]}


def _state(v): return {"opacity": v[0], "hot": v[1], "ring": v[2], "halo": v[3]}


def in_time(o): return LEAD, LEAD + max(o["cool"] * 1.9, 0.1)
def out_time(o): return 0.0, o["trail"] + 0.1


@presets.enter("flash", easing="linear", duration=1.05, out_easing="linear")
def _flash(p, k, ctx=None):
    """The blurred outline flares up, then the figure comes in over-bright and cools down; as an exit the halo dies after it."""
    o = options(k)
    if p >= 1: return {}
    lead, d = in_time(o)
    return _state(arrive(p * d - lead, o))


def leaving(q, o):
    """The exit, q = 0..1 of its time."""
    return _state(leave(q * out_time(o)[1], o)) if q < 1 else {"opacity": 0.0}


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
    # light as a picture with transparency: on black it is exactly this light, on paper it is paint
    cover = shone.max(2); out = np.empty((*cover.shape, 4), np.uint8)
    out[..., :3] = np.clip(shone / np.maximum(cover, 1e-4)[..., None] * 255 + 0.5, 0, 255)
    noise = np.tile(_grain(), (cover.shape[0] // 256 + 1, cover.shape[1] // 256 + 1))[:cover.shape[0], :cover.shape[1]]
    out[..., 3] = np.clip(cover * 255 + 0.5 + noise * (cover > 0.002), 0, 255)      # no bands in a dark ground
    canvas.alpha_composite(Image.fromarray(out), (x0, y0))


def heated(sprite, hot, c):
    """The figure brighter than its picture; at 0 it is the picture itself."""
    if hot < 0.004: return sprite
    p = np.asarray(sprite.img, np.float32) / 255; tint = c * 0.35 + 0.65 * WHITE
    rgb = 1 - (1 - p[..., :3]) * np.exp(-hot * (0.55 + 2.6 * p[..., :3]) * tint)
    img = Image.fromarray((np.dstack([rgb, p[..., 3]]) * 255 + 0.5).astype(np.uint8))
    return Sprite(img, sprite.pivot, sprite.pos)


# ---------- poses that change with a flash ----------

def of_poses(layer, t, o):
    """[(number, picture, state)] of the poses seen at t: the one that stands there, the halos of those before it, and the
    outline of the next one."""
    clock = layer.pose_time; i, on = clock.at(t); nxt = clock.after(on); out = []
    n = len(layer.pose_list()) or None
    held = layer.pose_end == "hold" and n
    if held and i >= n - 1:     # the last pose stays
        while i > n - 1: i, on = clock.at(on - 1e-3)
        nxt = None
    def add(i, on, off, gap):
        k = hurried(gap); quiet = i == 0 and layer.anim_in is not None    # it comes in its own way
        if held and i == n - 1: off = None
        st = life(None if quiet else on, None if off is None else off - EARLY * k, t, o, k)
        pic = layer.pose_picture(i, on) if st else None
        if pic is not None: out.append((i, pic, st))
    add(i, on, nxt, (nxt or on + 1) - on)
    if nxt is not None and t > nxt - LEAD: add(i + 1, nxt, clock.after(nxt), clock.after(nxt) - nxt)
    while i > 0 and len(out) < 12:
        j, before = clock.at(on - 1e-3)
        if j >= i or t - on > o["trail"] + 0.2: break
        add(j, before, on, on - before); i, on = j, before
    return sorted(out, key=lambda v: v[0])
