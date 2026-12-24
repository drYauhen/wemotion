"""Insets: windows over a page (motion/inset.py)."""
import copy, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import numpy as np
from motion import bubble, check, sound
from motion.scene import Scene

DIR = tempfile.mkdtemp()
shape = lambda size, color, at, **k: {"type": "shape", "size": size, "color": color, "position": at, **k}
def panel(name, color, **k): return {"type": "slide", "name": name, "start": 0, "duration": 20, "size": [400, 400], "layers": [shape([400, 400], color, [200, 200]), shape([40, 40], "#FFFFFF", [200, 80], name="face", move={"x": [[0, 0], [10, 100]]})], **k}
def page(route, *insets, **more): return {"width": 800, "height": 400, "fps": 10, "duration": 20, "layers": [{"type": "slide", "name": "Page", "start": 0, "duration": 20,
    "living_frame": {"edge": None, "camera": {"follow": False}, "route": route, **more}, "layers": [panel("A", "#FF0000"), panel("B", "#0000FF"), *insets]}]}
def boss(**k): o = {"of": "B", "size": [100, 100], **k.pop("inset", {})}; return {"type": "slide", "name": "Boss", "position": [200, 200], "layers": [], "inset": o, **k}
def built(s): sc = Scene(copy.deepcopy(s)); assert not sc.warnings, sc.warnings; return sc.layers[0].units[0].sprite.scene
def own(sc, i, t): l = sc.layers[i]; return round(l.units[0].sprite.time(t - l.start), 3)
def errors(s): return " ".join(f["text"] for f in check.check(s, DIR) if f["level"] == "error")
THERE = [{"active": "A", "at": 0, "stay": 4}, {"active": "B", "stay": 4}, {"active": "A", "stay": 4, "name": "Back"}, {}]


def test_a_circle_over_the_page():
    sc = built(page(THERE, boss(start=1, duration=2))); at = lambda t, x, y: tuple(np.asarray(sc.render(t).convert("RGB"))[y, x])
    assert at(2, 200, 215)[2] > 200 and at(2, 153, 153)[0] > 200      # blue in the circle, the red panel in its corners
    assert at(0.5, 200, 215)[0] > 200 and at(3.5, 200, 215)[0] > 200      # only while it is there
    assert len(sc.camera.windows) == 2 and (2,) not in sc.camera.panels      # it is no panel


def test_it_grows():
    """A visit that makes the inset active: it covers the page with a straight frame, goes back and leaves with its visit."""
    go = [{"active": "A", "at": 0, "stay": 4}, {"active": "Boss", "stay": 4, "name": "Big"}, {"active": "A", "stay": 4, "name": "Back"}, {}]
    s = page(go, boss(visit="A", start=1)); sc = built(s); at = lambda t, x, y, sc=sc: tuple(np.asarray(sc.render(t).convert("RGB")).astype(int)[y, x])
    assert at(2, 200, 215)[2] > 200 and at(2, 60, 330)[0] > 100 and at(6, 60, 330)[2] > 200 and at(6, 320, 330)[2] > 200      # as high as the page lets it, its corners are filled
    assert sc.layers[2].end > 8.9 and at(8.95, 200, 215)[2] > 60 and at(8.95, 60, 330)[2] < 60 and at(10, 200, 215)[0] > 200      # small again, then gone
    sp = sc.layers[2].units[0].sprite; widths = []
    for t in (3.9, 4.2, 4.45, 4.7, 5): sc.camera.hold(t); widths.append(sp.size[0]); 
    assert widths == sorted(widths) and widths[0] < 110 and widths[-1] > 330 and sp.form.turn == 1
    assert [own(sc, 1, t) for t in (1, 6, 9)] == [0, 5, 8]      # the panel lives as long as it is looked at
    stay = built(page(go, boss(visit="A", start=1, states={"active": {"open": 0}}))); assert at(6, 60, 330, stay)[2] < 60
    s = page([{"active": "Bos"}]); assert "there is no panel and no inset" in " ".join(Scene(s).layers[0].units[0].sprite.scene.warnings + Scene(s).warnings)


def test_the_time_of_the_scene():
    sc = built(page(THERE, boss(start=1, duration=2)))
    assert [own(sc, 1, t) for t in (0.5, 1, 2, 3, 3.9, 5)] == [0, 0, 1, 2, 2, 3] and [own(sc, 2, t) for t in (1, 2, 2.9)] == [0, 1, 1.9]      # the panel goes on while it is looked at
    assert own(built(page(THERE)), 1, 5) == 1
    sc = built(page(THERE, boss(start=3, duration=3))); assert [own(sc, 1, t) for t in (3, 5, 7)] == [0, 2, 4] == [own(sc, 2, 3), own(sc, 2, 5), 4]      # a visit in the middle of it changes nothing


def test_a_time_of_its_own():
    def times(**o): sc = built(page(THERE, boss(start=1, duration=6, inset={"clock": "own", **o}))); return own(sc, 1, 4), [own(sc, 2, t) for t in (1, 3)]
    assert times() == (0, [0, 2]) and times(begin=5) == (0, [5, 7]) and times(begin=3, plays=False) == (0, [3, 3])
    s = page(THERE, boss(start=1, duration=6, inset={"clock": "own", "begin": "Act 2"})); s["layers"][0]["layers"][1]["markers"] = [{"name": "Act 2", "t": 7}]
    assert own(built(s), 2, 3) == 9


