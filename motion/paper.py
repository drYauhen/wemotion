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
from .graphics import cut_out, own_part, rgba, with_part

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


def inside(m):
    """The gaps of a figure, such as the one between an arm and the body: [(where: slices, mask 0/1, half of its width)]."""
    import cv2
    free = np.pad((m <= 127).astype(np.uint8), 1, constant_values=1); n, lab, st, _ = cv2.connectedComponentsWithStats(free, connectivity=4); out = []
    for k in range(1, n):
        x, y, w, h = (int(v) for v in st[k][:4])
        if k == lab[0, 0]: continue      # all that lies around the figure
        g = np.pad((lab[y:y + h, x:x + w] == k).astype(np.uint8), 1); out.append(((slice(y - 1, y - 1 + h), slice(x - 1, x - 1 + w)), g[1:-1, 1:-1], float(cv2.distanceTransform(g, cv2.DIST_L2, 5).max())))
    return out


def gaps(m, least, form, reach):
    """px to the nearest gap inside the figure, less than 0 in it, `reach` and more far from all of them. form(gap, half of its width): the gap (0/255) as
    the tool cuts it. A gap narrower than `least` px is none, up to twice as wide it opens little by little: in a clip nothing appears at once."""
    out = np.full(m.shape, float(reach), np.float32); big = None; p = int(reach) + 2
    for (rows, cols), g, half in inside(m):
        if half * 2 <= least: continue
        if big is None: big = int((m > 127).sum())
        g = np.pad(g, p) * np.uint8(255); shut = max(least - half, 0.0)
        near = shut - sdf(form(_no_islands(g, big * 0.02), half))
        y, x = max(rows.start - p, 0), max(cols.start - p, 0); b, r = min(rows.stop + p, m.shape[0]), min(cols.stop + p, m.shape[1])
        oy, ox = y - rows.start + p, x - cols.start + p; out[y:b, x:r] = np.minimum(out[y:b, x:r], near[oy:oy + b - y, ox:ox + r - x])
    return out


def _no_islands(g, small):
    """A gap without the crumbs that lie loose in it."""
    import cv2
    cs, tree = cv2.findContours(g, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE); g = g.copy()
    for c, t in zip(cs, tree[0] if tree is not None else ()):
        if t[3] >= 0 and cv2.contourArea(c) < small: cv2.fillPoly(g, [c], 255)
    return g


def _snipped(eps):
    """The form of a gap that is cut out with straight snips, shorter ones in a small gap."""
    import cv2
    def form(g, half):
        cs, _ = cv2.findContours(g, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE); out = np.zeros_like(g)
        cv2.fillPoly(out, [cv2.approxPolyDP(c, max(min(eps, half * 0.35), 0.5), True) for c in cs], 255); return out
    return form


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


def scissors(m, rim, snip, least=None, smooth=0.0):
    """(paper, photo): distances to their outlines, cut with straight snips. The two are cut separately, so the rim varies like by hand.
    least: gaps inside the figure from this width on are cut out too, px; None: they are left, as when somebody cuts only around it.
    smooth: 0..1, from straight snips to one flowing line; the paper then never comes nearer to the figure than a third of the rim."""
    ins = sdf(snips(m, snip)); on = lambda d: ((d > -rim) * 255).astype(np.uint8); sheet = sdf(snips(on(ins), snip * 0.55))
    if least is not None:
        reach = rim * 2 + 40; ins = np.minimum(ins, gaps(m, least, _snipped(snip), reach)); sheet = np.minimum(sheet, gaps(on(ins), 0, _snipped(snip * 0.55), reach))
    if smooth > 0:
        by = smooth * (12 + rim * 0.4); sheet = np.maximum(_flowing(sheet, by), sdf(np.minimum(snips(m, 0.5), m)) + rim * 0.35); ins = _flowing(ins, by * 0.5)
        return sheet, np.minimum(sheet - rim * 0.35, ins + rim * 0.15) if rim else sheet
    return sheet, np.minimum(sheet - rim * 0.95, ins + rim * 0.15) if rim else sheet


