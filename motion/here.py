"""What is on the picture at a moment, worked out by the program so that an agent need not search for it: `here` and `quick_marks` of the
MCP server, `--here 12.5` and `--marks` after the scene file.

A quick mark is a flag with a number and no name, set by a person who watches and goes on (key M in the app). It lies in the slide that
was open: `quick_marks: [{n: 3, t: 12.4}]`, t in seconds of that slide; the numbers are of the whole project. It can have a comment, `text`.
With `by` (a name) an agent set it, always with a comment: look here, I am not sure about this.

How large a layer is, and what is seen of it, is measured and not calculated: the frame is drawn small with the layer and without it. So
it is right at any depth, under any edge, camera or effect."""
import hashlib, json, os, tempfile, time as clock
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from . import graphics, transitions, trouble

SMALL = 256         # px, the longer side of the pictures that are measured
BEFORE = (0.9, 0.6, 0.3)      # a mark is set a little after what it is about: these seconds before it are shown, too
SOON = 1.0


def marks(spec):
    """[(number, second of the slide it lies in, numbers of layers down to that slide, comment, name of the agent who set it or None)], by number. A linked copy counts once, where it stands first."""
    out, seen = [], set()
    def go(d, way):
        for m in d.get("quick_marks") or []:
            if isinstance(m, dict) and isinstance(m.get("t"), (int, float)): out.append((m.get("n", 0), float(m["t"]), way, m.get("text") or "", m.get("by")))
        for i, l in enumerate(d.get("layers") or []):
            if not isinstance(l, dict) or l.get("type") != "slide": continue
            if l.get("use") is not None:
                if l["use"] in seen: continue
                seen.add(l["use"])
            go(l if l.get("use") is None else (spec.get("shared") or {}).get(l["use"]) or {}, [*way, i])
    go(spec, []); return sorted(out, key=lambda m: m[0])


def reach(sc, way, t):
    """(the slide's own scene, the second of the project when it shows its second t, is that seen there)"""
    ls, s = [], sc
    for i in way:
        l = s.layers[i]
        if not l.is_slide or not l.units: raise ValueError("that way does not lead to a slide")
        ls.append((s, l)); s = l.units[0].sprite.scene
    q, seen = t, True
    for up, l in reversed(ls):
        sp = l.units[0].sprite
        try: at = l.start + sp.when(q); seen = seen and not l.spec.get("off") and up.on_screen(l, at) and abs(sp.time(at - l.start) - q) < 0.1
        except (TypeError, ValueError, IndexError): return s, None, False
        q = at
    return s, q, seen and -1e-6 <= q < sc.duration


# ---------- in words ----------
def sung(sc, t):
    """The part of the song, the line and the word at a second of a scene, or None."""
    song = sc.spec.get("_song") or {}; ls = sorted((l for l in song.get("lines") or [] if l.get("start_s") is not None and l.get("end_s") is not None), key=lambda l: l["start_s"])
    part = next((x.get("name") for x in reversed(song.get("sections") or []) if x.get("start_s") is not None and x["start_s"] <= t < x.get("end_s", 1e9)), None); out = [str(part)] if part else []
    now = next((l for l in reversed(ls) if l["start_s"] <= t < l["end_s"]), None); then = next((l for l in ls if l["start_s"] > t), None)
    if now:
        w = next((w for w in reversed(now.get("words") or []) if "start_s" in w and w["start_s"] <= t), None)
        out.append(f"“{now.get('text', '')}”" + (f", the word “{w['text']}”" if w else ""))
    elif then: out.append(f"nobody sings, “{then.get('text', '')}” comes in {then['start_s'] - t:.1f} s")
    return ": ".join(out) or None


