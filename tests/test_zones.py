"""Checks for the zones of lyric lines (motion/zones.py). Run: .venv/bin/python tests/test_zones.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from motion import zones
from motion.scene import Scene

W, H = 1920, 1080


def line(i, start, text, step=0.4, section="Verse 1"):
    ws = [{"id": f"L{i}.W{j + 1}", "text": x, "start_s": start + j * step, "end_s": start + (j + 1) * step} for j, x in enumerate(text.split())]
    return {"id": f"L{i}", "kind": "lead", "section": section, "text": text, "words": ws}


SONG = {"lines": [line(1, 1, "You packed your records and you took the car"), line(2, 6, "You bet I'd crumble at the corner bar"),
                  line(3, 11, "I don't cry, I fly!", section="Chorus"), line(4, 16, "But I fix my face and see it through", section="Verse 2"),
                  line(5, 21, "I fly so high!", section="Chorus")],
        "sections": [{"kind": "verse", "name": "Verse 1", "start_s": 0, "end_s": 10.9}, {"kind": "chorus", "name": "Chorus", "start_s": 11, "end_s": 15.9},
                     {"kind": "verse", "name": "Verse 2", "start_s": 16, "end_s": 20.9}, {"kind": "chorus", "name": "Chorus", "start_s": 21, "end_s": 30}]}
def zone(name, b, **k): return {"type": "zone", "name": name, "box": b, **k}


LEFT, LOW = zone("Left", [0, 0, 0.5, 1]), zone("Low", [0.1, 0.8, 0.8, 0.2], size=0.5, only=True)
HALF, FOOT = (0, 0, 960, 1080), (192, 864, 1536, 216)


def slide(start, end, layers=(), **k): return {"type": "slide", "start": start, "duration": end - start, "layers": list(layers), **k}


def scene(*slides, lyr=None, **project):
    return Scene({"width": W, "height": H, "fps": 30, "duration": 30, "_song": SONG, **project,
                  "layers": [*slides, {"type": "lyrics", "font": ["Arial Black"], "hero_font": ["Arial Black"], **(lyr or {})}]})


def units(sc, n): return [u for u in sc.layers[-1].units if u.uid.startswith(f"L{n}.")]


def box(sc, n):
    b = [(u.sprite.pos[0] - u.sprite.pivot[0], u.sprite.pos[1] - u.sprite.pivot[1], *u.sprite.img.size) for u in units(sc, n)]
    return min(x for x, *_ in b), min(y for _, y, *_ in b), max(x + w for x, _, w, _ in b), max(y + h for _, y, _, h in b)


def inside(b, z, slack=36):      # plates are laid a little askew and have a shadow
    return b[0] >= z[0] - slack and b[1] >= z[1] - slack and b[2] <= z[0] + z[2] + slack and b[3] <= z[1] + z[3] + slack


def high(sc, n): return max(u.sprite.img.height for u in units(sc, n))


def test_a_zone_takes_the_lines_of_its_time():
    flat = {"sections": {"verse": {"angle": 0}}}; plain = scene(lyr=flat)
    for sc in (scene({**LEFT, "start": 0, "duration": 5.9}, lyr=flat), scene(slide(0, 5.9, [LEFT]), slide(5.9, 10.9), lyr=flat)):
        assert inside(box(sc, 1), HALF) and not inside(box(plain, 1), HALF)
        for n in (2, 3): assert box(sc, n) == box(plain, n)     # no zone then: as usual


def test_one_zone_over_two_slides_and_over_an_empty_one():
    sc = scene(slide(0, 5.9), slide(5.9, 10.9), slide(0, 10, name="Eagle"), {**LEFT, "duration": 10.9})
    assert inside(box(sc, 1), HALF) and inside(box(sc, 2), HALF) and box(sc, 3) == box(scene(), 3)


def test_the_highest_zone_wins():
    right = zone("Right", [0.5, 0, 0.5, 1]); r = (960, 0, 960, 1080)
    assert inside(box(scene(LEFT, right), 1), r) and inside(box(scene(right, LEFT), 1), HALF)
    assert inside(box(scene(slide(0, 30, [LEFT]), right), 1), r)               # above the slides under it
    assert inside(box(scene(slide(0, 30, [LEFT]), slide(0, 30)), 1), HALF)     # a slide without zones hides none
    assert inside(box(scene(LEFT, {**right, "only": True}), 1), HALF)


def test_a_line_wins_and_a_lost_name_does_not_hurt():
    sc = scene(slide(0, 30, [LEFT, LOW]), lyr={"sections": {"verse": {"zone": "Low"}}, "lines": {"L2": {"zone": "Left"}, "L3": {"zone": "Gone"}, "L5": {"zone": False}}})
    assert inside(box(sc, 1), FOOT) and inside(box(sc, 2), HALF) and not inside(box(sc, 2), FOOT) and inside(box(sc, 3), HALF)
    assert box(sc, 5) == box(scene(), 5) and high(sc, 1) < 0.8 * high(sc, 2)


def test_one_verse_only():
    left = {**LEFT, "only": True}
    sc = scene(left, LOW, lyr={"sections": {"Verse 1": {"zone": "Low"}, "Chorus #2": {"zone": "Left"}}}); plain = scene()
    assert inside(box(sc, 1), FOOT) and box(sc, 4) == box(plain, 4)
    assert box(sc, 3) == box(plain, 3) and inside(box(sc, 5), HALF)
    everything = scene(LOW, lyr={"sections": {"default": {"zone": "Low"}}}); assert all(inside(box(everything, n), FOOT) for n in range(1, 6))


def test_one_name_at_two_times():
    sc = scene({**LEFT, "duration": 5.9, "only": True}, {**LEFT, "start": 5.9, "box": [0.5, 0, 0.5, 1], "only": True}, lyr={"sections": {"verse": {"zone": "Left"}}})
    assert inside(box(sc, 1), HALF) and inside(box(sc, 2), (960, 0, 960, 1080))


def test_size_without_a_zone():
    a, b = scene(), scene(lyr={"lines": {"L3": {"size": 0.7}}})
    wide = lambda sc: sum(u.sprite.img.width for u in units(sc, 3))
    assert 0.6 < wide(b) / wide(a) < 0.85 and box(b, 5) == box(a, 5)


def test_panels_are_zones():
    kids = [slide(0, 20, name=str(i)) for i in range(3)]; pn = {"gap": 30, "margin": 30}
    lyr = {"sections": {"default": {"zone": "panel 1"}}, "lines": {"L2": {"zone": "panel 2", "size": 0.5}, "L3": {"zone": "panel 3"}}}
    for sc in (scene(slide(0, 20, kids, panels=pn), lyr=lyr), scene(*kids, panels=pn, lyr=lyr)):     # also those of the project itself
        for n, x in ((1, 30), (2, 660), (3, 1290)): assert inside(box(sc, n), (x, 30, 600, 1020)), (n, box(sc, n))
        assert high(sc, 2) < 0.8 * high(sc, 1)
    assert box(scene(slide(0, 20, kids, panels=pn)), 1) == box(scene(), 1)      # a panel does not catch lines by itself
    kids[1] = slide(0, 20, [zone("All", [0, 0, 1, 1])]); assert inside(box(scene(slide(0, 20, kids, panels=pn)), 1), (660, 30, 600, 1020))


def test_the_free_panel_follows_the_figure():
    kids = [slide(0, 30, name=str(i)) for i in range(3)]; pn = {"gap": 30, "margin": 30}; at = {0: 30, 1: 660, 2: 1290}
    dot = {"type": "shape", "shape": "rect", "size": [200, 600], "color": "#ff0000", "position": [330, 540]}
    girl = {**dot, "move": {"x": [[0, 0], [5.2, 0], [6, 630], [10.4, 630], [11, 1260], [20.4, 1260], [21, 0]]}}
    free = {"sections": {"default": {"zone": "free panel"}}}
    def where(sc): return [next((n for n, x in at.items() if inside(box(sc, k), (x, 30, 600, 1020))), None) for k in range(1, 6)]
    # she is in 1, 2, 3, 3 and 1 again: the panel she left, first the nearest one
    for g in (girl, slide(0, 30, [{**dot, "position": [100, 300]}], size=[200, 600], position=[330, 540], in_panels="over", move=girl["move"])):
        sc = scene(slide(0, 30, [*kids, g], panels=pn), lyr=free); assert where(sc) == [1, 0, 1, 1, 2], (where(sc), [(r.get("walk"), r["box"]) for r in sc.spec["_rooms"]])
        assert where(scene(*kids, g, panels=pn, lyr=free)) == [1, 0, 1, 1, 2]
    # in the time of the slide: it is trimmed and begins later
    assert where(scene(slide(2, 30, [*kids, girl], panels=pn, **{"from": 2}), lyr=free)) == [1, 0, 1, 1, 2]
    # a figure without a move: one layer for every place
    stands = [slide(a, b, [dot], in_panels="over", size=[210, 610], position=[330 + 630 * n, 540]) for a, b, n in ((0, 5.5, 2), (5.5, 30, 0))]
    assert where(scene(*kids, *stands, panels=pn, lyr=free)) == [1, 2, 2, 2, 2]
    # she comes back while the line is still there: not under her
    back = {**girl, "move": {"x": [[0, 0], [5.2, 0], [6, 630], [8.4, 630], [8.6, 0]]}}
    assert where(scene(*kids, back, panels=pn, lyr=free))[1] == 2
    # nobody walks: as if no zone was named
    plain = scene(); lone = scene(*kids, panels=pn, lyr=free); assert box(lone, 1) == box(plain, 1)
    wide = {**dot, "size": [1900, 1000], "position": [960, 540], "move": {"x": [[0, 0], [30, 50]]}}      # a background with a slow camera is no figure
    assert box(scene(wide, *kids, panels=pn, lyr=free), 1) == box(plain, 1)


def test_slides_in_slides():
    small = slide(1, 12, [zone("All", [0, 0, 1, 1])], size=[800, 600], position=[1400, 700], scale=0.5)
    sc = scene(slide(4, 18, [small], **{"from": 1}))       # on screen from 4 to 15
    r = sc.spec["_rooms"][-1]; assert (r["from"], r["to"]) == (4, 15) and r["box"][:4] == (1200, 550, 400, 300)
    assert inside(box(sc, 2), (1200, 550, 400, 300)) and box(sc, 1) == box(scene(), 1)
    shared = Scene({**scene().spec, "shared": {"a": {"layers": [LEFT]}}, "layers": [{"type": "slide", "use": "a", "start": 0, "duration": 9}, {"type": "lyrics"}]})
    assert inside(box(shared, 1), HALF)


def test_a_line_goes_with_its_zone():
    a = {**LEFT, "duration": 5.9}; sc = scene(a)
    assert all(u.cues["gone"] == 5.9 for u in units(sc, 1))
    cut = scene({**a, "duration": 3.5})       # words are still sung when the zone goes: they are not lost
    assert all(u.cues["gone"] > 4.5 for u in units(cut, 1)) and inside(box(cut, 1), HALF)
    two = scene({**LEFT, "duration": 4.2}, {**LEFT, "start": 4.2, "duration": 20}); one = scene(LEFT)     # cut in two in the middle of a line
    assert [u.cues["gone"] for u in units(two, 1)] == [u.cues["gone"] for u in units(one, 1)] and box(two, 1) == box(one, 1)
    layer = sc.layers[-1]
    for u in units(scene({**LEFT, "duration": 9}, lyr={"sections": {"verse": {"exit": "knock"}}}), 1):
        st = layer.state(u, 6.3); assert abs(st.get("x", 0)) < 1 and st["y"] > 50       # down, not sideways
    late = scene({**a, "duration": 5.94}); assert all("out" not in u.marks or u.marks["out"] < 5.94 for u in units(late, 1))


def test_it_is_not_drawn():
    pic = {"type": "shape", "shape": "rect", "size": [300, 300], "color": "#ff0000", "position": [500, 500]}
    for k in ({}, {"collage": {"in": {"preset": "burst"}}}, {"relay": {"every": "beat"}}, {"inside_effects": [{"effect": "flash"}]}):
        a, b = (Scene({"width": W, "height": H, "fps": 30, "duration": 4, "layers": [slide(0, 4, ls, **k)]}) for ls in ([pic], [pic, LEFT]))
        for t in (0.2, 2): assert a.render(t, scale=0.2).tobytes() == b.render(t, scale=0.2).tobytes(), k
        assert b.layers[0].units[0].sprite.scene.layout()[1]["box"] == [0, 0, 0, 0]


def test_fit_to_the_figure_keeps_the_place():
    from motion import tools
    pic = {"type": "shape", "shape": "rect", "size": [400, 300], "color": "#ff0000", "position": [600, 500]}
    got = tools.fit_slide(slide(0, 4, [pic, zone("In", [600 / W - 0.05, 500 / H - 0.05, 0.1, 0.1])]), {"width": W, "height": H, "fps": 30, "duration": 4, "layers": []})
    (w, h), b = got["size"], got["layers"][1]["box"]; x, y = got["layers"][0]["position"]
    assert abs((b[0] + b[2] / 2) * w - x) < 1 and abs((b[1] + b[3] / 2) * h - y) < 1 and abs(b[2] * w - 192) < 1


def test_stairs_and_odd_values():
    sc = scene(LEFT, lyr={"stair_words": ["i"]}); assert inside(box(sc, 3), HALF)
    for z in ({"box": [0, 0, 0, 1]}, {"box": "x"}, {}, {"box": [0.4, 0.4, 0.02, 0.02]}, {"box": [0, 0, 1, 1], "size": "big", "duration": "x", "name": None}):
        scene({"type": "zone", **z}, lyr={"lines": {"L1": {"zone": "Left", "size": "big"}}}).render(3, scale=0.2)
    sc = Scene({"width": 1080, "height": 1920, "fps": 30, "duration": 30, "_song": SONG, "layers": [zone("Low", [0, 0.7, 1, 0.3]), {"type": "lyrics"}]})
    assert inside(box(sc, 1), (0, 1344, 1080, 576)) and zones.names(sc.spec["_rooms"]) == {"Low"}


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
