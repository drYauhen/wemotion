"""The song of a slide or of the whole project: audio reference, song data snapshot (words, lines, sections) and beats.
Everything inside listens to the nearest song above it (motion/slides.py).

scene.yaml:
    music:
      audio: /path/to/song.wav        # referenced, never copied
      song: music/song.json           # snapshot of WeSuno get_word_timing (lines, words, sections)
      beats: music/beats.json         # computed from the audio once, cached by its size + mtime
      offset: 0                       # scene time where the audio starts

Clock.at(t) tells every layer where it is in the song: beat, phase, strong/weak beat, section.
"""
import bisect, json, math, os, subprocess
import numpy as np


class Clock:
    def __init__(self, beats=None, sections=None, offset=0.0, audio=None):
        self.beats = list((beats or {}).get("beat_s", []))
        self.downbeats = set(round(b, 3) for b in (beats or {}).get("downbeat_s", []))
        self.period = (beats or {}).get("period") or (60.0 / beats["bpm"] if beats and beats.get("bpm") else 0.5)
        self.sections = sections or []
        self.offset = offset
        self.audio, self._shared = audio, {}   # shared with the clocks of the slides inside (slides.shift_clock)

    up = None      # the clock this one is `by` seconds away from (slides.shift_clock)

    @property
    def offset(self): return self._offset if self.up is None else self.up.offset - self.by
    @offset.setter
    def offset(self, v): self._offset = v

    def beat(self, t):
        """(index, phase 0..1, strong) of the beat at scene time t; index -1 before the first beat."""
        st = t - self.offset
        if not self.beats: return -1, 0.0, False
        i = bisect.bisect_right(self.beats, st) - 1
        if i < 0: return -1, 0.0, False
        nxt = self.beats[i + 1] if i + 1 < len(self.beats) else self.beats[i] + self.period
        ph = (st - self.beats[i]) / max(nxt - self.beats[i], 1e-6)
        strong = round(self.beats[i], 3) in self.downbeats if self.downbeats else i % 2 == 0
        return i, ph, strong

    @property
    def moves(self): return self.up is not None and (self.lives or self.up.moves)
    lives = False      # it is the clock of a panel that can stand still (motion/route.py)

    def count(self, t):
        """How many beats of the song have gone by at scene time t, with the part of the one that runs; before the first and after the last one they go on evenly. None without beats."""
        beats, _, period = self._grid(); st = t - self.offset
        if len(beats) < 2: return None
        i = bisect.bisect_right(beats, st) - 1
        if i < 0: return (st - beats[0]) / period
        return i + (st - beats[i]) / (max(beats[i + 1] - beats[i], 1e-6) if i + 1 < len(beats) else period)

    def strong_beats(self):
        """Sorted times (song time) of the strong beats: the downbeats, else every other beat."""
        if not hasattr(self, "_strong"):
            self._strong = sorted(b for i, b in enumerate(self.beats)
                                  if (round(b, 3) in self.downbeats if self.downbeats else i % 2 == 0))
        return self._strong

    def since_beat(self, t):
        """Seconds since the last beat (for decaying pulses), and whether it was strong."""
        i, ph, strong = self.beat(t)
        if i < 0: return None, False
        return t - self.offset - self.beats[i], strong

    def _grid(self):
        """(beats, downbeats, period); a project with a song file but without a beats file gets them from the sound."""
        if self.beats or not self.audio: return self.beats, self.downbeats, self.period
        if "grid" not in self._shared:
            d = _beats_of(self.audio)
            self._shared["grid"] = d["beat_s"], set(round(b, 3) for b in d["downbeat_s"]), d["period"]
        return self._shared["grid"]

    def beat_period(self): return self._grid()[2]

    def pose_cues(self, every, quiet, hits):
        """When held poses change (motion/poses.py), in song time, or None without beats."""
        key = (every, quiet, hits)
        if key not in self._shared:
            from . import poses
            beats, down, period = self._grid()
            self._shared[key] = poses.Cues(beats, down, period, poses.listen(self.audio) if self.audio else None, *key) if beats else None
        return self._shared[key]

    def section(self, t):
        st = t - self.offset
        for s in self.sections:
            if s["start_s"] <= st < s["end_s"]: return s
        return None


def load_music(spec, resolve):
    """Read the music block of a scene. Returns (clock, song, warnings)."""
    m = spec.get("music") or {}
    warnings, song, beats = [], None, None
    if m.get("song"):
        p = resolve(m["song"], spec)
        if os.path.exists(p):
            with open(p, encoding="utf-8") as f: song = json.load(f)
        else: warnings.append(f"Missing song data: {m['song']}")
    if m.get("beats"):
        p = resolve(m["beats"], spec)
        if os.path.exists(p):
            with open(p, encoding="utf-8") as f: beats = json.load(f)
        else: warnings.append(f"Missing beats: {m['beats']} (run: python -m motion beats <project>)")
    audio = resolve(m["audio"], spec) if m.get("audio") else None
    if audio and not os.path.exists(audio): audio = None
    if not song and not beats and not audio: return None, None, warnings
    offset = float(m.get("offset", 0.0))
    from .slides import shift_song   # the words follow the offset like the beats do
    return Clock(beats, (song or {}).get("sections"), offset, audio), shift_song(song, -offset), warnings


