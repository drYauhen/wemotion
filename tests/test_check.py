"""The strict reader of scenes (motion/check.py): what is right passes, what is wrong is named.
Run: .venv/bin/python tests/test_check.py"""
import copy, glob, os, re, sys
import yaml
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); sys.path.insert(0, ROOT)
from motion import check, edges, effects, tools
from motion.scene import load

GOOD = {"width": 640, "height": 360, "fps": 10, "duration": 2, "markers": [{"t": 1, "name": "Drop"}], "effect_sets": {"Hop": {"effects": [{"effect": "bounce", "height": 20}]}},
        "shared": {"card": {"size": [200, 200], "layers": [{"type": "shape", "size": [80, 80]}]}},
        "layers": [{"type": "shape", "name": "Dot", "size": [50, 50], "color": "#FF0000", "in": {"preset": "pop", "duration": 0.4, "easing": "outBack"}, "effects": [{"set": "Hop"}, {"effect": "grain"}],
                    "edge": {"kind": "torn", "params": {"rim": 6}}, "move": {"x": [[0, 0], [1, 20]]}},
                   {"type": "slide", "use": "card", "start": 0, "duration": 1, "pin": {"end": {"marker": "Drop"}}, "transition": {"preset": "fade", "duration": 0.2}},
                   {"type": "slide", "start": 1, "duration": 1, "panels": {"gap": 10}, "layers": [{"type": "slide", "start": 0, "duration": 1, "layers": [{"type": "shape", "size": [9, 9]}]}]}]}


def bad(change, *words):
    """The scene with one thing changed has an error, and it says these words."""
    s = copy.deepcopy(GOOD); change(s); got = [x for x in check.check(s, ROOT, build=False) if x["level"] == "error"]
    assert got, f"nothing found, expected {words}"
    assert any(all(w in f"{x['where']} {x['text']}" for w in words) for x in got), (words, got)


def test_right():
    assert check.check(GOOD, ROOT) == []
    for p in sorted(glob.glob(os.path.join(ROOT, "scenes", "*.yaml"))):
        errors = [x for x in check.check(load(p), os.path.dirname(p), build=False) if x["level"] == "error" and not x["text"].startswith("font not found")]
        assert not errors, (p, errors)


def test_wrong():
    dot = lambda s: s["layers"][0]
    bad(lambda s: dot(s).update(colr="red"), "Dot", "colr", "`color`")
    bad(lambda s: dot(s).update(color="reddish"), "color")
    bad(lambda s: dot(s).update(split="words"), "split", "text")
    bad(lambda s: dot(s)["in"].update(preset="popp"), "popp", "`pop`")
    bad(lambda s: dot(s)["in"].update(params={"from_scal": 1}), "from_scale")
    bad(lambda s: dot(s)["in"].update(easing="outBak"), "outBack")
    for name in ("slide", "back_in", "spring_in", "fly"): bad(lambda s: dot(s).update({"in": {"preset": name, "params": {"from": "bottom"}}}), "Dot > in", "left, right, up, down", "`down`")
    bad(lambda s: dot(s).update({"in": {"preset": "paper_fall", "params": {"from": "sideways"}}}), "around")
    for name in ("push", "cover", "wipe", "tear"): bad(lambda s: s["layers"][1].update(transition={"preset": name, "params": {"from": "bottom"}}), "transition", "left, right, up, down", "`down`")
    bad(lambda s: dot(s)["edge"].update(kind="tron"), "torn")
    bad(lambda s: dot(s)["effects"].append({"effect": "grian"}), "grain")
    bad(lambda s: dot(s)["effects"].append({"effect": "flash", "when": "stop"}), "stops")
    bad(lambda s: dot(s)["effects"].append({"set": "Hopp"}), "Hop")
    bad(lambda s: dot(s)["move"].update(x=[0, 20]), "move", "[time, value]")
    bad(lambda s: s["layers"].append({"type": "image", "src": "no/such.png"}), "file not found")
    bad(lambda s: s["layers"].append({"type": "text", "text": "a", "font": "No Such Font 77"}), "font not found")
    bad(lambda s: s["layers"].append({"type": "vidoe"}), "`video`")
    bad(lambda s: s["layers"][1].update(use="crad"), "card")
    bad(lambda s: s["layers"][1]["pin"]["end"].update(marker="Drip"), "Drop")
    bad(lambda s: s["layers"][2]["panels"].update(gpa=1), "gap")
    bad(lambda s: s["layers"][2]["layers"][0]["layers"][0].update(siez=[1, 1]), "layers[0] shape", "siez", "size")   # at any depth
    bad(lambda s: s.pop("width"), "width")


