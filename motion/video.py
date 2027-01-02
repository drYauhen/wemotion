"""The video layer: a clip as a time-varying picture, with the same contract as an animated SVG (`size` + `frame(t)`).

    - type: video
      src: /path/to/Short.mp4        # referenced, not copied
      width: 560                     # px on the canvas, of the whole clip also when only a part of it is shown
      crop: [0.34, 0.05, 0.3, 0.9]   # only this part of the clip: x, y, width, height as fractions of it. The part stands at
                                     # `position`; the cutout and the poses look only inside, so one clip can hold many figures
      from: 3.5                      # seconds into the clip where it starts
      to: 8                          # and ends (default: the clip's end)
      speed: 1                       # 0.5 = half speed; or a curve that can also stop: {points: [[1.2, 1], [2, 3.5]]}, see motion/pace.py
      backwards: true                # the same part from its end to its beginning: the first picture is the one at `to`, the last one at `from`
      end: loop                      # loop | bounce (there and back) | hold (the last frame stays) | hide
      outline: {mask: auto}          # cuts the moving figure out of every frame; `edge` goes around it (motion/edges)

The clip is unpacked by ffmpeg in pieces of two seconds, only where it is needed, into the cache folder; any frame can
then be drawn alone and in any order, so renders stay parallel and repeatable. Its sound is heard with `sound: true` (motion/sound.py).

A clip that is transparent somewhere (ProRes 4444, WebM with alpha...) stays so, and its own shape is its figure: a cutout or an edge
follows it, nothing is searched for."""
import fcntl, hashlib, json, math, os, shutil, subprocess
from collections import OrderedDict
from functools import lru_cache
from PIL import Image, ImageChops
from . import cache, edges, held, masks, pace, paper
from .graphics import detail, sharp

CHUNK = 2.0
TIERS = (480, 960, 1920)
ENDS = ("loop", "bounce", "hold", "hide")
CLEAR = ("yuva", "rgba", "bgra", "argb", "abgr", "gbrap", "ya", "pal8")      # pictures of ffmpeg with transparency
ALPHA = {"vp8": "libvpx", "vp9": "libvpx-vp9"}      # the usual decoders of WebM leave the transparency out


@lru_cache(512)
def _probe(stamp, path):
    """ffprobe takes 0.04 s a clip: what it said is kept, a long project asks it about dozens."""
    d = cache.recall("probe", stamp)
    if d is None: d = _ask(path); cache.keep("probe", stamp, d)
    return d


def _ask(path):
    r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                        "stream=codec_name,pix_fmt,width,height,avg_frame_rate,duration:stream_tags=alpha_mode:stream_side_data=rotation:format=duration", "-of", "json", path],
                       capture_output=True, text=True)
    try:
        d = json.loads(r.stdout); s = d["streams"][0]
        a, b = s["avg_frame_rate"].split("/")
        dur = float(s.get("duration") or d["format"]["duration"])
        w, h = int(s["width"]), int(s["height"])
        rot = next((x["rotation"] for x in s.get("side_data_list", []) if "rotation" in x), 0)
        if abs(int(rot)) % 180 == 90: w, h = h, w
        fmt = s.get("pix_fmt", ""); tagged = any(k.lower() == "alpha_mode" and str(v) == "1" for k, v in s.get("tags", {}).items())
        alpha = ALPHA.get(s.get("codec_name"), "") if tagged else "" if fmt.startswith(CLEAR) or s.get("codec_name") == "hevc" else None      # HEVC says it only in its frames
        return {"width": w, "height": h, "fps": min(float(a) / max(float(b), 1.0), 60.0) or 30.0, "duration": dur, "alpha": alpha}
    except (KeyError, IndexError, ValueError):
        raise ValueError(f"not a video: {os.path.basename(path)}")


def probe(path):
    """{width, height, fps, duration, alpha} of a clip; alpha: None = its file has none, else the decoder that reads it ("" = the usual one)."""
    return _probe(cache.stamp(path), path)


