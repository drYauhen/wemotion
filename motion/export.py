"""Экспорт через FFmpeg: кадры RGBA подаются в один процесс ffmpeg, который пишет сразу несколько форматов."""
import os, subprocess

FORMATS = {
    # ProRes 4444 с альфой: лучший вариант для macOS, CapCut Desktop, Final Cut, Premiere, DaVinci
    "mov": ["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le",
            "-alpha_bits", "16", "-vendor", "apl0", "-q:v", "9"],
    # WebM VP9 с альфой: маленький файл, Blender/браузеры/OBS
    "webm": ["-c:v", "libvpx-vp9", "-pix_fmt", "yuva420p", "-b:v", "0", "-crf", "28",
             "-auto-alt-ref", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4"],
}

def export(scene, out_dir, name, formats, bg="#2B2F3A", progress=None):
    os.makedirs(out_dir, exist_ok=True)
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba",
           "-s", f"{scene.w}x{scene.h}", "-r", str(scene.fps), "-i", "-"]
    outputs = []
    for f in formats:
        if f in FORMATS:
            p = os.path.join(out_dir, f"{name}.{f}"); cmd += ["-map", "0:v", *FORMATS[f], p]; outputs.append(p)
        elif f == "png":
            d = os.path.join(out_dir, f"{name}_png"); os.makedirs(d, exist_ok=True)
            cmd += ["-map", "0:v", "-c:v", "png", os.path.join(d, "frame_%05d.png")]; outputs.append(d + "/")
        elif f == "preview":
            # превью без альфы: клип поверх цветного фона, чтобы посмотреть в любом плеере
            p = os.path.join(out_dir, f"{name}_preview.mp4")
            cmd += ["-filter_complex",
                    f"color=c={bg}:s={scene.w}x{scene.h}:r={scene.fps}[bg];[bg][0:v]overlay=shortest=1:format=auto,format=yuv420p[pv]",
                    "-map", "[pv]", "-c:v", "libx264", "-crf", "20", "-movflags", "+faststart", p]
            outputs.append(p)
        else:
            raise ValueError(f"Неизвестный формат {f}")
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
    for i in range(scene.frames):
        proc.stdin.write(scene.render(i / scene.fps).tobytes())
        if progress and (i % 5 == 0 or i == scene.frames - 1): progress(i + 1, scene.frames)
    proc.stdin.close()
    if proc.wait() != 0: raise RuntimeError("ffmpeg завершился с ошибкой")
    return outputs
