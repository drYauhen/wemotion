"""Workspaces of the library as an agent reads and fills them (motion/workspaces.py).
Run: .venv/bin/python tests/test_workspaces.py"""
import json, os, sys, tempfile, unicodedata
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from motion import reviews, workspaces as w


def library(*names):
    root = tempfile.mkdtemp()
    for n in names:
        os.mkdir(os.path.join(root, n)); open(os.path.join(root, n, "scene.yaml"), "w").close()
        with open(os.path.join(root, n, "review.json"), "w") as f: json.dump({"stars": 3}, f)
    os.mkdir(os.path.join(root, "Looks"))
    return root


def test_put_list_leave_out():
    root = library("Song", "Demo", unicodedata.normalize("NFD", "Мой"))
    assert w.listing(root).split("\n")[:2] == ["Demo", "Song"]
    w.put(root, "Demo", "Tests"); w.put(root, "Мой", "tests")
    assert [x["name"] for x in w.load(root)] == ["Tests"]
    assert w.listing(root).split("\n")[:3] == ["Song", "Tests/", "  Demo"] and len(w.listing(root).split("\n")) == 4
    assert w.listing(root, ["tests"]) == "Song" and reviews.listing(root, ["Tests"]) == "3/5  Song"
    w.put(root, "Demo", "Other"); assert "  Demo" in w.listing(root, ["Tests"])
    w.put(root, "Demo", ""); assert w.load(root)[1] == {"name": "Other", "projects": []}


def test_broken_file_is_left_alone():
    root = library("Song"); p = os.path.join(root, "workspaces.json")
    with open(p, "w") as f: f.write("{oops")
    for f in (lambda: w.put(root, "Song", "Tests"), lambda: w.put(library("A"), "B", "Tests")):
        try: f(); assert False
        except ValueError: pass
    with open(p) as f: assert f.read() == "{oops"


if __name__ == "__main__": test_put_list_leave_out(); test_broken_file_is_left_alone(); print("ok")
