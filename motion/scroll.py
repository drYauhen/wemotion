"""Scrolling lyric lines: the line stands as one giant row of letters and moves through the frame while it is sung, so
new words come in because the row moves, not because they pop up. It is the second way to show a line in the `lyrics`
layer, next to plates; a line that asks for it (`scroll:` in its section or in `lines:`) is drawn here.

    sections: {chorus: {scroll: auto}}     # auto | jump | follow | steady; off (the default) = plates
    lines:    {L10: {scroll: jump}, L12: {scroll: off}}
    scroll_size: 0.57                      # letter size as a part of the frame height (also per section or line)
    scroll_y: 0.52                         # middle of the row, part of the frame height

  jump    the row stands still and jumps to each new word: fast singing, long lines
  follow  the sung word stays near the middle: the row creeps on long notes and hurries on quick words
  steady  one speed for the whole line: calm, for words of even length
  auto    picks one of the three for each line (see suggest)

Lines that follow each other without a pause become one row. Text is read from left to right, so the row moves left.
The row is a pure function of time, so any frame can be drawn alone.
"""
import math
from collections import OrderedDict, deque
from functools import lru_cache
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from . import looks
from .graphics import Sprite, load_font, overhang, rgba
from .rand import rng

MODES = ("jump", "follow", "steady")
SIZE, Y = 0.574, 0.52
FAST = 1.2      # frame widths a second: above this a moving row is a blur, so it jumps
LONG = 8        # words: a line this long jumps too
EVEN = 0.16     # with one steady speed no word may be further from the middle than this part of the frame width
RUSHED = 0.25   # seconds a word: below this the words go by too fast to read at this size
GAP, LINE_GAP = 0.24, 0.62    # space between words and between lines, in letter sizes
JUMP = 0.26     # seconds one jump takes
STEP = 1 / 240


def mode_of(value):
    """The `scroll:` setting -> auto | jump | follow | steady, or None for plates (YAML reads off as False)."""
    if value in (None, False, "", "off", "plates"): return None
    return value if value in MODES else "auto"


def _key(w): return w["start_s"] + min(max(w["end_s"] - w["start_s"], 0.0), 0.36) / 2


def suggest(words, centers, width):
    """The way of scrolling that suits a line: centers = the middle of each word in the row, px."""
    if len(words) < 2: return "follow"
    ks = [_key(w) for w in words]
    if len(words) >= LONG or (centers[-1] - centers[0]) / max(ks[-1] - ks[0], 0.05) > FAST * width: return "jump"
    off = max(abs(c - np.interp(k, (ks[0], ks[-1]), (centers[0], centers[-1]))) for k, c in zip(ks, centers))
    return "steady" if off <= EVEN * width else "follow"


def rushed(words):
    return len(words) > 1 and (words[-1]["start_s"] - words[0]["start_s"]) / (len(words) - 1) < RUSHED


# ---------- letters ----------

def _lum(c): return 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2]


def recipe(look):
    """How the look draws a row: its `scroll: {font, color, key, line}`, or taken from its palette and plates
    (color = body letters, key = key words, line = the dark edge around them)."""
    r = dict(look.get("scroll") or {})
    pal = {k: rgba(v) for k, v in (look.get("palette") or {}).items()} or {"#FFFFFF": rgba("#FFFFFF"), "#000000": rgba("#000000")}
    r.setdefault("font", "hero" if "hero" in (look.get("fonts") or {}) else "body")
    r.setdefault("color", max(pal, key=lambda k: _lum(pal[k])))
    r.setdefault("line", min(pal, key=lambda k: _lum(pal[k])))
    if "key" not in r:
        fill = look["plates"].get(look["roles"][looks.base_role(look, "hero")].get("plate"), {}).get("fill", "pair")
        r["key"] = fill if fill != "pair" else max(pal, key=lambda k: max(pal[k][:3]) - min(pal[k][:3]))
    return r


def letter_color(look, p, over=None):
    """RGBA of one word: set by hand (words: {id: {bg}}), else by its role."""
    if (over or {}).get("bg"): return looks.color(look, over["bg"])
    r = recipe(look)
    if not p["hero"]: return looks.color(look, r["color"])
    fill = look["plates"].get(look["roles"][looks.base_role(look, p["role"])].get("plate"), {}).get("fill", "pair")
    c = looks.color(look, fill if fill != "pair" else r["key"])
    return c if _lum(c) - _lum(looks.color(look, r["line"])) > 40 else looks.color(look, r["key"])   # dark on dark


def _font(look, size):
    names = (look.get("fonts") or {}).get(recipe(look)["font"], ["Arial Black"])
    return load_font(looks.font_name((names,) if isinstance(names, str) else tuple(names)), size)


