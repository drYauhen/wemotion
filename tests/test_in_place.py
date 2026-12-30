"""What moves in its place, one list for layers, letters, slides and parts of a drawing: Bounce, Sway, Spin, Flicker.
Run: .venv/bin/python tests/test_in_place.py"""
import json, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from motion import check, effects, lights
from motion.scene import Scene

W, H = 320, 200
json.dump({"bpm": 120, "period": 0.5, "beat_s": [k * 0.5 for k in range(24)], "downbeat_s": [k * 2.0 for k in range(6)]}, open(TMP + "/beats.json", "w"))
json.dump({"duration_s": 12, "sections": [{"name": "Verse", "kind": "verse", "start_s": 0, "end_s": 4}, {"name": "Chorus", "kind": "chorus", "start_s": 4, "end_s": 8}, {"name": "Verse 2", "kind": "verse", "start_s": 8, "end_s": 12}], "lines": []}, open(TMP + "/song.json", "w"))
open(TMP + "/toy.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 50 50"><rect id="body" x="0" y="40" width="50" height="10" fill="#00FF00"/><rect id="ball" x="20" y="20" width="10" height="10" fill="#FF0000"/>'
                                    '<rect class="dot" x="2" y="2" width="6" height="6" fill="#0000FF"/><rect class="dot" x="42" y="2" width="6" height="6" fill="#0000FF"/></svg>')
def box(*fx, **k): return {"type": "shape", "size": [60, 30], "color": "#FF0000", "position": [160, 100], "effects": list(fx), **k}
def toy(*fx, **k): return {"type": "svg", "src": "toy.svg", "width": 100, "position": [160, 100], "effects": list(fx), **k}
def scene(*ls, **k): s = Scene({"width": W, "height": H, "fps": 24, "duration": 12, "layers": list(ls), **k}, TMP); assert not s.warnings, s.warnings; return s
SONG = {"music": {"song": "song.json", "beats": "beats.json"}}


def seen(s, t, c=0):
    """(left, top, right, bottom) of what is painted in the color c, and how much there is of it."""
    a = np.asarray(s.render(t).convert("RGBA"), int); m = (a[..., c] > 120) & (a[..., 3] > 60) & (a[..., [i for i in range(3) if i != c]].max(-1) < 90)
    ys, xs = np.nonzero(m); return (xs.min(), ys.min(), xs.max() + 1, ys.max() + 1) if len(xs) else None
def mid(b): return (b[0] + b[2]) / 2, (b[1] + b[3]) / 2


def test_sway_begins_at_rest_and_never_stops():
    s = scene(box({"effect": "sway", "up": 20, "time": 2, "later": 0}, start=1.3)); at = lambda t: 100 - mid(seen(s, t))[1]
    assert abs(at(1.3)) <= 0.5 and abs(at(1.8) - 20) <= 0.5 and abs(at(2.3)) <= 0.5 and abs(at(2.8) + 20) <= 0.5 and abs(at(9.8) - 20) <= 0.5
    grows = scene(box({"effect": "sway", "up": 0, "grow": 0.5, "time": 4, "later": 0})); assert seen(grows, 1)[2] - seen(grows, 1)[0] == 90 and mid(seen(grows, 1)) == (160, 100)
    with_in = scene(box({"effect": "sway", "up": 40, "time": 2, "later": 0}, **{"in": {"preset": "fade", "duration": 1, "easing": "linear"}}))      # it grows with the way in
    st = with_in.layers[0]; u = st.units[0]; assert 99 - 21 < mid(seen(with_in, 0.5) or (0, 0, 0, 160))[1] <= 100
    feet = scene(box({"effect": "sway", "up": 0, "grow": 0.5, "time": 4, "later": 0, "anchor": 1})); assert seen(feet, 1)[3] == 115


def test_letters_follow_each_other():
    text = {"type": "text", "text": "HH", "font": "Inter-Black", "size": 80, "color": "#FF0000", "split": "chars", "position": [160, 100]}
    def tops(later): s = scene({**text, "effects": [{"effect": "sway", "up": 20, "time": 2, "later": later}]}); a = np.asarray(s.render(0.5).convert("RGBA"))[..., 3] > 60; return [int(np.nonzero(p.any(1))[0][0]) for p in (a[:, :160], a[:, 160:])]
    a, b = tops(0); assert a == b
    a, b = tops(0.25); assert 18 <= b - a <= 22


def test_what_cuts_it_does_not_break_it_off():
    fx = {"effect": "sway", "up": 30, "time": 0.8, "later": 0}
    s = scene(box({**fx, "sections": ["chorus"]}), **SONG); at = lambda t: 100 - mid(seen(s, t))[1]; ys = [at(3.5 + k / 24) for k in range(130)]
    assert at(3) == 0 and at(8.5) == 0 and max(ys) > 25 and max(abs(a - b) for a, b in zip(ys, ys[1:])) < 14
    s = scene(box({**fx, "start": 2, "end": 5})); assert at(1.9) == 0 == at(5.1) and max(at(3 + k / 24) for k in range(24)) > 25 and abs(at(4.97)) < 3


def test_spin():
    turned = lambda s, t: (lambda b: b[3] - b[1] > b[2] - b[0])(seen(s, t))
    s = scene(box({"effect": "spin", "time": 4})); assert not turned(s, 0) and turned(s, 1) and not turned(s, 2) and turned(s, 11)
    s = scene(box({"effect": "spin", "time": 4, "end": 5})); assert seen(s, 5.2) == seen(s, 0) and abs(seen(s, 4.95)[3] - 115) < 3      # whole turns until its end
    s = scene(box({"effect": "spin", "when": "at", "at": [3], "time": 1})); assert seen(s, 2.9) == seen(s, 0) == seen(s, 4.1) and turned(s, 3.36)
    s = scene(box({"effect": "spin", "time": 1, "sections": ["chorus"]}), **SONG); assert seen(s, 3.8) == seen(s, 0) == seen(s, 8.3) and turned(s, 5.25)


