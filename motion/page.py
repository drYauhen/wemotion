"""A web page as a clip: an agent writes a page, it is taken picture by picture and stands in the project as an ordinary transparent clip.

    - type: video
      page:
        folder: assets/honey            # the page with all it needs, nothing comes from the internet
        values: {word: SLIME, thick: 0.9}   # its controls where they are not as the page says; the clip is made anew when they change
      width: 1920                           # and all the rest of a video layer, only no `src`

The clip lies in `clips/` of the folder and can be thrown away at any time: a project knows only the page and the values.

`asset.json` in the folder is all that WeMotion knows of the page:

    {"name": "Honey", "page": "index.html", "size": [1920, 1080], "duration": 5, "transparent": true,
     "controls": [{"id": "word", "name": "Word", "kind": "text", "value": "HONEY"},
                  {"id": "color", "name": "Color", "kind": "color", "value": "#FF9A00"},
                  {"id": "thick", "name": "Thickness", "kind": "number", "value": 0.5, "min": 0, "max": 1},
                  {"id": "small", "name": "Show the line", "kind": "check", "value": true},
                  {"id": "mood", "name": "Mood", "kind": "choice", "value": "calm", "options": ["calm", "wild"]}]}

`"beats": 16` says that the page is a dance: it lasts so many beats, and after the last one it is where it began. Such a clip goes round for as long as its layer lasts,
in the tempo of the song that is heard there (motion/video.py, Dance).

`"song": true` says that the page listens: `prepare` gets the words and the beats of the nearest song around the clip in `info.song`, in seconds of the clip, see `heard`.
Such a clip belongs to its place in the song: it is made anew when it is moved there, or when the song has other times.

Inside everything is free. The time is ours (motion/web/driver.js): CSS and SVG animations stand where they are asked to, `performance.now`, `Date`, timers,
`requestAnimationFrame` and `Math.random` are the same on every run. A page that draws by itself gives `window.clip = {prepare(values, info), show(t)}`, both may
be async: `prepare` when the values are new, `show` draws exactly second t. A page of CSS alone needs no script: every control is there as a CSS variable
`--id`, and an element with `data-control="id"` has its text.

The pictures are taken by the web view of macOS (motion/web/page.swift, built when it is needed first). What it can not do: 3D transforms of CSS come out flat
and `backdrop-filter` is left out, so 3D is made with WebGL. It says so when a page has them."""
import fcntl, functools, glob, hashlib, json, os, re, shutil, subprocess, time
from . import cache, masks

