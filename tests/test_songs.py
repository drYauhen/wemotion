"""A song on any slide: python tests/test_songs.py"""
import json, os, subprocess, sys, tempfile, wave
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import numpy as np
from motion import flight, music, sound, tools
from motion.scene import Scene

W, H = 320, 180
TMP = tempfile.mkdtemp()
RED, BLUE = ({"type": "shape", "size": [W, H], "color": c} for c in ("#FF0000", "#0000FF"))


def tone(name, hz, seconds=30, sr=22050):
    p = os.path.join(TMP, name + ".wav")
    if not os.path.exists(p):
        x = (np.sin(2 * np.pi * hz * np.arange(seconds * sr) / sr) * 16000).astype(np.int16)
        with wave.open(p, "wb") as f: f.setnchannels(1); f.setsampwidth(2); f.setframerate(sr); f.writeframes(x.tobytes())
    return p


def song(name, hz, offset=0.0, sections=()):
    """A song with beats at its own seconds + 0.25 and these sections."""
    with open(os.path.join(TMP, name + ".json"), "w") as f:
        json.dump({"duration_s": 30, "lines": [], "sections": [{"name": n, "kind": "verse", "start_s": a, "end_s": b} for n, a, b in sections]}, f)
    with open(os.path.join(TMP, name + "-beats.json"), "w") as f: json.dump({"beat_s": [i + 0.25 for i in range(30)], "period": 1.0}, f)
    return {"audio": tone(name, hz), "song": name + ".json", "beats": name + "-beats.json", "offset": offset}


A, B, C = song("a", 440, sections=[("Verse", 0, 6), ("Chorus", 6, 30)]), song("b", 880, sections=[("Verse", 0, 3), ("Chorus", 3, 30)]), song("c", 1760)


def slide(start, duration, layers=(RED,), **k): return {"type": "slide", "start": start, "duration": duration, "layers": list(layers), **k}
def project(layers, **k): return Scene({"width": W, "height": H, "fps": 30, "layers": layers, **k}, TMP)
def inside(sc, i): return sound._inside(sc.layers[i]).scene


def volumes(sc, *times):
    """{song: [power at each time]}, and the place in the file"""
    ts = np.array(times, float); out, at = {}, {}
    for p, a, w in sound.heard(sc, ts)[0]:
        n = os.path.basename(p)[0]; out[n] = out.get(n, 0) + w; at[n] = np.where(w > 0, a, at.get(n, np.nan))
    return {n: np.round(v, 3).tolist() for n, v in out.items()}, at


def test_nearest_song_above():
    deep = slide(1, 3)
    sc = project([slide(4, 5, [deep]), slide(9, 5, [deep], music={**B, "offset": -2})], music=A)
    assert inside(sc, 0).clock.beat(0)[0] == 3 and inside(sc, 0).clock.audio == A["audio"]      # the project's, where the slide stands
    own = inside(sc, 1)
    assert own.clock.audio == B["audio"] and own.clock.offset == -2                              # its own, on its own time
    assert inside(own, 0).clock.audio == B["audio"] and inside(own, 0).clock.offset == -3        # and so for what is in it
    assert sc.clock.audio == A["audio"] and not sc.warnings


def test_the_song_moves_with_the_slide():
    for start in (2, 11.3):
        sc = project([slide(start, 5, [slide(0, 2, pin={"start": {"section": "Chorus"}})], music=B)], music=A)
        assert inside(sc, 0).slide_times() == [(3.0, 2)] and not sc.warnings                     # the chorus of its own song


def test_a_slide_stands_on_the_song_around_it():
    sc = project([slide(0, 2, music=B, pin={"start": {"section": "Chorus"}})], music=A, duration=20)
    assert sc.slide_times() == [(6.0, 2)]


def test_shared_slides_and_styles():
    shared = {"s": {"layers": [RED], "music": B, "styles": {"x": {"preset": "fade"}}}}
    sc = project([{"type": "slide", "use": "s", "start": 0, "duration": 2}, {"type": "slide", "use": "s", "start": 5, "duration": 2}],
                 shared=shared, styles={"x": {"preset": "pop"}, "y": {"preset": "pop"}}, music=A)
    for i in (0, 1): assert inside(sc, i).clock.audio == B["audio"] and inside(sc, i).clock.offset == 0
    assert {k: v["preset"] for k, v in inside(sc, 0).spec["styles"].items()} == {"x": "fade", "y": "pop"}


