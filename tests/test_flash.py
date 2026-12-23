"""Checks for the drawn effects, the moments they answer to and the relay (motion/lights.py, flash.py, sparks.py, relay.py).
Run: .venv/bin/python tests/test_flash.py"""
import json, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from PIL import Image, ImageDraw
from motion import effects, flash, lights, relay, tools
from motion.scene import Scene

BEAT = 0.5
json.dump({"bpm": 120, "period": BEAT, "beat_s": [k * BEAT for k in range(40)], "downbeat_s": [k * 2.0 for k in range(10)]}, open(os.path.join(TMP, "beats.json"), "w"))
im = Image.new("RGBA", (900, 300)); d = ImageDraw.Draw(im); COLORS = [(200, 40, 40), (40, 160, 40), (50, 60, 200)]
for i, c in enumerate(COLORS): d.rectangle((120 + 300 * i - 40, 50, 120 + 300 * i + 40, 260), fill=c)
im.save(os.path.join(TMP, "sheet.png"))
WINS = [[(120 + 300 * i - 60) / 900, 0.1, 120 / 900, 0.8] for i in range(3)]
BASE = {"type": "shape", "size": [640, 360], "color": "#000000", "position": [320, 180]}


def scene(*layers, **k):
    sc = Scene({"width": 640, "height": 360, "fps": 24, "duration": 8, "music": {"beats": "beats.json"}, "layers": [BASE, *layers], **k}, TMP)
    assert not sc.warnings, sc.warnings
    return sc


def box(**k): return {"type": "shape", "size": [80, 120], "color": "#804020", "position": [320, 180], **k}
def sheet(**k): return {"type": "image", "src": "sheet.png", "width": 900, "position": [320, 180], "figures": WINS, "poses": 5, "pose_beats": {"every": "beat", "quiet": "keep"}, **k}
def px(sc, t, x=320, y=180): return np.asarray(sc.render(t).getpixel((x, y))[:3], int)
def same(a, b, d=2): return bool(np.abs(np.asarray(a) - np.asarray(b)).max() <= d)


def fl(**k): return {"effect": "flash", **k}
def sp(**k): return {"effect": "sparks", **k}
def show(at=0, off=None, **k): return {"in": {"preset": "appear", "delay": at}, **({} if off is None else {"out": {"preset": "appear", "at": off}}), **k}
def light(im): return int(np.asarray(im.convert("L"), int).sum())


def test_phases():
    o = effects.options(effects.get("flash"), {}); on, off = lights.Moment(1, {"in"}, cut=True), lights.Moment(3, {"out"}, True, True)
    st = lambda t: flash.at(o, [(m, t - m.time) for m in (on, off)], t)
    before, there, later, after = (st(t) for t in (0.95, 1.05, 2.5, 3.6))
    assert before["soft_on"] == 0 and before["ring"] > 0.4                        # the outline first
    assert there["soft_on"] == 1 and there["hot"] > 0.5                           # then she, too bright
    assert later["hot"] == later["ring"] == later["halo"] == 0 and later["soft_off"] == 1   # then exactly the picture
    assert 0 < st(3.1)["soft_off"] < 1 and after["soft_off"] == 0 and after["halo"] > 0.05  # she goes first, the halo after her
    assert effects.options(effects.get("flash"), {"width": 9999, "nonsense": 1, "cool": None})["width"] == 240
    assert same(flash.color({"color": ["#FF0000", "#00FF00"]}, 3) * 255, (0, 255, 0))


def test_appear_without_effects():
    sc = scene(box(**show(1, 4)))
    assert same(px(sc, 0.98), 0) and same(px(sc, 1.0), (128, 64, 32)) and same(px(sc, 3.98), (128, 64, 32)) and same(px(sc, 4.0), 0)


