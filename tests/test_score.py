"""Figures with named parts, their outfits and the score of a slide.
Run: .venv/bin/python tests/test_score.py"""
import copy, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import check, figure, score
from motion.scene import Scene

DIR = tempfile.mkdtemp()
open(DIR + "/doll.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100">' + "".join(
    f'<g class="pose"{hide}><rect class="main part-1 c1" fill="#111111" x="20" y="{y}" width="60" height="40"/><rect class="foot part-2 c2" fill="#222222" x="20" y="80" width="60" height="20"/></g>' for hide, y in (("", 10), (' display="none"', 30))) + "</svg>")
OUT = {"Go": {"light": {"main": "#FF0000", "second": "#00FF00", "accent": "#0000FF"}, "dark": {"main": "#800000", "second": "#008000", "accent": "#000080"}, "wear": {"main": "main", "foot": "accent"}}}


def doll(n, x, **k): return {"type": "svg", "name": n, "src": "doll.svg", "position": [x, 200], "outfit": "Go", **k}
def scene(lines, n=3, **k): return {"width": 400, "height": 400, "fps": 24, "duration": 20, "outfits": OUT, "score": {"lines": lines}, "layers": [doll("ABCD"[i], 100 * i + 50) for i in range(n)], **k}
def built(s): assert not [x for x in check.check(copy.deepcopy(s), DIR) if x["level"] == "error"], check.check(s, DIR); return Scene(copy.deepcopy(s), DIR)
def wears(sc, t, part="main"): return [next((v for p, v, _ in reversed(l.figure.dress(t - l.start)[1]) if p == part), None) for l in sc.layers if getattr(l, "figure", None)]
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


PAIR = """<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><g id="coco">
<path id="coco-clothes" fill="#111111" d="M20 40H80V60H20Z"/><g id="coco-shoe"><path id="coco-shoe-right" fill="#222222" d="M20 80H40V100H20Z"/><path id="coco-shoe-left" fill="#222222" d="M60 80H80V100H60Z"/></g>
<g id="coco-head"><path id="coco-head-skin" fill="#333333" d="M30 0H70V30H30Z"/><path id="coco-eye-left" fill="#444444" d="M55 5H65V15H55Z"/><path id="Eye right_1_" fill="#444444" d="M35 5H45V15H35Z"/></g></g></svg>"""


def test_names():
    """Names from ids; one word takes the pair, a side takes one; what is kept stays out also when more is asked for."""
    fig = figure.Figure(PAIR); n = lambda part, keep=(): [x.base["id"] for x in fig._find(fig.poses[0], part, keep)]
    assert n("shoe") == ["coco-shoe"] and n("shoe-left") == ["coco-shoe-left"] and n("foot-right") == ["coco-shoe-right"] and n("main") == ["coco-clothes"]
    assert n("eye") == ["coco-eye-left", "Eye right_1_"] and n("eye-right") == ["Eye right_1_"] and n("shoe", ("foot-left",)) == ["coco-shoe-right"] and n("head", ("eye",)) == ["coco-head-skin"] and n("leg") == []
    cat = {"leg-front-left", "leg-front-right", "leg-back-left", "head", "legend"}; assert [x for x in sorted(cat) if figure.fits("leg-left", x)] == ["leg-back-left", "leg-front-left"] and not figure.fits("leg", "legend")
    assert not figure.parts(PAIR.replace("shoe", "a").replace("clothes", "b").replace("head", "c").replace("eye", "d").replace("Eye", "e"))      # just a drawing
    poses = figure.split('<svg xmlns="http://www.w3.org/2000/svg"><g id="coco"><g id="coco-pose-1"><path id="coco-pose-1-leg-left" d="M0 0"/></g><g id="coco-pose-2" display="none"><path id="coco-pose-2-leg-left" d="M0 0"/></g></g></svg>')
    assert len(poses) == 2 and all(figure.parts(p) == {"leg-left"} for p in poses)


def test_one_of_a_pair():
    open(DIR + "/pair.svg", "w").write(PAIR); s = scene([{"when": "beat 1 of 4", "who": "all", "part": "eye-left", "do": "blink"}, {"when": "beat 1 of 4", "who": "all", "part": "shoe-left", "do": "bounce", "height": 20}], 1); s["layers"][0].update(src="pair.svg", outfit=None); s["layers"][0].pop("outfit")
    f = built(s).layers[0].figure; still, now = np.asarray(f.frame(1.9)).astype(int), np.asarray(f.frame(2.15)).astype(int); d = np.abs(still - now).sum(2) > 30
    assert d[5:15, 55:65].any() and not d[5:15, 35:45].any() and d[80:, 60:80].any() and not d[:, 20:40].any()
    err = lambda part: errors({**s, "score": {"lines": [{"when": "every bar", "who": "all", "part": part, "do": "bounce"}]}})
    assert "did you mean `eye`" in err("eyes") and "only `clothes`" in err("clothes-left") and not err("foot-left")


def test_joints():
    """A part turns around its joint and stays there; what lies in it as a part of its own keeps its colour."""
    t = """<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><g id="coco"><g id="coco-leg-left" data-pivot="50,20">
        <path id="coco-leg-left-skin" d="M45 20H55V60H45Z" fill="#ff0000"/><path id="coco-shoe-left" d="M45 60H55V70H45Z" fill="#0000ff"/></g></g></svg>"""
    f = figure.Figure(t); moves = [("leg", "turn", {"to": 40}, 9.0), ("leg", "turn", {"to": -90}, 5.0)]; f.dress = lambda _: ({r: "#00ff00" for r in figure.ROLES}, [("leg", "main", True)], moves, 0.0)
    a = np.asarray(f.frame(0)); assert tuple(a[20, 80]) == (0, 255, 0, 255) and tuple(a[20, 97]) == (0, 0, 255, 255) and a[50, 50, 3] == 0
    sc = built(scene([{"when": "beat 1 of 4", "who": "all", "part": "main", "do": "turn", "to": 30}, {"when": "beat 3 of 4", "who": "all", "part": "main", "do": "turn", "to": 0}]))
    assert [m[2]["to"] for m in sc.layers[0].figure.dress(1.2)[2]] == [30, 0]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
