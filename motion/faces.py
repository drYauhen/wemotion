"""Where the mouths are, and where a speech bubble has room: found by the macOS Vision framework, offline.

`mouths(layer, base)` gives places for `points` of a picture or a clip (motion/points.py), one name for each face from left to right:
`mouth`, `mouth 2`... In a sheet of poses every pose gets its own, in a clip its way is followed, four times a second.
Good with photos and painted figures that look at us; heads thrown back, very small and drawn faces are missed."""
import json, math, os, shutil, subprocess
import numpy as np
from PIL import Image
from . import cache, masks

SOURCE = os.path.join(os.path.dirname(__file__), "lift", "faces.swift")
RATE = 4        # looks a second along a clip
SMALL = 0.35    # a face less than this share of the largest one is a passer-by


def look(paths):
    """The faces of pictures: for each a list of {box, mouth?}, fractions from the top left."""
    if not paths: return []
    r = subprocess.run([masks.tool(SOURCE), *paths], capture_output=True, text=True)
    if r.returncode: raise RuntimeError("face finder: " + r.stderr.strip()[-300:])
    return [json.loads(l) for l in r.stdout.splitlines()]


def _see(images):
    """`look` for pictures in memory; what is transparent is gray."""
    d = cache.folder("tmp", f"faces-{os.getpid()}"); ps = []
    try:
        for i, im in enumerate(images):
            if im.mode == "RGBA": flat = Image.new("RGBA", im.size, "#808080"); flat.alpha_composite(im); im = flat
            ps.append(os.path.join(d, f"{i}.jpg")); im.convert("RGB").save(ps[-1], quality=93)
        return look(ps)
    finally: shutil.rmtree(d, ignore_errors=True)


def _main(faces):
    """The faces that have a mouth and are no passers-by, left to right."""
    f = [x for x in faces if x.get("mouth")]; top = max((x["box"][3] for x in f), default=0)
    return sorted((x for x in f if x["box"][3] >= SMALL * top), key=lambda x: x["mouth"][0])


def _name(i): return "mouth" if i == 0 else f"mouth {i + 1}"
def _at(p): return [round(float(v), 4) for v in p]


def _within(p, part): return part is None or (part[0] <= p[0] <= part[0] + part[2] and part[1] <= p[1] <= part[1] + part[3])


def mouths(layer, base=None):
    """{name: place} for the `points` of a layer; {} when no face is found."""
    from . import figures
    from .scene import resolve
    from .video import VideoSource, part
    p = resolve(layer["src"], {"_base": base}); crop = part(layer.get("crop"))
    if layer["type"] == "video": return _along(VideoSource(p, {k: v for k, v in layer.items() if k in ("from", "to")}), crop, layer)
    im = Image.open(p).convert("RGBA"); wins = figures.windows(layer.get("figures"))
    if not wins: return {_name(i): _at(f["mouth"]) for i, f in enumerate(x for x in _main(_see([im])[0]) if _within(x["mouth"], crop))}
    got = _see([im.crop((round(x * im.width), round(y * im.height), round((x + w) * im.width), round((y + h) * im.height))) for x, y, w, h in wins]); marks = []
    for (x, y, w, h), faces in zip(wins, got):
        f = min((f for f in faces if f.get("mouth")), key=lambda f: abs(f["mouth"][0] - 0.5), default=None)     # its own figure is in the middle, a neighbour may look in
        if f: marks.append({"pose": [x, y, w, h], "at": _at((x + f["mouth"][0] * w, y + f["mouth"][1] * h))})
    return {"mouth": marks} if marks else {}


def _along(src, crop, layer):
    """The ways of the mouths through a clip. A face is the one that was nearest a moment ago."""
    held = (layer.get("pose_beats") or {}).get("frames") if isinstance(layer.get("pose_beats"), dict) else None
    times = [float(t) for t in held] if held else [src.a + i / RATE for i in range(max(1, int((src.b - src.a) * RATE - 1e-6) + 1))]
    fps = src.clip.info["fps"]; ways = []        # [[(time, place, height of the face)]]
    for t, faces in zip(times, _see([src.clip.picture(min(int(t * fps + 1e-4), src.clip.count - 1)) for t in times])):
        free = [f for f in faces if f.get("mouth") and _within(f["mouth"], crop)]
        near = []       # the nearest pairs first: a face that is lost for a moment does not take its neighbour's mouth
        for w in ways:
            t0, at, h = w[-1]
            for f in free:
                far = np.hypot(f["mouth"][0] - at[0], f["mouth"][1] - at[1])
                if far < max(1.5 * h, 0.09) * max(1.0, min((t - t0) * 2, 1.5)) and 0.6 < f["box"][3] / h < 1.7: near.append((far, len(near), w, f))
        for _, _, w, f in sorted(near, key=lambda x: x[:2]):
            if w[-1][0] < t and any(f is x for x in free): w.append((t, f["mouth"], f["box"][3])); free = [x for x in free if x is not f]
        ways += [[(t, f["mouth"], f["box"][3])] for f in free]
    if not ways: return {}
    size = lambda w: float(np.median([h for _, _, h in w])); most, big = max(map(len, ways)), max(map(size, ways))
    ways = sorted((w for w in ways if len(w) >= 0.3 * most and size(w) >= SMALL * big), key=lambda w: w[0][1][0])
    return {_name(i): _at(w[0][1]) if len(w) == 1 and not held else [{"pose": round(t, 3), "at": _at(at)} for t, at, _ in w] for i, w in enumerate(ways)}