def test_flash_in_out():
    sc = scene(box(**show(1, 4), effects=[fl()]))
    assert same(px(sc, 0.5), 0) and px(sc, 0.95, 320, 112).sum() > 60
    assert px(sc, 1.05).sum() > px(sc, 3).sum() + 80
    assert np.array_equal(np.asarray(sc.render(3)), np.asarray(scene(box()).render(3)))   # nothing is left of the light
    assert px(sc, 4.4, 320, 112).sum() > 30 and same(px(sc, 4.4), 0, 90) and same(px(sc, 7), 0)
    only = scene(box(**show(1, 4), effects=[fl(when="in")]))                    # one moment of the two
    assert px(only, 0.95, 320, 112).sum() > 60 and same(px(only, 4.0), 0) and same(px(only, 4.4, 320, 112), 0)
    off = scene(box(**show(1, 4), effects=[fl(off=True)])); assert same(px(off, 0.95, 320, 112), 0) and same(px(off, 1.0), (128, 64, 32))
    bare = scene(box(start=1, effects=[fl()])); assert same(px(bare, 0.5), 0) and px(bare, 1.05).sum() > px(bare, 3).sum() + 80   # no way in: it appears at its start


def test_settings_and_paint():
    f = lambda **o: light(scene(box(**show(1), effects=[fl(**o)])).render(1.02))
    assert f(strength=0, bright=0) < f(strength=0.5) < f(strength=2) and f(width=20) < f(width=120) and f(bright=0) < f(bright=2)
    r, g, b = px(scene(box(**show(1), effects=[fl(color="#0040FF")])), 0.98, 320, 112); assert b > r + 30
    sc = Scene({"width": 640, "height": 360, "duration": 4, "layers": [{**BASE, "color": "#FFFFFF"}, box(**show(1), effects=[fl(color="#FF2000")])]}, TMP)
    r, g, b = px(sc, 1.02, 320, 110); assert r > 230 and g < 200


def test_moments_of_ways_in():
    drop = scene(box(**{"in": {"preset": "drop", "duration": 1, "delay": 1}, "out": {"preset": "pop", "at": 5}}, effects=[sp()])).layers[1]
    came, gone = drop.coming(drop.units[0]), drop.going(drop.units[0])
    assert 1.2 < came.time <= 2 and not came.cut and gone.time == 5 and gone.leaving
    st = drop.state(drop.units[0], came.time); assert abs(st.get("y", 0)) < 30        # it is where it lands
    assert drop.happened("in", 0, 3) == [came.time] and drop.happened("out", 0, 3) == [] and drop.happened("change", 0, 8) == [came.time, 5]


def test_sparks():
    sc, plain = scene(box(**show(1), effects=[sp()])), scene(box(**show(1)))
    assert np.array_equal(np.asarray(sc.render(0.9)), np.asarray(plain.render(0.9))) and np.array_equal(np.asarray(sc.render(3)), np.asarray(plain.render(3)))
    a, b = sc.render(1.2), plain.render(1.2); assert light(a) > light(b) + 3000
    assert np.array_equal(np.asarray(a), np.asarray(scene(box(**show(1), effects=[sp()])).render(1.2)))     # always the same sparks
    assert same(px(sc, 1.0), (128, 64, 32), 60)                                 # sparks do not hide or melt the figure
    f = lambda **o: light(scene(box(**show(1), effects=[sp(**o)])).render(1.15)); assert f(count=10) < f(count=200) and f(size=2) < f(size=8)
    low = np.asarray(scene(box(**show(1), effects=[sp(**{"from": 1, "speed": 60, "gravity": 0})])).render(1.1).convert("L"), int) - np.asarray(plain.render(1.1).convert("L"), int)
    assert low[200:].sum() > 5 * max(low[:180].sum(), 1)                         # from under the feet


def test_two_effects_add_up():
    at = lambda *e, t=1.12: light(scene(box(**show(1), effects=list(e))).render(t))
    none, f, s, both = at(), at(fl()), at(sp()), at(fl(), sp()); assert both > f > none and both > s > none
    assert abs((both - none) - (f - none) - (s - none)) < 0.45 * (both - none)
    g = scene(box(**show(1), effects=[fl(), sp(), {"effect": "glitch", "when": "in", "duration": 0.5}])); assert light(g.render(1.1)) > none