def _moves(sc, l, t):
    """What the layer is doing at this second of its scene."""
    out = []; tr = l.spec.get("transition"); d = transitions.length(tr); x = t - l.start
    if d and 0 <= x < d and (l.is_slide or l.after_whom): out.append(f"IN TRANSITION `{tr['preset']}`, {x / d:.0%} of {d:g} s")
    if l.end is not None and t >= l.end and l.next: out.append("is over, still there under the transition of the next one")
    came = left = False
    ins = [l._in_time(u) for u in l.units if l._anim(u, "in")[0]]; outs = [l._out_time(u) for u in l.units if l._anim(u, "out")[0]]; name = lambda a: f" `{a['preset']}`" if a and a.get("preset") else ""
    if ins:
        ready = max(a + b for a, b in ins); came = True
        if min(a for a, _ in ins) <= t < ready and l.spec["type"] != "lyrics": out.append(f"COMING IN{name(l.anim_in)}, {max(ready - t, 0.1):.1f} s to go")
        elif 0 <= t - ready < SOON: out.append(f"came in{name(l.anim_in)} {t - ready:.1f} s ago")
    if outs and l.spec["type"] != "lyrics":
        goes = min(a for a, _ in outs); left = True
        if t >= goes: out.append(f"GOING OUT{name(l.anim_out)}")
        elif goes - t < SOON: out.append(f"goes out in {goes - t:.1f} s")
    if not came and not d and 0 < l.start and 0 <= x < SOON: out.append(f"has been there for {x:.1f} s")
    if not left and l.end is not None and l.end < sc.duration - 0.01 and 0 <= l.end - t < SOON: out.append(f"is over in {l.end - t:.1f} s")
    if any(isinstance(ks, list) and len(ks) > 1 and ks[0][0] <= x <= ks[-1][0] for k, ks in (l.spec.get("move") or {}).items() if k != "origin"): out.append("on its path (`move`)")
    fx = [str(e.get("effect")) + (f" of {e['part']}" if e.get("part") else "") + (f" when {e['when']}" if e.get("when") not in (None, "always") else "") for e in [*l.fx, *l.part_fx] if e.get("effect") and not e.get("off")]
    if fx: out.append("effects " + ", ".join(dict.fromkeys(fx)))
    return out


# ---------- measured ----------
class Part:
    """A layer that is there: `scene` it lies in, its number there, the slides around it; seen, whole: masks of the frame."""
    def __init__(self, scene, i, t, around): self.scene, self.i, self.t, self.around, self.layer = scene, i, t, around, scene.layers[i]; self.seen = self.whole = None
    @property
    def way(self): return [*(p.i for p in self.around), self.i]


def there(sc, t, around=()):
    """The layers on the screen at t, the uppermost first; those of a slide follow it."""
    for i in reversed(sc.order):
        l = sc.layers[i]
        if l.spec.get("off") or l.spec["type"] in ("sound", "zone") or not l.units or not sc.on_screen(l, t) or l.covered is not None and t >= l.covered: continue
        p = Part(sc, i, t, around); yield p
        if l.is_slide:
            sp = l.units[0].sprite
            if not getattr(sp, "strips", None): yield from there(sp.scene, sp.time(t - l.start), (*around, p))


def measure(sc, t, budget=25.0):
    """(the layers that are there, was there time for all of them)."""
    ps = list(there(sc, t)); k = min(1.0, SMALL / max(sc.w, sc.h)); began = clock.time(); empty = {}
    def shot(off, near):
        was = [(l, l.spec.get("off")) for l in off]
        def forget():
            for p in near:      # a slide that stands still keeps its picture
                sp = p.layer.units[0].sprite
                for s in (sp, getattr(sp, "slide", None)):
                    for a in ("_same", "kept"):
                        if hasattr(s, a): setattr(s, a, None)
        try:
            for l in off: l.spec["off"] = True
            forget()
            with graphics.quick(k): return np.asarray(sc.render(t, scale=k).convert("RGBa"), np.int16)
        finally:
            for l, o in was:
                if o is None: l.spec.pop("off", None)
                else: l.spec["off"] = o
            forget()
    differ = lambda a, b: np.abs(a - b).max(axis=2) > 10
    full = shot([], ())
    for p in ps:
        if clock.time() - began > budget: return ps, False
        if any(a.seen is None or not a.seen.any() for a in p.around): continue      # nothing is seen of the slide it lies in
        p.seen = differ(full, shot([p.layer], p.around))
        others = [x for a in (*p.around, p) for x in a.scene.layers if x is not a.layer]; key = p.way[:-1]
        key = tuple(key)
        if key not in empty: empty[key] = shot([*others, p.layer], p.around)
        p.whole = differ(shot(others, p.around), empty[key])
    return ps, True


