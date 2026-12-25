"""What is heard: one song, or several that take over from each other like the pictures do.

Every slide can have a `music` of its own (motion/slides.py). The rules:
  - a song of its own silences the one around it while the slide is on screen; the outer song runs on unheard and comes back
    where it is by then
  - when a slide takes over with a transition, the sound crosses over during the same time
  - in a carousel only the main screen is heard: the sound crosses over while the next screen comes to the middle
  - of two songs at the same moment the one that started last is heard, as if it lay on top

This is the same as laying pictures over each other: a slide with a song covers the sound under it, by a power from 0 to 1.
The powers at any moment sum up to 1 at most, so nothing gets louder where songs meet."""
import os, subprocess, tempfile
import numpy as np

STEP = 0.005    # s, the grid of the volumes; between its points they are linear, so a hard cut does not click
RATE = 48000


def _inside(layer):
    """The sprite of a slide layer that knows its scene and time."""
    sp = layer.units[0].sprite
    return getattr(sp, "slide", sp)


def _sings(scene):
    return bool(scene.spec.get("music")) or any(l.end is not None and l.spec.get("off") is not True and _sings(_inside(l).scene) for l in scene.layers)


def _rise(layer, ts):
    """How far the slide has taken over from the one before it, 0..1."""
    return np.clip((ts - layer.start) / layer.rise, 0, 1) if layer.rise > 0 else (ts >= layer.start - 1e-6).astype(float)


def heard(scene, ts):
    """([(file, its time, power)], cover) at the moments ts of the scene. `cover`: how much of the sound around it is silenced."""
    left, out, covers = np.ones(len(ts)), [], {}
    order = sorted((i for i, l in enumerate(scene.layers) if l.end is not None and not l.spec.get("_mute") and l.spec.get("off") is not True), key=lambda i: (scene.layers[i].start, i), reverse=True)
    for l in (scene.layers[i] for i in order):
        sp = _inside(l)
        if not _sings(sp.scene): continue
        if sp.times:     # a panel with a clock that stands still at times (motion/route.py): its song is heard while it plays
            tracks, cover, now = [], np.zeros(len(ts)), ts - l.start + sp.zero
            for a, b, own in sp.times.runs():
                on = (now >= a - 1e-6) & (now < b - 1e-6)
                if on.any(): some, c = heard(sp.scene, own + np.maximum(now - a, 0.0)); tracks += [(path, at, w * on) for path, at, w in some]; cover += c * on
        else: tracks, cover = heard(sp.scene, sp.first + np.maximum(ts - l.start + sp.ahead, 0.0))
        covers[id(l)] = cover
        until = max([l.end] + [h.start + h.rise for h in l.heirs])
        p = _rise(l, ts) * (ts < until - 1e-6)
        for h in l.heirs:   # an heir with a song covers this one by itself; without one, this one must fade out
            q = _rise(h, ts); c = q * covers.get(id(h), 0.0)
            p = p * np.where(c < 1 - 1e-9, (1 - q) / np.maximum(1 - c, 1e-9), 1.0)
        out += [(path, at, w * p * left) for path, at, w in tracks]
        left = left * (1 - p * cover)
    if not scene.spec.get("music"): return out, 1 - left
    if scene.audio: out.append((scene.audio[0], ts - scene.audio[1], left))
    return out, np.ones(len(ts))


def source(scene, t0, t1):
    """(ffmpeg input arguments, temporary file to remove) for the sound of [t0, t1), or (None, None) when it is silent."""
    if not _sings(scene): return None, None
    ts = t0 + np.arange(int(np.ceil((t1 - t0) / STEP)) + 1) * STEP
    tracks = [(p, at, w) for p, at, w in heard(scene, ts)[0] if w.max() > 1e-6]
    if not tracks: return None, None
    if len(tracks) == 1 and tracks[0][2].min() > 1 - 1e-9:   # one song all the way: the file itself
        path, at, _ = tracks[0]; d = float(at[0])
        return (["-ss", f"{d:.3f}"] if d >= 0 else ["-itsoffset", f"{-d:.3f}"]) + ["-t", f"{t1 - t0:.3f}", "-i", path], None
    fd, tmp = tempfile.mkstemp(suffix=".f32", prefix="wemotion-sound-")
    with os.fdopen(fd, "wb") as f: f.write(mix(tracks, ts, t1 - t0).tobytes())
    return ["-f", "f32le", "-ar", str(RATE), "-ac", "2", "-i", tmp], tmp


def mix(tracks, ts, seconds):
    """The songs with their volumes in one stereo array."""
    n = round(seconds * RATE); out = np.zeros((n, 2), np.float32); grid = (ts - ts[0]) * RATE
    for path, at, w in tracks:
        on = np.flatnonzero(w > 1e-9); i0, i1 = max(on[0] - 1, 0), min(on[-1] + 1, len(ts) - 1)
        k = on[len(on) // 2]; a = at[k] - (k - i0) * STEP   # the file's time at i0; outside of the slide its clock stands still
        s0, s1 = round(i0 * STEP * RATE), min(round(i1 * STEP * RATE), n)
        skip = max(0, round(-a * RATE))   # the song has not begun yet
        x = _decode(path, max(a, 0.0), (s1 - s0 - skip) / RATE)[:max(s1 - s0 - skip, 0)]
        s = np.arange(s0 + skip, s0 + skip + len(x))
        out[s0 + skip:s0 + skip + len(x)] += x * np.interp(s, grid, np.sqrt(w)).astype(np.float32)[:, None]
    return _tame(out)


def _decode(path, start, seconds):
    if seconds <= 0: return np.zeros((0, 2), np.float32)
    raw = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{start:.6f}", "-t", f"{seconds + 0.01:.6f}", "-i", path, "-ac", "2", "-ar", str(RATE), "-f", "f32le", "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.float32).reshape(-1, 2)


def _tame(x, block=240, near=12):
    """Two loud songs crossing over can go over the top for a moment: those moments are turned down smoothly."""
    n = -(-len(x) // block)
    if not n: return x
    peak = np.abs(x).max(1); peak = np.array([peak[i * block:(i + 1) * block].max() for i in range(n)])
    if peak.max() <= 1: return x
    g = np.where(peak > 1, 0.99 / np.maximum(peak, 1e-9), 1.0)
    pad = np.pad(g, 2 * near, constant_values=1.0)
    low = np.lib.stride_tricks.sliding_window_view(pad, 2 * near + 1).min(1)          # as low as anything near it …
    g = np.convolve(low, np.ones(2 * near + 1) / (2 * near + 1), "valid")             # … then smooth, still low enough at the peak
    return x * np.interp(np.arange(len(x)), (np.arange(n) + 0.5) * block, g).astype(np.float32)[:, None]
