"""Paper: figures and scraps cut out of a picture, and pictures that fall into pieces.

    - type: image            # or video
      src: assets/band.jpg
      cutout:
        mask: auto           # auto = the main figure (macOS finds it) | points = your outline | full = the whole picture
        points: [[0.2, 0.1], [0.8, 0.1], [0.5, 0.9]]   # mask: points; fractions of the picture's width / height
        edge: scissors       # scissors = straight snips | torn = ripped by hand | mixed = part of it torn | clean = no paper
        rim: 12              # white paper left around the picture, px
        snip: 9              # scissors: length of the straight snips, more = rougher
        rough: 1             # torn: how ragged
        torn_side: bottom    # mixed: which side is torn (top | bottom | left | right)
        torn_part: 0.5       # mixed: how much of the piece, 0..1
        paper: "#F7F1E2"
        seed: 1
      pieces:                # image layers: the picture is torn into pieces, each animated by the layer's in / out
        count: 26
        style: torn          # torn | mosaic (straight cuts)
        rim: 7
        loose: 0             # how badly the pieces fit, 0 = exactly
        seams: false         # false: one whole picture while nothing moves; true: the tears stay visible
        border: 0            # white paper around the picture first, px: a photo print
        seed: 1

The recipe is kept, never a finished PNG, so an edge can be changed at any time. All sizes are scene pixels, and the
same settings always give the same paper."""
import math
from collections import OrderedDict
import numpy as np
from PIL import Image
from .graphics import rgba

EDGES = ("scissors", "torn", "mixed", "clean")
DEFAULTS = {"mask": "auto", "edge": "scissors", "rim": 12, "snip": 9, "rough": 1.0, "torn_side": "bottom",
            "torn_part": 0.5, "paper": "#F7F1E2", "seed": 1}
PIECES = {"count": 26, "style": "torn", "rim": 7, "loose": 0.0, "seams": False, "border": 0, "paper": "#F7F1E2", "seed": 1}


def noise(shape, cell, seed):
    """Smooth noise with bumps of about `cell` px, mean 0, spread 1."""
    import cv2
    r = np.random.default_rng(int(seed)); h, w = shape; cell = max(cell, 1.0)
    g = r.normal(0, 1, (int(h / cell) + 4, int(w / cell) + 4)).astype(np.float32)
    n = cv2.resize(g, (int(g.shape[1] * cell) + 1, int(g.shape[0] * cell) + 1), interpolation=cv2.INTER_CUBIC)[:h, :w]
    return n / (n.std() + 1e-6)


def sdf(m):
    """Distance to the outline, px: positive inside."""
    import cv2
    b = (m > 127).astype(np.uint8)
    return cv2.distanceTransform(b, cv2.DIST_L2, 5) - cv2.distanceTransform(1 - b, cv2.DIST_L2, 5)


