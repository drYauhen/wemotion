"""Script, speech bubbles and the camera over panels.
Run: .venv/bin/python tests/test_comic.py"""
import copy, math, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from PIL import Image
from motion import agent, check, edges, script, tools
from motion.bubble import BubbleSprite, rect, where
from motion.scene import Scene

PAPER = "#F3EAD6"


DIR = tempfile.mkdtemp()


def box(name, color, at, size=(120, 160), **k):
    from PIL import Image
    Image.new("RGBA", size, color).save(os.path.join(DIR, f"{name}.png"))
    return {"type": "image", "src": os.path.join(DIR, f"{name}.png"), "name": name, "position": at, "points": {"mouth": [0.5, 0.25]}, **k}
def say(line, to, at=(300, 120), **k): return {"type": "text", "line": line, "size": 30, "position": list(at), "bubble": {"to": to, "point": "mouth", **k}}


def page(route=None, camera=None, **more):
    """Three panels; Nova stands in the first, Ada in the last."""
    slide = lambda name, *ls: {"type": "slide", "name": name, "start": 0, "duration": 6, "size": [600, 800], "layers": [{"type": "shape", "size": [600, 800], "color": "#208080"}, *ls]}
    return {"width": 960, "height": 540, "fps": 24, "duration": 6, "script": {"cast": {"Nova": {"color": "#C6453A"}, "Ada": {}}, "scenes": [
        {"name": "One", "lines": [{"what": "They stand."}, {"id": "d1", "who": "Nova", "say": "Smile. He is looking."}, {"id": "d2", "who": "Ada", "say": "I always smile."}]}]},
        "layers": [{"type": "slide", "name": "Page", "start": 0, "duration": 6, "living_frame": {"gap": 20, "margin": 20, "color": PAPER, **({"route": route} if route else {}), **({"camera": camera} if camera else {}), **more},
                    "layers": [slide("Left", box("Nova", "#C03030", [200, 500]), say("d1", "Nova")), slide("Middle"), slide("Right", box("Ada", "#30C030", [400, 500]))]}]}


def errors(s): return [x["text"] for x in check.check(s, None) if x["level"] == "error"]


def test_script():
    s = page(); assert errors(s) == [], errors(s)
    assert [l["id"] for _, l in script.said(s["script"])] == ["d1", "d2"] and [l["id"] for l in script.waiting(s)] == ["d2"]
    sc = Scene(copy.deepcopy(s)); assert not sc.warnings, sc.warnings
    s["script"]["scenes"][0]["lines"][1]["say"] = "Smile at the man in the red jacket, he is looking at us"      # the bubble grows with its line
    inner = lambda sc: sc.layers[0].units[0].sprite.scene.layers[0].units[0].sprite.scene
    a, b = (next(l.units[0].sprite for l in inner(x).layers if isinstance(l.units[0].sprite, BubbleSprite)) for x in (sc, Scene(s)))
    assert b.body[2] * b.body[3] > 1.5 * a.body[2] * a.body[3] and " ".join(b.words[0]).startswith("Smile at the man")


def test_check():
    def broken(f):
        s = page(); f(s, s["script"]["scenes"][0]["lines"], s["layers"][0]["layers"][0]["layers"][2]); return " ".join(errors(s))
    assert "d9" in broken(lambda s, ls, b: b.update(line="d9"))
    assert broken(lambda s, ls, b: ls[2].update(id="d1")); assert broken(lambda s, ls, b: ls[1].update(who="Novva"))
    assert broken(lambda s, ls, b: b["bubble"].update(kind="shoot")); assert broken(lambda s, ls, b: b["bubble"].update(colr="#fff"))
    s = page([{"active": "Lefft", "at": 1}]); assert any("Lefft" in x["text"] for x in check.check(s, None))


def test_tail_follows():
    s = {"width": 600, "height": 400, "fps": 24, "duration": 4, "layers": [box("Nova", "#C03030", [100, 300], move={"x": [[0, 0], [4, 400]]}), {"type": "text", "text": "Hi", "size": 30, "position": [300, 80], "bubble": {"to": "Nova", "point": "mouth"}}]}
    sc = Scene(s); a, b = where(sc, ["Nova"], "mouth", 0), where(sc, ["Nova"], "mouth", 4)
    assert abs(a[0] - 100) < 2 and abs(a[1] - 260) < 2 and abs(b[0] - 500) < 3, (a, b)
    white = lambda t: np.argwhere((np.asarray(sc.render(t))[150:, :, :3] > 235).all(2))[:, 1].mean()
    assert white(0.0) < 290 < 310 < white(3.9)       # the tail leans to where Nova is
    assert Scene({**s, "layers": [{**s["layers"][1], "bubble": {"to": "Nobody"}}]}).warnings


