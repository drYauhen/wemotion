"""Layers that are turned off, hidden or locked. Run: .venv/bin/python tests/test_off.py"""
import copy, os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import agent, check, script, sound
from motion.scene import Scene

RED, BLUE = "#FF0000", "#0000FF"
def shape(color, **k): return {"type": "shape", "size": [320, 180], "color": color, **k}
def slide(name, color, **k): return {"type": "slide", "name": name, "start": 0, "duration": 4, "layers": [shape(color)], **k}
def scene(*layers, **k): return {"width": 320, "height": 180, "fps": 24, "duration": 4, "layers": [*layers], **k}
def at(spec, t=1.0, xy=(160, 90), rest=False): sc = Scene(spec); return tuple(int(v) for v in np.asarray(sc.render(t, rest))[xy[1], xy[0]])


def test_off_is_not_drawn():
    for rest in (False, True):
        assert at(scene(shape(RED), shape(BLUE)), rest=rest)[:3] == (0, 0, 255)
        for off in (True, "hidden"): assert at(scene(shape(RED), shape(BLUE, off=off)), rest=rest)[:3] == (255, 0, 0)
        assert at(scene(shape(RED), shape(BLUE, hidden=True, locked=True)), rest=rest)[:3] == (0, 0, 255)      # hidden: only the editor knows
    assert at(scene(slide("A", RED), slide("B", BLUE, off=True)))[:3] == (255, 0, 0)
    assert len(Scene(scene(shape(RED), shape(BLUE, off=True))).layout()) == 2


def test_place_and_time_stay():
    p = scene(slide("L", RED), slide("R", BLUE), panels={"gap": 0, "margin": 0}); q = copy.deepcopy(p); q["layers"][0]["off"] = True
    assert at(p, xy=(60, 90))[2] == 0 and at(q, xy=(60, 90))[:3] != at(p, xy=(60, 90))[:3] and at(q, xy=(260, 90)) == at(p, xy=(260, 90))
    row = scene(slide("A", RED, duration=1), {**slide("B", BLUE, duration=1), "start": 1}, {**slide("C", RED, duration=1), "start": 2}); del row["duration"]
    off = copy.deepcopy(row); off["layers"][1]["off"] = True
    assert Scene(off).slide_times() == Scene(row).slide_times() and Scene(off).duration == 3 and at(off, 1.5)[3] == 0 and at(off, 2.5)[0] == 255


def test_a_transition_waits_for_nobody():
    b = {**slide("B", BLUE), "start": 2, "duration": 2, "transition": {"preset": "push", "duration": 1}}
    s = scene(slide("A", RED, duration=2.5), b); s["layers"][1]["off"] = True
    assert at(s, 2.3, (5, 90))[:3] == (255, 0, 0) and at(s, 2.3, (315, 90))[:3] == (255, 0, 0)


def test_its_song_is_silent():
    s = slide("A", RED, music={"audio": "x.wav"}); sings = lambda **k: sound.heard(Scene(scene({**s, **k})), np.array([1.0]))[1].max() > 0
    assert sings() and sings(off="hidden") and not sings(off=True) and not sings(sound=False)


def test_zones():
    from motion import zones
    z = {"type": "zone", "name": "Left", "box": [0, 0, 0.5, 1]}
    def names(**k): sc = Scene(scene({**z, **k})); return [r["name"] for r in zones.rooms(sc.spec, sc.layers)]
    assert names() == ["Left"] and names(off=True) == [] and names(off="hidden") == ["Left"] and names(hidden=True) == ["Left"]


def test_check_and_script():
    assert not [x for x in check.check(scene(shape(RED, off=True, hidden=True, locked=True)), "/tmp") if x["level"] == "error"]
    assert [x for x in check.check(scene(shape(RED, locked="yes")), "/tmp") if x["level"] == "error"]
    say = {"type": "text", "line": "d1"}
    assert script.used(scene(say)) == {"d1"} and script.used(scene({**say, "off": True})) == set()


def test_agents_leave_locked_things():
    old = scene(shape(RED, name="Free"), {**slide("Kept", BLUE), "locked": True}, slide("Open", RED, layers=[shape(RED, name="In", locked=True)]))
    def tries(*ops):
        new = copy.deepcopy(old)
        try: agent.change(new, list(ops)); agent.keep_locked(old, new); return True
        except agent.Say as e: assert "locked" in str(e), e; return False
    assert tries({"op": "set", "at": ["Free"], "key": "color", "value": BLUE}, {"op": "add", "layer": shape(RED), "index": 0})
    assert tries({"op": "set", "at": ["Open"], "key": "start", "value": 1}) and tries({"op": "remove", "at": ["Free"]})
    for op in ({"op": "set", "at": ["Kept"], "key": "start", "value": 1}, {"op": "set", "at": ["Kept"], "key": "locked", "value": False}, {"op": "remove", "at": ["Kept"]},
               {"op": "set", "at": ["Kept", 0], "key": "color", "value": RED}, {"op": "add", "at": ["Kept"], "layer": shape(RED)}, {"op": "move", "at": ["Kept"], "index": 0},
               {"op": "set", "at": ["Open", "In"], "key": "color", "value": BLUE}, {"op": "remove", "at": ["Open"]}): assert not tries(op), op
    assert "locked" in agent.outline(old)


if __name__ == "__main__":
    for k, f in list(globals().items()):
        if k.startswith("test_"): f(); print("ok", k)
