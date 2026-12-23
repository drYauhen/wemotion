"""Checks for effects on the words of a song (motion/lights.py). Run: .venv/bin/python tests/test_words.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from motion import lights, lyrics
from motion.music import Clock
from motion.scene import Scene
from test_around import line, song

BEATS = {"bpm": 120, "period": 0.5, "beat_s": [k * 0.5 for k in range(80)], "downbeat_s": [k * 2.0 for k in range(20)]}
SONG = song(line(1, 5, "I don't cry, I fly!"), line(2, 8, "I fly so high!"), line(3, 20, "Too high to cry, too free to lie"))
SONG["sections"] = [{"kind": "verse", "name": "Verse 1", "start_s": 0, "end_s": 7.5}, {"kind": "chorus", "name": "Chorus", "start_s": 7.5, "end_s": 60}]
for l, s in zip(SONG["lines"], ("Verse 1", "Chorus", "Chorus")): l["section"] = s


def scene(sng=SONG, **layer):
    sc = Scene({"width": 960, "height": 540, "fps": 30, "duration": 30, "_song": sng, "_clock": Clock(BEATS, SONG["sections"]),
                "layers": [{"type": "lyrics", "font": ["Arial Black"], "hero_font": ["Arial Black"], **layer}]})
    assert not sc.warnings, sc.warnings
    return sc


def told(sc): return {u.uid: u for u in sc.layers[0].units if u.marks is not None}
def lit(sc, t):
    """The words with a drawn effect at t."""
    l = sc.layers[0]; return {u.uid for u in told(sc).values() for s in l.stays(u, t) if lights.seen(s, l.glows, t)[1]}
def pushed(sc, t):
    l = sc.layers[0]; return {u.uid for u in told(sc).values() for s in l.stays(u, t) if u.cues["show"] <= t <= u.cues["gone"] and lights.seen(s, l.glows, t)[2]}


def test_moments():
    sc = scene(); l = sc.layers[0]; us = told(sc)
    assert {"in", "out", "line", "line_out", "beat", "section"} == sc.has(l), sc.has(l)
    ms = {k: l.word_moments(us[k]) for k in ("L1.W1", "L1.W2")}
    assert "line" in ms["L1.W1"][0].kinds and "line" not in ms["L1.W2"][0].kinds and abs(ms["L1.W2"][0].time - 5.4) < 0.4
    assert len([t for t in l.happened("line", 0, 30)]) == 3 and len(l.happened("in", 0, 30)) == len(us)
    assert us["L1.W1"].section == ("verse", "Verse 1") and sc.layout()[0]["roles"] and sc.layout()[0]["implied"]["effect"] == "bounce"


def test_which_words():
    sp = {"effect": "sparks", "when": "in"}; t = 5.6
    assert lit(scene(effects=[sp]), t) and not lit(scene(), t)
    roles = {u.role for u in told(scene()).values()}; r = sorted(roles)[0]
    for r in roles:
        sc = scene(effects=[{**sp, "roles": [r]}]); us = told(sc)
        for x in np.arange(5, 24, 0.5): assert all(us[k].role == r for k in lit(sc, x))
    sc = scene(effects=[{**sp, "sections": ["chorus"]}]); assert not lit(sc, t) and lit(sc, 8.6)
    sc = scene(effects=[{**sp, "when": "line"}]); assert set().union(*(lit(sc, x) for x in np.arange(5, 24, 0.1))) == {"L1.W1", "L2.W1", "L3.W1"}


def test_words_bob():
    sc = scene(); assert pushed(sc, 6.05) and sc.layers[0].implied
    assert not pushed(scene(effects=[{"effect": "bounce", "off": True}]), 6.05)
    v = scene(sections={"verse": {"beat": False}}); assert not pushed(v, 6.05) and pushed(v, 9.05) and v.layers[0].implied["sections"] == ["chorus"]
    own = scene(effects=[dict(lyrics.BOB)]); assert not own.layers[0].implied      # taken into its own settings it looks the same
    for t in (5.45, 6.05, 7.2, 9.05, 21.1): assert np.array_equal(np.asarray(sc.render(t)), np.asarray(own.render(t))), t
    hop = scene(effects=[{"effect": "bounce", "height": 60, "squash": 0, "weak": 1}]); assert not np.array_equal(np.asarray(hop.render(6.7)), np.asarray(sc.render(6.7)))


if __name__ == "__main__":
    for k, f in list(globals().items()):
        if k.startswith("test_"): f(); print("ok", k)
