"""A render that the app has started ends with the app: nothing of it stays behind."""
import json, os, signal, subprocess, sys, tempfile, time, wave

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# stands for the app: starts a render, says its pid when it draws, and waits to be closed
APP = """import subprocess, sys, time
p = subprocess.Popen([sys.executable, "-m", "motion", *sys.argv[1:]], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
for l in p.stdout:
    if l.startswith("PROGRESS"): print(p.pid, flush=True); break
time.sleep(60)"""


def _table():
    return [l.split(None, 2) for l in subprocess.run(["ps", "-Ao", "pid=,ppid=,stat="], capture_output=True, text=True).stdout.splitlines()]


def _family(pid):
    out, t = {pid}, _table()
    while more := {int(a) for a, b, _ in t if int(b) in out} - out: out |= more
    return out


def test_a_render_ends_with_the_app():
    with tempfile.TemporaryDirectory() as d:
        f = os.path.join(d, "clip.json")
        with open(f, "w") as o: json.dump({"width": 1920, "height": 1080, "fps": 30, "duration": 600, "layers": [{"type": "shape", "size": [300, 300], "color": "#E2725B"}]}, o)
        for how in (signal.SIGTERM, signal.SIGKILL) * 4:      # closed, crashed; more than once, it did not hang every time
            app = subprocess.Popen([sys.executable, "-c", APP, f, "-o", d, "-f", "preview", "--progress"], cwd=ROOT, stdout=subprocess.PIPE, text=True)
            pid = int(app.stdout.readline()); family = _family(pid); left = family
            try:
                assert len(family) > 2, "the render has its helpers"
                app.send_signal(how); app.wait(); end = time.time() + 15
                while left and time.time() < end: time.sleep(.3); left = {int(a) for a, _, s in _table() if int(a) in family and not s.startswith("Z")}
                assert not left, f"still there: {left}"
                assert os.listdir(d) == ["clip.json"], os.listdir(d)      # no half a video
            finally:
                app.stdout.close()
                for x in left:
                    try: os.kill(x, signal.SIGKILL)
                    except OSError: pass


def test_a_stopped_render_leaves_no_sound():
    """The app stops a render with SIGTERM: nothing in Python has time to clean up."""
    with tempfile.TemporaryDirectory() as d:
        f, tmp, tone = (os.path.join(d, x) for x in ("clip.json", "tmp", "tone.wav")); os.mkdir(tmp)
        with wave.open(tone, "wb") as w: w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000); w.writeframes(b"\0\x10" * 96000 * 4)
        with open(f, "w") as o: json.dump({"width": 640, "height": 360, "fps": 30, "duration": 600, "layers": [{"type": "shape", "size": [300, 300], "color": "#E2725B"}, {"type": "sound", "src": tone}]}, o)
        p = subprocess.Popen([sys.executable, "-m", "motion", f, "-o", d, "-f", "preview", "--progress"], cwd=ROOT, env={**os.environ, "TMPDIR": tmp}, stdout=subprocess.PIPE, text=True)
        try:
            assert p.stdout.readline().startswith("PROGRESS")
            assert any("/dev/fd/" in l for l in subprocess.run(["ps", "-Ao", "command="], capture_output=True, text=True).stdout.splitlines()), "it has a sound of its own"
        finally: p.terminate(); p.wait(); p.stdout.close()
        time.sleep(1); left = [x for x in os.listdir(tmp) if x.startswith("wemotion-sound")]; assert not left, left


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