def test_on_the_beat_and_at():
    sc = scene(box(effects=[fl(when="beat", every=2)])); rest = px(sc, 0.9)
    assert same(rest, (128, 64, 32), 25) and px(sc, 1.03).sum() > rest.sum() + 60 and px(sc, 1.53).sum() < px(sc, 1.03).sum()
    sc = scene(box(effects=[sp(when="at", at=[2])])); assert light(sc.render(2.1)) > light(sc.render(1.9)) + 3000
    fx = {"when": "in", "duration": 0.5}; assert effects.envelope(fx, 1.1, None, lambda w, a, b: [1.0])[0] > 0.5 and effects.envelope(fx, 1.1, None)[0] == 0


def test_slide():
    s = {"type": "slide", "start": 2, "duration": 3, "size": [200, 200], "position": [320, 180], "effects": [fl()],
         "layers": [{"type": "shape", "size": [80, 120], "color": "#804020", "position": [100, 100]}]}
    sc = scene(s, duration=8)
    assert same(px(sc, 1.7, 320, 112), 0) and px(sc, 1.96, 320, 112).sum() > 60    # it lights up before its start
    assert same(px(sc, 3.4), (128, 64, 32)) and px(sc, 5.4, 320, 112).sum() > 30 and same(px(sc, 7.5), 0)
    last = scene(s, duration=5); assert same(px(last, 5), (128, 64, 32))            # the last one stays, nothing comes after it


def test_poses():
    sc = scene(sheet(effects=[fl()]))
    for k in range(7): assert same(px(sc, k * BEAT + 0.32), COLORS[k % 3], 40), (k, px(sc, k * BEAT + 0.32))
    cut = scene(sheet()); assert px(sc, 0.52).sum() > px(cut, 0.52).sum() + 100     # the new pose is too bright at first
    even = scene({**{k: v for k, v in sheet(effects=[fl()], poses=2).items() if k != "pose_beats"}}, music=None)
    assert same(px(even, 0.33), COLORS[0], 40) and same(px(even, 0.83), COLORS[1], 40)
    hold = scene(sheet(effects=[fl()], end="hold")); assert same(px(hold, 6.52), COLORS[2]) and same(px(hold, 4.3), COLORS[2])
    gone = scene(sheet(effects=[fl()], end="hide")); assert same(px(gone, 6), 0) and px(gone, 1.45).sum() > 60
    first = scene(sheet(effects=[fl(when="in")])); assert px(first, 0.05).sum() > px(cut, 0.05).sum() + 60 and same(px(first, 0.52), px(cut, 0.52))
    pose = scene(sheet(effects=[fl(when="pose")])); assert same(px(pose, 0.05), px(cut, 0.05)) and px(pose, 0.52).sum() > px(cut, 0.52).sum() + 100
    late = scene(sheet(**show(0.7, 2.2), effects=[fl()]))
    assert same(px(late, 0.4), 0) and px(late, 0.75).sum() > px(cut, 0.75).sum() + 60 and same(px(late, 2.6), 0, 60) and same(px(late, 5), 0)
    n = [len(scene(sheet(effects=[sp()])).layers[1].stays(None or scene(sheet(effects=[sp()])).layers[1].units[0], t)) for t in (0.3, 1.1)]; assert n[0] >= 1 and n[1] >= 2


def test_relay_without_effects():
    sc = scene(sheet(), relay={"stay": 1}); xs = [107, 320, 533]
    for k, x in enumerate(xs):
        for q in (0.02, 0.45): assert [same(px(sc, k * BEAT + q, v), COLORS[j]) for j, v in enumerate(xs)] == [j == k for j in range(3)], (k, q)


def test_relay_spreads_poses():
    fx = {"inside_effects": [fl(trail=2.4)]}; sc = scene(sheet(), relay={"stay": 0.9}, **fx); xs = [107, 320, 533]
    for k, x in enumerate(xs):
        assert same(px(sc, k * BEAT + 0.3, x), COLORS[k], 40), (k, px(sc, k * BEAT + 0.3, x))
        if k: assert not same(px(sc, k * BEAT + 0.3, xs[k - 1]), COLORS[k - 1], 40)     # the one before is gone
    assert same(px(sc, 4 * BEAT + 0.3, xs[0]), COLORS[0], 40)                          # one beat of rest, then again
    lay = sc.layout()[1]["box"]; assert lay[0] < 60 and lay[0] + lay[2] > 580
    rest = sc.render(0, rest=True); assert all(same(rest.getpixel((x, 180))[:3], c) for x, c in zip(xs, COLORS))
    back = scene(sheet(), relay={"direction": "left"}, **fx); assert same(px(back, 0.3, xs[2]), COLORS[2], 40)
    stay = scene(sheet(), relay={"end": "stay"}, **fx); assert all(same(px(stay, 7.5, x), c) for x, c in zip(xs, COLORS))
    place = scene(sheet(width=600, in_relay="place"), relay={}, **fx); assert same(px(place, 0.3, 100), COLORS[0], 40)


