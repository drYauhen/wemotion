"""Poses from one still picture: a sheet with the same figure in several poses, shown one at a time.

    - type: image
      src: assets/dance.png                  # transparent, or on a plain background
      width: 3200                            # px on the canvas, of the whole sheet
      figures: [[0.02, 0.03, 0.17, 0.94], …] # the poses in the order they are played: a window [x, y, width, height] around
                                             # each, fractions of the sheet. All of one size; a pose may stand in the list twice
      poses: 5                               # so many a second …
      pose_beats: {every: beat}              # … or on the beats of the song (motion/poses.py)
      end: loop                              # loop | bounce (there and back) | hold (the last pose stays) | hide
      edge: {kind: scissors, params: {rim: 10}}      # optional (motion/edges)

`find` makes the windows. Their middle is the middle of the body, between head and feet, not of the outline: a raised knee
or a stretched arm does not push the figure aside. A window may reach over a neighbour or over the sheet's side; only its
own figure is drawn. The faint haze that background removers leave in a "transparent" picture is dropped."""
import math, os
from collections import OrderedDict
from functools import lru_cache
import numpy as np
from PIL import Image, ImageChops
from . import cache, edges, masks
from .poses import EVEN, turn

LOOK = 2000            # px, the longer side of the picture the figures are looked for in
HAZE = 24              # alpha up to this is dirt, not picture
LEAST = 0.3            # a figure has at least this share of the largest one's area
ENDS = ("loop", "bounce", "hold", "hide")


def _outline(path, img):
    """The mask of everything that is a figure: the picture's own transparency, or found by macOS on a background."""
    a = np.asarray(img.getchannel("A"))
    if (a <= HAZE).mean() > 0.02:
        return Image.fromarray(np.clip((a.astype(np.float32) - HAZE) * 255 / (255 - HAZE), 0, 255).round().astype(np.uint8))
    m = masks.subject_mask(path)
    if m is None: raise ValueError(f"no clear figure found in {os.path.basename(path)}")
    return m.resize(img.size, Image.BILINEAR)


def _owners(mask):
    """(map, boxes): which figure every pixel belongs to (0, 1, … left to right, row by row), at up to LOOK px, and each
    figure's own mask. A bit that came off, like a flying lock of hair, belongs to the nearest figure."""
    import cv2
    k = min(1.0, LOOK / max(mask.size)); size = tuple(max(1, round(v * k)) for v in mask.size)
    m = (np.asarray(mask.resize(size, Image.BOX)) > 127).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(m)
    if n < 2: return None, []
    top = st[1:, 4].max(); big = [i for i in range(1, n) if st[i][4] >= top * LEAST]
    rows = []   # figures whose heights overlap by half stand in one row
    for i in sorted(big, key=lambda i: st[i][1] + st[i][3] / 2):
        a, b = st[i][1], st[i][1] + st[i][3]
        row = next((r for r in rows if min(b, r[1]) - max(a, r[0]) > 0.5 * min(b - a, r[1] - r[0])), None)
        if row: row[0], row[1] = min(a, row[0]), max(b, row[1]); row[2].append(i)
        else: rows.append([a, b, [i]])
    order = [(i, r) for r, row in enumerate(rows) for i in sorted(row[2], key=lambda i: st[i][0] + st[i][2] / 2)]
    solid = np.isin(lab, big)
    _, near = cv2.distanceTransformWithLabels((~solid).astype(np.uint8), cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)
    names = np.zeros(near.max() + 1, np.int32); who = np.zeros(n, np.int32)
    for f, (i, _) in enumerate(order): who[i] = f
    names[near[solid]] = who[lab[solid]]
    return names[near], [(lab == i, r) for i, r in order]


