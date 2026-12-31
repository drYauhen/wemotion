"""Looks: the visual design of lyric plates, kept apart from motion (how they move) and layout (where they stand).

A look is one YAML file. It has three levels:

    tokens   palette (named colors) and fonts by role (body, hero…)
    roles    what kind of word it is (body, hero, backing) -> font, sizes, plate recipe
    plates   recipes: a fixed vocabulary of parts (shape, fill, text, shadow, dots, grain), each with params

A look can extend another one and change only what differs (`extends: Paper Pop`). Dicts merge deeply,
lists and plain values replace. Unknown keys are ignored, so a look written for a newer WeMotion still loads.

Where looks live (first match wins): the user's library (`$WEMOTION_LOOKS`, default
~/Documents/WeMotion Projects/Looks) then the built-in ones in motion/looks/. A lyrics layer picks one with
`look: Paper Pop`, or `look: {extends: Paper Pop, palette: {...}}` for changes that stay in the project.
"""
import copy
import glob
import json
import math
import os
from functools import lru_cache

import numpy as np
import yaml
from PIL import Image, ImageDraw

from .graphics import load_font, font_exists, rgba

BUILTIN = os.path.join(os.path.dirname(__file__), "looks")
DEFAULT = "Paper Pop"
SS = 2   # plates are drawn at 2x and scaled down: smooth edges without a vector renderer

# what each part of a plate recipe takes (for the editor and for agents)
SCHEMA = {
    "shape": {"kind": "rounded | rect | oval | cut (hand-cut block, uneven edges) | none", "rough": "cut: how uneven, px", "radius": "corner radius, px (rounded)",
              "pad": "[x, y] space around the text, px", "line": "box height as a multiple of the font size"},
    "fill": "color of the plate: a palette name, a hex color, or 'pair' (the background of the word's color pair)",
    "text": {"color": "palette name, hex or 'pair' (the text color of the pair)", "stroke": "outline width, px",
             "stroke_color": "outline color", "bands": "list of colors from the top down: the letters are striped with them, `color` is not used"},
    "bands": {"where": "edges (stripes along the upper and the lower edge of the plate) | under (stripes under the word, for shape none)",
              "width": "of one stripe, part of the font size", "colors": "list, from the outside in",
              "by_fill": "{fill color: [colors]}: other stripes on plates of that color"},
    "shadow": {"dx": "px", "dy": "px", "color": "hex", "alpha": "0..1"},
    "dots": {"step": "grid step, px", "r": "dot radius, px", "color": "palette name or hex", "alpha": "0..1",
             "skip_on": "list of fill colors that get no dots"},
    "outline": {"width": "px", "color": "palette name or hex: a line around the plate"},
    "wings": {"art": "print art name (motion/art.py)", "width": "wing length as a multiple of the plate height",
              "angle": "how far up the open wings point, degrees", "color": "light ink", "line": "dark ink"},
    "grain": {"amount": "paper noise 0..1", "seed": "noise pattern"},
    "role": {"font": "a key of fonts", "size": "px", "small": "px in small sections", "plate": "a key of plates",
             "pairs": "optional own [plate, text] color pairs for this role (else the shared colors.cycle)",
             "fallback": "a role to draw like when this one has no plate"},
}


def user_dir():
    return os.environ.get("WEMOTION_LOOKS") or os.path.expanduser("~/Documents/WeMotion Projects/Looks")


def _files():
    """name -> (path, builtin), user looks override built-in ones of the same name."""
    out = {}
    for d, builtin in ((BUILTIN, True), (user_dir(), False)):
        for p in sorted(glob.glob(os.path.join(d, "*.yaml"))):
            try:
                with open(p) as f: name = (yaml.safe_load(f) or {}).get("name")
            except Exception:
                name = None
            out[name or os.path.splitext(os.path.basename(p))[0]] = (p, builtin)
    return out