def test_relay_of_layers():
    a, b, c = (box(position=[x, 180], color=k, **{"in": {"preset": "pop", "delay": 5}}) for x, k in ((500, "#C02020"), (140, "#20C020"), (320, "#2020C0")))
    sc = scene(a, b, c, relay={"every": "two"}, inside_effects=[fl()]); assert len(sc.relay.spots) == 3       # the base takes no part, an own way in is not used
    assert same(px(sc, 0.8, 140), (32, 192, 32), 30) and same(px(sc, 1.8, 320), (32, 32, 192), 30) and same(px(sc, 2.8, 500), (192, 32, 32), 30)
    sc = scene({**a, "in_relay": "still"}, b, c, relay={}); assert len(sc.relay.spots) == 2
    words = scene({"type": "text", "text": "A", "font": "Inter-Bold", "size": 90, "position": [320, 180]}, relay={}, music=None); assert len(words.relay.spots) == 1
    inner = scene({"type": "slide", "start": 1, "duration": 5, "relay": {}, "inside_effects": [fl()], "layers": [a, b, c]}); assert same(px(inner, 1.4, 140), (32, 192, 32), 40)


def test_effects_for_everything_inside():
    a, b = box(position=[140, 180], **show(1)), box(position=[500, 180], **show(1), effects=[fl(off=True), sp()])
    sc = scene(a, b, inside_effects=[fl(width=30)]); names = [[g.how for g in l.glows] for l in sc.layers]
    assert names == [[], [flash], [lights.DRAWN["sparks"]]] and sc.layers[1].glows[0].o["width"] == 30       # not the base; a layer can switch it off or have its own
    ls = [box(position=[140 + 120 * i, 180], size=[60, 60]) for i in range(4)]
    fall = scene({"type": "slide", "start": 0, "duration": 8, "collage": {"in": {"preset": "one_by_one"}}, "inside_effects": [sp()], "layers": [BASE, *ls]})
    inside = fall.layers[1].units[0].sprite.scene.layers[1:]
    came = [[m.time for m in l.events if "in" in m.kinds] for l in inside]
    assert all(len(c) == 1 and l.glows for c, l in zip(came, inside)) and len({c[0] for c in came}) == 4      # every landing is a moment


def bn(**k): return {"effect": "bounce", **k}
def feet(sc, t):
    """(left, top, right, bottom) of the figure."""
    a = np.asarray(sc.render(t).convert("L")) > 30; ys, xs = np.nonzero(a); return int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1


def test_bounce():
    sc, plain = scene(box(effects=[bn(squash=0)])), scene(box()); up = lambda t, s=sc: 240 - feet(s, t)[3]
    assert sorted({round(up(k * BEAT + 0.2)) for k in range(4)}) == [42, 70] and up(0.45) == up(0.5) == 0      # on every beat, less on the weak ones
    assert np.array_equal(np.asarray(sc.render(0.0)), np.asarray(plain.render(0.0)))
    for name, l in {x["name"]: x["values"] for x in next(e for e in effects.listing() if e["name"] == "bounce")["looks"]}.items():
        s = scene(box(effects=[bn(**l)])); a, b = s.layers[1], None; g = a.glows[0]; stay = a.stays(a.units[0], 1)[0]; last = None
        for t in np.arange(0.4, 2.6, 0.004):                                               # it never jumps
            m = (g.at(stay, t) or {"move": {"x": 0, "y": 0, "rot": 0, "sx": 1, "sy": 1}})["move"]
            if last: assert abs(m["y"] - last["y"]) < 10 and abs(m["x"] - last["x"]) < 5 and abs(m["rot"] - last["rot"]) < 0.4 and (name == "Bob" or abs(m["sy"] - last["sy"]) < 0.02), (name, t)     # only a kick in size is there at once
            last = m
    flat = scene(box(effects=[bn(height=0, squash=0.4)])); x0, y0, x1, y1 = feet(flat, 0.12); assert y1 == 240 and y0 > 130 and x1 - x0 > 85     # the feet stay
    grow = scene(box(effects=[bn(height=0, squash=0, swell=0.3, anchor=1)])); x0, y0, x1, y1 = feet(grow, 0.05); assert abs(y0 + y1 - 360) <= 2 and y1 > 250
    assert feet(scene(box(effects=[bn(when="in", squash=0)], **show(1))), 1.2)[3] == 170
    out = scene(box(effects=[bn(when="out", squash=0)], **show(1, 4))); assert feet(out, 3.8)[3] == 170 and same(px(out, 4.0), 0)      # the last jump ends as it goes


