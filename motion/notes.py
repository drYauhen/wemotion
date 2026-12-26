"""What was noted about a picture or a clip when it was made: spoiled seconds, what to hide, what it is for.

It lies inside the file as JSON: in the comment of a video ({"wesang": 1, "note": ...}, written by PinShell), in the `wesang` text of a PNG. Only read here."""
import json, os, subprocess
from functools import lru_cache
from . import cache

VIDEO = (".mp4", ".mov", ".m4v", ".mkv", ".webm")
SAY = (("note", "note"), ("notes", "note"), ("description", "description"), ("alt_text", "what is in it"), ("role", "role"))


@lru_cache(256)
def _read(stamp, path):
    try:
        if path.lower().endswith(VIDEO):
            r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format_tags=comment", "-of", "json", path], capture_output=True, text=True)
            tags = {k.lower(): v for k, v in json.loads(r.stdout).get("format", {}).get("tags", {}).items()}
            d = json.loads(tags.get("comment", "null"))
            if not isinstance(d, dict) or "wesang" not in d: return ""
        elif path.lower().endswith(".png"):
            from PIL import Image
            with Image.open(path) as im: d = json.loads(im.text.get("wesang", "null"))
            if not isinstance(d, dict): return ""
        else: return ""
        return "\n".join(f"{name}: {d[k].strip()}" for k, name in SAY if isinstance(d.get(k), str) and d[k].strip())
    except (OSError, ValueError, SyntaxError): return ""


def read(path):
    """Lines like "note: 0-4 s: morphing, don't use", "" when there is nothing."""
    try: return _read(cache.stamp(path), path)
    except OSError: return ""
