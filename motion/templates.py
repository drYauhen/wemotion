"""Templates: a saved slide with empty places, put into a project and bound to its song.

A template is a folder with a scene.yaml that has one slide in it. Where it lies says whose it is:
- motion/templates/<name>/ is a part of the program, like its code. Nobody renames, changes or throws it away from the app, a person gets a copy (`own`). Whoever changes the
  form of a scene or a setting brings these along in the same change; tests/test_ready.py draws every one of them, in every style.
- <library>/Templates/<name>/ belongs to the person (saved in the app, app/Sources/WeMotion/Templates.swift).
Its pictures: `thumb.png`, and for a style `thumb <style>.png`. What it makes is an ordinary slide, without a link back. A web page in a template goes into the project with it;
a ready one names it where it lies in the program, `page: {folder: ../../pages/Paper World/paper-world}`, so there is one of it.

A thing that several ready templates use, a drawing, lies once in motion/drawings and is named the same way, `src: ../../drawings/Paper Cutout/sun.svg`; it is copied into the project, too.
Templates of one family have `group: Scenery` and, when their drawings exist in one style only, `drawn: Paper Cutout`. The slide of such a one has `colors` of its own (motion/palette.py), and `colors <set>.jpg` beside it show it in the ready sets.

`template` stands only in a template and is gone from the slide it makes:

    template: {about: ..., suits: ..., beats: 8, style: Color Bands}      # on its slide: what happens, when to take it, how long without a song, the usual style
    template: {word: 3, beat: 2}                                          # on a layer: it comes with the third word that is sung, without words on beat 2 (0 = the first)
    template: {title: true, beat: 0}                                      # on a text: the title of the song is written there, or the `text` that is asked for, as large as its place
    template: {words: 3, upper: true}                                     # on a text: the model for what is sung. One text for up to three words, each comes when it is sung

A place of a person, `place: {name: Heroine, size: [900, 1290], fit: figure}`: the figure in the picture or clip is found and made as high as the
place, standing on its lower side; it is not the whole file that is fitted. When the clip cuts the head off, the words are moved over the cut.
`fit: cover`: the file fills the place also when it is cut out by an outline. `place: {with: Outside}` is no place of its own: it gets the file that `Outside` gets,
the same people once more, in front of something."""
import copy, glob, math, os, re, shutil, statistics, subprocess, tempfile
import yaml
from . import cache, palette, restyle, words
from .looks import user_dir as looks_dir

BUILTIN = os.path.join(os.path.dirname(__file__), "templates")
LEAD = 0.04      # a word is seen a moment before it is heard
FAST = 0.2       # nobody reads a word that is there for less, it is joined with the next


def user_dir(): return os.path.join(os.path.dirname(looks_dir()), "Templates")


def _in(f): return [os.path.dirname(p) for p in sorted(glob.glob(os.path.join(glob.escape(f), "*", "scene.yaml")))]


def ready(): return {os.path.basename(f): f for f in _in(BUILTIN)}


def folders():
    """{name: folder}. A ready one keeps its name: one of the person's that is called the same, older than the ready one, is listed as `Go, mine`."""
    out = ready()
    for f in _in(user_dir()):
        n = os.path.basename(f); out[next(x for x in (n, f"{n}, mine", *(f"{n}, mine {i}" for i in range(2, 999))) if x not in out)] = f
    return out


def read(name):
    from .scene import load
    from .slides import refuse_old
    f = folders().get(name)
    if f is None: raise ValueError(f"there is no template “{name}”. There is: " + ", ".join(folders()))
    spec = refuse_old(load(os.path.join(f, "scene.yaml"))); slide = next((l for l in spec.get("layers") or [] if l.get("type") == "slide"), None)
    if slide is None: raise ValueError(f"the template “{name}” has no slide")
    return spec, slide, f


def _all(slide):
    """(layer, the list it lies in) of everything in a slide, a place that is a slide is one thing."""
    for l in list(slide.get("layers") or []):
        yield l, slide["layers"]
        if l.get("type") == "slide" and not isinstance(l.get("place"), dict): yield from _all(l)


def places(slide): return [l for l, _ in _all(slide) if isinstance(l.get("place"), dict) and l.get("type") not in ("text", "bubble") and not l["place"].get("with")]