def test_bounce_with_others():
    turned = scene(box(idle={"preset": "wobble", "params": {"angle": 0}}, effects=[bn(height=0, squash=0, tilt=20)])); assert feet(turned, 0.2)[3] >= 240
    sc = scene(sheet(effects=[bn(squash=0, weak=1)])); a, b = feet(sc, 0.2), feet(sc, 0.7); assert abs(a[3] - feet(scene(sheet()), 0.2)[3] + 70) <= 2 and abs(a[3] - b[3]) <= 2     # poses hop, too
    s = {"type": "slide", "start": 0, "duration": 8, "size": [200, 200], "position": [320, 180], "effects": [bn(squash=0, weak=1)], "layers": [{"type": "shape", "size": [80, 120], "color": "#804020", "position": [100, 100]}]}
    assert feet(scene(s), 0.2)[3] == 170
    both, none = scene(box(effects=[bn(weak=1), sp(when="beat")])), scene(box(effects=[bn(weak=1)])); assert light(both.render(0.2)) > light(none.render(0.2)) + 3000
    l = both.layers[1]; assert len([d for d in lights.seen(l.stays(l.units[0], 0.2)[0], l.glows, 0.2)[1]]) == 1       # nothing is drawn for a bounce
    rel = scene(sheet(), relay={}, inside_effects=[bn(squash=0, weak=1)]); assert feet(rel, 0.2)[3] == feet(scene(sheet(), relay={}), 0.2)[3] - 70
    r = both.render(0, rest=True); assert np.array_equal(np.asarray(r), np.asarray(scene(box()).render(0, rest=True)))
    once = scene(sheet(effects=[sp(when="pose")])).layers[1]; g = once.glows[0]
    assert sum(len((g.at(x, 0.6) or {"bursts": []})["bursts"]) for x in once.stays(once.units[0], 0.6)) == 1      # one burst for a new pose, not two


def test_presets():
    import tempfile
    d = tempfile.mkdtemp(); was = os.environ.get("WEMOTION_EFFECTS"); os.environ["WEMOTION_EFFECTS"] = d
    try:
        ready = effects.sets(); assert len(ready) == 3 and all(s["builtin"] and effects.get(e["effect"]) for s in ready for e in s["effects"])
        p = effects.save_set("Мой / набор", [{"effect": "bounce", "height": 40}]); assert os.path.basename(p) == "Мой - набор.yaml" and len(effects.listing()) == len(effects._files())
        effects.save_set("Main Words", [{"effect": "sparks"}]); got = {s["name"]: s for s in effects.sets()}
        assert got["Мой - набор"]["effects"] == [{"effect": "bounce", "height": 40}] and not got["Main Words"]["builtin"] and len(got) == 4
        for s in ready: assert not scene(sheet(effects=s["effects"])).warnings
        for bad in ("", " ", "."):
            try: effects.save_set(bad, []); assert False
            except ValueError: pass
    finally:
        os.environ.pop("WEMOTION_EFFECTS")
        if was: os.environ["WEMOTION_EFFECTS"] = was


