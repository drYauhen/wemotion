"""Paper: what torn and cut edges are made with (motion/edges), and pictures that fall into pieces.

    - type: image
      src: assets/band.jpg
      pieces:                # the picture is torn into pieces, each animated by the layer's in / out
        count: 26
        style: torn          # torn | mosaic (straight cuts)
        rim: 7               # white paper along the tears, px
        edge: {kind: flowers}   # instead of that rim: any edge of the library around every piece
        loose: 0             # how badly the pieces fit, 0 = exactly
        seams: false         # false: one whole picture while nothing moves; true: the tears stay visible
        border: 0            # white paper around the picture first, px: a photo print
        seed: 1

The recipe is kept, never a finished PNG. All sizes are scene pixels, and the same settings always give the same paper."""
import math
from collections import OrderedDict
import numpy as np
from PIL import Image, ImageChops
from .graphics import rgba

COLOR = "#F7F1E2"
PIECES = {"count": 26, "style": "torn", "rim": 7, "loose": 0.0, "seams": False, "border": 0, "edge": None, "paper": COLOR, "seed": 1}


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


def snips(m, eps):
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


def spread(img, pad):
    """The picture with `pad` px more on every side, its last pixels continued."""
    import cv2
    return Image.fromarray(cv2.copyMakeBorder(np.asarray(img), pad, pad, pad, pad, cv2.BORDER_REPLICATE)) if pad else img


def scissors(m, rim, snip):
    """(paper, photo): distances to their outlines, cut with straight snips. The two are cut separately, so the rim varies like by hand."""
    ins = sdf(snips(m, snip)); sheet = sdf(snips(((ins > -rim) * 255).astype(np.uint8), snip * 0.55))
    return sheet, np.minimum(sheet - rim * 0.95, ins + rim * 0.15) if rim else sheet


def torn(m, rim, rough, seed, size=1.0):
    """The same, ripped by hand: a ragged outline with a strip of bare fibre, from almost nothing to very wide.
    size: of the whole tear, the rim stays as wide as it is."""
    import cv2
    N = lambda cell, i: noise(m.shape, cell * size, seed + i); fine = N(2.2, 9)
    base = sdf((cv2.GaussianBlur(snips(m, 1), (0, 0), (3 * rough + 1) * size) > 127).astype(np.uint8) * 255) + rim * 0.5
    sheet = base + ((N(90 * rough + 10, 0) * 9 + N(34, 1) * 2.4) * rough + N(9, 7) * 0.9 + fine * 0.7) * size
    width = np.clip(rim * (1.15 + 0.95 * N(70, 2) + 0.35 * N(14, 3)), min(1.5, rim), rim * 3.4)
    return sheet, sheet - width + (fine * 0.8 + N(12, 4) * 1.3) * size


def finish(sheet, photo, color, seed):
    """(share, sheet) of an edge: the picture where photo > 0, bare paper up to sheet > 0."""
    return np.clip(np.minimum(photo, sheet) + 0.5, 0, 1), _bare(sheet, color, noise(sheet.shape, 2.2, seed + 9), noise(sheet.shape, 9, seed + 5))


def bare(cover, color, fine, mid):
    """Bare paper wherever `cover` (0..1) is."""
    out = np.array(rgba(color)[:3], np.float32) * (1 + 0.016 * fine + 0.022 * mid)[..., None]
    return Image.fromarray(np.dstack([np.clip(out, 0, 255), cover * 255]).round().astype(np.uint8), "RGBA")


def _bare(paper_s, color, fine, mid):
    """A sheet of paper up to paper_s > 0, a little darker at its edge."""
    tone = (1 + 0.016 * fine + 0.022 * mid) * (1 - 0.10 * np.exp(-np.clip(paper_s, 0, 99) / 2.5))
    out = np.array(rgba(color)[:3], np.float32) * tone[..., None]
    return Image.fromarray(np.dstack([np.clip(out, 0, 255), np.clip(paper_s + 0.5, 0, 1) * 255]).astype(np.uint8), "RGBA")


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
    from . import edges
    o = {**PIECES, **(options or {})}
    torn, rim, seed = o["style"] != "mosaic", max(float(o["rim"]), 0.0), int(o["seed"])
    img = img.convert("RGBA"); w, h = img.size
    lab, n = _regions((h, w), max(1, min(int(o["count"]), 200)), seed, torn)
    P0, out = 30, []
    for i in range(n):
        ys, xs = np.nonzero(lab == i)
        if not len(xs): continue
        lib = edges.known(o["edge"]); room = 1 if lib else P0
        y0, y1, x0, x1 = (int(v) for v in (max(ys.min() - room, 0), min(ys.max() + room, h), max(xs.min() - room, 0), min(xs.max() + room, w)))
        m, part, mid = ((lab[y0:y1, x0:x1] == i) * 255).astype(np.uint8), img.crop((x0, y0, x1, y1)), (float(xs.mean()), float(ys.mean()))
        if lib:
            p, pad = edges.cut(part, Image.fromarray(m), {**o["edge"], "seed": int(o["edge"].get("seed", 1)) + i})
            out.append((p, (x0 - pad, y0 - pad), mid)); continue
        s = sdf(cv2.copyMakeBorder(m, 40, 40, 40, 40, cv2.BORDER_REPLICATE))[40:-40, 40:-40]   # the picture's own border is no tear
        if s.max() <= 0: continue
        sh, sd = s.shape, seed * 50 + i * 7
        if torn:
            width = np.clip(rim * (0.75 + 0.9 * noise(sh, 60, sd) + 0.3 * noise(sh, 13, sd + 1)), min(0.8, rim), rim * 3)
            paper_s = s + 2 + noise(sh, 10, sd + 2) * 0.9
            photo_s = paper_s - width + noise(sh, 9, sd + 3) * 0.9
        else: paper_s = s + 1; photo_s = paper_s - rim
        sheet = _bare(paper_s, o["paper"], noise(sh, 3, sd + 4), noise(sh, 9, sd + 5))
        p = Image.composite(part, sheet, Image.fromarray((np.clip(photo_s + 0.5, 0, 1) * 255).round().astype(np.uint8)))
        p.putalpha(ImageChops.darker(sheet.getchannel("A"), part.getchannel("A")))
        out.append((p, (x0, y0), mid))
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
