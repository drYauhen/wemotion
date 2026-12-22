"""The video layer: a clip as a time-varying picture, with the same contract as an animated SVG (`size` + `frame(t)`).

    - type: video
      src: /path/to/Short.mp4        # referenced, not copied
      width: 560                     # px on the canvas
      from: 3.5                      # seconds into the clip where it starts
      to: 8                          # and ends (default: the clip's end)
      speed: 1                       # 0.5 = half speed
      end: loop                      # loop | bounce (there and back) | hold (the last frame stays) | hide
      cutout: {...}                  # see motion/paper.py; mask: auto cuts the moving figure out of every frame

The clip is unpacked by ffmpeg in pieces of two seconds, only where it is needed, into the cache folder; any frame can
then be drawn alone and in any order, so renders stay parallel and repeatable. The clip's sound is not used."""
import itertools, fcntl, hashlib, json, math, os, shutil, subprocess
from collections import OrderedDict
from functools import lru_cache
from PIL import Image, ImageChops
from . import cache, masks, paper

CHUNK = 2.0
TIERS = (480, 960, 1920)
ENDS = ("loop", "bounce", "hold", "hide")


@lru_cache(64)
def _probe(stamp, path):
    r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                        "stream=width,height,avg_frame_rate,duration:stream_side_data=rotation:format=duration", "-of", "json", path],
                       capture_output=True, text=True)
    try:
        d = json.loads(r.stdout); s = d["streams"][0]
        a, b = s["avg_frame_rate"].split("/")
        dur = float(s.get("duration") or d["format"]["duration"])
        w, h = int(s["width"]), int(s["height"])
        rot = next((x["rotation"] for x in s.get("side_data_list", []) if "rotation" in x), 0)
        if abs(int(rot)) % 180 == 90: w, h = h, w
        return {"width": w, "height": h, "fps": min(float(a) / max(float(b), 1.0), 60.0) or 30.0, "duration": dur}
    except (KeyError, IndexError, ValueError):
        raise ValueError(f"not a video: {os.path.basename(path)}")


def probe(path):
    """{width, height, fps, duration} of a clip."""
    return _probe(cache.stamp(path), path)