def together(slide, name):
    """The layers that show what stands in the place `name`, too."""
    return [l for l, _ in _all(slide) if isinstance(l.get("place"), dict) and l["place"].get("with") == name]


def own(name, to, style=None):
    """A ready template as one of the person's, in the new folder `to`. It gets its usual style: one sees what one changes, and what was changed by hand stays when it is put in, in any style."""
    from .agent import Work
    spec, slide, f = read(name); shutil.copytree(f, to)
    for l, _ in _all(slide):
        if (p := (l.get("page") or {}).get("folder")) and not os.path.isabs(p) and not os.path.realpath(os.path.join(f, p)).startswith(os.path.realpath(f) + os.sep): l["page"]["folder"] = Work._copy_page(os.path.join(f, p), to)
    for l, _ in _all(slide):
        if (p := _outside(l, f)):
            os.makedirs(os.path.join(to, "assets"), exist_ok=True); l["src"] = Work._copy(p, to)
    use = style or (slide.get("template") or {}).get("style")
    if use and any(l.get("role") for l, _ in _all(slide)): restyle.restyle(spec, slide, use)
    with open(os.path.join(to, "scene.yaml"), "w", encoding="utf-8") as o: yaml.safe_dump(spec, o, sort_keys=False, allow_unicode=True, width=160)


def _outside(l, home):
    """The file of a layer that a ready template names outside of its own folder, in the program."""
    p = l.get("src")
    return os.path.normpath(os.path.join(home, p)) if isinstance(p, str) and p.startswith("../") and os.path.isfile(os.path.join(home, p)) else None


def _called(l): return str(l["place"].get("name") or l.get("name") or l["type"])


def timed(slide):
    """It has a timing of its own, by words or beats. A slide that somebody saved in the app has none: it keeps its length."""
    return bool(slide.get("template")) or any(l.get("template") for l, _ in _all(slide))


def listing():
    """What an agent or the app needs to choose one."""
    out = []
    for name in folders():
        try: spec, slide, f = read(name)
        except (ValueError, OSError, yaml.YAMLError): continue
        o = slide.get("template") or {}; roles = any(l.get("role") for l, _ in _all(slide)); thumbs = {s: p for s in restyle.files() if os.path.exists(p := os.path.join(f, f"thumb {s}.png"))}
        out.append({"name": name, "about": str(o.get("about", "")), "suits": str(o.get("suits", "")), "beats": o.get("beats"), "size": [spec.get("width", 1920), spec.get("height", 1080)],
                    "places": [_called(l) for l in places(slide)], "words": any((l.get("template") or {}).get("words") for l, _ in _all(slide)), "styles": [s for s in restyle.files() if s != restyle.PLAIN] if roles else [],
                    "style": o.get("style"), "group": o.get("group"), "drawn": o.get("drawn"), "colors": slide.get("colors") or None, "color_thumbs": {n: p for n in palette.SETS if os.path.exists(p := os.path.join(f, f"colors {n}.jpg"))}, "timed": timed(slide), "ready": os.path.dirname(f) == BUILTIN, "folder": f, "thumb": p if os.path.exists(p := os.path.join(f, "thumb.png")) else None, "thumbs": thumbs})
    return out


# --- the song around it

def sung(scene):
    """[(line, [(word, start, end, n)])] of the lead voice on the timeline of `scene`; n: which one it is of the same words in such lines (motion/words.py)."""
    song = scene.get("_song") or {}; out = []
    for L in sorted((L for L in song.get("lines") or [] if L.get("start_s") is not None and L.get("kind") != "backing"), key=lambda L: L["start_s"]):
        ws = []
        for x in L.get("words") or []:
            if "start_s" not in x or not words.plain(x.get("text", "")): continue
            same = words.said(song, x["text"], L["text"]); n = next((i + 1 for i, (y, _) in enumerate(same) if y is x), None)
            if n: ws.append((x["text"], x["start_s"], words._over(x), n))
        if ws: out.append((L, ws))
    return out