def test_linked_sets():
    sets = {"S": {"effects": [bn(weak=1, squash=0), sp(when="beat"), sp(when="in", id=2)], "relay": {"every": "bar"}}}; ref = lambda **own: [{"set": "S", **({"own": own} if own else {})}]
    pic = lambda sc, t=0.2: np.asarray(sc.render(t))
    entry = {"effects": ref()}; sc = scene(box(**entry), effect_sets=sets); assert np.array_equal(pic(sc), pic(scene(box(effects=[bn(weak=1, squash=0), sp(when="beat"), sp(when="in")]))))
    assert entry == {"effects": [{"set": "S"}]} and [e.get("id") for e in sc.layers[1].fx] == [None] * 3        # what was given is not changed
    assert feet(scene(box(effects=ref(bounce={"height": 20}, sparks={"off": True}, **{"sparks 2": {"off": True}})), effect_sets=sets), 0.2)[3] == 220
    assert feet(scene(box(effects=ref(bounce={"height": None}, sparks={"off": True}, **{"sparks 2": {"off": True}})), effect_sets=sets), 0.2)[3] <= 170    # null: the usual value
    inside = {"type": "slide", "start": 0, "duration": 8, "relay": {}, "inside_effects": ref(relay={"stay": 2}), "layers": [sheet()]}
    sub = scene(inside, effect_sets=sets).layers[1].units[0].sprite.scene; assert sub.spec["relay"] == {"every": "bar", "stay": 2} and len(sub.layers[0].fx) == 3
    plain = scene({**inside, "relay": None}, effect_sets=sets).layers[1].units[0].sprite.scene; assert not plain.relay       # a set does not bring the behavior
    lost = Scene({"width": 64, "height": 36, "fps": 24, "duration": 1, "layers": [box(effects=ref())]}, TMP); assert "not in the project" in lost.warnings[0]


def test_moments_a_layer_has():
    def has(*ls, k=1, **scene_keys): sc = scene(*ls, **scene_keys); return sc.has(sc.layers[k])
    song = {"beat", "section"}
    assert has(box()) - song == {"in"} and "beat" in has(box()) and has(box(), music=None) == {"in"}
    assert has(box(**show(1, 4))) - song == {"in", "out"} == has(box(**show(1, 4)), music=None)
    assert has(sheet()) - song == {"in", "pose", "depth"} and has(sheet(), relay={}) - song == {"in", "out", "pose"}
    s = {"type": "slide", "start": 0, "duration": 3, "layers": [BASE, box(**show(0, 1))]}
    assert has(s) - song == {"in", "out"} and has(s, duration=3) - song == {"in"}          # the last one stays to the end
    sc = scene(s, music=None); lay = sc.layout()
    assert lay[1]["inside_moments"] == ["in", "out"] and lay[1]["moments"] == ["in", "out"] and lay[0]["inside_moments"] is None
    assert Scene({"width": 640, "height": 360, "duration": 4, "layers": [BASE]}, TMP).inside_has() is None
    for l, kinds in ((box(**show(1, 4)), ("in", "out")), (sheet(), ("in", "pose")), (s, ("in", "out"))):      # what is said is what is drawn
        plain = scene(l)
        for w in ("in", "out", "pose"):
            sc = scene({**l, "effects": [sp(when=w)]})
            drawn = any(not np.array_equal(np.asarray(sc.render(t)), np.asarray(plain.render(t))) for t in np.arange(0.05, 5, 0.15))
            assert drawn == (w in kinds), (l["type"], w)


def test_file():
    p = os.path.join(TMP, "s.yaml"); fx = [{"effect": "flash", "when": "in", "width": 30}, {"effect": "sparks"}]
    tools.save_yaml({"width": 10, "height": 10, "relay": {"every": "half"}, "inside_effects": fx, "layers": [box(effects=fx, in_relay="still")]}, p)
    from motion.scene import load
    s = load(p); assert s["inside_effects"] == fx == s["layers"][0]["effects"]
    c = tools.catalog(); assert c["relay"]["every"]["choices"] and "appear" in [e["name"] for e in c["enter"]]
    e = {x["name"]: x for x in effects.listing()}; assert e["flash"]["draw"] and not e["glitch"]["draw"] and e["sparks"]["order"][0] == "color" and e["flash"]["looks"]
    for x in e.values():
        for l in x["looks"]: assert set(l["values"]) <= set(x["params"]), x["name"]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
