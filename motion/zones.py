"""Zones: rectangles where lyric lines stand, so the words leave the rest of the picture alone.

    - {type: zone, name: Left, box: [0.02, 0.05, 0.45, 0.9]}      # x, y, width, height: fractions of the slide's canvas
    - type: zone
      name: Titles
      box: [0.1, 0.84, 0.8, 0.13]
      start: 12              # its own time, like a slide; without them it is there as long as the slide around it
      duration: 8
      size: 0.5              # how large the plates are in it, 1 = as usual
      only: true             # takes only the lines that are sent to it; without it: every line sung while it is on

    - type: lyrics
      sections: {default: {zone: Left}, "Verse 1": {zone: Titles}}    # all lines, a kind (verse), a name, or "Chorus #2"
      lines: {L4: {zone: panel 1, size: 0.7}, L5: {zone: false}}      # false = as if there were no zones

A zone is a layer that is not drawn. It lies in a slide or above several of them, in the scene of the lyrics or in the slides of it.
Every panel (motion/arrange.py) is a zone too, "panel 1", "panel 2"..., that takes only the lines sent to it.
"free panel" is the panel that a figure passing over (or behind) the panels has left last, so lines take turns with it: see `_walk`.
A line goes to the zone it names; when there is none of that name in the middle of the line, to the highest zone that takes all;
else it stands as usual. Zones lie above those of the slides under them, later ones in the list above earlier ones. Several may have
the same name at different times. A line keeps its zone to its end and goes with it. Rows break to the width of the zone, and the
plates get smaller when they still do not fit.
Only plates know zones: scrolling lines, lines around a figure, titles and backing vocals stand where they always do."""
from . import arrange, around, lines, looks

GAP = 14            # between plates, px
PAD = 0.04          # free at the edges of a zone, of its shorter side
SMALLEST = 0.15


FREE = "free panel"
PASSING = 0.6       # a panel it is in for a shorter time was not visited, s
STEP = 0.1          # how closely a figure is watched on its way, s


def panel(n): return f"panel {n}"


def _num(v, default):
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else default


def _box(o):
    b = o.get("box")
    return b if isinstance(b, (list, tuple)) and len(b) == 4 and all(isinstance(v, (int, float)) for v in b) and b[2] > 0 and b[3] > 0 else None


def _panel_box(s, place):
    (w, h), (cx, cy), (x0, y0, k) = s["_box"], s["position"], place
    x, y = cx - w / 2, cy - h / 2
    if (o := s.get("_form")) and not o.get("shape"): a, b, c, d = lines.inner(o["box"], o["leans"]); x, y, w, h = x + a, y + b, c - a, d - b      # between slanted lines: where a line of words is whole
    return x0 + x * k, y0 + y * k, w * k, h * k


def _cut(r, b):
    """A zone inside a panel: only the part of it that the panel shows; None when nothing is seen."""
    x, y, w, h, f = r["box"]; x1, y1 = min(x + w, b[0] + b[2]), min(y + h, b[1] + b[3]); x, y = max(x, b[0]), max(y, b[1])
    return {**r, "box": (x, y, x1 - x, y1 - y, f)} if x1 - x > 1 and y1 - y > 1 else None


def _walk(layers, boxes, size, end):
    """[(from, to, number of the panel)]: where the figure of these panels is, in time of their slide. The figure is what lies `over` or
    `behind` the panels, or has a `move`, and is no background; of several on screen the highest."""
    who = []
    for l in layers:
        s = l.spec
        if s.get("off") is True or s.get("_box") or s["type"] in ("lyrics", "zone", "flight", "sound") or not (s.get("in_panels") in ("over", "behind") or s.get("move")): continue
        if s["type"] == "slide":      # its canvas: what is in it may come later
            if s.get("strip") or not l.units: continue
            sc, k, (x, y) = l.units[0].sprite.scene, float(s.get("scale", 1.0)), s.get("position", (size[0] / 2, size[1] / 2))
            b = (x - sc.w * k / 2, y - sc.h * k / 2, sc.w * k, sc.h * k)
        else: b = around.box(l)
        if b and b[2] < 0.7 * size[0]: who.append((l, (b[0] + b[2] / 2, b[1] + b[3] / 2)))
    out = []
    for i in range(int(end / STEP) + 1 if who else 0):
        t = i * STEP; l, at = next(((l, c) for l, c in reversed(who) if l.start <= t < (l.end if l.end is not None else end + 1)), (None, None))
        if l is None: continue
        if (m := l.move_matrix(t)[0]) is not None: at = m[0] * at[0] + m[1] * at[1] + m[2], m[3] * at[0] + m[4] * at[1] + m[5]
        n = min(range(len(boxes)), key=lambda n: sum(abs(at[k] - boxes[n][k] - boxes[n][k + 2] / 2) / boxes[n][k + 2] for k in (0, 1)))
        if out and out[-1][2] == n: out[-1] = (out[-1][0], t + STEP, n)
        else: out.append((t, t + STEP, n))
    return [v for i, v in enumerate(out) if i in (0, len(out) - 1) or v[1] - v[0] > PASSING]     # it only went through that panel


