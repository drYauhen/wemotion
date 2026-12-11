"""Сцена: загрузка YAML/JSON, раскладка слоёв на «юниты» и расчёт трансформаций во времени."""
import json, random
from PIL import Image, ImageDraw
from . import easing, presets
from .graphics import Sprite, text_sprite, load_font, rgba, gradient

def load(path):
    with open(path, encoding="utf-8") as f:
        if path.endswith((".yaml", ".yml")):
            import yaml; return yaml.safe_load(f)
        return json.load(f)

def combine(a, b, w=1.0):
    out = dict(a)
    for k, v in b.items():
        if k in ("sx", "sy", "opacity"): out[k] = out.get(k, 1.0) * (1 + (v - 1) * w)
        else: out[k] = out.get(k, 0.0) + v * w
    return out

class Unit:
    def __init__(self, sprite, order): self.sprite, self.order = sprite, order

class Layer:
    def __init__(self, spec, scene):
        self.spec = spec; self.start = spec.get("start", 0.0)
        self.anim_in = spec.get("in"); self.anim_out = spec.get("out"); self.anim_idle = spec.get("idle")
        default_pivot = presets.DEFAULTS.get(self.anim_in["preset"], {}).get("pivot", "center") if self.anim_in else "center"
        self.pivot = spec.get("pivot", default_pivot)
        self.units = getattr(self, "build_" + spec["type"])(spec, scene)
        n = len(self.units); order = list(range(n))
        mode = (self.anim_in or {}).get("order", "forward")
        if mode == "reverse": order = order[::-1]
        elif mode == "center": order = sorted(order, key=lambda i: abs(i - (n - 1) / 2))
        elif mode == "random": random.Random(spec.get("seed", 1)).shuffle(order)
        for rank, i in enumerate(order): self.units[i].order = rank

    # ---------- построение юнитов ----------
    def build_text(self, s, scene):
        style = {k: s[k] for k in ("font", "size", "color", "gradient", "stroke", "shadow") if k in s}
        style.setdefault("font", "Inter-ExtraBold"); style.setdefault("size", 160)
        font = load_font(style["font"], style["size"]); split = s.get("split", "chars")
        lines = s["text"].split("\n"); lh = style["size"] * s.get("line_height", 1.15)
        cx, cy = s.get("position", [scene["width"] / 2, scene["height"] / 2])
        asc, desc = font.getmetrics(); top = cy - (lh * (len(lines) - 1) + asc + desc) / 2
        track = s.get("tracking", 0); align = s.get("align", "center"); units = []
        for li, line in enumerate(lines):
            if split == "chars": pieces = [(i, ch) for i, ch in enumerate(line)]
            elif split == "words":
                pieces, i = [], 0
                for wd in line.split(" "):
                    pieces.append((i, wd)); i += len(wd) + 1
            else: pieces = [(0, line)]
            width = font.getlength(line) + track * max(0, len(line) - 1)
            x0 = {"center": cx - width / 2, "left": cx, "right": cx - width}[align]
            y = top + li * lh
            for i, piece in pieces:
                if not piece.strip(): continue
                img, pv, pad, _ = text_sprite(piece, style, self.pivot)
                x = x0 + font.getlength(line[:i]) + track * i
                units.append(Unit(Sprite(img, pv, (x - pad + pv[0], y - pad + pv[1])), 0))
        return units

    def build_image(self, s, scene):
        img = Image.open(s["src"]).convert("RGBA")
        sc = s.get("scale", 1.0)
        if "width" in s: sc = s["width"] / img.width
        if sc != 1: img = img.resize((round(img.width * sc), round(img.height * sc)), Image.LANCZOS)
        return [Unit(Sprite(img, self._pv(img.size), self._pos(s, scene, img.size)), 0)]

    def build_shape(self, s, scene):
        w, h = s.get("size", [400, 40]); r = s.get("radius", 0)
        mask = Image.new("L", (w, h)); d = ImageDraw.Draw(mask)
        if s.get("shape", "rect") == "ellipse": d.ellipse((0, 0, w - 1, h - 1), fill=255)
        else: d.rounded_rectangle((0, 0, w - 1, h - 1), r, fill=255)
        fill = gradient((w, h), s["gradient"]) if "gradient" in s else Image.new("RGBA", (w, h), rgba(s.get("color", "#FFFFFF")))
        fill.putalpha(mask)
        return [Unit(Sprite(fill, self._pv((w, h)), self._pos(s, scene, (w, h))), 0)]

    def _pv(self, size):
        w, h = size
        return {"center": (w / 2, h / 2), "bottom": (w / 2, h), "left": (0, h / 2), "top": (w / 2, 0)}[self.pivot]

    def _pos(self, s, scene, size):
        cx, cy = s.get("position", [scene["width"] / 2, scene["height"] / 2]); w, h = size; pv = self._pv(size)
        return (cx - w / 2 + pv[0], cy - h / 2 + pv[1])

    # ---------- анимация ----------
    def state(self, unit, t):
        st = {}; pin = 1.0
        a = self.anim_in
        if a:
            name = a["preset"]; ease = easing.get(a.get("easing", presets.DEFAULTS[name]["easing"]))
            t0 = self.start + a.get("delay", 0) + unit.order * a.get("stagger", 0.05)
            pin = min(1.0, max(0.0, (t - t0) / a.get("duration", 0.6)))
            st = combine(st, presets.ENTER[name](ease(pin), a.get("params", {})))
        if self.anim_idle:
            i = self.anim_idle
            st = combine(st, presets.IDLE[i["preset"]](t, unit.order, i.get("params", {})), w=pin)
        o = self.anim_out
        if o:
            ease = easing.get(o.get("easing", "inCubic"))
            t0 = o["at"] + unit.order * o.get("stagger", 0)
            q = min(1.0, max(0.0, (t - t0) / o.get("duration", 0.4)))
            if q > 0: st = combine(st, presets.ENTER[o["preset"]](1 - ease(q), o.get("params", {})))
        return st

class Scene:
    def __init__(self, spec):
        self.spec = spec; self.w, self.h = spec["width"], spec["height"]
        self.fps = spec.get("fps", 30); self.duration = spec["duration"]
        self.layers = [Layer(l, spec) for l in spec["layers"]]

    @property
    def frames(self): return round(self.duration * self.fps)

    def render(self, t):
        from .graphics import place
        canvas = Image.new("RGBA", (self.w, self.h))
        for layer in self.layers:
            for u in layer.units: place(canvas, u.sprite, layer.state(u, t))
        return canvas
