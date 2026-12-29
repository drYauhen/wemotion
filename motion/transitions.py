"""Transitions: how a slide, a picture, a clip or words take over from the one before.

    - type: slide
      transition: {preset: tear, duration: 0.6, easing: inOutCubic, params: {from: left}}

A transition starts at the slide's `start` (so a slide pinned to a song mark changes on that mark). The slide that ends
there plays on underneath until the transition is over; nothing has to be overlapped by hand. Layers above the slides
(lyrics) are not touched. Any other layer takes over from the one before it on its track, the nearest below it in the list
that ends where it starts; without such a one its transition does nothing.
`before: hold` = the one before stands still at the last moment it was trimmed to, nothing of what is trimmed off is seen or heard.

A transition is a function (p, size, k, z, seed) -> dict: p = 0..1 with easing, size = the frame in pixels, k = its params,
z = pixels per canvas pixel (0.5 in a half-size preview):
  new, old: how the new / the old slide stands: {x, y, scale, opacity}, x and y in pixels
  mask:     "L" image, where the new slide is seen
  under:    (color, "L" image) painted between the slides (a shadow, a paper rim); several in a list
  over:     (color, opacity) over both slides
  grown:    p for what grows over everything in the scene, figures (motion/filler.py) or bands (motion/bands.py), drawn there above all layers
At p=1 the new slide must be seen exactly as it is."""
import math
import numpy as np
from PIL import Image, ImageDraw, ImageChops, ImageFilter
from . import bands, easing, filler, shapes
from .graphics import rgba
from .presets import P, SCHEMA
from .rand import rng

TRANSITIONS, DEFAULTS = {}, {}
FROM = P("left", choices=["left", "right", "up", "down"], doc="the side the new slide comes from")


GROWS = {"overgrow": filler, "bands": bands}      # each has moments(params), hand_over(layer), overgrow(canvas, layer, p, size, scale)


def transition(name, easing="inOutCubic", duration=0.6, params=None):
    def deco(fn):
        TRANSITIONS[name] = fn; DEFAULTS[name] = {"easing": easing, "duration": duration}
        if params: SCHEMA["transition:" + name] = params
        return fn
    return deco


def length(tr):
    """Seconds a slide's transition takes; 0 without one."""
    if not isinstance(tr, dict) or tr.get("preset") not in TRANSITIONS: return 0.0
    return max(float(tr.get("duration", DEFAULTS[tr["preset"]]["duration"])), 0.0)


def holds(tr):
    """Does the one before stand still under it?"""
    return isinstance(tr, dict) and tr.get("before") == "hold"


def look(tr, lt, size, k, seed, longest=1e9):
    """What the transition does `lt` seconds after the slide's start, or None when it is over."""
    d = min(length(tr), longest)
    if not 0 <= lt < d: return None
    ease = easing.get(tr.get("easing", DEFAULTS[tr["preset"]]["easing"]))
    return TRANSITIONS[tr["preset"]](ease(lt / d), size, tr.get("params") or {}, k, seed)


def moved(img, st):
    """A slide's frame shifted, scaled around its center and faded."""
    x, y, z, a = st.get("x", 0.0), st.get("y", 0.0), st.get("scale", 1.0), min(max(st.get("opacity", 1.0), 0.0), 1.0)
    if x or y or z != 1:
        w, h = img.size; z = max(z, 1e-3)
        img = img.convert("RGBa").transform(img.size, Image.AFFINE, (1 / z, 0, w / 2 - (w / 2 + x) / z, 0, 1 / z, h / 2 - (h / 2 + y) / z),
                                            Image.BICUBIC).convert("RGBA")
    return faded(img, None, a)


def faded(img, mask, a=1.0):
    if mask is None and a >= 1: return img
    al = img.getchannel("A")
    if mask is not None: al = ImageChops.multiply(al, mask)
    if a < 1: al = al.point(lambda v: round(v * a))
    img = img.copy(); img.putalpha(al)
    return img


def left(old, new, fx):
    """What is left of the layer before where the new one has taken over: a picture or a cut-out figure does not cover it as a
    slide that fills the frame does, so there it goes as the new one comes."""
    taken = faded(moved(Image.new("RGBA", old.size, (255, 255, 255, 255)), fx.get("new") or {}), fx.get("mask")).getchannel("A")
    seen = faded(moved(new, fx.get("new") or {}), fx.get("mask")).getchannel("A")
    return faded(old, ImageChops.add(ImageChops.invert(taken), seen))


