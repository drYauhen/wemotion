"""Everything on the timeline is a piece with a start and an end: pictures, texts, shapes, not only slides."""
import os, sys
import numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from motion.check import check
from motion.scene import Scene

RED, BLUE, GREEN = "#FF0000", "#0000FF", "#00FF00"


def shape(color, **more): return {"type": "shape", "size": [100, 100], "color": color, **more}
def scene(*layers, **more): return {"width": 100, "height": 100, "fps": 10, "layers": list(layers), **more}
def at(sc, t, rest=False): return sc.render(t, rest).getpixel((50, 50))


def test_three_in_a_row():
    sc = Scene(scene(shape(RED, duration=2), shape(BLUE, start=2, duration=1), shape(GREEN, start=4, duration=1)))
    assert sc.duration == 5      # the project ends with the last of them
    for rest in (False, True):
        assert at(sc, 0, rest)[:3] == at(sc, 1.99, rest)[:3] == (255, 0, 0) and at(sc, 2, rest)[:3] == (0, 0, 255)
        assert at(sc, 3, rest)[3] == at(sc, 3.9, rest)[3] == 0 and at(sc, 4, rest)[:3] == (0, 255, 0)      # the hole stays a hole


def test_without_an_end_it_stays():
    sc = Scene(scene(shape(RED, start=1), duration=4)); assert at(sc, 0.5)[3] == 0 and at(sc, 1)[3] == at(sc, 3.99)[3] == 255
    assert at(Scene(scene(shape(RED), shape(BLUE, start=1, duration=1))), 1.5)[:3] == (0, 0, 255) and Scene(scene(shape(RED), shape(BLUE, start=1, duration=1))).duration == 2


def test_it_leaves_before_its_end():
    fade = {"preset": "fade", "duration": 1, "easing": "linear"}
    sc = Scene(scene(shape(RED, start=1, duration=3, out=fade), duration=8)); assert at(sc, 2.9)[3] == 255 and 100 < at(sc, 3.5)[3] < 160 and at(sc, 4)[3] == 0
    sc = Scene(scene(shape(RED, start=1, out=fade), duration=8)); assert at(sc, 6.9)[3] == 255 and 100 < at(sc, 7.5)[3] < 160      # with the scene
    sc = Scene(scene(shape(RED, start=1, out={**fade, "at": 2}), duration=8)); assert at(sc, 2.9)[3] == 255 and 100 < at(sc, 3.5)[3] < 160      # seconds from its start
    word = {"type": "text", "text": "ABC", "start": 1, "duration": 3, "out": {**fade, "stagger": 0.5}}; l = Scene(scene(word, duration=8)).layers[0]
    assert [round(sum(l._out_time(u)), 6) for u in l.units] == [3, 3.5, 4]      # the last letter is gone when the text is over


def test_moved_with_everything_in_it():
    """The same picture later on is the same picture: its move, its way in and out, the times of its effects."""
    def one(a): return Scene(scene(shape(RED, start=a, duration=3, size=[40, 40], move={"x": [[0, -30], [3, 30]]}, **{"in": {"preset": "fade", "duration": 1}, "out": {"preset": "pop", "duration": 0.5}},
                                         effects=[{"effect": "flash", "when": "at", "at": [1.5]}]), duration=12))
    a, b = one(0), one(5)
    for t in (0.4, 1.5, 1.6, 2.2, 2.8): assert a.render(t).tobytes() == b.render(t + 5).tobytes(), t


def test_pinned_to_marks():
    sc = Scene(scene(shape(RED, start=0, duration=1, pin={"start": {"marker": "A"}, "end": {"marker": "B"}}), duration=8, markers=[{"t": 2, "name": "A"}, {"t": 5, "name": "B"}]))
    assert (sc.layers[0].start, sc.layers[0].end) == (2, 5)
    sc = Scene(scene(shape(RED, pin={"start": {"marker": "A"}}), duration=8, markers=[{"t": 2, "name": "A"}])); assert (sc.layers[0].start, sc.layers[0].end) == (2, None)


