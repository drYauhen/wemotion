"""Sounds, and clips that are heard, beside a song: python tests/test_sounds.py"""
import os, subprocess, sys, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import numpy as np
from motion import check, sound
from motion.export import export, new_sound
from motion.scene import Scene
from test_songs import A, H, RED, TMP, W, level, pcm, project, slide, tone


def clip(name, hz, seconds=2):
    """A clip whose picture is gray, with a tone; without `hz` it has no sound."""
    p = os.path.join(TMP, name + ".mp4")
    if not os.path.exists(p):
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"color=gray:s=64x64:r=30:d={seconds}", *(["-i", tone(name, hz, seconds)] if hz else []), "-shortest", "-pix_fmt", "yuv420p", p], check=True)
    return p


def noise(hz=880, seconds=2, **k): return {"type": "sound", "src": tone(f"n{hz}-{seconds}", hz, seconds), **k}
def video(hz=1320, **k): return {"type": "video", "src": clip(f"v{hz}", hz), "width": 64, **k}


def sounds(sc, t0=0.0, t1=8.0):
    args, tmp = sound.source(sc, t0, t1)
    if not args: return np.zeros(int((t1 - t0) * 8000))
    x = pcm(args)
    if tmp: os.remove(tmp)
    return x


def heard(x, hz, *times): return [round(level(x, hz, t - 0.1, t + 0.1), 1) for t in times]


def test_a_sound_is_added_to_the_song():
    alone = heard(sounds(project([RED], music=A, duration=8)), 440, 1, 4)
    x = sounds(project([RED, noise(start=3, volume=0.5)], music=A, duration=8))
    assert heard(x, 440, 1, 4) == alone and heard(x, 880, 1, 4, 6) == [0, 0.2, 0]      # over with its file


def test_a_clip_that_stops_and_goes_on():
    stop = {"points": [[1, 1, 1, 3]]}
    x = sounds(project([RED, video(start=1, duration=7, end="hold", sound=True, speed=stop)], duration=8)); assert heard(x, 1320, 1.5, 2.5, 4.5, 5.5, 6.5) == [0.5, 0, 0, 0.5, 0]
    x = sounds(project([RED, video(start=0, duration=8, sound=True, speed=stop)], duration=8)); assert heard(x, 1320, 0.5, 2.5, 4.5, 5.5, 7) == [0.5, 0, 0.5, 0.5, 0]      # it begins again and stops again
    x = sounds(project([RED, video(duration=8, sound=True, speed={"points": [[0, 1], [1, 2]]})], duration=8)); assert not x.any()


def test_from_to_speed_loop():
    x = sounds(project([RED, noise(start=1, end="loop", **{"from": 0.5, "to": 1.0})], duration=8))
    assert heard(x, 880, 0.5, 1.25, 3.3, 7.8) == [0, 0.5, 0.5, 0.5]
    x = sounds(project([RED, noise(start=1, duration=6, speed=2)], duration=8)); assert heard(x, 880, 1.5, 2.5) == [0.5, 0]      # the pitch stays
    x = sounds(project([RED, noise(start=1, duration=6, speed=0.4)], duration=8)); assert heard(x, 880, 1.5, 5.5, 6.5) == [0.5, 0.5, 0]


def test_no_clicks_where_it_begins_again():
    x = sounds(project([RED, noise(hz=400, end="loop", **{"to": 0.5})], duration=8)); k = np.abs(x[400:-400])
    assert k.max() < 0.55 and min(np.abs(x[i:i + 80]).max() for i in range(400, len(x) - 480, 40)) > 0.4


def test_fades():
    x = sounds(project([RED, noise(seconds=6, start=1, duration=4, fade_in=2, fade_out=2)], duration=8))
    a = [level(x, 880, t - 0.05, t + 0.05) for t in (1.5, 2, 3, 4, 4.5)]; assert np.allclose(a, [0.12, 0.24, 0.49, 0.24, 0.12], atol=0.03), a
    x = sounds(project([RED, noise(seconds=2, start=1, fade_out=1)], duration=8)); assert 0.15 < level(x, 880, 2.45, 2.55) < 0.35      # it goes with the end of the file


def loud(sc, hz, *times): x = sounds(sc); return [round(level(x, hz, t - 0.05, t + 0.05), 2) for t in times]
def near(a, b): assert np.allclose(a, b, atol=0.03), a


def test_the_song_fades_and_stays_the_song():
    m = {**A, "offset": -10, "fade_in": 2, "fade_out": 2}; sc = project([RED], music=m, duration=8)
    full = loud(project([RED], music={**A, "offset": -10}, duration=8), 440, 4)[0]
    near(loud(sc, 440, 0.5, 1, 4, 7, 7.5), [full * k for k in (0.25, 0.5, 1, 0.5, 0.25)])
    assert sc.clock.beat(3) == project([RED], music={**A, "offset": -10}, duration=8).clock.beat(3) and len(sc.spec["_song"]["sections"]) == 2
    args, tmp = sound.source(sc, 6, 8); x = pcm(args); os.remove(tmp); near([level(x, 440, 0.95, 1.05)], [full / 2])      # a part is as loud as it is in the whole
    near(loud(project([RED], music={**m, "offset": -24}, duration=8), 440, 5, 5.5, 7), [full / 2, full / 4, 0])           # the file is over at 6
    near(loud(project([RED], music={**m, "offset": 2}, duration=8), 440, 1, 3), [0, full / 2])                             # it begins at 2