def test_camera():
    s = page([{"active": "Right", "at": 1}, {"at": 3}], {"time": 1, "room": 0, "close": 0}, states={"active": {"frame": "own"}, "inactive": {"bright": 1}}); assert errors(s) == [], errors(s)
    sc = Scene(s); assert not sc.warnings, sc.warnings
    green = lambda t: (np.abs(np.asarray(sc.render(t))[:, :, :3].astype(int) - (0x30, 0xC0, 0x30)).sum(2) < 40).sum()
    a, b, c = green(0), green(2.5), green(4.5); assert b > 1.05 * a and abs(c - a) < 0.02 * a, (a, b, c)
    o = s["layers"][0]["living_frame"]; o["camera"]["close"] = 1; o["route"] = [{"active": "Right", "at": 1, "focus": [0.5, 0.7]}]; big = (np.abs(np.asarray(Scene(s).render(2.5))[:, :, :3].astype(int) - (0x30, 0xC0, 0x30)).sum(2) < 40).sum(); assert big > 1.5 * b, (big, b)      # the panel fills the frame


def test_frame():
    """The panel the camera is on keeps its frame on the screen, its picture stays where it is, a bubble is pushed along and stays whole."""
    s = page([{"active": "Right", "at": 1, "focus": [0.5, 0.5]}, {"at": 3}], {"time": 1, "close": 1}, states={"active": {"frame": "own"}}); o = s["layers"][0]["living_frame"]; o["edge"] = {"kind": "line", "params": {"width": 6, "color": "#0000FF"}}
    rim = lambda im: [(np.abs(np.asarray(x)[..., :3].astype(int) - (0, 0, 255)).sum(-1) < 60).any(1).mean() for x in (np.asarray(im)[:60], np.asarray(im)[-60:])]
    cut = Scene(s); o.pop("states"); assert errors(s) == [], errors(s); sc = Scene(s)
    blue = lambda sc, t: (np.abs(np.asarray(sc.render(t))[:, :, :3].astype(int) - (0, 0, 255)).sum(2) < 60)
    full = lambda b, half: b[half].sum(1).max() > 150      # a line from side to side
    top, bottom = slice(0, sc.h // 4), slice(-sc.h // 4, None)
    assert not (full(blue(cut, 2.5), top) and full(blue(cut, 2.5), bottom))
    for t in np.arange(1, 4.2, 0.2): b = blue(sc, float(t)); assert full(b, slice(0, sc.h // 2)) and full(b, slice(sc.h // 2, None)), t
    assert np.array_equal(np.asarray(sc.render(4.5)), np.asarray(cut.render(4.5)))      # nothing is left of it


def test_rows_and_frames():
    """A row takes the frames of the page and has none around itself; every decoration is drawn, and a shorter frame has no seam."""
    s = page(); row = {"type": "slide", "name": "Row", "start": 0, "duration": 6, "size": [300, 500], "panels": {"direction": "down"}, "layers": [s["layers"][0]["layers"].pop(1)]}; s["layers"][0]["layers"].insert(1, row)
    sc = Scene(s); mid = sc.layers[0].units[0].sprite.scene.layers[1]; assert "edge" not in mid.spec and mid.units[0].sprite.scene.layers[0].spec["edge"]["kind"] == "comic"
    assert (mid.units[0].sprite.scene.w, mid.units[0].sprite.scene.h) == tuple(mid.spec["_box"])
    seen = []
    for style in ("plain", "double", "corners", "hand"):
        m = edges.around({"kind": "comic", "params": {"style": style, "width": 6}}, (300, 200)); im = np.asarray(m.put(Image.new("RGBA", (300, 200), "white")).convert("L")).astype(int); seen.append(im)
        assert im[1, 150] < 60 and im[100, 1] < 60 and im[100, 150] > 250, style
        cut = np.asarray(m.shorter((300, 140)).put(Image.new("RGBA", (300, 140), "white")).convert("L")).astype(int); assert abs(cut[69, :12] - cut[70, :12]).max() < 40, style
    assert all(np.abs(a - b).max() > 50 for i, a in enumerate(seen) for b in seen[:i])


def test_bubble_of_the_page():
    """It lies over the panels, may cross a frame, and goes when the camera leaves its panel; the other panels are dimmed."""
    s = page([{"active": "Left", "at": 0.5}, {"active": "Right", "at": 3}], {"time": 1}, states={"inactive": {"bright": 0.5}}); ls = s["layers"][0]["layers"]; b = ls[0]["layers"].pop(); ls.append(b)
    b.update(position=[330, 150], size=20, bubble={"to": ["Left", "Nova"], "point": "mouth", "color": "#FF00FF"}); assert errors(s) == [], errors(s)
    sc = Scene(s); assert not sc.warnings, sc.warnings
    pink = lambda t: (np.abs(np.asarray(sc.render(t))[:, :, :3].astype(int) - (255, 0, 255)).sum(2) < 60).sum()
    assert pink(2.5) > 2000 and pink(3.5) == 0 and pink(5.5) == 0
    panels = lambda t: (sc.render(t), [l.units[0].sprite.shade for l in sc.layers[0].units[0].sprite.scene.layers[:3]])[1]
    assert panels(0) == [1, 1, 1] and np.allclose(panels(2.5), [1, 0.5, 0.5]) and np.allclose(panels(5), [0.5, 0.5, 1])
    x, y = tools.bubble_spot(s, [0, 3], 2.5); assert 0 < x < 960 and 0 < y < 540


def test_spot():
    s = page(); x, y = tools.bubble_spot(s, [0, 0, 2], 1.0); inner = Scene(s).layers[0].units[0].sprite.scene; b = inner.layers[0].units[0].sprite.scene.layers[2].units[0].sprite.body
    assert 0 < x - b[2] / 2 and x + b[2] / 2 < 600 and not (140 < x < 260 and 420 < y < 580), (x, y)       # inside, not on Nova


def test_spot_in_order():
    """An answer is read after the line before it, and a place is free all the time that the bubble is there."""
    s = page(); ls = s["layers"][0]["layers"][0]["layers"]; ls.append(box("Ada", "#30C030", [430, 520]))
    ls[2].update(position=[150, 300]); ls[2]["in"] = {"preset": "pop", "delay": 0.2, "duration": 0.2}
    ls.append(say("d2", "Ada", **{"in": 0})); ls[-1]["bubble"].pop("in"); ls[-1]["in"] = {"preset": "pop", "delay": 1.5, "duration": 0.2}
    assert errors(s) == [], errors(s)
    x, y = tools.bubble_spot(s, [0, 0, 4]); b = Scene(s).layers[0].units[0].sprite.scene.layers[0].units[0].sprite.scene.layers[2].units[0].sprite.body; mid = b[1] + b[3] / 2
    assert y > mid + 10 or abs(y - mid) <= b[3] / 2 and x > 150, (x, y)
    late = copy.deepcopy(s); late["layers"][0]["layers"][0]["layers"][3]["move"] = {"y": [[0, 0], [3, 0], [3.1, -400]]}      # she jumps later, the place has to be free then too
    x, y = tools.bubble_spot(late, [0, 0, 4]); assert not (370 < x < 490 and 60 < y < 200), (x, y)


def test_sound():
    """KRAK! has no tail and nobody says it; a tail that stops too early is named by the check."""
    s = page(); l = s["layers"][0]["layers"][0]["layers"][2]; notes = lambda: " ".join(x["text"] for x in check.check(s, None))
    assert "tail" not in notes(); l["bubble"]["reach"] = 0.1; l["position"] = [420, 90]; assert "its tail ends" in notes() and "`mouth`" in notes(), notes()
    l["bubble"] = {"kind": "sound"}; assert errors(s) == [] and "tail" not in notes()
    sp = Scene(s).layers[0].units[0].sprite.scene.layers[0].units[0].sprite.scene.layers[2].units[0].sprite; assert sp.aim(1, False) is None and len(sp.shape) >= 16
    l["bubble"] = {"to": "Nova", "point": "mouth"}; l["position"] = [200, 460]; assert "lies on `mouth`" in notes(), notes()


def test_agent():
    s = page(); seen = agent.outline(s); assert "Nova: “Smile. He is looking.”" in seen and "bubble speech to Nova" in seen and "points mouth" in seen
    assert agent.find(s, ["Page", "Left", "d1"])[2] == [0, 0, 2]
    agent.change(s, [{"op": "set", "at": [], "key": "script.scenes.0.lines.1.say", "value": "1984"}, {"op": "set", "at": [], "key": "script.scenes.0.lines.+", "value": {"id": "d3", "who": "Ada", "say": "Go"}}])
    assert script.find(s["script"], "d1")["say"] == "1984" and script.find(s["script"], "d3")
    assert "position [" in agent.Work().bubble_spot(s, None, ["Page", "Left", "d1"])
    assert "No mouth" in agent.Work().mouths(s, None, ["Page", "Left", "Nova"])
    try: agent.Work().mouths(s, None, ["Page", "Left"]); raise AssertionError
    except agent.Say: pass
    f = os.path.join(tempfile.mkdtemp(), "scene.yaml"); tools.save_yaml(s, f); from motion.scene import load; assert load(f)["script"] == s["script"]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
