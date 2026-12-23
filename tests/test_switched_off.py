"""What the app switched off is kept in the file and not drawn. Run: .venv/bin/python tests/test_switched_off.py"""
import copy, os, sys, tempfile, unittest
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion.scene import Scene, load
from motion.tools import save_yaml

BASE = {"width": 200, "height": 120, "fps": 10, "duration": 2, "layers": [
    {"type": "shape", "shape": "rect", "size": [80, 40], "color": "#FF0000", "position": [100, 60]},
    {"type": "slide", "name": "A", "duration": 2, "layers": [{"type": "shape", "shape": "rect", "size": [20, 20], "color": "#00FF00", "position": [20, 20]}]}]}


class SwitchedOff(unittest.TestCase):
    def setUp(self):
        self.off = copy.deepcopy(BASE); a, b = self.off["layers"]
        a["switched_off"] = {"edge": {"kind": "torn"}, "ground_shadow": {}, "in": {"preset": "fade", "duration": 2}, "effects": [{"effect": "glitch"}]}
        b["inside_off"] = {"relay": {}, "music": {"audio": "nowhere.wav"}, "inside_effects": [{"effect": "flash"}]}
        b["layers"][0]["switched_off"] = {"edge": {"kind": "line"}}
        self.off["inside_off"] = {"carousel": {}}

    def test_not_drawn(self):
        for t in (0.0, 0.5, 1.5):
            self.assertTrue(np.array_equal(np.asarray(Scene(copy.deepcopy(BASE)).render(t)), np.asarray(Scene(copy.deepcopy(self.off)).render(t))))

    def test_kept(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "scene.yaml"); save_yaml(copy.deepcopy(self.off), p); self.assertEqual(load(p), self.off)


if __name__ == "__main__": unittest.main()
