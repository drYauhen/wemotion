"""Makes the pictures of the page `guide` “Girls”: twelve girls of a style, under each what she is set to. After a change of the drawing: .venv/bin/python motion/pages/Girls/sheet.py"""
import json, os, shutil, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path[0] = os.path.join(HERE, "..", "..", "..")
from PIL import Image, ImageDraw            # noqa: E402
from motion import page                     # noqa: E402
from motion.graphics import load_font       # noqa: E402

COLS, W, H, FOOT = 4, 400, 480, 78
HAIR = ["#8A3B1E", "#E9B93A", "#2A1626", "#EBCB6E", "#C9502B", "#5A2A1C", "#201A33", "#E98A3A", "#B0432A", "#3A2030", "#2A1A1C", "#D9A93C"]
COLOR = ["#1583C6", "#F0427F", "#F26B1D", "#D8273C", "#1D8C8A", "#7A3FC1"]
SHOWN = {"paper shapes": ["look", "dress", "pattern", "shoes"], "thin line": ["dress", "pattern", "shoes", "holds"], "color bands": ["wear", "length", "sleeves", "glasses", "palette", "shoes"]}


def girls(a, style):
    has = {c["id"]: c.get("options") for c in a["controls"]}; out = []
    for i, hair in enumerate(has["hair"]):
        v = {"style": style, "hair": hair, "hairColor": HAIR[i], "color": COLOR[i % 6], "second": "#FFC93C" if i % 3 else "#FFF8EC", "boots": COLOR[(i + 3) % 6], "manner": "cool"}
        for n, k in enumerate(SHOWN[style]):
            if k == "length": v[k] = [1, 0, .5, .25][i % 4]
            else: o = [x for x in has[k] if x != "own colors"]; v[k] = o[(i + (i // len(o)) * n) % len(o)]
        if v.get("wear") == "poncho": v.pop("sleeves", None)
        out.append(v)
    return out


def sheet(style, to):
    src = os.path.join(HERE, "girl"); a = page.asset(src); vs = girls(a, style); rows = -(-len(vs) // COLS)
    with tempfile.TemporaryDirectory() as d:
        f = os.path.join(d, "sheet"); shutil.copytree(src, f, ignore=shutil.ignore_patterns("clips")); size = [COLS * W, rows * H]
        with open(os.path.join(f, "girl.js"), "w") as o:
            o.write(f"window.clip = {{prepare() {{}}, show() {{ const g = big.getContext('2d'); {json.dumps([page.values(a, v) for v in vs])}.forEach((v, i) => {{ val = v; x = pen; pen.setTransform(1, 0, 0, 1, 0, 0); pen.clearRect(0, 0, W, H); "
                    f"WORLDS[v.style](i * 1.37 + 1); g.drawImage(sheet, i % {COLS} * {W}, Math.floor(i / {COLS}) * {H}, {W}, {H}); }}); }}}};")
        with open(p := os.path.join(f, a["page"])) as o: html = o.read()
        with open(p, "w") as o: o.write(html.replace('<canvas id="c"', f'<canvas id="big" width="{size[0]}" height="{size[1]}" style="width:{size[0]}px;height:{size[1]}px"></canvas><canvas id="c" hidden'))
        with open(os.path.join(f, "asset.json"), "w") as o: json.dump({"size": size, "duration": 0.2, "transparent": True}, o)
        clip = page.clip(f, {}, 10)[0]; png = os.path.join(d, "a.png"); subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", clip, "-frames:v", "1", png], check=True); im = Image.open(png).convert("RGBA")
    out = Image.new("RGB", (size[0], rows * (H + FOOT)), "#F4EDE1"); d = ImageDraw.Draw(out); big, small = load_font("Helvetica Neue", 21), load_font("Helvetica Neue", 16)
    for i, v in enumerate(vs):
        x, y = i % COLS * W, i // COLS; cell = im.crop((x, y * H, x + W, y * H + H)); out.paste(cell, (x, y * (H + FOOT)), cell); at = y * (H + FOOT) + H
        said = [f"{k}: {v[k]}" for k in SHOWN[style] if k in v]; half = (len(said) + 1) // 2
        for j, (t, f) in enumerate(((f"hair: {v['hair']}", big), (", ".join(said[:half]), small), (", ".join(said[half:]), small))): d.text((x + W / 2, at + 10 + (0, 24, 43)[j]), t, font=f, fill="#1E1A24", anchor="ma")
    out.save(to, quality=88)


if __name__ == "__main__":
    for s in SHOWN: sheet(s, os.path.join(HERE, f"{s}.jpg"))
