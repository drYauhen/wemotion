"""Cuts the things of the places out of colored paper and puts the places together: Paris, London, Beach.

    .venv/bin/python motion/drawings/cut_paper.py            # writes the drawings, the templates and their pictures anew
    .venv/bin/python motion/drawings/cut_paper.py --no-pictures

A thing is one SVG in motion/drawings/Paper Cutout/: crooked pieces of paper glued on each other. Its colors are roles, `data-color="main"` or `data-color="dark 45 light"` (motion/palette.py),
so a place takes any six colors. The white rim is not in the drawing: it is the scissors edge of the layer. Who is made of paper on purpose (a tower, a lamp, a bus) has one, houses, hills and the sun only throw a shadow.
A place is a template (motion/templates/<name>/scene.yaml) with every thing as a layer of its own. Both are written from here: change this file, not what it wrote.
A new place: a function like `beach`, its things, one line in PLACES. Coordinates are those of the canvas, 1920 x 1080; the middle, 500 to 1480, is kept calm for the people."""
import concurrent.futures as cf, math, os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, os.path.dirname(os.path.dirname(HERE)))
from motion import palette
OUT = os.path.join(HERE, "Paper Cutout"); TEMPLATES = os.path.join(os.path.dirname(HERE), "templates")

# the grain is one small tile, repeated: noise over a whole sky took a second and a half to draw, and it is drawn anew with every new color
GRAIN = "".join(f'<filter id="{n}" x="0" y="0" width="100%" height="100%" color-interpolation-filters="sRGB"><feTurbulence type="fractalNoise" baseFrequency="0.3" numOctaves="3" seed="4" stitchTiles="stitch"/><feColorMatrix values="0 0 0 0 {c}  0 0 0 0 {c}  0 0 0 0 {c}  {k} 0 0 0 {m}"/></filter>' for n, c, k, m in (("dark", 0, -.26, .13), ("light", 1, .36, -.18)))
FILTERS = f"""<defs>
{GRAIN}
<pattern id="grain" width="240" height="240" patternUnits="userSpaceOnUse"><rect width="240" height="240" filter="url(#dark)"/><rect width="240" height="240" filter="url(#light)"/></pattern>
<filter id="glued" x="-20%" y="-20%" width="140%" height="150%" color-interpolation-filters="sRGB"><feDropShadow dx="0" dy="2.5" stdDeviation="2.5" flood-color="#3C286E" flood-opacity="0.32"/></filter>"""


