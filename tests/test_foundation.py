"""Checks for the engine foundation (cues, reactions, groups, layer moves, seeds, scaled and ranged renders).
Run: .venv/bin/python -m pytest tests  (or .venv/bin/python tests/test_foundation.py)"""
import os, subprocess, sys, tempfile, json
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from motion.scene import Scene, Group
from motion.rand import rng
from motion.export import export

W, H = 400, 200


def shape_scene(**layer):
    spec = {"width": W, "height": H, "fps": 30, "duration": 2.0,
            "layers": [{"type": "shape", "size": [40, 40], "color": "#FF0000", "position": [200, 100], **layer}]}
    return Scene(spec)


def bbox(img):
    return img.getchannel("A").point(lambda v: 255 if v > 127 else 0).getbbox()   # solid part (edges are soft)


def test_seed_is_keyed():
    assert rng(7, "L1.W2", "tilt").random() == rng(7, "L1.W2", "tilt").random()
    assert rng(7, "L1.W2", "tilt").random() != rng(7, "L1.W3", "tilt").random()
    assert rng(7, "L1.W2", "tilt").random() != rng(8, "L1.W2", "tilt").random()


def test_unit_cues_override_layer_timing():
    sc = shape_scene(**{"in": {"preset": "fade", "duration": 0.2}})
    layer = sc.layers[0]; u = layer.units[0]
    u.cues = {"in": 1.0}
    assert layer.state(u, 0.95)["opacity"] == 0.0
    assert abs(layer.state(u, 1.3)["opacity"] - 1.0) < 1e-9


def test_out_cue():
    sc = shape_scene(**{"out": {"preset": "fade", "duration": 0.2}})
    layer = sc.layers[0]; u = layer.units[0]
    u.cues = {"out": 1.0}
    assert layer.state(u, 0.9).get("opacity", 1.0) == 1.0
    assert layer.state(u, 1.25)["opacity"] == 0.0


def test_reaction_starts_at_event_and_dies_out():
    sc = shape_scene()
    layer = sc.layers[0]; u = layer.units[0]
    u.reactions = [(1.0, "shake", {"amp": 20})]
    assert layer.state(u, 0.99).get("x", 0.0) == 0.0
    assert abs(layer.state(u, 1.03)["x"]) > 1.0
    assert abs(layer.state(u, 1.9)["x"]) < 0.1


def test_group_moves_its_units():
    sc = shape_scene()
    x0 = bbox(sc.render(0.5))[0]
    sc.layers[0].units[0].group = Group((200, 100), rest={"x": 50})
    assert bbox(sc.render(0.5))[0] - x0 == 50


def test_group_rotation_and_animation():
    sc = shape_scene(position=[300, 100])
    # rotate 180 degrees around the canvas center: the square goes from x~300 to x~100
    sc.layers[0].units[0].group = Group((200, 100), fn=lambda t, ctx: {"rot": 180 * t})
    l, _, r, _ = bbox(sc.render(1.0))
    assert abs((l + r) / 2 - 100) <= 1


def test_layer_move_keyframes():
    sc = shape_scene(move={"x": [[0, 0], [1.0, 100, "linear"]], "scale": [[0, 1], [1.0, 2, "linear"]]})
    l, t, r, b = bbox(sc.render(1.0))
    assert abs((l + r) / 2 - 300) <= 1 and abs((r - l) - 80) <= 2
    assert bbox(sc.render(1.0, rest=True)) == bbox(shape_scene().render(0))   # rest view ignores the move


