"""Figures with named parts, their outfits and the score of a slide.
Run: .venv/bin/python tests/test_score.py"""
import copy, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import check, score
from motion.scene import Scene

DIR = tempfile.mkdtemp()
open(DIR + "/doll.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100">' + "".join(
    f'<g class="pose"{hide}><rect class="main part-1 c1" fill="#111111" x="20" y="{y}" width="60" height="40"/><rect class="feet part-2 c2" fill="#222222" x="20" y="80" width="60" height="20"/></g>' for hide, y in (("", 10), (' display="none"', 30))) + "</svg>")
OUT = {"Go": {"light": {"main": "#FF0000", "second": "#00FF00", "accent": "#0000FF"}, "dark": {"main": "#800000", "second": "#008000", "accent": "#000080"}, "wear": {"main": "main", "feet": "accent"}}}


def doll(n, x, **k): return {"type": "svg", "name": n, "src": "doll.svg", "position": [x, 200], "outfit": "Go", **k}
def scene(lines, n=3, **k): return {"width": 400, "height": 400, "fps": 24, "duration": 20, "outfits": OUT, "score": {"lines": lines}, "layers": [doll("ABCD"[i], 100 * i + 50) for i in range(n)], **k}
def built(s): assert not [x for x in check.check(copy.deepcopy(s), DIR) if x["level"] == "error"], check.check(s, DIR); return Scene(copy.deepcopy(s), DIR)
def wears(sc, t, part="main"): return [next((v for p, v in reversed(l.figure.dress(t - l.start)[1]) if p == part), None) for l in sc.layers if getattr(l, "figure", None)]
def lit(sc, t): return "".join(l.spec["name"] for l, w in zip(sc.layers, wears(sc, t)) if isinstance(w, dict))
def errors(s): return " | ".join(x["text"] for x in check.check(copy.deepcopy(s), DIR) if x["level"] == "error")


def test_turns():
    """Without a song a beat is half a second. A turn stays until the next one."""
    line = lambda **k: [{"when": "beats 2-4 of 4", "who": "one by one", "part": "main", "do": "rainbow", **k}]
    three = built(scene(line())); assert "".join(lit(three, i / 2 + 0.1) or "-" for i in range(9)) == "-ABCCABCC"
    four = built(scene(line(), 4)); assert "".join(lit(four, i / 2 + 0.1) or "-" for i in range(9)) == "-ABCCDABB"
    back = built(scene(line(when="every beat", who="back and forth"))); assert "".join(lit(back, i / 2 + 0.1) for i in range(6)) == "ABCBAB"
    assert lit(built(scene(line(who="2nd"))), 1) == "B" and lit(built(scene(line(who="last"))), 1) == "C" and lit(built(scene(line(who="all"))), 1) == "ABC"
    each = wears(built(scene([{"when": "every bar", "who": "each different", "part": "main", "do": ["rainbow", "dots", "net"]}])), 2.1); assert each == ["dots", "net", "rainbow"]


def test_background():
    """The palette follows the topmost background, also halfway through its fade."""
    s = scene([]); s["layers"] = [{"type": "shape", "size": [400, 400], "color": "#FFFFFF", "tone": "light"}, {"type": "shape", "size": [400, 400], "color": "#000000", "tone": "dark", "start": 4, "in": {"preset": "fade", "duration": 2}}, *s["layers"]]
    sc = built(s); a = sc.layers[2]; assert [a.figure.dress(t)[0]["main"].lower() for t in (1, 5, 7)] == ["#ff0000", "#c00000", "#800000"]
    px = np.asarray(sc.render(1).convert("RGB")); assert tuple(px[180, 50]) == (255, 0, 0) and tuple(px[240, 50]) == (0, 0, 255)


def test_cue_in_a_panel():
    """A cue is bound by the page. The panel sleeps between its visits, and what stands on the cue still comes at that moment of the page."""
    inside = scene([{"when": "during cue Boom", "who": "all", "part": "main", "do": "rainbow"}]); pan = {"type": "slide", "name": "Dolls", "start": 0, "duration": 20, "size": [400, 400], "score": inside["score"],
        "cues": {"Boom": {"start": {"visit": "Again", "plus": 1}, "end": {"visit": "Again", "edge": "end"}}},
        "layers": [{"type": "shape", "size": [400, 400], "color": "#FFFFFF", "tone": "light"}, {"type": "shape", "name": "Night", "size": [400, 400], "color": "#000000", "tone": "dark", "pin": {"start": {"cue": "Boom"}}}, *inside["layers"]]}
    other = {"type": "slide", "name": "Other", "start": 0, "duration": 20, "size": [400, 400], "layers": [{"type": "shape", "size": [400, 400], "color": "#208080"}]}
    page = {"width": 800, "height": 400, "fps": 24, "duration": 20, "outfits": OUT, "layers": [pan, other], "living_frame": {"route": [{"active": "Dolls", "at": 1, "stay": 4}, {"active": "Other", "stay": 3}, {"active": "Dolls", "stay": 5, "name": "Again"}, {"at": 13}]}}
    sp = built(page).layers[0].units[0].sprite.slide; dark = []
    for t in (4, 8.5, 9.5):
        own = sp.time(t); dark.append((sp.scene.tone(own), isinstance(wears(sp.scene, own)[0], dict)))
    assert dark == [(0.0, False), (0.0, False), (1.0, True)], dark


def test_what_the_check_says():
    say = lambda **k: errors(scene([{"when": "every bar", "who": "all", "part": "main", "do": "rainbow", **k}]))
    assert say() == "" and "is not a time" in say(when="sometimes") and "is nobody" in say(who="everybody") and "has a part `mian`" in say(part="mian")
    assert "cannot `rainbw`" in say(do="rainbw") and "unknown setting `sped`" in say(sped=2)
    for w in ("always", "beat 1 of 4", "beats 2-4 of 4", "every beat", "every 2 bars", "in Chorus 2", "every bar in Chorus", "on cue Boom", "every beat during cue Big Boom"): score.when(w)


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
