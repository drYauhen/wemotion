"""What is heard: one song, or several that take over from each other like the pictures do.

Every slide can have a `music` of its own (motion/slides.py). The rules:
  - a song of its own silences the one around it while the slide is on screen; the outer song runs on unheard and comes back
    where it is by then
  - when a slide takes over with a transition, the sound crosses over during the same time
  - in a carousel only the main screen is heard: the sound crosses over while the next screen comes to the middle
  - of two songs at the same moment the one that started last is heard, as if it lay on top

This is the same as laying pictures over each other: a slide with a song covers the sound under it, by a power from 0 to 1.
The powers at any moment sum up to 1 at most, so nothing gets louder where songs meet.

Everything else that sounds is simply added to that, a song silences none of it:

    - type: sound                    # a noise, a voice, music that is only there to be heard
      src: assets/door.wav           # any file with sound in it, a clip too
      from: 0.4                      # seconds into the file, `to`, `speed` and `backwards` as for a clip
      end: loop                      # begins again as long as the layer lasts; without it, it is over when the file is
      volume: 0.8                    # 1 = as it is; of a song: `music: {volume: 0.8}`
      fade_in: 0.5                   # s, and `fade_out`; of a song, too: `music: {fade_in: 1, fade_out: 3}`
      sound: false                   # muted, the settings stay

A fade lies at the edge of what is heard: a sound that is trimmed, or goes on after the end of the active zone, fades there. A song has no piece of
its own, its piece is the slide it belongs to: it fades where that slide begins and ends in its place, or the project, or where the file is over.

A clip (type: video) has the same `volume`, `fade_in` and `fade_out`, and is heard only with `sound: true`; it sounds as it is seen: cut, sped up, looped, backwards.
While its speed changes (motion/pace.py) it is silent; one that only stops and goes on is silent while it stands.
`tracks: [{n: 1, sound: false}]` of the project or of a slide mutes a track of the timeline: all layers in it with `track: 1`.
`sound: false` on a slide silences all that is in it, its song too. `clip_sound: false` of the project or of a slide silences the clips in it, at any depth.
The sound of a slide goes with the slide: what stands still is silent, and with a transition the sounds cross over like the pictures."""
import json, os, subprocess, tempfile, wave
from functools import lru_cache
import numpy as np
from . import cache, pace, video

STEP = 0.005    # s, the grid of the volumes; between its points they are linear, so a hard cut does not click
RATE = 48000


def _inside(layer):
    """The sprite of a slide layer that knows its scene and time."""
    sp = layer.units[0].sprite
    return getattr(sp, "slide", sp)


@lru_cache(256)
def _probe(stamp, path):
    r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=codec_type:format=duration", "-of", "json", path], capture_output=True, text=True)
    try: d = json.loads(r.stdout); return float(d["format"]["duration"]) if d["streams"] else None
    except (KeyError, IndexError, ValueError): return None


def probe(path):
    """How long the sound in a file is, None when there is none in it."""
    return _probe(cache.stamp(path), path) if os.path.exists(path) else None


def _loud(scene):
    """The layers on tracks that are not muted."""
    muted = {t.get("n") for t in scene.spec.get("tracks") or [] if isinstance(t, dict) and t.get("sound") is False}
    return [l for l in scene.layers if l.spec.get("track") not in muted] if muted else scene.layers


def _on(layer): return layer.spec.get("off") is not True and not layer.spec.get("_mute") and layer.spec.get("sound") is not False


def _num(v, default): return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else default


def _fades(s, ts, a, b):
    """How loud a sound or a song with these settings is between its silent ends a and b, 0..1."""
    g = np.ones(len(ts))
    for f, d in ((_num(s.get("fade_in"), 0.0), ts - a), (_num(s.get("fade_out"), 0.0), b - ts)):
        if f > 0: g = g * np.clip(d / f, 0, 1)
    return g


