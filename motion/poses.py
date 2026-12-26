"""Held poses on the music: a layer changes its pose on the beats of the song it is heard with, wherever it stands.

    - type: video
      poses: 5                     # the even rhythm, used where there is no song at all (default 5); 0.5 = a pose every two seconds
      pose_beats:
        every: beat                # beat | half (two poses a beat) | two (every second beat) | bar | even (not on the music: `poses` a second)
        quiet: bar                 # in quiet parts (a whisper, a stop): bar = once a bar | hold = stand still | keep = go on
        hits: 0                    # 0..1: extra poses on the strongest hits of the real sound between the beats (1 = up to 4 a bar)
        frames: [0.1, 1.25, 1.75]  # the poses: moments of the clip in seconds, one after another; without it the clip's own
                                   # frame at the moment of the change is held, so the film keeps its tempo

The scene keeps the rule, not the times: moved to another place of the song the layer takes the beats of that place, while
its list of poses stays as it is. `propose` finds clear and different poses in a clip; a person changes the bad ones."""
import bisect, hashlib, json, math, os
from functools import lru_cache
import numpy as np
from . import cache

EVEN = 5.0            # poses a second without music
EVERY = ("beat", "half", "two", "bar")      # and "even": the rhythm of `poses`, whatever the song does
QUIET = ("bar", "hold", "keep")
VERSION = 1


@lru_cache(8)
def _listen(stamp, path):
    out = os.path.join(cache.folder("sound"), hashlib.sha1(f"{stamp}|{VERSION}".encode()).hexdigest()[:20] + ".json")
    if os.path.exists(out):
        with open(out, encoding="utf-8") as f: return json.load(f)
    from . import music
    x = music._decode(path); hop = music.HOP; fps = music.SR / hop
    d = {"duration": len(x) / music.SR, "hits": [], "quiet": []}
    if len(x) >= music.SR // 2:
        env = music.onset_envelope(x)
        d["hits"] = _peaks(env, fps); d["quiet"] = _quiet(x, env, hop, fps)
    tmp = f"{out}.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as f: json.dump(d, f)
    os.replace(tmp, out)
    return d


def listen(path):
    """What is really heard in a song: {duration, hits: [[time, strength]], quiet: [[from, to]]}, cached."""
    return _listen(cache.stamp(path), path)


def _peaks(env, fps, apart=0.12, late=0.045):
    """The hits: tops of the onset envelope, the stronger one of two that are too close. The envelope tops `late` seconds
    before the sound itself, because its window looks ahead."""
    top = np.flatnonzero((env[1:-1] > env[:-2]) & (env[1:-1] >= env[2:])) + 1
    top = top[env[top] > max(np.percentile(env, 90), 1e-6)]
    taken, r = np.zeros(len(env), bool), max(1, int(apart * fps)); out = []
    for i in top[np.argsort(-env[top])]:
        if taken[i]: continue
        taken[max(0, i - r):i + r + 1] = True; out.append([round(float(i / fps) + late, 3), round(float(env[i]), 2)])
    return sorted(out)


