"""The route of a living frame: who is active, what a panel does in each state, and its clock.
Run: .venv/bin/python tests/test_route.py"""
import copy, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import agent, check, sound
from motion.bubble import BubbleSprite
from motion.route import Route
from motion.scene import Scene

DIR = tempfile.mkdtemp()


def panel(name, *layers, **k):
    """A ball runs through it, 100 px a second."""
    ball = {"type": "shape", "name": "Ball", "shape": "ellipse", "size": [40, 40], "color": "#FFFFFF", "position": [50, 100], "move": {"x": [[0, 0], [20, 2000]]}}
    return {"type": "slide", "name": name, "start": 0, "duration": 20, "size": [400, 400], "layers": [{"type": "shape", "size": [400, 400], "color": "#208080"}, ball, *layers], **k}


def page(route, *more, **o):
    return {"width": 800, "height": 400, "fps": 24, "duration": 20, "layers": [panel("A"), panel("B"), panel("C"), *more], "living_frame": {"route": route, "camera": {"time": 0.5}, **o}}


def errors(s): return [x["text"] for x in check.check(s, None) if x["level"] == "error"]
def built(s): assert errors(s) == [], errors(s); sc = Scene(copy.deepcopy(s)); assert not sc.warnings, sc.warnings; return sc
def own(sc, i, t): return round(sc.layers[i].units[0].sprite.time(t), 3)
def lit(sc, t): sc.camera.hold(t); return [round(float(l.units[0].sprite.shade), 3) for l in sc.layers[:3]]
THERE = [{"active": "A", "at": 1, "stay": 3}, {"active": "B", "stay": 2}, {"active": "A", "stay": 4}, {"at": 12}]


def test_there_and_back():
    sc = built(page(THERE)); assert [v.at for v in sc.camera.route.visits] == [1, 4, 6, 12]
    assert [own(sc, 0, t) for t in (0, 1, 3, 4, 5.5, 6, 8, 12, 19)] == [0, 0, 2, 3, 3, 3, 5, 9, 9]      # it stands while we are at B, and goes on where it stopped
    assert [own(sc, 1, t) for t in (3, 5, 9)] == [0, 1, 2] and own(sc, 2, 19) == 0
    assert [sc.camera.route.state((0,), k) for k in (-1, 0, 1, 2, 3)] == ["next", "active", "next", "active", "shown"] and sc.camera.route.state((2,), 2) == "waiting"
    assert lit(sc, 0) == [1, 1, 1] and lit(sc, 3) == [1, 0.55, 0.55] and lit(sc, 5) == [0.55, 1, 0.55] and lit(sc, 15) == [1, 1, 1]
    a = sc.layers[0].units[0].sprite.slide; frames = [np.asarray(a.scene.render(a.time(t))) for t in (4.5, 5.5, 7)]
    assert np.array_equal(frames[0], frames[1]) and not np.array_equal(frames[1], frames[2])


def test_a_visit_that_stands():
    route = [{"active": "A", "at": 1, "stay": 2}, {"active": "A", "name": "Freeze", "stay": 3, "states": {"active": {"plays": False}}}, {"active": "B", "stay": 2}, {"active": "A", "stay": 4, "name": "On"}]
    s = page(route, {"type": "text", "text": "NOVA", "size": 40, "position": [400, 60], "visit": "Freeze", "start": 0.5, "duration": 2, "in": {"preset": "pop", "duration": 0.2}})
    sc = built(s); assert [own(sc, 0, t) for t in (2, 3, 4.5, 6, 7, 8, 10)] == [1, 2, 2, 2, 2, 2, 4] and lit(sc, 5) == [1, 0.55, 0.55] and (sc.layers[3].start, sc.layers[3].end) == (3.5, 5.5)
    route[1]["stay"] = 5; assert own(built(s), 0, 11) == 3


