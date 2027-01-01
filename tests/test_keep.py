"""The editor keeps the slides that were not changed (motion/keep.py): what it shows is what a project opened anew shows."""
import copy, json, os, random, sys, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from PIL import Image
from motion import graphics, keep
from motion.scene import Scene

SONG = {"beats": {"bpm": 120, "period": 0.5, "beat_s": [i * 0.5 for i in range(80)], "downbeat_s": [i * 2.0 for i in range(20)]}}


def box(x, color="#E04030", w=300, h=300, **k): return {"type": "shape", "shape": "rect", "size": [w, h], "color": color, "position": [x, 270], **k}
def slide(start, *layers, name="S", duration=3, **k): return {"type": "slide", "name": name, "start": start, "duration": duration, "layers": [box(480, "#203050", 960, 540), *layers], **k}
def scene(*layers, **k): return {"width": 960, "height": 540, "fps": 24, "duration": 12, "layers": list(layers), **k}


def seen(sc, t):
    with graphics.quick(0.5): im = sc.render(t, scale=0.5)
    return im.tobytes(), json.dumps([sc.layout(), sorted(sc.inside_has() or []), sc.inside_roles(), sc.warnings, sc.duration, sc.slide_times()], sort_keys=True, default=str)


def fresh(spec, base=None): return Scene(copy.deepcopy(spec), base)
def kept(k, spec, base=None): return k.build(lambda: Scene(copy.deepcopy(spec), base))


def count(k, spec, base=None):
    """The scene, and how many slides were really built for it."""
    n, init = [0], Scene.__init__
    def counted(self, *a, **o): n[0] += 1; init(self, *a, **o)
    Scene.__init__ = counted
    try: sc = kept(k, spec, base)
    finally: Scene.__init__ = init
    return sc, n[0] - 1


def full(d):
    with open(os.path.join(d, "beats.json"), "w") as f: json.dump(SONG["beats"], f)
    Image.new("RGB", (200, 200), "#40C060").save(os.path.join(d, "a.png"))
    return scene(
        slide(0, box(200, **{"in": {"preset": "pop"}}), name="A", inside_effects=[{"effect": "bounce", "when": "beat"}]),
        slide(3, box(500, "#30A0E0"), slide(0.5, box(700), name="Deep", size=[400, 300], scale=0.5, position=[300, 200], duration=2.5), name="B", transition={"preset": "fade", "duration": 0.8}),
        slide(6, {"type": "image", "src": "a.png", "position": [400, 270]}, {"type": "text", "text": "Hey", "size": 90, "position": [700, 270], "split": "chars", "in": {"preset": "drop"}}, name="C", transition={"preset": "tear", "duration": 0.5}),
        {"type": "slide", "use": "twin", "start": 1, "duration": 4, "scale": 0.3, "position": [150, 120]}, {"type": "slide", "use": "twin", "start": 7, "duration": 4, "scale": 0.3, "position": [800, 120]},
        {"type": "slide", "name": "Row", "start": 9, "duration": 3, "panels": {"gap": 10}, "layers": [slide(0, box(300), name="P1"), slide(0, box(600), name="P2")]},
        shared={"twin": {"layers": [box(480, "#FFFFFF", effects=[{"effect": "sway"}])]}}, music={"beats": "beats.json"})


def test_only_the_changed_one_is_built():
    s = scene(*(slide(i * 3, box(200 + 100 * i), slide(0, box(400 + i), name="In", scale=0.4), name=f"S{i}") for i in range(4))); k = keep.Keep()
    assert count(k, s)[1] == 8 and count(k, s)[1] == 0
    s["layers"][2]["layers"][1]["color"] = "#00FF00"; assert count(k, s)[1] == 1       # the slide in it stays, too
    s["layers"][1]["layers"][2]["layers"][1]["color"] = "#00FF00"; assert count(k, s)[1] == 2
    s["layers"][0]["position"] = [300, 300]; assert count(k, s)[1] == 0                 # what is around it, not in it
    s["layers"].append(copy.deepcopy(s["layers"][3])); assert count(k, s)[1] == 2 and count(k, s)[1] == 0             # two alike are two


