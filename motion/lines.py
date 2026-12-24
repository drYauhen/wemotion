"""The lines that divide a page into panels. They know nothing of what lies between them, nor of how a frame is drawn.

    living_frame:              # or panels
      slant: [12, -8]          # degrees, one for every divider, or one number for all: 0 = straight, more than 0 leans like /, less like \\
      neighbors: shrink        # what the others do while a frame is open: shrink, the dividers move and make room, a sliver goes out over the border | under, it lies over them

Between panels that stand one below the other a slanted divider rises to the right when it is more than 0. The rows of a page follow the
slanted lines around them. The outer borders of a page are straight. A line keeps its angle when it moves, whatever moves it: an open
frame, the camera. So a part of it may leave the screen, the middle of the side is what stays.

A line is (at, lean): x = at + lean * y for one that stands, y = at + lean * x for one that lies. `sides` are the four lines around a panel:
left, top, right, bottom. Its `box` (x0, y0, x1, y1) says where the middles of the sides are; together with the four leans it is the same."""
import math

MOST = 40.0
SLIVER = 0.2          # a neighbor that keeps less than this part of its length, at its narrow end, is no frame any more
STRAIGHT = (0.0,) * 4


def lean(degrees): return -math.tan(math.radians(min(max(float(degrees), -MOST), MOST))) or 0.0


def leans(o, n):
    """How n dividers lean."""
    v = o.get("slant", 0); num = lambda x: x if isinstance(x, (int, float)) and not isinstance(x, bool) else 0
    v = [num(x) for x in v][:n] if isinstance(v, (list, tuple)) else [num(v)] * n
    return [lean(x) for x in v + [0] * (n - len(v))]


def cross(stands, lies):
    (a, p), (b, q) = stands, lies; x = (a + p * b) / (1 - p * q); return x, b + q * x