def lines(scene, line, to_line=None, near=None):
    """The lines a slide is made for: from the one that is meant to `to_line`. One that is sung often: the first after `near`, a second of the scene."""
    every = sung(scene); hit = lambda a, i0: [i for i, (L, _) in enumerate(every) if i >= i0 and words.plain(L["text"]) == words.plain(a)]
    if not every: raise ValueError("no song with words is heard there")
    a = hit(line, 0)
    if not a: raise ValueError(f"no line “{line}” is sung there. `song_words` has them")
    if near is not None: a = [i for i in a if every[i][1][0][1] >= near - 0.5] or a
    if to_line is None: return every, a[0], a[0]
    b = hit(to_line, a[0])
    if not b: raise ValueError(f"no line “{to_line}” is sung after “{line}”")
    return every, a[0], b[0]


def _phrases(ws, most):
    """Words that are shown together: up to `most`, not over a comma or a full stop, and none so short that nobody sees it. [(index in ws, how many)]"""
    out, i = [], 0
    while i < len(ws):
        n = 1
        while n < most and i + n < len(ws) and ws[i + n][4] == ws[i][4]:
            if re.search(r"[,.!?;:]$", ws[i + n - 1][0]) and ws[i + n][1] - ws[i][1] >= FAST: break
            long = sum(len(w[0]) for w in ws[i:i + n + 1])
            if long > 12 and ws[i + n][1] - ws[i][1] >= FAST: break
            n += 1
        out.append((i, n)); i += n
    return out


def fitted(said, box, font, most):
    """The words on one, two or three rows, as large as the box allows: (text, size)."""
    from .graphics import load_font
    f = load_font(font, 200); best = ("\n".join(said), 0)
    for cut in range(1 << (len(said) - 1)):
        rows, row = [], [said[0]]
        for i, w in enumerate(said[1:]):
            if cut >> i & 1: rows.append(row); row = [w]
            else: row.append(w)
        rows = [" ".join(r) for r in [*rows, row]]; size = min(most, box[0] / max(f.getlength(r) for r in rows) * 200, box[1] / (len(rows) * 0.95))
        if size > best[1] + 1: best = ("\n".join(rows), size)
    return best[0], round(best[1])


def _bind(slide, scene, start, ws, length, count):
    """Gives everything in the slide its time. ws: (word, start, end, n, line) on the timeline around; without words by beats."""
    clock = scene.get("_clock"); grid = [b + clock.offset for b in clock._grid()[0]] if clock else []; first = next((i for i, b in enumerate(grid) if b >= start - 0.12), None)
    def beat(k):
        """(mark or None, its second in the slide)"""
        if first is not None and first + k < len(grid): return {"beat": first + k + 1}, grid[first + k] - start
        return None, k * 0.5
    def word(i): w = ws[i]; return {"word": w[0], "line": w[4], "n": w[3], "plus": -LEAD}, w[1] - LEAD - start
    def come(l, at):
        mark, t = at
        if t <= 0.02: l["start"] = 0; return
        l["start"] = round(t, 3)
        if mark: l["pin"] = {"start": mark}
    for l, inside in list(_all(slide)):
        o = l.pop("template", None)
        if not isinstance(o, dict): continue
        if not o.get("words"):
            if o.get("title"):
                said = str(l.get("text") or "").split(); box = (l.pop("place", None) or {}).get("size") or [slide_width(slide) * 0.88, 500]
                l["text"], l["size"] = fitted([w.upper() for w in said] if o.get("upper") else said, box, l.get("font") or "Inter-ExtraBold", float(l.get("size") or 300))
            n = o.get("word"); at = word(n - 1) if n and n <= len(ws) else None
            if at is None or at[1] > length - 0.4: at = beat(o.get("beat", 0))
            come(l, at if at[1] <= length - 0.4 else (None, max(0.0, length * 0.5))); continue
        where = inside.index(l); box = (l.get("place") or {}).get("size") or [slide_width(slide) * 0.88, 500]; most = float(l.get("size") or 300); inside.remove(l)
        if ws: parts = [(word(i), [w[0] for w in ws[i:i + n]]) for i, n in _phrases(ws, int(o["words"]))]
        else:
            said = [p.split() for p in str(l.get("text") or "").split("|") if p.strip()]; parts = [(beat(round(i * count / len(said))), p) for i, p in enumerate(said)]
        for i, (at, said) in enumerate(parts):
            d = copy.deepcopy(l); d.pop("place", None); d["name"] = f"{l.get('name') or 'Words'} {i + 1}"
            said = [re.sub(r"^[^\w]+|[,.;:]+$", "", w) for w in said]; d["text"], d["size"] = fitted([w.upper() for w in said] if o.get("upper") else said, box, l.get("font") or "Inter-ExtraBold", most)
            come(d, at)
            if i + 1 < len(parts):
                mark, t = parts[i + 1][0]; d["duration"] = round(t - d["start"], 3)
                if mark: d.setdefault("pin", {})["end"] = dict(mark)
            inside.insert(where + i, d)


