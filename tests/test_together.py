"""Every effect of the library with every animation, on every moment there is: nothing here names an effect, a behaviour or a way
in, they come from the lists of the engine, so a new one is tried by itself (motion/events.py).
Run: .venv/bin/python tests/test_together.py"""
import json, os, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = os.environ.setdefault("WEMOTION_TEST_TMP", tempfile.mkdtemp()); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from motion import collage, effects, events, presets
from motion.scene import Scene

W, H = 320, 180
COLORS = ["#C04030", "#308040", "#3050C0"]
def rect(c, w=W, h=H, x=W / 2, y=H / 2, **k): return {"type": "shape", "size": [w, h], "color": c, "position": [x, y], **k}
def seams(): return [rect("#E8D060", 14, 110, x) for x in range(30, W, 52)]     # something in the picture that can bend
BASE = rect("#101010")
json.dump({"bpm": 120, "period": 0.5, "beat_s": [k * 0.5 for k in range(20)], "downbeat_s": [k * 2.0 for k in range(5)]}, open(os.path.join(TMP, f"beats{os.getpid()}.json"), "w"))
MUSIC = {"beats": f"beats{os.getpid()}.json"}


def behaviours():
    """{name: scene without effects}: the declared behaviours of a slide, a collage once for each of its motions."""
    small = lambda i: {"type": "slide", "start": 0, "duration": 6, "size": [80, 90], "position": [70 + 90 * i, 90], "layers": [rect(COLORS[i], 80, 90, 40, 45), rect("#E8D060", 14, 60, 40, 45)]}
    out = {}
    for n in events.BEHAVIOURS:
        if n == "collage": continue
        kids = [{"type": "slide", "start": 2 * i, "duration": 2, "layers": [rect(COLORS[i]), *seams()]} for i in range(3)] if n == "carousel" else [small(i) for i in range(3)]
        out[n] = {n: {"route": [{"active": "S1", "at": 1, "stay": 2}, {"active": "S2"}]} if n == "panels" else {}, "layers": [BASE, *kids]}
        if n == "travel":
            out[n][n] = {"speed": 60, "pace": [{"at": 2, "go": 0}, {"at": 3.5, "go": 1}]}
            for l in kids: l["passes"] = {}
        if n == "panels":      # a clip that begins with something else is what melts there
            for i, l in enumerate(kids): l["name"] = f"S{i}"; l["layers"] = [{**x, "move": {"x": [[0, 0], [4, 40]]}} for x in l["layers"]]
            out[n][n]["begin"] = "start"; out[n][n]["states"] = {"inactive": {"plays": True}}
    for key, w in (("in", collage.IN), ("middle", collage.MIDDLE), ("out", collage.OUT)):
        for n in w: out[f"collage {n}"] = {"layers": [{"type": "slide", "start": 0, "duration": 6, "collage": {key: {"preset": n}}, "layers": [BASE, *[small(i) for i in range(3)]]}]}
    for n in presets.ENTER:
        out[f"way {n}"] = {"layers": [BASE, rect(COLORS[0], 90, 110, **{"in": {"preset": n, "delay": 1, "duration": 0.8}, "out": {"preset": n, "at": 4, "duration": 0.8}})]}
    return out


def scene(name, fx=()):
    spec = {"width": W, "height": H, "fps": 24, "duration": 6, "music": MUSIC, **behaviours()[name]}
    if name.startswith("collage"): spec["layers"][0]["inside_effects"] = list(fx)
    elif name.startswith("way"): spec["layers"][1]["effects"] = list(fx)
    else: spec["inside_effects"] = list(fx)
    return Scene(spec, TMP)


def inside(name, sc): return sc.layers[0].units[0].sprite.scene if name.startswith("collage") else sc
def takers(name, sc): s = inside(name, sc); return [l for l in s.layers[1:]]


def has(name):
    sc = scene(name); s = inside(name, sc); return s.has(s.layers[1]) if name.startswith("way") else s.inside_has()


