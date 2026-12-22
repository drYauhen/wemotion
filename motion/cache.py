"""Files the engine can make again (video frames, subject masks, the small macOS helper): ~/Library/Caches/WeMotion
(or $WEMOTION_CACHE), outside the projects. The oldest folders go first when it grows past the limit."""
import os, shutil

LIMIT = 8 * 1024 ** 3


def root():
    d = os.environ.get("WEMOTION_CACHE")
    if d: return d
    lib = os.path.expanduser("~/Library/Caches")
    return os.path.join(lib if os.path.isdir(lib) else os.path.expanduser("~/.cache"), "WeMotion")


def folder(*parts):
    d = os.path.join(root(), *parts)
    os.makedirs(d, exist_ok=True)
    return d


def stamp(path):
    """What identifies one version of a file."""
    st = os.stat(path)
    return f"{os.path.abspath(path)}|{st.st_size}|{st.st_mtime_ns}"


def _size(d):
    return sum(os.path.getsize(os.path.join(p, f)) for p, _, fs in os.walk(d) for f in fs if os.path.exists(os.path.join(p, f)))


def prune(limit=LIMIT):
    """Drop the video folders used longest ago until the rest fits. Called when the editor starts."""
    base = os.path.join(root(), "video")
    if not os.path.isdir(base): return
    ds = sorted((os.path.join(base, d) for d in os.listdir(base)), key=os.path.getmtime, reverse=True)
    total = 0
    for d in ds:
        total += _size(d)
        if total > limit: shutil.rmtree(d, ignore_errors=True)