def test_page_for_agents():
    """The scene that AGENTS.md shows is right: it is the first thing an agent copies."""
    import re, yaml
    text = open(os.path.join(ROOT, "AGENTS.md"), encoding="utf-8").read(); s = yaml.safe_load(re.search(r"```yaml\n(.*?)```", text, re.S)[1])
    errors = [x for x in check.check(s, ROOT, build=False) if not x["text"].startswith("font not found")]
    assert not errors, errors


def test_the_comic_of_the_manual():
    """So is the whole comic of README.md, and the check sees what goes wrong with a page."""
    text = open(os.path.join(ROOT, "README.md"), encoding="utf-8").read(); s = yaml.safe_load(re.search(r"\*\*A whole small comic\*\*.*?```yaml\n(.*?)```", text, re.S)[1])
    assert check.check(s, None) == []
    def said(change):
        c = copy.deepcopy(s); p = c["layers"][0]; change(p, p["layers"], p["panels"], p["panels"]["route"]); return " ".join(x["text"] for x in check.check(c, None))
    assert "never seen" in said(lambda p, ls, o, r: ls[4]["in"].update(delay=9)) and "reading takes" in said(lambda p, ls, o, r: ls[5]["in"].update(delay=4))
    assert "2 visits are called `Tower`" in said(lambda p, ls, o, r: r.insert(3, {"active": "Tower", "stay": 1})) and "after the slide is over" in said(lambda p, ls, o, r: r[0].update(stay=90))
    assert "not on the page then" in said(lambda p, ls, o, r: ls[3].update(duration=1)) and "nobody says the line `d3`" in said(lambda p, ls, o, r: ls.pop())
    assert "there are 2 dividers" in said(lambda p, ls, o, r: o.update(slant=[1, 2, 3])) and "up to 40" in said(lambda p, ls, o, r: o.update(slant=60)) and "no `route`" in said(lambda p, ls, o, r: (o.pop("route"), o.update(states={"active": {"open": 1}})))


def test_a_row_is_read_with_its_page():
    """What opens in a row and which views its frames have goes with the page around it."""
    pic = {"type": "shape", "size": [960, 540], "color": "#808080"}; slide = lambda n, **k: {"type": "slide", "name": n, "start": 0, "duration": 9, "layers": [pic], **k}
    row = slide("Row", panels={"direction": "down"}); row["layers"] = [slide("High", states={"active": {"open": 1}}), slide("Low")]
    s = {"width": 960, "height": 540, "duration": 9, "layers": [row, slide("B")], "panels": {"route": [{"active": "High", "at": 1, "stay": 3}]}}
    said = [x["text"] for x in check.check(s, None)]; assert not said, said
    alone = {"width": 960, "height": 540, "duration": 9, "panels": row["panels"], "layers": row["layers"]}; assert "no `route`" in " ".join(x["text"] for x in check.check(alone, None))


def test_nothing_forgotten():
    """Every key the program itself writes in an order of its own is known to the reader."""
    known = {k for d in (check.LAYER, *check.KINDS.values()) for k in d}
    assert not set(tools._ORDER) - known, set(tools._ORDER) - known
    assert not set(tools._SCENE_ORDER) - set(check.SCENE), set(tools._SCENE_ORDER) - set(check.SCENE)
    assert not set(effects.TIMING) - set(check.ENTRY)
    for name in edges.EDGES: assert check.check({**GOOD, "layers": [{"type": "shape", "size": [90, 90], "edge": {"kind": name}}]}, ROOT, build=False) == []


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
