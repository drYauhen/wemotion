"""Depth maps for images (2.5D effects): Depth Anything V2 Small (Apache-2.0, ~95 MB, Hugging Face cache),
run once per image and cached as a grayscale PNG (white = near) in <project>/depth/.

Needs torch + transformers in the engine's venv. Without them the depth effects are skipped with a warning."""
import hashlib, os
from PIL import Image, ImageFilter

MODEL = "depth-anything/Depth-Anything-V2-Small-hf"
VERSION = 2   # bump when the post-processing changes (new cache files)
_pipe = None


def cache_path(src, base):
    st = os.stat(src)
    key = hashlib.sha1(f"{os.path.abspath(src)}|{st.st_size}|{int(st.st_mtime)}|{MODEL}|{VERSION}".encode()).hexdigest()[:16]
    return os.path.join(base or os.path.dirname(src), "depth", f"{key}.png")


def _pipeline():
    global _pipe
    if _pipe is None:
        import torch
        from transformers import pipeline
        dev = "mps" if torch.backends.mps.is_available() else "cpu"
        _pipe = pipeline("depth-estimation", model=MODEL, device=dev)
    return _pipe


def depth_map(src, base=None):
    """Path of the cached depth map of image src (computed now if missing). Raises on failure."""
    out = cache_path(src, base)
    if os.path.exists(out): return out
    img = Image.open(src).convert("RGB")
    d = _pipeline()(img)["depth"].convert("L")
    if d.size != img.size: d = d.resize(img.size, Image.BICUBIC)
    # soften the steps at object edges: less tearing when pixels are shifted by depth
    # grow near objects a little first, so the stretch at their edges lands on the background, not on them
    k = max(3, round(img.width / 350)) | 1
    d = d.filter(ImageFilter.MaxFilter(k)).filter(ImageFilter.GaussianBlur(max(1.0, img.width / 900)))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    tmp = out + ".tmp.png"; d.save(tmp); os.replace(tmp, out)
    return out
