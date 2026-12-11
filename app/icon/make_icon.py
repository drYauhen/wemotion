"""Draws the WeMotion app icon and builds AppIcon.icns.

Run: .venv/bin/python app/icon/make_icon.py
The idea: a picture cut into three bands that slide in from alternating sides, with motion streaks.
"""
import subprocess, shutil
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
S = 1024                     # canvas
BODY = 824                   # macOS icon body inside the canvas
R = 185                      # corner radius of the body


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))


def gradient(size, top, bottom):
    g = Image.new("RGB", (1, size))
    for y in range(size):
        g.putpixel((0, y), lerp(top, bottom, y / (size - 1)))
    return g.resize((size, size))


def rounded_mask(size, radius, scale=4):
    m = Image.new("L", (size * scale, size * scale), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size * scale - 1, size * scale - 1), radius * scale, fill=255)
    return m.resize((size, size), Image.LANCZOS)


def draw_icon():
    k = 4                                   # supersampling for clean edges
    W = BODY * k
    body = gradient(W, (52, 38, 120), (214, 58, 112)).convert("RGBA")
    d = ImageDraw.Draw(body)

    # three bands: (y center, height, color, x offset, streak side)
    # (y center, height, color, band left edge, streak side); each band + its streaks is centered
    bw = 0.44
    bands = [
        (0.29, 0.16, (255, 210, 63), 0.205, "right"),
        (0.50, 0.16, (255, 255, 255), 0.355, "left"),
        (0.71, 0.16, (90, 225, 210), 0.205, "right"),
    ]
    for yc, h, col, bx, side in bands:
        y0, y1 = (yc - h / 2) * W, (yc + h / 2) * W
        x0, x1 = bx * W, (bx + bw) * W
        # motion streaks behind the band
        for i, (len_, off, a) in enumerate([(0.12, 0.25, 170), (0.085, 0.55, 130), (0.05, 0.8, 90)]):
            sy = y0 + (y1 - y0) * off
            th = (y1 - y0) * 0.12
            if side == "right":
                sx0, sx1 = x1 + 0.03 * W, x1 + (0.03 + len_) * W
            else:
                sx0, sx1 = x0 - (0.03 + len_) * W, x0 - 0.03 * W
            d.rounded_rectangle((sx0, sy - th / 2, sx1, sy + th / 2), th / 2, fill=col + (a,))
        d.rounded_rectangle((x0, y0, x1, y1), (y1 - y0) * 0.28, fill=col + (255,))

    body = body.resize((BODY, BODY), Image.LANCZOS)
    body.putalpha(rounded_mask(BODY, R))

    icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    # soft drop shadow like the system icons
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sh = Image.new("RGBA", (BODY, BODY), (0, 0, 0, 90))
    sh.putalpha(rounded_mask(BODY, R).point(lambda v: v * 90 // 255))
    off = (S - BODY) // 2
    shadow.paste(sh, (off, off + 12), sh)
    icon = Image.alpha_composite(icon, shadow.filter(ImageFilter.GaussianBlur(14)))
    icon.alpha_composite(body, (off, off))
    return icon


def main():
    icon = draw_icon()
    icon.save(HERE / "AppIcon.png")
    iconset = HERE / "AppIcon.iconset"
    shutil.rmtree(iconset, ignore_errors=True)
    iconset.mkdir()
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = size * scale
            name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
            icon.resize((px, px), Image.LANCZOS).save(iconset / name)
    subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(HERE / "AppIcon.icns")], check=True)
    shutil.rmtree(iconset)
    print(HERE / "AppIcon.icns")


if __name__ == "__main__":
    main()