def _body(m):
    """(x of the body's middle, top, bottom, left, right) of one figure's mask, px."""
    import cv2
    ys, xs = np.nonzero(m); x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1; h = y1 - y0
    part = cv2.copyMakeBorder(m[y0:y1, x0:x1].astype(np.uint8), h, h, h, h, cv2.BORDER_CONSTANT)
    r = max(3, round(h * 0.09)) | 1   # thicker than an arm, thinner than a head: a raised hand is not taken for the head
    thick = cv2.morphologyEx(part, cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (r, r)))[h:-h, h:-h]
    if not thick.any(): return (x0 + x1) / 2, y0, y1, x0, x1
    first = np.nonzero(thick.any(1))[0][0]
    def mid(rows): c = np.nonzero(rows.any(0))[0]; return x0 + (c[0] + c[-1] + 1) / 2
    return (mid(thick[first:first + max(2, round(h * 0.13))]) + mid(m[y1 - max(2, round(h * 0.05)):y1, x0:x1])) / 2, y0, y1, x0, x1


def find(path):
    """The figures of a picture as windows for `figures`, left to right, row by row; [] when there is none. Feet stand on
    one line in all of them; a figure drawn well above the others in its row is in a jump and stays there."""
    if not os.path.exists(path): raise ValueError(f"file not found: {os.path.basename(path)}")
    _, found = _owners(_outline(path, Image.open(path).convert("RGBA")))
    if not found: return []
    h, w = found[0][0].shape; bodies = [_body(m) for m, _ in found]
    tall = max(b[2] - b[1] for b in bodies)
    ground = {r: max(b[2] for b, (_, q) in zip(bodies, found) if q == r) for _, r in found}
    low = [ground[r] if ground[r] - b[2] > 0.04 * tall else b[2] for b, (_, r) in zip(bodies, found)]
    room = 0.03 * tall
    half = max(max(c - x0, x1 - c) for c, _, _, x0, x1 in bodies) + room
    up = max(g - b[1] for g, b in zip(low, bodies)) + room
    return [[round(float(v), 4) for v in ((b[0] - half) / w, (g - up) / h, 2 * half / w, (up + room) / h)] for b, g in zip(bodies, low)]


@lru_cache(256)
def _cut_off(stamp, path, boxes):
    import cv2
    with Image.open(path) as im:
        if "A" not in im.getbands() and "transparency" not in im.info: return ()
        a = im.convert("RGBA").getchannel("A")
    k = min(1.0, LOOK / max(a.size)); m = (np.asarray(a.resize([max(1, round(v * k)) for v in a.size], Image.BOX)) > 127).astype(np.uint8)
    if m.mean() > 0.98: return ()
    H, W = m.shape; _, lab = cv2.connectedComponents(m); out = []
    for i, (x, y, w, h) in enumerate(boxes):
        x0, y0, x1, y1 = round(x * W), round(y * H), round((x + w) * W), round((y + h) * H); own = np.bincount(lab[max(y0, 0):max(y1, 0), max(x0, 0):max(x1, 0)][m[max(y0, 0):max(y1, 0), max(x0, 0):max(x1, 0)] > 0])
        if not own.any(): continue
        f = lab == own.argmax(); rows, cols = slice(max(y0, 0), y1), slice(max(x0, 0), x1)
        for side, inside, there in (("left", 0 < x0 < W, lambda: f[rows, x0 - 1] & f[rows, x0]), ("right", 0 < x1 < W, lambda: f[rows, x1 - 1] & f[rows, x1]),
                                    ("top", 0 < y0 < H, lambda: f[y0 - 1, cols] & f[y0, cols]), ("bottom", 0 < y1 < H, lambda: f[y1 - 1, cols] & f[y1, cols])):
            if inside and there().sum() >= 2: out.append((i, side))
    return tuple(out)


def cut_off(path, boxes):
    """[(number of the box, side)] where a box [x, y, w, h] (fractions) of a transparent picture cuts a tip off the thing it shows, like a hand or the toe of a shoe."""
    try: return _cut_off(cache.stamp(path), path, tuple(tuple(map(float, b)) for b in boxes))
    except (OSError, ValueError): return ()


def windows(value):
    """The usable windows of a layer's `figures`."""
    out = []
    for f in value if isinstance(value, (list, tuple)) else []:
        if isinstance(f, (list, tuple)) and len(f) == 4 and all(isinstance(v, (int, float)) for v in f) and f[2] > 0 and f[3] > 0:
            out.append(tuple(float(v) for v in f))
    return out