def lay(canvas, new, fx, before=None):
    """Puts the new slide's frame on the canvas, in place. before: how much there is of the layer before it, when they are no
    slides: shadows, rims and light stay on the two of them."""
    under = fx.get("under") or []
    both = None if before is None else ImageChops.lighter(before, faded(moved(new, fx.get("new") or {}), fx.get("mask")).getchannel("A"))
    for color, m in under if isinstance(under, list) else [under]:
        if both is not None: m = ImageChops.multiply(m, both)
        c = Image.new("RGBA", canvas.size, rgba(color)); canvas.alpha_composite(faded(c, m))
    canvas.alpha_composite(faded(moved(new, fx.get("new") or {}), fx.get("mask")))
    if fx.get("over") and fx["over"][1] > 0.003:
        color, a = fx["over"]; r, g, b, a0 = rgba(color)
        light = Image.new("RGBA", canvas.size, (r, g, b, round(a0 * min(a, 1.0)))); canvas.alpha_composite(light if both is None else faded(light, both))


def _way(k):
    """(dx, dy): where the new slide waits before it comes in, in frames."""
    return {"left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1)}[k.get("from", "left")]


@transition("fade", easing="linear", duration=0.5)
def _fade(p, size, k, z, seed):
    """The new slide appears through the old one"""
    return {"new": {"opacity": p}}


@transition("push", easing="inOutQuart", params={"from": FROM})
def _push(p, size, k, z, seed):
    """The new slide pushes the old one out of the frame"""
    dx, dy = _way(k); w, h = size
    return {"new": {"x": dx * w * (1 - p), "y": dy * h * (1 - p)}, "old": {"x": -dx * w * p, "y": -dy * h * p}}


@transition("cover", easing="outQuart", params={"from": FROM})
def _cover(p, size, k, z, seed):
    """The new slide slides over the old one like a sheet of paper, with a shadow"""
    dx, dy = _way(k); w, h = size; x, y = dx * w * (1 - p), dy * h * (1 - p)
    m = Image.new("L", size); ImageDraw.Draw(m).rectangle((x, y, x + w - 1, y + h - 1), fill=round(120 * min(1.0, 6 * (1 - p))))
    return {"new": {"x": x, "y": y}, "under": ("#000000", m.filter(ImageFilter.GaussianBlur(18 * z)))}


@transition("zoom", easing="inOutCubic", params={"scale": P(1.6, 1.0, 4.0, "how close the old slide comes")})
def _zoom(p, size, k, z, seed):
    """The camera flies into the old slide and lands in the new one"""
    s = float(k.get("scale", 1.6))
    return {"old": {"scale": 1 + (s - 1) * p}, "new": {"scale": 1 + (s - 1) * 0.35 * (1 - p), "opacity": min(1.0, max(0.0, p * 1.6 - 0.3))}}


@transition("flash", easing="outCubic", duration=0.45, params={"color": P("#FFFFFF", doc="color of the flash")})
def _flash(p, size, k, z, seed):
    """A hard cut with a flash of light, good on a strong beat"""
    return {"over": (k.get("color", "#FFFFFF"), 1 - p)}


@transition("iris", easing="inOutCubic", params={"x": P(0.5, 0.0, 1.0, "center, part of the width"), "y": P(0.5, 0.0, 1.0, "center, part of the height")})
def _iris(p, size, k, z, seed):
    """The new slide opens in a growing circle"""
    w, h = size; cx, cy = float(k.get("x", 0.5)) * w, float(k.get("y", 0.5)) * h
    r = p * (max(math.hypot(a - cx, b - cy) for a in (0, w) for b in (0, h)) + 2)
    m = Image.new("L", (w * 2, h * 2)); ImageDraw.Draw(m).ellipse([2 * v for v in (cx - r, cy - r, cx + r, cy + r)], fill=255)
    return {"mask": m.resize(size, Image.BOX)}


def _edge(p, size, side, z, rough, seed, name, more=0.0):
    """Distance in canvas pixels behind a front that crosses the frame from `side`, the front being uneven by `rough`."""
    w, h = size; along, across = (h, w) if side in ("left", "right") else (w, h)
    s = np.arange(along) / z; n = np.zeros(along); r = rng(seed, name)
    for cell, amp in ((260, 1.0), (90, 0.5), (28, 0.24), (9, 0.12), (3, 0.06)):   # the same edge at any preview size
        kn = np.array([r.uniform(-1, 1) for _ in range(int(max(1080, 1920) * 2 / cell) + 3)])
        n += amp * np.interp(s / cell, np.arange(len(kn)), kn)
    room = rough * 2 + 60 + more; pos = np.arange(across) / z
    if side in ("right", "down"): pos = pos[::-1]
    front = -room + p * (across / z + 2 * room) + n * rough
    d = front[:, None] - pos[None, :]
    return d if side in ("left", "right") else d.T


def _mask(d, z):   # soft for about one pixel
    return Image.fromarray((np.clip(d * z + 0.5, 0, 1) * 255).astype(np.uint8))


@transition("wipe", params={"from": FROM, "soft": P(0.0, 0.0, 600.0, "softness of the edge", "px")})
def _wipe(p, size, k, z, seed):
    """An edge crosses the frame and opens the new slide"""
    soft = max(float(k.get("soft", 0)), 0.0); side = k.get("from", "left"); w, h = size
    across = w if side in ("left", "right") else h; pos = (np.arange(across) + 0.5) / z
    if side in ("right", "down"): pos = pos[::-1]
    a = np.clip((p * (across / z + soft) - pos) / max(soft, 1 / z) + (0.5 if not soft else 0), 0, 1)
    d = np.broadcast_to(a[None, :], (h, w)) if side in ("left", "right") else np.broadcast_to(a[:, None], (h, w))
    return {"mask": Image.fromarray((d * 255).round().astype(np.uint8))}


@transition("tear", easing="inOutCubic", duration=0.7, params={
    "from": FROM, "rough": P(26.0, 0.0, 120.0, "how uneven the torn edge is", "px"),
    "rim": P(16.0, 0.0, 80.0, "white paper along the tear", "px"), "paper": P("#F4EFE4", doc="color of the paper")})
def _tear(p, size, k, z, seed):
    """The new slide is laid over the old one as a torn sheet of paper"""
    side = k.get("from", "left"); rough, rim = float(k.get("rough", 26)), float(k.get("rim", 16))
    d = _edge(p, size, side, z, rough, seed, "tear", 2.2 * rim)
    w = _edge(0.5, size, side, z, 1.0, seed, "rim")   # the rim is wider here and narrower there
    wide = w - w.mean(axis=1 if side in ("left", "right") else 0, keepdims=True)
    sheet = d + rim * np.clip(1 + 0.7 * wide, 0.15, 2.2)
    shade = _mask(sheet, z).filter(ImageFilter.GaussianBlur(14 * z)).point(lambda v: round(v * 0.45))
    return {"mask": _mask(d, z), "under": [("#000000", shade), (k.get("paper", "#F4EFE4"), _mask(sheet, z))]}


@transition("shapes", easing="linear", duration=1.6, params=shapes.PARAMS)
def _shapes(p, size, k, z, seed):
    """The new slide opens in growing figures: one, or a whole scatter of them"""
    s = shapes.scatter(k, size); rim = float(k.get("rim", 0))
    out = {"mask": s.mask(p, size)}
    if rim > 0 and 0 < p < 1: out["under"] = (k.get("paper", shapes.PARAMS["paper"].default), s.mask(p, size, rim * z))
    return out


@transition("overgrow", easing="linear", duration=2.4, params=filler.OVERGROW)
def _overgrow(p, size, k, z, seed):
    """The figures of the frame before it grow until they cover the screen, then burst apart or are gone, and the new slide is there"""
    covered, gone = filler.moments(k); after = min(max((p - gone) / max(1 - gone, 1e-6), 0.0), 1.0); burst = gone < 1
    if p < covered: return {"new": {"opacity": 0.0}, "grown": p}
    out = {"new": {"scale": 1 + 0.07 * (1 - after) ** 3} if burst else {}, "old": {"opacity": 0.0}, "grown": p}
    light = float(k.get("flash", filler.OVERGROW["flash"].default))
    if burst and p >= gone and light > 0: out["over"] = ("#FFFFFF", light * max(0.0, 1 - after * 3.5))
    return out


@transition("bands", easing="linear", duration=1.8, params=bands.TRANSITION)
def _bands(p, size, k, z, seed):
    """The bands of the frame before it grow into rings over the whole screen, and land as the frame of what comes, or run out"""
    return {"new": {"opacity": 0.0}, "grown": p} if p < bands.moments(k)[0] else {"old": {"opacity": 0.0}, "grown": p}