def _zone(scene):
    """Where the active zone ends. A slide without one goes on as long as its place shows it."""
    until = scene.spec.get("active_until")
    return float(until) if isinstance(until, (int, float)) else float("inf") if "_inside" in scene.spec else scene.duration


def _piece(layer, sp, scene):
    """(from, to) of what is seen of a slide in its place, in its own time: there its song begins and ends."""
    long = min(layer.end, _zone(scene)) - layer.start
    if not sp.times: a = sp.first + sp.ahead; return a, a + long
    runs = [(own + max(sp.zero - a, 0.0), own + min(b, sp.zero + long) - a) for a, b, own in sp.times.runs() if a < sp.zero + long and b > sp.zero]
    return (min(a for a, _ in runs), max(b for _, b in runs)) if runs else (0.0, 0.0)


def _song_fades(scene, ts, piece):
    """The same for the song of a scene. `_lies` (from the editor): where its piece is when more than that is played; the rest is heard as it is."""
    m = scene.spec["music"]; path, at = scene.audio
    if not any(_num(m.get(k), 0.0) > 0 for k in ("fade_in", "fade_out")): return 1.0
    lies = m.get("_lies"); a, b = lies or piece or (0.0, _zone(scene)); g = _fades(m, ts, max(a, at), min(b, at + (probe(path) or float("inf"))))
    return np.where((ts < a - 1e-6) | (ts > b + 1e-6), 1.0, g) if lies else g


def _rise(layer, ts):
    """How far the slide has taken over from the one before it, 0..1."""
    return np.clip((ts - layer.start) / layer.rise, 0, 1) if layer.rise > 0 else (ts >= layer.start - 1e-6).astype(float)


def _own(layer, scene, ts):
    """(file, its time, how fast it runs, less than 0: backwards, how loud) of a sound or a clip at the moments ts, or None when it says nothing."""
    s = layer.spec; clip = s["type"] == "video"
    if s["type"] not in ("video", "sound") or not _on(layer) or clip and s.get("sound") is not True or not s.get("src"): return None
    way = pace.curve(s.get("speed")); even = pace.steady(way) if way else _num(s.get("speed"), 1.0)
    if even is None: return None
    path = scene.file(s["src"]); whole = probe(path); speed, loud = even, max(_num(s.get("volume"), 1.0), 0.0)
    if not whole or speed <= 0 or loud <= 0: return None
    a = max(_num(s.get("from"), 0.0), 0.0); b = min(max(_num(s.get("to"), whole), 0.0), whole); back = s.get("backwards") is True
    if back and clip: b = min(b, video.probe(path)["duration"])      # it begins with the last picture
    if b <= a: b = whole
    run = pace.Pace(way, a, b, back) if way and b > a else None; once = run.once if run else (b - a) / speed       # s, how long it is heard when it does not begin again
    if once <= 0.01: return None
    t = ts - layer.start; end = (scene.duration if layer.end is None else layer.end) - layer.start; until = max([end + layer.tail] + [h.start + h.rise - layer.start for h in layer.heirs])
    if s.get("end", "loop" if clip else None) == "loop": lap = np.floor((t if not layer.heirs else np.minimum(t, end - 1e-6)) / once + 1e-9)
    else: lap, end, until = 0.0, min(end, once), min(until, once)
    now = t - lap * once; gone = run.at(now) if run else now * speed; at = b - gone if back else a + gone; g = _rise(layer, ts) * (t >= -1e-6) * (t < until - 1e-6) * (at < whole + 1e-6) * (at > -1e-6)
    for x, y in run.stops if run else (): g = g * ((now < x - 1e-6) | (now >= y - 1e-6))
    for h in layer.heirs: g = g * (1 - _rise(h, ts))
    if layer.stands is not None: g = g * (ts < layer.stands - 1e-6)      # it lies over the end of the active zone
    g = np.sqrt(g) * loud * _fades(s, t, 0.0, min(end, _zone(scene) - layer.start))
    return (path, at, -speed if back else speed, g) if g.max() > 1e-6 else None