def merge(a, b):
    """Deep merge: dicts merge, everything else from b replaces a."""
    if not isinstance(a, dict) or not isinstance(b, dict): return copy.deepcopy(b)
    out = dict(a)
    for k, v in b.items():
        out[k] = merge(a[k], v) if k in a and isinstance(a[k], dict) and isinstance(v, dict) else copy.deepcopy(v)
    return out


def _raw(name):
    files = _files()
    if name not in files: raise KeyError(f"look not found: {name}")
    with open(files[name][0]) as f: return yaml.safe_load(f) or {}


def resolve(spec=None, _seen=()):
    """A look name or an inline dict ({extends: name, ...changes}) -> the full look dict."""
    if spec is None: spec = DEFAULT
    if isinstance(spec, str): spec = _raw(spec)
    base = spec.get("extends")
    if base:
        if base in _seen: raise ValueError(f"look extends itself: {' -> '.join(_seen + (base,))}")
        out = merge(resolve(base, _seen + (base,)), {k: v for k, v in spec.items() if k != "extends"})
    else:
        out = copy.deepcopy(spec)
    # plates can extend other plates of the same look
    plates = out.get("plates", {})
    def plate(n, seen=()):
        p = plates.get(n, {})
        if p.get("extends") and p["extends"] not in seen:
            return merge(plate(p["extends"], seen + (n,)), {k: v for k, v in p.items() if k != "extends"})
        return p
    out["plates"] = {n: plate(n) for n in plates}
    return out


def listing():
    """All looks: name, description, what it extends, file, built-in or not."""
    out = []
    for name, (path, builtin) in sorted(_files().items(), key=lambda kv: (not kv[1][1], kv[0].lower())):
        try:
            with open(path) as f: d = yaml.safe_load(f) or {}
        except Exception as e:
            d = {"description": f"cannot read: {e}"}
        out.append({"name": name, "description": d.get("description", ""), "extends": d.get("extends"),
                    "path": path, "builtin": builtin})
    return out


def create(name, extends=DEFAULT, copy_all=False):
    """A new look in the user library: a few lines that extend another look, or a full copy of it."""
    os.makedirs(user_dir(), exist_ok=True)
    if name in _files(): raise ValueError(f"a look named {name} already exists")
    if copy_all:
        d = resolve(extends); d.pop("extends", None)
        d = {"name": name, "description": f"Copy of {extends}.", **{k: v for k, v in d.items() if k not in ("name", "description")}}
    else:
        d = {"name": name, "extends": extends, "description": f"Based on {extends}. Change only what differs."}
    safe = "".join(c if c.isalnum() or c in " -_" else "_" for c in name).strip() or "Look"
    path = os.path.join(user_dir(), safe + ".yaml")
    with open(path, "w") as f:
        yaml.safe_dump(d, f, sort_keys=False, allow_unicode=True, width=110)
    return path


# ---------- drawing ----------

def color(look, c, pair=None, which=0):
    """A palette name, a hex color or 'pair' -> RGBA tuple."""
    if c in (None, "pair"):
        c = pair[which] if pair else "#000000"
    c = look.get("palette", {}).get(c, c)
    return rgba(c)


@lru_cache(None)
def font_name(names):
    for n in names:
        if font_exists(n): return n
    return "Arial Black"


def role_font(look, role, size):
    names = look.get("fonts", {}).get(look["roles"][role].get("font", "body"), ["Arial Black"])
    if isinstance(names, str): names = [names]
    return load_font(font_name(tuple(names)), size)


@lru_cache(None)
def _grain(w, h, seed=7, amount=0.10):
    g = (np.random.default_rng(seed).random((h, w)) * 255 * amount).astype(np.uint8)
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0)); img.putalpha(Image.fromarray(g)); return img