def _flowing(d, by):
    """The outline of a distance field with its corners drawn out into curves, about `by` px round. Straight parts stay where they are."""
    import cv2
    k = max(1, min(int(by / 3), 6)); h, w = d.shape; s = cv2.resize(d.astype(np.float32), (max(w // k, 1), max(h // k, 1)), interpolation=cv2.INTER_AREA) if k > 1 else d.astype(np.float32)
    return cv2.resize(cv2.GaussianBlur(s, (0, 0), by / k, borderType=cv2.BORDER_REPLICATE), (w, h), interpolation=cv2.INTER_CUBIC)


def torn(m, rim, rough, seed, size=1.0, least=None):
    """The same, ripped by hand: a ragged outline with a strip of bare fibre, from almost nothing to very wide.
    size: of the whole tear, the rim stays as wide as it is. least: as with scissors."""
    import cv2
    N = lambda cell, i: noise(m.shape, cell * size, seed + i); fine = N(2.2, 9)
    soft = lambda x, by: (cv2.GaussianBlur(x, (0, 0), by) > 127).astype(np.uint8) * 255; by = (3 * rough + 1) * size
    base = sdf(soft(snips(m, 1), by))
    ragged = ((N(90 * rough + 10, 0) * 9 + N(34, 1) * 2.4) * rough + N(9, 7) * 0.9 + fine * 0.7) * size; ink = (fine * 0.8 + N(12, 4) * 1.3) * size
    width = np.clip(rim * (1.15 + 0.95 * N(70, 2) + 0.35 * N(14, 3)), min(1.5, rim), rim * 3.4); sheet = base + rim * 0.5 + ragged; photo = sheet - width + ink
    if least is not None:      # torn with more care: what lies beside a gap, an arm, is often thin and would be gone
        hole = gaps(m, least, lambda g, half: soft(g, min(by, max(half * 0.3, 0.5))), rim * 4 + (40 * rough + 20) * size) + rim * 0.5 + ragged * 0.5
        sheet, photo = np.minimum(sheet, hole), np.minimum(photo, hole - np.minimum(width, rim * 1.2) + ink * 0.5)
    return sheet, photo


def finish(sheet, photo, color, seed):
    """(share, sheet) of an edge: the picture where photo > 0, bare paper up to sheet > 0."""
    return np.clip(np.minimum(photo, sheet) + 0.5, 0, 1), _bare(sheet, color, noise(sheet.shape, 2.2, seed + 9), noise(sheet.shape, 9, seed + 5))


def bordered(out, sheet, width, snip, least, smooth, color, seed):
    """The paper `out` (up to sheet > 0) on a second sheet that is seen `width` px all around it, cut with the same scissors."""
    on = (np.clip(sheet + 0.5, 0, 1) * 255).round().astype(np.uint8); wide = np.maximum(scissors(on, width, snip * 0.6, least, smooth)[0], sheet + width * 0.5)
    under = _bare(wide, color, noise(sheet.shape, 2.2, seed + 9), noise(sheet.shape, 9, seed + 5)); under.alpha_composite(out); return under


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
    img = with_part(img.convert("RGBA"), own_part(img)); w, h = img.size
    lab, n = _regions((h, w), max(1, min(int(o["count"]), 200)), seed, torn)
    P0, out = 30, []
    for i in range(n):
        ys, xs = np.nonzero(lab == i)
        if not len(xs): continue
        lib = edges.known(o["edge"]); room = 1 if lib else P0
        y0, y1, x0, x1 = (int(v) for v in (max(ys.min() - room, 0), min(ys.max() + room, h), max(xs.min() - room, 0), min(xs.max() + room, w)))
        m, part, mid = ((lab[y0:y1, x0:x1] == i) * 255).astype(np.uint8), cut_out(img, (x0, y0, x1, y1)), (float(xs.mean()), float(ys.mean()))
        if lib:
            p, pad = edges.cut(part, Image.fromarray(m), {**o["edge"], "seed": int(o["edge"].get("seed", 1)) + i})
            if own_part(part): p.picture = ImageChops.darker(own_part(p), spread(own_part(part), pad)) if own_part(p) else spread(own_part(part), pad)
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
        seen = Image.fromarray((np.clip(photo_s + 0.5, 0, 1) * 255).round().astype(np.uint8)); p = Image.composite(part, sheet, seen)
        with_part(p, ImageChops.darker(seen, own_part(part)) if own_part(part) else seen)
        p.putalpha(ImageChops.darker(sheet.getchannel("A"), part.getchannel("A")))
        out.append((p, (x0, y0), mid))
    return out


# ---------- results are kept while the editor changes other things ----------

_memo = OrderedDict()


def forget(key): _memo.pop(key, None)
def known(key): return key in _memo


def _weight(v):
    """Bytes of the pictures in a remembered result."""
    if isinstance(v, Image.Image): return v.width * v.height * len(v.getbands())
    return sum(map(_weight, v)) if isinstance(v, (tuple, list)) else getattr(v, "nbytes", 0)


def memo(key, make, room=400_000_000):
    """The result of make(), remembered. A collage has dozens of pieces, so the limit is their size, not their number."""
    if key in _memo: _memo.move_to_end(key); return _memo[key]
    v = _memo[key] = make()
    total = sum(map(_weight, _memo.values()))
    while total > room and len(_memo) > 1: total -= _weight(_memo.popitem(last=False)[1])
    return v
