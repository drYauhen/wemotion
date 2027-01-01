"""The editor shows a moment at once when the frames of its clips are unpacked (motion/video.py). Only tools.serve uses this; a render unpacks as it goes.

`ready`: before a frame is drawn, all that is missing for it is unpacked at the same time, and not clip by clip. `Ahead`: while nobody asks for
anything, the rest of the project is unpacked, first what follows the playhead. ffmpeg works beside, the scene itself is only read between two requests."""
from concurrent.futures import ThreadPoolExecutor, wait
from . import video

STEP = 0.5              # s of the project between two looks at it; a piece of a clip lasts two
LIMIT = 3 * 2 ** 30     # bytes that one run of the editor unpacks ahead: the cache has an end, too (motion/cache.py)


def needs(sc, t):
    """{..: (clip, piece, box)}: what the picture at t is made of and is not unpacked yet. box: None, or the part where the figure has to be found, () = in all of it."""
    from .here import there
    out = {}
    for p in there(sc, t):
        for u in p.layer.units:
            src = getattr(u.sprite, "source", None)
            if not isinstance(src, video.VideoSource): continue
            b = p.layer.beat_poses
            try:
                if b is None: i = src.index(max(p.layer.posed(p.t, u)[0] - p.layer.start, 0.0))
                elif b.frames: m = b.moment(b.at(p.t)[0], src.end); i = None if m is None else min(max(int(m * src.clip.info["fps"] + 1e-4), 0), src.clip.count - 1)
                else: i = src.index(max(b.at(p.t)[1] - p.layer.start, 0.0))
            except (ValueError, IndexError, ZeroDivisionError): continue
            if i is None: continue
            c = min(max(i, 0), src.clip.count - 1) // src.clip.per
            box = (src.box or ()) if src.cut and src.outline[0] == "auto" and not src.clip.alpha else None
            if not src.clip.has(c, box): out[src.clip.dir, c, box] = src.clip, c, box
    return out


def ready(sc, t, pool):
    todo = needs(sc, t)
    if len(todo) > 1: wait([pool.submit(_make, *x) for x in todo.values()])


def _make(clip, c, box, calm=False):
    try: clip.unpack(c, box, calm)
    except (OSError, RuntimeError): pass      # who needs it tries again and says what is wrong


class Ahead:
    """`step()` does a little and says whether there is more to do; `go(scene, t)` begins anew from there."""
    def __init__(self): self.pool, self.run, self.jobs, self.left, self.of = ThreadPoolExecutor(2), None, [], LIMIT, None

    def go(self, sc, t):
        if self.of is not sc or abs(t - self.at) > 1: self.of, self.at, self.run = sc, t, self._look(sc, t)

    def stop(self): self.of = self.run = None

    def _look(self, sc, t):
        n = int(sc.duration / STEP) + 1; a = min(max(int(t / STEP), 0), n - 1)
        for k in (*range(a, n), *reversed(range(a))): yield needs(sc, min(k * STEP, sc.duration - 1e-3))

    def step(self):
        self.jobs = [j for j in self.jobs if not j.done()]
        if self.run is None or self.left <= 0: return False
        if len(self.jobs) >= 2: return True      # no more than these wait when the playhead goes somewhere else
        try: todo = next(self.run)
        except StopIteration: self.run = None; return False
        self.jobs += [self.pool.submit(self._one, *x) for x in todo.values()]
        return True

    def _one(self, clip, c, box): _make(clip, c, box, True); self.left -= clip.weight(c)