HERE, PAGES = (os.path.join(os.path.dirname(__file__), d) for d in ("web", "pages"))
KEEP = 8                # clips of one page that stay beside those that the project shows: the last used ones
KINDS = {"number": lambda v: isinstance(v, (int, float)) and not isinstance(v, bool), "text": lambda v: isinstance(v, str),
         "color": lambda v: isinstance(v, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", v) is not None, "check": lambda v: isinstance(v, bool), "choice": lambda v: isinstance(v, str)}
HEARS = None            # a list: every page that listens is written down there while a scene is built (`listening`)
MAKES = True            # a clip that is not there is made at once; the engine of the app leaves that to the app


def asset(folder):
    """What `asset.json` says; ValueError with the first thing that is wrong in it."""
    try:
        with open(os.path.join(folder, "asset.json"), encoding="utf-8") as f: a = json.load(f)
    except OSError: raise ValueError(f"no asset.json in {os.path.basename(folder)}")
    except ValueError as e: raise ValueError(f"asset.json of {os.path.basename(folder)}: {e}")
    num = KINDS["number"]
    if not isinstance(a, dict): raise ValueError("asset.json should be a block of settings")
    if not (isinstance(a.get("size"), list) and len(a["size"]) == 2 and all(num(v) and 2 <= v <= 4096 for v in a["size"])): raise ValueError("asset.json: `size` should be [width, height]")
    if not num(a.get("duration")) or not 0 < a["duration"] <= 600: raise ValueError("asset.json: `duration` should be seconds")
    a.setdefault("page", "index.html"); page = os.path.realpath(os.path.join(folder, str(a["page"])))
    if not page.startswith(os.path.realpath(folder) + os.sep) or not os.path.isfile(page): raise ValueError(f"the page {a['page']} is not in the folder")
    if "beats" in a and not (num(a["beats"]) and a["beats"] > 0): raise ValueError("asset.json: `beats` should be how many beats of a song the page lasts")
    if not isinstance(a.get("song", False), bool): raise ValueError("asset.json: `song` should be true or false")
    if a.get("song") and "beats" in a: raise ValueError("asset.json: a page is a dance (`beats`) or it listens to the song (`song`), not both")
    seen = set()
    for c in a.setdefault("controls", []):
        if not isinstance(c, dict) or not isinstance(c.get("id"), str) or not re.fullmatch(r"[A-Za-z][\w-]*", c["id"]) or c["id"] in seen: raise ValueError("asset.json: every control needs an `id` of its own, a plain word")
        seen.add(c["id"]); at = f"asset.json: the control `{c['id']}`"
        if c.get("kind") not in KINDS: raise ValueError(f"{at}: `kind` should be one of {', '.join(KINDS)}")
        if c["kind"] == "number" and not (num(c.get("min")) and num(c.get("max")) and c["min"] < c["max"]): raise ValueError(f"{at} needs `min` and `max`")
        if c["kind"] == "choice" and not (isinstance(c.get("options"), list) and c.get("value") in c["options"]): raise ValueError(f"{at} needs `options` with its `value` among them")
        if not isinstance(c.get("when", {}), dict): raise ValueError(f"{at}: `when` should name other controls with their values")
        if not KINDS[c["kind"]](c.get("value")): raise ValueError(f"{at}: `value` should be a {c['kind']}")
    for c in a["controls"]:
        for k, v in c.get("when", {}).items():
            o = next((x for x in a["controls"] if x["id"] == k), None)
            if o is None: raise ValueError(f"asset.json: the control `{c['id']}`: `when` names `{k}`, there is no such control")
            for w in v if isinstance(v, list) else [v]:
                if not KINDS[o["kind"]](w) or o["kind"] == "choice" and w not in o["options"]: raise ValueError(f"asset.json: the control `{c['id']}`: `{k}` can not be {w!r}")
    return a


def values(a, given):
    """The values of all controls. What does not fit is as the page says."""
    out = {}
    for c in a["controls"]:
        v = (given or {}).get(c["id"], c["value"])
        if not KINDS[c["kind"]](v) or c["kind"] == "choice" and v not in c["options"]: v = c["value"]
        out[c["id"]] = float(min(max(v, c["min"]), c["max"])) if c["kind"] == "number" else v
    return out


def unused(a, given):
    """{id: {control: its value now}}: what is given, but changes nothing, because its control is there only with other values of these (`when`)."""
    v = values(a, given); out = {}
    for c in a["controls"]:
        if c["id"] in (given or {}) and (off := {k: v[k] for k, w in c.get("when", {}).items() if v[k] not in (w if isinstance(w, list) else [w])}): out[c["id"]] = off
    return out


def ready():
    """{name: folder} of the pages that come with WeMotion: motion/pages/<name>/ has about.md, pictures and the folder of the page itself."""
    return {os.path.basename(os.path.dirname(p)): os.path.dirname(p) for p in sorted(glob.glob(os.path.join(glob.escape(PAGES), "*", "about.md")))}


def about(name):
    """(what an agent reads about a ready page, its pictures): about.md, and all settings as asset.json has them, by the values of the control that the others hang on."""
    d = ready()[name]; folder = next(os.path.dirname(p) for p in glob.glob(os.path.join(glob.escape(d), "*", "asset.json"))); a = asset(folder)
    with open(os.path.join(d, "about.md"), encoding="utf-8") as f: said = f.read().replace("{folder}", folder)
    def one(c):
        what = f"{c['min']:g} to {c['max']:g}" if c["kind"] == "number" else " | ".join(c["options"]) if c["kind"] == "choice" else {"check": "true | false", "color": '"#RRGGBB"', "text": "text"}[c["kind"]]
        more = [f"{k}: {' | '.join(map(str, w if isinstance(w, list) else [w]))}" for k, w in c.get("when", {}).items() if k != (top and top["id"])]
        return f"- `{c['id']}` ({c['name']}): {what}; usual {json.dumps(c['value'], ensure_ascii=False) if c['kind'] != 'number' else format(c['value'], 'g')}" + (f". Only with {', '.join(more)}" if more else "")
    top = next((c for c in a["controls"] if c.get("shared") and c["kind"] == "choice"), None); own = lambda c: c.get("when", {}).get(top["id"]) if top else None
    rows = ["", "## All settings (`values`)", *(one(c) for c in a["controls"] if own(c) is None)]
    for o in top["options"] if top else (): rows += ["", f"**Only with `{top['id']}: {o}`**", *(one(c) for c in a["controls"] if own(c) is not None and o in (own(c) if isinstance(own(c), list) else [own(c)]))]
    return said.rstrip() + "\n" + "\n".join(rows), sorted(glob.glob(os.path.join(glob.escape(d), "*.jpg")))


def heard(a, layer, scene):
    """What a page that listens gets as `info.song`, None when there is no song around it. All times are seconds of the clip, less than 0 is before it begins:

        {at: 28.0,                            # which second of the song the clip begins with
         lines: [{id, text, section, kind, start, end, words: [{text, start, end}]}],      # of the whole song
         sections: [{name, kind, start, end}],
         beats: [...], strong: [...], period: 0.65}

    A trimmed clip (`from`) hears the same as before in the same second. At another steady speed the times go along; a curve of speed can not be followed."""
    clock, song = scene.get("_clock"), scene.get("_song") or {}
    if not a.get("song") or not clock: return None
    speed = layer.get("speed", 1.0); speed = float(speed) if KINDS["number"](speed) and speed > 0 else 1.0
    zero = float(layer.get("start") or 0.0) - float(layer.get("from") or 0.0) / speed      # where second 0 of the clip lies on the timeline
    def t(x): return round((x - zero) * speed, 3) + 0.0
    def part(o, *more): return {**{k: o[k] for k in more if o.get(k) is not None}, "start": t(o["start_s"]), "end": t(o.get("end_s", o["start_s"]))}
    def there(l): return sorted((o for o in l or [] if KINDS["number"](o.get("start_s"))), key=lambda o: o["start_s"])
    beats, strong, period = clock._grid(); strong = strong or {round(b, 3) for b in clock.strong_beats()}
    return {"at": round(zero - clock.offset, 3) + 0.0, "period": round(period * speed, 5),
            "lines": [{**part(l, "id", "text", "section", "kind"), "words": [part(w, "text") for w in there(l.get("words"))]} for l in there(song.get("lines"))],
            "sections": [part(x, "name", "kind") for x in there(song.get("sections"))],
            "beats": [t(b + clock.offset) for b in beats], "strong": [t(b + clock.offset) for b in beats if round(b, 3) in strong]}


def listening(spec, base):
    """[{folder, values, fps, at, song, key}]: the clips of the pages in a scene that listen to the song, each with what it hears. For the app, which makes them."""
    global HEARS, MAKES
    from .scene import Scene
    was, HEARS, MAKES = MAKES, [], False
    try: Scene(spec, base); return HEARS
    finally: HEARS, MAKES = None, was


def _files(folder):
    for d, ds, fs in os.walk(folder):
        ds[:] = sorted(x for x in ds if not x.startswith(".") and not (x == "clips" and d == folder))
        yield from (os.path.join(d, f) for f in sorted(fs) if not f.startswith("."))


@functools.lru_cache(256)
def _hash(path, stamp):
    with open(path, "rb") as f: return hashlib.file_digest(f, "sha1").hexdigest()


def _plain(v):
    """The same with every number a float: a song that went through the app has 5 where the engine has 5.0, and it is the same song."""
    if isinstance(v, dict): return {k: _plain(x) for k, x in v.items()}
    if isinstance(v, (list, tuple)): return [_plain(x) for x in v]
    return float(v) if isinstance(v, int) and not isinstance(v, bool) else v


def key(folder, a, vals, fps, song=None):
    """The name of the clip: the same page with the same values has the same one, also in a copy of the project."""
    h = hashlib.sha1(json.dumps([1, vals, fps, a["size"], a["duration"], bool(a.get("transparent")), *([_plain(song)] if a.get("song") else [])], sort_keys=True).encode())
    for f in _files(folder): h.update(f"{os.path.relpath(f, folder)}|{_hash(f, cache.stamp(f))}\n".encode())
    for f in ("page.swift", "driver.js"): h.update(_hash(p := os.path.join(HERE, f), cache.stamp(p)).encode())
    return h.hexdigest()[:16]


def clip(folder, given=None, fps=30, make=None, song=None):
    """(path of the clip, is it there, what is to be known about it). Makes it when it is not there and `make`."""
    a = asset(folder); fps = float(a.get("fps") or fps); vals = values(a, given); d = os.path.join(folder, "clips"); k = key(folder, a, vals, fps, song); p = os.path.join(d, k + ".mov")
    if not os.path.exists(p) and (MAKES if make is None else make):
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(cache.folder("tmp"), f"page-{k}.lock"), "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if not os.path.exists(p): _make(folder, a, vals, fps, p, song)
    there, notes = os.path.exists(p), []
    if there:
        os.utime(p, ns=(time.time_ns(), os.stat(p).st_mtime_ns))        # when it was used last; the other time says which version of a file it is (cache.stamp)
        notes = _about(p).get("notes", [])
    return p, there, notes


def _about(p):
    """{values, notes} of a clip, kept next to it."""
    try:
        with open(p + ".json", encoding="utf-8") as f: return json.load(f)
    except (OSError, ValueError): return {}


def _clips(d):
    """The clips in a folder, the last used one first."""
    return sorted((os.path.join(d, f) for f in (os.listdir(d) if os.path.isdir(d) else ()) if f.endswith(".mov") and ".part." not in f), key=lambda p: os.stat(p).st_atime_ns, reverse=True)


def _needed(folder):
    """(the keys of the clips that the project around this folder shows, as its file says, how many layers show the page); a page outside of a project has none.
    What a page hears is known only when the scene is built, so of a page that listens the last used clips stay, one more for every layer."""
    import yaml
    up = os.path.dirname(os.path.abspath(folder))
    while not os.path.isfile(os.path.join(up, "scene.yaml")):
        if up == os.path.dirname(up): return set(), 0
        up = os.path.dirname(up)
    try:
        with open(os.path.join(up, "scene.yaml"), encoding="utf-8") as f: scene = yaml.load(f, getattr(yaml, "CSafeLoader", yaml.SafeLoader)) or {}
        a, keys, n, todo = asset(folder), set(), 0, [scene]
        while todo:
            o = todo.pop()
            if isinstance(o, list): todo += o
            elif isinstance(o, dict):
                g = o.get("page")
                if isinstance(g, dict) and isinstance(g.get("folder"), str) and os.path.realpath(os.path.join(up, os.path.expanduser(g["folder"]))) == os.path.realpath(folder):
                    keys.add(key(folder, a, values(a, g.get("values")), float(a.get("fps") or scene.get("fps") or 30))); n += 1
                todo += o.values()
        return keys, n if a.get("song") else 0
    except (OSError, ValueError, TypeError, AttributeError, yaml.YAMLError): return None


def _make(folder, a, vals, fps, p, song=None):
    tool, half = masks.tool(os.path.join(HERE, "page.swift")), p[:-4] + f".{os.getpid()}.part.mov"
    job = {"folder": os.path.abspath(folder), "page": a["page"], "size": [int(v) for v in a["size"]], "duration": a["duration"], "transparent": bool(a.get("transparent")), "fps": fps, "values": vals, "song": song,
           "driver": os.path.join(HERE, "driver.js"), "ffmpeg": shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg", "out": half}
    try:
        r = subprocess.run([tool], input=json.dumps(job), capture_output=True, text=True, timeout=120 + a["duration"] * fps * 2)
        if r.returncode: raise RuntimeError("the page could not be taken: " + (r.stderr.strip()[-400:] or "no reason given"))
        with open(p + ".json", "w", encoding="utf-8") as f: json.dump({"values": vals, **({"at": song["at"]} if song else {}), "notes": json.loads(r.stdout.strip().splitlines()[-1])["notes"]}, f, ensure_ascii=False)
        os.replace(half, p); os.utime(p, ns=(time.time_ns(), os.stat(p).st_mtime_ns))
    except subprocess.TimeoutExpired: raise RuntimeError("the page took too long")
    finally:
        if os.path.exists(half): os.remove(half)
    need = _needed(folder)      # None: the project can not be read now, then nothing is thrown away
    for f in _clips(os.path.dirname(p))[KEEP + need[1]:] if need is not None else ():
        if os.path.basename(f)[:-4] in need[0]: continue
        for x in (f, f + ".json"):
            if os.path.exists(x): os.remove(x)


def file(layer, scene):
    """(the file that a layer of type video shows, notes). The right clip of a page, or until that is made the one that is most like it."""
    from .scene import resolve
    o = layer.get("page")
    if not o: return resolve(layer["src"], scene), []
    folder = resolve(o.get("folder") or "", scene)
    a = asset(folder); want = values(a, o.get("values")); fps = scene.get("fps") or 30; song = heard(a, layer, scene)
    lost = bool(a.get("song")) and "layers" not in scene      # only the layer is known here, not where it stands: any clip of it will do
    if a.get("song") and HEARS is not None and not lost: HEARS.append({"folder": folder, "values": want, "fps": float(a.get("fps") or fps), "at": song and song["at"], "song": song, "key": key(folder, a, want, float(a.get("fps") or fps), song)})
    p, there, notes = clip(folder, want, fps, make=False if lost and _clips(os.path.join(folder, "clips")) else None, song=song)
    if there: return p, notes
    def far(p): b = _about(p); return sum(b.get("values", {}).get(k) != v for k, v in want.items()), abs(b.get("at", 0.0) - (song["at"] if song else 0.0))
    near = sorted(_clips(os.path.dirname(p)), key=far)
    if near: return near[0], []
    raise ValueError("the clip of the page is not made yet")


def shown(o, scene):
    """The files that the pages in a scene are shown with now: a scene that was built with others is an old one. Asked before every frame of the editor, so
    every folder is looked at once, and what a page shows is worked out again only when something in its folder is another."""
    from .scene import resolve
    looked = {}
    def one(o):
        f = resolve(o["page"].get("folder") or "", scene)
        if f not in looked: looked[f] = (*((p, (st := os.stat(p)).st_size, st.st_mtime_ns) for p in _files(f)), tuple(sorted(_clips(os.path.join(f, "clips")))))
        k = f, scene.get("fps"), json.dumps(o, sort_keys=True, default=repr)
        if k not in _shown or _shown[k][0] != looked[f]:
            a = asset(f); _shown[k] = looked[f], [key(f, a, values(a, o["page"].get("values")), 0), *looked[f][-1]] if a.get("song") else [file(o, scene)[0]]      # which one it is depends on its place in the song
            while len(_shown) > 2000: del _shown[next(iter(_shown))]
        return _shown[k][1]
    def go(o):
        if isinstance(o, list): return [x for v in o for x in go(v)]
        if not isinstance(o, dict): return []
        if o.get("type") == "video" and isinstance(o.get("page"), dict):
            try: return one(o)
            except (ValueError, OSError, RuntimeError) as e: return [str(e)]
        return [x for v in o.values() if isinstance(v, (dict, list)) for x in go(v)]
    return go(o)


_shown = {}