def _snips(m, eps):
    """The same shape cut with straight snips. Crumbs are dropped."""
    import cv2
    cs, _ = cv2.findContours((m > 127).astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    out = np.zeros_like(m)
    big = max((cv2.contourArea(c) for c in cs), default=0)
    for c in cs:
        if cv2.contourArea(c) >= big * 0.02: cv2.fillPoly(out, [cv2.approxPolyDP(c, max(eps, 0.5), True)], 255)
    return out


def polygon(size, points):
    """A mask from [[x, y], ...] in fractions."""
    import cv2
    w, h = size; m = np.zeros((h, w), np.uint8)
    if len(points) >= 3:
        cv2.fillPoly(m, [np.array([[p[0] * w, p[1] * h] for p in points]).round().astype(np.int32)], 255)
    return Image.fromarray(m)


def _torn_share(m, side, part):
    """1 where the edge is torn, 0 where it is cut, with a short change-over."""
    ys, xs = np.nonzero(m > 127); h, w = m.shape
    axis = np.linspace(0, h - 1, h)[:, None] if side in ("top", "bottom") else np.linspace(0, w - 1, w)[None, :]
    v = ys if side in ("top", "bottom") else xs
    a, b = (float(v.min()), float(v.max())) if len(v) else (0.0, 1.0)
    q = (axis - a) / max(b - a, 1.0)
    if side in ("bottom", "right"): q = 1 - q
    return (np.clip((part - q) / 0.05 + 0.5, 0, 1) * np.ones((h, w))).astype(np.float32)


def spread(img, pad):
    """The picture with `pad` px more on every side, its last pixels continued."""
    import cv2
    return Image.fromarray(cv2.copyMakeBorder(np.asarray(img), pad, pad, pad, pad, cv2.BORDER_REPLICATE)) if pad else img


def margin(o): return 0 if o["edge"] == "clean" else int(math.ceil(o["rim"] * 3 + 24 * max(o["rough"], 0) + 8))


def cut(img, mask, options=None):
    """(piece, pad): img (RGBA) cut along mask (L, same size), with its paper edge. The piece is `pad` px larger on
    every side than the picture."""
    import cv2
    o = {**DEFAULTS, **(options or {})}
    edge = o["edge"] if o["edge"] in EDGES else "scissors"
    src = img.convert("RGBA"); own = np.asarray(src.getchannel("A"))
    m = np.minimum(np.asarray(mask.convert("L")), own)
    if edge == "clean":
        out = src.copy(); out.putalpha(Image.fromarray(m)); return out, 0
    pad, rim, rough, seed = margin({**o, "edge": edge}), max(float(o["rim"]), 0.0), max(float(o["rough"]), 0.0), int(o["seed"])
    if own.min() < 255:   # what is transparent is paper inside the cut, not the color hidden there
        flat = Image.new("RGBA", src.size, rgba(o["paper"])); flat.alpha_composite(src); src = flat
    rgb = cv2.copyMakeBorder(np.asarray(src.convert("RGB")), pad, pad, pad, pad, cv2.BORDER_REPLICATE).astype(np.float32)
    m = cv2.copyMakeBorder(m, pad, pad, pad, pad, cv2.BORDER_CONSTANT)
    sh = m.shape; fine = noise(sh, 2.2, seed + 9)
    paper_s = photo_s = None
    if edge != "torn":   # the photo's outline and the paper's are cut separately, so the rim varies like by hand
        inner = _snips(m, o["snip"]); ins = sdf(inner)
        paper_s = sdf(_snips(((ins > -rim) * 255).astype(np.uint8), o["snip"] * 0.55))
        photo_s = np.minimum(paper_s - rim * 0.95, ins + rim * 0.15) if rim else paper_s
    if edge != "scissors":
        base = sdf((cv2.GaussianBlur(_snips(m, 1), (0, 0), 3 * rough + 1) > 127).astype(np.uint8) * 255) + rim * 0.5
        tp = base + (noise(sh, 90 * rough + 10, seed) * 9 + noise(sh, 34, seed + 1) * 2.4) * rough + noise(sh, 9, seed + 7) * 0.9 + fine * 0.7
        # the strip of bare fibre: from almost nothing to very wide
        width = np.clip(rim * (1.15 + 0.95 * noise(sh, 70, seed + 2) + 0.35 * noise(sh, 14, seed + 3)), min(1.5, rim), rim * 3.4)
        th = tp - width + fine * 0.8 + noise(sh, 12, seed + 4) * 1.3
        if edge == "torn": paper_s, photo_s = tp, th
        else:
            k = _torn_share(m, o["torn_side"], float(o["torn_part"]))
            paper_s, photo_s = paper_s * (1 - k) + tp * k, photo_s * (1 - k) + th * k
    return _print(rgb, paper_s, photo_s, o["paper"], fine, noise(sh, 9, seed + 5)), pad


def _print(rgb, paper_s, photo_s, color, fine, mid):
    """Ink where photo_s > 0, bare paper up to paper_s > 0."""
    a_paper, a_photo = np.clip(paper_s + 0.5, 0, 1), np.clip(photo_s + 0.5, 0, 1)[..., None]
    tone = (1 + 0.016 * fine + 0.022 * mid) * (1 - 0.10 * np.exp(-np.clip(paper_s, 0, 99) / 2.5))
    out = rgb * a_photo + np.array(rgba(color)[:3], np.float32) * tone[..., None] * (1 - a_photo)
    return Image.fromarray(np.dstack([np.clip(out, 0, 255), a_paper * 255]).astype(np.uint8), "RGBA")


# ---------- a picture in pieces ----------

def _regions(shape, n, seed, torn):
    """Which piece every pixel belongs to: the largest piece is split again and again, the way hands tear a photo."""
    h, w = shape; r = np.random.default_rng(int(seed)); yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    if torn:
        xx = xx + noise(shape, 150, seed) * 13 + noise(shape, 36, seed + 1) * 3.5
        yy = yy + noise(shape, 150, seed + 2) * 13 + noise(shape, 36, seed + 3) * 3.5
    lab = np.zeros(shape, np.int32); k = 1
    while k < n:
        big = int(np.argmax(np.bincount(lab.ravel(), minlength=k)))
        ys, xs = np.nonzero(lab == big)
        if len(xs) < 400: break
        y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
        a = (0 if x1 - x0 > y1 - y0 else math.pi / 2) + r.uniform(-0.38, 0.38)
        o = r.uniform(-0.08, 0.08) * max(x1 - x0, y1 - y0)
        box = lab[y0:y1, x0:x1]
        far = (xx[y0:y1, x0:x1] - xs.mean()) * math.cos(a) + (yy[y0:y1, x0:x1] - ys.mean()) * math.sin(a) > o
        box[(box == big) & far] = k; k += 1
    return lab, k


def tear(img, options=None):
    """[(piece RGBA, (left, top), (cx, cy))]: the picture torn or cut into pieces; positions in picture pixels."""
    import cv2
    o = {**PIECES, **(options or {})}
    torn, rim, seed = o["style"] != "mosaic", max(float(o["rim"]), 0.0), int(o["seed"])
    rgba_ = np.asarray(img.convert("RGBA")).astype(np.float32); h, w = rgba_.shape[:2]
    lab, n = _regions((h, w), max(1, min(int(o["count"]), 200)), seed, torn)
    P0, out = 30, []
    for i in range(n):
        ys, xs = np.nonzero(lab == i)
        if not len(xs): continue
        y0, y1, x0, x1 = max(ys.min() - P0, 0), min(ys.max() + P0, h), max(xs.min() - P0, 0), min(xs.max() + P0, w)
        m = ((lab[y0:y1, x0:x1] == i) * 255).astype(np.uint8)
        s = sdf(cv2.copyMakeBorder(m, 40, 40, 40, 40, cv2.BORDER_REPLICATE))[40:-40, 40:-40]   # the picture's own border is no tear
        if s.max() <= 0: continue
        sh, sd = s.shape, seed * 50 + i * 7
        if torn:
            width = np.clip(rim * (0.75 + 0.9 * noise(sh, 60, sd) + 0.3 * noise(sh, 13, sd + 1)), min(0.8, rim), rim * 3)
            paper_s = s + 2 + noise(sh, 10, sd + 2) * 0.9
            photo_s = paper_s - width + noise(sh, 9, sd + 3) * 0.9
        else: paper_s = s + 1; photo_s = paper_s - rim
        part = rgba_[y0:y1, x0:x1]
        p = _print(part[..., :3], paper_s, photo_s, o["paper"], noise(sh, 3, sd + 4), noise(sh, 9, sd + 5))
        p.putalpha(Image.fromarray(np.minimum(np.asarray(p.getchannel("A")), part[..., 3].astype(np.uint8))))
        out.append((p, (int(x0), int(y0)), (float(xs.mean()), float(ys.mean()))))
    return out


# ---------- results are kept while the editor changes other things ----------

_memo = OrderedDict()


def forget(key): _memo.pop(key, None)


def _weight(v):
    """Bytes of the pictures in a remembered result."""
    if isinstance(v, Image.Image): return v.width * v.height * len(v.getbands())
    return sum(map(_weight, v)) if isinstance(v, (tuple, list)) else 0


def memo(key, make, room=400_000_000):
    """The result of make(), remembered. A collage has dozens of pieces, so the limit is their size, not their number."""
    if key in _memo: _memo.move_to_end(key); return _memo[key]
    v = _memo[key] = make()
    total = sum(map(_weight, _memo.values()))
    while total > room and len(_memo) > 1: total -= _weight(_memo.popitem(last=False)[1])
    return v