def heard(scene, ts, clips=True, piece=None):
    """([(file, its time, power)] of the songs, cover, [(file, its time, speed, how loud)] of all the rest) at the moments ts of the scene.
    `cover`: how much of the song around it is silenced. `clips`: whether the clips are heard at all. `piece`: what is seen of the slide this is, see _piece."""
    clips = clips and scene.spec.get("clip_sound") is not False
    layers = _loud(scene); more = [x for l in layers if not l.is_slide and (clips or l.spec["type"] != "video") and (x := _own(l, scene, ts))]
    left, out, covers = np.ones(len(ts)), [], {}
    order = sorted((i for i, l in enumerate(layers) if l.is_slide and _on(l)), key=lambda i: (layers[i].start, i), reverse=True)
    for l in (layers[i] for i in order):
        sp = _inside(l); own_piece = _piece(l, sp, scene)
        if sp.times:     # a panel with a clock that stands still at times (motion/route.py): its song is heard while it plays
            tracks, cover, own_more, now = [], np.zeros(len(ts)), [], ts - l.start + sp.zero
            for a, b, own in sp.times.runs():
                on = (now >= a - 1e-6) & (now < b - 1e-6)
                if on.any(): some, c, rest = heard(sp.scene, own + np.maximum(now - a, 0.0), clips, own_piece); tracks += [(path, at, w * on) for path, at, w in some]; cover += c * on; own_more += [(*x, g * on) for *x, g in rest]
        else: tracks, cover, own_more = heard(sp.scene, sp.first + np.maximum(ts - l.start + sp.ahead, 0.0), clips, own_piece)
        covers[id(l)] = cover
        until = max([l.end] + [h.start + h.rise for h in l.heirs])
        p = _rise(l, ts) * (ts < until - 1e-6)
        if l.stands is not None: p = p * (ts < l.stands - 1e-6)
        if own_more:
            q = p
            for h in l.heirs: q = q * (1 - _rise(h, ts))
            more += [(*x, g * np.sqrt(q)) for *x, g in own_more]
        for h in l.heirs:   # an heir with a song covers this one by itself; without one, this one must fade out
            q = _rise(h, ts); c = q * covers.get(id(h), 0.0)
            p = p * np.where(c < 1 - 1e-9, (1 - q) / np.maximum(1 - c, 1e-9), 1.0)
        out += [(path, at, w * p * left) for path, at, w in tracks]
        left = left * (1 - p * cover)
    if not scene.spec.get("music"): return out, 1 - left, more
    if scene.audio: out.append((scene.audio[0], ts - scene.audio[1], left * (max(_num(scene.spec["music"].get("volume"), 1.0), 0.0) * _song_fades(scene, ts, piece)) ** 2))
    return out, np.ones(len(ts)), more


def _all(scene, t0, t1):
    """(the moments, the songs, the rest) of [t0, t1), without what is silent there."""
    ts = t0 + np.arange(int(np.ceil((t1 - t0) / STEP)) + 1) * STEP; songs, _, more = heard(scene, ts)
    return ts, [(p, at, w) for p, at, w in songs if w.max() > 1e-6], [x for x in more if x[3].max() > 1e-6]


def wav(scene, path):
    """Writes all that is heard in the scene, False when it is silent. Second 0 of the file is second 0 of the scene."""
    ts, tracks, more = _all(scene, 0.0, scene.duration)
    if not tracks and not more: return False
    with wave.open(path, "wb") as f: f.setnchannels(2); f.setsampwidth(2); f.setframerate(RATE); f.writeframes((np.clip(mix(tracks, ts, scene.duration, more), -1, 1) * 32767).astype("<i2").tobytes())
    return True