def spot(views, size, more=False):
    """The middle of a free place for a bubble of `size` (w, h), good at every moment in `views`. A moment is {img: the picture without the bubble,
    to: the mouth, taken: [[x, y, w, h]] other bubbles, before: those of them that are read first, mouths: known ones, of faces that are not
    found in this very frame, main: the panel [x, y, w, h] it is about}, all pictures of one size, everything in their pixels. Near the mouth but not
    on faces, on the main figure as little as possible, not on what is taken nor with a tail across it; around `main`, over the frame and dimmed
    neighbours, all is free. `more`: somebody answers, so it leaves room under it."""
    W, H = views[0]["img"].size; k = 320 / max(W, H); total = np.maximum.reduce([_unfit(size=size, k=k, **v) for v in views])
    if more: total = total + np.arange(total.shape[0])[:, None] / total.shape[0]
    y, x = np.unravel_index(int(np.argmin(total)), total.shape); bw, bh = _small(size, W, H, k)
    return [round((x + bw / 2) / k), round((y + bh / 2) / k)]


def _small(size, W, H, k): return tuple(min(max(2, round(a * k)) - 2, max(2, round(b * k))) for a, b in ((W, size[0]), (H, size[1])))


def _unfit(img, size, k, to=None, taken=(), before=(), mouths=(), main=None):
    """How bad each place is at one moment, by the upper left corner of the bubble."""
    import cv2
    W, H = img.size; w, h = max(2, round(W * k)), max(2, round(H * k))
    cost = np.zeros((h, w), np.float32); d = cache.folder("tmp", f"spot-{os.getpid()}")
    try:
        p = os.path.join(d, "a.png"); flat = Image.new("RGBA", img.size, "#808080"); flat.alpha_composite(img.convert("RGBA")); a, b, c, e = (0, 0, W, H) if main is None else (max(0, round(main[0])), max(0, round(main[1])), min(W, round(main[0] + main[2])), min(H, round(main[1] + main[3])))
        flat.crop((a, b, c, e)).convert("RGB").save(p); masks.lift([(p, p + ".png")]); own = Image.new("L", img.size); own.paste(Image.open(p + ".png").convert("L").resize((c - a, e - b)), (a, b))
        cost += np.asarray(own.resize((w, h)), np.float32) / 255 * (0.6 if main is None else 1.5)
        for f in look([p])[0]:
            x, y, fw, fh = f["box"]; x, y, fw, fh = (a + x * (c - a)) / W, (b + y * (e - b)) / H, fw * (c - a) / W, fh * (e - b) / H; g = 0.2 * fw       # with its hair
            cost[max(0, int((y - fh * 0.35) * h)):int((y + fh * 1.1) * h) + 1, max(0, int((x - g) * w)):int((x + fw + g) * w) + 1] = 12
    finally: shutil.rmtree(d, ignore_errors=True)
    r = 0.07 * max(W, H)
    for x, y in mouths: cost[max(0, int((y - 1.4 * r) * k)):max(0, int((y + 0.6 * r) * k)) + 1, max(0, int((x - r) * k)):max(0, int((x + r) * k)) + 1] = 12
    full = np.zeros_like(cost)
    for x, y, bw, bh in taken: full[max(0, int(y * k)):max(0, int((y + bh) * k)) + 1, max(0, int(x * k)):max(0, int((x + bw) * k)) + 1] = 40
    cost = np.maximum(cost, full)
    bw, bh = _small(size, W, H, k)
    s = cv2.integral(cost); under = (s[bh:, bw:] - s[:-bh, bw:] - s[bh:, :-bw] + s[:-bh, :-bw]) / (bw * bh)
    ys, xs = np.mgrid[0:under.shape[0], 0:under.shape[1]]; edge = 0.03 * max(w, h)
    side = np.minimum.reduce([xs, ys, w - bw - xs, h - bh - ys]); total = under + np.clip(edge - side, 0, None) / edge * 3
    if to is not None:
        away = lambda x, y: np.hypot(np.clip(np.abs(xs + bw / 2 - x) - bw / 2, 0, None), np.clip(np.abs(ys + bh / 2 - y) - bh / 2, 0, None))
        mx, my = to[0] * k, to[1] * k; far = away(mx, my)
        for x, y in mouths:      # not nearer to somebody else: it would look like theirs, and their answer needs the place
            if math.hypot(x - to[0], y - to[1]) > r / 2: total = total + (away(x * k, y * k) < far + 0.08 * max(w, h)) * 1.5
        for q in (0.15, 0.3, 0.45, 0.6, 0.75, 0.9):      # the way of the tail
            total = total + full[np.clip(ys + bh / 2 + (my - ys - bh / 2) * q, 0, h - 1).astype(int), np.clip(xs + bw / 2 + (mx - xs - bw / 2) * q, 0, w - 1).astype(int)] * 0.1
        total = total + far / max(w, h) * 4 + (ys + bh / 2 > my) * 0.12 + (far < 0.02 * max(w, h)) * 5      # rather above the mouth, never on it
    for x, y, ow, oh in before:      # read from the top, in one row from the left
        cx, cy = (x + ow / 2) * k, (y + oh / 2) * k; row = 0.5 * min(bh, oh * k); down = ys + bh / 2 - cy
        total = total + np.where((down > row) | (np.abs(down) <= row) & (xs + bw / 2 > cx), 0, 4)
    return total
