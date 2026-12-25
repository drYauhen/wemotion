"""Checks for poses held on the music (motion/poses.py). Run: .venv/bin/python tests/test_poses.py"""
import json, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_CACHE"] = os.path.join(TMP, "cache")
import numpy as np
from motion import poses
from motion.scene import Scene

BEAT = 0.5   # 120 a minute


def song():
    """24 s: hits on every beat, a whisper from 10 to 16, one strong hit between two beats at 5.27."""
    p = os.path.join(TMP, "song.wav"); sr = 22050
    if not os.path.exists(p):
        r = np.random.default_rng(1); x = r.normal(0, 0.002, 24 * sr)
        def hit(t, a):
            i = int(t * sr); n = int(0.12 * sr); x[i:i + n] += a * r.normal(0, 1, n) * np.exp(-np.arange(n) / (0.03 * sr))
        for k in range(48):
            if not 10 <= k * BEAT < 16: hit(k * BEAT, 0.3 if k % 4 else 0.4)
        hit(5.27, 0.6)
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "s16le", "-ar", str(sr), "-ac", "1", "-i", "-", p],
                       input=(np.clip(x, -1, 1) * 32000).astype(np.int16).tobytes(), check=True)
        json.dump({"bpm": 120, "period": BEAT, "beat_s": [k * BEAT for k in range(48)], "downbeat_s": [k * 2.0 for k in range(12)]},
                  open(os.path.join(TMP, "beats.json"), "w"))
    return p


def clip():
    """2 s, 10 fps, frame i is gray 10 + 10 * i."""
    p = os.path.join(TMP, "clip.mp4")
    if not os.path.exists(p):
        raw = b"".join(bytes([10 + 10 * i]) * (160 * 120 * 3) for i in range(20))
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "160x120", "-r", "10", "-i", "-",
                        "-c:v", "libx264", "-crf", "8", "-pix_fmt", "yuv420p", p], input=raw, check=True)
    return p


FRAMES = [0.12, 0.52, 1.02, 1.52]   # frames 1, 5, 10, 15


def project(start=0.0, music=True, layer=None, **beats):
    """A slide with the clip at `start` of the timeline."""
    v = {"type": "video", "src": clip(), "width": 160, "pose_beats": {"frames": FRAMES, **beats}, **(layer or {})}
    m = {"music": {"audio": song(), "beats": "beats.json"}} if music else {}
    sc = Scene({"width": 160, "height": 120, "fps": 30, **m, "layers": [{"type": "slide", "start": start, "duration": 6, "layers": [v]}]}, TMP)
    assert not sc.warnings, sc.warnings
    return sc


def seen(sc, t):
    p = sc.render(t).getpixel((80, 60)); return None if p[3] == 0 else round((p[0] - 10) / 10)


def changes(sc, a, b, step=0.02):
    ts = np.arange(a, b, step); g = [seen(sc, t) for t in ts]
    return [round(float(ts[i]), 2) for i in range(1, len(ts)) if g[i] != g[i - 1]]


def near(got, want): return len(got) == len(want) and all(abs(a - b) < 0.03 for a, b in zip(got, want))


def test_the_place_gives_the_beats_and_the_poses_stay():
    a = project(0); assert [seen(a, t) for t in (0.1, 0.6, 1.1, 1.6, 2.1)] == [1, 5, 10, 15, 1]
    b = project(4.2); c = changes(b, 4.2, 6.7)
    assert near(c, [4.5, 5.0, 5.5, 6.0, 6.5]) and [seen(b, t) for t in (4.3, 4.6, 5.1, 5.6)] == [1, 5, 10, 15]


def test_rhythms():
    assert near(changes(project(4.1, every="half"), 4.1, 5.1), [4.25, 4.5, 4.75, 5.0])
    assert near(changes(project(4.1, every="bar"), 4.1, 9), [6.0, 8.0]) and near(changes(project(4.1, every="two"), 4.1, 6.5), [5.0, 6.0])


def test_quiet_parts():
    q = poses.listen(song())["quiet"]; assert len(q) == 1 and abs(q[0][0] - 10) < 1 and abs(q[0][1] - 16) < 1, q
    assert near(changes(project(10.9), 10.9, 15), [12.0, 14.0])
    assert changes(project(10.9, quiet="hold"), 10.9, 14.9) == [] and changes(project(12, quiet="hold"), 15, 17.8) != []
    assert near(changes(project(10.9, quiet="keep"), 10.9, 12.2), [11.0, 11.5, 12.0])


def test_hits_of_the_real_sound():
    assert near(changes(project(4.7, hits=0.03), 4.7, 5.9), [5.0, 5.25, 5.5])
    assert near(changes(project(4.7), 4.7, 5.9), [5.0, 5.5])