def _box(m, sc):
    ys, xs = np.nonzero(m.any(axis=1))[0], np.nonzero(m.any(axis=0))[0]; kx, ky = sc.w / m.shape[1], sc.h / m.shape[0]
    return [round(xs[0] * kx), round(ys[0] * ky), round((xs[-1] + 1 - xs[0]) * kx), round((ys[-1] + 1 - ys[0]) * ky)]


def _names(p):
    """The way to a layer as a tool takes it: names, or a number where a name is not the only one."""
    from .agent import title
    out = []
    for q in (*p.around, p):
        n = title(q.layer.spec); out.append(n if sum(title(l.spec) == n for l in q.scene.layers) == 1 and not n.isdigit() and len(n) <= 40 else q.i)
    return out


def _called(p):
    from .agent import title
    n = _names(p)[-1]; return f"{n} ({title(p.layer.spec)[:40]})" if isinstance(n, int) else json.dumps(n, ensure_ascii=False)


def _size(p, sc, ps):
    if p.seen is None: return ["not measured"]
    a, w = p.seen.mean(), p.whole.mean(); out = [f"{max(a, 0.001):.1%} of the frame" if a < 0.1 else f"{a:.0%} of the frame"]
    if w < 0.0005: return out
    x, y, bw, bh = _box(p.whole, sc); m = p.whole; sides = [n for n, e in (("left", m[:, 0]), ("top", m[0]), ("right", m[:, -1]), ("bottom", m[-1])) if e.any()]
    if len(sides) == 4 and w > 0.98: out.append("fills it")
    else: out.append(f"{bw}x{bh} px, middle at [{round(x + bw / 2)}, {round(y + bh / 2)}]" + (f", goes to the {', '.join(sides)} edge" if sides else ""))
    lost = p.whole & ~p.seen; n = lost.sum()
    if n > 0.12 * p.whole.sum():
        own = {id(p), *map(id, p.around)}; above = [q for q in ps[:ps.index(p)] if q.seen is not None and not q.layer.is_slide and id(q) not in own]
        over = sorted(((c, q) for q in above if (c := (q.seen & lost).sum()) > 0.15 * n), key=lambda c: -c[0])[:3]
        if over: out.append(f"{n / p.whole.sum():.0%} of it is covered by " + ", ".join(_called(q) for _, q in over))
    return out


def near_notes(folder, own):
    """What the person wrote about these seconds (Stars and Notes). own: {names of slides: the second there}."""
    from . import reviews
    out = []
    for n in reviews._notes(reviews.load(folder) or {}) if folder else ():
        t = own.get(tuple(map(str, n.get("slide") or [])))
        if t is not None and n.get("from") is not None and n["from"] - 0.5 <= t <= (n.get("to") if n.get("to") is not None else n["from"]) + 0.5: out.append(f"{reviews.KINDS.get(n.get('kind'), 'note')}: {n['text']}")
    return out


