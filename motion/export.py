"""Export via FFmpeg: RGBA frames are piped into one ffmpeg process that writes several formats at once."""
import os, subprocess, sys
import multiprocessing as mp
from . import sound

# Frames are RGB, a video is not: it is written with the matrix of HD (bt709) and says so. Without the words a player has to guess, and the colors come out a little off.
COLORS = "scale=out_color_matrix=bt709:out_range=tv,setparams=colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv"
FORMATS = {
    # ProRes 4444 with alpha: best for macOS, CapCut Desktop, Final Cut, Premiere, DaVinci
    "mov": ["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le",
            "-alpha_bits", "16", "-vendor", "apl0", "-q:v", "9"],
    # WebM VP9 with alpha: small file, Blender/browsers/OBS
    "webm": ["-c:v", "libvpx-vp9", "-pix_fmt", "yuva420p", "-b:v", "0", "-crf", "28",
             "-auto-alt-ref", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4"],
}


class Broken(RuntimeError):
    """A frame could not be drawn: what trouble.explain says, and the second."""
    def __init__(self, x, t): super().__init__(x, t); self.x, self.t = x, t
    def __str__(self):
        from . import trouble
        return f"{self.t:.2f} s. {trouble.line(self.x)}"


def _tried(scene, t, scale, w, h):
    try: return _frame(scene, t, scale, w, h)
    except Exception as e:
        from . import trouble
        raise Broken(trouble.explain(e, *(getattr(scene, "args", None) or (None, None))), t) from e


_NOW = []       # [ffmpeg, its files] of the export that runs


def give_up():
    """Half a video is none: stops the export that runs and takes its files away. Does no harm when it is done twice."""
    for proc, outputs in _NOW:
        proc.kill(); proc.wait()
        for p in outputs:
            if os.path.isfile(p): os.remove(p)


def export(scene, out_dir, name, formats, bg="#2B2F3A", progress=None, t0=0.0, t1=None, scale=1.0, fps=None):
    """Render [t0, t1) of the scene (default: all of it). scale < 1 and a lower fps make quick drafts.
    The preview mp4 gets the sound of the same range (motion/sound.py)."""
    os.makedirs(out_dir, exist_ok=True)
    fps = fps or scene.fps
    t1 = scene.duration if t1 is None else min(t1, scene.duration)
    t0 = max(0.0, min(t0, t1))
    w, h = max(1, round(scene.w * scale)), max(1, round(scene.h * scale))
    w, h = w + w % 2, h + h % 2   # even sizes for yuv420p
    n = max(1, round((t1 - t0) * fps))
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba",
           "-s", f"{w}x{h}", "-r", str(fps), "-i", "-"]
    audio, mixed = sound.source(scene, t0, t1) if "preview" in formats else (None, None)
    if audio: cmd += audio
    outputs = []
    for f in formats:
        if f in FORMATS:
            p = os.path.join(out_dir, f"{name}.{f}"); cmd += ["-map", "0:v", "-vf", COLORS, *FORMATS[f], p]; outputs.append(p)
        elif f == "png":
            d = os.path.join(out_dir, f"{name}_png"); os.makedirs(d, exist_ok=True)
            cmd += ["-map", "0:v", "-c:v", "png", os.path.join(d, "frame_%05d.png")]; outputs.append(d + "/")
        elif f == "preview":
            # preview without alpha: the clip over a solid background, playable anywhere
            p = os.path.join(out_dir, f"{name}_preview.mp4")
            cmd += ["-filter_complex",
                    f"color=c={bg}:s={w}x{h}:r={fps}[bg];[bg][0:v]overlay=shortest=1:format=rgb,{COLORS},format=yuv420p[pv]",
                    "-map", "[pv]", "-c:v", "libx264", "-crf", "20", "-movflags", "+faststart"]
            if audio: cmd += ["-map", "1:a", "-af", "apad", "-c:a", "aac", "-b:a", "192k", "-t", f"{n / fps:.6f}"]
            cmd.append(p)
            outputs.append(p)
        else:
            raise ValueError(f"Unknown format {f}")
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, pass_fds=[mixed.fileno()] if mixed else ()); _NOW[:] = [(proc, outputs)]
    times = [t0 + i / fps for i in range(n)]
    workers = max(1, (os.cpu_count() or 2) // 2)
    if n < 90 or workers == 1 or not getattr(scene, "args", None):
        frames = (_tried(scene, t, scale, w, h) for t in times)
        pool = None
    else:   # frames are pure functions of t: render them in parallel, in order
        pool = mp.get_context("spawn").Pool(workers, _init_worker, (scene.args,))
        frames = pool.imap(_worker_frame, [(t, scale, w, h) for t in times], chunksize=4)
    try:
        for i, data in enumerate(frames):
            proc.stdin.write(data)
            if progress and (i % 5 == 0 or i == n - 1): progress(i + 1, n)
        proc.stdin.close()
        if proc.wait() != 0: raise RuntimeError("ffmpeg failed")
    except BaseException:
        give_up(); raise
    finally:
        _NOW.clear()
        if pool: pool.terminate()
        if mixed: mixed.close()
    return outputs


def new_sound(scene, old, path, t0=0.0, t1=None):
    """The preview `old` with the sound the scene has now. Its picture is copied, so this takes a second and not minutes."""
    t0 = max(0.0, t0); audio, mixed = sound.source(scene, t0, scene.duration if t1 is None else min(t1, scene.duration))
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-i", old, *(audio or []), "-map", "0:v", "-c:v", "copy", *(["-map", "1:a", "-af", "apad", "-c:a", "aac", "-b:a", "192k", "-shortest"] if audio else []), "-movflags", "+faststart", path]
    try: subprocess.run(cmd, check=True, pass_fds=[mixed.fileno()] if mixed else ())
    finally:
        if mixed: mixed.close()
    return path


def _frame(scene, t, scale, w, h):
    img = scene.render(t, scale=scale)
    if img.size != (w, h):
        from PIL import Image
        pad = Image.new("RGBA", (w, h)); pad.paste(img, (0, 0)); img = pad
    return img.tobytes()


_SCENE = None


def _init_worker(args):
    global _SCENE
    from .scene import Scene
    _SCENE = Scene(*args)
    if "cv2" in sys.modules: sys.modules["cv2"].setNumThreads(1)   # the processes already share the cores


def _worker_frame(job):
    return _tried(_SCENE, *job)      # explained here: the way it went through is lost between the processes
