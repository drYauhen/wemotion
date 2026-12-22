"""Checks for scrolling lyric lines (motion/scroll.py). Run: .venv/bin/python -m pytest tests"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from motion import lyrics, scroll
from motion.scene import Scene

W, H = 960, 540


def line(i, start, words, kind="lead", section="Chorus"):
    """words: [(text, seconds)] sung one after another from `start`."""
    out, t = [], start
    for j, (x, d) in enumerate(words):
        out.append({"id": f"L{i}.W{j + 1}", "text": x, "core": x.strip(",!").lower(), "start_s": t, "end_s": t + d}); t += d
    return {"id": f"L{i}", "kind": kind, "section": section, "text": " ".join(w for w, _ in words), "words": out}


def song(*lines):
    return {"duration_s": 60, "lines": list(lines), "sections": [
        {"kind": "verse", "name": "Verse", "start_s": 0, "end_s": 10}, {"kind": "chorus", "name": "Chorus", "start_s": 10, "end_s": 60}]}


SLOW = line(2, 10, [("I", 0.6), ("fly", 1.4), ("so", 0.5), ("high", 1.5)])
QUICK = line(3, 14, [("Too", 0.2), ("high", 0.2), ("to", 0.15), ("cry", 2.0)])
VERSE = line(1, 5, [("You", 0.3), ("walked", 0.4), ("out", 1.0)], section="Verse")
SONG = song(VERSE, SLOW, QUICK)


def scene(sng=SONG, size=(W, H), **layer):
    return Scene({"width": size[0], "height": size[1], "fps": 30, "duration": 60, "_song": sng,
                  "layers": [{"type": "lyrics", "font": ["Arial Black"], "hero_font": ["Arial Black"], **layer}]})


def table(sng=SONG, **layer):
    return {l["id"]: l for l in lyrics.cast_table(layer, sng)["lines"]}


def rows(sc): return [u for u in sc.layers[0].units if isinstance(u.sprite, scroll.Word)]


def test_plates_unless_asked():
    a, b = scene(), scene(sections={"chorus": {"scroll": False}}, lines={"L2": {"scroll": "off"}})
    assert not rows(a) and not rows(b)
    for t in (6, 12, 15): assert a.render(t).tobytes() == b.render(t).tobytes()


def test_auto_follows_the_rule():
    t = table(sections={"chorus": {"scroll": "auto"}})
    assert t["L1"]["scroll"] is None and t["L1"]["suggest"]
    assert t["L2"]["mode"] in ("follow", "steady") and t["L3"]["mode"] == "jump"
    long = line(4, 20, [(w, 1.5) for w in "one two three four five six seven eight".split()])
    assert table(song(long))["L4"]["suggest"] == "jump"          # long, although slow
    assert table(song(line(5, 20, [("go", 0.15)] * 6)))["L5"]["rushed"] and not t["L2"]["rushed"]


def test_line_wins_over_section():
    t = table(sections={"chorus": {"scroll": "steady"}}, lines={"L3": {"scroll": "off"}, "L1": {"scroll": "jump"}})
    assert (t["L1"]["mode"], t["L2"]["mode"], t["L3"]["scroll"]) == ("jump", "steady", None)


def test_sung_word_is_in_the_middle():
    for mode, slack in (("jump", 0.02), ("follow", 0.12)):
        sc = scene(sections={"chorus": {"scroll": mode}})
        us = {u.uid: u for u in rows(sc)}
        assert set(us) == {w["id"] for L in (SLOW, QUICK) for w in L["words"]}
        for L in (SLOW, QUICK):
            for w in L["words"]:
                u = us[w["id"]]; t = scroll._key(w) if mode == "follow" else w["start_s"] + 0.07
                u.sprite.at(t)
                assert abs(u.sprite.pos[0] - W / 2) < slack * W, (mode, w["text"], u.sprite.pos)
                assert u.cues["show"] < t < u.cues["gone"]


def test_the_row_never_runs_back():
    for mode in scroll.MODES + ("auto",):
        mv = rows(scene(sections={"chorus": {"scroll": mode}}))[0].sprite.row
        xs = [mv(9 + i / 100) for i in range(900)]
        assert all(b >= a - 0.01 for a, b in zip(xs, xs[1:])), mode


def test_comes_in_and_leaves():
    sc = scene(song(SLOW, QUICK), sections={"chorus": {"scroll": "auto"}})
    assert sc.render(9.0).getbbox() is None and sc.render(12).getbbox() and sc.render(30).getbbox() is None
    assert sc.render(12).tobytes() == scene(song(SLOW, QUICK), sections={"chorus": {"scroll": "auto"}}).render(12).tobytes()   # any frame alone


def test_a_pause_starts_a_new_row():
    late = line(3, 30, [("cry", 1.0)])
    assert len({id(u.sprite.row) for u in rows(scene(sections={"chorus": {"scroll": "auto"}}))}) == 1
    assert len({id(u.sprite.row) for u in rows(scene(song(SLOW, late), sections={"chorus": {"scroll": "auto"}}))}) == 2


def test_long_word_fits_a_tall_frame():
    sc = scene(song(line(2, 10, [("impossible", 1.0)])), size=(540, 960), sections={"chorus": {"scroll": "auto"}})
    x0, _, x1, _ = sc.render(10.4).getbbox()
    assert x0 > 0 and x1 < 540


def test_every_look_can_scroll():
    from motion import looks
    for l in looks.listing():
        look = looks.resolve(l["name"]); r = scroll.recipe(look)
        c, k, e = (looks.color(look, r[x]) for x in ("color", "key", "line"))
        assert scroll._lum(c) - scroll._lum(e) > 40 and scroll._lum(k) - scroll._lum(e) > 25, l["name"]


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