def _sheet(path, width):
    """(picture, mask, owners) of a sheet at this width; the last ones are kept."""
    def make():
        img = Image.open(path).convert("RGBA"); m = _outline(path, img); own, _ = _owners(m)
        size = (width, max(1, round(img.height * width / img.width)))
        # colors without the transparent pixels' own, so no dark line appears around the figure
        img.putalpha(m); small = img.convert("RGBa").resize(size, Image.LANCZOS).convert("RGBA")
        return small, small.getchannel("A"), own
    return _keep(_sheets, (cache.stamp(path), width), make, 4)


def _whole(path, width):
    """The sheet with its background at this width; None when it is transparent."""
    def make():
        img = Image.open(path).convert("RGBA")
        return img.convert("RGB").resize((width, max(1, round(img.height * width / img.width))), Image.LANCZOS) if img.getextrema()[3][0] == 255 else None
    return _keep(_wholes, (cache.stamp(path), width), make, 2)


_sheets, _stills, _wholes = OrderedDict(), OrderedDict(), OrderedDict()


def _keep(store, key, make, most):
    if key not in store: store[key] = make()
    store.move_to_end(key)
    while len(store) > most: store.popitem(last=False)
    return store[key]


class FigureSource:
    """The poses as a time-varying picture, with the contract of a video: `size`, `frame(t)`, `still(number)`."""
    def __init__(self, path, spec):
        self.path, self.windows = path, windows(spec.get("figures"))
        with Image.open(path) as im: w, h = im.size
        self.width = max(2, round(spec["width"] if "width" in spec else w * spec.get("scale", 1.0)))
        self.height = max(1, round(h * self.width / w))
        self.w, self.h = (max(2, round(max(f[i] for f in self.windows) * v)) for i, v in ((2, self.width), (3, self.height)))
        self.edge = spec.get("edge"); self.edge = edges.pictured(self.edge) if edges.backed(edges.pictured(self.edge)) and _whole(path, self.width) else self.edge; self.pad = edges.margin(self.edge)
        self.size = (self.w + 2 * self.pad, self.h + 2 * self.pad)
        self.rate = float(spec.get("poses") or 0) or EVEN
        self.end = spec.get("end") if spec.get("end") in ENDS else "loop"

    def frame(self, t): return self.still(turn(math.floor(max(t, 0.0) * self.rate + 1e-4), len(self.windows), self.end))

    def part(self, i):
        """What `still(i)` shows of the whole picture, without the paper margin: x, y, width, height as fractions of it."""
        f = self.windows[int(i)]; w, h = self.w / self.width, self.h / self.height
        return f[0] + f[2] / 2 - w / 2, f[1] + f[3] - h, w, h

    def still(self, i):
        """Pose number i of the list; None = nothing."""
        if i is None: return Image.new("RGBA", self.size)
        f = self.windows[int(i)]
        return _keep(_stills, (cache.stamp(self.path), self.width, self.size, f, repr(self.edge)), lambda: self._draw(f), 48)

    def _draw(self, f):
        pic, mask, own = _sheet(self.path, self.width); others = None; pic = _whole(self.path, self.width) if edges.backed(self.edge) else pic
        x = round((f[0] + f[2] / 2) * self.width - self.w / 2); y = round((f[1] + f[3]) * self.height) - self.h
        box = (x, y, x + self.w, y + self.h); pic, mask = pic.crop(box), mask.crop(box)
        if own is not None:   # a neighbour that reaches into the window is left out
            kx, ky = own.shape[1] / self.width, own.shape[0] / self.height
            cols = np.clip(((np.arange(self.w) + x + 0.5) * kx).astype(int), 0, own.shape[1] - 1)
            rows = np.clip(((np.arange(self.h) + y + 0.5) * ky).astype(int), 0, own.shape[0] - 1)
            who, m = own[np.ix_(rows, cols)], np.asarray(mask)
            count = np.bincount(who[m > 127], minlength=1)
            mask = Image.fromarray(np.where(who == int(count.argmax()), m, 0).astype(np.uint8)); others = ImageChops.subtract(Image.fromarray(m), mask)
        return edges.make(self.edge, mask).put(edges.backing_of(self.edge, pic, mask, others))
