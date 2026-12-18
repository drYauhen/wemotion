"""The `lyrics` layer: a generator that turns the project's song data into ordinary units.

Every sung word becomes a paper plate (one sprite) that pops in when it is sung, bobs on the beat and leaves in the
style of its section. Lines are groups (a verse line is tilted as a whole). Backing vocals become oval stickers.
The compositor learns nothing new: units carry cues, reactions and a group.

    - type: lyrics
      seed: 7
      hero: [angel, saint, trouble]        # words drawn bigger, in the hero font, with dots
      stair_words: [perfect]               # a line with 2+ of these becomes a staircase that slams down
      font: [Bowlby One, Arial Black]      # first one found is used
      hero_font: [Shrikhand, Georgia Bold Italic]
      sections:                            # by section kind; overrides the defaults below
        verse: {angle: 7, y: 690, small: true, exit: knock}
        bridge: {soft: true, enter: fade_up, exit: float, beat: false, y: 520}
      title: {text: "Perfect, Perfect, Perfect", intro: [1.2, 10.9], outro: [207.6, 219.0], sticker: We Sang}
      lines:   {L14: {...}}                # per line overrides (stable ids from the song data)
      words:   {L24.W6: {hero: true}}      # per word overrides
"""
import math
from functools import lru_cache
import numpy as np
from PIL import Image, ImageDraw
from . import presets
from .presets import P
from .graphics import Sprite, load_font, font_exists, rgba
from .rand import rng

PALETTE = {"orange": "#E2642B", "mustard": "#D9A23A", "cream": "#F1E6CF", "ink": "#2A2626"}
CYCLE = [("orange", "cream"), ("cream", "ink"), ("mustard", "ink"), ("ink", "cream")]
SOFT = [("cream", "ink"), ("ink", "cream")]

SECTION_DEFAULTS = {
    "default": {"y": 560, "alt": 85, "angle": 0, "small": False, "enter": "plate_pop", "exit": "knock", "beat": True,
                "soft": False, "maxw": 1680},
    "verse": {"y": 690, "angle": 7, "small": True, "exit": "knock", "maxw": 1500},
    "pre": {"exit": "fall"},
    "chorus": {"exit": "knock"},
    "bridge": {"y": 520, "alt": 0, "small": True, "soft": True, "enter": "fade_up", "exit": "float", "beat": False},
    "intro": {}, "outro": {}, "post": {}, "other": {},
}
CORNERS = [((1560, 200), 9), ((360, 220), -8), ((1540, 880), -6), ((380, 870), 7)]
SS = 2   # sprites are drawn at 2x and scaled down: smooth edges without a vector renderer


# ---------- sprites ----------

@lru_cache(None)
def _font_name(names):
    """The first installed font of a list (searching the disk once per list)."""
    for n in names:
        if font_exists(n): return n
    return "Arial Black"


def _font(names, size):
    return load_font(_font_name(tuple([names] if isinstance(names, str) else names)), size)


@lru_cache(None)
def _grain(w, h, seed=7):
    g = (np.random.default_rng(seed).random((h, w)) * 255 * 0.10).astype(np.uint8)
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0)); img.putalpha(Image.fromarray(g)); return img