@lru_cache(512)
def _clear(stamp, path):
    """Is a clip whose file can be transparent so in fact? Many programs write ProRes 4444 with nothing to see through. A few moments are looked at, once."""
    p = os.path.join(cache.folder("alpha"), hashlib.sha1(stamp.encode()).hexdigest()[:20])
    if not os.path.exists(p):
        info = _probe(stamp, path); found = False
        first = subprocess.run(["ffmpeg", "-hide_banner", *_decoder(info), "-i", path, "-an", "-frames:v", "1", "-vf", "showinfo", "-f", "null", "-"], capture_output=True, text=True).stderr
        for k in range(9 if any(f"fmt:{c}" in first for c in CLEAR) else 0):
            r = subprocess.run(["ffmpeg", "-v", "error", *_decoder(info), "-ss", f"{max(info['duration'] - 1.5 / info['fps'], 0) * k / 8:.5f}", "-i", path, "-an", "-frames:v", "1",
                                "-vf", "format=rgba,alphaextract", "-f", "rawvideo", "-pix_fmt", "gray", "-"], capture_output=True)
            if r.stdout and min(r.stdout) < 250: found = True; break
        with open(f"{p}.{os.getpid()}", "w") as f: f.write("1" if found else "0")
        os.replace(f"{p}.{os.getpid()}", p)
    with open(p) as f: return f.read() == "1"


def clear(path): return _clear(cache.stamp(path), path)


def _decoder(info): return ["-c:v", info["alpha"]] if info["alpha"] else []