def test_the_song_of_a_slide_fades_with_its_slide():
    m = {**A, "fade_in": 1, "fade_out": 2}; full = loud(project([RED], music=A, duration=8), 440, 4)[0]
    for more in ({}, {"from": 3}): near(loud(project([slide(1, 5, music=m, **more)], duration=8), 440, 0.5, 1.5, 3, 5, 6.5), [0, full / 2, full, full / 2, 0])
    near(loud(project([slide(4, 9, music=m)], duration=8), 440, 5.5, 7), [full, full / 2])                                # it goes on after the end of the video
    page = {"route": [{"active": "One", "at": 1, "stay": 2}, {"active": "Two", "stay": 2}, {"active": "One", "stay": 3}]}
    near(loud(project([slide(0, 8, music=m, name="One"), slide(0, 8, name="Two")], living_frame=page, duration=8), 440, 1.5, 2.8, 4, 5.3, 7), [full / 2, full, 0, full, full / 2])      # it stops and goes on


def test_the_editor_plays_more_than_the_piece():
    m = {**A, "fade_out": 2, "_lies": [2, 6]}; full = loud(project([RED], music=A, duration=8), 440, 4)[0]
    near(loud(project([RED], music=m, duration=8), 440, 1, 3, 5, 7), [full, full, full / 2, full])


def test_fades_after_a_trim_and_at_the_end_of_the_zone():
    near(loud(project([RED, noise(seconds=20, start=5, fade_out=2)], duration=8), 880, 5.5, 7), [0.5, 0.25])
    near(loud(project([slide(0, 8, [RED, noise(seconds=20, duration=20, fade_out=2)], active_until=8)], duration=8), 880, 4, 7), [0.5, 0.25])
    near(loud(project([slide(0, 4, [RED, noise(seconds=20, duration=20, fade_out=2)])], duration=8), 880, 3), [0.5])      # only its place is shorter: cut in two, it goes on in the next one
    near(loud(project([RED, noise(seconds=20, start=1, duration=4, backwards=True, fade_in=2, fade_out=2)], duration=8), 880, 2, 3, 4), [0.25, 0.5, 0.25])
    near(loud(project([video(sound=True, backwards=True, duration=6, fade_in=1, fade_out=2)], duration=8), 1320, 0.5, 3.5, 5), [0.25, 0.5, 0.25])


def test_a_clip_is_silent_until_it_is_told():
    assert heard(sounds(project([video()], duration=6)), 1320, 1) == [0]
    assert heard(sounds(project([video(sound=True)], duration=6)), 1320, 1, 5) == [0.5, 0.5]              # it begins again, as it is seen
    assert heard(sounds(project([video(sound=True, end="hold")], duration=6)), 1320, 1, 5) == [0.5, 0]
    assert heard(sounds(project([video(sound=True, start=1, duration=1)], duration=6)), 1320, 0.5, 1.5, 2.5) == [0, 0.5, 0]
    assert heard(sounds(project([{**video(sound=True), "src": clip("mute", None)}], duration=6)), 1320, 1) == [0]      # there is none in it


def test_muted():
    for k in ({"sound": False}, {"off": True}, {"volume": 0}): assert heard(sounds(project([RED, noise(**k)], duration=4)), 880, 1) == [0], k
    deep = lambda **k: slide(0, 4, [slide(0, 4, [RED, noise(), video(sound=True)], music=A)], **k)
    assert heard(sounds(project([deep()], duration=4)), 440, 1)[0] > 0.2
    x = sounds(project([deep(sound=False)], duration=4)); assert [heard(x, hz, 1) for hz in (440, 880, 1320)] == [[0]] * 3
    for sc in (project([deep()], duration=4, clip_sound=False), project([deep(clip_sound=False)], duration=4)):
        x = sounds(sc); assert heard(x, 1320, 1) == [0] and heard(x, 880, 1)[0] > 0.2


def test_volume_of_the_song():
    x = sounds(project([RED], music={**A, "volume": 0.5}, duration=4)); assert heard(x, 440, 1) == [0.2]


def test_the_sound_of_a_slide_goes_with_it():
    x = sounds(project([RED, slide(3, 2, [RED, noise(seconds=6)], **{"from": 1})], duration=8)); assert heard(x, 880, 2, 4, 5.5) == [0, 0.5, 0]
    page = {"route": [{"active": "One", "at": 2, "stay": 2}, {"active": "Two", "stay": 2}]}
    one, two = slide(0, 8, [RED, noise(seconds=6)], name="One"), slide(0, 8, [RED, noise(hz=1760, seconds=6)], name="Two")
    x = sounds(project([one, two], living_frame=page, duration=8))
    assert heard(x, 880, 1, 3, 5) == [0, 0.5, 0] and heard(x, 1760, 1, 3, 5, 7) == [0, 0, 0.5, 0.5]       # what stands still is silent