class Clip:
    """Frames of one video file at one size, unpacked on demand."""
    def __init__(self, path, width):
        self.path, self.info = path, probe(path)
        self.w = next((t for t in TIERS if t >= width), None)
        self.w = min(self.w or self.info["width"], self.info["width"])
        key = hashlib.sha1(f"{cache.stamp(path)}|{self.w}|1".encode()).hexdigest()[:20]
        self.dir = cache.folder("video", key); os.utime(self.dir)
        self.count = max(1, int(math.floor(self.info["duration"] * self.info["fps"] + 1e-3)))
        self.per = max(1, round(CHUNK * self.info["fps"]))

    def _chunk(self, c, kind="f"):
        """Folder with the frames (f) or the subject masks (m) of chunk c. Made aside and renamed: renders run in parallel."""
        d = os.path.join(self.dir, f"{kind}{c:05d}")
        if os.path.isdir(d): return d
        with open(d + ".lock", "w") as lock:   # the other render processes wait instead of doing the same work
            fcntl.flock(lock, fcntl.LOCK_EX)
            return d if os.path.isdir(d) else self._make(d, c, kind)

    def _make(self, d, c, kind):
        tmp = f"{d}.{os.getpid()}"; os.makedirs(tmp, exist_ok=True)
        if kind == "f":
            fps = self.info["fps"]
            r = subprocess.run(["ffmpeg", "-y", "-v", "error", "-ss", f"{c * self.per / fps:.5f}", "-i", self.path, "-an",
                                "-vf", f"fps={fps:.5f}:start_time=0,scale={self.w}:-2:flags=lanczos", "-frames:v", str(self.per),
                                "-q:v", "2", os.path.join(tmp, "%04d.jpg")], capture_output=True, text=True)
            if r.returncode: shutil.rmtree(tmp, ignore_errors=True); raise RuntimeError("ffmpeg: " + r.stderr.strip()[-300:])
        else:
            src = self._chunk(c)
            try: masks.lift((os.path.join(src, f), os.path.join(tmp, f[:-4] + ".png")) for f in sorted(os.listdir(src)))
            except RuntimeError: shutil.rmtree(tmp, ignore_errors=True); raise
        try: os.rename(tmp, d)
        except OSError: shutil.rmtree(tmp, ignore_errors=True)   # another process was faster
        return d

    def _file(self, i, kind, ext):
        i = min(max(i, 0), self.count - 1)
        while True:   # the last frames a file promises may be missing: use the last one there is
            p = os.path.join(self._chunk(i // self.per, kind), f"{i % self.per + 1:04d}.{ext}")
            if os.path.exists(p) or i == 0: return p
            i -= 1

    def picture(self, i): return Image.open(self._file(i, "f", "jpg")).convert("RGB")
    def mask(self, i): return Image.open(self._file(i, "m", "png")).convert("L")


class _Ready:
    """Finished frames (cut out, with their paper edge) of all the clips of this process, the last used ones, up to a
    limit. A clip that loops, or stands in many places at different moments, is cut only once."""
    LIMIT = 192 * 2 ** 20
    def __init__(self): self.items, self.bytes = OrderedDict(), 0

    def get(self, key):
        if key in self.items: self.items.move_to_end(key); return self.items[key]

    def put(self, key, im):
        self.items[key] = im; self.bytes += im.width * im.height * 4
        while self.bytes > self.LIMIT and len(self.items) > 4:
            old = self.items.popitem(last=False)[1]; self.bytes -= old.width * old.height * 4


_ready = _Ready()
_sources = itertools.count()


class VideoSource:
    def __init__(self, path, spec, warn=None):
        self.clip = Clip(path, spec.get("width") or probe(path)["width"]); info = self.clip.info
        self.w = max(2, round(spec.get("width") or info["width"])); self.h = max(2, round(self.w * info["height"] / info["width"]))
        self.a = min(max(float(spec.get("from", 0.0)), 0.0), max(info["duration"] - 0.05, 0.0))
        self.b = min(float(spec.get("to") or info["duration"]), info["duration"])
        if self.b <= self.a: self.b = info["duration"]
        self.speed = max(float(spec.get("speed", 1.0)), 0.0)
        self.end = spec.get("end", "loop") if spec.get("end", "loop") in ENDS else "loop"
        self.cut = {**paper.DEFAULTS, **spec["cutout"]} if isinstance(spec.get("cutout"), dict) else None
        self.warn = warn or (lambda m: None)
        self.pad = paper.margin(self.cut) if self.cut else 0
        self.size = (self.w + 2 * self.pad, self.h + 2 * self.pad)
        self._fixed = None      # an outline that does not move is cut once
        self._id = next(_sources)

    def index(self, t):
        """Clip frame at layer time t, or None when the clip is over (end: hide)."""
        fps = self.clip.info["fps"]; n = max(1, round((self.b - self.a) * fps)); i = int(max(t, 0.0) * self.speed * fps + 1e-4)
        if i >= n:
            if self.end == "hide": return None
            if self.end == "hold": i = n - 1
            elif self.end == "bounce" and n > 1: i %= 2 * n - 2; i = i if i < n else 2 * n - 2 - i
            else: i %= n
        return int(round(self.a * fps)) + i

    def still(self, moment):
        """The picture at a moment of the clip itself (seconds), whatever from, to and speed say; None = nothing."""
        return self._frame(None if moment is None else min(max(int(moment * self.clip.info["fps"] + 1e-4), 0), self.clip.count - 1))

    def frame(self, t): return self._frame(self.index(t))

    def _frame(self, i):
        done = _ready.get((self._id, i))
        if done is not None: return done
        im = Image.new("RGBA", self.size) if i is None else self._draw(i)
        _ready.put((self._id, i), im)
        return im

    def _draw(self, i):
        pic = self.clip.picture(i).resize((self.w, self.h), Image.LANCZOS)
        if not self.cut: return pic.convert("RGBA")
        if self.cut["mask"] == "auto":
            try: m = _tidy(self.clip.mask(i).resize((self.w, self.h), Image.BILINEAR))
            except RuntimeError as e: self.warn(f"Cutout: {e}"); m = Image.new("L", (self.w, self.h), 255)
            return paper.cut(pic, m, self.cut)[0]
        if self._fixed is None:
            pts = self.cut.get("points") or []
            m = paper.polygon((self.w, self.h), pts) if self.cut["mask"] == "points" and len(pts) >= 3 else Image.new("L", (self.w, self.h), 255)
            # black picture and white picture through the same cut: what differs is ink, the rest is paper
            k, w = (paper.cut(Image.new("RGBA", (self.w, self.h), (v, v, v, 255)), m, self.cut)[0] for v in (0, 255))
            self._fixed = (k, ImageChops.difference(w.convert("RGB"), k.convert("RGB")).getchannel("G"))
        paper_, ink = self._fixed
        big = paper.spread(pic, self.pad)
        out = Image.composite(big, paper_.convert("RGB"), ink); out.putalpha(paper_.getchannel("A"))
        return out


def _tidy(mask):
    """Without thin threads and crumbs (a hoop, a wire): scissors would not follow them, and they flicker in a video."""
    import cv2, numpy as np
    m = np.asarray(mask); r = max(3, round(max(m.shape) * 0.007)) | 1
    return Image.fromarray(cv2.morphologyEx(m, cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (r, r))))