def measure(look, lines, W, H, c, s):
    """(letter size, [[(x0, x1) of each word] of each line]) of lines set in one row."""
    texts = [w["text"] for L in lines for w in L["words"]]
    size = max(8, round(float(c.get("scroll_size", s.get("scroll_size", SIZE))) * H))
    wide = max(_font(look, size).getlength(x) for x in texts)
    if wide > 0.92 * W: size = max(8, int(size * 0.92 * W / wide))     # the longest word must fit the frame
    f = _font(look, size); x, out = 0.0, []
    for i, L in enumerate(lines):
        row = []
        if i: x += size * LINE_GAP
        for j, w in enumerate(L["words"]):
            if j: x += size * GAP
            n = f.getlength(w["text"]); row.append((x, x + n)); x += n
        out.append(row)
    return size, out


BLUR = 12   # px, step of the prepared motion blurs


class _Faces:
    """Drawn words (letters, edge, motion blur) of the whole song share one small store: they are big."""
    def __init__(self, room=24): self.room, self.d = room, OrderedDict()

    def get(self, key):
        if key in self.d: self.d.move_to_end(key); return self.d[key]
        self.d[key] = img = self.draw(*key)
        while len(self.d) > self.room: self.d.popitem(last=False)
        return img

    def draw(self, font, text, size, fill, line, rot, blur):
        if blur:
            img = self.get((font, text, size, fill, line, rot, 0))
            return img.convert("RGBa").filter(ImageFilter.BoxBlur((blur / 2, 0))).convert("RGBA")
        w, h, pad = face_size(font, text, size)
        img = Image.new("RGBA", (w, h)); d = ImageDraw.Draw(img); f = load_font(font, size)
        edge = max(1, round(size * 0.026)); dx, dy = size * 0.022, size * 0.026
        d.text((pad + dx, h / 2 + dy), text, font=f, anchor="lm", fill=line, stroke_width=edge, stroke_fill=line)
        d.text((pad, h / 2), text, font=f, anchor="lm", fill=fill, stroke_width=edge, stroke_fill=line)
        return img.rotate(rot, resample=Image.BICUBIC)


FACES = _Faces()


@lru_cache(4096)
def face_size(font, text, size):
    f = load_font(font, size); pad = round(size * 0.13) + 4 + overhang(f, text) + 3 * BLUR      # its edge, letters that lean out of their space, its motion blur
    return math.ceil(f.getlength(text)) + 2 * pad, max(math.ceil(size * 1.5), sum(f.getmetrics()) + 2 * math.ceil(size * 0.1)), pad


class Word(Sprite):
    """One word of a row. `at` puts it where the row stands at that moment, blurred along the way when it is fast."""
    _recent = deque()

    def __init__(self, face, size, row, x, center):
        self.face, self.size, self.row, self.x = face, size, row, x
        self.blur = 0; self.pivot = (size[0] / 2, size[1] / 2); self.pos = center; self.center = center

    @property
    def img(self): return FACES.get(self.face + (self.blur,))

    def at(self, t, rest=False):
        x = self.row(t); v = 0 if rest else abs(self.row(t + 1 / 240) - self.row(t - 1 / 240))   # half a shutter of 30 fps
        self.pos = (self.center[0] + self.x - x, self.center[1])
        self.blur = min(int(v / BLUR), 6) * BLUR
        if self in self._recent: return
        self._recent.append(self)
        while len(self._recent) > 12: self._recent.popleft().__dict__.pop("_prep", None)   # prepared copies are big too


# ---------- movement ----------

def _smooth(ts, xs, t):
    """A monotone cubic through the points (never runs back)."""
    ts, xs = np.asarray(ts, float), np.asarray(xs, float)
    if len(ts) < 2: return np.full(len(t), xs[0])
    h = np.diff(ts); d = np.diff(xs) / h; m = np.zeros(len(ts)); m[0], m[-1] = d[0], 0.0
    for i in range(1, len(ts) - 1):
        if d[i - 1] * d[i] > 0:
            a, b = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]; m[i] = (a + b) / (a / d[i - 1] + b / d[i])
    i = np.clip(np.searchsorted(ts, t, side="right") - 1, 0, len(h) - 1); u = np.clip((t - ts[i]) / h[i], 0, 1)
    return ((1 + 2 * u) * (1 - u) ** 2 * xs[i] + u * (1 - u) ** 2 * h[i] * m[i]
            + u * u * (3 - 2 * u) * xs[i + 1] + u * u * (u - 1) * h[i] * m[i + 1])