def source(scene, t0, t1):
    """(ffmpeg input arguments, open file or None) for the sound of [t0, t1), or (None, None) when it is silent.
    The file has no name any more: ffmpeg gets it by its number (`pass_fds`), and it is gone with the last who has it open, also when the render is stopped in the middle."""
    ts, tracks, more = _all(scene, t0, t1)
    if not tracks and not more: return None, None
    if len(tracks) == 1 and not more and abs(tracks[0][2] - 1).max() < 1e-9:   # one song all the way: the file itself
        path, at, _ = tracks[0]; d = float(at[0])
        return (["-ss", f"{d:.3f}"] if d >= 0 else ["-itsoffset", f"{-d:.3f}"]) + ["-t", f"{t1 - t0:.3f}", "-i", path], None
    f = tempfile.TemporaryFile(prefix="wemotion-sound-"); f.write(mix(tracks, ts, t1 - t0, more).tobytes()); f.seek(0)
    return ["-f", "f32le", "-ar", str(RATE), "-ac", "2", "-i", f"/dev/fd/{f.fileno()}"], f


def mix(tracks, ts, seconds, more=()):
    """The songs with their volumes, and all the rest, in one stereo array."""
    n = round(seconds * RATE); out = np.zeros((n, 2), np.float32); grid = (ts - ts[0]) * RATE
    for path, at, w in tracks:
        on = np.flatnonzero(w > 1e-9); i0, i1 = max(on[0] - 1, 0), min(on[-1] + 1, len(ts) - 1)
        k = on[len(on) // 2]; a = at[k] - (k - i0) * STEP   # the file's time at i0; outside of the slide its clock stands still
        s0, s1 = round(i0 * STEP * RATE), min(round(i1 * STEP * RATE), n)
        skip = max(0, round(-a * RATE))   # the song has not begun yet
        x = _decode(path, max(a, 0.0), (s1 - s0 - skip) / RATE)[:max(s1 - s0 - skip, 0)]
        s = np.arange(s0 + skip, s0 + skip + len(x))
        out[s0 + skip:s0 + skip + len(x)] += x * np.interp(s, grid, np.sqrt(w)).astype(np.float32)[:, None]
    for x in more: _add(out, grid, *x)
    return _tame(out)


def _add(out, grid, path, at, speed, g):
    """One sound. It may stop, go on and begin again: every stretch in which its time runs on is laid in by itself, from one piece read once.
    What runs backwards is read forwards and turned around."""
    on = np.flatnonzero(g > 1e-9); back = speed < 0; k = abs(speed); a = max(at[on].min() - (2 * STEP * k if back else 0), 0.0); long = (at[on].max() - a) / k; x = _decode(path, a, long + (0 if back else 2 * STEP), k)
    if back: n = round(long * RATE); x = np.concatenate([x[:n], np.zeros((max(n - len(x), 0), 2), np.float32)])[::-1]; top = a + long * k
    for run in np.split(on, np.flatnonzero((np.diff(on) > 1) | (np.abs(np.diff(at[on]) - speed * STEP) > 1e-6)) + 1):
        i0, i1 = run[0], min(run[-1] + 1, len(g) - 1); s0, s1 = round(i0 * STEP * RATE), min(round(i1 * STEP * RATE), len(out))
        j = max(round((top - at[i0] if back else at[i0] - a) / k * RATE), 0); piece = x[j:j + s1 - s0]; s = np.arange(s0, s0 + len(piece))
        out[s0:s0 + len(piece)] += piece * np.interp(s, grid, g).astype(np.float32)[:, None]


def _decode(path, start, seconds, speed=1.0):
    if seconds <= 0: return np.zeros((0, 2), np.float32)
    faster, left = [], speed                      # one step of the filter goes from half to double
    while abs(left - 1) > 1e-6: k = min(max(left, 0.5), 2.0); faster.append(f"atempo={k:.6f}"); left /= k
    raw = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{start:.6f}", "-t", f"{(seconds + 0.01) * speed:.6f}", "-i", path, "-vn", *(["-af", ",".join(faster)] if faster else []), "-ac", "2", "-ar", str(RATE), "-f", "f32le", "-"],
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