def tune(spec):
    """Reads the song of a scene that has one of its own, once."""
    if "_clock" in spec or not spec.get("music"): return
    from .scene import resolve
    spec["_clock"], spec["_song"], warns = load_music(spec, resolve); spec["_heard"] = warns


def gaps(song, duration=None, hold=3.0, min_gap=6.0):
    """[(start, end)]: the parts without singing (intro, solos, outro) that last min_gap seconds or more.
    A line is over when its last word ends, at most `hold` seconds after that word starts: aligners stretch
    the last word over the whole solo."""
    out, last = [], 0.0
    for L in sorted((L for L in song.get("lines", []) if L.get("start_s") is not None), key=lambda L: L["start_s"]):
        ws = [w for w in L.get("words", []) if "start_s" in w and "end_s" in w]
        if L["start_s"] - last >= min_gap: out.append((last, L["start_s"]))
        for w in ws or [L]: last = max(last, min(w["end_s"], w["start_s"] + hold))
    end = duration or song.get("duration_s") or last
    if end - last >= min_gap: out.append((last, end))
    return out


# ---------- beat detection (numpy only) ----------

SR, HOP = 11025, 128


def _decode(path):
    """Mono float32 samples at SR, decoded by ffmpeg."""
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(SR), "-f", "f32le", "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.float32)


def onset_envelope(x):
    """Spectral flux, one value per HOP samples."""
    n = 1024; win = np.hanning(n).astype(np.float32)
    frames = np.lib.stride_tricks.sliding_window_view(x, n)[::HOP] * win
    mag = np.log1p(np.abs(np.fft.rfft(frames, axis=1)) * 10)
    flux = np.maximum(np.diff(mag, axis=0), 0).sum(axis=1)
    flux = np.concatenate([[0], flux])
    # remove the slow trend, keep the hits
    k = int(SR / HOP * 0.5)
    trend = np.convolve(flux, np.ones(k) / k, mode="same")
    return np.maximum(flux - trend, 0)


def detect_beats(path, bpm_range=(70, 190)):
    """Constant-tempo beat grid: tempo from the autocorrelation of the onset envelope, phase from the best comb fit.
    Good enough for produced songs (Suno); returns {bpm, period, beat_s, downbeat_s, source}."""
    x = _decode(path); env = onset_envelope(x); fps = SR / HOP
    env = (env - env.mean()) / (env.std() + 1e-9)
    ac = np.correlate(env, env, mode="full")[len(env) - 1:]
    lo, hi = int(fps * 60 / bpm_range[1]), int(fps * 60 / bpm_range[0])
    lags = np.arange(lo, hi)
    # weight towards ~120 BPM a little, to avoid half/double tempo picks
    w = np.exp(-0.5 * (np.log2((60 * fps / lags) / 120.0) / 0.9) ** 2)
    lag = lags[np.argmax(ac[lo:hi] * w)]
    # refine the lag to sub-frame precision (parabola)
    a, b, c = ac[lag - 1], ac[lag], ac[lag + 1]
    lag_f = lag + 0.5 * (a - c) / (a - 2 * b + c + 1e-9)
    period0 = lag_f / fps
    # refine period and phase together over the whole song: a long baseline makes the tempo precise
    times = np.arange(len(env)) / fps

    def comb(period, ph):
        idx = (np.arange(ph, times[-1], period) * fps).astype(int)
        return env[idx].mean()

    def search(periods, step):
        best = (-1e9, period0, 0.0)
        for pr in periods:
            for ph in np.arange(0, pr, step):
                v = comb(pr, ph)
                if v > best[0]: best = (v, pr, ph)
        return best

    _, period, ph = search(np.linspace(period0 * 0.985, period0 * 1.015, 61), 0.004)
    _, period, ph = search(np.linspace(period - 0.0004, period + 0.0004, 41), 0.001)
    best_ph = ph * fps
    t0 = best_ph / fps
    duration = len(x) / SR
    beats = [round(t0 + i * period, 4) for i in range(int((duration - t0) / period) + 1)]
    # downbeats: the bar phase (of 4) with the most energy
    idx = (np.array(beats) * fps).astype(int).clip(0, len(env) - 1)
    bar = max(range(4), key=lambda k: env[idx[k::4]].sum())
    return {"bpm": round(60 / period, 2), "period": round(period, 5), "beat_s": beats,
            "downbeat_s": beats[bar::4], "source": "auto"}


