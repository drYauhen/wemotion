"""Renamed and moved files of a project are found again (motion/links.py).
Run: .venv/bin/python tests/test_links.py"""
import json, os, shutil, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from PIL import Image
from motion import links
from motion.scene import load
from motion.tools import save_yaml

SHARED = os.environ["WESANG_LINKS"] = tempfile.mkdtemp()


def _project(root):
    d = os.path.join(root, "One"); os.makedirs(os.path.join(d, "assets")); os.makedirs(os.path.join(root, "media")); song = os.path.join(root, "media", "song.wav")
    for i, n in enumerate(("a", "b", "c")): Image.effect_noise((40, 30), 50 + i).save(os.path.join(d, "assets", n + ".png"))
    with open(song, "wb") as f: f.write(os.urandom(3_000_000))
    spec = {"width": 100, "height": 100, "fps": 24, "duration": 1, "music": {"audio": song},
            "layers": [{"type": "image", "src": "assets/a.png"}, {"type": "slide", "layers": [{"type": "image", "src": "assets/b.png"}, {"type": "image", "src": "assets/c.png"}]}]}
    path = os.path.join(d, "scene.yaml"); save_yaml(spec, path); links.saved(spec, path); return d, path, song


def test_rename_move_text_and_trash():
    links.drive_roots = lambda: []
    root = tempfile.mkdtemp(); d, path, song = _project(root); A = os.path.join(d, "assets")
    assert len(links.load(d)) == 4 and links.opened(load(path), path) == []
    os.rename(os.path.join(A, "a.png"), os.path.join(A, "new name.png"))
    # service text written into the file, under a new name
    raw = open(os.path.join(A, "b.png"), "rb").read(); os.remove(os.path.join(A, "b.png"))
    text = b"wesang\0" + b"x" * 50; import struct, zlib
    with open(os.path.join(A, "b2.png"), "wb") as f: f.write(raw[:33] + struct.pack(">I", len(text)) + b"tEXt" + text + struct.pack(">I", zlib.crc32(b"tEXt" + text)) + raw[33:])
    os.makedirs(os.path.join(root, "_Trash")); shutil.move(os.path.join(A, "c.png"), os.path.join(root, "_Trash"))
    os.makedirs(os.path.join(root, "music")); os.rename(song, os.path.join(root, "music", "Song [Release].wav"))
    s = load(path); lines = links.opened(s, path); again = load(path)
    for x in (s, again):
        assert x["layers"][0]["src"] == "assets/new name.png" and x["layers"][1]["layers"][0]["src"] == "assets/b2.png"
        assert x["music"]["audio"] == os.path.join(root, "music", "Song [Release].wav") and x["layers"][1]["layers"][1]["src"] == "assets/c.png"
    assert sum(l.startswith("Found") for l in lines) == 3 and any("Trash" in l for l in lines), lines
    shutil.move(os.path.join(root, "_Trash", "c.png"), A); assert links.opened(load(path), path) == [] and links.missing(load(path), d) == []


def test_another_file_is_not_taken():
    links.drive_roots = lambda: []
    root = tempfile.mkdtemp(); d, path, _ = _project(root); p = os.path.join(d, "assets", "a.png"); n = os.path.getsize(p); os.remove(p)
    with open(os.path.join(d, "assets", "other.png"), "wb") as f: f.write(os.urandom(n))
    before = open(path).read(); assert links.opened(load(path), path) == [] and open(path).read() == before
    os.remove(os.path.join(d, links.FILE)); assert "still missing: assets/a.png" in links.library(root)


def test_list_for_pinshell():
    links.drive_roots = lambda: []
    root = tempfile.mkdtemp(); d, path, song = _project(root); lists = [json.load(open(os.path.join(SHARED, f))) for f in os.listdir(SHARED)]
    mine = [x for x in lists if x["project"] == d]; assert len(mine) == 1 and mine[0]["name"] == "One" and [f["path"] for f in mine[0]["files"]] == [song]
    spec = load(path); del spec["music"]; links.saved(spec, path); assert [x["files"] for x in (json.load(open(os.path.join(SHARED, f))) for f in os.listdir(SHARED)) if x["project"] == d] == [[]]   # replaced, not grown


def test_a_note_in_a_clip():
    """A clip that was renamed and got a note is still the same clip; the same note in another clip does not make it that one."""
    import subprocess
    from motion import notes
    links.drive_roots = lambda: []
    root = tempfile.mkdtemp(); d, path, _ = _project(root); A = os.path.join(d, "assets")
    clip = lambda to, look: subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", f"{look}=s=160x90:d=1", "-c:v", "libx264", os.path.join(A, to)], check=True)
    clip("one.mp4", "testsrc"); clip("two.mp4", "testsrc2")
    spec = {"width": 100, "height": 100, "fps": 24, "duration": 1, "layers": [{"type": "video", "src": "assets/one.mp4"}]}; save_yaml(spec, path); links.saved(spec, path)
    note = json.dumps({"wesang": 1, "note": "0–4 с: морфинг"}, ensure_ascii=False)
    for old, new in (("one", "renamed"), ("two", "other")):
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", os.path.join(A, old + ".mp4"), "-c", "copy", "-metadata", "comment=" + note, os.path.join(A, new + ".mp4")], check=True); os.remove(os.path.join(A, old + ".mp4"))
    s = load(path); assert links.opened(s, path) == ["Found by content: one.mp4 -> assets/renamed.mp4"] and s["layers"][0]["src"] == "assets/renamed.mp4"
    assert notes.read(os.path.join(A, "renamed.mp4")) == "note: 0–4 с: морфинг" and notes.read(os.path.join(A, "a.png")) == ""


if __name__ == "__main__":
    for f in (test_a_note_in_a_clip, test_rename_move_text_and_trash, test_another_file_is_not_taken, test_list_for_pinshell): f(); print("ok", f.__name__)
