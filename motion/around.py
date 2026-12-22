"""Lyric lines around a figure: the beginning of the line stands on its left, the end on its right, and the figure between
them divides the line. It is the third way to show a line in the `lyrics` layer, next to plates in a row and scrolling lines.

    sections: {chorus: {around: true}}            # or per line; the nearest setting wins over scroll and the other way round
    lines:    {L6: {around: true, break: L6.W4}}  # break = the first word on the right; without it: see find_break
    divider: Dancer                               # the figure: the `name` of a layer next to the lyrics layer
    space: 0.26                                   # free room in the middle, part of the frame width (default: the figure's own)

`divider` and `space` also work per section or line. Without `divider` the room in the middle just stays free, for a
figure that is already in the background picture.

The figure is an ordinary layer. An image, video, svg or shape that divides lines is on screen only with them: it comes with
its own `in` (or a pop) just before the line and leaves with its own `out` when the line is over; lines that follow each
other keep it on screen. A slide has a time of its own, so it stays where it stands on the timeline.
"""
import math
from .graphics import Sprite
from . import looks

SPACE = 0.26        # of the frame width, when no figure says how wide it is
MARGIN = 0.008      # between the figure and the plates, of the frame width
EDGE = 0.036        # free at the frame's edges, of the frame width
TALL = 0.72         # the plates take at most this much of the frame height
GAP = 14
STAY = 1.0          # the figure waits this long for the next line, s
EARLY = 0.35        # it comes this long before the first word, s
LEAVE = 0.32        # a line parts this long before the next one begins, s
MARKS = ",;:.!?—–…"
JOINTS = {"and", "but", "or", "so", "when", "while", "where", "that", "than", "then", "till", "until", "if", "because", "like",
          "with", "without", "at", "in", "on", "to", "for", "from", "by", "through"}


def pick(*layers):
    """Merged settings; `around` and `scroll` exclude each other, the later one wins."""
    out = {}
    for d in layers:
        if not d: continue
        if "scroll" in d and not d.get("around"): out.pop("around", None)
        elif d.get("around"): out.pop("scroll", None)
        out.update(d)
        if d.get("around"): out.pop("scroll", None)
    return out


def marks(words):
    """Numbers of the words that follow a punctuation mark inside the line."""
    out = []
    for i in range(1, len(words)):
        a, b = words[i - 1], words[i]
        # "high—look" was one word of the song: its halves have the ids W3 and W3b
        if a["text"].rstrip("\"'”’)")[-1:] in tuple(MARKS) or (b["id"][-1:].isalpha() and b["id"][:-1] == a["id"].rstrip("abcdefgh")): out.append(i)
    return out


def find_break(words, asked=None):
    """The number of the first word on the right: the one with the id `asked`, else after the punctuation mark nearest to
    the middle, else before a joining word (and, when, at...) near the middle, else the middle."""
    if len(words) < 2: return len(words)
    for i, w in enumerate(words):
        if i and w["id"] == asked: return i
    n = [len(w["text"]) + 1 for w in words]; total = sum(n)
    def off(i): return abs(sum(n[:i]) / total - 0.5)
    places = marks(words) or [i for i in range(1, len(words)) if words[i]["text"].strip(MARKS).lower() in JOINTS and off(i) < 0.2]
    return min(places or range(1, len(words)), key=off)


def on(L): return bool((L.get("cfg") or {}).get("around")) and L.get("sec") != "title"


def leaves(L):
    """When the line parts: a moment before the next one, but the last word is seen first."""
    return max(L["words"][-1]["start_s"] + 0.3, L["out"] - LEAVE)


def visits(leads, s):
    """{figure: [(from, to)]}: when each figure is on screen, layer time."""
    out = {}
    for L in leads:
        name = L["cfg"].get("divider", s.get("divider")) if on(L) else None
        if not name: continue
        v = out.setdefault(str(name), []); a, b = L["start"] - EARLY, L["out"]
        if v and a - v[-1][1] <= STAY: v[-1] = (v[-1][0], b)
        else: v.append((a, b))
    return out