def test_any_edit_shows_what_a_new_one_shows():
    with tempfile.TemporaryDirectory() as d:
        first = full(d); k = keep.Keep(); r = random.Random(4); s = copy.deepcopy(first); past = [first]
        assert not [w for w in fresh(first, d).warnings], fresh(first, d).warnings
        def edits():
            i = r.randrange(6); l = s["layers"][i]; what = r.randrange(10)
            if what == 0: l["start"] = round(max(0, l["start"] + r.choice([-0.5, 0.25, 1])), 2)
            elif what == 1: l["duration"] = r.choice([2, 2.5, 3, 4])
            elif what == 2: l["transition"] = {"preset": r.choice(["fade", "tear", "fade"]), "duration": r.choice([0.3, 0.8, 1.4])}
            elif what == 3: l.pop("transition", None)
            elif what == 4 and l.get("layers"): l["layers"][-1]["opacity"] = r.choice([0.4, 0.7, 1])
            elif what == 5: s["shared"]["twin"]["layers"][0]["color"] = r.choice(["#FFFFFF", "#FF00FF"])
            elif what == 6: s["layers"].insert(i, copy.deepcopy(l))
            elif what == 7 and len(s["layers"]) > 6: del s["layers"][i]
            elif what == 8: s["music"]["offset"] = r.choice([0, 0.2, 1])
            elif what == 9: l["effects"] = r.choice([[], [{"effect": "blur", "when": "in"}]])
        for n in range(60):
            if n % 7 == 6: s = copy.deepcopy(r.choice(past))        # undo
            else: edits()
            past.append(copy.deepcopy(s)); a, b = kept(k, s, d), fresh(s, d)
            for t in (r.uniform(0, 12), r.choice([l["start"] + 0.2 for l in s["layers"]]), r.choice([l["start"] + l["duration"] + 0.1 for l in s["layers"]])): assert seen(a, t) == seen(b, t), (n, t, s)


def test_what_a_neighbour_did_to_it_is_taken_back():
    def tails(sc): return [(l.tail, l.units[0].sprite.tail, tails(l.units[0].sprite.scene)) if l.is_slide else l.tail for l in sc.layers]
    s = scene(slide(0, box(200), slide(0, box(400), name="In", scale=0.4)), slide(3, box(300), transition={"preset": "fade", "duration": 1.4})); k = keep.Keep(); long = tails(kept(k, s))
    for tr in ({"preset": "fade", "duration": 0.4}, None, {"preset": "fade", "duration": 1.4}): s["layers"][1]["transition"] = tr; assert tails(kept(k, s)) == tails(fresh(s)), tr
    assert tails(kept(k, s)) == long


def test_a_file_that_was_changed_is_read_again():
    with tempfile.TemporaryDirectory() as d:
        s = full(d); k = keep.Keep(); a = seen(kept(k, s, d), 7.5); Image.new("RGB", (200, 200), "#FF00FF").save(os.path.join(d, "a.png"))
        b = seen(kept(k, s, d), 7.5); assert a != b == seen(fresh(s, d), 7.5)


def test_who_had_it_is_named_and_not_everything_is_kept():
    s = scene(slide(0, box(200)), slide(3, box(300))); k = keep.Keep(); a = kept(k, s); s["layers"][1]["layers"][1]["color"] = "#00FF00"; b = kept(k, s)
    assert a.turn in k.owners and b.turn not in k.owners
    for i in range(keep.SPARE + 20): s["layers"][1]["layers"][1]["size"] = [300, 100 + i]; kept(k, s)
    assert sum(map(len, k.made.values())) <= keep.SPARE + 2 and keep.NOW is None


def test_a_project_opened_again_knows_what_was_found():
    """What drawing a slide has told is on the disk; another picture or a slide with something to warn of is looked at again."""
    from motion import collage
    was = os.environ.get("WEMOTION_CACHE"); drawn, real = [0], collage.place
    def counted(*a, **k): drawn[0] += 1; return real(*a, **k)
    def opened(s, d): drawn[0] = 0; sc = kept(keep.Keep(), s, d); return seen(sc, 1.0), drawn[0]
    with tempfile.TemporaryDirectory() as d, tempfile.TemporaryDirectory() as c:
        os.environ["WEMOTION_CACHE"] = c; collage.place = counted
        try:
            s = full(d); plain = seen(fresh(s, d), 1.0); first, n = opened(s, d); again, m = opened(s, d)
            assert first == again == plain and m < n / 2, (n, m)
            Image.new("RGB", (900, 500), "#40C060").save(os.path.join(d, "a.png")); assert opened(s, d)[0] == seen(fresh(s, d), 1.0)
            for f in os.listdir(os.path.join(c, "rest")): open(os.path.join(c, "rest", f), "w").close()      # a broken note is no note
            assert opened(s, d)[0] == seen(fresh(s, d), 1.0)
            bad = scene(slide(0, box(200), {"type": "image", "src": "gone.png", "position": [400, 270]}))
            assert opened(bad, d)[0] == opened(bad, d)[0] == seen(fresh(bad, d), 1.0) and "gone.png" in str(opened(bad, d)[0])
        finally:
            collage.place = real
            if was is None: os.environ.pop("WEMOTION_CACHE")
            else: os.environ["WEMOTION_CACHE"] = was


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
