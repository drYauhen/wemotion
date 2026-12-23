"""Stars and notes of finished projects as an agent reads them (motion/reviews.py).
Run: .venv/bin/python tests/test_reviews.py"""
import json, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from motion import reviews


def test_list_and_one():
    root = tempfile.mkdtemp()
    for name, d in {"Low": {"stars": 2}, "Best": {"stars": 5, "summary": "She walks", "notes": [{"kind": "first", "text": "three panels", "slide": ["Trio"], "from": 1.5, "to": 3}, {"kind": "bad", "text": ""}]}, "Plain": None, "Broken": "{", "Notes only": {"notes": [{"kind": "bad", "text": "dull"}]}}.items():
        os.mkdir(os.path.join(root, name))
        if d is not None:
            with open(os.path.join(root, name, "review.json"), "w") as f: f.write(d if isinstance(d, str) else json.dumps(d))
    assert reviews.listing(root).split("\n") == ["5/5  Best: She walks  (first time 1)", "2/5  Low", "-    Notes only  (did not work 1)"]
    assert reviews.one("Best", root).split("\n") == ["Best: 5/5", "She walks", "- first time [Trio, 1.5-3 s]: three panels"]
    assert "no stars" in reviews.one("Plain", root) and "No project" in reviews.listing(os.path.join(root, "nowhere"))


if __name__ == "__main__": test_list_and_one(); print("ok")