def names(s):
    """Names of the figures a lyrics layer may ask for."""
    places = [s, *(s.get("sections") or {}).values(), *(s.get("lines") or {}).values()]
    return {str(d["divider"]) for d in places if isinstance(d, dict) and d.get("divider")}


def box(layer):
    """[x, y, w, h] of a figure at rest, scene pixels, or None."""
    if layer.end is not None and getattr(layer, "full", False) and layer.spec.get("scale", 1) == 1: return None   # a full-screen slide
    if layer.spec["type"] in ("video", "slide") or layer.spec.get("figures"):
        if layer.frame: return layer.frame
    b = None
    for u in layer.units:
        sp = u.sprite; img = sp.img
        q = img.getchannel("A").getbbox() if img.mode == "RGBA" else (0, 0, *img.size)
        if not q: continue
        x, y = sp.pos[0] - sp.pivot[0], sp.pos[1] - sp.pivot[1]
        q = (q[0] + x, q[1] + y, q[2] + x, q[3] + y)
        b = q if b is None else (min(b[0], q[0]), min(b[1], q[1]), max(b[2], q[2]), max(b[3], q[3]))
    return [b[0], b[1], b[2] - b[0], b[3] - b[1]] if b else None


def _rows(items, room, k, cuts=()):
    """Plates in rows no wider than `room` at size factor k; a new row also begins before the words in `cuts`."""
    rows, row, w = [], [], 0
    for i, it in items:
        if row and (w + it["pw"] * k > room or i in cuts): rows.append(row); row, w = [], 0
        row.append(it); w += it["pw"] * k + GAP
    return rows + [row] if row else rows


def lay(look, L, items, s, W, H, figure=None):
    """Draws the plates again at the size that fills both sides and sets their places. figure: its box."""
    c = L["cfg"]; space = c.get("space", s.get("space")); edge = EDGE * W
    mid = figure[0] + figure[2] / 2 if figure else W / 2
    half = float(space) * W / 2 if space else figure[2] / 2 + MARGIN * W if figure else SPACE * W / 2
    mid = min(max(mid, 0.3 * W), 0.7 * W); half = max(min(half, min(mid, W - mid) - edge - 0.14 * W), 0.0)
    k = L["break"]; numbered = list(enumerate(items)); sides = numbered[:k], numbered[k:]
    rooms = mid - half - edge, W - mid - half - edge
    tall = TALL * H; cuts = set(marks(L["words"]))

    def fit(cuts):
        f = 2.2
        while f > 0.3:
            rs = [_rows(p, r, f, cuts) for p, r in zip(sides, rooms)]
            if all(sum(max(i["ph"] for i in row) * f + GAP for row in rows) <= tall for rows in rs) and \
               all(it["pw"] * f <= r for p, r in zip(sides, rooms) for _, it in p): return f, rs
            f -= 0.04
        return f, rs
    f, rows = fit(())
    if cuts and (better := fit(cuts))[0] >= 0.8 * f: f, rows = better     # phrases stay whole when it costs little size
    for it, p in zip(items, L["plan"]):
        it["img"], it["pv"], (it["pw"], it["ph"]) = looks.plate(look, p["role"], it["w"]["text"], max(8, round(p["size"] * f)), p["pair"])
    high = [sum(max(i["ph"] for i in r) + GAP for r in rs) - GAP for rs in rows]
    at = min(max(H * 0.5, max(high + [0]) / 2 + 0.04 * H), H - max(high + [0]) / 2 - 0.04 * H)
    for side, rs in enumerate(rows):
        y = at - high[side] / 2
        for r in rs:
            rh = max(i["ph"] for i in r); wide = sum(i["pw"] for i in r) + GAP * (len(r) - 1)
            x = mid - half - wide if side == 0 else mid + half
            for it in r: it["x"], it["y"] = x, y + (rh - it["ph"]) / 2; it["side"] = -1 if side == 0 else 1; x += it["pw"] + GAP
            y += rh + GAP
