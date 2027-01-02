"""Film shots: one place in several shots, by the time of the project, and drawings that stay sharp when they are seen from near.
Run: .venv/bin/python tests/test_shots.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import check, keep, svg
from motion.scene import Scene

BALL = {"type": "shape", "shape": "ellipse", "size": [20, 20], "color": "#FF0000", "position": [100, 50], "move": {"x": [[0, -90], [18, 90]]}}


def shots(at=4.0, **place):
    world = {"type": "slide", "use": "Street", "start": 0, "duration": 3, **(place or {"clock": "project"})}
    return {"width": 200, "height": 100, "fps": 10, "duration": 12, "shared": {"Street": {"layers": [BALL]}},
            "layers": [{"type": "slide", "name": "Shot", "start": at, "duration": 3, "layers": [world]}]}


def ball(scene, t):
    """Where the middle of the ball is, px."""
    a = np.asarray(scene.render(t))[..., 3]; return float(np.nonzero(a > 128)[1].mean())


def test_the_street_goes_by_the_project():
    alone = Scene({**shots(), "layers": [BALL]})
    for at in (2.0, 4.0, 7.5):
        sc = Scene(shots(at))
        for t in (at + 0.1, at + 2): assert abs(ball(sc, t) - ball(alone, t)) < 1, (at, t)
    chosen = Scene(shots(7.5, **{"from": 1.0})); assert abs(ball(chosen, 8.5) - ball(alone, 2.0)) < 1      # from a second of its own
    one = {**shots()["layers"][0], "start": 0}; lone = Scene({**shots(), "_origin": 5.0, "layers": one["layers"]}); assert abs(ball(lone, 1) - ball(alone, 6)) < 1      # the editor shows a shot alone


def test_a_kept_shot_that_was_moved():
    k = keep.Keep(); k.build(lambda: Scene(shots(2.0))); moved = k.build(lambda: Scene(shots(6.0))); assert abs(ball(moved, 7) - ball(Scene(shots(6.0)), 7)) < 0.5


def test_check():
    assert not [x for x in check.check(shots()) if "clock" in x["text"]]
    wrong = [x for x in check.check(shots(clock="projekt"), build=False) if x["level"] == "error"]; assert wrong and "clock" in wrong[0]["text"] + wrong[0]["where"]


TEXT = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40" width="40" height="40"><path d="M5 5 L35 9 L20 36 Z" fill="#103080"/></svg>'


def soft(scene):
    """How many pixels are neither in nor out."""
    a = np.asarray(scene.render(0))[..., 3]; return int(((a > 20) & (a < 235)).sum())


def test_a_drawing_from_near_is_sharp():
    import tempfile
    d = tempfile.mkdtemp(); open(os.path.join(d, "a.svg"), "w").write(TEXT)
    inside = [{"type": "svg", "src": "a.svg", "position": [200, 200]}]; far = {"width": 400, "height": 400, "fps": 10, "duration": 1, "_base": d}
    near = Scene({**far, "layers": [{"type": "slide", "start": 0, "duration": 1, "scale": 6, "layers": inside}]}); own = Scene({**far, "layers": [{**inside[0], "scale": 6}]})
    assert soft(near) < soft(own) * 1.8, (soft(near), soft(own))
    edged = Scene({**far, "layers": [{"type": "slide", "start": 0, "duration": 1, "scale": 4, "layers": [{**inside[0], "edge": {"kind": "scissors", "params": {"rim": 4}}}]}]})
    assert np.asarray(edged.render(0))[..., 3].max() == 255
    src = svg.SvgSource(TEXT); assert src.frame(0).size == (40, 40)


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
