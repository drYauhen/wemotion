"""Zones: named rectangles of a slide where lyric lines stand, so the words leave the rest of the picture alone.

    - type: slide                              # part of a slide's content, like its layers; works in the project itself too
      zones:
        Left: {box: [0.02, 0.05, 0.45, 0.9]}               # x, y, width, height: fractions of the slide's canvas
        Titles: {box: [0.1, 0.84, 0.8, 0.13], size: 0.5}   # size = how large the plates are there, 1 = as usual
        panel 2: {size: 0.7}                               # every panel (motion/arrange.py) is a zone already: panel 1, panel 2...
      text_zone: Left                          # "lines go here": all of them, for as long as the slide is on screen

    - type: lyrics
      sections: {"Verse 1": {zone: Titles}}    # by kind (verse), name (Verse 1) or number of that name ("Chorus #2")
      lines: {L4: {zone: panel 1, size: 0.7}, L5: {zone: false}}      # false = as if the slide had no zones

The design decides (`text_zone`), a section or a line that names a zone wins. The slide of a line is the one that is on screen
in the middle of it; if that has no zone of the asked name, the line stands as usual. A line keeps its zone to its end and goes
with the slide. Rows break to the width of the zone, and the plates get smaller when they still do not fit.
Only plates know zones: scrolling lines, lines around a figure, titles and backing vocals stand where they always do."""
from . import looks

GAP = 14            # between plates, px
PAD = 0.04          # free at the edges of a zone, of its shorter side
SMALLEST = 0.15


def panel(n): return f"panel {n}"


def _size(o):
    v = o.get("size", 1.0)
    return min(max(float(v), 0.05), 5.0) if isinstance(v, (int, float)) else 1.0


def _box(o):
    b = o.get("box")
    return b if isinstance(b, (list, tuple)) and len(b) == 4 and all(isinstance(v, (int, float)) for v in b) and b[2] > 0 and b[3] > 0 else None


def rooms(spec, layers, place=(0.0, 0.0, 1.0), clock=0.0, span=(float("-inf"), float("inf"))):
    """The slides with zones that can be seen from a scene, those in front last: [{from, to, text, zones: {name: (x, y, w, h, size)}}]
    in pixels and time of the scene. place: where the slide's corner is and how large it is drawn, clock: when its time 0 is."""
    W, H = spec["width"], spec["height"]; x0, y0, k = place; own = {str(n): o for n, o in (spec.get("zones") or {}).items() if isinstance(o, dict)}
    slides = [l for l in layers if l.spec["type"] == "slide" and l.units]; zones = {}
    if isinstance(spec.get("panels"), dict):
        for i, l in enumerate((l for l in slides if l.spec.get("_box")), 1):
            (w, h), (cx, cy) = l.spec["_box"], l.spec["position"]
            zones[panel(i)] = (x0 + (cx - w / 2) * k, y0 + (cy - h / 2) * k, w * k, h * k, _size(own.get(panel(i), {})))
    for n, o in own.items():
        if b := _box(o): zones[n] = (x0 + b[0] * W * k, y0 + b[1] * H * k, b[2] * W * k, b[3] * H * k, _size(o))
    text = spec.get("text_zone")
    out = [{"from": span[0], "to": span[1], "text": str(text) if text else None, "zones": zones}] if zones else []
    for l in slides:
        s, inner = l.spec, l.units[0].sprite.scene
        if s.get("strip"): continue      # the same slide many times over
        z, sx, sy = float(s.get("scale", 1.0)), 0.0, 0.0; cx, cy = s.get("position", (W / 2, H / 2))
        if s.get("_box"):
            from .arrange import window
            z, (sx, sy, *_) = window(s, (inner.w, inner.h)); x, y = cx - s["_box"][0] / 2 - sx, cy - s["_box"][1] / 2 - sy
        else: x, y = cx - inner.w * z / 2, cy - inner.h * z / 2
        a = clock + l.start; b = clock + l.end if l.end is not None else span[1]
        seen = max(a, span[0]), min(b, span[1])
        if seen[1] > seen[0]: out += rooms(inner.spec, inner.layers, (x0 + x * k, y0 + y * k, z * k), a - float(s.get("from", 0.0)), seen)
    return out


def find(L, seen):
    """(the zone of a line, when its slide goes), or (None, None): it stands as usual."""
    want = L["cfg"].get("zone")
    if want is False or L["sec"] == "title": return None, None
    t = (L["start"] + min(L["end"], L["out"])) / 2
    for name in ([str(want)] if want not in (None, "", True) else []) + [None]:      # a name that is not here: where the slide says
        for r in reversed(seen):
            if r["from"] <= t < r["to"] and (z := r["zones"].get(name or r["text"])): return z, r["to"]
    return None, None


def names(seen): return {n for r in seen for n in r["zones"]}


def lay(look, L, items, zone):
    """Draws the plates at the size of the zone, smaller when they do not fit, and sets their places in even rows."""
    x0, y0, W, H, f = zone; pad = PAD * min(W, H); w, h = W - 2 * pad, H - 2 * pad

    def rows(f, w):
        out, row, wide = [], [], 0
        for it in items:
            if row and wide + it["pw"] * f > w: out.append(row); row, wide = [], 0
            row.append(it); wide += it["pw"] * f + GAP
        return out + [row]

    def high(rs, f): return sum(max(i["ph"] for i in r) * f + GAP for r in rs) - GAP
    widest = max(it["pw"] for it in items)
    while f > SMALLEST and (widest * f > w or high(rows(f, w), f) > h): f = max(f * 0.96, SMALLEST)
    rs = rows(f, w); narrow = w
    while len(rs) > 1 and (narrow := narrow * 0.97) >= widest * f and len(even := rows(f, narrow)) == len(rs): rs = even   # no lonely word on the last row
    for it, p in zip(items, L["plan"]):
        it["img"], it["pv"], (it["pw"], it["ph"]) = looks.plate(look, p["role"], it["w"]["text"], max(8, round(p["size"] * f)), p["pair"])
    y = y0 + (H - high(rs, 1)) / 2
    for r in rs:
        rh = max(i["ph"] for i in r); x = x0 + (W - sum(i["pw"] for i in r) - GAP * (len(r) - 1)) / 2
        for it in r: it["x"], it["y"] = x, y + (rh - it["ph"]) / 2; x += it["pw"] + GAP
        y += rh + GAP