def test_transitions_cross_over():
    t = {"preset": "fade", "duration": 1}; two = [video(sound=True, start=0, duration=3), video(hz=2200, sound=True, start=3, duration=3, transition=t)]
    for layers in (two, [slide(0, 3, two[:1]), slide(3, 3, [{**two[0], "src": two[1]["src"]}], transition=t)]):
        x = sounds(project(layers, duration=8)); a, b = level(x, 1320, 3.4, 3.6), level(x, 2200, 3.4, 3.6)
        assert heard(x, 1320, 2.5, 4.5) == [0.5, 0] and heard(x, 2200, 2.5, 4.5) == [0, 0.5] and abs(a - 0.35) < 0.06 and abs(b - 0.35) < 0.06, (a, b)


def test_a_held_picture_is_silent():
    t = {"preset": "fade", "duration": 1, "before": "hold"}; two = [video(sound=True, start=0, duration=3), video(hz=2200, sound=True, start=3, duration=3, transition=t)]
    for layers in (two, [slide(0, 3, two[:1]), slide(3, 3, [{**two[0], "src": two[1]["src"]}], transition=t)]):
        x = sounds(project(layers, duration=8)); assert heard(x, 1320, 2.5, 3.4) == [0.5, 0] and heard(x, 2200, 2.5, 3.4) == [0, 0.5]


def test_a_muted_track():
    ls = [{"type": "sound", "src": tone("n880-2", 880, 2), "track": -1}, {"type": "sound", "src": tone("n880-2", 880, 2), "track": -2, "volume": 0.5}]
    def loud(**more): sc = Scene({"width": 64, "height": 36, "fps": 10, "duration": 1, "layers": ls, **more}, "."); return [round(float(x[3].max()), 2) for x in sound.heard(sc, np.array([0.5]))[2]]
    assert loud() == [1.0, 0.5]; assert loud(tracks=[{"n": -1, "sound": False}, {"n": -2, "kept": True}]) == [0.5]
    inner = {"layers": [{"type": "slide", "start": 0, "duration": 1, "layers": ls, "tracks": [{"n": -2, "sound": False}]}]}
    sc = Scene({"width": 64, "height": 36, "fps": 10, "duration": 1, **inner}, "."); assert len(sound.heard(sc, np.array([0.5]))[2]) == 1


def test_only_the_sound_of_a_preview_is_new():
    out = tempfile.mkdtemp(); one = project([RED], duration=2); two = project([RED, noise()], duration=2)
    old = export(one, out, "a", ["preview"])[0]; new = new_sound(two, old, os.path.join(out, "b.mp4"))
    assert heard(pcm(["-i", new]), 880, 1)[0] > 0.4
    streams = lambda p: subprocess.run(["ffprobe", "-v", "error", "-count_packets", "-show_entries", "stream=codec_type,nb_read_packets", "-of", "csv=p=0", p], capture_output=True, text=True).stdout.split()
    assert streams(new)[0] == streams(old)[0] and len(streams(old)) == 1 and len(streams(new)) == 2
    assert len(streams(new_sound(one, new, os.path.join(out, "c.mp4")))) == 1


def test_the_whole_as_a_file():
    """What the editor plays in Animate mode is what the preview video has, from second 0 on."""
    p = os.path.join(tempfile.mkdtemp(), "all.wav"); file = lambda sc: pcm(["-i", p]) if sound.wav(sc, p) else None
    for sc in (project([RED], music=A, duration=8), project([RED, noise(start=3, volume=0.5), video(start=5, sound=True, backwards=True)], music={**A, "offset": 1, "fade_out": 2} if isinstance(A, dict) else A, duration=8)):
        x, y = file(sc), sounds(sc); n = min(len(x), len(y)); assert abs(len(x) - 8 * 8000) < 80 and np.abs(x[:n] - y[:n]).max() < 0.02
    assert file(project([RED], duration=3)) is None and file(project([RED, noise(sound=False)], duration=3)) is None


def test_everywhere_a_layer_can_lie():
    """It has no picture: nothing that places or moves the others may stumble over it."""
    for k in ({}, {"panels": {}}, {"carousel": {"time": 1}}, {"relay": {}}):
        sc = project([slide(0, 2), noise(), slide(2, 2)], **k); sc.render(1.0, scale=0.2); sc.layout(); assert heard(sounds(sc, 0, 4), 880, 1) == [0.5], k
    sc = project([slide(0, 4, [RED, noise()], collage={"in": {"preset": "one_by_one"}})]); sc.render(1.0, scale=0.2); assert heard(sounds(sc, 0, 4), 880, 1) == [0.5]
    assert project([RED, noise(src="no.wav")], duration=2).warnings
    said = check.check({"width": W, "height": H, "layers": [RED, noise(start=1), noise(**{"in": {"preset": "fade"}}), video(sound=True, volume=2)], "clip_sound": False, "duration": 3}, TMP)
    assert [x["level"] for x in said] == ["note"] or len(said) == 1, said


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