def test_a_song_inside_a_song():
    v, at = volumes(project([slide(4, 3, music={**B, "offset": -10}, **{"from": 1})], music=A, duration=20), 2, 5, 8)
    assert v == {"a": [1, 0, 1], "b": [0, 1, 0]}
    assert at["a"][2] == 8 and at["b"][1] == 12       # the outer one ran on; the inner one is `from` + `offset` in


def test_transition_crosses_over():
    t = {"preset": "wipe", "duration": 1}
    three = [slide(0, 5, music=A), slide(5, 5, music=B, transition=t), slide(10, 5, music=C)]
    v, _ = volumes(project(three), 4.9, 5.25, 5.5, 6, 9.9, 10.1)
    assert v == {"a": [1, .75, .5, 0, 0, 0], "b": [0, .25, .5, 1, 1, 0], "c": [0, 0, 0, 0, 0, 1]}
    # back to the song around them
    v, _ = volumes(project([slide(0, 5, music=B), slide(5, 5, transition=t)], music=A), 4, 5.25, 7)
    assert v == {"b": [1, .75, 0], "a": [0, .25, 1]}
    # between two slides with songs the outer song never leaks
    v, _ = volumes(project([three[0], three[1]], music=C), 5.25, 5.5, 5.75)
    assert v.get("c", [0, 0, 0]) == [0, 0, 0]


def test_carousel_sounds_with_the_main_screen():
    for begin in ("front", "seen"):
        sc = project([slide(0, 6, music=A), slide(6, 6, music=B), slide(12, 6, music=C)], carousel={"time": 2, "begin": begin})
        v, at = volumes(sc, 1, 5.9, 6.14, 6.3, 11.9, 12.5)
        assert v == {"a": [1, 1, .5, 0, 0, 0], "b": [0, 0, .5, 1, 1, 0], "c": [0, 0, 0, 0, 0, 1]}, v
        assert (at["b"][3] > 0.31) == (begin == "seen")   # it played before its turn already, unheard


def test_every_behaviour_listens_to_the_song_of_its_slide():
    dots = [{"type": "shape", "size": [W, H], "color": "#222222"}] + [{"type": "shape", "size": [40, 40], "color": "#FF0000", "position": [60 + 90 * i, 90]} for i in range(3)]
    own = {**B, "offset": -10.1}   # beats at 0.15, 1.15 … of the slide, at 0.25, 1.25 … of the project
    for start in (3, 5.4):
        c = slide(start, 8, dots, collage={"in": {"preset": "one_by_one", "params": {"pace": "beat"}}})
        def down(spec):   # when the pieces touch the table, on the slide's time
            sc = inside(project([spec], music=A), 0); ts = np.arange(0, 6, 0.01)
            return [round(float(ts[max(i for i, t in enumerate(ts) if l.carry(t)[2] > 0.05)]), 1) for l in sc.layers if l.carry]
        mine, around = sorted(down({**c, "music": own})), sorted(down(c))
        assert len(mine) == 3 and all(abs((t - 0.15 + 0.5) % 1 - 0.5) < 0.12 for t in mine), mine
        assert all(abs((t + start - 0.25 + 0.5) % 1 - 0.5) < 0.12 for t in around), around
    # a slide with its own song keeps it whatever places the slides in it, and what places the slide itself
    for how in ({"panels": {}}, {"carousel": {"time": 1}}, {"collage": {"in": {"preset": "fly_together"}}}):
        s = slide(2, 6, [slide(0, 3, dots[1:2]), slide(3, 3, dots[1:2])], music=own, **how)
        for around in ({}, {"panels": {}}, {"carousel": {"time": 1}}):
            sc = project([slide(0, 2), s, slide(8, 2)], music=A, **around)
            assert inside(inside(sc, 1), 1).clock.offset == -13.1 and not sc.warnings, (how, around)
            v, _ = volumes(sc, 1, 5, 9.5); assert v == {"a": [1, 0, 1], "b": [0, 1, 0]}, (how, around, v)