def _dots(w, h, step, r, col):
    img = Image.new("RGBA", (w, h)); d = ImageDraw.Draw(img)
    for gy in range(0, h + step, step):
        for gx in range(-step, w + step, step):
            x = gx + (gy // step % 2) * step // 2
            d.ellipse((x - r, gy - r, x + r, gy + r), fill=col)
    return img


def plate(look, role, text, size, pair=None):
    """Draw one word as a plate of its role. -> (img, pivot, (box width, box height))"""
    role = base_role(look, role)
    key = json.dumps([look.get("palette"), look.get("fonts"), look["roles"][role],
                      look["plates"].get(look["roles"][role].get("plate"), {})], sort_keys=True)
    return _plate(key, text, size, tuple(pair) if pair else None)


@lru_cache(4096)
def _plate(key, text, size, pair):
    palette, fonts, role, rc = json.loads(key)
    look = {"palette": palette or {}, "fonts": fonts or {}, "roles": {"r": role}}
    font = role_font(look, "r", size * SS)
    shape = rc.get("shape") or {}
    kind = shape.get("kind", "rounded")
    padx, pady = shape.get("pad", [24, 16])
    tx = rc.get("text") or {}
    stroke = tx.get("stroke", 0)
    tw = font.getlength(text) / SS + 2 * stroke
    line = shape.get("line", 1.12)
    pw, ph = int(tw + 2 * padx), int(size * line + 2 * pady)
    bn = rc.get("bands") or {}
    fill_is = pair[0] if rc.get("fill", "pair") == "pair" and pair else rc.get("fill")
    stripes, bw, under = (bn.get("by_fill") or {}).get(fill_is) or bn.get("colors") or [], float(bn.get("width", 0.1)) * size, bn.get("where") == "under"
    ph += round(len(stripes) * bw * (1 if under else 2))
    sh = rc.get("shadow")
    sx, sy = (sh.get("dx", 0), sh.get("dy", 0)) if sh else (0, 0)
    ol = rc.get("outline") or {}
    o = 2 + (math.ceil(shape.get("rough", 5)) + 1 if kind == "cut" else 0) + math.ceil(ol.get("width", 0))   # transparent margin
    sw = int(stroke * SS); l, t, rr, b = font.getbbox(text, stroke_width=sw)
    o += math.ceil(max(0, (rr - l) / SS - pw, (b - t) / SS - ph) / 2)      # letters that lean out of a tight box
    W, H = int((pw + abs(sx) + 2 * o) * SS), int((ph + abs(sy) + 2 * o) * SS)
    ox, oy = o + max(-sx, 0), o + max(-sy, 0)          # where the box starts (room for a shadow to the left/top)
    box = (ox * SS, oy * SS, (ox + pw) * SS, (oy + ph) * SS)
    r = shape.get("radius", 14) * SS

    if kind == "cut":   # corners and a few points along the edges, each a little off (the same for the same word)
        from .rand import rng
        rnd = rng(shape.get("seed", 1), "cut", text, size); j = shape.get("rough", 5) * SS
        n = max(2, round(pw / 90))
        ring = [(i / n, 0) for i in range(n)] + [(1, 0), (1, 0.5)] + [(1 - i / n, 1) for i in range(n)] + [(0, 1), (0, 0.5)]
        cut = [(x, y, rnd.uniform(-j, j) if x in (0, 1) else rnd.uniform(-3, 3) * SS, rnd.uniform(-j, j) * 0.8) for x, y in ring]

    def draw_shape(d, b, fill):
        if kind == "oval": d.ellipse(b, fill=fill)
        elif kind == "rounded": d.rounded_rectangle(b, r, fill=fill)
        elif kind == "rect": d.rectangle(b, fill=fill)
        elif kind == "cut": d.polygon([(b[0] + x * (b[2] - b[0]) + dx, b[1] + y * (b[3] - b[1]) + dy) for x, y, dx, dy in cut], fill=fill)

    img = Image.new("RGBA", (W, H))
    if kind != "none":
        if sh:
            s = Image.new("RGBA", (W, H))
            col = rgba(sh.get("color", "#140F0D")); col = col[:3] + (int(255 * sh.get("alpha", 0.38)),)
            draw_shape(ImageDraw.Draw(s), (box[0] + sx * SS, box[1] + sy * SS, box[2] + sx * SS, box[3] + sy * SS), col)
            img.alpha_composite(s)
        mask = Image.new("L", (W, H)); draw_shape(ImageDraw.Draw(mask), box, 255)
        if ol.get("width"):
            import cv2   # the same as Pillow's MaxFilter, many times faster on wide outlines
            k = int(ol["width"] * SS) * 2 + 1
            edge = Image.fromarray(cv2.dilate(np.asarray(mask), np.ones((k, k), np.uint8)))
            line = Image.new("RGBA", (W, H), color(look, ol.get("color", "#FFFFFF"))); line.putalpha(edge); img.alpha_composite(line)
        fill_name = rc.get("fill", "pair")
        fill_key = pair[0] if fill_name == "pair" and pair else fill_name
        card = Image.new("RGBA", (W, H), color(look, fill_name, pair, 0))
        dots = rc.get("dots")
        if dots and fill_key not in (dots.get("skip_on") or []):
            dc = color(look, dots.get("color", "#FFFFFF")); dc = dc[:3] + (int(255 * dots.get("alpha", 0.16)),)
            card.alpha_composite(_dots(W, H, int(dots.get("step", 44) * SS), int(dots.get("r", 9) * SS), dc))
        gr = rc.get("grain")
        if gr: card.alpha_composite(_grain(W, H, gr.get("seed", 7), gr.get("amount", 0.10)))
        if not under:
            cd = ImageDraw.Draw(card)
            for i in reversed(range(len(stripes))):      # the outer one last, over the others
                for a, b in ((box[1], box[1] + (i + 1) * bw * SS), (box[3] - (i + 1) * bw * SS, box[3])): cd.rectangle((0, a, W, b), fill=color(look, stripes[i]))
        card.putalpha(mask)
        img.alpha_composite(card)
    d = ImageDraw.Draw(img)
    cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
    if bn or tx.get("bands"):      # words with stripes stand on one line, whatever letters they have: the stripes have to meet
        cap = font.getbbox("H", anchor="ls"); high = cap[3] - cap[1]; base = cy - (len(stripes) * bw * SS / 2 if under else 0) + high / 2; at = (cx - (rr - l) / 2 - l, base)
        ink = color(look, tx.get("color", "pair"), pair, 1)
        if under and stripes:
            for i, c in enumerate(stripes): d.rectangle((box[0] + padx * SS, base + (0.12 * size + i * bw) * SS, box[2] - padx * SS, base + (0.12 * size + (i + 1) * bw) * SS), fill=color(look, c))
        if tx.get("bands"):
            sheet, n = Image.new("RGBA", (W, H)), len(tx["bands"]); sd = ImageDraw.Draw(sheet)
            for i, c in enumerate(tx["bands"]): sd.rectangle((0, 0 if i == 0 else base - high + high * i / n, W, H), fill=color(look, c))
            letters = Image.new("L", (W, H)); ImageDraw.Draw(letters).text(at, text, font=font, fill=255, anchor="ls"); sheet.putalpha(letters); img.alpha_composite(sheet)
        else: d.text(at, text, font=font, fill=ink, anchor="ls", stroke_width=sw, stroke_fill=color(look, tx.get("stroke_color", "#000000")) if sw else None)
    else:
        d.text((cx - (rr - l) / 2 - l, cy - (b - t) / 2 - t), text, font=font, fill=color(look, tx.get("color", "pair"), pair, 1),
               stroke_width=sw, stroke_fill=color(look, tx.get("stroke_color", "#000000")) if sw else None)
    img = img.resize((W // SS, H // SS), Image.LANCZOS)
    return img, (ox + pw / 2, oy + ph / 2), (pw, ph)


def wing(look, role, plate_h):
    """The open right wing of a role whose plate recipe has `wings:` -> (img, img mirrored, angle), or None."""
    from . import art
    r = look["roles"][base_role(look, role)]
    w = look.get("plates", {}).get(r.get("plate"), {}).get("wings")
    if not w: return None
    path, _ = art.find(w.get("art", "wing"))
    if not path: return None
    light, dark = ("#%02X%02X%02X" % color(look, w.get(k, d))[:3] for k, d in (("color", "#FFFFFF"), ("line", "#000000")))
    width = round(plate_h * w.get("width", 2.4))
    return art.tinted(path, width, light, dark), art.tinted(path, width, light, dark, True), w.get("angle", 28)


# Roles are an open list. A project may cast words to any role name; a look draws the roles it knows and the rest
# fall back: first the role's own `fallback:` in the look, then these defaults, then body.
CORE_ROLES = ["body", "hero", "backing"]
FALLBACK = {"name": "hero", "accent": "hero", "title": "hero", "shout": "hero", "winged": "hero", "whisper": "body", "backing_loud": "backing"}


def base_role(look, role, _seen=()):
    """The role of the look that draws `role`: itself if the look has it, else along the fallback chain."""
    roles = look.get("roles", {})
    if role in roles and not roles[role].get("fallback"): return role
    nxt = (roles.get(role) or {}).get("fallback") or FALLBACK.get(role) or "body"
    if role in roles and roles[role].get("plate"): return role
    if nxt == role or nxt in _seen: return "body" if "body" in roles else next(iter(roles))
    return base_role(look, nxt, _seen + (role,))


def is_kind_of(look, role, target):
    """True when role is target or falls back to it (e.g. a 'name' word behaves like a hero in layouts)."""
    seen, r = set(), role
    while r not in seen:
        if r == target: return True
        seen.add(r)
        r = (look.get("roles", {}).get(r) or {}).get("fallback") or FALLBACK.get(r) or ("body" if r != "body" else None)
        if r is None: break
    return False


def size_of(look, role, variant=None):
    r = look["roles"][base_role(look, role)]
    return r.get(variant, r.get("size", 80)) if variant else r.get("size", 80)


def pairs(look, soft=False):
    c = look.get("colors", {})
    return [tuple(p) for p in (c.get("soft") if soft else c.get("cycle")) or [["ink", "cream"]]]


# ---------- sample sheet ----------

SAMPLE = {"body": ["I", "trip", "like", "when", "answer"], "hero": ["Cinderella", "angel"],
          "backing": ["You always knew!"]}


def sample(spec=None, width=1400, k=0.6):
    """A picture of a look: each role as a row of plates on sample words (color pairs in turn), then soft pairs.
    k scales the plates down so a whole look fits on a card."""
    look = resolve(spec)
    bg = rgba(look.get("sample_bg", "#C9CDD2"))
    ps, rows = pairs(look), []
    for role in look.get("roles", {}):
        words = (look.get("sample_words") or {}).get(role) or SAMPLE.get(role) or ["Sample"]
        rows.append([plate(look, role, w, round(size_of(look, role) * k), ps[i % len(ps)]) for i, w in enumerate(words)])
    if look.get("colors", {}).get("soft") and "body" in look.get("roles", {}):
        sp = pairs(look, soft=True)
        rows.append([plate(look, "body", w, round(size_of(look, "body", "small") * k), sp[i % len(sp)])
                     for i, w in enumerate(["soft", "bridge", "words"])])
    pad, gap = round(40 * k), round(16 * k)
    placed, y, x, row_h = [], pad, pad, 0
    for row in rows:
        for img, _, _ in row:
            if x + img.width > width - pad and x > pad:
                y += row_h + gap; x, row_h = pad, 0
            placed.append((img, x, y)); x += img.width + gap; row_h = max(row_h, img.height)
        y += row_h + gap; x, row_h = pad, 0
    sheet = Image.new("RGBA", (width, y + pad - gap), bg)
    for img, x, yy in placed: sheet.alpha_composite(img, (x, yy))
    return sheet