class Clip:
    """Frames of one video file at one size, unpacked on demand."""
    def __init__(self, path, width):
        self.path, self.info = path, probe(path)
        self.w = next((t for t in TIERS if t >= width), None)
        self.w = min(self.w or self.info["width"], self.info["width"])
        self.alpha = self.info["alpha"] is not None and clear(path)
        self.ext = "png" if self.alpha else "jpg"
        key = hashlib.sha1(f"{cache.stamp(path)}|{self.w}|2{'a' * self.alpha}".encode()).hexdigest()[:20]
        self.dir = cache.folder("video", key); os.utime(self.dir); self.there = set()
        self.count = max(1, int(math.floor(self.info["duration"] * self.info["fps"] + 1e-3)))
        self.per = max(1, round(CHUNK * self.info["fps"]))

    def has(self, c, box=None):
        """Is piece c unpacked, and the figure found in this part of it? (`box`: () = in all of it, None = nobody asks.)"""
        if (c, box) not in self.there and os.path.isdir(self._dir(c)) and (box is None or os.path.isdir(self._dir(c, "m", box))): self.there.add((c, box))
        return (c, box) in self.there

    def unpack(self, c, box=None, calm=False):
        """`calm`: for later (motion/ahead.py), others go first."""
        self._chunk(c, calm=calm)
        if box is not None: self._chunk(c, "m", box or None)

    def weight(self, c): d = self._dir(c); return sum(f.stat().st_size for f in os.scandir(d)) if os.path.isdir(d) else 0

    def _dir(self, c, kind="f", box=None): return os.path.join(self.dir, f"{kind}{'-'.join(map(str, box)) + '_' if box else ''}{c:05d}")

    def _chunk(self, c, kind="f", box=None, calm=False):
        """Folder with the frames (f) or the subject masks (m) of chunk c. Made aside and renamed: renders run in parallel.
        box: masks of this part of the frame alone (px)."""
        d = self._dir(c, kind, box)
        if os.path.isdir(d): return d
        with open(d + ".lock", "w") as lock:   # the other render processes wait instead of doing the same work
            fcntl.flock(lock, fcntl.LOCK_EX)
            return d if os.path.isdir(d) else self._make(d, c, kind, box, calm)

    def _make(self, d, c, kind, box, calm=False):
        tmp = f"{d}.{os.getpid()}"; os.makedirs(tmp, exist_ok=True)
        if kind == "f":
            fps = self.info["fps"]
            size = f"scale={self.w}:-2:flags=lanczos:out_color_matrix=bt601:out_range=pc"; how = ["-q:v", "2"]      # a JPEG is read with the colors of bt601, a clip is mostly written in bt709
            if self.alpha:       # colors are made smaller together with their transparency, or the dark behind them comes into the edge
                size = f"format=gbrap,premultiply=inplace=1,{size},unpremultiply=inplace=1" if self.w != self.info["width"] else "null"; how = ["-pix_fmt", "rgba", "-compression_level", "1"]
            r = subprocess.run([*(("nice", "-n", "10") if calm else ()), "ffmpeg", "-y", "-v", "error", *(_decoder(self.info) if self.alpha else ()), "-ss", f"{c * self.per / fps:.5f}", "-i", self.path, "-an",
                                "-vf", f"fps={fps:.5f}:start_time=0,{size}", "-frames:v", str(self.per),
                                *how, os.path.join(tmp, f"%04d.{self.ext}")], capture_output=True, text=True)
            if r.returncode: shutil.rmtree(tmp, ignore_errors=True); raise RuntimeError("ffmpeg: " + r.stderr.strip()[-300:])
        else:
            src = self._chunk(c)
            names = sorted(f for f in os.listdir(src) if f.endswith(".jpg")); look = src
            try:
                if box:   # the finder sees only this part: neighbours do not confuse it and a small figure gets a finer outline
                    look = tmp + ".part"; os.makedirs(look, exist_ok=True)
                    for f in names: Image.open(os.path.join(src, f)).convert("RGB").crop(box).save(os.path.join(look, f), quality=95)
                masks.lift((os.path.join(look, f), os.path.join(tmp, f[:-4] + ".png")) for f in names)
            except (RuntimeError, OSError): shutil.rmtree(tmp, ignore_errors=True); raise
            finally:
                if box: shutil.rmtree(tmp + ".part", ignore_errors=True)
        try: os.rename(tmp, d)
        except OSError: shutil.rmtree(tmp, ignore_errors=True)   # another process was faster
        return d

    def _file(self, i, kind, ext, box=None):
        i = min(max(i, 0), self.count - 1)
        while True:   # the last frames a file promises may be missing: use the last one there is
            p = os.path.join(self._chunk(i // self.per, kind, box), f"{i % self.per + 1:04d}.{ext}")
            if os.path.exists(p) or i == 0: return p
            i -= 1

    def picture(self, i, width=None):
        """Frame i, RGB, or RGBA when the clip is transparent. With `width` it may come smaller, down to that: a JPEG can be read at 1/2, 1/4 or 1/8 at once."""
        im = Image.open(self._file(i, "f", self.ext))
        if self.alpha: return im.convert("RGBA")
        if width: im.draft("RGB", (width, 1))
        return im.convert("RGB")
    def mask(self, i, box=None):
        if self.alpha: a = self.picture(i).getchannel("A"); return a.crop(box) if box else a
        return Image.open(self._file(i, "m", "png", box)).convert("L")

    def height(self): return self.picture(0).height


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


def keep(mb):
    """How much memory the finished frames may take in this process."""
    _ready.LIMIT = mb * 2 ** 20



class Dance:
    """A clip that is a dance (`beats` in asset.json, motion/page.py): it goes round for as long as its layer lasts, and a beat of it falls on every beat of the
    song, in any tempo. So it never comes late, however long the song is. It begins with its beginning (or at `from`) on the beat that is nearest to the start of
    the layer. With `end: hold` or `hide` it is danced once. Without a song it has its own tempo. The app counts in the same way (Dance.swift)."""
    def __init__(self, spec, clock, start, beats, long):
        self.clock, self.start, self.beats, self.beat = clock, start, float(beats), long / beats      # s, how long a beat of the clip is
        speed = spec.get("speed", 1.0); self.whole = isinstance(speed, (int, float)) and spec.get("backwards") is not True and not spec.get("to") and spec.get("end", "loop") != "bounce"
        self.speed = max(float(speed), 0.0) if self.whole else 1.0; self.end = spec.get("end", "loop"); self.first = max(float(spec.get("from") or 0.0), 0.0) / self.beat
        # a song that is counted twice as fast, or half as fast, is danced in a tempo near to its own
        self.step = 1.0 if self._count(start) is None else 2.0 ** round(math.log2(clock.beat_period() / self.beat))

    def _count(self, t): return self.clock.count(t) if self.clock else None

    def _gone(self, t):
        """(beats counted at layer time t, at its start) in beats of the dance."""
        now, was = self._count(self.start + t), self._count(self.start)
        return (t / self.beat, 0.0) if now is None or was is None else (now * self.step, was * self.step)

    def seconds(self, t):
        """How long the clip has run at layer time t."""
        now, was = self._gone(t); return (now - was) * self.beat

    def place(self, t):
        """The second of the clip at layer time t, None when it is over (end: hide)."""
        now, was = self._gone(max(t, 0.0)); now, was = now * self.speed, was * self.speed
        # a panel that stands still has no beats to fall on
        x = now - was + self.first if self.clock and self.clock.moves else now + math.floor(self.first - was + 0.5)
        if self.end in ("hold", "hide"):
            if x >= self.beats - 1e-6: return None if self.end == "hide" else self.beats * self.beat
            return max(x, 0.0) * self.beat
        return x % self.beats * self.beat


class VideoSource:
    pace, back = None, False            # how it runs when its speed is a curve; from its end to its beginning

    def __init__(self, path, spec, warn=None):
        self.clip = Clip(path, spec.get("width") or probe(path)["width"]); info = self.clip.info
        w = spec.get("width") or info["width"]; self.crop = part(spec.get("crop")); self.box = None
        if self.crop:
            x, y, cw, ch = self.crop; fw, fh = self.clip.w, self.clip.height()
            self.box = (round(x * fw), round(y * fh), max(round((x + cw) * fw), round(x * fw) + 2), max(round((y + ch) * fh), round(y * fh) + 2))
            self.w, self.h = max(2, round(w * cw)), max(2, round(w * info["height"] / info["width"] * ch))
        else: self.w = max(2, round(w)); self.h = max(2, round(self.w * info["height"] / info["width"]))
        self.a = min(max(float(spec.get("from", 0.0)), 0.0), max(info["duration"] - 0.05, 0.0))
        self.b = min(float(spec.get("to") or info["duration"]), info["duration"])
        if self.b <= self.a: self.b = info["duration"]
        way = pace.curve(spec.get("speed"))
        self.back = spec.get("backwards") is True
        if way: self.pace = pace.Pace(way, self.a, self.b, self.back); self.speed = (self.b - self.a) / self.pace.once      # on the average
        else: self.speed = max(float(spec.get("speed", 1.0)), 0.0)
        self.end = spec.get("end", "loop") if spec.get("end", "loop") in ENDS else "loop"
        o = spec.get("outline") if isinstance(spec.get("outline"), dict) else {}; self.edge, self.outline = spec.get("edge"), (o.get("mask", "auto") if o else None, o.get("form", "circle") if o.get("mask") == "form" else o.get("points") or [])
        self.cut = bool(o) or edges.known(self.edge)
        self.moving = not (spec.get("poses") or spec.get("pose_beats"))      # frames follow each other; a pose that is held shows its own gaps
        self.warn = warn or (lambda m: None)
        self.whole = self.outline[0] not in ("auto", "form") and not (self.outline[0] == "points" and len(self.outline[1]) >= 3)
        if self.clip.alpha: self.whole = False       # the edge goes around what is seen of it
        if not self.clip.alpha: self.edge = edges.pictured(self.edge)
        self.pad = edges.margin(self.edge, self.whole)
        self.sizes = self._sizes() if self.outline[0] == "auto" and edges.known(self.edge) and self.edge.get("grow") else None
        if self.sizes and self.back: self.sizes = [self.sizes[0], [v / self.sizes[1][-1] for v in self.sizes[1]]]      # 1 = in the first one that is shown
        if self.sizes: self.pad = math.ceil(self.pad * max(self.sizes[1]))
        self.hold = held.least(self.edge) if self.outline[0] == "auto" and edges.known(self.edge) else None; self._cuts = OrderedDict()      # one cut stays for many frames
        self.fine = min(info["width"] / w, 1.0 if self.cut else 99.0)      # how many pixels of its own it has for every px here; a cut-out one is made at its size
        self.size = (self.w + 2 * self.pad, self.h + 2 * self.pad)
        self.over = None        # its piece ends here (seconds from its start) and another one takes over: it does not begin again then
        self.near = None        # the same clip with more pixels, for when it is seen from near
        self._plan = None       # which frames share one cut, when it is held
        self._fixed = None      # the edge of an outline that does not move is made once
        # the same frames for every layer that shows the clip in the same way, also when the scene is built again
        self._id = (cache.stamp(path), self.w, self.h, self.box, json.dumps([self.outline, self.edge, self.sizes, self.moving], sort_keys=True)); self._failed = False

    dance = None       # it goes with the beats of the song, see Dance
    def goes_round(self, dance):
        self.dance = dance
        if dance.whole: self.a, self.b = 0.0, self.clip.info["duration"]      # it comes by all of the clip, wherever it begins

    def index(self, t):
        """Clip frame at layer time t, or None when the clip is over (end: hide)."""
        fps = self.clip.info["fps"]; n = max(1, round((self.b - self.a) * fps))
        if self.dance:
            if self.dance.whole:
                x = self.dance.place(t); return None if x is None else min(int(x * fps + 1e-4), self.clip.count - 1)
            t = self.dance.seconds(t)
        i = self._played(max(t, 0.0), n)
        if self.over is not None and t >= self.over and self.end == "loop":      # what follows is the rest of the clip, or its last frame
            last = self._played(self.over - 1e-3, n) if self.pace else max(math.ceil(self.over * self.speed * fps - 1e-4) - 1, 0); i = min(i, last - last % n + n - 1)
        if i >= n:
            if self.end == "hide": return None
            if self.end == "hold": i = n - 1
            elif self.end == "bounce" and n > 1: i %= 2 * n - 2; i = i if i < n else 2 * n - 2 - i
            else: i %= n
        return int(round(self.a * fps)) + (n - 1 - i if self.back else i)

    def _played(self, t, n):
        """How many frames have gone by at layer time t; n = how many there are from its beginning to its end."""
        fps = self.clip.info["fps"]
        if not self.pace: return int(t * self.speed * fps + 1e-4)
        lap, t = divmod(max(t, 0.0) + 1e-9, self.pace.once); lap = int(lap); back = self.end == "bounce" and lap % 2 == 1
        if lap and self.end in ("hold", "hide"): return n
        now = self.pace.once - t if back else t; k = min(int(float(self.pace.at(now)) * fps + 1e-4), n - 1)
        if self.back:      # it stands on the same picture as when it runs forwards
            for x, y in self.pace.stops: k = min(max(n - 1 - int((self.b - float(self.pace.at(x))) * fps + 1e-4) + int(round(self.a * fps)), 0), n - 1) if x <= now < y else k
        return lap * (n - 1) + (n - 1 - k if back else k) if self.end == "bounce" and n > 1 else lap * n + k

    def picture(self, i):
        """Clip frame i, only the part that is shown, in the clip's own pixels."""
        im = self.clip.picture(i); return im.crop(self.box) if self.box else im

    def mask(self, i):
        """The figure in `picture(i)`."""
        m = self.clip.mask(i, self.box); return _alone(m) if self.box else m

    def grown(self, i):
        """How many times larger the figure is in clip frame i than in the first one that is shown."""
        import numpy as np
        return float(np.interp(i, *self.sizes)) if self.sizes else 1.0

    def _sizes(self):
        """([clip frames], [size of the figure in them, 1 = in the first]), measured once and kept beside the clip's masks."""
        fps = self.clip.info["fps"]; a = min(int(round(self.a * fps)), self.clip.count - 1); b = min(max(a + 1, int(round(self.b * fps))), self.clip.count)
        p = os.path.join(self.clip.dir, "-".join(map(str, ("sizes", a, b, *(self.box or ())))) + ".json")
        with open(p + ".lock", "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if os.path.exists(p):
                with open(p) as f: return json.load(f)
            step = max(1, round(fps / 8)); ids = sorted({*range(a, b, step), b - 1})
            try: r = [ids, _growth((self.picture(i), self.mask(i)) for i in ids)]
            except RuntimeError as e: self.warn(f"Cutout: {e}"); return None
            with open(p + ".tmp", "w") as f: json.dump(r, f)
            os.replace(p + ".tmp", p); return r

    def still(self, moment):
        """The picture at a moment of the clip itself (seconds), whatever from, to and speed say; None = nothing."""
        return self._frame(None if moment is None else min(max(int(moment * self.clip.info["fps"] + 1e-4), 0), self.clip.count - 1))

    def frame(self, t):
        """The picture at layer time t. In a rough preview it is drawn smaller; a cut-out one never is, its paper is made in full pixels."""
        return self._frame(self.index(t), 1.0 if self.cut else detail() if detail() < 1 else max(min(sharp(), self.fine), 1.0))

    def _frame(self, i, part=1.0):
        done = _ready.get((self._id, i, part))
        if done is not None: return done
        im = Image.new("RGBA", self.size) if i is None else self._draw(i, part)
        if not self._failed: _ready.put((self._id, i, part), im)   # a failed one is tried, and warned about, again
        return im

    def _backed(self, i, pic, m):
        """The picture for an edge whose paper is the background of the clip. m: the figure; neighbours that reach into the frame are painted over."""
        if not edges.backed(self.edge): return pic
        others = ImageChops.subtract(self.clip.mask(i, self.box).resize(pic.size, Image.BILINEAR), self.mask(i).resize(pic.size, Image.BILINEAR)) if self.box and self.outline[0] == "auto" else None
        return edges.backing_of(self.edge, pic, m, others)

    def _shape(self, i): return _tidy(self.mask(i).resize((self.w, self.h), Image.BILINEAR))

    def _small(self):
        """The figure in every frame between `from` and `to`, small (bool), and the first of them. Made once and kept beside the clip's masks."""
        fps = self.clip.info["fps"]; a = min(int(round(self.a * fps)), self.clip.count - 1); b = min(max(a + 1, int(round(self.b * fps))), self.clip.count)
        return _small_masks(os.path.join(self.clip.dir, "-".join(map(str, ("small", a, b, *(self.box or ())))) + ".npz"), lambda: [self.mask(i) for i in range(a, b)]), a

    def stretch(self, i):
        """(first, end): the clip frames that share the cut of frame i."""
        if self._plan is None:
            import numpy as np
            small, a = self._small(); k = small.shape[2] / self.w; near = np.array([self.grown(a + j) for j in range(len(small))])
            self._plan = [(a + x, a + y) for x, y in held.plan(small, edges.rim(self.edge) * k * near, max(1, round(self.hold * self.clip.info["fps"])))]
        return next(((x, y) for x, y in self._plan if x <= i < y), (i, i + 1))

    def _held(self, i):
        """The edge around the figure for all the frames that share the cut of frame i."""
        s = self.stretch(i)
        if s not in self._cuts:
            small, a = self._small(); g = self.grown(s[0]); part = small[s[0] - a:s[1] - a]
            if not len(part): import numpy as np; part = [np.asarray(self._shape(i)) > 127]
            m = Image.fromarray(held.around(part, (self.w, self.h), edges.rim(self.edge) * g)); o = edges.easy(self.edge); made = self._cuts[s] = edges.grown(o, m, g, self.pad) if self.sizes else edges.make(o, m)
            while len(self._cuts) > 4: self._cuts.popitem(last=False)
            return made
        return self._cuts[s]

    def _steady(self, m, i):
        """The figure of clip frame i without gaps that are there for one frame alone: a hole of the finder, not of the figure. It would flash."""
        import cv2, numpy as np
        a = np.asarray(m); found = [g for g in paper.inside(a) if g[2] * 2 > edges.gapped(self.edge)]
        if not found: return m
        step = max(1, round(self.clip.info["fps"] / 24)); near = [np.asarray(self._shape(j)) <= 127 for j in (i - step, i + step) if 0 <= j < self.clip.count]; a = a.copy()
        for (rows, cols), g, half in found:
            p = round(self.w * 0.02) + 1; y, x = max(rows.start - p, 0), max(cols.start - p, 0); big = cv2.dilate(np.pad(g, p), np.ones((2 * p + 1, 2 * p + 1), np.uint8))      # it may have moved
            big = big[y - rows.start + p:, x - cols.start + p:]; big = big[:a.shape[0] - y, :a.shape[1] - x] > 0; h, w = big.shape
            if near and max((n[y:y + h, x:x + w] & big).sum() for n in near) < 0.35 * g.sum(): a[rows, cols][g > 0] = 255
        return Image.fromarray(a)

    def _rough(self, i, w, h):
        """The picture smaller or larger than its place (never a cut-out one), read from the file no larger than it has to be."""
        full = w if not self.box else math.ceil(w * self.clip.w / (self.box[2] - self.box[0])); clip = self.clip
        if full > clip.w and clip.w < clip.info["width"]: clip = self.near = self.near if self.near and self.near.w >= min(full, clip.info["width"]) else Clip(clip.path, full)
        if not self.box: return clip.picture(i, w).resize((w, h), Image.LANCZOS).convert("RGBA")
        im = clip.picture(i, full); k = im.width / self.clip.w
        return im.resize((w, h), Image.LANCZOS, box=[min(v * k, m) for v, m in zip(self.box, im.size * 2)]).convert("RGBA")

    def _drawn(self):
        """The outline that is the same in every frame: a form or somebody's points."""
        from . import form
        size = (self.w, self.h); return form.cut_out({"mask": "form", "form": self.outline[1]}, size) if self.outline[0] == "form" else paper.polygon(size, self.outline[1])

    def _draw(self, i, part=1.0):
        if part != 1: return self._rough(i, max(1, round(self.w * part)), max(1, round(self.h * part)))
        pic = self.picture(i).resize((self.w, self.h), Image.LANCZOS)
        if not self.cut: return pic.convert("RGBA")
        if self.clip.alpha:
            m = pic.getchannel("A")
            if self.outline[0] == "form" or self.outline[0] == "points" and len(self.outline[1]) >= 3: m = ImageChops.darker(m, self._drawn())
            if not m.getbbox(): return Image.new("RGBA", self.size)
            if self.hold is not None: return edges.moving_in(self._held(i), self.edge, m).put(pic)
            return (edges.grown(self.edge, m, self.grown(i), self.pad) if self.sizes else edges.make(self.edge, m)).put(pic)
        if self.outline[0] == "auto":
            try:
                if self.hold is not None: m = self._shape(i); return edges.moving_in(self._held(i), self.edge, m).put(self._backed(i, pic, m))
                m = self._shape(i); m = self._steady(m, i) if self.moving and edges.gapped(self.edge) else m
            except RuntimeError as e: self._failed = True; self.warn(f"Cutout: {e}"); m = Image.new("L", (self.w, self.h), 255)
            return (edges.grown(self.edge, m, self.grown(i), self.pad) if self.sizes else edges.make(self.edge, m)).put(self._backed(i, pic, m))
        if self._fixed is None:
            size = (self.w, self.h); m = Image.new("L", size, 255) if self.whole else self._drawn()
            self._fixed = edges.make(self.edge, m, self.whole); self._drawing = m
        return self._fixed.put(self._backed(i, pic, self._drawing))


def _small_masks(path, make, wide=480):
    return paper.memo(("small masks", path), lambda: _read_small(path, make, wide))


def _read_small(path, make, wide):
    import numpy as np
    with open(path + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not os.path.exists(path):
            m = make(); w = min(wide, m[0].width); to = (w, max(2, round(w * m[0].height / m[0].width)))
            with open(path + ".tmp", "wb") as f: np.savez(f, size=to, bits=np.packbits([np.asarray(_tidy(x.resize(to, Image.BILINEAR))) > 127 for x in m], axis=2))
            os.replace(path + ".tmp", path)
    with np.load(path) as f: return np.unpackbits(f["bits"], axis=2, count=int(f["size"][0])).astype(bool)


def on_gray(im):
    """RGB; what is transparent is gray."""
    if im.mode != "RGBA": return im.convert("RGB")
    flat = Image.new("RGBA", im.size, "#808080"); flat.alpha_composite(im); return flat.convert("RGB")


def part(crop):
    """[x, y, w, h] inside the clip, or None for all of it."""
    if not isinstance(crop, (list, tuple)) or len(crop) != 4: return None
    x, y, w, h = (float(v) for v in crop)
    x0, y0 = min(max(x, 0.0), 0.98), min(max(y, 0.0), 0.98); x1, y1 = min(x + w, 1.0), min(y + h, 1.0)
    x1, y1 = max(x1, x0 + 0.02), max(y1, y0 + 0.02)
    return None if (x0, y0, x1, y1) == (0.0, 0.0, 1.0, 1.0) else (x0, y0, x1 - x0, y1 - y0)


def _alone(mask):
    """Without what reaches in over the frame's side from a neighbour: smaller parts that touch the edge."""
    import cv2, numpy as np
    m = np.asarray(mask); n, lab, st, _ = cv2.connectedComponentsWithStats((m > 127).astype(np.uint8))
    if n < 3: return mask
    h, w = m.shape; main = 1 + int(np.argmax(st[1:, 4])); drop = np.zeros(m.shape, np.uint8)
    for k in range(1, n):
        x, y, cw, ch = st[k][:4]
        if k != main and (x <= 1 or y <= 1 or x + cw >= w - 1 or y + ch >= h - 1): drop[lab == k] = 1
    return Image.fromarray(np.where(cv2.dilate(drop, np.ones((5, 5), np.uint8)) > 0, 0, m).astype(np.uint8)) if drop.any() else mask


LOOKS = 20   # frames looked at to find the figures


def figures(source):
    """The figures of a clip as frames for `crop`, left to right. Each frame has room for the whole dance, all of them are
    the same size and the feet are at the same height in each, so they change places without a jump."""
    import cv2, numpy as np
    clip = source.clip; fps = clip.info["fps"]; a = int(round(source.a * fps)); b = min(max(a + 1, int(round(source.b * fps))), clip.count)
    ids = sorted({a + (b - 1 - a) * k // max(LOOKS - 1, 1) for k in range(LOOKS)})
    tmp = cache.folder("tmp", f"figures-{os.getpid()}")
    try:
        pairs = []
        for i in ids:
            p = os.path.join(tmp, f"{i}.jpg"); pairs.append((p, p[:-4] + ".png"))
            if clip.alpha: clip.mask(i).save(pairs[-1][1])
            else: clip.picture(i).save(p, quality=92)
        if not clip.alpha: masks.lift(pairs)
        seen = []
        for _, q in pairs:
            m = (np.asarray(Image.open(q).convert("L")) > 127).astype(np.uint8); h, w = m.shape
            _, _, st, mid = cv2.connectedComponentsWithStats(m)
            got = [(s[4], s[0] / w, s[1] / h, (s[0] + s[2]) / w, (s[1] + s[3]) / h, c[0] / w, c[1] / h) for s, c in zip(st[1:], mid[1:])]
            top = max((g[0] for g in got), default=0)
            seen.append(([g for g in got if g[0] > top * 0.3], [g for g in got if top * 0.01 < g[0] <= top * 0.3]))
    finally: shutil.rmtree(tmp, ignore_errors=True)
    counts = [len(big) for big, _ in seen if big]
    if not counts: return []
    n = max(set(counts), key=lambda c: (counts.count(c), c)); at, boxes = None, None
    for big, small in seen:   # frames where two figures touch, or one is lost, are left out
        if len(big) != n: continue
        if at is None: big.sort(key=lambda g: g[5]); at = [(g[5], g[6]) for g in big]; boxes = [list(g[1:5]) for g in big]
        for g in big + small:   # a hand that came off belongs to the nearest figure
            k = min(range(n), key=lambda j: (at[j][0] - g[5]) ** 2 + (at[j][1] - g[6]) ** 2); o = boxes[k]
            boxes[k] = [min(o[0], g[1]), min(o[1], g[2]), max(o[2], g[3]), max(o[3], g[4])]
    room = 0.05 * max(o[3] - o[1] for o in boxes); ratio = clip.info["height"] / clip.info["width"]
    w = min(max(o[2] - o[0] for o in boxes) + 2 * room * ratio, 1.0)
    low = min(room, min(1 - o[3] for o in boxes)); h = min(max(o[3] - o[1] for o in boxes) + room + low, 1.0)
    return [[round(float(v), 4) for v in (min(max((o[0] + o[2] - w) / 2, 0), 1 - w), min(max(o[3] + low - h, 0), 1 - h), w, h)] for o in boxes]


def _growth(frames, wide=540):
    """The size of a figure through [(picture, mask)], the first = 1. Points on the figure are followed from frame to frame: how far
    they move apart says how much nearer it came, also when the frame cuts the figure off or it changes its pose. Where they are
    lost (a cut in the clip) the area of the figure has to do."""
    import cv2, numpy as np
    out, last, look = [], None, dict(winSize=(25, 25), maxLevel=4)
    for pic, mask in frames:
        to = (wide, max(2, round(wide * pic.height / pic.width)))
        im, m = np.asarray(pic.convert("L").resize(to)), np.asarray(_tidy(mask.resize(to))); area = int((m > 127).sum())
        if last is None: out.append(1.0); last = (im, m, area); continue
        k = None; p = cv2.goodFeaturesToTrack(last[0], 300, 0.01, 6, mask=cv2.erode(last[1], np.ones((7, 7)))) if area and last[2] else None
        if p is not None and len(p) >= 12:
            q, there, _ = cv2.calcOpticalFlowPyrLK(last[0], im, p, None, **look); r, back, _ = cv2.calcOpticalFlowPyrLK(im, last[0], q, None, **look)
            ok = (there[:, 0] > 0) & (back[:, 0] > 0) & (np.abs(r - p).max((1, 2)) < 1)
            if ok.sum() >= max(8, len(p) * 0.2):
                move, fits = cv2.estimateAffinePartial2D(p[ok], q[ok], method=cv2.RANSAC, ransacReprojThreshold=3)
                if move is not None and fits.sum() >= 8: k = float(np.hypot(move[0, 0], move[1, 0]))
        if k is None: k = math.sqrt(area / last[2]) if area and last[2] else 1.0
        out.append(min(max(out[-1] * k, 1 / 3), 8.0))
        if area: last = (im, m, area)        # a frame where the figure is not found is passed over
    return [round(v, 4) for v in out]


def _tidy(mask):
    """Without thin threads and crumbs (a hoop, a wire): scissors would not follow them, and they flicker in a video."""
    import cv2, numpy as np
    m = np.asarray(mask); r = max(3, round(max(m.shape) * 0.007)) | 1
    return Image.fromarray(cv2.morphologyEx(m, cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (r, r))))