def test_longer_visit_moves_the_rest():
    s = page(copy.deepcopy(THERE[:3])); s["living_frame"]["route"][2]["name"] = "Back"
    s["layers"].append({"type": "text", "text": "Hi", "size": 30, "position": [400, 60], "visit": "Back", "bubble": {"to": "A", "point": "top"}, "in": {"preset": "pop", "delay": 0.5, "duration": 0.2}})
    s["layers"].append({"type": "text", "text": "Ho", "size": 30, "position": [600, 60], "visit": "B", "bubble": {"kind": "caption"}, "in": {"preset": "pop", "delay": 0.1, "duration": 0.2}})
    seen = lambda sc, i, t: sc.layers[i].state(sc.layers[i].units[0], t).get("opacity", 1) > 0.01 and sc.layers[i].start <= t
    sc = built(s); assert sc.layers[3].start == 6 and sc.layers[4].start == 4; assert sc.layers[4].anim_out["at"] == 2 and seen(sc, 4, 5.5) and seen(sc, 3, 9) and not seen(sc, 3, 6.3) and not seen(sc, 4, 6.5) and not sc.layers[3].anim_out
    s["living_frame"]["route"][0]["stay"] = 4; assert built(s).layers[3].start == 7
    s["living_frame"]["bubbles"] = "stay"; assert not built(s).layers[4].anim_out
    s["layers"][3]["visit"] = "Bak"; assert any("Bak" in w for w in Scene(s).warnings)


def test_begin():
    s = page([{"active": "A", "at": 0, "stay": 3}, {"active": "B", "stay": 2}, {"active": "A", "begin": "Act 2"}]); s["layers"][0]["markers"] = [{"name": "Act 2", "t": 10}]
    sc = built(s); assert [own(sc, 0, t) for t in (2, 4, 5, 7)] == [2, 3, 10, 12]
    s["living_frame"]["route"][2]["begin"] = "start"; assert own(built(s), 0, 6) == 1
    s["living_frame"]["route"][2]["begin"] = 4.5; assert own(built(s), 0, 6) == 5.5
    del s["living_frame"]["route"][2]["begin"]; s["living_frame"]["begin"] = "start"; assert own(built(s), 0, 6) == 1
    s["living_frame"]["route"][2]["begin"] = "Act 3"; assert any("Act 3" in w for w in Scene(s).warnings)
    s["layers"][0]["duration"] = 6; s["living_frame"]["route"][2]["begin"] = "Act 2"; assert own(built({**s, "duration": 20}), 0, 5.9) == 10.9      # its own time may be longer than its place


def test_several_and_the_camera():
    sc = built(page([{"active": ["A", "B"], "at": 0, "stay": 4}, {"active": "all", "stay": 4}, {"active": "C", "camera": "page", "stay": 4}, {"active": "A", "camera": "C"}]))
    assert lit(sc, 2) == [1, 1, 0.55] and own(sc, 0, 2) == own(sc, 1, 2) == 2 and own(sc, 2, 2) == 0
    z, x, *_ = sc.camera.view(2); assert 1 < z < 1.6 and x < 400
    assert lit(sc, 6) == [1, 1, 1] and [own(sc, i, 6) for i in range(3)] == [6, 6, 2] and sc.camera.view(6)[:3] == (1, 400, 200)
    assert lit(sc, 10) == [0.55, 0.55, 1] and sc.camera.view(10)[0] == 1 and sc.camera.view(15)[1] > 500


def test_the_nearer_setting_wins():
    s = page(THERE, states={"inactive": {"plays": True, "bright": 0.8}, "shown": {"bright": 0.3}}); s["layers"][2]["states"] = {"waiting": {"plays": False}}; s["living_frame"]["route"][1]["states"] = {"next": {"bright": 0.1}}
    sc = built(s); assert own(sc, 0, 5) == 5 and own(sc, 2, 5) == 0 and lit(sc, 3) == [1, 0.8, 0.8] and lit(sc, 5) == [0.1, 1, 0.8] and lit(sc, 9) == [1, 0.3, 0.8]
    alive = built(page([{"active": "A", "at": 1}], states={"inactive": {"plays": True, "bright": 1}}, camera={"follow": False}))      # a living collage
    assert [own(alive, i, 7) for i in range(3)] == [7, 7, 7] and lit(alive, 5) == [1, 1, 1] and alive.camera.view(5)[0] == 1
    assert [own(built(page([])), i, 7) for i in range(3)] == [7, 7, 7]      # without a route all of them play


