"""Print art: one-ink drawings (linocut, woodcut, stencil) that a project colors as it likes.

A file holds two things: brightness = where the light ink is (white) or the dark one (black), alpha = the outline
of the drawing. `tinted()` turns it into a picture in any two colors, so one drawing serves every look.
Names: "wing" finds art/wing.png in the user's looks folder, then the built-in motion/art/; anything with a
file extension is a path (inside the project or absolute) and is used as it is, colors untouched.
"""
import os
from functools import lru_cache
from PIL import Image
from .graphics import rgba

BUILTIN = os.path.join(os.path.dirname(__file__), "art")


def find(name, resolve=None):
    """(path, is print art) of an art name or a file path; path is None when there is no such file."""
    if os.path.splitext(name)[1]:
        p = resolve(name) if resolve else name
        return (p if os.path.exists(p) else None), False
    from .looks import user_dir
    for d in (os.path.join(user_dir(), "art"), BUILTIN):
        p = os.path.join(d, name + ".png")
        if os.path.exists(p): return p, True
    return None, True


@lru_cache(64)
def tinted(path, width, light, dark, flip=False):
    """The drawing at this width: light ink on a dark silhouette (colors as hex). light=None keeps the file's colors."""
    img = Image.open(path).convert("RGBA")
    img = img.resize((max(1, round(width)), max(1, round(img.height * width / img.width))), Image.LANCZOS)
    if flip: img = img.transpose(Image.FLIP_LEFT_RIGHT)
    if light is None: return img
    out = Image.composite(Image.new("RGBA", img.size, rgba(light)), Image.new("RGBA", img.size, rgba(dark)), img.getchannel("R"))
    out.putalpha(img.getchannel("A"))
    return out