def test_a_piece_takes_over():
    tr = {"preset": "fade", "duration": 1, "easing": "linear"}; ground = shape(GREEN)
    sc = Scene(scene(ground, shape(RED, duration=2), shape(BLUE, start=2, duration=2, transition=tr), duration=6))
    assert at(sc, 1.9)[:3] == (255, 0, 0) and at(sc, 3.01)[:3] == (0, 0, 255) and at(sc, 4)[:3] == (0, 255, 0)
    r, g, b, a = at(sc, 2.5); assert 120 < r < 135 and 120 < b < 135 and g < 5 and a == 255      # the ground does not shine through
    # the new one is smaller: what it does not cover goes as it comes, not all at once at the end
    sc = Scene(scene(shape(RED, duration=2), shape(BLUE, start=2, size=[20, 20], transition=tr), duration=6)); far = [sc.render(t).getpixel((10, 10))[3] for t in (1.9, 2.25, 2.5, 2.75, 3)]
    assert far[0] == 255 and all(abs(x - y) < 8 for x, y in zip(far[1:], (191, 128, 64, 0))), far
    # a hole between them, or nothing at all: the new one is simply there
    for l in ([shape(RED, duration=1.5)], []): assert at(Scene(scene(*l, shape(BLUE, start=2, duration=2, transition=tr), duration=6)), 2.1)[:3] == (0, 0, 255)
    # the one on its track, not whatever else ends then
    sc = Scene(scene(shape(RED, duration=2, track=1), shape(GREEN, duration=2, track=0, size=[20, 20], position=[10, 10]), shape(BLUE, start=2, track=1, transition=tr), duration=6)); assert [bool(l.next) for l in sc.layers] == [True, False, False]


def test_the_one_before_holds_its_last_moment():
    """`before: hold`: it stays as it was at the cut, whatever it is; without it, it goes on."""
    tr = {"preset": "fade", "duration": 1, "easing": "linear"}; run = {"x": [[0, 0], [4, 40]]}
    inner = {"type": "slide", "duration": 2, "layers": [shape(RED, duration=4, size=[20, 20], move=run)]}
    for one in (shape(RED, duration=2, size=[20, 20], move=run), inner):
        def scenes(**k): return Scene(scene(one, shape(BLUE, start=2, duration=2, size=[4, 4], position=[2, 2], transition={**tr, **k}), duration=4))
        left = lambda sc, t: np.nonzero(np.asarray(sc.render(t))[:, :, 0] > 0)[1].min()
        cut, on, hold = left(scenes(), 1.99), left(scenes(), 2.5), left(scenes(before="hold"), 2.5)
        assert on > cut + 2 and abs(hold - cut) <= 1, (cut, on, hold)
        assert scenes().render(1.9).tobytes() == scenes(before="hold").render(1.9).tobytes() and scenes().render(3.1).tobytes() == scenes(before="hold").render(3.1).tobytes()
    said = [x["text"] for x in check(scene(shape(RED, duration=2), shape(BLUE, start=2, transition={**tr, "before": "stop"}), duration=4), build=False)]
    assert said and "before" in said[0]


def test_every_transition_between_pieces():
    from motion.transitions import TRANSITIONS
    for n in TRANSITIONS:
        l = lambda c, **k: shape(c, size=[60, 60], **k); sc = Scene(scene(l(RED, duration=2), l(BLUE, start=2, duration=2, transition={"preset": n, "duration": 1}), duration=4))
        plain = Scene(scene(l(RED, duration=2), l(BLUE, start=2, duration=2), duration=4))
        assert sc.render(1.9).tobytes() == plain.render(1.9).tobytes() and sc.render(3).tobytes() == plain.render(3).tobytes(), n
        assert any(sc.render(t).tobytes() != plain.render(t).tobytes() for t in (2, 2.2, 2.5)), n
        if n in ("fade", "flash", "iris", "wipe", "tear"): assert all(sc.render(t).getpixel((5, 5))[3] == 0 for t in (2, 2.2, 2.5, 2.8)), n      # nothing is painted beside them


def test_a_clip_that_is_over_does_not_begin_again():
    from motion.video import VideoSource
    v = VideoSource.__new__(VideoSource); v.clip = type("C", (), {"info": {"fps": 10}}); v.a, v.b, v.speed, v.end, v.over = 0.0, 3.0, 1.0, "loop", None
    assert v.index(3.2) == 2
    v.over = 3.0; assert v.index(2.9) == 29 and v.index(3.2) == 29
    v.over = 2.0; assert v.index(2.5) == 25 and v.index(3.4) == 29      # there is more of the clip: it goes on
    v.over = 4.0; assert v.index(3.5) == 5 and v.index(4.5) == 15


def test_check():
    said = lambda *l, **m: [x["text"] for x in check(scene(*l, **m), build=False)]
    assert not said(shape(RED, start=1, duration=2, track=1, pin={"start": {"marker": "A"}}), duration=4, markers=[{"t": 2, "name": "A"}])
    assert "kept aside" in said(shape(RED, start=5), duration=4)[0] and "more than 0" in said(shape(RED, duration=0), duration=4)[0]
    assert "it is over after 2 s" in said(shape(RED, start=1, duration=2, out={"preset": "fade", "at": 2.5}), duration=4)[0]

    tr = {"preset": "fade"}; assert not said(shape(RED, duration=2), shape(BLUE, start=2, transition=tr), duration=4) and "does nothing" in said(shape(RED, duration=1), shape(BLUE, start=2, transition=tr), duration=4)[0]


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
