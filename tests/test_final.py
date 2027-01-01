"""The finished video: one mp4 with the sound, of a size that is known before, and never half a file."""
import json, os, signal, subprocess, sys, tempfile, time, wave

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
from motion.export import QUALITIES, mbps      # noqa: E402


def _project(d, **more):
    tone, f = os.path.join(d, "tone.wav"), os.path.join(d, "clip.json")
    with wave.open(tone, "wb") as w: w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000); w.writeframes(b"\0\x10\0\x20" * 48000 * 4)
    spec = {"width": 640, "height": 360, "fps": 24, "duration": 3, "layers": [{"type": "shape", "size": [300, 300], "color": "#E2725B", "move": {"x": [[0, -200], [3, 200]]}}, {"type": "sound", "src": tone}], **more}
    with open(f, "w") as o: json.dump(spec, o)
    return f


def _render(f, d, *more): return subprocess.run([sys.executable, "-m", "motion", f, "-o", d, *more], cwd=ROOT, capture_output=True, text=True)


def _streams(p):
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name,width,height", "-of", "json", p], capture_output=True, text=True)
    return json.loads(r.stdout)["streams"]


def test_how_many_megabits():
    assert mbps("normal", 1920, 1080, 24) == mbps("normal", 1080, 1920) == QUALITIES["normal"]
    assert mbps("normal", 3840, 2160) == 24 and mbps("normal", 1920, 1080, 60) == 9 and mbps("small", 64, 64) == .5


def test_an_mp4_with_sound_is_the_usual_one():
    with tempfile.TemporaryDirectory() as d:
        r = _render(_project(d), d); assert r.returncode == 0, r.stderr
        assert sorted(os.listdir(d)) == ["clip.json", "clip.mp4", "tone.wav"]
        assert [x["codec_name"] for x in _streams(os.path.join(d, "clip.mp4"))] == ["h264", "aac"]


def test_several_at_once_and_smaller():
    with tempfile.TemporaryDirectory() as d:
        r = _render(_project(d), d, "-f", "mp4,preview,mov", "--scale", "0.5"); assert r.returncode == 0, r.stderr
        assert {"clip.mp4", "clip_preview.mp4", "clip.mov"} < set(os.listdir(d))
        assert [(x.get("width"), x["codec_name"]) for x in _streams(os.path.join(d, "clip.mov"))] == [(320, "prores")]


def test_the_number_decides_the_size():
    """Noise takes all it is given, so the file is as large as was said before."""
    with tempfile.TemporaryDirectory() as d:
        pic = os.path.join(d, "noise.png")
        from PIL import Image
        Image.frombytes("RGB", (700, 500), os.urandom(700 * 500 * 3)).save(pic)
        f = _project(d, duration=8, layers=[{"type": "image", "src": pic, "move": {"x": [[0, -60], [8, 60]]}}])
        r = _render(f, d, "--mbps", "4"); assert r.returncode == 0, r.stderr
        size = os.path.getsize(os.path.join(d, "clip.mp4")) * 8 / 8 / 1e6; assert 3 < size < 5, size


def test_a_stopped_render_keeps_the_file_of_before():
    with tempfile.TemporaryDirectory() as d:
        f = _project(d, duration=600); old = os.path.join(d, "clip.mp4")
        with open(old, "w") as o: o.write("the one of before")
        p = subprocess.Popen([sys.executable, "-m", "motion", f, "-o", d, "--progress"], cwd=ROOT, stdout=subprocess.PIPE, text=True)
        for line in p.stdout:
            if "clip.part.mp4" in os.listdir(d): break
        else: raise AssertionError("it never began its file")
        p.send_signal(signal.SIGTERM); assert p.wait(15) != 0; p.stdout.close(); time.sleep(.3)
        assert sorted(os.listdir(d)) == ["clip.json", "clip.mp4", "tone.wav"]
        with open(old) as o: assert o.read() == "the one of before"


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