def _dots(w, h, step, r, color):
    img = Image.new("RGBA", (w, h)); d = ImageDraw.Draw(img)
    for gy in range(0, h + step, step):
        for gx in range(-step, w + step, step):
            x = gx + (gy // step % 2) * step // 2
            d.ellipse((x - r, gy - r, x + r, gy + r), fill=color)
    return img


@lru_cache(4096)
def plate(text, fonts, size, bg, fg, hero, palette):
    """A paper plate: rounded card with a hard shadow, paper grain, polka dots on hero words. -> (img, pivot)"""
    pal = dict(palette)
    font = _font(list(fonts), size * SS)
    padx, pady = (32, 20) if hero else (24, 16)
    tw = font.getlength(text) / SS
    pw, ph = int(tw + 2 * padx), int(size * 1.12 + 2 * pady)
    sx, sy, r = 9, 11, (22 if hero else 14)
    W, H = (pw + sx + 2) * SS, (ph + sy + 2) * SS
    img = Image.new("RGBA", (W, H))
    shadow = Image.new("RGBA", (W, H)); ImageDraw.Draw(shadow).rounded_rectangle(
        (sx * SS, sy * SS, (sx + pw) * SS, (sy + ph) * SS), r * SS, fill=(20, 15, 13, 97))
    img.alpha_composite(shadow)
    mask = Image.new("L", (W, H)); ImageDraw.Draw(mask).rounded_rectangle((0, 0, pw * SS, ph * SS), r * SS, fill=255)
    card = Image.new("RGBA", (W, H), rgba(pal[bg]))
    card.alpha_composite(_grain(W, H))
    if hero and bg != "ink":
        card.alpha_composite(_dots(W, H, 44 * SS, 9 * SS, (255, 255, 255, 41)))
    card.putalpha(mask)
    img.alpha_composite(card)
    d = ImageDraw.Draw(img)
    l, t, rr, b = font.getbbox(text)
    d.text(((pw * SS - (rr - l)) / 2 - l, (ph * SS - (b - t)) / 2 - t), text, font=font, fill=rgba(pal[fg]))
    img = img.resize((W // SS, H // SS), Image.LANCZOS)
    return img, (pw / 2, ph / 2), (pw, ph)


@lru_cache(512)
def sticker(text, fonts, size, palette):
    """An oval polka-dot sticker for backing vocals. -> (img, pivot)"""
    pal = dict(palette)
    font = _font(list(fonts), size * SS)
    tw = font.getlength(text) / SS
    rx, ry = tw / 2 + 50, size * 0.95 + 26
    sx, sy = 10, 12
    W, H = int((2 * rx + sx + 4) * SS), int((2 * ry + sy + 4) * SS)
    img = Image.new("RGBA", (W, H))
    box = (2 * SS, 2 * SS, int((2 + 2 * rx) * SS), int((2 + 2 * ry) * SS))
    sh = Image.new("RGBA", (W, H)); ImageDraw.Draw(sh).ellipse(tuple(v + o * SS for v, o in zip(box, (sx, sy, sx, sy))),
                                                               fill=(20, 15, 13, 97))
    img.alpha_composite(sh)
    mask = Image.new("L", (W, H)); ImageDraw.Draw(mask).ellipse(box, fill=255)
    card = Image.new("RGBA", (W, H), rgba(pal["orange"]))
    card.alpha_composite(_dots(W, H, 38 * SS, 8 * SS, rgba(pal["cream"], 77)))
    card.alpha_composite(_grain(W, H))
    card.putalpha(mask); img.alpha_composite(card)
    d = ImageDraw.Draw(img)
    l, t, rr, b = font.getbbox(text, stroke_width=5 * SS)
    cx, cy = (2 + rx) * SS, (2 + ry) * SS
    d.text((cx - (rr - l) / 2 - l, cy - (b - t) / 2 - t), text, font=font, fill=rgba(pal["cream"]),
           stroke_width=5 * SS, stroke_fill=rgba(pal["ink"]))
    img = img.resize((W // SS, H // SS), Image.LANCZOS)
    return img, (2 + rx, 2 + ry)


# ---------- motion presets used by lyrics ----------

def _spring(t, k, d): return 0.0 if t <= 0 else 1 - math.exp(-d * t) * math.cos(k * t)
def _clamp(x, a=0.0, b=1.0): return min(max(x, a), b)


@presets.enter("plate_pop", easing="linear", params={
    "dur": P(0.8, 0.2, 3.0, "length of the move (set to the duration)", "s"),
    "spin": P(0.0, -45, 45, "turn while it lands", "deg"), "lift": P(50, 0, 300, "drops in from this high", "px"),
    "stiffness": P(20.0, 5, 40, "spring speed"), "damping": P(7.5, 1, 20, "spring damping")})
def plate_pop(p, k, ctx=None):
    """Pops in on a spring, turning a little and dropping into place (a paper plate)."""
    d = p * k.get("dur", 0.8)
    s = max(_spring(d, k.get("stiffness", 20.0), k.get("damping", 7.5)), 0.0)
    return {"sx": s, "sy": s, "rot": (1 - _clamp(d / 0.3)) * k.get("spin", 0.0),
            "y": -(1 - _clamp(d / 0.25)) * k.get("lift", 50)}


@presets.enter("fade_up", easing="linear", params={"dur": P(0.6, 0.1, 3, "length (set to the duration)", "s"),
                                                   "rise": P(40, 0, 300, "comes up from this low", "px")})
def fade_up(p, k, ctx=None):
    """Calm: fades in, grows a little and rises into place."""
    d = p * k.get("dur", 0.6); e = 1 - (1 - _clamp(d / 0.45)) ** 3
    s = 0.85 + 0.15 * e
    return {"opacity": e, "sx": s, "sy": s, "y": (1 - e) * k.get("rise", 40)}


@presets.enter("slam", easing="linear", params={"dur": P(0.22, 0.05, 1, "fall time (set to the duration)", "s"),
                                                "height": P(700, 0, 2000, "falls from this high", "px"),
                                                "tilt": P(25, -90, 90, "turn while falling", "deg")})
def slam(p, k, ctx=None):
    """Falls from above with gravity and hits hard (pair it with a jolt reaction at the landing)."""
    q = _clamp(p)
    return {"y": -(1 - q * q) * k.get("height", 700), "rot": -(1 - q) * k.get("tilt", 25)}


@presets.enter("sticker_pop", easing="linear", params={"dur": P(0.6, 0.1, 2, "length", "s")})
def sticker_pop(p, k, ctx=None):
    """A sticker slaps on: overshooting scale and a wobble."""
    d = p * k.get("dur", 0.6); x = _clamp(d / 0.35) - 1; s = 2.6
    sc = x * x * ((s + 1) * x + s) + 1
    return {"sx": sc, "sy": sc, "rot": 10 * math.sin(d * 14) * math.exp(-d * 4)}


@presets.idle("beat_bob", params={"amp": P(1.0, 0, 4, "strength"), "strong": P(0.045, 0, 0.2, "kick on strong beats"),
                                  "weak": P(0.02, 0, 0.2, "kick on weak beats"), "decay": P(0.09, 0.02, 0.5, "kick length", "s")})
def beat_bob(t, i, k, ctx=None):
    """Kicks a little on every beat of the project's music (stronger on downbeats). Needs `music:` with beats."""
    clock = getattr(ctx, "clock", None)
    if not clock: return {}
    dt, strong = clock.since_beat(t)
    if dt is None: return {}
    s = 1 + k.get("amp", 1.0) * (k.get("strong", 0.045) if strong else k.get("weak", 0.02)) * math.exp(-dt / k.get("decay", 0.09))
    return {"sx": s, "sy": s}


@presets.react("knock", params={"vx": P(700, 0, 3000, "sideways speed", "px/s"), "ax": P(2600, 0, 8000, "sideways pull", "px/s²"),
                                "vy": P(-300, -2000, 2000, "upward kick (negative = up)", "px/s"),
                                "g": P(2200, 0, 8000, "gravity", "px/s²"), "spin": P(160, -720, 720, "spin", "deg/s")})
def knock(dt, k, ctx=None):
    """Knocked off to the left by the next line and falls (inside a tilted line it slides down the slope)."""
    return {"x": -(k.get("ax", 2600) * dt * dt + k.get("vx", 700) * dt), "y": k.get("g", 2200) * dt * dt + k.get("vy", -300) * dt,
            "rot": k.get("spin", 160) * dt}


@presets.react("fall", params={"g": P(2600, 0, 8000, "gravity", "px/s²"), "spin": P(0, -200, 200, "spin", "deg/s")})
def fall(dt, k, ctx=None):
    """Drops straight down."""
    return {"y": k.get("g", 2600) * dt * dt, "rot": k.get("spin", 0) * dt}


@presets.react("float", params={"speed": P(220, 0, 1000, "rise speed", "px/s"), "fade": P(0.5, 0.05, 3, "fade time", "s")})
def float_away(dt, k, ctx=None):
    """Floats up and fades (calm exits)."""
    return {"y": -k.get("speed", 220) * dt, "opacity": max(0.0, 1 - dt / k.get("fade", 0.5))}


@presets.react("fade_out", params={"time": P(0.6, 0.05, 5, "fade time", "s")})
def fade_out(dt, k, ctx=None):
    """Fades away where it is."""
    return {"opacity": max(0.0, 1 - dt / k.get("time", 0.6))}


# ---------- building ----------

def _core(text):
    return text.strip(",.!?;:\"“”()").lower().replace("’", "'")


def _clean_words(words):
    """Words without times (a lone dash) are glued to the word before them."""
    out = []
    for w in words:
        if "start_s" not in w or "end_s" not in w:
            if out: out[-1] = dict(out[-1], text=out[-1]["text"] + " " + w["text"])
            continue
        out.append(dict(w))
    return out


def _merge(*ds):
    out = {}
    for d in ds:
        if d: out.update(d)
    return out


def build(layer, s, scene):
    from .scene import Unit, Group
    song = scene.get("_song")
    if not song:
        scene.setdefault("_warnings", []).append("lyrics layer: the project has no song data (music: song:)")
        return []
    seed = s.get("seed", 1)
    pal = _merge(PALETTE, s.get("palette"))
    palette = tuple(sorted(pal.items()))
    fonts = tuple(s.get("font") or ["Bowlby One", "BowlbyOne-Regular", "Arial Black"])
    hero_fonts = tuple(s.get("hero_font") or ["Shrikhand", "Shrikhand-Regular", "Georgia Bold Italic"])
    heroes = set(_core(h) for h in s.get("hero", []))
    stair = set(_core(h) for h in s.get("stair_words", []))
    sec_cfg = s.get("sections") or {}
    line_over = s.get("lines") or {}
    word_over = s.get("words") or {}
    kinds = {sec["name"]: sec["kind"] for sec in song.get("sections", [])}
    W = scene["width"]

    def cfg(kind, line_id=None):
        return _merge(SECTION_DEFAULTS["default"], SECTION_DEFAULTS.get(kind), sec_cfg.get("default"), sec_cfg.get(kind),
                      line_over.get(line_id) if line_id else None)

    # lines with times
    lines = []
    for L in song.get("lines", []):
        ws = _clean_words(L.get("words", []))
        if not ws: continue
        lines.append(dict(L, words=ws, start=ws[0]["start_s"], end=ws[-1]["end_s"], sec=kinds.get(L.get("section"), "other")))
    t_cfg = s.get("title") or {}
    if t_cfg.get("text"):
        step = t_cfg.get("step", 0.7)
        for key in ("intro", "outro"):
            if key not in t_cfg: continue
            a, b = t_cfg[key]
            ws = [{"id": f"T{key}.W{i + 1}", "text": tx, "core": _core(tx), "start_s": a + i * step, "end_s": a + i * step + 0.4}
                  for i, tx in enumerate(t_cfg["text"].split())]
            lines.append({"id": f"T{key}", "kind": "lead", "words": ws, "start": a, "end": ws[-1]["end_s"], "sec": "title",
                          "out_fixed": b, "fade": key == "outro", "stair": True})
            if t_cfg.get("sticker"):
                lines.append({"id": f"T{key}S", "kind": "backing", "text": t_cfg["sticker"], "words": ws[:1], "start": a + 2.2,
                              "end": a + 2.6, "sec": "title", "out_fixed": b - 0.3, "pos": ((1560, 900), 6), "big": True,
                              "fade": key == "outro"})
    lines.sort(key=lambda L: L["start"])
    leads = [L for L in lines if L["kind"] == "lead"]
    for i, L in enumerate(leads):
        nxt = leads[i + 1]["start"] if i + 1 < len(leads) else L["end"] + 2.8
        L["out"] = L.get("out_fixed", min(nxt, L["end"] + 2.8))
    units, ci, bi = [], 0, 0

    for k, L in enumerate(leads):
        c = cfg(L["sec"], L["id"]) if L["sec"] != "title" else _merge(SECTION_DEFAULTS["default"], {"exit": "knock"})
        soft = c.get("soft")
        cores = [w.get("core") or _core(w["text"]) for w in L["words"]]
        is_stair = L.get("stair") or (stair and sum(1 for x in cores if x in stair) >= 2)
        items = []
        for wi, w in enumerate(L["words"]):
            wo = word_over.get(w["id"], {})
            core = cores[wi]
            hero = wo.get("hero", core in heroes or (is_stair and (core in stair or L["sec"] == "title")))
            small = c.get("small")
            size = (112 if hero else 74) if small else (132 if hero else 88)
            bg, fg = (SOFT[ci % 2] if soft else CYCLE[ci % len(CYCLE)]); ci += 1
            bg, fg = wo.get("bg", bg), wo.get("fg", fg)
            img, pv, (pw, ph) = plate(w["text"], hero_fonts if hero else fonts, size, bg, fg, hero, palette)
            r = rng(seed, w["id"])
            items.append({"w": w, "img": img, "pv": pv, "pw": pw, "ph": ph, "hero": hero, "core": core,
                          "rot": r.uniform(-4, 4), "spin": r.uniform(-18, 18), "drop": r.uniform(0.0, 0.10)})
        # layout
        if is_stair:
            steps = [it for it in items if it["hero"]] or items
            others = [it for it in items if it not in steps]
            x0, y0 = 330, (330 if others else 260); px = 230
            for j, it in enumerate(steps):
                it["x"], it["y"] = x0 + j * 330, y0 + j * 175; it["rot"] = [7, -3, 2][j % 3]
            for it in others:
                it["x"], it["y"] = px, 150; px += it["pw"] + 18
            angle, cx, cy = 0, W / 2, 540
        else:
            maxw = c.get("maxw", 1680)
            rows, row, rw = [], [], 0
            for it in items:
                if row and rw + it["pw"] + 16 > maxw: rows.append(row); row, rw = [], 0
                row.append(it); rw += it["pw"] + 16
            rows.append(row)
            rh = max(it["ph"] for it in items) + 20
            cy = c["y"] + (c.get("alt", 0) if k % 2 else -c.get("alt", 0))
            y = cy - rh * len(rows) / 2
            for r_i, row in enumerate(rows):
                tot = sum(it["pw"] for it in row) + 16 * (len(row) - 1)
                x = (W - tot) / 2 + ((r_i * 60 - 30) if c.get("angle") and len(rows) > 1 else 0)
                for it in row:
                    it["x"], it["y"] = x, y + (rh - it["ph"]) / 2; x += it["pw"] + 16
                y += rh
            angle, cx = c.get("angle", 0), W / 2
        group = Group((cx, cy), rest={"rot": angle}) if angle else None
        out = L["out"] - 0.05
        landings = []
        for idx, it in enumerate(items):
            w = it["w"]; t_in = w["start_s"] - 0.07
            anims, reactions = {}, []
            if is_stair and it["hero"]:
                anims["in"] = {"preset": "slam", "duration": 0.22, "params": {"dur": 0.22}}
                reactions.append((t_in + 0.22, "jolt", {"amp": 0.18, "decay": 10}))
                landings.append((t_in + 0.22, it))
            elif c.get("enter") == "fade_up":
                anims["in"] = {"preset": "fade_up", "duration": 0.6, "params": {"dur": 0.6}}
            else:
                anims["in"] = {"preset": "plate_pop", "duration": 0.8, "params": {"dur": 0.8, "spin": it["spin"]}}
            anims["idle"] = {"preset": "beat_bob"} if c.get("beat", True) else {}
            if L.get("fade"):
                reactions.append((out, "fade_out", {"time": 0.6}))
            elif c["exit"] == "fall":
                reactions.append((out + it["drop"], "fall", {"spin": it["spin"] * 3}))
            elif c["exit"] == "float":
                reactions.append((out + 0.04 * idx, "float", {}))
            elif c["exit"] in presets.REACT and c["exit"] != "knock":
                reactions.append((out + 0.035 * idx, c["exit"], c.get("exit_params") or {}))
            else:
                reactions.append((out + 0.035 * idx, "knock", c.get("exit_params") or {}))
            it["reactions"] = reactions
            sp = Sprite(it["img"], it["pv"], (it["x"] + it["pw"] / 2, it["y"] + it["ph"] / 2))
            u = Unit(sp, idx, anims, cues={"in": t_in, "show": t_in - 0.05, "gone": L["out"] + 1.4},
                     reactions=reactions, group=group, uid=w["id"])
            u.rest_rot = it["rot"]
            units.append(u)
        # each landing shakes the plates that landed before it
        for t_land, it in landings:
            for t0, other in landings:
                if t0 < t_land: other["reactions"].append((t_land, "shake", {"amp": 14, "tilt": 3}))

    for L in lines:
        if L["kind"] == "lead": continue
        text = L.get("text") or " ".join(w["text"] for w in L["words"])
        text = text.strip().strip("()")
        t0 = L["start"]; t_out = L.get("out_fixed", t0 + 2.4)
        big = 72 if L.get("big") else 50
        if _core(text).count("perfect") >= 3 or text.lower().count("perfect") >= 3:
            spots = [((360, 190), 8), ((960, 130), -5), ((1570, 200), -9)]
            for j, (pos, rot) in enumerate(spots):
                units.append(_badge("Perfect!", hero_fonts, 64, palette, pos, rot, t0 + j * 0.28, t_out, f"{L['id']}.S{j}",
                                    L.get("fade")))
            continue
        pos, rot = L.get("pos") or CORNERS[bi % 4]
        if not L.get("pos"): bi += 1
        units.append(_badge(text, hero_fonts, big, palette, pos, rot, t0, t_out, L["id"], L.get("fade")))

    # static tilt of each plate as its rest rotation (part of the layout, shown in the editor too)
    for u in units:
        if getattr(u, "rest_rot", 0):
            u.sprite = _Tilted(u.sprite, u.rest_rot)
    return units


def _badge(text, fonts, size, palette, pos, rot, t_in, t_out, uid, fade):
    from .scene import Unit
    img, pv = sticker(text, fonts, size, palette)
    anims = {"in": {"preset": "sticker_pop", "duration": 0.6, "params": {"dur": 0.6}}, "idle": {"preset": "beat_bob"}}
    reactions = [(t_out, "fade_out", {"time": 0.6})] if fade else []
    if not fade: anims["out"] = {"preset": "pop", "duration": 0.35, "easing": "linear"}
    u = Unit(Sprite(img, pv, pos), 0, anims, cues={"in": t_in, "out": t_out, "show": t_in - 0.05, "gone": t_out + 0.7},
             reactions=reactions, uid=uid)
    u.rest_rot = rot
    return u


class _Tilted(Sprite):
    """A sprite drawn turned by a fixed angle (its rest pose). Rotated on first use, so units that a
    preview range never shows cost nothing."""
    def __init__(self, sp, deg):
        self._sp, self._deg, self.pos = sp, deg, sp.pos
        self._img = self._pivot = None

    def _make(self):
        sp, deg = self._sp, self._deg
        w, h = sp.img.size
        img = sp.img.rotate(deg, resample=Image.BICUBIC, expand=True)
        # where the pivot lands after rotating about the image center
        a = math.radians(deg); cx, cy = w / 2, h / 2
        dx, dy = sp.pivot[0] - cx, sp.pivot[1] - cy
        rx, ry = dx * math.cos(a) + dy * math.sin(a), -dx * math.sin(a) + dy * math.cos(a)
        self._img, self._pivot = img, (img.width / 2 + rx, img.height / 2 + ry)

    @property
    def img(self):
        if self._img is None: self._make()
        return self._img

    @property
    def pivot(self):
        if self._pivot is None: self._make()
        return self._pivot
