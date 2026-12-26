"""The active zone of a slide: what lies after its end is kept aside and never gets out (slides.aside)."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from motion.check import check
from motion.scene import Scene

RED, BLUE, GREEN = "#FF0000", "#0000FF", "#00FF00"
def shape(color, **more): return {"type": "shape", "size": [100, 100], "color": color, **more}
def slide(*layers, **more): return {"type": "slide", "start": 0, "layers": list(layers), **more}
def scene(*layers, **more): return {"width": 100, "height": 100, "fps": 10, "layers": list(layers), **more}
def at(sc, t): return sc.render(t).getpixel((50, 50))
def under(**zone):      # a slide of 2 s with something green after its end, and one that fades in over it
    return Scene(scene(slide(shape(RED), shape(GREEN, start=2, duration=3), duration=2, name="A", **zone), slide(shape(BLUE), name="B", start=2, duration=2, transition={"preset": "fade", "duration": 1, "easing": "linear"}) | {"start": 2}, duration=4))


def test_nothing_past_it_under_a_transition():
    assert at(under(), 2.2)[1] > 100                         # only trimmed: it is seen for a moment, as before
    p = at(under(active_until=2), 2.2); assert p[1] == 0 and p[0] > 100      # kept aside


def test_a_slide_pulled_too_far_shows_nothing_more():
    sc = Scene(scene(slide(shape(RED), shape(GREEN, start=2, duration=3), duration=6, active_until=2), duration=6))
    assert at(sc, 1)[:3] == at(sc, 3)[:3] == (255, 0, 0)
    assert at(Scene(scene(slide(shape(GREEN, start=2, duration=3), duration=6), duration=6)), 3)[:3] == (0, 255, 0)


def test_what_lies_over_the_end_stands_still():
    goes = shape(RED, start=0, duration=8, move={"x": [[0, 0], [8, 800]]})
    sc = Scene(scene(slide(goes, duration=6, active_until=2), width=1000, duration=6))
    def left(t): return sc.render(t).getbbox()[0]
    assert left(1) < left(1.9) and abs(left(2.5) - left(5)) < 1 and abs(left(5) - left(1.99)) <= 2


def test_linked_copies_share_it():
    made = {"X": {"layers": [shape(RED), shape(GREEN, start=2, duration=3)], "active_until": 2}}
    sc = Scene(scene(slide(use="X", duration=5), shared=made, duration=5)); assert at(sc, 3)[:3] == (255, 0, 0)


def test_the_check_knows_it():
    text = str(check(scene(shape(RED, start=0, duration=2), shape(GREEN, start=3, duration=2), duration=2))); assert "kept aside" in text
    text = str(check(scene(slide(shape(RED), shape(GREEN, start=2.5, duration=2), duration=2, active_until=2), duration=2))); assert "kept aside" in text and "active_until" in text
    assert "kept aside" not in str(check(scene(slide(shape(RED), shape(GREEN, start=2.5, duration=2), duration=2), duration=2)))


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