def tell(sc, t, folder=None, where="the project"):
    """What is there at a second of a scene, as text."""
    from .agent import title
    out, troubled = [], None
    try: ps, all_ = measure(sc, t)
    except Exception as e: troubled = trouble.explain(e, *sc.args); ps, all_ = list(there(sc, t)), True
    slides = [p for p in ps if p.layer.is_slide]; most = lambda p: p.seen.mean() if p.seen is not None else 0.0; path = []; own = {(): t}
    for p in slides: own[tuple(title(q.layer.spec) for q in (*p.around, p))] = p.layer.units[0].sprite.time(p.t - p.layer.start)
    while inner := [p for p in slides if list(p.around) == path]: path.append(max(inner, key=most))
    out.append(f"{t:.2f} s of {where}" + (", in " + " > ".join(f"“{title(p.layer.spec)}” at {p.layer.units[0].sprite.time(p.t - p.layer.start):.2f} s" for p in path) if path else ""))
    if troubled: out.append(f"THIS FRAME CANNOT BE DRAWN. {trouble.line(troubled)} ({troubled['what']} at {troubled['trace'][-1]})")
    voice = sung(sc, t) or next((s for p in slides if (s := sung(p.layer.units[0].sprite.scene, p.layer.units[0].sprite.time(p.t - p.layer.start)))), None)
    if voice: out.append(f"song: {voice}")
    for m in sc.spec.get("markers") or []:
        if isinstance(m, dict) and abs(float(m.get("t") or 0) - t) < SOON: out.append(f"marker “{m.get('name')}” at {m['t']:g} s")
    out += [f"the person noted, {x}" for x in near_notes(folder, own)]
    out += [f"an error was met here before: {trouble.line(x)}" for x in trouble.entries(folder) if where == "the project" and x.get("from") is not None and x["from"] - 0.05 <= t <= x["to"] + 0.05 and not troubled] if folder else []
    unseen = [p for p in ps if p.seen is not None and p.seen.mean() < 0.0005]; hidden = {id(p) for p in unseen}; ps_ = [p for p in ps if id(p) not in hidden and not any(id(q) in hidden for q in p.around)]
    out.append("On the picture, the uppermost first: name (the address `at` is the names from the left down to it, or the number), kind, how much of the frame is seen of it, its box in the picture, what it does")
    for p in ps_[:60]:
        s = p.layer.spec; words = " ".join(str(s.get("text") or "").split()) if s["type"] in ("text", "bubble") else ""
        out.append("  " * len(p.around) + "- " + " | ".join([_called(p), s["type"] + (f" “{words[:60]}{'...' if len(words) > 60 else ''}”" if words and words != title(s) else "") + (f", letters {s['size']:g}" if words and isinstance(s.get("size"), (int, float)) else ""),
                                                          *(() if troubled else ["; ".join(_size(p, sc, ps))]), *_moves(p.scene, p.layer, p.t)]))
    if not ps_: out.append("- nothing")
    if len(ps_) > 60: out.append(f"... {len(ps_) - 60} more")
    behind = [p for p in unseen if p.whole is not None and p.whole.mean() >= 0.0005]; far = [p for p in unseen if p not in behind]; say = lambda ps: ", ".join(json.dumps(_names(p), ensure_ascii=False) for p in ps[:12]) + (f" and {len(ps) - 12} more" if len(ps) > 12 else "")
    if behind: out.append("There, but wholly covered: " + say(behind))
    if far: out.append("There by its time, but transparent, empty or outside of the picture: " + say(far))
    if not all_: out.append("It took too long to measure all of them")
    out.append("All settings of one layer: `read_scene` with its `at`")
    return "\n".join(out)


# ---------- pictures ----------
def frame(sc, t, width, bg=None):
    """A frame on the background of the project; one that cannot be drawn is red."""
    k = min(1.0, width / sc.w, 1100 / sc.h); size = (max(1, round(sc.w * k)), max(1, round(sc.h * k)))
    try: f = sc.render(max(0.0, t), scale=k)
    except Exception:
        im = Image.new("RGB", size, "#7A1F1F"); ImageDraw.Draw(im).text((10, 10), "cannot be drawn", "white", ImageFont.load_default(16)); return im
    b = Image.new("RGBA", f.size, bg or sc.spec.get("preview_bg") or "#2B2F3A"); b.alpha_composite(f); return b.convert("RGB")