def test_rows():
    s = page([{"active": "Low", "at": 2, "stay": 2}, {"active": "Row", "stay": 2}]); s["layers"][1:3] = [{"type": "slide", "name": "Row", "start": 0, "duration": 20, "panels": {"direction": "down"}, "layers": [panel("High", start=1, duration=19), panel("Low")]}]
    sc = built(s); row = sc.layers[1].units[0].sprite.scene; at = lambda i, t: round(row.layers[i].units[0].sprite.time(sc.layers[1].units[0].sprite.time(t) - row.layers[i].start), 3)
    assert [at(1, t) for t in (1, 3, 5, 9)] == [0, 1, 3, 15 - 8] and [at(0, t) for t in (3, 5)] == [0, 1], [at(1, t) for t in (1, 3, 5, 9)]
    sc.camera.hold(3.5); assert row.layers[0].units[0].sprite.shade == 0.55 and row.layers[1].units[0].sprite.shade == 1


def test_beats():
    """A panel hears the beats of the song at the time when it plays; while it stands still nothing beats in it."""
    beats = os.path.join(DIR, "beats.json"); import json; json.dump({"bpm": 60, "beat_s": [i + 0.25 for i in range(20)], "downbeat_s": []}, open(beats, "w"))
    s = page([{"active": "A", "at": 0, "stay": 3.5}, {"active": "B", "stay": 1.5}, {"active": "A"}]); s["music"] = {"beats": beats}
    sc = built(s); a = sc.layers[0].units[0].sprite; clock = a.scene.clock; assert clock is not sc.clock
    for t, since in ((1.5, 0.25), (3, 0.75), (4, 0.25), (4.9, 0.25), (5.5, 0.25), (6, 0.75)): assert abs(clock.since_beat(a.time(t))[0] - since) < 1e-6, t
    assert abs(sc.clock.since_beat(4.9)[0] - 0.65) < 1e-6


def test_clip_end():
    f = os.path.join(DIR, "clip.mp4"); subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=160x160:rate=10:duration=1", "-pix_fmt", "yuv420p", f], check=True)
    clip = {"type": "video", "src": f, "position": [200, 200]}; s = page([{"active": "A", "at": 0}]); s["layers"][0]["layers"].append(clip)
    end = lambda s: built(s).layers[0].units[0].sprite.scene.layers[2].source.end
    assert end(s) == "hold"; clip["end"] = "loop"; assert end(s) == "loop"; del clip["end"]; s["living_frame"]["clip_end"] = "bounce"; assert end(s) == "bounce"
    s["panels"] = s.pop("living_frame"); s["panels"] = {}; assert end(s) == "loop"


def test_song_of_a_panel():
    f = os.path.join(DIR, "song.wav"); subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "sine=duration=20", f], check=True)
    s = page([{"active": "A", "at": 1, "stay": 2}, {"active": "B", "stay": 2}, {"active": "A", "stay": 2}, {}]); s["layers"][0]["music"] = {"audio": f}
    tracks = sound.heard(built(s), ts := np.arange(0, 10, 0.5))[0]; power = sum(w for *_, w in tracks)
    assert power.tolist() == [1.0 if 1 <= t < 3 or 5 <= t < 7 else 0.0 for t in ts]; assert next(at for _, at, w in tracks if w[12] > 0)[12] == 3.0


def test_check_and_agent():
    def broken(f): s = page(copy.deepcopy(THERE)); f(s, s["living_frame"]); return " ".join(errors(s))
    assert "plais" in broken(lambda s, o: o.update(states={"inactive": {"plais": True}})) and "resting" in broken(lambda s, o: o.update(states={"resting": {}}))
    assert "staay" in broken(lambda s, o: o["route"][0].update(staay=2)) and "visit" in broken(lambda s, o: s["layers"][0].update(visit="B")) and broken(lambda s, o: o.update(clip_end="stop"))
    s = page(THERE); s = {**s, "layers": [{**{k: v for k, v in s.items() if k in ("layers", "living_frame")}, "type": "slide", "name": "Page", "start": 2, "duration": 20}], "duration": 22}; del s["living_frame"]
    assert "route A, B, A, page" in agent.outline(s); outside, l = agent.Work._outside(built(s), [0, 0]); assert l.spec["name"] == "A" and outside(2) == 5 and outside(4) == 9


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