class Thing:
    """One drawing. base(): a piece of its outline; glue(): a piece on top, with a soft shadow on the paper under it."""
    every = {}
    def __init__(s, name, x, y, w, h): s.name, s.box, s.out, s.under = name, (x, y, w, h), [], []; s.r = random.Random(name); Thing.every[name] = s

    def rough(s, pts, amp, step):
        """An outline as scissors leave it: long edges get a few corners, all corners are a little off."""
        o = []
        for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
            n = max(1, int(math.hypot(x1 - x0, y1 - y0) / step)); o += [(x0 + (x1 - x0) * i / n + s.r.uniform(-amp, amp), y0 + (y1 - y0) * i / n + s.r.uniform(-amp, amp)) for i in range(n)]
        return o

    def _path(s, pts, amp, step, hole=None): return " ".join("M" + " ".join(f"{x:.1f},{y:.1f}" for x, y in s.rough(p, amp, step)) + "Z" for p in ([pts, hole] if hole else [pts]))
    def base(s, pts, color, amp=3, step=400, hole=None, id=None): return s._piece(pts, color, amp, step, hole, id, False)
    def glue(s, pts, color, amp=2, step=400, hole=None, id=None): return s._piece(pts, color, amp, step, hole, id, True)

    def _piece(s, pts, color, amp, step, hole, id, glued):
        d = s._path(pts, amp, step, hole); s.under.append(d)
        s.out.append(f'<path{f" id={chr(34)}{id}{chr(34)}" if id else ""} d="{d}" data-color="{color}" fill="@{color}@"{" fill-rule=" + chr(34) + "evenodd" + chr(34) if hole else ""}{" filter=" + chr(34) + "url(#glued)" + chr(34) if glued else ""}/>'); return s

    def text(s, colors):
        x, y, w, h = s.box; body = "\n".join(s.out); glued = "url(#glued)" in body
        for c in {p.split("@")[0] for p in body.split('fill="@')[1:]}: body = body.replace(f"@{c}@", palette.mixed(c, colors))
        clip = '\n<clipPath id="whole">' + "".join(f'<path d="{d}" clip-rule="evenodd"/>' for d in s.under) + "</clipPath>"
        return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x} {y} {w} {h}" width="{w}" height="{h}">\n{FILTERS}{clip}\n</defs>\n<g{" clip-path=" + chr(34) + "url(#whole)" + chr(34) if glued else ""}>\n{body}\n</g>\n<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="url(#grain)"{"" if s.name == "sky" else " clip-path=" + chr(34) + "url(#whole)" + chr(34)}/>\n</svg>\n'


rect = lambda x, y, w, h: [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
ring = lambda x, y, rx, ry=None, n=16, turn=.2: [(x + rx * math.cos(2 * math.pi * i / n + turn), y + (ry or rx) * math.sin(2 * math.pi * i / n + turn)) for i in range(n)]
def strip(a, b, w, w2=None):
    """A straight strip from a to b."""
    dx, dy = b[0] - a[0], b[1] - a[1]; l = math.hypot(dx, dy); nx, ny = -dy / l, dx / l; u, v = w / 2, (w if w2 is None else w2) / 2
    return [(a[0] + nx * u, a[1] + ny * u), (b[0] + nx * v, b[1] + ny * v), (b[0] - nx * v, b[1] - ny * v), (a[0] - nx * u, a[1] - ny * u)]


# --- the layers of a place

class Place:
    def __init__(s, name, about, suits, colors): s.name, s.about, s.suits, s.colors, s.layers = name, about, suits, colors, []

    def put(s, name, thing, rim=None, at=None, width=None, snip=7, smooth=.2, flat=False, seed=1, effects=(), move=None):
        """rim: white paper around it, px; None: it only throws a shadow; flat: not even that (the sky)."""
        x, y, w, h = thing.box; l = {"type": "svg", "name": name, "src": f"../../drawings/Paper Cutout/{thing.name}.svg", "width": width or w, "position": list(at or (x + w / 2, y + h / 2))}
        if rim: l["edge"] = {"kind": "scissors", "params": {"rim": rim, "snip": snip, "smooth": smooth, "gaps": "closed", "paper": "#FFFFFF"}, "seed": seed}
        elif not flat: l["ground_shadow"] = {}
        if effects: l["effects"] = list(effects)
        if move: l["move"] = move
        s.layers.append(l)

    def far(s, **rows):
        """How far things are, for when the people go (motion/travel.py): name with _ for spaces = (distance, more of `passes`). Who is not named stays, like the sun."""
        for n, (d, *more) in rows.items():
            found = [l for l in s.layers if l["name"].replace(" ", "_").startswith(n)]; assert found, n
            for l in found: l["passes"] = {"distance": d, **(more[0] if more else {})}

    def scene(s):
        people = {"type": "video", "name": "People", "place": {"name": "People", "size": [1240, 880], "fit": "figure"}, "position": [960, 590], "end": "bounce", "outline": {"mask": "auto"},
                  "edge": {"kind": "scissors", "params": {"rim": 30, "snip": 14, "smooth": .35, "paper": "#FFFFFF"}, "hold": True}}
        return {"width": 1920, "height": 1080, "fps": 24, "layers": [{"type": "slide", "name": s.name, "template": {"about": s.about, "suits": s.suits, "beats": 16, "group": "Scenery", "drawn": "Paper Cutout"},
                "duration": 8, "colors": dict(palette.SETS[s.colors]), "travel": {"speed": 0}, "layers": [*s.layers, people]}]}


def sway(time, side=0, up=0, turn=0, foot=True): return {"effect": "sway", "time": time, "up": up, "turn": turn, "side": side, **({"anchor": 1} if foot else {})}


# --- things that several places have

def shared():
    Thing("sky", -40, -40, 2000, 1160).base(rect(-40, -40, 2000, 1160), "cool 34 light", 0)
    t = Thing("sun rays", 1290, 40, 420, 420); t.base([(1500 + r * math.cos(a), 250 + r * math.sin(a)) for i in range(28) for a, r in [(math.pi * i / 14, (192 if i % 2 == 0 else 138) * t.r.uniform(.95, 1.04))]], "bright 88 light", 2)
    Thing("sun", 1370, 120, 260, 260).base(ring(1500, 250, 112), "warm", 2.5)
    for n, c, up in (("cloud pink", "main 30 light", (.3, .46, .44, .8, 1, .86, .58, .66, .5, .2)), ("cloud pale", "dark 15 light", (.34, .5, .78, .96, .9, .6, .52, .7, .6, .24)), ("cloud white", "light", (.26, .4, .62, .6, .94, 1, .8, .5, .46, .18))):
        x, y, w = 60, 250, 300; h = w * .34; xs = (.02, .12, .24, .3, .45, .6, .66, .8, .93, 1); Thing(n, 40, 250 - h - 20, 340, h + 44).base([(x, y)] + [(x + w * a, y - h * b) for a, b in zip(xs, up)] + [(x + w * .98, y), (x + w * .5, y + 4)], c, 3)
    for n, c in (("tree", "cool 88 dark"), ("tree light", "cool 72 bright")):
        x, y, r = 532, 724, 62; Thing(n, x - 2 * r, y - 2.4 * r, 4 * r, 2.4 * r + 40).base(rect(x - 6, y - r * .6, 12, r + 20), "dark", 2).base([(x + r * a, y - r * b) for a, b in [(-1.3, .5), (-1.15, 1.05), (-.75, 1.25), (-.5, 1.8), (.05, 2.05), (.55, 1.78), (.8, 1.28), (1.2, 1), (1.3, .45), (.7, .1), (0, .2), (-.75, .08)]], c)
    t = Thing("river", -60, 730, 2040, 300).base(rect(-60, 742, 2040, 280), "dark 62 cool", 3, 70)
    for r in range(4):
        for i in range(8): x = i * 262 + r * 110 - 60; t.glue([(x, 806 + r * 24), (x + 40, 801 + r * 24), (x + 92, 806 + r * 24), (x + 46, 811 + r * 24)], "cool 30 light")
    Thing("boat", 850, 750, 220, 150).base([(958, 766), (1008, 852), (906, 850)], "warm", 2).base([(866, 838), (924, 852), (992, 851), (1052, 836), (1010, 888), (906, 890)], "light", 2).glue([(900, 866), (1022, 864), (1014, 875), (906, 877)], "dark", 1.5)
    t = Thing("quay", -60, 885, 2040, 240).base(rect(-60, 904, 2040, 220), "warm 42 light", 4, 110)
    for i in range(-9, 10): a, b = 960 + i * 128, 960 + i * 232; t.base([(a - 2, 925), (a + 2, 925), (b + 4, 1118), (b - 4, 1118)], "warm 62 light", 1.5)
    for a, b in [(-50, 470), (480, 980), (990, 1500), (1510, 1970)]: t.base([(a, 985), (b, 983), (b, 989), (a, 991)], "warm 62 light", 1.5, 200)
    Thing("lamp", 52, 320, 120, 660).base(rect(104, 455, 16, 480), "dark", 2, 120).base([(80, 958), (88, 926), (98, 900), (126, 900), (137, 926), (144, 958)], "dark", 2).base([(94, 462), (82, 388), (142, 390), (130, 462)], "bright 62 light", 2).base([(70, 394), (114, 346), (154, 393)], "main", 2)
    Thing("far hill", -60, 480, 2040, 480).base([(-60, 960), (-60, 590), (150, 545), (380, 560), (620, 612), (860, 640), (1100, 626), (1330, 570), (1560, 528), (1780, 552), (1980, 600), (1980, 960)], "dark 40 light", 5, 70)
    Thing("near hill", -60, 640, 2040, 320).base([(-60, 960), (-60, 700), (240, 690), (520, 672), (820, 690), (1120, 702), (1420, 676), (1700, 690), (1980, 704), (1980, 960)], "cool 66 light", 5, 70)


def sun(p, x, y, k=1.0): p.put("Sun rays", T["sun rays"], at=(x, y), width=round(420 * k), effects=[{"effect": "spin", "time": 60}]); p.put("Sun", T["sun"], at=(x, y), width=round(260 * k))
def cloud(p, name, kind, x, y, w, time, side): p.put(name, T["cloud " + kind], 9, (x, y), w, smooth=.3, effects=[sway(time, side=abs(side), foot=False)])
def trees(p, *all_):
    for i, (x, y, k, kind) in enumerate(all_): w = round(248 * k); p.put(f"Tree {i + 1}", T[kind], 9, (x, y), w, 6, .25, seed=i + 1, effects=[sway(3.4 + i * .35, turn=1.6)])


# --- Paris

def paris(p):
    X, A, B = 985, 84, 724; half = lambda y: 9 + 15 * (y - A) / (B - A) + 140 * ((y - A) / (B - A)) ** 2.7; part = lambda y0, y1, k: [(X - half(y0) * k, y0), (X + half(y0) * k, y0), (X + half(y1) * k, y1), (X - half(y1) * k, y1)]; ys = [A, 200, 330, 440, 540, 620, 680, B]
    t = Thing("eiffel tower", X - 210, 20, 420, 740).base([(X - 5, 36), (X + 6, 34), *[(X + half(y), y) for y in ys], (X + 92, B), (X + 64, 654), (X, 622), (X - 64, 654), (X - 92, B), *[(X - half(y), y) for y in ys[::-1]]], "main 80 light")
    for y0, y1, k in [(176, 214, .46), (232, 276, .48), (294, 344, .5), (420, 468, .56), (484, 532, .58)]: t.glue(part(y0, y1, k), "main 26 light", 2.5)
    for y, w, h in [(376, 56, 21), (560, 98, 24), (112, 26, 15)]: t.glue(rect(X - w, y, 2 * w, h), "main", 3, 90)
    def house(i, x, y, w, n, wall, roof):
        s = Thing(f"paris house {i}", x - 30, y - 90, w + 60, 850 - y + 90).base(rect(x, y - 8, w, 850 - y), wall, 4, 70); s.glue([(x - 13, y + 8), (x + 16, y - 62), (x + w - 14, y - 66), (x + w + 13, y + 6)], roof, 3, 120)
        for k in range(n):
            a = x + (k + .5) * w / n; s.glue(rect(a - 11, y - 44, 22, 27), "light", 2.5)
            for j in range(4): s.glue(rect(a - 12, y + 26 + j * 48, 23, 31), "light", 2.5)
        return s
    peach, sand, pale = "warm 55 light", "bright 48 light", "dark 26 light"
    houses = [house(1, 128, 604, 136, 2, peach, "dark"), house(2, -42, 548, 168, 3, sand, "main"), house(3, 268, 570, 122, 2, pale, "cool"), house(4, 1552, 598, 128, 2, pale, "main"), house(5, 1846, 590, 140, 2, peach, "cool"), house(6, 1684, 556, 158, 3, sand, "dark")]
    up = lambda x: 738 - 34 * math.sin(math.pi * min(1, max(0, x / 1920))); q = [(-116, 930), (-116, up(0)), *[(x, up(x)) for x in range(0, 1921, 160)], (2036, up(1920)), (2036, 930)]      # it ends in the middle of a pillar, where its mirrored copy goes on
    for x, w in [(1650, 330), (1240, 330), (760, 400), (350, 330), (-60, 330)]: q += [(x + w, 930)] + [(x + w * (.5 + .5 * math.cos(a)), 856 - w * .27 * math.sin(a)) for a in [math.pi * k / 7 for k in range(8)]] + [(x, 930)]
    bridge = Thing("stone bridge", -130, 680, 2180, 260).base(q, "bright 42 light", 2.5, 200).glue([(x, up(x) + 17) for x in range(-116, 2037, 125)] + [(x, up(x) + 26) for x in range(2034, -117, -125)], "warm", 1.6)
    p.put("Sky", T["sky"], flat=True); sun(p, 1706, 196, .92)
    cloud(p, "Cloud left", "pink", 215, 205, 340, 20, 40); cloud(p, "Cloud middle", "pale", 800, 130, 240, 19, 30); cloud(p, "Cloud right", "pink", 1560, 428, 250, 18, 34)
    p.put("Far hill", T["far hill"]); p.put("Tower", t, 11, snip=6, smooth=.15, effects=[sway(5, turn=.5)]); p.put("Near hill", T["near hill"])
    for i, h in enumerate(houses): p.put(f"House {i + 1}", h)
    trees(p, (440, 693, .74, "tree light"), (532, 670, 1, "tree"), (1412, 674, .94, "tree"), (1500, 693, .74, "tree light"))
    p.put("River", T["river"]); p.put("Bridge", bridge, 9, snip=8, smooth=.15); p.put("Boat", T["boat"], 9, (975, 825), snip=5, smooth=.1, effects=[sway(18, side=80, foot=False), sway(2.6, up=4, turn=2, foot=False)])
    p.put("Quay", T["quay"]); p.put("Lamp left", T["lamp"], 9, snip=5, smooth=.1); p.put("Lamp right", T["lamp"], 9, (1808, 650), snip=5, smooth=.1, seed=2)
    p.far(Cloud=(30, {"vary": .4}), Far_hill=(18,), Tower=(10,), Near_hill=(7,), House=(4,), Tree=(3.4, {"vary": .3}), River=(3,), Bridge=(2.6,), Boat=(2.8,), Quay=(1,), Lamp=(1.15,))


# --- London

def london(p):
    # what is far: blocks, the Shard, the Gherkin, the dome of St Paul's
    city = Thing("london skyline", -60, 300, 2040, 480); far = "dark 34 light"
    for x, y, w in [(-50, 560, 130), (60, 610, 120), (420, 600, 110), (520, 560, 90), (600, 620, 150), (740, 590, 90), (1120, 600, 120), (1230, 640, 140), (1700, 600, 120), (1810, 540, 90), (1890, 590, 90)]: city.base(rect(x, y, w, 770 - y), far, 4, 90)
    city.base([(700, 770), (742, 372), (752, 368), (800, 770)], far).base([(1600, 770), (1594, 640), (1604, 520), (1626, 440), (1652, 400), (1678, 440), (1700, 520), (1708, 640), (1702, 770)], far)
    city.base([(1380, 770), (1380, 640), (1412, 640), (1412, 596), (1420, 548), (1446, 506), (1474, 490), (1476, 452), (1486, 452), (1488, 490), (1516, 506), (1542, 548), (1550, 596), (1550, 640), (1580, 640), (1580, 770)], far)
    for x, y in [(1434, 604), (1462, 604), (1490, 604), (1518, 604)]: city.glue(rect(x, y, 12, 34), "dark 16 light", 1.5)
    # the wheel turns, its legs stand
    X, Y, R = 250, 420, 190; w = Thing("london eye", X - 230, Y - 230, 460, 460)
    for i in range(8): a = math.pi * i / 8; w.base(strip((X + R * math.cos(a), Y + R * math.sin(a)), (X - R * math.cos(a), Y - R * math.sin(a)), 5), "dark 55 light", 1)
    w.base(ring(X, Y, R + 9, n=32), "cool 80 dark", 1.5, hole=ring(X, Y, R - 9, n=32)).base(ring(X, Y, 22, n=10), "dark", 1.5)
    for i in range(16): a = math.pi * i / 8; w.glue(ring(X + (R + 8) * math.cos(a), Y + (R + 8) * math.sin(a), 19, 15, 9), ("main", "bright", "light", "warm")[i % 4], 1.5)
    legs = Thing("london eye legs", 110, 400, 280, 360).base(strip((X - 4, 418), (X - 92, 750), 15, 20), "dark", 2).base(strip((X + 4, 418), (X + 92, 750), 15, 20), "dark", 2)
    # Big Ben
    X = 985; stone, dim = "bright 52 light", "bright 66 warm"; b = Thing("big ben", X - 110, 10, 220, 750)
    b.base(rect(X - 52, 340, 104, 410), stone, 2.5, 160).base(rect(X - 66, 214, 132, 136), stone, 2.5).base([(X - 70, 216), (X - 50, 158), (X + 50, 158), (X + 70, 216)], "dark", 2).base(rect(X - 40, 122, 80, 40), stone, 2).base([(X - 48, 124), (X - 4, 30), (X + 5, 28), (X + 48, 124)], "dark", 2)
    for y in (344, 470, 600): b.glue(rect(X - 62, y, 124, 15), dim, 2)
    b.glue(rect(X - 72, 206, 144, 13), dim, 2)
    for y, h in ((372, 86), (498, 90), (628, 100)):
        for x in (X - 34, X, X + 34): b.glue(rect(x - 8, y, 16, h), "warm 50 light", 1.5)
    for x in (X - 22, X, X + 22): b.glue(rect(x - 6, 130, 12, 26), "dark 80 cool", 1)
    face = Thing("big ben clock", X - 60, 222, 120, 120).base(ring(X, 282, 52, n=18), "dark", 1.5).glue(ring(X, 282, 43, n=18), "light", 1.5)
    for i in range(12): a = math.pi * i / 6; face.glue(strip((X + 33 * math.cos(a), 282 + 33 * math.sin(a)), (X + 40 * math.cos(a), 282 + 40 * math.sin(a)), 3.5), "main", .4)
    short = Thing("clock hand short", X - 60, 222, 120, 120).base(strip((X, 288), (X, 260), 7, 5), "dark", .7); long = Thing("clock hand long", X - 60, 222, 120, 120).base(strip((X, 290), (X, 246), 5, 3.5), "main", .7)
    # the long house beside it
    h = Thing("westminster", 1030, 520, 500, 240).base(rect(1044, 610, 470, 145), stone, 3, 120)
    for x in (1050, 1146, 1242, 1338, 1434, 1490): h.base(rect(x, 566, 22, 190), stone, 2).base([(x - 5, 568), (x + 11, 530), (x + 27, 568)], "dark", 2)
    h.glue(rect(1042, 604, 474, 13), dim, 2, 120)
    for i in range(18): h.glue(rect(1080 + i * 23, 634, 11, 34), "warm 50 light", 1.2).glue(rect(1080 + i * 23, 684, 11, 34), "warm 50 light", 1.2) if not any(x - 8 < 1080 + i * 23 < x + 26 for x in (1146, 1242, 1338, 1434)) else None
    # the bridge, flat and green, and the bus on it
    q = [(-116, 930), (-116, 752), (1988, 752), (1988, 930)]
    for i in range(6, -1, -1): x, a_ = -70 + i * 296, 256; q += [(x + a_, 930)] + [(x + a_ * (.5 + .5 * math.cos(a)), 872 - 62 * math.sin(a)) for a in [math.pi * k / 7 for k in range(8)]] + [(x, 930)]
    bridge = Thing("westminster bridge", -130, 715, 2132, 225).base(q, "cool 74 dark", 2.5, 200).glue(rect(-114, 768, 2100, 9), "bright 70 light", 1.5, 130)
    for i in range(-1, 7): x = 186 + i * 296; bridge.base(rect(x - 16, 742, 52, 190), "cool 60 dark", 2, 90).glue(ring(x + 10, 802, 14, n=9), "bright 70 light", 1)
    bus = Thing("red bus", 0, 540, 330, 220).base([(16, 742), (14, 572), (34, 556), (300, 554), (316, 574), (318, 742)], "main", 2).base(ring(76, 738, 23, n=12), "dark", 1.5).base(ring(254, 738, 23, n=12), "dark", 1.5).glue(rect(14, 640, 304, 13), "bright 60 light", 1.5, 150)
    for i in range(5): bus.glue(rect(32 + i * 56, 582, 42, 44), "cool 36 light", 2)
    for i in range(4): bus.glue(rect(32 + i * 56, 664, 42, 38), "cool 36 light", 2)
    bus.glue(rect(262, 664, 42, 70), "cool 36 light", 2).glue(ring(76, 738, 9, n=8), "light", 1).glue(ring(254, 738, 9, n=8), "light", 1)
    x, y = 126, 470; box = Thing("phone box", 20, 420, 212, 560).base(rect(x - 78, y + 18, 156, 470), "main", 2.5, 200).base([(x - 84, y + 24), (x - 78, y - 6), (x - 40, y - 26), (x + 40, y - 27), (x + 78, y - 6), (x + 84, y + 24)], "main", 2).base(rect(x - 88, 940, 176, 24), "main 86 dark", 2)
    box.glue(rect(x - 60, y + 28, 120, 27), "light", 1.5).glue(rect(x - 44, y + 37, 88, 8), "dark", 1).glue(rect(x - 62, y + 74, 124, 380), "main 86 dark", 2)
    for j in range(6):
        for i, wd in ((0, 22), (1, 52), (2, 22)): box.glue(rect((x - 54, x - 26, x + 32)[i], y + 84 + j * 61, wd, 50), "cool 34 light", 1.5)
    p.put("Sky", T["sky"], flat=True); sun(p, 1712, 186, .78)
    cloud(p, "Cloud left", "white", 560, 130, 330, 20, 44); cloud(p, "Cloud middle", "pale", 1240, 120, 250, 19, 30); cloud(p, "Cloud right", "white", 1650, 300, 360, 18, 38); cloud(p, "Cloud far left", "pink", 60, 130, 260, 17, 30)
    p.put("Skyline", city); p.put("Wheel legs", legs); p.put("Wheel", w, effects=[{"effect": "spin", "time": 60}]); p.put("Westminster", h); p.put("Big Ben", b, 11, snip=6, smooth=.15)
    p.put("Clock", face, flat=True); p.put("Hour hand", short, flat=True, effects=[{"effect": "spin", "time": 60}]); p.put("Minute hand", long, flat=True, effects=[{"effect": "spin", "time": 8}])
    trees(p, (440, 690, .8, "tree light"), (560, 676, 1, "tree"), (1580, 684, .9, "tree"), (1700, 694, .76, "tree light"), (1860, 682, .95, "tree"))
    p.put("River", T["river"], at=(960, 896)); p.put("Bus", bus, 10, (260, 645), snip=6, smooth=.15, effects=[sway(.9, up=2, foot=False)]); p.put("Bridge", bridge, 9, snip=8, smooth=.15)
    p.put("Quay", T["quay"]); p.put("Phone box", box, 11, snip=6, smooth=.1); p.put("Lamp", T["lamp"], 9, (1808, 650), snip=5, smooth=.1)
    # the road ahead: out of sight until the people go
    p.put("Lamp ahead", T["lamp"], 9, (2640, 650), snip=5, smooth=.1, seed=2); p.put("Phone box ahead", box, 11, (3330, 745), 178, snip=6, smooth=.1, seed=2); p.put("Lamp further on", T["lamp"], 9, (4020, 650), snip=5, smooth=.1, seed=3)
    p.far(Cloud=(30, {"vary": .4}), Skyline=(16,), Wheel=(9,), Westminster=(9,), Big_Ben=(9,), Clock=(9,), Hour_hand=(9,), Minute_hand=(9,), Tree=(3.4, {"vary": .3}), River=(3,), Bus=(2.7, {"drives": 160}), Bridge=(2.6,), Quay=(1,), Phone_box=(1.15,), Lamp=(1.15,))


# --- Beach

def beach(p):
    hill = Thing("island", 690, 470, 620, 190).base([(700, 650), (740, 606), (806, 590), (868, 548), (930, 536), (1040, 540), (1100, 574), (1176, 588), (1240, 622), (1296, 650)], "cool 74 bright", 4, 90).glue([(704, 650), (800, 636), (980, 642), (1160, 634), (1294, 650)], "bright 50 light", 2)
    X = 985; l = Thing("lighthouse", X - 90, 150, 180, 410).base([(X - 30, 262), (X + 30, 262), (X + 46, 548), (X - 46, 548)], "light", 2).base(rect(X - 24, 214, 48, 42), "bright 80 light", 2).base([(X - 36, 218), (X, 172), (X + 36, 217)], "main", 2).base(rect(X - 42, 252, 84, 14), "dark", 1.5)
    half = lambda y: 30 + 16 * (y - 262) / 286
    for a, b in ((296, 340), (388, 434), (484, 530)): l.glue([(X - half(a), a), (X + half(a), a), (X + half(b), b), (X - half(b), b)], "main", 1.2)
    def water(name, y, color, step, high, deep=300):
        t = Thing(name, -160, y - 40, 2240, deep + 40); n = int(2240 / step) + 1; top = [(-160 + i * step / 2, y + (high if i % 2 else -high) + t.r.uniform(-3, 3)) for i in range(2 * n + 1)]; return t.base([*top, (2080, y + deep), (-160, y + deep)], color, 2)
    sea = Thing("sea", -60, 620, 2040, 320).base(rect(-50, 640, 2020, 290), "dark 66 cool", 3, 90)
    for r in range(3):
        for i in range(8): x = i * 262 + r * 120 - 50; sea.glue([(x, 672 + r * 26), (x + 40, 667 + r * 26), (x + 92, 672 + r * 26), (x + 46, 677 + r * 26)], "cool 50 light")
    w1, w2, foam = water("wave far", 742, "dark 30 cool", 150, 9), water("wave near", 800, "cool 76 light", 190, 11), water("foam", 856, "light", 230, 12, 200)
    sand = Thing("sand", -60, 840, 2040, 290).base([(-60, 1124), (-60, 884), (200, 868), (520, 886), (860, 902), (1200, 898), (1520, 876), (1800, 866), (1980, 880), (1980, 1124)], "bright 46 light", 4, 90)
    for i in range(46): x, y = sand.r.uniform(-40, 1950), sand.r.uniform(925, 1075); sand.glue(ring(x, y, sand.r.uniform(4, 8), 3.5, 6), ("warm 55 light", "bright 74 light")[i % 2], 1)
    def palm(name, x, y, lean, tall, k, light):
        """Its foot at x, y; rings on the trunk, leaves with notches."""
        t = Thing(name, x - 330 * k + min(0, lean), y - tall - 250 * k, 660 * k + abs(lean), tall + 250 * k + 30); at = lambda u: (x + lean * u ** 1.7, y - tall * u); w = lambda u: (34 - 15 * u) * k
        us = [i / 8 for i in range(9)]; t.base([(at(u)[0] - w(u), at(u)[1]) for u in us] + [(at(u)[0] + w(u), at(u)[1]) for u in us[::-1]], "bright 42 warm", 2)
        for u in us[1:-1]: cx, cy = at(u); t.glue([(cx - w(u), cy - 4), (cx + w(u), cy - 8), (cx + w(u), cy), (cx - w(u), cy + 5)], "warm 84 dark", 1)
        cx, cy = at(1)
        for i, (a, long) in enumerate([(200, 250), (-18, 255), (165, 285), (12, 280), (238, 205), (-62, 210), (128, 205), (52, 215)]):
            a = math.radians(a); ux, uy = math.cos(a), math.sin(a); n = 7; edge = []; back = []
            for j in range(n + 1):
                u = j / n; px, py = cx + ux * long * k * u, cy + uy * long * k * u * .9 + 105 * k * u * u; wide = 40 * k * math.sin(math.pi * min(1, u * .88 + .12)) ** .8; nx, ny = -uy, ux
                edge.append((px + nx * wide, py + ny * wide)); back.append((px - nx * wide, py - ny * wide))
                if 0 < j < n: edge.append((px + nx * wide * .45 + ux * 7 * k, py + ny * wide * .45)); back.append((px - nx * wide * .45 + ux * 7 * k, py - ny * wide * .45))
            t.glue([(cx, cy), *edge, *back[::-1]], ("cool 84 dark", "cool 72 bright")[(i // 2 + i + light) % 2], 1.5)
        for dx, dy in ((-16, 12), (14, 16), (0, 26)): t.glue(ring(cx + dx * k, cy + dy * k, 15 * k, n=9), "dark", 1)
        return t
    left, right = palm("palm tall", 110, 985, 120, 610, 1, 0), palm("palm low", 1846, 930, -70, 440, .82, 1)
    X, Y = 1610, 610; u = Thing("parasol", X - 230, Y - 150, 460, 480).base(strip((X, Y - 110), (X + 26, Y + 300), 13), "dark", 1.5); arc = lambda a: (X + 200 * math.cos(math.radians(a)), Y - 128 * math.sin(math.radians(a))); low = [(X - 200 + i * 80, Y + 4) for i in range(6)]
    for i in range(5): a0, a1 = 180 - i * 36, 144 - i * 36; u.glue([low[i], *[arc(a0 + (a1 - a0) * k / 3) for k in range(4)], low[i + 1], ((low[i][0] + low[i + 1][0]) / 2, Y + 20), ], ("main", "light")[i % 2], .6)
    for i in (1, 3): x0, x1 = low[i], low[i + 1]; u.glue([x0, arc(180 - i * 36), (X, Y - 130), arc(144 - i * 36), x1, ((x0[0] + x1[0]) / 2, Y + 20)], "light", .6)
    u.glue([low[2], (X - 24, Y - 124), (X, Y - 132), (X + 24, Y - 124), low[3], (X, Y + 20)], "main", .6).glue(ring(X, Y - 132, 11, n=8), "dark", 1)
    towel = Thing("towel", 1500, 900, 330, 110).base([(1530, 920), (1776, 912), (1818, 984), (1516, 996)], "cool", 3)
    for a in (.2, .5, .8): towel.glue([(1530 + 246 * a - 9, 919), (1530 + 246 * a + 9, 918), (1516 + 302 * a + 12, 990), (1516 + 302 * a - 12, 991)], "light", 1)
    X, Y, R = 360, 940, 62; ball = Thing("beach ball", X - 80, Y - 80, 160, 160).base(ring(X, Y, R, n=20), "light", 1.2)
    for i, c in enumerate(("main", "bright", "dark")): a = math.radians(i * 120 - 70); ball.glue([(X, Y), *[(X + R * math.cos(a + math.radians(60) * k / 5), Y + R * math.sin(a + math.radians(60) * k / 5)) for k in range(6)]], c, .6)
    ball.glue(ring(X, Y, 11, n=8), "light", .8)
    star = Thing("starfish", 1390, 960, 130, 120).base([(1455 + r * math.cos(a), 1020 + r * math.sin(a)) for i in range(10) for a, r in [(math.pi * i / 5 - 1.3, 46 if i % 2 == 0 else 19)]], "warm", 2)
    p.put("Sky", T["sky"], flat=True); sun(p, 1724, 196, .9)
    cloud(p, "Cloud left", "white", 560, 150, 320, 20, 42); cloud(p, "Cloud middle", "pink", 1215, 110, 250, 19, 30); cloud(p, "Cloud right", "white", 1310, 420, 280, 18, 36)
    p.put("Sea", sea); p.put("Island", hill, 7, snip=10); p.put("Lighthouse", l, 11, snip=6, smooth=.15)
    p.put("Boat", T["boat"], 9, (520, 600), 250, 5, .1, effects=[sway(19, side=90, foot=False), sway(2.8, up=4, turn=2.4, foot=False)])
    p.put("Far wave", w1, effects=[sway(7, side=34, foot=False)]); p.put("Near wave", w2, effects=[sway(6, side=40, up=4, foot=False)]); p.put("Foam", foam, effects=[sway(5, side=30, up=7, foot=False)])
    p.put("Sand", sand); p.put("Towel", towel); p.put("Palm right", right, 9, snip=7, seed=2, effects=[sway(4.4, turn=1)]); p.put("Parasol", u, 10, snip=7, smooth=.2, effects=[sway(5, turn=.8)])
    p.put("Palm left", left, 11, snip=7, effects=[sway(5.2, turn=1)])
    p.put("Palm ahead", right, 9, (2560, 610), snip=7, seed=3, effects=[sway(4.7, turn=1)]); p.put("Ball", ball, 9, snip=6, smooth=.4, effects=[sway(3.2, side=7, turn=7, foot=False)]); p.put("Starfish", star)
    p.far(Cloud=(30, {"vary": .4}), Sea=(14,), Island=(16,), Lighthouse=(16,), Boat=(9,), Far_wave=(5,), Near_wave=(3.2,), Foam=(2,), Sand=(1,), Towel=(1.1,), Palm=(1.25, {"vary": .25}), Parasol=(1.4, {"vary": .15}), Ball=(1.05,), Starfish=(1,))


PLACES = {"Paris": (paris, "The Eiffel Tower between roofs, a bridge with a boat, lamps on the quay", "candy"), "London": (london, "Big Ben with running hands, the turning wheel, a red bus on the bridge, a phone box", "postcard"),
          "Beach": (beach, "Palms, a lighthouse on an island, waves that come and go, a parasol and a ball on the sand", "summer")}


def picture(job):
    """The place without people, in one set of colors."""
    from PIL import Image
    from motion.scene import Scene
    s, d, n, usual = job; l = s["layers"][0]; l.pop("template"); l["layers"].pop(); l["colors"] = palette.SETS[n]; s["duration"] = 8; im = Scene(s, d).render(4).convert("RGB")
    if usual: im.resize((640, 360), Image.LANCZOS).save(os.path.join(d, "thumb.png"))
    im.resize((480, 270), Image.LANCZOS).save(os.path.join(d, f"colors {n}.jpg"), quality=86)


def main():
    import shutil, yaml
    shared(); places = []
    for name, (fn, about, colors) in PLACES.items():
        p = Place(name, about + ". All of it is cut out of colored paper, every thing is a layer. In front of it people cut out of a clip with scissors", "Dancers or a singer filmed on a plain wall, a light and happy song: a verse, a chorus, an opening. 4-20 s", colors); fn(p); places.append(p)
    used = {l["src"].rsplit("/", 1)[1][:-4]: p.colors for p in reversed(places) for l in p.layers}; shutil.rmtree(OUT, ignore_errors=True); os.makedirs(OUT)
    for n, c in used.items():
        with open(os.path.join(OUT, n + ".svg"), "w") as f: f.write(Thing.every[n].text(palette.SETS[c]))
    for p in places:
        d = os.path.join(TEMPLATES, p.name); os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "scene.yaml"), "w") as f: f.write("# written by motion/drawings/cut_paper.py\n"); yaml.safe_dump(p.scene(), f, sort_keys=False, allow_unicode=True, width=200)
    if "--no-pictures" in sys.argv: return
    with cf.ProcessPoolExecutor(6) as pool: list(pool.map(picture, [(p.scene(), os.path.join(TEMPLATES, p.name), n, n == p.colors) for p in places for n in palette.SETS]))


T = Thing.every
if __name__ == "__main__": main()