def _quiet(x, env, hop, fps, window=1.6, least=1.5):
    """Parts far below the song's usual loudness, or a little below it and without hits; shorter ones are only pauses."""
    n = min(len(x) // hop, len(env)); k = max(1, int(window * fps)); box = np.ones(k)
    count = np.convolve(np.ones(n), box, "same")
    power = np.convolve((x[:n * hop].reshape(n, hop) ** 2).mean(1), box, "same") / count
    loud = 10 * np.log10(power + 1e-10); loud -= np.percentile(loud, 80)
    if not np.percentile(power, 80) > 1e-8: return [[0.0, len(x) / hop / fps]]
    busy = np.convolve(env[:n], box, "same") / count; busy /= np.percentile(busy, 80) + 1e-9
    q = (loud < -7) | ((loud < -4.5) & (busy < 0.6))
    edges = np.flatnonzero(np.diff(np.concatenate([[0], q.astype(int), [0]])))
    return [[round(a / fps, 3), round(b / fps, 3)] for a, b in zip(edges[::2], edges[1::2]) if (b - a) / fps >= least]


class Cues:
    """The moments of the song when the pose changes. Before and after the song they go on evenly."""
    def __init__(self, beats, downbeats, period, sound, every, quiet, hits):
        n = len(beats)
        strong = [round(b, 3) in downbeats if downbeats else i % 4 == 0 for i, b in enumerate(beats)]
        bars = [b for b, s in zip(beats, strong) if s]
        first = strong.index(True) if True in strong else 0
        if every == "bar": grid = bars
        elif every == "two": grid = [b for i, b in enumerate(beats) if (i - first) % 2 == 0]
        elif every == "half": grid = sorted(beats + [(beats[i] + (beats[i + 1] if i + 1 < n else beats[i] + period)) / 2 for i in range(n)])
        else: grid = list(beats)
        still = sound["quiet"] if sound and quiet != "keep" else []
        if still:
            loud = [b for b in grid if not _inside(still, b)]
            grid = sorted(set(loud) | {b for b in bars if _inside(still, b)}) if quiet == "bar" else loud
        if sound and hits > 0:
            near = min(0.2, period * 0.3)   # closer to a change on the grid it would look like a stumble
            free = [(s, t) for t, s in sound["hits"] if _far(grid, t, near) and not _inside(still, t)]
            grid = sorted(grid + [t for _, t in sorted(free, reverse=True)[:round(min(hits, 1.0) * 4 * max(len(bars), 1))]])
        self.times = grid
        self.first = beats[0]; self.last = sound["duration"] if sound else beats[-1] + period

    def at(self, t, rate):
        """(number of the pose, when it began) at song time t; the numbers grow by one with every change."""
        if t < self.first - 1e-6:
            i = math.floor((t - self.first) * rate + 1e-6)
            return i + bool(self.times and self.times[0] <= self.first + 1e-6), self.first + i / rate
        i = bisect.bisect_right(self.times, min(t, self.last) + 1e-6)
        if t > self.last:
            k = math.floor((t - self.last) * rate + 1e-6)
            if k > 0 or i == 0: return i + k, self.last + k / rate
        return i, self.times[i - 1] if i else self.first

    def after(self, t, rate):
        """When the pose changes next after song time t."""
        if t < self.first - 1e-6: return min(self.first, self.first + (math.floor((t - self.first) * rate + 1e-6) + 1) / rate)
        i = bisect.bisect_right(self.times, t + 1e-6)
        if i < len(self.times) and self.times[i] <= self.last: return self.times[i]
        return self.last + (max(math.floor((t - self.last) * rate + 1e-6), 0) + 1) / rate


def _inside(parts, t): return any(a <= t < b for a, b in parts)


def _far(grid, t, near):
    i = bisect.bisect_left(grid, t)
    return all(abs(g - t) > near for g in grid[max(i - 1, 0):i + 1])


def held(spec):
    """Whether the layer has a Timing of its own: on the beat, poses chosen by hand, or less than one a second."""
    slow = isinstance(spec.get("poses"), (int, float)) and 0 < spec["poses"] < 1
    return isinstance(spec.get("pose_beats"), dict) or slow and (spec["type"] == "video" or bool(spec.get("figures")))


class Timing:
    """When one layer changes its pose. `start` is the layer's start in scene time."""
    def __init__(self, spec, clock, start):
        o = spec.get("pose_beats") or {}; self.even = not isinstance(spec.get("pose_beats"), dict) or o.get("every") == "even"
        if self.even: clock = None
        self.start, self.rate = start, float(spec.get("poses") or 0) or EVEN
        self.frames = [float(v) for v in o.get("frames") or []]; self.back = spec.get("type") == "video" and spec.get("backwards") is True      # the last pose comes first
        every, quiet = o.get("every", "beat"), o.get("quiet", "bar")
        self.cues = clock.pose_cues(every if every in EVERY else "beat", quiet if quiet in QUIET else "bar",
                                    float(o.get("hits") or 0)) if clock else None
        self.clock = clock
        self.zero = self.cues.at(start - self.offset, self.rate)[0] if self.cues else 0

    @property
    def offset(self): return self.clock.offset if self.clock else 0.0      # asked for each time: the clock of a panel moves (motion/route.py)

    def at(self, t):
        """(number of the pose from the layer's start, scene time when it began)."""
        t = max(t, self.start)
        if self.cues is None:
            i = math.floor((t - self.start) * self.rate + 1e-6); return i, self.start + i / self.rate
        i, t0 = self.cues.at(t - self.offset, self.rate)
        return i - self.zero, max(t0 + self.offset, self.start)

    def after(self, t):
        """Scene time of the first change after t."""
        t = max(t, self.start)
        if self.cues is None: return self.start + (math.floor((t - self.start) * self.rate + 1e-6) + 1) / self.rate
        return self.cues.after(t - self.offset, self.rate) + self.offset

    def moment(self, i, end="loop"):
        """The place in the clip of pose i, by the layer's `end`; None = the poses are over (end: hide)."""
        i = self.number(i, len(self.frames), end)
        return None if i is None else self.frames[i]

    def number(self, i, n, end="loop"):
        """Which of n poses is the i-th one played, None = they are over."""
        i = turn(i, n, end); return n - 1 - i if self.back and i is not None else i


def turn(i, n, end="loop"):
    """Which of n poses is the i-th one played, by the layer's `end`; None = they are over (end: hide)."""
    if i < n: return i
    if end == "hide": return None
    if end == "hold": return n - 1
    if end == "bounce" and n > 1: i %= 2 * n - 2; return i if i < n else 2 * n - 2 - i
    return i % n


# ---------- finding the poses in a clip ----------

LOOKS = 260   # frames looked at, at most


def propose(source, count):
    """`count` moments (seconds of the clip) with clear poses that differ from their neighbours, in the clip's order and
    evenly spread over it, so the movement keeps its tempo. source: a VideoSource (its from / to and cutout are used)."""
    import cv2
    from .video import on_gray
    clip, fps = source.clip, source.clip.info["fps"]
    a = int(round(source.a * fps)); b = min(max(a + 1, int(round(source.b * fps))), clip.count)
    ids = list(range(a, b, max(1, math.ceil((b - a) / LOOKS)))); count = max(1, min(int(count), len(ids)))
    size = (240, max(2, round(240 * source.h / source.w)))
    figure = source.outline[0] == "auto"
    small, masks_, sharp, crumbs, area = [], [], [], [], []
    for i in ids:
        p = np.asarray(on_gray(source.picture(i)).convert("L"))
        g = cv2.resize(p, size, interpolation=cv2.INTER_AREA).astype(np.float32)
        m = np.ones(g.shape, np.uint8)
        if figure: m = (np.asarray(source.mask(i).resize(size)) > 127).astype(np.uint8)
        if not m.any(): m[:] = 0
        inner = cv2.erode(m, np.ones((5, 5), np.uint8)) > 0
        sharp.append(float(np.abs(cv2.Laplacian(g, cv2.CV_32F))[inner].mean()) if inner.any() else 0.0)
        parts = sorted(cv2.connectedComponentsWithStats(m)[2][1:, 4].tolist(), reverse=True)
        crumbs.append(sum(parts[1:]) / parts[0] if parts else 1.0); area.append(float(m.mean()))
        small.append(np.where(m > 0, g, 255.0)[::2, ::2]); masks_.append(m[::2, ::2] > 0)
    n = len(ids)
    def far(i, j): return float(np.abs(small[i] - small[j]).sum() / 255 / max((masks_[i] | masks_[j]).sum(), 1))
    def z(v): v = np.asarray(v); return (v - v.mean()) / (v.std() + 1e-9)
    moving = [(far(i, max(i - 1, 0)) + far(i, min(i + 1, n - 1))) / 2 for i in range(n)]
    usual = np.array([np.median(area[max(0, i - 8):i + 9]) for i in range(n)])   # a lost arm or a stranger joined to the figure
    good = 0.5 * z(sharp) - 0.7 * z(moving) - 6 * np.asarray(crumbs) - 12 * np.abs(np.asarray(area) / (usual + 1e-9) - 1)
    cuts = [round(k * n / count) for k in range(count + 1)]; best = {i: (good[i], [i]) for i in range(cuts[0], cuts[1])}
    for k in range(1, count):
        new = {}
        for j in range(cuts[k], cuts[k + 1]):
            s, p = max(((s + 9 * far(i, j), p) for i, (s, p) in best.items()), key=lambda v: v[0])
            new[j] = (s + good[j], p + [j])
        best = new
    return [round((ids[i] + 0.25) / fps, 3) for i in max(best.values(), key=lambda v: v[0])[1]]


def how_many(source, clock, every="beat", rate=EVEN):
    """Poses for a clip so that it keeps its tempo at this rhythm."""
    period = clock.beat_period() if clock else 0.5
    step = 1 / rate if every == "even" else period * {"half": 0.5, "two": 2, "bar": 4}.get(every, 1)
    return min(max(round((source.b - source.a) / max(source.speed, 0.05) / step), 3), 24)


def thumbs(source, times, folder, height=150):
    """Small pictures of poses as the layer shows them: paths of png files, in the order of `times`."""
    os.makedirs(folder, exist_ok=True); out = []
    boxes = [(im := source.still(t)).getbbox() or (0, 0, *im.size) for t in times]
    if not boxes: return out
    box = (min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes))
    for t in times:
        im = source.still(t).crop(box); im = im.resize((max(1, round(im.width * height / im.height)), height))
        p = os.path.join(folder, f"{round(t * 1000)}.png"); im.save(p); out.append(p)
    return out