def test_with_a_visit():
    sc = built(page(THERE, boss(visit="Back", inset={"tail": {"to": ["A", "face"], "point": "top"}}))); l = sc.layers[2]
    assert l.start == 8 and abs(l.end - 12.3) < 1e-6 and l._out_time(l.units[0])[0] == 12 and own(sc, 1, 12) == 8 and own(sc, 2, 10) == 6
    s = page(THERE, boss(visit="Back", start=1, duration=2)); l = built(s).layers[2]; assert (l.start, l.end) == (9, 11)
    s["layers"][0]["living_frame"]["route"][1]["stay"] = 6; assert built(s).layers[2].start == 11      # it moves along


def test_forms_and_edges():
    def ink(**o):
        e = o.pop("edge", None); sc = built(page(THERE, boss(start=0, duration=9, **({"edge": e} if e else {}), inset=o))); sp = sc.layers[2].units[0].sprite; sp.at(1); a = np.asarray(sp.pixels()[0].convert("RGBA"))[..., 3]; return (a > 127).sum() / np.prod(o.get("size", [100, 100])), sp      # the share of its box: the sheet is a little larger
    assert abs(ink(shape="box")[0] - 1) < 0.01 and abs(ink()[0] - np.pi / 4) < 0.02
    for s in ("cloud", "burst", "heart"): assert 0.4 < ink(shape=s)[0] < 0.95, s
    for k in ("comic", "torn", "line"): _, sp = ink(edge={"kind": k}); assert sp.pad >= 0 and sp.made.sheet, k
    s = page(THERE, boss(start=0, duration=9)); s["layers"][0]["living_frame"]["edge"] = {"kind": "comic"}; assert built(s).layers[2].units[0].sprite.made.sheet      # the edge of the page
    sp = ink(size=[200, 80])[1]; assert (sp.size[0] - 2 * sp.pad, sp.size[1] - 2 * sp.pad) == (200, 80)


def test_closer_and_the_same_panel_twice():
    lens = boss(start=0, duration=9, scale=4, focus=[0.5, 0.15], inset={"of": "A", "clock": "scene"}); sc = built(page(THERE, lens)); a = np.asarray(sc.render(0).convert("RGB")).astype(int)
    assert (a[170:230, 170:230].min(2) > 200).mean() > 0.1 and own(sc, 0, 3) == own(sc, 2, 3) == 3


def test_a_bubble_of_the_one_in_it():
    say = {"type": "text", "text": "Come home.", "size": 30, "position": [330, 60], "bubble": {"to": ["Boss", "face"], "point": "top"}, "in": {"preset": "pop", "delay": 2}}
    sc = built(page(THERE, boss(start=1, duration=2.5), say)); x, y = sc.layers[3].units[0].sprite.aim(1, False); assert abs(x - 200) < 1 and abs(y - 165) < 1, (x, y)
    assert sc.layers[3].anim_out["at"] == 4      # it goes with the visit


def test_small_clouds():
    sc = built(page(THERE, boss(start=0, duration=9, position=[300, 80], inset={"shape": "cloud", "tail": {"to": ["A", "face"], "point": "top"}}))); a = sc.layers[2].units[1].sprite
    a.at(0); assert a.only_tail and np.asarray(a._rough)[..., 3].any(); sc.render(1)


def test_its_own_layers_and_other_places():
    mine = {"type": "slide", "name": "Dream", "size": [200, 200], "layers": [shape([200, 200], "#00FF00", [100, 100])], "inset": {"shape": "cloud"}, "start": 0, "duration": 5}
    s = page(THERE, mine); assert tuple(np.asarray(built(s).render(1).convert("RGB"))[200, 400]) == (0, 255, 0)
    flat = {"width": 800, "height": 400, "fps": 10, "duration": 9, "layers": [panel("B", "#0000FF", start=1), boss(start=2, duration=3)]}      # no page at all
    sc = Scene(copy.deepcopy(flat)); assert not sc.warnings and own(sc, 1, 3) == 2 and not errors(flat)
    row = page(THERE, boss(start=0, duration=9, inset={"of": ["Row", "Low"]})); row["layers"][0]["layers"].insert(2, {"type": "slide", "name": "Row", "start": 0, "duration": 20, "panels": {"direction": "down"}, "layers": [panel("High", "#00FFFF"), panel("Low", "#FFFF00")]})
    sc = built(row); assert own(sc, 3, 5) == 5 and own(sc, 0, 3) == 3; low = sc.layers[2].units[0].sprite.scene.layers[1].units[0].sprite; assert low.time(5) == 5
    s = {**flat, "carousel": {}}; assert len(Scene(copy.deepcopy(s)).carousel.spans) == 1


def test_a_song_is_heard_once():
    f = os.path.join(DIR, "song.wav"); subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "sine=duration=20", f], check=True)
    s = page(THERE, boss(start=1, duration=2)); s["layers"][0]["layers"][1]["music"] = {"audio": f}
    power = sum(w for *_, w in sound.heard(built(s), np.arange(0, 10, 0.5))[0]); assert power.max() <= 1 and power[3] == 1


def test_check():
    good = page(THERE, boss(visit="Back", inset={"tail": {"to": ["A", "face"], "point": "top"}, "shape": "cloud"})); good["layers"][0]["living_frame"].pop("edge"); assert not errors(good), errors(good)
    def said(**o): s = copy.deepcopy(good); s["layers"][0]["layers"][2]["inset"].update(o); return errors(s) + " ".join(f["text"] for f in check.check(s, DIR))
    assert "did you mean `cloud`" in said(shape="clowd") and "unknown setting `clok`" in said(clok="own") and "needs `clock: own`" in said(begin=3) and "no panel “C”" in said(of="C")
    assert "unknown setting `pont`" in said(tail={"to": "A", "pont": "x"})


for n, f in list(globals().items()):
    if n.startswith("test_"): f(); print("ok", n)
