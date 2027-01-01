"""Files the engine can make again (video frames, subject masks, the small macOS helper): ~/Library/Caches/WeMotion
(or $WEMOTION_CACHE), outside the projects. The oldest folders go first when it grows past the limit."""
import hashlib, json, os, shutil, threading, time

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


def _note(kind, key): return os.path.join(folder(kind), hashlib.sha1(key.encode()).hexdigest()[:24])


def recall(kind, key):
    """A small thing that was kept under this key, or None."""
    try:
        with open(p := _note(kind, key)) as f: d = json.load(f)
        if time.time() - os.path.getmtime(p) > 86400: os.utime(p)
        return d
    except (OSError, ValueError): return None


def keep(kind, key, d):
    """Keeps a small thing (anything JSON can say) for the next time. It is only a shortcut: a full disk is no reason to fail."""
    p = _note(kind, key); tmp = f"{p}.{os.getpid()}.{threading.get_ident()}"
    try:
        with open(tmp, "w") as f: json.dump(d, f)
        os.replace(tmp, p)
    except OSError: pass


NOTES, DAYS = ("probe", "rest"), 60      # small things, gone when nobody asked for them that long


def _size(d):
    return sum(os.path.getsize(os.path.join(p, f)) for p, _, fs in os.walk(d) for f in fs if os.path.exists(os.path.join(p, f)))


def prune(limit=LIMIT):
    """Drop the video folders used longest ago until the rest fits. Called when the editor starts."""
    for d in (os.path.join(root(), k) for k in NOTES):
        for f in os.scandir(d) if os.path.isdir(d) else ():
            if time.time() - f.stat().st_mtime > DAYS * 86400: os.remove(f.path)
    base = os.path.join(root(), "video")
    if not os.path.isdir(base): return
    ds = sorted((os.path.join(base, d) for d in os.listdir(base)), key=os.path.getmtime, reverse=True)
    total = 0
    for d in ds:
        total += _size(d)
        if total > limit: shutil.rmtree(d, ignore_errors=True)
