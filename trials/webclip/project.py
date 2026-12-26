"""The project of the trial. A clip with transparency loses it in a video layer today (frames are unpacked as JPEG, motion/video.py),
so each clip is a slide with its frames as pictures: slow and clumsy, only to judge the look on the unchanged program."""
import os, sys, yaml
from PIL import Image
root = sys.argv[1]
def frames(name, folder, start):
    out = []
    for i in range(150):
        p = f"assets/{folder}/{i + 1:04d}.png"
        if Image.open(os.path.join(root, p)).getchannel("A").getbbox():
            out.append({"type": "image", "name": f"{i + 1}", "src": p, "width": 1920, "position": [960, 540], "start": round(max(i - .3, 0) / 30, 4), "duration": round((1 if i else .7) / 30, 4)})
    return {"type": "slide", "name": name, "start": start, "duration": 5, "layers": out}
stripes = [{"type": "shape", "name": f"Stripe {i + 1}", "size": [170, 1800], "color": "#2F6B78", "position": [i * 340 + 40, 540], "move": {"x": [[0, 0], [10, 340]]}} for i in range(-1, 7)]
scene = {"width": 1920, "height": 1080, "fps": 30, "duration": 10, "layers": [
    {"type": "shape", "name": "Ground", "size": [1920, 1080], "color": "#28586A"}, {"type": "slide", "name": "Stripes of WeMotion", "start": 0, "duration": 10, "layers": stripes},
    frames("Honey, a web page", "honey frames", 0), frames("Same page, other sliders", "slime frames", 5)]}
yaml.safe_dump(scene, open(os.path.join(root, "scene.yaml"), "w"), sort_keys=False, allow_unicode=True)