def _beats_of(path):
    """detect_beats, remembered in the cache folder."""
    import hashlib
    from . import cache
    p = os.path.join(cache.folder("sound"), hashlib.sha1((cache.stamp(path) + "|beats").encode()).hexdigest()[:20] + ".json")
    if not os.path.exists(p):
        try: d = detect_beats(path)
        except (ValueError, IndexError): d = {"beat_s": [], "downbeat_s": [], "period": 0.5}   # too short to have a beat
        with open(f"{p}.{os.getpid()}", "w", encoding="utf-8") as f:
            json.dump({**d, "beat_s": [float(b) for b in d["beat_s"]], "downbeat_s": [float(b) for b in d["downbeat_s"]], "period": float(d["period"])}, f)
        os.replace(f"{p}.{os.getpid()}", p)
    with open(p, encoding="utf-8") as f: return json.load(f)


def write_beats(audio, out_path):
    data = detect_beats(audio)
    with open(out_path, "w", encoding="utf-8") as f: json.dump(data, f)
    return data


def import_song(project_dir, word_timing, scene_path=None, name=None):
    """Store a WeSuno get_word_timing answer as a song snapshot, detect beats. Returns the `music:` block for the project
    or for a slide. `name`: a folder of its own in music/, for a project with several songs."""
    rel = "music/" + name if name else "music"
    md = os.path.join(project_dir, rel); os.makedirs(md, exist_ok=True)
    with open(os.path.join(md, "song.json"), "w", encoding="utf-8") as f:
        json.dump(word_timing, f, ensure_ascii=False, indent=1)
    audio = (word_timing.get("audio") or {}).get("path")
    block = {"audio": audio, "song": rel + "/song.json", "offset": 0,
             "source": {"app": "wesuno", "clip_id": word_timing.get("clip_id"),
                        "lyrics_hash": word_timing.get("lyrics_hash"),
                        "audio_sha256": (word_timing.get("audio") or {}).get("sha256")}}
    if audio and os.path.exists(audio):
        write_beats(audio, os.path.join(md, "beats.json")); block["beats"] = rel + "/beats.json"
    return block


def library(folder):
    """The songs of all projects in a library folder: music blocks with absolute paths, one for each sound file."""
    import glob
    from .scene import load
    found = {}
    def look(d, base):
        m = d.get("music")
        if isinstance(m, dict) and m.get("audio") and os.path.exists(p := os.path.join(base, m["audio"])):
            b = {"audio": p, **{k: q for k in ("song", "beats") if m.get(k) and os.path.exists(q := os.path.join(base, m[k]))}}
            if "source" in m: b["source"] = m["source"]
            if p not in found or len(b) > len(found[p]): found[p] = b
        for x in [*(d.get("layers") or []), *(d.get("slides") or []), *(d.get("shared") or {}).values()]:
            if isinstance(x, dict): look(x, base)
    for p in sorted(glob.glob(os.path.join(glob.escape(folder), "*", "scene.yaml"))):
        try: look(load(p), os.path.dirname(p))
        except Exception: continue   # a broken project does not hide the songs of the others
    return sorted(found.values(), key=lambda b: os.path.basename(b["audio"]).lower())


def bring(m, project_dir=None):
    """A music block for a project from one with absolute paths: words and beats are copied into music/<name>/, the sound
    is only referenced. Missing beats are found in the sound."""
    import re, shutil
    out = {k: v for k, v in m.items() if k in ("audio", "song", "beats", "source")}; out["offset"] = 0
    if not project_dir: return out
    stem = os.path.splitext(os.path.basename(m["audio"]))[0].split(" [")[0]
    name = re.sub(r"[^\w-]+", "-", stem.lower()).strip("-") or "song"; rel, n = f"music/{name}", 2
    while os.path.exists(mark := os.path.join(project_dir, rel, "audio.txt")) and open(mark, encoding="utf-8").read() != m["audio"]:
        rel = f"music/{name}-{n}"; n += 1   # another song with the same name
    d = os.path.join(project_dir, rel); os.makedirs(d, exist_ok=True)
    with open(mark, "w", encoding="utf-8") as f: f.write(m["audio"])
    for k in ("song", "beats"):
        to = os.path.join(d, k + ".json")
        if m.get(k) and not (os.path.exists(to) and os.path.samefile(m[k], to)): shutil.copyfile(m[k], to)
        if m.get(k): out[k] = f"{rel}/{k}.json"
    if "beats" not in out:
        with open(os.path.join(d, "beats.json"), "w", encoding="utf-8") as f: json.dump(_beats_of(m["audio"]), f)
        out["beats"] = f"{rel}/beats.json"
    return out
