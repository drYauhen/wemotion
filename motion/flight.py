"""The `flight` layer: something flies through the parts of the song that have no words.

    - type: flight
      src: hawk                  # print art by name (motion/art.py) or an image file
      colors: ["#EFE6D2", "#161412"]   # light and dark ink (print art only)
      path: circle               # circle = soars in circles | hover = hangs in the air | cross = passes through
      when: gaps                 # every part without singing; or [[57, 68], [104, 120]] in seconds
      pick: [2, 3]               # only these gaps, counted from 1 (default: all)
      min_gap: 6                 # shorter pauses are left alone, s
      hold: 3                    # a sung line is over at most this long after its last word starts, s
      count: 5
      size: 420                  # width, px
      spread: 0.35               # how much the sizes differ, 0..1
      position: [960, 480]       # the middle of the flight
      radius: 420                # circle: px; hover and cross: how far it drifts
      period: 9                  # seconds per circle
      tilt: 0.5                  # circle: 1 = seen from straight below, 0.2 = almost from the side
      seed: 1

Motion is a pure function of time (no simulation), so any frame can be drawn alone. The art should face up.
"""
import math
from . import art
from .graphics import Sprite
from .rand import rng

PATHS = ("circle", "hover", "cross")


def _ease(x):
    x = min(max(x, 0.0), 1.0)
    return 1 - (1 - x) ** 3


def windows(s, scene):
    """[(start, end)] in layer time."""
    w = s.get("when", "gaps")
    if isinstance(w, list): out = [(float(a), float(b)) for a, b in w]
    else:
        from .music import gaps
        out = gaps(scene.get("_song") or {}, scene.get("duration"), s.get("hold", 3.0), s.get("min_gap", 6.0))
    pick = s.get("pick")
    return [x for i, x in enumerate(out, 1) if i in pick] if pick else out


def on_screen(scene):
    """[(start, end)] on the scene's timeline when something flies, in the slides inside it too."""
    from . import slides
    out = []; layers = slides.settle(scene.get("layers") or [], scene)[0]
    for i, f in enumerate(layers):
        if f.get("off") is True: continue
        if f.get("type") == "flight": out += [(a + f.get("start", 0.0), b + f.get("start", 0.0)) for a, b in windows(f, scene)]
        elif f.get("type") == "slide":
            by = f["start"] - f.get("from", 0.0); end = f["start"] + f["duration"]
            out += [(max(a + by, f["start"]), min(b + by, end)) for a, b in on_screen(slides.inner(f, scene)) if a + by < end and b + by > f["start"]]
    return out


def _motion(kind, a, b, i, n, s, H, W, r):
    period, radius = s.get("period", 9.0), s.get("radius", 420)
    phase = 360 * i / max(n, 1) + r.uniform(-14, 14)
    rad = radius * (1 + r.uniform(-0.25, 0.25)) if n > 1 else radius
    late = 0.35 * i if n > 1 else 0.0
    wob = r.uniform(0, 6.28)

    def fn(t, ctx=None):
        lt = getattr(ctx, "lt", t)
        u, v = lt - a - late, b - lt
        rise = (1 - _ease(u / 1.8)) * H - (1 - _ease(v / 1.4)) * H   # comes up from below, leaves through the top
        if kind == "circle":
            th = math.radians(phase + 360 * u / period)
            k = 1 + 0.12 * math.sin(th)
            return {"x": rad * math.cos(th), "y": rad * math.sin(th) + rise, "rot": 180 - math.degrees(th), "sx": k, "sy": k}
        if kind == "cross":
            q = min(max(u / max(b - a - late, 0.1), 0), 1); side = -1 if i % 2 else 1
            y = (r_y[0] - 0.5) * radius * 2 - math.sin(q * math.pi) * radius * 0.4
            return {"x": side * (q - 0.5) * (W * 1.7), "y": y, "rot": -side * (78 + 14 * math.cos(q * math.pi))}
        # hover: leans on the wind, no flapping
        lean = 5 * math.sin(lt * 0.9 + wob) + 2 * math.sin(lt * 2.1 + wob)
        return {"x": radius * 0.18 * math.sin(lt * 0.55 + wob), "y": radius * 0.08 * math.sin(lt * 1.3 + wob) + rise,
                "rot": lean, "sx": 1 - 0.03 * (1 + math.sin(lt * 1.7 + wob)), "sy": 1 + 0.03 * math.sin(lt * 1.7 + wob)}

    r_y = (r.random(),)
    return fn


def build(layer, s, scene):
    from .scene import Unit, Group, resolve
    warn = scene.setdefault("_warnings", [])
    path, is_print = art.find(s.get("src", "hawk"), lambda p: resolve(p, scene))
    if not path:
        warn.append(f"flight layer: no art named {s.get('src')}"); return []
    kind = s.get("path", "circle")
    if kind not in PATHS:
        warn.append(f"flight layer: unknown path {kind} (use {', '.join(PATHS)})"); kind = "circle"
    light, dark = (list(s.get("colors") or []) + ["#EFE6D2", "#161412"][len(s.get("colors") or []):])[:2] if is_print else (None, None)
    n = max(1, int(s.get("count", 1)))
    pos = tuple(s.get("position", [scene["width"] / 2, scene["height"] / 2]))
    plane = Group(pos, rest={"sy": s.get("tilt", 0.5)}) if kind == "circle" else None
    wins = windows(s, scene)
    if not wins: warn.append("flight layer: no part of the song without words (see when, min_gap, pick)")
    units = []
    for wi, (a, b) in enumerate(wins):
        birds = []
        for i in range(n):
            r = rng(s.get("seed", 1), "flight", wi, i)
            size = s.get("size", 420) * (1 - s.get("spread", 0.35) * (i / max(n - 1, 1)) if n > 1 else 1)
            img = art.tinted(path, size, light, dark)
            sp = Sprite(img, (img.width / 2, img.height / 2), pos)
            g = Group(pos, fn=_motion(kind, a, b, i, n, s, scene["height"], scene["width"], r), parent=plane)
            birds.append(Unit(sp, 0, {"in": {}, "idle": {}, "out": {}}, cues={"show": a, "gone": b}, group=g, uid=f"F{wi + 1}.{i + 1}"))
        units += birds[::-1]   # the biggest one on top
    return units