def test_flicker():
    s = scene(box({"effect": "flicker", "form": 1, "depth": 1, "time": 2, "together": 0})); a = lambda t: s.render(t).convert("RGBA").getpixel((160, 100))[3]
    assert a(0) == 255 and a(1) == 0 and a(2) == 255 and 100 < a(0.5) < 150


def test_parts_of_a_drawing():
    still = scene(toy()); ball, body = seen(still, 0), seen(still, 0, 1); assert ball == (150, 90, 170, 110)
    s = scene(toy({"effect": "bounce", "part": "#ball", "height": 40, "squash": 0, "time": 0.4, "weak": 1}), **SONG)      # on the beat, in pixels of the canvas
    assert abs(seen(s, 2.2)[1] - 50) <= 1 and seen(s, 2.45) == ball and seen(s, 2.2, 1) == body
    s = scene(toy({"effect": "sway", "part": "ball", "up": 30, "time": 2}, {"effect": "spin", "part": "ball", "time": 1})); x, y = mid(seen(s, 0.5)); assert abs(x - 160) <= 1 and abs(y - 70) <= 1    # what floats and spins floats straight
    s = scene(toy({"effect": "sway", "part": ".dot", "up": 3, "time": 2, "later": 0.5})); a = np.asarray(s.render(0.5).convert("RGBA"), int)[..., 2]; a = a > 200
    tops = [int(np.nonzero(p.any(1))[0][0]) for p in (a[:, :160], a[:, 160:])]; assert abs(tops[1] - tops[0] - 6) <= 1
    s = scene(toy({"effect": "sway", "up": 20, "time": 2}, {"effect": "flicker", "part": "#ball", "form": 1, "depth": 1, "time": 1})); assert seen(s, 0.5) is None and abs(seen(s, 0.5, 1)[1] - body[1] + 20) <= 1    # the whole and a part
    s = scene(toy({"effect": "bounce", "part": "#ball", "when": "in", "height": 40, "squash": 0, "time": 0.4}, start=2, **{"in": {"preset": "appear", "delay": 1}})); assert abs(seen(s, 3.2)[1] - 50) <= 1 and seen(s, 4.5) == ball
    s = scene({"type": "slide", "start": 0, "duration": 12, "inside_effects": [{"effect": "sway", "part": "#ball", "up": 30, "time": 2}], "layers": [toy(), box(position=[40, 30])]}); assert abs(seen(s, 0.5)[1] - 15) <= 1 and abs(seen(s, 0.5)[3] - 80) <= 1
    bad = Scene({"width": W, "height": H, "duration": 3, "layers": [toy({"effect": "spin", "part": "#nobody"}), toy({"effect": "grain", "part": "#ball"})]}, TMP); assert len(bad.warnings) == 2, bad.warnings


def test_joint_of_a_figure():
    open(TMP + "/girl.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g id="coco"><g id="coco-body"><rect x="0" y="0" width="100" height="100" fill="#00FF00"/></g><g id="coco-hand-left" data-pivot="50 80"><rect x="45" y="20" width="10" height="60" fill="#FF0000"/></g></g></svg>')
    s = scene({"type": "svg", "src": "girl.svg", "width": 100, "position": [160, 100], "effects": [{"effect": "sway", "part": "hand-left", "up": 0, "turn": 90, "time": 4}]}); a = seen(s, 1); assert abs(a[0] - 160) <= 1 and abs(mid(a)[1] - 130) <= 1, a      # it lies on its side, held in its joint


def test_pieces_and_relays():
    from PIL import Image
    Image.new("RGB", (100, 60), "#FF0000").save(TMP + "/p.png")
    pic = {"type": "image", "src": "p.png", "width": 100, "position": [160, 100]}
    s = scene({**pic, "pieces": {}, "effects": [{"effect": "sway", "up": 20, "time": 2}]}); assert seen(s, 0)[1] - seen(s, 0.5)[1] > 17
    r = [{**pic, "name": f"P{i}", "effects": [{"effect": "sway", "up": 20, "time": 2, "later": 0}]} for i in range(2)]
    s = scene({"type": "slide", "start": 0, "duration": 12, "relay": {}, "layers": r}); assert len({mid(seen(s, t))[1] for t in (0.2, 0.4, 0.6, 0.8, 1.0) if seen(s, t)}) > 1


def test_the_check_and_the_library():
    say = lambda l: [str(x) for x in check.check({"width": W, "height": H, "duration": 3, "layers": [l]}, TMP)]
    assert not say(toy({"effect": "spin", "part": "#ball"})) and not say(box({"effect": "sway", "anchor": "top"}))
    for l, word in ((box(idle={"preset": "wave"}), "sway"), (toy(animate=[{"target": "#ball", "behavior": "spin"}]), "effect: spin"), (toy({"effect": "spin", "part": "#nobody"}), "#nobody"),
                    (toy({"effect": "grain", "part": "#ball"}), "grain"), (box({"effect": "spin", "part": "#ball"}), "svg"), (box({"effect": "sway", "when": "beat"}), "answers")):
        assert any(word in x for x in say(l)), (word, say(l))
    movers = {e["name"] for e in effects.listing() if e["moves"]}; assert movers == {"bounce", "sway", "spin", "flicker"} <= set(lights.DRAWN)


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