def _mid(a, b): return (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
def through(at, across, lean): return at - lean * across, lean                       # the line that is at `at` where the other direction is at `across`
def value(line, across): return line[0] + line[1] * across
def apart(line, d): return line[0] + d * math.hypot(1, line[1]), line[1]            # d px beside it


def box(sides):
    l, u, r, d = sides; x, y = cross(_mid(l, r), _mid(u, d))
    return value(l, y), value(u, x), value(r, y), value(d, x)


def sides(box, leans=STRAIGHT):
    x0, y0, x1, y1 = box; x, y = (x0 + x1) / 2, (y0 + y1) / 2
    return tuple(through(at, c, k) for at, c, k in zip(box, (y, x, y, x), leans))


def _corners(box, leans): l, u, r, d = sides(box, leans); return cross(l, u), cross(r, u), cross(r, d), cross(l, d)


def outer(box, leans=STRAIGHT):
    """The straight box around it: what its picture has to fill."""
    if not any(leans): return tuple(box)
    xs, ys = zip(*_corners(box, leans)); return min(xs), min(ys), max(xs), max(ys)


def inner(box, leans=STRAIGHT):
    """A straight box inside of it: where words are whole."""
    if not any(leans): return tuple(box)
    a, b, c, d = _corners(box, leans); x0, y0, x1, y1 = max(a[0], d[0]), max(a[1], b[1]), min(b[0], c[0]), min(d[1], c[1])
    return x0, y0, max(x1, x0 + 1), max(y1, y0 + 1)


def inside(s, by): return tuple(apart(line, d) for line, d in zip(s, (by, by, -by, -by)))


def spaces(gap, slants, far):
    """How wide the space is at every divider, measured along the row. far: from its middle to its ends."""
    return [gap * math.hypot(1, max(map(abs, k))) + abs(k[0] - k[1]) * far for k in slants]


def split(s, down, shares, gap, slants, least=8.0):
    """The sides of every panel between the lines `s`. slants: how the dividers between them lean, one less than there are panels; two numbers
    when its two sides lean differently."""
    slants = [k if isinstance(k, tuple) else (k, k) for k in slants]
    lo, hi = (1, 3) if down else (0, 2); n = len(shares); b = box(s); mid = (b[0] + b[2]) / 2 if down else (b[1] + b[3]) / 2
    gaps = spaces(gap, slants, (b[2] - b[0] if down else b[3] - b[1]) / 2); a = b[lo]; room = max(b[hi] - a - sum(gaps), n * least); out = []
    for i, w in enumerate(shares):
        one = list(s); e = a + room * w / sum(shares)
        if i: one[lo] = through(round(a), mid, slants[i - 1][1])
        if i < n - 1 or b[hi] < e: one[hi] = through(round(e), mid, slants[i][0] if i < n - 1 else s[hi][1])
        out.append(tuple(one)); a = e + (gaps[i] if i < n - 1 else 0)
    return out


class Row:
    """Panels side by side, or one below the other; `of`: panels or rows again. A panel is any name."""
    def __init__(self, of, down, shares, gap, margin, slants): self.of, self.down, self.shares, self.gap, self.margin, self.slants = of, down, shares, gap, margin, slants

    def names(self): return [n for x in self.of for n in (x.names() if isinstance(x, Row) else [x])]


def share(row, s, want):
    """{panel: its sides} when the panels of `want` {panel: (width, height, x, y)}, what it would like and the middle of its place, are to
    stand side by side between the lines `s`: as large as they like when there is room, else each gets its part of it."""
    if not isinstance(row, Row): return {row: s}
    lo, hi, mid = (1, 3, 0) if row.down else (0, 2, 1)
    def size(x):
        """The same for a row in the row."""
        if not isinstance(x, Row): return want.get(x)
        got = [v for y in x.of if (v := size(y))]
        if not got: return None
        w, h, x0, y0 = zip(*got); return *((max(w), sum(h)) if x.down else (sum(w), max(h))), sum(x0) / len(got), sum(y0) / len(got)
    mine = [(i, x, v) for i, x in enumerate(row.of) if (v := size(x))]; long = [v[1 - mid] for *_, v in mine]; s = inside(s, row.margin); b = box(s); first, last = mine[0][0], mine[-1][0]
    slants = [(row.slants[i], row.slants[j - 1]) for (i, *_), (j, *_) in zip(mine, mine[1:])]; all_ = sum(long) + sum(spaces(row.gap, slants, (b[2 + mid] - b[mid]) / 2))
    if all_ < b[hi] - b[lo]:
        a = min(max(sum(v[3 - mid] for *_, v in mine) / len(mine) - all_ / 2, b[lo]), b[hi] - all_); at = (b[mid] + b[2 + mid]) / 2; s = list(s)
        s[lo], s[hi] = through(a, at, row.slants[first - 1] if first else s[lo][1]), through(a + all_, at, row.slants[last] if last < len(row.of) - 1 else s[hi][1])
    return {n: p for (_, x, _), part in zip(mine, split(tuple(s), row.down, long, row.gap, slants)) for n, p in share(x, part, want).items()}


def lay(row, s, wide=None, border=(True,) * 4):
    """{panel: its sides} between the lines `s`. wide: {panel: sides} of the open ones; the dividers move and the others share what is left.
    Where only a sliver is left at the border of the page (`border`: which of the lines are that), they do not get smaller, they go out over it as they are:
    what is still seen of them has no line along the border."""
    if not isinstance(row, Row): return {row: s}
    wide = wide or {}; s = inside(s, row.margin); parts = split(s, row.down, row.shares, row.gap, row.slants); lo, hi = (1, 3) if row.down else (0, 2); out = {}
    rest = [box(p)[hi] - box(p)[lo] for p in parts]
    held = {i: mine for i, x in enumerate(row.of) if (mine := [wide[n] for n in (x.names() if isinstance(x, Row) else [x]) if n in wide])}
    for i, mine in held.items():      # its lines go with the open one in it
        one = list(parts[i])
        for q, far in ((lo, min), (hi, max)):
            at = [(value(w[q], mid), mid) for w in mine for b in [box(w)] for mid in [(b[0] + b[2]) / 2 if row.down else (b[1] + b[3]) / 2]]; one[q] = through(*far(at), one[q][1])
        parts[i] = tuple(one)
    first = 0
    for i in [*sorted(held), len(row.of)] if held else []:      # those between two open ones
        if i > first:
            one = list(s)
            if first: one[lo] = apart(parts[first - 1][hi], row.gap)
            if i < len(row.of): one[hi] = apart(parts[i][lo], -row.gap)
            b = box(one); need = sum(row.gap * math.hypot(1, k) for k in row.slants[first:i - 1])
            if b[hi] - b[lo] < need and i < len(row.of): one[lo] = one[hi][0] - need, one[hi][1]      # nothing is left: they go out over the border, as far from it as ever
            elif (first == 0 and border[lo]) != (i == len(row.of) and border[hi]):
                ends = [value(one[hi], c) - value(one[lo], c) for c in (b[1 - lo % 2], b[3 - lo % 2])]; long = sum(rest[first:i]) + need
                if min(ends) - need < SLIVER * sum(rest[first:i]):
                    near, far, k = (hi, lo, -1) if first == 0 else (lo, hi, 1)
                    if max(ends) - need < 14: one[near] = one[near][0] + k * long / 2, one[near][1]      # nothing worth seeing: they go all the way
                    one[far] = one[near][0] + k * long, one[near][1]
            parts[first:i] = split(tuple(one), row.down, row.shares[first:i], row.gap, row.slants[first:i - 1], 0.0)
        first = i + 1
    for i, (x, p) in enumerate(zip(row.of, parts)): out.update(lay(x, p, wide, tuple(e and (q != lo or i == 0) and (q != hi or i == len(parts) - 1) for q, e in enumerate(border))))
    return out