def test_no_song_goes_evenly():
    assert near(changes(project(0, music=False), 0, 0.9), [0.2, 0.4, 0.6, 0.8])
    assert near(changes(project(0, music=False, layer={"poses": 2}), 0, 1.2), [0.5, 1.0])
    assert near(changes(project(23.5), 23.5, 25), [24.2, 24.4, 24.6, 24.8])   # after the end of the song


def test_the_numbers_never_skip():
    for every in poses.EVERY:
        for quiet in poses.QUIET:
            tm = project(0, every=every, quiet=quiet, hits=0.5).layers[0].units[0].sprite.scene.layers[0].beat_poses
            n = [tm.cues.at(t, 5.0) for t in np.arange(-2, 27, 0.01)]
            assert all(0 <= b[0] - a[0] <= 1 and (a[0] == b[0]) == (abs(a[1] - b[1]) < 1e-6) for a, b in zip(n, n[1:])), (every, quiet)


def test_ends_and_the_clips_own_tempo():
    assert [seen(project(0, layer={"end": e}), 2.1) for e in ("loop", "bounce", "hold", "hide")] == [1, 10, 15, None]
    s = Scene({"width": 160, "height": 120, "fps": 30, "duration": 6, "music": {"audio": song(), "beats": "beats.json"},
               "layers": [{"type": "video", "src": clip(), "width": 160, "pose_beats": {"every": "beat"}}]}, TMP)
    assert [seen(s, t) for t in (0.3, 0.8, 1.3, 1.8)] == [0, 5, 10, 15]


def test_a_song_without_a_beats_file():
    s = Scene({"width": 160, "height": 120, "fps": 30, "duration": 6, "music": {"audio": song()},
               "layers": [{"type": "video", "src": clip(), "width": 160, "start": 4.2, "pose_beats": {"frames": FRAMES}}]}, TMP)
    c = changes(s, 4.2, 5.9); assert len(c) == 3 and all(abs((v + 0.25) % 0.5 - 0.25) < 0.06 for v in c), c


def test_the_way_in_does_not_wait_for_beats():
    s = Scene({"width": 160, "height": 120, "fps": 30, "duration": 6, "music": {"audio": song(), "beats": "beats.json"}, "layers": [
        {"type": "video", "src": clip(), "width": 160, "pose_beats": {"every": "bar"}, "in": {"preset": "fade", "duration": 1, "easing": "linear"}}]}, TMP)
    assert 60 < s.render(0.3).getpixel((80, 60))[3] < 100 < s.render(0.7).getpixel((80, 60))[3] < 200


def test_chosen_poses_in_an_even_rhythm():
    a = project(0, every="even", layer={"poses": 4}); assert near(changes(a, 0, 1.1), [0.25, 0.5, 0.75, 1.0]) and [seen(a, t) for t in (0.1, 0.3, 0.6, 0.8, 1.1)] == [1, 5, 10, 15, 1]
    b = project(4.2, every="even", layer={"poses": 0.5}); assert near(changes(b, 4.2, 9), [6.2, 8.2])      # the song does not matter, one every two seconds
    c = project(0, every="even", layer={"poses": 0.5, "in": {"preset": "fade", "duration": 0.4}}); al = [c.render(t).getpixel((80, 60))[3] for t in (0, 0.2, 0.5)]; assert al[0] == 0 < al[1] < 255 == al[2], al      # the way in does not wait for a pose


def test_slower_than_one_a_second():
    v = {"type": "video", "src": clip(), "width": 160, "poses": 0.5, "speed": 0.25}; sc = Scene({"width": 160, "height": 120, "fps": 30, "duration": 6, "layers": [v]}, TMP)
    assert near(changes(sc, 0, 5.9, 0.05), [2.0, 4.0]) and [seen(sc, t) for t in (1, 3, 5)] == [0, 5, 10] and "pose" in sc.layers[0].has()


def test_poses_of_a_cut_out_clip_are_found():
    from motion.video import VideoSource
    s = VideoSource(clip(), {"width": 160, "outline": {"mask": "points", "points": [[0.1, 0.1], [0.9, 0.1], [0.5, 0.9]]}}); assert len(poses.propose(s, 3)) == 3
    s = VideoSource(clip(), {"width": 160, "outline": {"mask": "auto"}}); s.mask = lambda i: __import__("PIL.Image").Image.new("L", (160, 120), 255); assert len(poses.propose(s, 3)) == 3


def test_proposed_poses():
    from motion import tools
    r = tools._poses({"layer": {"type": "video", "src": clip(), "width": 160}, "count": 4, "dir": os.path.join(TMP, "th")})
    assert len(r["times"]) == len(r["paths"]) == 4 and r["times"] == sorted(r["times"]) and all(map(os.path.exists, r["paths"]))
    assert [int(t / 0.5) for t in r["times"]] == [0, 1, 2, 3]   # one in every quarter of the clip


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn(); print("ok", name)