def test_render_scale():
    sc = shape_scene()
    img = sc.render(0.5, scale=0.5)
    assert img.size == (W // 2, H // 2)
    l, t, r, b = bbox(img)
    assert abs((r - l) - 20) <= 1 and abs((l + r) / 2 - 100) <= 1


def test_range_draft_with_audio():
    d = tempfile.mkdtemp()
    wav = os.path.join(d, "tone.wav")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=f=440:d=3", wav], check=True)
    spec = {"width": W, "height": H, "fps": 30, "duration": 3.0, "music": {"audio": wav},
            "layers": [{"type": "shape", "size": [40, 40], "color": "#FF0000"}]}
    sc = Scene(spec, d)
    assert sc.audio and not sc.warnings
    out = export(sc, d, "clip", ["preview"], t0=1.0, t1=2.0, scale=0.5, fps=15)[0]
    info = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-of", "json", out],
                                     capture_output=True, text=True, check=True).stdout)
    kinds = {s["codec_type"]: s for s in info["streams"]}
    assert "audio" in kinds
    v = kinds["video"]
    assert (v["width"], v["height"]) == (W // 2, H // 2)
    assert abs(float(v.get("duration", 1.0)) - 1.0) < 0.1


def test_missing_audio_is_a_warning():
    sc = Scene({"width": W, "height": H, "duration": 1.0, "music": {"audio": "nope.wav"}, "layers": []})
    assert sc.audio is None and any("Missing audio" in w for w in sc.warnings)



SONG = {"duration_s": 60, "sections": [], "lines": [
    {"id": "L1", "kind": "lead", "section": "V", "start_s": 10, "end_s": 40, "text": "I fly", "words": [
        {"id": "L1.W1", "text": "I", "core": "i", "start_s": 10, "end_s": 10.2},
        {"id": "L1.W2", "text": "fly", "core": "fly", "start_s": 11, "end_s": 40}]},      # stretched over the solo
    {"id": "L2", "kind": "lead", "section": "V", "start_s": 40, "end_s": 57, "text": "so", "words": [
        {"id": "L2.W1", "text": "so", "core": "so", "start_s": 40, "end_s": 57}]}]}


def song_scene(layer):
    return Scene({"width": 960, "height": 540, "fps": 30, "duration": 60, "_song": SONG, "layers": [layer]})


def test_gaps_ignore_a_stretched_last_word():
    from motion.music import gaps
    assert gaps(SONG, 60, hold=3, min_gap=6) == [(0.0, 10), (14, 40), (43, 60)]


def test_flight_only_where_nobody_sings():
    for path in ("circle", "hover", "cross"):
        sc = song_scene({"type": "flight", "src": "hawk", "path": path, "count": 3, "size": 200, "radius": 150, "pick": [2]})
        assert not sc.warnings, sc.warnings
        assert sc.render(12).getbbox() is None and sc.render(41).getbbox() is None
        a = sc.render(27)
        assert a.getbbox() and a.tobytes() == song_scene(sc.layers[0].spec).render(27).tobytes()   # any frame alone


def test_flight_missing_art_is_a_warning():
    assert any("no art" in w for w in song_scene({"type": "flight", "src": "unicorn"}).warnings)


def test_winged_plate_and_hold():
    lay = {"type": "lyrics", "look": "Garage Linocut", "cast": [{"match": ["fly"], "role": "winged"}]}
    ids = [u.uid for u in song_scene(lay).layers[0].units]
    assert ids[:2] == ["L1.W2.wing+1", "L1.W2.wing-1"] and "L1.W2" in ids   # wings behind the line
    assert song_scene(lay).render(20).getbbox()                             # without hold it stays for the whole solo
    assert song_scene(dict(lay, hold=3)).render(20).getbbox() is None


def test_no_wings_while_something_flies():
    lay = {"type": "lyrics", "look": "Garage Linocut", "hold": 3, "cast": [{"match": ["fly"], "role": "winged"}]}
    def winged(when, **kw):
        sc = Scene({"width": 960, "height": 540, "fps": 30, "duration": 60, "_song": SONG,
                    "layers": [{"type": "flight", "size": 100, "when": when}, dict(lay, **kw)]})
        return any("wing" in u.uid for u in sc.layers[1].units)
    assert winged([[20, 30]]) and not winged([[13, 30]]) and winged([[13, 30]], wings="always")


def test_dash_joined_words_are_two_plates():
    from motion.lyrics import _clean_words
    a, b = _clean_words([{"id": "L1.W3", "text": "high—look", "core": "highlook", "start_s": 1.0, "end_s": 1.8}])
    assert (a["id"], a["core"], b["id"], b["core"]) == ("L1.W3", "high", "L1.W3b", "look")
    assert a["start_s"] == 1.0 and a["end_s"] == b["start_s"] == 1.4 and b["end_s"] == 1.8


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn(); print("ok", name)