class Row:
    """Where the row stands: row(t) = the point of it that is in the middle of the frame.
    lines: [(mode, words, [center of each word])], out: when the row flies off, left: its left end."""
    def __init__(self, lines, left, W, out):
        first = lines[0][1][0]["start_s"]
        self.t0, self.out, self.W = first - 0.8, out, W
        t = np.arange(self.t0, max(out, first) + 2 * STEP, STEP)
        x = np.full(len(t), left - W / 2 - 0.03 * W)     # waits outside the right edge
        now = self.t0
        i = 0
        while i < len(lines):
            if lines[i][0] == "jump":
                before = None
                for w, c in zip(lines[i][1], lines[i][2]):
                    land = w["start_s"] + 0.06
                    d = JUMP if before is None else max(min(JUMP, 0.7 * (w["start_s"] - before)), 0.05)   # and rests a moment
                    a = max(land - d, now); before = w["start_s"]; land = max(land, a + 0.05)
                    k = int(np.clip(np.searchsorted(t, a), 0, len(t) - 1)); q = np.clip((t[k:] - a) / (land - a), 0, 1)
                    x[k:] = x[k] + (c - x[k]) * (1 - (1 - q) ** 3); now = land
                i += 1; continue
            ks, xs = [], []
            while i < len(lines) and lines[i][0] != "jump":      # soft lines next to each other are one movement
                mode, ws, cs = lines[i]
                pts = [(_key(w), c) for w, c in zip(ws, cs)]
                for k, c in ([pts[0], pts[-1]] if mode == "steady" and len(pts) > 1 else pts):
                    if not ks or k > ks[-1] + 0.02: ks.append(k); xs.append(c)
                i += 1
            a = max(min(ks[0] - 0.5, max(now, ks[0] - 0.5)), self.t0)
            if a < now: a = min(now, ks[0] - 0.05)
            k = int(np.clip(np.searchsorted(t, a), 0, len(t) - 1))
            y = _smooth([t[k]] + ks, [x[k]] + xs, t[k:])
            tail = t[k:] > ks[-1]; y[tail] = xs[-1] + 0.047 * W * (t[k:][tail] - ks[-1])     # a held last word creeps on
            n = min(61, (len(y) - 1) // 2 * 2 - 1)
            if n > 4:       # softened: a word may stand a little off the middle, the row never jerks
                kr = np.hanning(n + 2)[1:-1]; y = np.convolve(np.pad(y, n // 2, mode="reflect", reflect_type="odd"), kr / kr.sum(), "valid")
            x[k:] = y; now = ks[-1]
        self.t, self.x = t, x

    def __call__(self, t):
        x = float(np.interp(t, self.t, self.x))
        return x + (4.7 * self.W * (t - self.out) ** 2 if t > self.out else 0.0)     # flies off to the left

    def window(self, a, b):
        """(show, gone): when the part a..b of the row can be seen."""
        t = np.arange(self.t0, self.out + 1.2, 1 / 60); x = np.array([self(v) for v in t])
        on = np.flatnonzero((b - x > -self.W / 2) & (a - x < self.W / 2))
        return (float(t[on[0]]) - 0.05, float(t[on[-1]]) + 0.05) if len(on) else (1e9, 1e9)


# ---------- the lyrics layer asks ----------

def plan(s, look, leads, W, H):
    """Give every line that scrolls L["scroll"] (what is asked), L["mode"] (what it does), L["rushed"], and every
    line L["suggest"]; returns the rows: lists of lines that follow each other without a pause."""
    rows = []
    for i, L in enumerate(leads):
        L["scroll"] = mode_of(L["cfg"].get("scroll"))
        _, (xs,) = measure(look, [L], W, H, L["cfg"], s)
        L["suggest"] = suggest(L["words"], [(a + b) / 2 for a, b in xs], W); L["rushed"] = rushed(L["words"])
        if not L["scroll"]: continue
        L["mode"] = L["suggest"] if L["scroll"] == "auto" else L["scroll"]
        p = leads[i - 1] if i else None
        same = lambda k, d: L["cfg"].get(k, s.get(k, d)) == p["cfg"].get(k, s.get(k, d))
        if p and rows and rows[-1][-1] is p and p["out"] >= L["start"] - 0.01 and same("scroll_size", SIZE) and same("scroll_y", Y):
            rows[-1].append(L)
        else: rows.append([L])
    return rows


def build(s, look, row, W, H, seed):
    """Units of one row (a list of lines from plan)."""
    from .scene import Unit
    from .lyrics import _tell
    c = row[0]["cfg"]
    size, xs = measure(look, row, W, H, c, s)
    mv = Row([(L["mode"], L["words"], [(a + b) / 2 for a, b in x]) for L, x in zip(row, xs)], 0.0, W, row[-1]["out"] - 0.05)
    center = (W / 2, float(c.get("scroll_y", s.get("scroll_y", Y))) * H)
    r = recipe(look); names = (look.get("fonts") or {}).get(r["font"], ["Arial Black"])
    font = looks.font_name((names,) if isinstance(names, str) else tuple(names)); line = looks.color(look, r["line"])
    units, over = [], s.get("words") or {}
    for L, x in zip(row, xs):
        for p, (a, b) in zip(L["plan"], x):
            w = p["w"]; fw, fh, pad = face_size(font, w["text"], size)
            face = (font, w["text"], size, letter_color(look, p, over.get(w["id"])), line, round(rng(seed, w["id"], "row").uniform(-1.8, 1.8), 2))
            show, gone = mv.window(a - pad, b + pad)
            sp = Word(face, (fw, fh), mv, a - pad + fw / 2, center)
            u = Unit(sp, 0, {"in": {}, "out": {}}, cues={"show": show, "gone": gone}, uid=w["id"]); out = row[-1]["out"] - 0.05
            _tell(u, L, p["role"], False, **{"in": w["start_s"] + 0.06}, line=w is L["plan"][0]["w"], **({"out": out, "line_out": out} if gone > out else {}))
            units.append(u)
    return units
