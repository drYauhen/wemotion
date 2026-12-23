"""Sparks, an effect of the library (motion/effects/sparks.yaml, motion/lights.py): they fly off the outline of a figure, from
under its feet or from a point of it (motion/points.py), slow down in the air, fall and go out. The same moment always gives the same sparks."""
import math
import numpy as np
from PIL import Image
from . import flash
from .graphics import mul, rgba, transform
from .rand import rng

LOOSE = True           # once off, they do not move with the figure
ONCE = True            # where one pose hands over to the next there is one burst, not two
DRAG = 3.6             # 1/s, the air
STREAK = 0.055         # s of its way that a spark is seen as


def span(o): return 0.0, o["life"] + 0.06
def lit(s): return True


def steady(o, t):
    """always: small bursts without a pause."""
    step = 0.1; n = math.floor(t / step)
    return [k * step for k in range(n - math.ceil(o["life"] / step), n + 1)]


def at(o, hits, t):
    live = [(m.time, u, 0.12 * m.weight if "always" in m.kinds else m.weight if "land" in m.kinds else 1.0, "land" in m.kinds) for m, u in hits if 0 <= u < o["life"] + 0.06]
    return {"bursts": live} if live else None


def _outline(sprite):
    """(points, directions outwards) of the figure in pixels of its picture, or None when there is nothing to see."""
    import cv2
    img = sprite.img; kept = sprite.__dict__.setdefault("_rim", {})
    if id(img) in kept: return kept[id(img)][1]
    f = min(1.0, 220 / max(img.size)); a = img.getchannel("A").resize((max(1, round(img.width * f)), max(1, round(img.height * f))), Image.BOX)
    a = cv2.copyMakeBorder(np.asarray(a, np.float32) / 255, 4, 4, 4, 4, cv2.BORDER_CONSTANT)
    lines, _ = cv2.findContours((a > 0.4).astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE); out = None
    if lines:
        p = np.concatenate([c[:, 0, :] for c in lines]); soft = cv2.GaussianBlur(a, (0, 0), 3)
        d = -np.stack([cv2.Sobel(soft, cv2.CV_32F, 1, 0)[p[:, 1], p[:, 0]], cv2.Sobel(soft, cv2.CV_32F, 0, 1)[p[:, 1], p[:, 0]]], 1)
        out = (p - 4 + 0.5) / f, d / np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-6)
    while len(kept) > 11: kept.pop(next(iter(kept)))
    kept[id(img)] = (img, out)      # the image is kept too, so that its id stays its own
    return out


def _colors(o):
    c = o["color"]; cs = c if isinstance(c, (list, tuple)) and not isinstance(c[0], (int, float)) else [c]
    return np.array([rgba(v)[:3] for v in cs], np.float32) / 255


def under(canvas, l): pass
def figure(l): return l.sprite
def over(canvas, l): pass