def sheet(pics, said, cols):
    """Pictures of one size in rows, each with a line of text above it."""
    w, h = pics[0].size; font = ImageFont.load_default(16); im = Image.new("RGB", (cols * (w + 6) - 6, -(-len(pics) // cols) * (h + 26)), "#111")
    for i, (p, s) in enumerate(zip(pics, said)):
        x, y = i % cols * (w + 6), i // cols * (h + 26); im.paste(p, (x, y + 22)); ImageDraw.Draw(im).text((x + 4, y + 1), s, "white", font)
    return im


def kept(folder, n, t):
    """The small picture the app saved when the person set the mark (MarkPictures.swift), or None: a mark that was moved has none."""
    p = os.path.join(folder or "", "marks", f"{n} at {t:.3f} s.jpg"); return p if folder and os.path.exists(p) else None


def numbered(im, n, color="#007AFF"):
    """With the number of the mark in the corner, as on the pictures of the app."""
    im = im.copy(); tall = max(im.size) * 0.09; font = ImageFont.load_default(tall * 0.72); d = ImageDraw.Draw(im); w = max(d.textlength(str(n), font) + tall * 0.5, tall)
    d.rectangle((0, 0, w, tall), color); d.text((w / 2, tall / 2), str(n), "white", font, anchor="mm"); return im


def put_away(folder, name, im):
    """A picture as a file outside of the project, for an agent to show in the chat."""
    d = os.path.join(tempfile.gettempdir(), "WeMotion marks", hashlib.md5(os.path.abspath(folder or "").encode()).hexdigest()[:8]); os.makedirs(d, exist_ok=True)
    p = os.path.join(d, name); im.save(p, quality=88); return p


def small(folder, sc, n, t, at, by=None):
    """(picture, file) of a mark: the one that was kept, or drawn now. `t` in its own slide, `at` in `sc`."""
    if file := kept(folder, n, t):
        try: im = Image.open(file).convert("RGB"); return im, put_away(folder, f"{n}.jpg", im)     # a copy beside the others: not every agent may read the folder of the project
        except OSError: pass
    f = numbered(frame(sc, at, 640 if sc.w >= sc.h else 360), n, "#FF9500" if by else "#007AFF"); return f, put_away(folder, f"{n}.jpg", f)


def thumbs(pics, said, cols):
    """Small pictures with their captions under them."""
    w, h = pics[0].size; font = ImageFont.load_default(15); im = Image.new("RGB", (cols * (w + 10) + 10, -(-len(pics) // cols) * (h + 34) + 10), "#1B1B1E"); d = ImageDraw.Draw(im)
    for i, (p, s) in enumerate(zip(pics, said)):
        x, y = 10 + i % cols * (w + 10), 10 + i // cols * (h + 34); im.paste(p, (x, y)); d.text((x + w / 2, y + h + 4), s, "white", font, anchor="ma")
    return im


def moment(sc, t, called):
    """The frame, and under it small ones of the second before."""
    main = frame(sc, t, 960 if sc.w >= sc.h else 540); ts = [t - b for b in BEFORE if t - b >= 0]
    if not ts: return sheet([main], [called], 1)
    top = sheet([main], [called], 1); row = sheet([frame(sc, q, (main.width - 12) / 3) for q in ts], [f"{t - q:.1f} s before" for q in ts], len(ts))
    im = Image.new("RGB", (max(top.width, row.width), top.height + row.height + 4), "#111"); im.paste(top, (0, 0)); im.paste(row, (0, top.height + 4)); return im


def short(sc, t):
    """One line: what leads there, without measuring."""
    from .agent import title
    try: ps = [p for p in there(sc, t)]
    except Exception as e: return "it cannot be read: " + trouble.line(trouble.explain(e, *sc.args))
    doing = [f"“{title(p.layer.spec)}” {m[0]}" for p in ps if (m := [x for x in _moves(p.scene, p.layer, p.t) if x[:2].isupper()])]
    voice = sung(sc, t); names = [title(p.layer.spec)[:40] for p in ps if not p.layer.is_slide]
    return " | ".join(x for x in (voice and f"song: {voice}", f"{len(names)} layers: " + ", ".join(names[:6]) + (" ..." if len(names) > 6 else ""), "; ".join(doing[:4])) if x)
