"""Checks for lyric lines around a figure (motion/around.py). Run: .venv/bin/python tests/test_around.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from motion import around, lyrics
from motion.scene import Scene

W, H = 960, 540


def line(i, start, text, step=0.4, section="Chorus"):
    ws = [{"id": f"L{i}.W{j + 1}", "text": x, "start_s": start + j * step, "end_s": start + (j + 1) * step} for j, x in enumerate(text.split())]
    return {"id": f"L{i}", "kind": "lead", "section": section, "text": text, "words": ws}


def song(*lines):
    return {"lines": list(lines), "sections": [{"kind": "chorus", "name": "Chorus", "start_s": 0, "end_s": 60}]}


SONG = song(line(1, 5, "I don't cry, I fly!"), line(2, 8, "I fly so high!"), line(3, 20, "Too high to cry, too free to lie"))
FIGURE = {"type": "shape", "name": "Dancer", "size": [160, 400], "color": "#00FF00", "position": [480, 270]}
ALL = {"sections": {"chorus": {"around": True}}, "divider": "Dancer"}


def scene(figure=FIGURE, sng=SONG, **layer):
    return Scene({"width": W, "height": H, "fps": 30, "duration": 40, "_song": sng,
                  "layers": ([figure] if figure else []) + [{"type": "lyrics", "font": ["Arial Black"], "hero_font": ["Arial Black"], **layer}]})


def words(text): return line(1, 0, text)["words"]


def plates(sc): return {u.uid: (u.sprite.pos[0] - u.sprite.img.width / 2, u.sprite.pos[0] + u.sprite.img.width / 2, u) for u in sc.layers[-1].units}


def green(sc, t): return sc.render(t).convert("RGB").getpixel((480, 270)) == (0, 255, 0)


def test_break():
    for text, first in (("I don't cry, I fly!", 3), ("High, high, high, look at me go!", 3), ("You walked out, and the night walked in", 3),
                        ("Up on the fire escape at break of day", 5), ("one two three four", 2)):
        assert around.find_break(words(text)) == first, text
    assert around.find_break(words("I fly so high!"), "L1.W2") == 1 and around.find_break(words("Go!")) == 1
    assert around.find_break(words("a b, c d"), "L9.W9") == 2       # a lost word: as if nothing was asked
    split = [{"id": "L1.W1", "text": "high"}, {"id": "L1.W1b", "text": "look"}, {"id": "L1.W2", "text": "at"}, {"id": "L1.W3", "text": "me"}]
    assert around.marks(split) == [1]                                # high—look


def test_nearest_setting_wins():
    t = {l["id"]: l for l in lyrics.cast_table({"sections": {"chorus": {"scroll": "auto"}}, "lines": {"L1": {"around": True}}}, SONG)["lines"]}
    assert t["L1"]["around"] and t["L1"]["scroll"] is None and t["L1"]["break"] == "L1.W4" and not t["L2"]["around"] and t["L2"]["scroll"]
    t = {l["id"]: l for l in lyrics.cast_table({**ALL, "lines": {"L2": {"scroll": "jump"}, "L3": {"scroll": False}}}, SONG)["lines"]}
    assert t["L1"]["around"] and t["L1"]["divider"] == "Dancer" and t["L2"]["scroll"] == "jump" and not t["L2"]["around"]
    assert not t["L3"]["around"] and t["L3"]["scroll"] is None


def test_words_leave_the_figure_free():
    for x in (480, 380):
        p = plates(scene({**FIGURE, "position": [x, 270]}, **ALL))
        for L, first in ((SONG["lines"][0], 3), (SONG["lines"][2], 4)):
            for j, w in enumerate(L["words"]):
                a, b, _ = p[w["id"]]; slack = 14     # plates are laid a little askew
                assert (b <= x - 80 + slack and a > -slack) if j < first else (a >= x + 80 - slack and b < W + slack), (w["text"], a, b)


def test_the_figure_comes_with_its_lines():
    sc = scene(**ALL)
    assert sc.layers[0].visits == [(5 - around.EARLY, around.visits(lyrics._plan(ALL, SONG)[2], ALL)["Dancer"][0][1]), sc.layers[0].visits[1]]
    assert [green(sc, t) for t in (3, 6.5, 7.9, 9.5, 15, 21, 30)] == [False, True, True, True, False, True, False]
    assert sc.render(3, rest=True).convert("RGB").getpixel((480, 270)) == (0, 255, 0)      # the editor always shows it
    assert green(sc, 6.5)       # any order of frames
    alone = scene(sections={"chorus": {"around": True}})
    assert alone.layers[0].visits is None and green(alone, 3)       # not asked for: an ordinary layer


def test_free_room_without_a_figure():
    p = plates(scene(None, sections={"chorus": {"around": True}}, space=0.4))
    assert p["L1.W3"][1] < W * 0.3 + 14 and p["L1.W4"][0] > W * 0.7 - 14
    assert any("Ghost" in w for w in scene(None, sections={"chorus": {"around": True}}, divider="Ghost").warnings)


def test_a_new_line_finds_the_place_free():
    sc = scene(**ALL); p = plates(sc); layer = sc.layers[-1]
    for i in (1, 2, 3, 4, 5):
        u = p[f"L1.W{i}"][2]; st = layer.state(u, 8.0)
        assert abs(st.get("x", 0)) > 350, (i, st)
    assert abs(layer.state(p["L1.W5"][2], 7.0).get("x", 0)) < 1


def test_one_word_and_tall_frames():
    scene(sng=song(line(1, 5, "Fly!")), **ALL).render(5.5)
    sc = Scene({"width": 540, "height": 960, "fps": 30, "duration": 40, "_song": SONG, "layers": [{**FIGURE, "position": [270, 480]}, {"type": "lyrics", **ALL}]})
    sc.render(6.5)


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