def _free(walk, n, t, end):
    """The panel for a line with its middle at t that is sung until `end`: the one the figure left last. Before it has left any, or when it
    comes back too soon, the nearest one it stays away from."""
    busy = {k for a, b, k in walk if a < end and b > t}; now = next((k for a, b, k in reversed(walk) if a <= t), walk[0][2])
    left = [k for a, b, k in reversed(walk) if a <= t and k != now]
    others = sorted((k for k in range(n) if k != now), key=lambda k: abs(k - now))
    return next((k for k in left[:1] + others if k not in busy), (left + others + [now])[0])


def rooms(spec, layers, place=(0.0, 0.0, 1.0), clock=0.0, span=(float("-inf"), float("inf"))):
    """The zones that can be seen from a scene, the highest last: [{name, from, to, all, box: (x, y, w, h, size)}] in pixels and time
    of the scene. place: where the slide's corner is and how large it is drawn, clock: when its time 0 is, span: when it is seen."""
    W, H = spec["width"], spec["height"]; x0, y0, k = place; out = []
    there = lambda l: l.spec.get("off") is not True      # what is only hidden in the editor still takes its lines
    slides = [l for l in layers if l.spec["type"] == "slide" and l.units]
    for l in slides:
        s, inner = l.spec, l.units[0].sprite.scene
        if s.get("strip") or not there(l): continue      # the same slide many times over
        z, sx, sy = float(s.get("scale", 1.0)), 0.0, 0.0; cx, cy = s.get("position", (W / 2, H / 2))
        if s.get("_box"):
            from .arrange import window
            z, (sx, sy, *_) = window(s, (inner.w, inner.h)); x, y = cx - s["_box"][0] / 2 - sx, cy - s["_box"][1] / 2 - sy
        else: x, y = cx - inner.w * z / 2, cy - inner.h * z / 2
        a = clock + l.start; b = clock + l.end if l.end is not None else span[1]
        seen = max(a, span[0]), min(b, span[1])
        if seen[1] <= seen[0]: continue
        got = rooms(inner.spec, inner.layers, (x0 + x * k, y0 + y * k, z * k), a - float(s.get("from", 0.0)), seen)
        out += [c for r in got if r["name"] != FREE and (c := _cut(r, _panel_box(s, place)))] if s.get("_box") else got
    if isinstance(arrange.laid(spec), dict):
        mine = [l for l in slides if l.spec.get("_box")]
        if len(mine) > 1 and (walk := _walk(layers, [_panel_box(l.spec, (0, 0, 1)) for l in mine], (W, H), spec.get("duration", 0.0))):
            out.append({"name": FREE, "from": span[0], "to": span[1], "all": False, "box": None, "walk": [(clock + a, clock + b, n) for a, b, n in walk],
                        "boxes": [(*_panel_box(l.spec, place), 1.0) for l in mine]})
        for i, l in enumerate(mine, 1):
            out.append({"name": panel(i), "from": span[0], "to": span[1], "all": False, "box": (*_panel_box(l.spec, place), 1.0)})
    for o in (l.spec for l in layers if l.spec["type"] == "zone" and there(l)):
        if not (b := _box(o)): continue
        a = clock + _num(o.get("start"), 0.0); e = a + d if (d := _num(o.get("duration"), None)) is not None else span[1]
        a, e = max(a, span[0]), min(e, span[1])
        if e > a: out.append({"name": str(o.get("name") or "Zone"), "from": a, "to": e, "all": not o.get("only"),
                              "box": (x0 + b[0] * W * k, y0 + b[1] * H * k, b[2] * W * k, b[3] * H * k, min(max(_num(o.get("size"), 1.0), 0.05), 5.0))})
    return out


def find(L, seen):
    """(the box of a line, when its zone goes), or (None, None): it stands as usual."""
    want = L["cfg"].get("zone")
    if want is False or L["sec"] == "title": return None, None
    t = (L["start"] + min(L["end"], L["out"])) / 2; now = [r for r in reversed(seen) if r["from"] <= t < r["to"]]
    r = next((r for r in now if r["name"] == str(want)), None) or next((r for r in now if r["all"]), None)
    if r is None: return None, None
    if r["name"] == FREE and "walk" in r:
        at = r.get("at", 0.0); return r["boxes"][_free(r["walk"], len(r["boxes"]), t + at, min(L["end"], L["out"]) + at)], r["to"]
    until, more = r["to"], True
    while more:      # cut in two, it is still the same place
        more = next((o["to"] for o in seen if o["name"] == r["name"] and o["box"] == r["box"] and o["from"] <= until + 0.02 and o["to"] > until), None)
        until = more or until
    return r["box"], until


def names(seen): return {r["name"] for r in seen}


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