def test_the_song_deep_inside_and_the_last_one_wins():
    v, _ = volumes(project([slide(2, 8, [slide(1, 2, music=B)])], music=A, duration=12), 2.5, 4, 6)
    assert v == {"a": [1, 0, 1], "b": [0, 1, 0]}
    v, _ = volumes(project([slide(0, 9, music=B), slide(3, 2, music=C), slide(6, 2)], music=A), 1, 4, 7)
    assert v == {"a": [0, 0, 0], "b": [1, 0, 1], "c": [0, 1, 0]}       # a slide without a song takes nothing away


def test_flights_of_a_slide_look_at_its_own_song():
    lines = {"duration_s": 30, "sections": [], "lines": [{"id": "L1", "start_s": 0, "end_s": 1, "words": []}, {"id": "L2", "start_s": 12, "end_s": 30, "words": []}]}
    with open(os.path.join(TMP, "l.json"), "w") as f: json.dump(lines, f)
    spec = {"width": W, "height": H, "duration": 40, "_base": TMP, "layers": [slide(5, 30, [{"type": "flight", "src": "hawk"}], music={"song": "l.json"})]}
    assert [round(a) for a, _ in flight.on_screen(spec)][:1] == [6]


def test_bringing_a_song_into_a_project():
    lib = tempfile.mkdtemp(); one, two = os.path.join(lib, "One"), os.path.join(lib, "Two"); os.makedirs(one + "/music"); os.makedirs(two)
    with open(one + "/music/s.json", "w") as f: f.write('{"sections": []}')
    tools.save_yaml({"width": W, "height": H, "layers": [slide(0, 3, music={"audio": A["audio"], "song": "music/s.json", "offset": -4})]}, one + "/scene.yaml")
    known = music.library(lib); assert [b["audio"] for b in known] == [A["audio"]] and known[0]["song"] == one + "/music/s.json"
    m = music.bring(known[0], two)
    assert m == {"audio": A["audio"], "song": "music/a/song.json", "beats": "music/a/beats.json", "offset": 0}
    assert all(os.path.exists(os.path.join(two, m[k])) for k in ("song", "beats")) and music.bring(known[0], two) == m
    os.makedirs(lib + "/x"); other = os.path.join(lib, "x", "a.wav"); os.link(A["audio"], other)
    assert music.bring({"audio": other}, two)["beats"] == "music/a-2/beats.json"


def pcm(args):
    raw = subprocess.run(["ffmpeg", "-v", "error", *args, "-ac", "1", "-ar", "8000", "-f", "f32le", "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.float32)


def level(x, hz, a, b):
    s = x[int(a * 8000):int(b * 8000)]; k = np.arange(len(s)) / 8000
    return abs(np.mean(s * np.exp(-2j * np.pi * hz * k))) * 2


def test_the_real_sound():
    t = {"preset": "wipe", "duration": 1}
    sc = project([slide(0, 3, music=A), slide(3, 3, music=B, transition=t)])
    args, tmp = sound.source(sc, 1, 6); x = pcm(args); os.remove(tmp)
    assert abs(len(x) / 8000 - 5) < 0.01
    assert level(x, 440, 0.5, 1.5) > 0.4 and level(x, 880, 0.5, 1.5) < 0.01
    assert level(x, 880, 3.5, 4.5) > 0.4 and level(x, 440, 3.5, 4.5) < 0.01
    both = level(x, 440, 2.4, 2.6), level(x, 880, 2.4, 2.6); assert min(both) > 0.3, both


def test_one_song_is_the_file_itself():
    for off, want in ((0, ["-ss", "2.000"]), (3, ["-itsoffset", "1.000"])):
        sc = project([slide(0, 9, [slide(1, 2)])], music={**A, "offset": off})
        args, tmp = sound.source(sc, 2, 7); assert tmp is None and args == want + ["-t", "5.000", "-i", A["audio"]]
    assert sound.source(project([slide(0, 9)]), 0, 3) == (None, None)


def test_loud_songs_do_not_go_over_the_top():
    x = np.ones((48000, 2), np.float32) * 0.5; x[20000:22000] = 1.4
    y = sound._tame(x.copy()); assert np.abs(y).max() <= 1.0 and np.allclose(y[:13500], 0.5)


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
