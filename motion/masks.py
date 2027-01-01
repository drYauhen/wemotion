"""Subject masks: the main figure of a picture, found by the macOS Vision framework (nothing to install or download).

`lift(files)` runs a small Swift helper (motion/lift/lift.swift), compiled once into the cache. `subject_mask(path)` is
the cached mask of one picture; `outline(mask)` turns a mask into points a person can drag."""
import hashlib, os, subprocess, threading
import numpy as np
from PIL import Image
from . import cache

SOURCE = os.path.join(os.path.dirname(__file__), "lift", "lift.swift")


def tool(source=SOURCE):
    """The program made of a Swift file, built when it is asked for the first time."""
    with open(source, "rb") as f: key = hashlib.sha1(f.read()).hexdigest()[:12]
    p = os.path.join(cache.folder("bin"), f"{os.path.splitext(os.path.basename(source))[0]}-{key}")
    if not os.path.exists(p):
        tmp = f"{p}.{os.getpid()}.{threading.get_ident()}"
        r = subprocess.run(["swiftc", "-O", source, "-o", tmp], capture_output=True, text=True)
        if r.returncode: raise RuntimeError("could not build the subject finder: " + r.stderr.strip()[-300:])
        os.replace(tmp, p)
    return p


def lift(pairs):
    """[(picture, mask png)]: writes the masks. Raises when one of them failed."""
    pairs = list(pairs)
    if not pairs: return
    r = subprocess.run([tool(), *[x for p in pairs for x in p]], capture_output=True, text=True)
    if r.returncode: raise RuntimeError("subject finder: " + r.stderr.strip()[-300:])


def subject_mask(path):
    """The subject of a picture as an L image of the picture's size, or None when there is no clear subject."""
    out = os.path.join(cache.folder("masks"), hashlib.sha1(cache.stamp(path).encode()).hexdigest()[:20] + ".png")
    if not os.path.exists(out): lift([(path, out)])
    return usable(Image.open(out).convert("L"))


def usable(mask):
    return mask if mask.point(lambda v: 255 if v > 127 else 0).getbbox() else None


def outline(mask, detail=0.004):
    """The largest part of a mask as [[x, y], ...], fractions of its size, few enough points to drag by hand."""
    import cv2
    m = (np.asarray(mask) > 127).astype(np.uint8)
    cs, _ = cv2.findContours(m, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    if not cs: return []
    c = max(cs, key=cv2.contourArea); h, w = m.shape; eps = detail * max(w, h)
    pts = cv2.approxPolyDP(c, eps, True)
    while len(pts) > 70: eps *= 1.25; pts = cv2.approxPolyDP(c, eps, True)
    return [[round(float(x) / w, 4), round(float(y) / h, 4)] for x, y in pts[:, 0]]