def slide_width(slide): return (slide.get("size") or [1080])[0]


# --- what stands in the places

def is_video(path): return os.path.splitext(path)[1].lower() in (".mp4", ".mov", ".m4v", ".mkv", ".webm", ".avi")


def figure(path, start=0.0, long=None):
    """Where the figure of a picture or a clip is: (left, top, right, bottom) in parts of it, the middle of a few moments of what is shown; None when there is none."""
    from . import masks, video
    from PIL import Image
    if not is_video(path): pics = [path]; tmp = None
    else:
        tmp = tempfile.TemporaryDirectory(); end = video.probe(path)["duration"]; start = min(max(start, 0.0), end * 0.9); end = min(end, start + long) if long else end; pics = []
        for i in range(5):
            p = os.path.join(tmp.name, f"{i}.png"); subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", f"{start + (end - start) * (i + 0.5) / 5:.3f}", "-i", path, "-frames:v", "1", "-vf", "scale=540:-2", p], check=True); pics.append(p)
    boxes = []
    for p in pics:
        with Image.open(p) as im:
            a = im.getchannel("A") if im.mode in ("RGBA", "LA") else None; m = a if a is not None and a.getextrema()[0] < 40 else masks.subject_mask(p)
        if m is None: continue
        b = m.point(lambda v: 255 if v > 127 else 0).getbbox(); boxes.append([b[0] / m.width, b[1] / m.height, b[2] / m.width, b[3] / m.height])
    if tmp: tmp.cleanup()
    return [statistics.median(c) for c in zip(*boxes)] if boxes else None


def file_size(path):
    from . import video
    if is_video(path): p = video.probe(path); return p["width"], p["height"]
    if path.lower().endswith(".svg"):
        from . import svg
        with open(path, encoding="utf-8") as f: return svg.SvgDoc(f.read()).size
    from PIL import Image
    with Image.open(path) as im: return im.size


OF_THE_FILE = ("src", "crop", "from", "to", "figures", "pieces", "animate", "scale", "page")


def fill(l, src, folder, canvas, more=None, long=None):
    """A file into the place `l`. Gives the y of the cut when the head of a figure is cut off, else None. long: how many seconds of it are seen. As in the app (PlaceFit), only `fit: figure` is its own."""
    from . import video
    path = src if os.path.isabs(src) else os.path.join(folder, src); W, H = file_size(path); kind = "video" if is_video(path) else "svg" if path.lower().endswith(".svg") else "image"
    if l.get("type") == "slide":
        d = {"type": kind, "place": {"size": l.get("size") or canvas}, "position": [round(v / 2) for v in l.get("size") or canvas]}; fill(d, src, folder, canvas, more, long); d.pop("place"); l["layers"] = [d]; return None
    for k in OF_THE_FILE: l.pop(k, None)
    l["type"], l["src"] = kind, src; box = l["place"].get("size") or [canvas[0] * 0.4, canvas[1] * 0.4]; cut = None
    if kind == "video": l.setdefault("end", "bounce")
    speed = (more or {}).get("speed"); b = figure(path, float((more or {}).get("from") or 0), long and long * (speed if isinstance(speed, (int, float)) else 1)) if l["place"].get("fit") == "figure" and kind != "svg" else None
    if b:
        cx, cy = l["place"].get("at") or l.get("position") or [canvas[0] / 2, canvas[1] / 2]; l["place"]["at"] = [cx, cy]      # the middle of the place itself: the next figure is measured by it, too
        k = min(box[1] / ((b[3] - b[1]) * H), box[0] * 1.15 / ((b[2] - b[0]) * W)); foot = cy + box[1] / 2 - (0 if b[3] > 0.985 else 40)      # who is cut below stands behind the floor
        l["width"] = round(W * k); l["position"] = [round(cx - ((b[0] + b[2]) / 2 - 0.5) * W * k), round(foot - (b[3] - 0.5) * H * k)]
        if b[1] < 0.012: cut = foot - (b[3] - b[1]) * H * k
    elif l.get("outline") and l["place"].get("fit") != "cover" or kind == "svg": l["width"] = round(min(box[0], box[1] * W / H))
    else:
        have, want = W / H, box[0] / box[1]
        if have > want * 1.005: p = want / have; l["width"] = round(box[0] / p); l["crop"] = [round((1 - p) / 2, 4), 0, round(p, 4), 1]
        else:
            l["width"] = round(box[0])
            if have < want * 0.995: p = have / want; l["crop"] = [0, round((1 - p) / 2, 4), 1, round(p, 4)]
    for k, v in (more or {}).items():
        if k != "src": l[k] = v
    return cut