def top(canvas, l):
    """All sparks of one figure, above every figure of the layer."""
    import cv2
    rim = _outline(l.sprite); o = l.o
    if rim is None or l.alpha <= 0.003 or o["strength"] <= 0: return
    spot = l.spot(o["from"]) if isinstance(o["from"], str) else None; feet = o["from"] == 1
    if spot is False: return
    def where_it_was(time):
        st, parent = l.placed(time) if spot else l.then(time) if l.then else (l.st, l.parent)
        m = transform({k: v for k, v in st.items() if k != "opacity"}, l.sprite.pivot, l.sprite.pos); return m if parent is None else mul(parent, m)
    pts, ways = rim; segs = []; colors = _colors(o); W, H = canvas.size
    for time, age, share, land in l.state["bursts"]:
        m = where_it_was(time)
        r = np.random.default_rng(rng(l.seed, l.n, round(time * 1000), "sparks").getrandbits(63))
        n = max(1, round(o["count"] * share)); u = lambda a, b: r.uniform(a, b, n)
        def low_ways():              # low and to both sides, as off the ground
            a = u(-1.0, 1.0); a = np.sign(a) * (0.35 + 1.1 * np.abs(a)); return np.stack([np.sin(a), -np.cos(a)], 1)
        if spot:
            p = np.tile(np.array(spot, np.float64), (n, 1)); a = u(-math.pi, math.pi)
            v = low_ways() if land else np.stack([np.sin(a), -np.cos(a) - 0.25], 1)
        elif feet:                   # from under the feet
            low = pts[:, 1] > pts[:, 1].max() - 0.05 * max(np.ptp(pts[:, 1]), 1); foot = pts[low]
            p = foot[r.integers(0, len(foot), n)]; v = low_ways()
        else:
            i = r.integers(0, len(pts), n); p, w = pts[i], ways[i]
            w = np.stack([w[:, 0] * m[0] + w[:, 1] * m[1], w[:, 0] * m[3] + w[:, 1] * m[4]], 1)
            w /= np.maximum(np.linalg.norm(w, axis=1, keepdims=True), 1e-6); a = u(-0.7, 0.7)
            v = np.stack([w[:, 0] * np.cos(a) - w[:, 1] * np.sin(a), w[:, 0] * np.sin(a) + w[:, 1] * np.cos(a) - 0.25], 1)
        p = np.stack([p[:, 0] * m[0] + p[:, 1] * m[1] + m[2], p[:, 0] * m[3] + p[:, 1] * m[4] + m[5]], 1)
        v = v * (o["speed"] * l.scale * u(0.12, 1.0) ** 1.6)[:, None]
        life, late, thick, tone, wink = o["life"] * u(0.4, 1.0), u(0.0, 0.05), u(0.5, 1.25), r.integers(0, len(colors), n), u(0, 6.28)
        now = age - late; q = now / life; ok = (now > 0) & (q < 1)
        def where(x):
            x = np.maximum(x, 0.0)[:, None]; return p + v * (1 - np.exp(-DRAG * x)) / DRAG + np.array([0, 0.5 * o["gravity"] * l.scale]) * x * x
        way = [where(now - STREAK * f) for f in (1.0, 0.6, 0.3, 0.12, 0.0)]     # a thin tail that grows into a bright head
        light = np.clip(1 - q, 0, 1) ** 1.1 * (0.8 + 0.2 * np.sin(38 * now + wink)); white = np.clip(1 - 2.2 * q, 0, 1) ** 1.5
        for j in np.nonzero(ok)[0]:
            w = thick[j] * o["size"] * l.scale * (1 - 0.45 * q[j]); c = colors[tone[j]]
            for k, (a, b) in enumerate(zip(way, way[1:])):
                h = (k + 1) / 4; hot = 0.8 * white[j] * h
                segs.append((light[j] * (0.12 + 0.88 * h ** 1.6), a[j], b[j], w * (0.35 + 0.65 * h), c * (1 - hot) + hot * flash.WHITE))
    room = 5 * o["size"] * l.scale + 4
    segs = [s for s in segs if -room < s[2][0] < W + room and -room < s[2][1] < H + room]
    if not segs: return
    ends = np.array([e for s in segs for e in s[1:3]])
    x0, y0 = (max(int(v), 0) for v in ends.min(0) - room); x1, y1 = min(int(ends[:, 0].max() + room) + 1, W), min(int(ends[:, 1].max() + room) + 1, H)
    if x1 <= x0 or y1 <= y0: return
    core = np.zeros((y1 - y0, x1 - x0, 3), np.uint8); at16 = lambda v: (round((v[0] - x0) * 16), round((v[1] - y0) * 16))
    for light, a, b, w, c in sorted(segs, key=lambda s: s[0]):
        k = 255 * light * min(w, 1.0) ** 0.7; cv2.line(core, at16(a), at16(b), tuple(float(x) for x in c * k), max(1, round(w)), cv2.LINE_AA, 4)
    core = core.astype(np.float32) / 255; f = 4; small = cv2.resize(core, (max(1, core.shape[1] // f), max(1, core.shape[0] // f)), interpolation=cv2.INTER_AREA)
    s = max(o["size"] * l.scale / f, 0.3); glow = 1.6 * cv2.GaussianBlur(small, (0, 0), 0.8 * s) + 2.6 * cv2.GaussianBlur(small, (0, 0), 1.7 * s)
    glow = cv2.resize(glow, (core.shape[1], core.shape[0]), interpolation=cv2.INTER_LINEAR)
    k = o["strength"] * l.alpha
    flash.lay(canvas, 1 - np.exp(-(2.6 * core + 0.55 * glow) * k), x0, y0)
