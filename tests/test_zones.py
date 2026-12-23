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
LEFT = {"Left": {"box": [0, 0, 0.5, 1]}, "Low": {"box": [0.1, 0.8, 0.8, 0.2], "size": 0.5}}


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


def test_the_design_decides():
    sc = scene(slide(0, 5.9, zones=LEFT, text_zone="Left"), slide(5.9, 10.9, zones=LEFT), lyr={"sections": {"verse": {"angle": 0}}})
    plain = scene(lyr={"sections": {"verse": {"angle": 0}}})
    assert inside(box(sc, 1), (0, 0, 960, 1080)) and not inside(box(plain, 1), (0, 0, 960, 1080))
    for n in (2, 3): assert box(sc, n) == box(plain, n)     # no "lines go here", or no slide: as usual


def test_a_line_wins_and_a_lost_name_does_not_hurt():
    a = slide(0, 30, zones=LEFT, text_zone="Left")
    low, left = (192, 864, 1536, 216), (0, 0, 960, 1080)
    sc = scene(a, lyr={"sections": {"verse": {"zone": "Low"}}, "lines": {"L2": {"zone": "Left"}, "L3": {"zone": "Gone"}, "L5": {"zone": False}}})
    assert inside(box(sc, 1), low) and inside(box(sc, 2), left) and not inside(box(sc, 2), low) and inside(box(sc, 3), left)
    assert box(sc, 5) == box(scene(), 5) and high(sc, 1) < 0.8 * high(sc, 2)


def test_one_verse_only():
    sc = scene(slide(0, 30, zones=LEFT), lyr={"sections": {"Verse 1": {"zone": "Low"}, "Chorus #2": {"zone": "Left"}}}); plain = scene()
    assert inside(box(sc, 1), (192, 864, 1536, 216)) and box(sc, 4) == box(plain, 4)
    assert box(sc, 3) == box(plain, 3) and inside(box(sc, 5), (0, 0, 960, 1080))


def test_size_without_a_zone():
    a, b = scene(), scene(lyr={"lines": {"L3": {"size": 0.7}}})
    wide = lambda sc: sum(u.sprite.img.width for u in units(sc, 3))
    assert 0.6 < wide(b) / wide(a) < 0.85 and box(b, 5) == box(a, 5)


def test_panels_are_zones():
    kids = [slide(0, 20, name=str(i)) for i in range(3)]
    sc = scene(slide(0, 20, kids, panels={"gap": 30, "margin": 30}, zones={"panel 2": {"size": 0.5}}, text_zone="panel 1"), lyr={"lines": {"L2": {"zone": "panel 2"}, "L3": {"zone": "panel 3"}}})
    for n, x in ((1, 30), (2, 660), (3, 1290)): assert inside(box(sc, n), (x, 30, 600, 1020)), (n, box(sc, n))
    assert high(sc, 2) < 0.8 * high(sc, 1)
    own = scene(*kids, panels={"gap": 30, "margin": 30}, text_zone="panel 2")     # panels of the project itself
    assert inside(box(own, 1), (660, 30, 600, 1020))


def test_slides_in_slides():
    small = slide(1, 12, zones={"All": {"box": [0, 0, 1, 1]}}, text_zone="All", size=[800, 600], position=[1400, 700], scale=0.5)
    sc = scene(slide(4, 18, [small], **{"from": 1}))       # on screen from 4 to 15
    r = sc.spec["_rooms"][-1]; assert (r["from"], r["to"]) == (4, 15) and r["zones"]["All"][:4] == (1200, 550, 400, 300)
    assert inside(box(sc, 2), (1200, 550, 400, 300)) and box(sc, 1) == box(scene(), 1)
    shared = Scene({**scene().spec, "shared": {"a": {"layers": [], "zones": LEFT, "text_zone": "Left"}}, "layers": [{"type": "slide", "use": "a", "start": 0, "duration": 9}, {"type": "lyrics"}]})
    assert inside(box(shared, 1), (0, 0, 960, 1080))


def test_a_line_goes_with_its_slide():
    a = slide(0, 5.9, zones=LEFT, text_zone="Left"); sc = scene(a)
    assert all(u.cues["gone"] == 5.9 for u in units(sc, 1))
    cut = scene({**a, "duration": 3.5})       # words are still sung when the slide goes: they are not lost
    assert all(u.cues["gone"] > 4.5 for u in units(cut, 1)) and inside(box(cut, 1), (0, 0, 960, 1080))
    layer = sc.layers[-1]
    for u in units(scene(slide(0, 9, zones=LEFT, text_zone="Left"), lyr={"sections": {"verse": {"exit": "knock"}}}), 1):
        st = layer.state(u, 6.3); assert abs(st.get("x", 0)) < 1 and st["y"] > 50       # down, not sideways
    late = scene({**a, "duration": 5.94}); assert all("out" not in u.marks or u.marks["out"] < 5.94 for u in units(late, 1))


def test_stairs_and_odd_values():
    sc = scene(slide(0, 30, zones=LEFT, text_zone="Left"), lyr={"stair_words": ["i"]}); assert inside(box(sc, 3), (0, 0, 960, 1080))
    for z in ({"Left": {"box": [0, 0, 0, 1]}}, {"Left": {"box": "x"}}, {"Left": None}, {}, None, {"Left": {"box": [0.4, 0.4, 0.02, 0.02]}}):
        scene(slide(0, 30, zones=z, text_zone="Left"), lyr={"lines": {"L1": {"zone": "Left", "size": "big"}}}).render(3, scale=0.2)
    sc = Scene({"width": 1080, "height": 1920, "fps": 30, "duration": 30, "_song": SONG, "zones": {"Low": {"box": [0, 0.7, 1, 0.3]}}, "text_zone": "Low", "layers": [{"type": "lyrics"}]})
    assert inside(box(sc, 1), (0, 1344, 1080, 576)) and zones.names(sc.spec["_rooms"]) == {"Low"}


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