def words_down(slide, cut):
    """The words over a cut: those that stand higher than it are moved to it."""
    for l, _ in _all(slide):
        if l.get("role") == "word" and l.get("type") == "text" and isinstance(l.get("position"), list) and l["position"][1] < cut + 60: l["position"] = [l["position"][0], round(cut + 60)]


def make(name, spec, folder, bring, slide=(), line=None, to_line=None, start=None, near=None, text=None, style=None, files=None, called=None, colors=None):
    """The slide for a project, and what is to be said about it: (layer, styles its layers name, [remark, ...]).
    slide: the way by numbers to the slide it goes into. line, to_line: made for these lines of the song; without them it begins at `start` and goes by beats.
    text: words when none are sung, `GO GO | GIRL`. files: {place: file or {src, from, speed...}}. bring(file) -> the src for it in the project.
    colors: the name of a ready set, six colors by their roles, or `project`, those of the project around it; without it the ones the template has."""
    from . import music, slides
    if colors is not None:
        if isinstance(colors, str) and colors != "project" and colors not in palette.SETS: raise ValueError(f"there are no colors “{colors}”. There is: project, " + ", ".join(palette.SETS))
        if isinstance(colors, dict) and (wrong := [k for k, v in colors.items() if k not in palette.ROLES or not re.fullmatch(r"#[0-9A-Fa-f]{6}", str(v))]): raise ValueError(f"`colors` has {', '.join(map(str, wrong))}: it takes " + ", ".join(palette.ROLES) + ', each like "#FFAA00"')
    t, made, home = read(name); made = copy.deepcopy(made); own = None if timed(made) else float(made.get("duration") or t.get("duration") or 4); about = made.pop("template", None) or {}; say = []
    if colors == "project": made.pop("colors", None)
    elif colors: made["colors"] = {**(made.get("colors") or {}), **(palette.SETS[colors] if isinstance(colors, str) else colors)}
    if t.get("shared"): raise ValueError("a template with shared slides can only be used in the app")
    sc = {**copy.deepcopy(spec), "_base": folder}; music.tune(sc)
    for i in slide:
        l = slides.settle(sc.get("layers") or [], sc)[0][i]
        if l.get("type") != "slide": raise ValueError("it goes into a slide or into the project")
        sc = slides.inner(l, sc)
    count = int(about.get("beats") or 8); ws, end = [], None
    if line:
        every, a, b = lines(sc, line, to_line, near if near is not None else start); picked = every[a:b + 1]; ws = [(*w, L["text"]) for L, group in picked for w in group]
        first, last = ws[0], ws[-1]; start = max(0.0, first[1] - LEAD); after = every[b + 1][1][0] if b + 1 < len(every) else None; over = max(w[2] for w in ws)
        made["pin"] = {"start": {"word": first[0], "line": first[4], "n": first[3], "plus": -LEAD}}
        if own: end = start + own; made["pin"].pop("end", None)
        elif after and after[1] - over < 1.5: end = after[1] - LEAD; made["pin"]["end"] = {"word": after[0], "line": every[b + 1][0]["text"], "n": after[3], "plus": -LEAD}
        else: end = over + 0.3; made["pin"]["end"] = {"word": last[0], "line": last[4], "n": last[3], "edge": "end", "plus": round(end - last[2], 3)}
        length = end - start
    else:
        start = float(start or 0.0); length = own
        clock = sc.get("_clock"); grid = [b + clock.offset for b in clock._grid()[0]] if clock else []; i = next((i for i, b in enumerate(grid) if b >= start - 0.12), None)
        if not own: length = grid[i + count] - grid[i] if i is not None and i + count < len(grid) else count * 0.5
        if not own and i is not None and abs(grid[i] - start) < 0.12 and i + count < len(grid): start = max(0.0, grid[i]); made["pin"] = {"start": {"beat": i + 1}, "end": {"beat": i + count + 1}}
    names = {l.get("name") for l in sc.get("layers") or []}; called = called or next(n for n in (name, *(f"{name} {i}" for i in range(2, 999))) if n not in names)
    made.update(name=called, start=round(start, 3), duration=round(length, 3)); W, H = t.get("width", 1920), t.get("height", 1080); w, h = sc.get("width", 1920), sc.get("height", 1080)
    if text and not ws:
        for l, _ in _all(made):
            if (l.get("template") or {}).get("words"): l["text"] = text
    for l, _ in _all(made):
        if (l.get("template") or {}).get("title"): l["text"] = " ".join((text or (sc.get("_song") or {}).get("title") or l.get("text") or "").replace("|", " ").split())
    # the style comes first: how large the words can be depends on its font
    use = style or about.get("style")
    if use and any(l.get("role") for l, _ in _all(made)): restyle.restyle({**spec, "layers": [made]}, made, use)
    _bind(made, sc, start, ws, length, count)
    if (W, H) != (w, h):      # made for another screen: whole, as large as it fits
        made.setdefault("size", [W, H]); made["scale"] = round(min(w / W, h / H), 3); made.pop("position", None); say.append(f"It is made for {W}x{H}, the project is {w}x{h}: it stands there whole" + (", smaller" if made["scale"] < 1 else ""))
    free = {_called(l): l for l in places(made)}; cuts = []
    for n, f in (files or {}).items():
        if n not in free: raise ValueError(f"there is no place “{n}”. There is: " + ", ".join(free))
        o = f if isinstance(f, dict) else {"src": f}
        if not o.get("src"): raise ValueError(f"the place “{n}” needs `src`")
        cut = fill(free[n], bring(o["src"]), folder, [W, H], o, length - float(free[n].get("start") or 0))
        for l in together(made, n): fill(l, free[n]["src"], folder, [W, H], o)
        if cut is not None and free[n].get("role") == "figure": cuts.append((n, cut, free[n]))
    big = max(cuts, key=lambda c: c[2]["place"]["size"][1], default=None)
    if big and big[2]["place"]["size"][1] >= max(l["place"].get("size", [0, 0])[1] for l in free.values()): words_down(made, big[1]); say.append(f"The head of “{big[0]}” is cut off in its file, so the words stand over the cut")
    else: big = None
    for c in cuts:
        if c is not big: say.append(f"The head of “{c[0]}” is cut off in its file and nothing covers it: another moment of it (`from`) or another file is better")
    for l in places(made):
        if l.get("src") and not l["src"].startswith("assets/") and os.path.exists(p := os.path.join(home, l["src"])): l["src"] = bring(p)
    for l, _ in _all(made):
        if (p := (l.get("page") or {}).get("folder")) and not os.path.isabs(p) and os.path.isdir(p := os.path.join(home, p)): l["page"]["folder"] = bring(os.path.normpath(p))
    for l, _ in _all(made):
        if (p := _outside(l, home)): l["src"] = bring(p)
    left = [n for n, l in free.items() if not l.get("src") and not l.get("page") and not l.get("layers")]
    if left: say.append("Still empty: " + ", ".join(left))
    if ws and any(l.get("type") == "lyrics" and not l.get("off") for l in sc.get("layers") or []): say.append("The slide around it shows the lyrics, too: these lines are seen twice until they are turned off there")
    return made, t.get("styles") or {}, say