def in_frame(l, t):
    """Whether a piece that a collage carries is over the frame at t."""
    m = l.carry(t)[0] if l.carry else None
    if m is None: return True
    x, y = l.spec["position"]; w, h = l.spec["size"]; x, y = m[0] * x + m[1] * y + m[2], m[3] * x + m[4] * y + m[5]
    return -w / 4 < x < W + w / 4 and -h / 4 < y < H + h / 4


def times(name, when, sc, fx):
    """Where to look: after the first moments of this kind, or all along what lasts."""
    s = inside(name, sc); out = []
    for l in takers(name, sc):
        told, first = l.told(s.relay.moments(l) if s.relay else ()), len(out)
        if events.lasts(when):
            on = [k / 24 for k in range(144) if (now := told.during(when, k / 24)) and now[0] > 0.2]; out += on[::max(1, len(on) // 10)]
        else: out += [t + d for t in told(when, -1, 5.5)[:2] for d in (*((-0.55, -0.4, -0.25, -0.1) if fx["answers"] else ()), 0.04, 0.12, 0.25, 0.5 * fx["timing"].get("duration", 0.5))]      # what melts does it on the way
        out[first:] = [t for t in out[first:] if in_frame(l, t)]
    return sorted({round(t, 3) for t in out if 0 <= t < 6}) or ([1.4, 2.6] if when == "always" else [])


def longest(ts):
    """The longest time without a pause: in a glimpse a wave may not have come to the figure yet."""
    a = ts[0]; best = 0.0
    for x, y in zip(ts, ts[1:]): a = a if y - x < 0.13 else y; best = max(best, y - a)
    return best


def one(name):
    """All effects on one animation. Returns what is wrong."""
    wrong, plain, kept = [], scene(name), {}; there = has(name)
    empty = np.asarray(Scene({"width": W, "height": H, "duration": 6, "layers": [BASE]}, TMP).render(0), int)
    def bare(t):
        if t not in kept: kept[t] = np.asarray(plain.render(t), int)
        return kept[t]
    said = {k for l in takers(name, plain) for k in set().union(*(m.kinds for m in l.events), {s.name for s in l.lasting})}
    if said - set(events.ALL): wrong.append(f"{name} says {said - set(events.ALL)}, not declared")
    key = name.split()[0]
    if key in events.BEHAVIOURS and key != "relay" and said - set(events.BEHAVIOURS[key]["says"]): wrong.append(f"{name} says {said} and does not declare it")
    for fx in effects.listing():
        if fx["needs"] and fx["needs"] not in there: continue
        for when in [*sorted(there & set(events.ALL)), "change", "always"]:
            if when == "change" and not there & events.kinds(when): continue
            if fx["moves"] and when == "land" or fx["answers"] and when not in fx["answers"]: continue
            sc = scene(name, [{"effect": fx["name"], "when": when}]); ts = times(name, when, sc, fx)
            if when == "out" and not fx["draw"] and name == "relay": continue      # it is gone at once, a filter has nothing left to work on
            if fx["answers"] and when == "out" and name == "way appear": continue      # it melts after it is gone from the plain one, see tests/test_crossfade.py
            ts = [t for t in ts if (np.abs(bare(t) - empty) > 8).any(2).sum() > 600]       # there is something on the screen at all
            if len(ts) < 2 or ts[-1] - ts[0] < 0.15: continue
            try: seen = any(np.abs(np.asarray(sc.render(t), int) - bare(t)).max() >= 4 for t in ts)
            except Exception as e: wrong.append(f"{fx['name']} on {name}, {when}: {type(e).__name__}: {e}"); continue
            if sc.warnings: wrong.append(f"{fx['name']} on {name}, {when}: {sc.warnings}")
            if inside(name, sc).warnings: wrong.append(f"{fx['name']} on {name}, {when}: {inside(name, sc).warnings}")
            if not seen and not (events.lasts(when) and longest(ts) < 0.2): wrong.append(f"{fx['name']} on {name}, {when}: nothing is seen at {ts}")
    return wrong


def test_every_effect_with_every_animation():
    with ProcessPoolExecutor(min(8, os.cpu_count() or 1)) as ex: wrong = [w for l in ex.map(one, behaviours()) for w in l]
    assert not wrong, f"{len(wrong)}:\n" + "\n".join(wrong)


def test_behaviours_say_what_they_declare():
    for n, b in events.BEHAVIOURS.items():
        some = set().union(*(has(k) or set() for k in behaviours() if k.split()[0] == n)); missing = set(b["says"]) - some - {"pose"}
        assert not missing, (n, missing)


def test_vocabulary():
    v = events.listing(); assert all(e["label"] and e["why"] for e in v["events"]) and set(v["roles"]) == {r for b in events.BEHAVIOURS.values() for r in b["roles"]}
    for fx in effects.listing(): assert fx["fits"] and set(fx["fits"]) <= set(events.ALL) | {"always", "beat", "at", "change"}, fx["name"]
    try: events.moment("in", "Again", "no"); assert False
    except ValueError: pass


def row(**k): return Scene({"width": W, "height": H, "fps": 24, "duration": 6, **behaviours()["carousel"], "carousel": {"gap": 8}, **k}, TMP)
def differ(a, b, t, x0=0, x1=W): return int(np.abs(np.asarray(a.render(t), int)[:, x0:x1] - np.asarray(b.render(t), int)[:, x0:x1]).max())


def test_as_long_as_it_lasts():
    plain = row(); span = [s for s in plain.layers[1].lasting if s.name == "moves"][0]; mid = (span.start + span.end) / 2
    assert span.at(mid)[0] > 0.95 and abs(span.at(mid)[1] - 0.5) < 0.01 and span.at(span.start - 0.01) is None and span.at(span.end + 0.01) is None
    for fx in ("blur", "sparks", "bounce", "flash"):
        sc = row(inside_effects=[{"effect": fx, "when": "moves"}]); assert differ(sc, plain, span.start - 0.05) == 0 and differ(sc, plain, mid) > 8, fx
    sc = row(inside_effects=[{"effect": "blur"}]); assert differ(sc, plain, span.end + 0.02) == 0
    grown = plain.carousel.changes[0][1]; sc = row(inside_effects=[{"effect": "glitch", "when": "grown"}])
    assert plain.layers[2].told()("grown", 0, 3) == [grown] and differ(sc, plain, grown - 0.03) == 0 and differ(sc, plain, grown + 0.05) > 8


def test_roles():
    plain = row(); c = plain.carousel; a, b = c.changes[0]; before = a + 0.3 * (b - a); stopped = c.arrives(0) + 0.02      # the row stands
    side, front = (row(inside_effects=[{"effect": "blur", "width": 12, "when": "always", "roles": [r]}]) for r in ("side", "front")); mid = (W // 2 - 60, W // 2 + 60)
    for t in (before, stopped):
        assert differ(side, plain, t, *mid) == 0 and differ(side, plain, t, 0, 30) > 8 and differ(side, plain, t, W - 30) > 8, t   # the last one before the first, too
        assert differ(front, plain, t, *mid) > 8 and differ(front, plain, t, 0, 12) == 0
    assert differ(side, plain, 0.2) == 0                                       # it fills the frame, no neighbours are there
    share = [plain.layers[1].cast["side"](a + (b - a) * q / 20) for q in range(21)]; assert share[0] == 0 and share[-1] == 1 and share == sorted(share)
    stops = row(inside_effects=[{"effect": "bounce", "when": "stops", "roles": ["side"]}]); t = c.arrives(0) + 0.15
    assert differ(stops, plain, t, *mid) == 0 and differ(stops, plain, t, 0, 40) > 8
    words = row(inside_effects=[{"effect": "blur", "when": "always", "roles": ["hero"]}]); assert differ(words, plain, 0.2) > 8       # a role of words says nothing here
    assert plain.inside_roles() == ["front", "side"] and plain.layout()[1]["roles"] == ["front", "side"]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
