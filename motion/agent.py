"""MCP server: an agent (Claude, Codex...) works in the project that is open in the WeMotion app, so the person sees every change and can
take it back. It speaks MCP over stdin / stdout and talks to the app through its socket file (app/Sources/WeMotion/Agent.swift).

    codex:   ~/.codex/config.toml    [mcp_servers.wemotion]  command = "<repo>/.venv/bin/python"  args = ["<repo>/motion/agent.py"]
    claude:  claude mcp add -s user wemotion -- <repo>/.venv/bin/python <repo>/motion/agent.py

An edit is a list of small operations on the live scene. It is read, changed, checked (motion/check.py) and given back as one step of undo.
When it brings a new error nothing is changed; when the person was quicker, it is repeated on what they made."""
import base64, glob, io, json, os, shutil, socket, subprocess, sys, time
from collections import Counter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if not __package__: sys.path[0] = ROOT      # started as a file: `motion` is found, and its modules do not hide others
from motion import check, looks, page, palette, restyle, reviews, script, templates, workspaces    # noqa: E402
from motion.scene import load, resolve      # noqa: E402

SOCKET = os.environ.get("WEMOTION_SOCKET") or os.path.expanduser("~/Library/Application Support/WeMotion/agent.sock")
APP = os.path.join(ROOT, "app/build/WeMotion.app")
INSTRUCTIONS = """WeMotion makes animated visuals for songs: a project is layers on a timeline, each with a start and an end; a slide is a layer that holds others. These tools work in the project that is open in the \
app, in front of the person: they see each change with your `summary` and can undo it. Start with `status`. New to WeMotion: `guide` first (one page). \
Then `read_scene`, `edit_scene`, and `look` after every change, judging the frames as a designer. Names of presets, effects, edges, fonts: `catalog`, \
never guess. Drawn heroines that dance on the beat are ready: `guide` “Girls”, with pictures. Do not switch to another project than the open one unless the person asked for it."""


class Say(Exception): """Something the agent is told instead of an answer."""


def _media(d):
    """Every picture and clip of a scene, at any depth."""
    if isinstance(d, dict):
        if d.get("type") in ("image", "video") and isinstance(d.get("src"), str): yield d
        for v in d.values(): yield from _media(v)
    elif isinstance(d, list):
        for x in d: yield from _media(x)


# --- the app

def ask(wait=45, **req):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.settimeout(wait)
    try:
        s.connect(SOCKET); s.sendall(json.dumps(req).encode() + b"\n")
        with s.makefile("rb") as f: line = f.readline()
    except (FileNotFoundError, ConnectionRefusedError): raise Closed() from None
    except OSError as e: raise Say(f"WeMotion does not answer: {e}") from None
    finally: s.close()
    if not line: raise Say("WeMotion closed the connection")
    r = json.loads(line)
    if not r.get("ok"): raise Say((r.get("error") or "WeMotion refused").removeprefix("Say: "))
    return r


class Closed(Say):
    def __init__(self): super().__init__("The WeMotion app is not open, or does not let agents in (menu: Let Agents Work Here). `open_project` starts it.")


def ensure_app():
    try: return ask(cmd="state")
    except Closed: pass
    if not os.path.isdir(APP): raise Say(f"The app is not built yet: {ROOT}/app/build_app.sh")
    subprocess.run(["open", APP], check=False)
    for _ in range(60):
        time.sleep(0.5)
        try: return ask(cmd="state")
        except Closed: continue
    raise Say("WeMotion is open but does not let agents in: it is an older build, or it is switched off in its menu (Let Agents Work Here)")


# --- the scene as a tree

def title(l):
    """The name the app shows for a layer (Layer.title in Model.swift)."""
    t = l.get("type")
    if t in ("text", "bubble") and l.get("line") is not None: return l.get("name") or f"Line {l['line']}"
    if t in ("text", "bubble"): return " ".join((l.get("text") or "").split("\n")).strip() or t.capitalize()
    if t in ("image", "video", "svg", "sound"): return l.get("name") or (not l.get("src") and (l.get("place") or {}).get("name")) or os.path.basename(l.get("src") or (l.get("page") or {}).get("folder") or t)
    if t == "shape": return l.get("name") or ("Keep Clear" if l.get("clear") else "Empty Frame" if l.get("empty") else {"rect": "Rectangle"}.get(n := l.get("shape", "rect"), n.capitalize()))
    return l.get("name") or str(t).capitalize()


def holder(l, spec):
    """Where the content of a slide lies: in itself, or in the shared slide it stands for."""
    if l.get("use") is None: return l
    made = (spec.get("shared") or {}).get(l["use"])
    if not isinstance(made, dict): raise Say(f"the shared slide “{l['use']}” is not in the project")
    return made


def find(spec, at):
    """`at`: names or numbers of layers, from the project down. Gives (the layer or the project, the list it lies in, the way in numbers)."""
    d, inside, way = spec, None, []
    for n, step in enumerate(at):
        if n and d.get("type") != "slide": raise Say(f"“{title(d)}” is not a slide, there is nothing in it")
        ls = (d if d is spec else holder(d, spec)).setdefault("layers", [])
        if isinstance(step, int):
            if not 0 <= step < len(ls): raise Say(f"There is no layer {step} in {at[:n] or 'the project'}, it has {len(ls)}")
            i = step
        else:
            hits = [i for i, l in enumerate(ls) if step in (l.get("name"), title(l)) or l.get("line") is not None and step == str(l["line"])]
            if not hits and step.isdigit() and int(step) < len(ls): hits = [int(step)]
            if not hits: raise Say(f"There is no layer “{step}” in {at[:n] or 'the project'}. There are: " + ", ".join(f"{i} {title(l)}" for i, l in enumerate(ls)))
            if len(hits) > 1: raise Say(f"“{step}” is there more than once in {at[:n] or 'the project'}: layers {hits}. Use the number")
            i = hits[0]
        d, inside = ls[i], ls; way.append(i)
    return d, inside, way


def _keys(key):
    if isinstance(key, str): key = key.split(".")
    if not key or not all(isinstance(k, (str, int)) and k != "" for k in key): raise Say(f"not a key: {key!r}")
    return [int(k) if isinstance(k, str) and k.isdigit() else k for k in key]


def _plain(v, key=None):
    """Some programs hand every free value over as text: `"[960, 540]"`, `"120"`. What is meant as words stays."""
    if not isinstance(v, str) or key in ("text", "name", "src", "font", "use", "section", "say", "what", "who", "line", "id", "about"): return v
    try: return json.loads(v)
    except ValueError: return v


def _step(d, k, make=None):
    if isinstance(d, dict):
        k = str(k)
        if k not in d or d[k] is None:
            if make is None: raise Say(f"there is no `{k}`")
            d[k] = make
        return d[k]
    if isinstance(d, list) and isinstance(k, int) and k < len(d): return d[k]
    raise Say(f"there is no `{k}`" + (f", the list has {len(d)}" if isinstance(d, list) else ""))


def _put(d, keys, value):
    for n, k in enumerate(keys[:-1]): d = _step(d, k, [] if keys[n + 1] == "+" else {})
    k = keys[-1]
    if isinstance(d, list) and k == "+": d.append(value)
    elif isinstance(d, list) and isinstance(k, int) and k < len(d): d[k] = value
    elif isinstance(d, dict): d[str(k)] = value
    else: raise Say(f"cannot set `{k}`: " + ("a list takes a number that is there, or + for one more" if isinstance(d, list) else "it is not in a block"))


def _drop(d, keys):
    for k in keys[:-1]: d = _step(d, k)
    k = keys[-1]; _step(d, k); del d[k if isinstance(d, list) else str(k)]


def _owner(spec, at, key):
    d, _, way = find(spec, at)
    return (holder(d, spec) if way and str(key[0]) in check.SHARED else d), way


def locked(spec):
    """What is locked, with everything in it, as (its way by names, how it is). A linked copy brings the content that it shares."""
    out = []
    def go(ls, way):
        for l in ls or []:
            if not isinstance(l, dict): continue
            here = (*way, title(l))
            if l.get("locked"): out.append((here, json.dumps([{k: v for k, v in l.items() if k != "hidden"}, holder(l, spec).get("layers") if l.get("use") is not None else None], sort_keys=True, ensure_ascii=False)))
            elif l.get("use") is None: go(l.get("layers"), here)
    go(spec.get("layers"), ())
    for n, d in (spec.get("shared") or {}).items(): go((d or {}).get("layers"), (n,))
    return out


def keep_locked(old, new):
    """A locked layer stays as it is and where it is. The person unlocks it in the app."""
    left = Counter(locked(new)); left.subtract(Counter(locked(old)))
    gone = [way for (way, _), n in left.items() if n < 0]
    if gone: raise Say(f"“{' > '.join(gone[0])}” is locked: it is not moved, changed or removed, nor is anything in it. Nothing was changed. Ask the person to unlock it (the padlock in the list of layers)")


def change(spec, ops):
    """Does the operations on `spec`; gives the way to the last thing that was touched."""
    way = []
    for n, o in enumerate(ops):
        try:
            if not isinstance(o, dict): raise Say("an operation is a block")
            op, at = o.get("op"), o.get("at") or []
            if not isinstance(at, list): at = [at]
            if op == "set":
                if "value" not in o: raise Say("needs `value`")
                k = _keys(o.get("key"))
                if k[0] == "layers": raise Say("layers are reached with `at`, and come with `add`")
                d, way = _owner(spec, at, k); _put(d, k, _plain(o["value"], k[-1]))
            elif op == "remove" and o.get("key"):
                k = _keys(o["key"])
                if k[0] == "layers": raise Say("a layer is removed with `at`, without `key`")
                d, way = _owner(spec, at, k); _drop(d, k)
            elif op == "remove":
                if not at: raise Say("needs `at`, the layer to remove")
                _, ls, way = find(spec, at); del ls[way[-1]]; way = []
            elif op == "add":
                l = _plain(o.get("layer"))
                if not isinstance(l, dict): raise Say("needs `layer`")
                way = _insert(spec, at, l, o.get("index"))
            elif op == "move":
                if not at: raise Say("needs `at`, the layer to move")
                l, ls, was = find(spec, at); to = o.get("to")
                if l.get("locked"): raise Say(f"“{title(l)}” is locked, ask the person to unlock it")
                if to is None: del ls[was[-1]]; way = [*was[:-1], _place(ls, l, o.get("index"))]
                else:
                    into, _, w = find(spec, to)
                    if w[:len(was)] == was: raise Say("a slide cannot go into itself")
                    del ls[was[-1]]; mark = into if into is spec else holder(into, spec)
                    i = _place(mark.setdefault("layers", []), l, o.get("index")); way = [*_way(spec, into), i]
            else: raise Say(f"unknown op {op!r}: set, remove, add, move")
        except Say as e: raise Say(f"operation {n + 1}: {e}. Nothing was changed") from None
    return way


def _place(ls, l, i):
    i = len(ls) if i is None else max(0, min(int(i), len(ls))); ls.insert(i, l); return i


def _insert(spec, at, l, i):
    d, _, way = find(spec, at)
    if way and d.get("type") != "slide": raise Say(f"“{title(d)}” is not a slide")
    return [*way, _place((holder(d, spec) if way else d).setdefault("layers", []), l, i)]


def _way(spec, want):
    """The numbers to a layer that is known by itself."""
    def look(d, way):
        if d is want: return way
        for i, l in enumerate((d if d is spec else holder(d, spec) if d.get("type") == "slide" else {}).get("layers") or []):
            if (w := look(l, [*way, i])) is not None: return w
    return look(spec, []) or []


# --- telling about it

def _num(v): return f"{v:g}" if isinstance(v, (int, float)) else str(v)


def _line(i, l, spec):
    out = [f"{i} {l.get('type')} “{title(l)}”"]
    if l.get("name") and l["name"] != title(l): out.append(f"name “{l['name']}”")
    out += [w for k, w in (("off", "turned off"), ("hidden", "hidden in the editor, still in the video"), ("locked", "locked, only the person unlocks it")) if l.get(k)]
    if l.get("type") == "slide":
        out.append(f"start {_num(l.get('start', 0))}" + (", until its visit is over" if "duration" not in l and l.get("visit") and l.get("inset") else f", {_num(l.get('duration', 3))} s") + (", goes by the time of the project" if l.get("clock") == "project" else f", from {_num(l['from'])}" if l.get("from") else ""))
        if l.get("active_until") is not None: out.append(f"active zone until {_num(l['active_until'])} s of its own time")
        if l.get("use") is not None: out.append(f"linked copy of “{l['use']}”")
    elif l.get("start") or "duration" in l: out.append(f"start {_num(l.get('start', 0))}" + (f", {_num(l['duration'])} s" if "duration" in l else ", until its visit is over" if l.get("visit") else ", to the end"))
    if l.get("type") == "video" and l.get("sound") or l.get("type") == "sound" and l.get("sound", True): out.append("heard" + (f" at volume {_num(l['volume'])}" if "volume" in l else "") + "".join(f", {k.replace('_', ' ')} {_num(l[k])} s" for k in ("fade_in", "fade_out") if l.get(k)))
    elif l.get("sound") is False: out.append("muted")
    if l.get("backwards") is True: out.append("backwards")
    if l.get("line") is not None: said = script.find(spec.get("script"), l["line"]) or {}; out.append(f"{said.get('who') or 'says'}: “{said.get('say', '')}”")
    if l.get("type") == "bubble": to = l.get("to"); out.append(l.get("kind", "speech") + (f" to {' > '.join(map(str, to)) if isinstance(to, list) else to}" if to else ""))
    if l.get("points"): out.append("points " + ", ".join(l["points"]))
    if (l.get("panels") or {}).get("route"): out.append("route " + ", ".join(str(v.get("name") or v.get("active") or "page") for v in l["panels"]["route"] if isinstance(v, dict)))
    if isinstance(l.get("inset"), dict): out.append("inset" + (f" of {' > '.join(of) if isinstance(of, list) else of}" if (of := l["inset"].get("of")) else ""))
    if l.get("shape") and l.get("type") == "slide": out.append(f"form {l['shape']}")
    if l.get("visit"): out.append(f"visit “{l['visit']}”")
    out += [k for k in ("panels", "carousel", "relay", "travel", "passes", "collage", "strip", "edge", "move", "place", "music", "stripes", "colors") if l.get(k)]
    for k in ("in", "out", "transition"):
        if isinstance(l.get(k), dict): out.append(f"{k} {l[k].get('preset', '')}".strip())
    fx = [str(e.get("effect") or e.get("set")) for e in l.get("effects") or [] if isinstance(e, dict)]
    if fx: out.append("effects " + " ".join(fx))
    for side, m in (l["pin"].items() if isinstance(l.get("pin"), dict) else ()):
        if isinstance(m, dict): out.append(f"{side} pinned to " + " ".join(f"{k} {_num(v)}" if k != "word" else f"“{v}”" for k, v in m.items()))
    return " | ".join(out)


def outline(spec, d=None, deep=6):
    lines = []
    def go(d, depth, inside):
        made = d if d is spec else holder(d, spec)
        for i, l in enumerate(made.get("layers") or []):
            lines.append("  " * depth + _line(i, l, spec) + (" | its track is muted" if any(isinstance(t, dict) and t.get("sound") is False and t.get("n") == l.get("track") for t in made.get("tracks") or []) else ""))
            if l.get("type") == "slide" and depth < deep and l.get("use") not in inside: go(l, depth + 1, inside | ({l["use"]} if l.get("use") else set()))
    go(d or spec, 0, frozenset())
    return "\n".join(lines[:300] + ([f"... {len(lines) - 300} more, read a slide with `at`"] if len(lines) > 300 else [])) or "(no layers)"


def text(d):
    import yaml
    from motion.tools import _SCENE_ORDER, _order_layer, _ordered
    if isinstance(d, dict): d = _order_layer(d) if "type" in d else _ordered(d, _SCENE_ORDER) if "width" in d and "height" in d else d
    return yaml.safe_dump(d, sort_keys=False, allow_unicode=True, default_flow_style=None, width=170).strip()


class Work:
    """What reads and writes the files of projects. It runs in the engine of the app (motion/tools.py, `serve`): macOS lets the app into Documents, but not
    every program an agent lives in. Only with the app closed it runs here."""
    def __init__(self): self.built = None

    def scene(self, root, project):
        f = os.path.join(root, project)
        if project != os.path.basename(project) or not os.path.exists(os.path.join(f, "scene.yaml")): raise Say(f"There is no project “{project}”. `list_projects` has the names")
        return [load(os.path.join(f, "scene.yaml")), f]

    def check(self, spec, folder): return check.check(spec, folder)
    def projects(self, root, without): return workspaces.listing(root, without)
    def put(self, root, project, workspace): return workspaces.put(root, project, workspace)
    def reviews(self, root, project, without): return reviews.one(project, root) if project else reviews.listing(root, without)

    def mouths(self, spec, folder, at):
        from motion import faces
        l = find(spec, at)[0]
        if l.get("type") not in ("image", "video") or not (l.get("src") or l.get("page")): raise Say(f"“{title(l)}” is not a picture or a clip")
        got = faces.mouths(l, folder)
        if not got: return "No mouth was found: the faces are small, turned away or drawn. `look` at the picture and set a point by eye: [x, y], parts of the picture from its top left"
        return ("Mouths from left to right. `look` whose each one is, give them better names if you like, and set them as `points` of the layer (keep points that are there):\n" + json.dumps(got))

    def bubble_spot(self, spec, folder, at, time=None):
        from motion import tools
        try: p = tools.bubble_spot(spec, find(spec, at)[2], time, folder)
        except ValueError as e: raise Say(str(e)) from None
        return f"Free: position {p}. It is a proposal: set it and `look`, also at the end of the line and through the camera"

    def restyle(self, spec, at, style, over=False):
        """The scene with this slide in another style: [scene, what to say]."""
        d = find(spec, at)[0]
        try: r = restyle.restyle(spec, d, style, over)
        except ValueError as e: raise Say(str(e)) from None
        if not r["changed"]: raise Say(f"Nothing in {'“' + title(d) + '”' if d is not spec else 'the project'} has a `role`, so there is nothing to change. Give its layers roles first: " + ", ".join(restyle.ROLES))
        return [spec, f"{r['changed']} layers are in {style}" + (". Left as they were, changed by hand: " + ", ".join(f"{n} ({', '.join(k)})" for n, k in r["kept"]) + ". `over` changes them, too" if r["kept"] else "") + (f". {r['locked']} locked" if r["locked"] else "")]

    def templates(self, name=None):
        """The list; with a name also its pictures."""
        every = templates.listing(); said = []
        if name and not any(t["name"] == name for t in every): raise Say(f"There is no template “{name}”. There is: " + ", ".join(t["name"] for t in every))
        for t in every:
            if name and t["name"] != name: continue
            said.append(f"{t['name']} ({t['size'][0]}x{t['size'][1]})" + "".join(f"\n  {k}: {v}" for k, v in (("what happens", t["about"]), ("when", t["suits"]), ("places", "; ".join(t["places"])), ("words", "of the lines it is made for" if t["words"] else ""),
                        ("without a song", f"{t['beats']} beats" if t["beats"] else ""), ("styles", ", ".join(t["styles"]) + (f" (usual: {t['style']})" if t["style"] else "") if t["styles"] else ""),
                        ("kind", t["group"]), ("drawn as", t["drawn"]), ("colors", "its own: " + " ".join(f"{k} {v}" for k, v in t["colors"].items()) + "; or `colors`: a ready set (" + ", ".join(palette.SETS) + "), six of yours, `project`" if t["colors"] else "")) if v))
        out = [{"type": "text", "text": "\n".join(said) or "There are no templates yet"}]
        if not name: return out
        from PIL import Image, ImageDraw
        pics = [(s, Image.open(p).convert("RGB")) for s, p in (t["thumbs"].items() if t["thumbs"] else [("", t["thumb"])] if t["thumb"] else [])] if (t := next(t for t in every if t["name"] == name)) else []
        if not pics: return out
        pics = [(s, im.resize((round(im.width * 540 / im.height), 540))) for s, im in pics]; sheet = Image.new("RGB", (sum(im.width + 12 for _, im in pics) - 12, 566), "#202020"); x = 0
        for s, im in pics: sheet.paste(im, (x, 0)); ImageDraw.Draw(sheet).text((x + 6, 546), s, fill="#FFFFFF"); x += im.width + 12
        return [*out, self._picture(sheet)]

    def use_template(self, spec, folder, name, at=(), **given):
        """[the new layer, animations it names, remarks]"""
        def bring(f):
            p = resolve(os.path.expanduser(f), {"_base": folder})
            if os.path.isfile(os.path.join(p, "asset.json")): os.makedirs(os.path.join(folder, "assets"), exist_ok=True); return self._copy_page(p, folder)
            if not os.path.isfile(p): raise Say(f"There is no file {f}")
            if os.path.isabs(p) and templates.is_video(p) and not os.path.realpath(p).startswith(os.path.realpath(folder) + os.sep): return p      # clips are big, they stay where they are
            os.makedirs(os.path.join(folder, "assets"), exist_ok=True); return self._copy(p, folder)
        try: return list(templates.make(name, spec, folder, bring, slide=find(spec, at)[2], **given))
        except ValueError as e: raise Say(str(e)) from None

    def words(self, spec, folder, slide=None, search=None):
        """The words of the song that is heard in a slide, on its own time."""
        from motion import music, slides, words
        way = find(spec, slide or [])[2]; sc = {**json.loads(json.dumps(spec)), "_base": folder}; music.tune(sc)
        for i in way:
            l = slides.settle(sc.get("layers") or [], sc)[0][i]
            if l.get("type") != "slide": raise Say("`slide` leads to a layer that is not a slide")
            sc = slides.inner(l, sc)
        got = words.listing(sc); beats = sc["_clock"]._grid()[0] if sc.get("_clock") else []
        if search: got = "\n".join(x for x in got.split("\n") if words.plain(search) in words.plain(x.split(" | ")[0].split("] ", 1)[-1]))
        first = next((i for i, b in enumerate(beats) if b + sc["_clock"].offset >= 0), None)
        rhythm = f"{len(beats)} beats, one every {sc['_clock'].beat_period():.3f} s" + (f"; the first after 0 s is beat {first + 1}, at {beats[first] + sc['_clock'].offset:.2f} s" if first is not None else "") if beats else "no beats"
        return f"Seconds of {'the slide' if way else 'the project'}, less than 0 = before it begins. {rhythm}\n" + (got or ("No line has these words" if search else "No words are heard here"))

    def _built(self, spec, folder):
        """The scene, kept for the next question."""
        from motion import page
        from motion.scene import Scene
        makes, page.MAKES = page.MAKES, True       # an agent waits for the clips of its pages: it judges what it sees
        try:
            key = (folder, json.dumps(spec, sort_keys=True), page.shown(spec, {"_base": folder, "fps": spec.get("fps")}))
            if not self.built or self.built[0] != key: self.built = (key, Scene(json.loads(key[1]), folder))
        finally: page.MAKES = makes
        return self.built[1]


    @staticmethod
    def _picture(im):
        b = io.BytesIO(); im.save(b, "JPEG", quality=88); return {"type": "image", "data": base64.b64encode(b.getvalue()).decode(), "mimeType": "image/jpeg"}

    def _broken(self, spec, folder):
        """The scene, or an explanation why there is none."""
        from motion import trouble
        try: return self._built(spec, folder)
        except Exception as e: raise Say("The project cannot be built. " + trouble.line(trouble.explain(e, spec, folder))) from None

    def here(self, spec, folder, time=None, mark=None, slide=None, open=None):
        """What is on the picture at a second of the project or of a `slide`, at a quick mark, or (`open`) where the person is in the app."""
        from motion import here
        sc = self._broken(spec, folder); called = ""
        if mark is not None:
            got = here.marks(spec); hit = [m for m in got if m[0] == mark]
            if not hit: raise Say(f"There is no quick mark {mark}. " + ("There are: " + ", ".join(str(m[0]) for m in got) if got else "There are none: the person sets them with the key M in the app"))
            _, time, way, said, by = hit[0]; called = f"quick mark {mark}, "
        elif slide: way = find(spec, slide)[2]
        elif time is None and open: way, time = [o["index"] for o in open["slide"]], open["time"]
        else: way = []
        if time is None: raise Say("Give `time` or `mark`")
        try: own, t, seen = here.reach(sc, way, float(time))
        except ValueError as e: raise Say(str(e)) from None
        note = "" if mark is None else (f"Set by the agent {by}" if by else "Set by the person while it played: what they mean can be up to a second earlier, look at the small frames too") + (f". The comment: {said}" if said else "") + f"\nIts small picture, to show in the chat: {here.small(folder, sc if seen else own, mark, float(time), t if seen else float(time), by)[1]}\n"
        if seen: return [{"type": "text", "text": called + note + here.tell(sc, t, folder)}, self._picture(here.moment(sc, t, f"{called}{t:.2f} s"))]
        name = f"“{title(find(spec, way)[0])}”" if way else "the project"
        note += f"This second of {name} is not in the video: it is trimmed off, turned off, or after the end of the active zone. Here {name} is shown by itself\n"
        return [{"type": "text", "text": called + note + here.tell(own, float(time), folder, name)}, self._picture(here.moment(own, float(time), f"{called}{float(time):.2f} s of {name}"))]

    def quick_marks(self, spec, folder, start=1):
        """All quick marks: a sheet of small pictures and a line for each, 24 at once."""
        from PIL import ImageOps
        from motion import here
        got = [m for m in here.marks(spec) if m[0] >= start]
        if not got: raise Say("There are no quick marks" + (f" from number {start} on" if start > 1 else "") + ". The person sets them while watching: the key M in the app, or a double click in the lane of marks")
        sc = self._broken(spec, folder); pics, said, lines = [], [], []; wide = sc.w >= sc.h; w, h = (320, max(1, round(320 * sc.h / sc.w))) if wide else (max(1, round(320 * sc.w / sc.h)), 320)
        for n, t, way, words, by in got[:24]:
            own, whole, seen = here.reach(sc, way, t); at = f"{t:.2f} s in “{title(find(spec, way)[0])}”" if way else ""
            sc1, t1 = (sc, whole) if seen else (own, t); f, file = here.small(folder, sc1, n, t, t1, by)
            pics.append(ImageOps.pad(f, (w, h), color="#111")); said.append(f"{n}  ·  {whole:.2f} s" if seen else f"{n}  ·  {t:.2f} s, not in it")
            lines.append(f"{n} | {f'{whole:.2f} s of the project' if seen else 'not in the video'}{', ' + at if at else ''} | {f'set by the agent {by}: ' if by else 'the person: ' if words else ''}{words + ' | ' if words else ''}{here.short(sc1, t1)}{' | as it was seen then' if here.kept(folder, n, t) else ''} | {file}")
        more = f"\n{len(got) - 24} more: call it again with `start: {got[24][0]}`" if len(got) > 24 else ""
        im = here.thumbs(pics, said, min(len(pics), 4 if wide else 6)); sheet = here.put_away(folder, "all.jpg", im)
        return [{"type": "text", "text": "Quick marks. The person's are set while it plays: what they mean can be up to a second earlier; one without a comment has no words, ask or listen what it is about. `here` with `mark` shows one with all that is on it. "
                 f"At the end of each line the file of its small picture; “as it was seen then” = when the mark was set, it can have changed since. All files lie in one folder. All on one sheet, to show in the chat: {sheet}\n" + "\n".join(lines) + more}, self._picture(im)]

    def errors(self, spec, folder):
        from motion import trouble
        return trouble.listing(spec, folder)

    def check_frames(self, spec, folder, start=0.0, end=None):
        from motion import walk
        return walk.report(walk.walk(spec, folder, float(start or 0.0), end, budget=80))

    def look(self, spec, folder, times=None, start=None, end=None, count=None, slide=None, here=None):
        """`here`: what is open in the app, for the moment under the playhead."""
        from PIL import Image
        sc = self._built(spec, folder)
        length = sc.duration; outside = lambda t: t
        if slide:      # the slide's own time, as a time of the project
            outside, l = self._outside(sc, find(spec, slide)[2])
            if not l.is_slide: raise Say("`slide` leads to a layer that is not a slide")
            length = float(l.spec.get("from") or 0.0) + l.end - l.start
        if times is None:
            if start is None and end is None and count is None and here and not slide: times = [self._outside(sc, [o["index"] for o in here["slide"]])[0](here["time"])]
            else:
                a, b, n = start or 0.0, length if end is None else end, max(2, min(int(count or 6), 12)); times = [a + (b - a) * (i + 0.5) / n for i in range(n)]
        if not isinstance(times, list): times = [times]
        if not 1 <= len(times) <= 12: raise Say("1 to 12 moments at once")
        w = 1280 if len(times) == 1 else 640 if len(times) < 5 else 480; k = min(1.0, w / sc.w, (1100 if len(times) == 1 else 640) / sc.h)
        pics = []
        for t in times:
            f = sc.render(max(0.0, outside(float(t))), scale=k); bg = Image.new("RGBA", f.size, sc.spec.get("preview_bg") or "#2B2F3A"); bg.alpha_composite(f); pics.append(bg.convert("RGB"))
        if len(pics) == 1: sheet = pics[0]
        else:
            from motion.here import sheet as lay
            sheet = lay(pics, [f"{t:.2f} s" for t in times], min(len(pics), 3 if sc.w >= sc.h else 4))
        b = io.BytesIO(); sheet.save(b, "JPEG", quality=88)
        note = "Frames at " + ", ".join(f"{t:.2f}" for t in times) + " s of " + ("the slide" if slide else "the project") + (", in the whole picture" if slide else "")
        return [{"type": "text", "text": note + "".join(f"\nnote: {x}" for x in sc.warnings[:8])}, {"type": "image", "data": base64.b64encode(b.getvalue()).decode(), "mimeType": "image/jpeg"}]

    @staticmethod
    def _outside(sc, way):
        """(fn: a slide's own time -> when it is seen, on the project's timeline; the slide's layer). way: numbers of layers from the project down."""
        ls = []
        for i in way:
            l = sc.layers[i]; ls.append(l)
            if not l.is_slide: break
            sc = l.units[0].sprite.scene
        def outside(t):
            for l in reversed(ls): t = l.start + l.units[0].sprite.when(t)
            return t
        return outside, ls[-1] if ls else None

    def add_files(self, files, folder):
        paths = [os.path.abspath(os.path.expanduser(f)) for f in files]
        for f in paths:
            if os.path.isdir(f) and not os.path.isfile(os.path.join(f, "asset.json")): raise Say(f"{f} is a folder. Only a web page comes as one, with its asset.json (motion/page.py)")
            if not os.path.exists(f): raise Say(f"There is no file {f}")
        os.makedirs(os.path.join(folder, "assets"), exist_ok=True); return "\n".join(f"page: {{folder: {self._copy_page(f, folder)}}}" if os.path.isdir(f) else f"src: {self._copy(f, folder)}" + self.noted(f) for f in paths)

    def noted(self, path):
        """What the file says about itself, for the one who edits with it. Of a list of files: only which of them say something."""
        from motion import notes
        if isinstance(path, list): return [p for p in path if notes.read(p)]
        said = notes.read(path); return "\nabout it, from when it was made (seconds of the file):\n  " + said.replace("\n", "\n  ") if said else ""

    @staticmethod
    def _copy_page(f, d):
        if os.path.realpath(f).startswith(os.path.realpath(d) + os.sep): return os.path.relpath(os.path.realpath(f), os.path.realpath(d))
        from motion import page
        name = os.path.basename(f.rstrip("/")); n = 1; what = lambda d: {os.path.relpath(p, d): open(p, "rb").read() for p in page._files(d)}
        while os.path.exists(to := os.path.join(d, "assets", name + (f" {n}" if n > 1 else ""))):
            if os.path.isdir(to) and what(to) == what(f): return os.path.relpath(to, d)      # it is there already
            n += 1
        shutil.copytree(f, to, ignore=shutil.ignore_patterns("clips", ".*")); return os.path.relpath(to, d)

    @staticmethod
    def _copy(f, d):
        import filecmp
        if os.path.realpath(f).startswith(os.path.realpath(d) + os.sep): return os.path.relpath(os.path.realpath(f), os.path.realpath(d))
        stem, ext = os.path.splitext(os.path.basename(f)); n = 1
        while os.path.exists(to := os.path.join(d, "assets", stem + (f" {n}" if n > 1 else "") + ext)):
            if filecmp.cmp(f, to, shallow=False): break
            n += 1
        else: shutil.copyfile(f, to)
        return os.path.relpath(to, d)

    def add_song(self, d, word_timing_file=None, audio=None, name=None):
        from motion import music
        if name and (name != os.path.basename(name) or name.startswith(".")): raise Say("`name` is a plain folder name")
        if word_timing_file:
            with open(os.path.expanduser(word_timing_file), encoding="utf-8") as f: w = json.load(f)
            if not name and os.path.exists(os.path.join(d, "music", "song.json")): raise Say("The project has a song already. Give this one a `name`, a folder of its own")
            block = music.import_song(d, w, name=name)
        elif audio:
            p = os.path.abspath(os.path.expanduser(audio))
            if not os.path.isfile(p): raise Say(f"There is no file {p}")
            block = music.bring({"audio": p}, d)
        else: raise Say("Give `word_timing_file` or `audio`")
        return "The files are in the project. Now set this as `music` of the project or of a slide with edit_scene:\n" + json.dumps({k: v for k, v in block.items() if v is not None}, ensure_ascii=False)

    def catalog(self, search=None):
        from motion import effects, form, shapes, tools
        c = tools.catalog(); every = []
        def put(kind, l): every.extend((kind, x["name"], x.get("doc") or x.get("description") or "", x) for x in l)
        for k, kind in (("enter", "preset of in / out"), ("react", "react"), ("transitions", "transition"), ("edges", "edge")): put(kind, c[k])
        for k, l in c["collage"].items(): put(f"collage {k}", l)
        put("frame of the library, `edge: <name>`", [{"name": f["name"], "doc": f["about"], **{k: f[k] for k in ("kind", "params", "views", "roles")}} for f in c["frames"] if not f["archived"]])
        put("effect", effects.listing()); put("shape", [{"name": x["name"]} for x in shapes.listing()]); put("look of lyrics", looks.listing())
        put("form of a panel or an inset", [{"name": n} for n in form.FORMS])
        put("style, for `change_style`", [{"name": x["name"], "doc": x["about"], "roles": restyle.get(x["name"]).get("roles")} for x in c["all_styles"]]); put("role of a layer, for styles", c["roles"])
        ready = {n: page.about(n)[0] for n in page.ready()}; put("ready page, a clip with settings: `guide` with its name", [{"name": n, "doc": s.split("\n")[0].lstrip("# ")} for n, s in ready.items()])
        more = {"panels": check.MORE_PANELS, "bubble": {k: check.KINDS["bubble"][k] for k in ("text", "line", "to", "point", "stroke")}, "carousel": check.MORE_CAROUSEL, "travel": check.MORE_TRAVEL, "passes": check.MORE_PASSES, "ribbon": {"points": ("a list of [x, y], px of the canvas, for `line: through points`", None)}}      # settings that are no single number or choice
        for k in ("panels", "state", "camera", "bubble", "inset", "carousel", "relay", "travel", "passes", "ribbon", "stripes"): every.append(("settings of", k, "", {**c[k], **{n: what for n, (what, _) in more.get(k, {}).items() if n not in c[k]}}))
        if not search:
            by = {}
            for kind, n, *_ in every: by.setdefault(kind, []).append(n)
            return "\n".join([*(f"{k}: {', '.join(v)}" for k, v in by.items()), f"easings: {', '.join(c['easings'])}", f"fonts: {len(c['fonts'])}, search for a name",
                              "`search` with a name gives its settings"])
        q = search.lower().strip(); hits = [e for e in every if q == e[1].lower()] or [(kind, f"{n}.{q}", "", x[q] if isinstance(x[q], dict) else {"value": x[q]}) for kind, n, _, x in every if kind == "settings of" and q in x] or [e for e in every if q in f"{e[0]} {e[1]} {e[2]}".lower()]
        fonts = [f for f in c["fonts"] if q in f.lower()]
        inside = [n for n, s in ready.items() if q in s.lower() and not any(e[1] == n for e in hits)]      # "thin line", "ponytail": said in the page itself
        if not hits and not fonts and not inside: raise Say(f"Nothing is called “{search}”. Without `search` you get all names")
        out = [f"{kind} {n}: {doc}\n{json.dumps({k: v for k, v in x.items() if k not in ('name', 'doc', 'description', 'path', 'builtin', 'label')}, ensure_ascii=False)}" if len(hits) <= 8 else f"{kind} {n}: {doc}" for kind, n, doc, x in hits[:60]]
        return "\n".join(out + (["fonts: " + ", ".join(fonts[:60])] if fonts else []) + [f"also in the ready page {n}: `guide` “{n}” has pictures and all its settings" for n in inside])

    def guide(self, topic=None):
        def read(p):
            with open(p, encoding="utf-8") as f: return f.read()
        moves = next(iter(glob.glob(os.path.expanduser("~/Library/CloudStorage/GoogleDrive-*/My Drive/WeVault/Tools/WeMotion/Design Moves"))), None)
        notes = {os.path.splitext(os.path.basename(p))[0]: p for p in glob.glob(os.path.join(glob.escape(moves), "*.md"))} if moves else {}
        parts, at = {}, None
        for line in read(os.path.join(ROOT, "README.md")).split("\n"):
            if line.startswith(("## ", "### ")): at = line.lstrip("# "); parts[at] = []
            if at: parts[at].append(line)
        if not topic: return read(os.path.join(ROOT, "AGENTS.md")) + "\n\n## More, by `topic`\nManual: " + "; ".join(parts) + "\nReady pages, with pictures: " + "; ".join(page.ready()) + "\nDesign moves (ideas that worked): " + ("; ".join(sorted(notes)) or "the knowledge base is not on this computer")
        q = topic.lower().strip()
        if own := next((n for n in page.ready() if q in (n.lower(), n.lower().rstrip("s"))), None):
            from PIL import Image
            said, pics = page.about(own); return [{"type": "text", "text": said}, *(x for p in pics for x in ({"type": "text", "text": os.path.splitext(os.path.basename(p))[0]}, self._picture(Image.open(p))))]
        for pool in (notes, parts):
            hit = next((k for k in pool if k.lower() == q), None) or next((k for k in pool if q in k.lower()), None)
            if hit: return read(pool[hit]) if pool is notes else "\n".join(pool[hit])
        hit = [k for k, ls in parts.items() if any(l.lower().startswith(f"**{q}") for l in ls)]      # a part of a chapter
        if hit:
            ls = parts[hit[0]]; i = next(i for i, l in enumerate(ls) if l.lower().startswith(f"**{q}")); j = next((j for j in range(i + 1, len(ls)) if ls[j].startswith("**")), len(ls))
            return f"From the chapter “{hit[0]}”:\n" + "\n".join(ls[i:j])
        raise Say(f"There is no topic “{topic}”. Without `topic` you get the page with the list")


class Agent:
    def __init__(self): self.name, self.seen, self.checked, self.own = "Agent", None, {}, Work()

    def work(self, do, **args):
        try: return ask(cmd="engine", wait=110, do=do, args=args)["result"]
        except Closed: return getattr(self.own, do)(**args)

    # the live project, or a file when a project is named and not open
    def live(self):
        r = ask(cmd="project"); return r["project"], r

    def scene(self, project=None):
        """(scene, folder, state or None when it is read from its file)"""
        try: s = ask(cmd="state")
        except Closed:
            if project is None: raise
            s = {}
        if project is None or s.get("open") and s.get("name") == project:
            spec, s = self.live(); return spec, s.get("dir"), s
        return [*self.work("scene", root=self.library(s), project=project), None]

    @staticmethod
    def library(s=None): return (s or {}).get("library") or reviews.library()

    def know(self, s): self.seen = (s.get("dir"), s["revision"])

    def found(self, spec, folder, revision=None):
        """What check says, kept for the version it was asked about."""
        k = (folder, revision)
        if revision is None or k not in self.checked:
            r = self.work("check", spec=json.loads(json.dumps(spec)), folder=folder)
            if revision is None: return r
            self.checked = {k: r}
        return self.checked[k]

    # --- tools

    def status(self):
        s = ask(cmd="state")
        if not s["open"]: return f"The app shows the project list. Library: {s['library']}. `list_projects`, `open_project`, `create_project`."
        at = lambda l: f"{l['index']} “{l['name']}”"
        return "\n".join(x for x in (
            f"Open project: {s['name']} ({s.get('dir')})",
            f"Open slide: {' > '.join(map(at, s['slide'])) or 'the project itself'}, {_num(s['duration'])} s long, playhead at {_num(round(s['time'], 2))} s of it",
            "Selected there: " + (", ".join(f"{at(l)} ({l['type']})" for l in s["selected"]) or "nothing"),
            f"Marked range: {_num(round(s['range'][0], 2))}-{_num(round(s['range'][1], 2))} s" if s.get("range") else "",
            "Quick marks: " + ", ".join(map(str, s["quick_marks"])) + ". `quick_marks` shows them, `here` tells all about one" if s.get("quick_marks") else "",
            f"It stopped at an error, the person sees it now: {s['stopped']}" if s.get("stopped") else "",
            "“This”, “here” in the person's words mean the selected layer, the open slide, the playhead or the range.") if x)

    def list_projects(self, without=()):
        try: root = self.library(ask(cmd="state"))
        except Closed: root = self.library()
        return f"Library: {root} (a name with / is a workspace, its projects follow)\n{self.work('projects', root=root, without=list(without))}"

    def open_project(self, name):
        ensure_app(); s = ask(cmd="open", name=name); return f"Open: {s['name']}. " + self.read_scene()

    def create_project(self, name, width=1920, height=1080, workspace=None):
        ensure_app(); s = ask(cmd="create", name=name, width=width, height=height); self.know(s)
        put = "\n" + self.work("put", root=self.library(s), project=os.path.basename(s["dir"]), workspace=workspace) if workspace else ""
        return f"Made and opened: {s['name']} ({s['dir']}), {_num(width)}x{_num(height)}, empty" + put

    def read_scene(self, at=None, key=None, deep=False, project=None):
        spec, folder, s = self.scene(project)
        if s: self.know(s)
        if not at and not key and not deep:
            top = {k: v for k, v in spec.items() if k not in ("layers", "shared")}
            files = {}
            for l in _media(spec): files.setdefault(resolve(l["src"], {"_base": folder}), title(l))
            said = [files[p] for p in self.work("noted", path=list(files))] if files else []
            return f"{text(top)}\nlayers (the first lies lowest; at: their names or numbers):\n{outline(spec)}" + (f"\nshared slides: {', '.join(spec['shared'])}" if spec.get("shared") else "") + (f"\nlines of the script that nobody says on the picture yet: {', '.join(str(l.get('id')) for l in left)}" if (left := script.waiting(spec)) else "") + (f"\nnoted when they were made (spoiled seconds, what to hide), read each with `at` before you work with it: {', '.join(f'“{x}”' for x in said)}" if said else "")
        d = find(spec, at or [])[0]
        if key:
            k = _keys(key); d = _owner(spec, at or [], k)[0]
            for x in k: d = _step(d, x)
            return text(d)
        if deep: return text(d)
        more = ""
        if d is spec or d.get("type") == "slide": more = f"\nlayers:\n{outline(spec, d, 1)}"
        if d.get("use") is not None: d = {**{k: v for k, v in holder(d, spec).items() if k != "layers"}, **d}; more += "\n(a linked copy: a change in its content changes every copy)"
        if d.get("type") in ("image", "video") and d.get("src"): more += self.work("noted", path=resolve(d["src"], {"_base": folder}))
        return text({k: v for k, v in d.items() if k not in ("layers", "shared")}) + more

    def edit_scene(self, summary, operations, check_only=False):
        if not isinstance(operations, list) or not operations: raise Say("`operations` is a list with at least one operation")
        by_number = any(isinstance(x, int) or str(x).isdigit() for o in operations if isinstance(o, dict) for k in ("at", "to") for x in (o.get(k) if isinstance(o.get(k), list) else [o.get(k)]))
        return self._edit(summary, lambda after, folder: change(after, operations), by_number, check_only)

    def _edit(self, summary, work, by_number=False, check_only=False):
        """`work(scene, folder)` changes the live scene and gives the way to what it touched; as one step of undo."""
        if not str(summary).strip(): raise Say("`summary` is what the person reads about this change, it cannot be empty")
        for _ in range(4):
            spec, s = self.live(); now = (s.get("dir"), s["revision"])
            if self.seen is None or self.seen[0] != now[0]: raise Say(f"The open project is “{s['name']}” and you have not read it. `read_scene` first")
            if by_number and self.seen != now: raise Say("The person changed the project since you read it, so numbers of layers may be others now. `read_scene` again, or use names")
            before = self.found(spec, now[0], now[1]); after = json.loads(json.dumps(spec)); way = work(after, now[0]); keep_locked(spec, after)
            if after == spec: return "Nothing changes: it is already like that"
            got = self.found(after, now[0]); had = Counter((x["level"], x["text"]) for x in before); new = []
            for x in got:
                if had[(x["level"], x["text"])] > 0: had[(x["level"], x["text"])] -= 1
                else: new.append(x)
            if any(x["level"] == "error" for x in new): raise Say("Nothing was changed, because of new errors:\n" + check.report(new))
            tail = "\nTo know:\n" + check.report(new) if new else ""
            if check_only: return "It would work, nothing was changed yet" + tail
            r = ask(cmd="apply", project=after, revision=now[1], summary=str(summary).strip(), agent=self.name, place=way)
            if r.get("changed"): continue      # the person was quicker
            other = self.seen != now; self.know(r)
            return "Done, as one step of undo." + (" The person had changed something since you read the project, their change is kept." if other else "") + " `look` at it." + tail
        raise Say("The person is changing the project right now. Try again in a moment")

    def change_style(self, at, style, summary, over=False):
        said = []
        def work(after, folder):
            new, text_ = self.work("restyle", spec=after, at=at, style=style, over=over); after.clear(); after.update(new); said[:] = [text_]; return find(after, at)[2]
        r = self._edit(summary, work, any(not isinstance(x, str) or x.isdigit() for x in at)); return "\n".join([*said, r])

    def templates(self, name=None): return self.work("templates", name=name)

    def use_template(self, name, summary, at=(), line=None, to_line=None, start=None, text=None, style=None, places=None, called=None, colors=None):
        said = []
        if line is None and start is None: raise Say("Say where it begins: `line`, a line of the song, or `start`, seconds of the slide it goes into")
        def work(after, folder):
            l, styles, say = self.work("use_template", spec=after, folder=folder, name=name, at=list(at), line=line, to_line=to_line, start=start, text=text, style=style, files=places, called=called, colors=colors)
            for k, v in styles.items(): after.setdefault("styles", {}).setdefault(k, v)
            said[:] = [f"“{l['name']}” stands at {_num(l['start'])}-{_num(round(l['start'] + l['duration'], 2))} s. It is an ordinary slide now, change in it what you like.", *say]; return _insert(after, list(at), l, None)
        r = self._edit(summary, work, any(not isinstance(x, str) or x.isdigit() for x in at)); return "\n".join([*said, r])

    def undo(self): s = ask(cmd="undo"); self.know(s); return "Your last change is taken back"

    def show(self, slide=None, time=None, layer=None):
        for _ in range(4):
            spec, s = self.live(); way = find(spec, slide or [])[2]
            if way and find(spec, slide)[0].get("type") != "slide": raise Say("`slide` leads to a layer that is not a slide")
            pick = None if layer is None else find(spec, [*(slide or []), layer])[2][-1]
            r = ask(cmd="show", slide=way, revision=s["revision"], **({} if time is None else {"time": time}), **({} if pick is None else {"select": pick}))
            if not r.get("changed"): return self.status()
        raise Say("The person is changing the project right now. Try again in a moment")

    def look(self, times=None, start=None, end=None, count=None, slide=None, project=None):
        spec, folder, s = self.scene(project)
        return self.work("look", spec=spec, folder=folder, times=times, start=start, end=end, count=count, slide=slide, here=s and {"time": s["time"], "slide": s["slide"]})

    def here(self, time=None, mark=None, slide=None, project=None):
        spec, folder, s = self.scene(project)
        return self.work("here", spec=spec, folder=folder, time=time, mark=mark, slide=slide, open=s and {"time": s["time"], "slide": s["slide"]})

    def quick_marks(self, start=1, project=None): spec, folder, s = self.scene(project); return self.work("quick_marks", spec=spec, folder=folder, start=start)
    def mark(self, marks=(), remove=(), slide=None):
        """The agent's own quick marks: numbered on from the last one of the project, always with a comment and its name."""
        if not marks and not remove: raise Say("Give `marks`, `remove` or both")
        got, spec = [], self.live()[0]
        for m in marks:
            t, words = (m.get("time"), str(m.get("text") or "").strip()) if isinstance(m, dict) else (None, "")
            if isinstance(t, bool) or not isinstance(t, (int, float)) or not words: raise Say("each of `marks` needs `time` (seconds) and `text` (what the person should look at and why)")
            got.append((float(t), words))
        numbers = []
        def work(after, folder):
            from motion import here
            whose = {m[0]: m[4] for m in here.marks(after)}; numbers.clear()
            for n in remove:
                if n not in whose: raise Say(f"There is no quick mark {n}")
                if not whose[n]: raise Say(f"Quick mark {n} is the person's, it stays")
            def clear(d):
                if isinstance(d.get("quick_marks"), list):
                    d["quick_marks"] = [m for m in d["quick_marks"] if not (isinstance(m, dict) and m.get("n") in remove)]
                    if not d["quick_marks"]: d.pop("quick_marks")
                for l in [*(d.get("layers") or []), *(d.get("shared") or {}).values()]:
                    if isinstance(l, dict): clear(l)
            if remove: clear(after)
            if not got: return []
            d, _, way = find(after, slide) if slide else (after, None, [])
            if slide and d.get("type") != "slide": raise Say(f"“{title(d)}” is no slide")
            if d.get("use") is not None: d = holder(d, after)
            end = d.get("active_until") if slide else d.get("duration")
            for t, _ in got:
                if t < 0 or isinstance(end, (int, float)) and t > end: raise Say(f"{_num(t)} s is outside, it goes from 0 to {_num(end)} s")
            n = max(whose, default=0)
            for t, words in got: n += 1; numbers.append(n); d.setdefault("quick_marks", []).append({"n": n, "t": round(t, 3), "text": words, "by": self.name})
            return way
        said = "; ".join(x for x in (f"{len(got)} {'mark' if len(got) == 1 else 'marks'} to look at" if got else "", "marks removed: " + ", ".join(map(str, remove)) if remove else "") if x)
        r = self._edit(said[0].upper() + said[1:], work)
        return r.replace(" `look` at it.", f" The numbers: {', '.join(map(str, numbers))}. Name them when you write to the person." if numbers else "")

    def errors(self, project=None): spec, folder, s = self.scene(project); return self.work("errors", spec=spec, folder=folder)
    def check_frames(self, start=0.0, end=None, project=None): spec, folder, s = self.scene(project); return self.work("check_frames", spec=spec, folder=folder, start=start, end=end)

    def render(self, formats=None, quality=None, mbps=None, scale=None, name=None, folder=None, start=None, end=None, replace=None):
        given = {k: v for k, v in dict(formats=formats, quality=quality, mbps=mbps, scale=scale, name=name, folder=folder, start=start, end=end, replace=replace).items() if v is not None}
        s = ask(cmd="render", agent=self.name, **given)
        return f"It renders “{s['project']}” ({s['what']}) into {s['folder']}. Ask `render_status` until it is done: a whole song takes minutes. The project can be worked on meanwhile, the video is made of what it was now."

    def stop_render(self): ask(cmd="render_stop"); return "Stopped, there is no new file"

    def render_status(self, wait=40):
        s = ask(cmd="render_state"); end = time.time() + min(max(wait, 0), 50)
        while s["state"] == "running" and time.time() < end: time.sleep(min(1, max(end - time.time(), 0))); s = ask(cmd="render_state")
        if s["state"] == "none": return "Nothing was rendered since the app was started"
        what = f"“{s['project']}” ({s['what']}), started by {s.get('by') or 'the person'}"; took = lambda x: f"{x:.0f} s" if x < 100 else f"{x / 60:.0f} min"
        if s["state"] == "running":
            p = s.get("progress") or 0
            return f"Not done yet: {p:.0%} of {what}" + (f", about {took(s['seconds'] * (1 - p) / p)} left. Ask again then" if p > .02 else ", it has just begun")
        if s["state"] == "done": return f"Done in {took(s['seconds'])}: {what}\n" + "\n".join(f["path"] + (f", {f['bytes'] / 1e6:.1f} MB" if f["bytes"] else "") for f in s["files"])
        if s["state"] == "stopped": return f"Stopped, there is no new file: {what}"
        raise Say(f"The render failed, there is no new file: {what}\n{s.get('error')}")

    def find_mouths(self, at): spec, folder, s = self.scene(); return self.work("mouths", spec=spec, folder=folder, at=at)
    def bubble_spot(self, at, time=None): spec, folder, s = self.scene(); return self.work("bubble_spot", spec=spec, folder=folder, at=at, time=time)

    def song_words(self, slide=None, search=None, project=None): spec, folder, s = self.scene(project); return self.work("words", spec=spec, folder=folder, slide=slide, search=search)

    def _folder(self):
        s = ask(cmd="state")
        if not s["open"] or not s.get("dir"): raise Say("No project is open in WeMotion")
        return s["dir"]

    def add_files(self, files): return self.work("add_files", files=files, folder=self._folder())
    def add_song(self, word_timing_file=None, audio=None, name=None): return self.work("add_song", d=self._folder(), word_timing_file=word_timing_file, audio=audio, name=name)
    def catalog(self, search=None): return self.work("catalog", search=search)
    def guide(self, topic=None): return self.work("guide", topic=topic)

    def check(self, project=None):
        spec, folder, s = self.scene(project); return check.report(self.found(spec, folder, s and s["revision"]))

    def reviews(self, project=None, without=()):
        try: root = self.library(ask(cmd="state"))
        except Closed: root = self.library()
        return self.work("reviews", root=root, project=project, without=list(without))


# --- what the agent is offered

def _t(name, doc, props=None, need=(), read=True):
    return {"name": name, "description": doc, "inputSchema": {"type": "object", "properties": props or {}, "required": list(need), "additionalProperties": False},
            "annotations": {"readOnlyHint": read, "destructiveHint": False, "openWorldHint": False}}


STR, NUM_, INT, BOOL = ({"type": t} for t in ("string", "number", "integer", "boolean"))
AT = {"type": "array", "items": {"type": ["string", "integer"]}, "description": "Way to a layer: names or numbers of layers from the project down, e.g. [\"Trio\", \"Girl\"]. [] = the project"}
WHICH = {**STR, "description": "Another project of the library, read from its file. Leave it out for the open one"}
WITHOUT = {"type": "array", "items": STR, "description": "Workspaces to leave out, e.g. [\"Tests\"]"}
TOOLS = [
    _t("status", "What is open in WeMotion right now: project, slide, selected layers, playhead, marked range. Ask it when the person says “this”, “here”, “selected”."),
    _t("guide", "How to work in WeMotion: one page without `topic`; with it a chapter of the manual, a design move or a ready page, by the names on that page. “Girls”: ready drawn heroines, with pictures of their styles and all settings.", {"topic": STR}),
    _t("list_projects", "Names of the projects in the library, by workspaces (folders of the list).", {"without": WITHOUT}),
    _t("open_project", "Opens a project in the app (starts the app when needed). It takes the person away from what they have open: only when they asked for this project.", {"name": STR}, ["name"], False),
    _t("create_project", "Makes an empty project in the library and opens it in the app.", {"name": STR, "width": INT, "height": INT, "workspace": {**STR, "description": "Folder of the project list; Tests for experiments"}}, ["name"], False),
    _t("read_scene", "The live scene. Without arguments: settings and an outline of all layers. With `at`: all settings of one layer. With `key`: one value, e.g. \"effects.0\". `deep`: everything inside too, long.",
       {"at": AT, "key": STR, "deep": BOOL, "project": WHICH}),
    _t("edit_scene", "Changes the open project, all operations together as one step of undo that the person sees. Each has `op`:\n"
       "set {at, key, value}: key is a path with dots (\"position\", \"in.preset\", \"effects.0.color\", \"effects.+\" = one more in a list)\n"
       "remove {at, key}: a setting; remove {at}: the layer\n"
       "add {at, layer, index}: a new layer into the slide `at` ([] = the project); index 0 = lowest, left out = on top\n"
       "move {at, index, to}: another place in the list, or into the slide `to`\n"
       "When a layer is there: `start` and `duration` (none = to the end), on every kind. Several in a row need no slides, only their times. Nothing else moves when one is moved.\n"
       "The active zone, what can get into the video, ends at `duration` of the project and at `active_until` of a slide (its own seconds). Only the person moves it; what lies later is kept aside on purpose, leave it.\n"
       "It is checked first: with a new error nothing is changed. Keep one idea per call.",
       {"summary": {**STR, "description": "One short sentence for the person: what changes and why, in their language"},
        "operations": {"type": "array", "items": {"type": "object", "properties": {"op": {"enum": ["set", "remove", "add", "move"]}, "at": AT, "key": STR, "value": {"type": ["string", "number", "boolean", "object", "array", "null"]}, "layer": {"type": "object"}, "index": INT, "to": AT}, "required": ["op"]}},
        "check_only": {**BOOL, "description": "Only say whether it would work"}}, ["summary", "operations"], False),
    _t("look", "Frames of the live scene as a picture. `times`: one moment large, or up to 12 on a sheet; or `count` frames between `start` and `end`. Without anything: where the playhead is. "
       "With `slide` the seconds are of that slide, the picture is still the whole one.", {"times": {"type": "array", "items": NUM_}, "start": NUM_, "end": NUM_, "count": INT, "slide": AT, "project": WHICH}),
    _t("here", "What is on the picture at one moment, worked out for you: the frame with small ones of the second before, the slide and its own second, the line that is sung, every layer that is seen with its `at`, its size and place, what covers it, what is just coming, going or in a transition, and what the person noted there. "
       "Take it before you search in the scene yourself. `mark`: a quick mark by its number; `time`: seconds of the project, or of `slide`; without anything where the playhead is.", {"mark": INT, "time": NUM_, "slide": AT, "project": WHICH}),
    _t("quick_marks", "All quick marks: numbered flags that the person set while watching, where they want to talk about something, and those of agents (`mark`), with their comments. One sheet of small pictures, with the number and the second under each, and one line for each with the file of its picture. Show them in the chat with your own means: the sheet for “show all marks”; when you go through the marks, each picture at once beside what you say about it, without being asked. Then `here` with `mark` for the one you talk about. The person's stay there unless they ask.", {"start": {**INT, "description": "From this number on, when there are more than 24"}, "project": WHICH}),
    _t("mark", "Sets quick marks of your own where you are not sure and the person should look: orange flags on the timeline, the comment opens under the pointer. For the end of your work, instead of a list of seconds in the chat. Only real doubts, a few: what is there, why you are not sure, and until when to look if it is longer than a moment. "
       "`text` in the person's language, one or two sentences. `time`: seconds of the project, or of `slide`. `remove`: numbers of marks of agents that are settled; the person's stay.",
       {"marks": {"type": "array", "items": {"type": "object", "properties": {"time": NUM_, "text": STR}, "required": ["time", "text"]}}, "remove": {"type": "array", "items": INT}, "slide": AT}, (), False),
    _t("song_words", "The words of the song heard in the project or in a `slide`, line by line with their seconds there, and its beats. To let a layer come exactly on a word or a beat and stay with it when the song moves, "
       "set its `pin` instead of its times: {start: {word: Fine, line: <the whole line>, n: 1}, end: {the same, edge: end | line}} or {start: {beat: 34}, end: {beat: 36}}; `plus` = seconds later. `n` counts this word in such lines. "
       "Without `end` its `duration` counts.", {"slide": AT, "search": {**STR, "description": "Only lines with this in them"}, "project": WHICH}),
    _t("find_mouths", "Finds the mouths in a picture or a clip, for the tails of speech bubbles: gives `points` to set on that layer. Changes nothing.", {"at": AT}, ["at"]),
    _t("bubble_spot", "Proposes a free place for a speech bubble that is in the scene already: near its speaker, off the faces and other bubbles, as long as it is there, and read after the bubbles before it. Go line by line in the order they are said and set each place before the next. Changes nothing.",
       {"at": AT, "time": {**NUM_, "description": "Only this second of the slide the bubble lies in; without it, all the time that it is there"}}, ["at"]),
    _t("show", "Takes the person to a place in the app: opens a slide, sets the playhead, selects a layer in it. Changes nothing in the project.", {"slide": AT, "time": NUM_, "layer": {"type": ["string", "integer"]}}, (), False),
    _t("templates", "Ready stagings to put clips and words into: what happens in each, when to take it, its places and its styles. With `name` also a picture of it in every style. Look here before you build an entrance, a loud line or a row of pictures by hand.", {"name": STR}),
    _t("use_template", "Puts a template into the open project as an ordinary slide, everything in it can be changed afterwards. With `line` its things come on the words of that line and stay tied to them; without a song line give `start`, then it goes by beats. "
       "Then `look` at a few moments of it: is a face covered, does a clip begin at a good second.",
       {"name": STR, "summary": {**STR, "description": "One short sentence for the person: what comes and why, in their language"}, "at": {**AT, "description": "The slide it goes into; [] = the project"}, "line": {**STR, "description": "The whole line of the song it is made for, `song_words` has them. Sung more than once: the first after `start`"},
        "to_line": {**STR, "description": "The last line, when it is made for several"}, "start": NUM_, "text": {**STR, "description": "Only without `line`: words that follow each other, `GO GO | GIRL`"}, "style": STR,
        "places": {"type": "object", "description": "What stands in the places: {\"Heroine\": \"/full/path.mp4\"} or with settings of the clip {\"Heroine\": {\"src\": ..., \"from\": 1.2, \"speed\": 1.2}}. A figure is found and fitted by itself"}, "called": {**STR, "description": "Name of the new slide"},
        "colors": {"type": ["string", "object"], "description": "For a template with colors of its own (Scenery): a ready set by its name, `project`, or {main: \"#F2709C\", bright, warm, dark, cool, light}. Take them from the clothes of the people who stand before it"}}, ["name", "summary"], False),
    _t("change_style", "Gives everything with a `role` in a slide (or in the project, `at` []) the look of another style: colors by their roles, edges, stripes, fonts. Places and motion stay. What the person changed by hand stays, too, unless `over`. `catalog` with “style” has the styles and the roles.",
       {"at": AT, "style": STR, "summary": {**STR, "description": "One short sentence for the person, in their language"}, "over": {**BOOL, "description": "Also what was changed by hand. Only when they asked for it"}}, ["at", "style", "summary"], False),
    _t("undo", "Takes back your last change. The person's own changes are never taken back.", read=False),
    _t("check", "What is wrong in the scene: misspelled settings, unknown names, missing files and fonts.", {"project": WHICH}),
    _t("check_frames", "Draws the whole project small, all along and inside every transition and every way in and out, and gives all errors at once with their seconds. `check` only reads the scene, this finds what breaks while a frame is made. Run it before you say that something is done. Takes up to a minute and a half.", {"start": NUM_, "end": NUM_, "project": WHICH}),
    _t("errors", "Errors that the person ran into while watching or rendering this project, with the seconds, the place and the reason, and whether they are still there. For “it was red”, “look at the errors”.", {"project": WHICH}),
    _t("render", "Starts the finished video of the whole open project, in the app, into the folder that is set there (usually `renders` of the project). Only when the person asks for the finished video, with `check_frames` before it. To see or show how a few seconds move: `start` and `end`, quality small, scale 0.5, and a `folder` outside of the project. It answers at once, `render_status` says when it is done and gives the files. "
       "What is left out is as the person has set it at the gear beside Render. A file that is there is never replaced: the new one is then called `name 2`, `render_status` says how. With `folder` the app puts it where the person wants it, such as the folder of the song; anything else with the finished file is your own work.",
       {"formats": {"type": "array", "items": {"enum": ["mp4", "mov", "webm", "png"]}, "description": "mp4 = the finished video with its sound. mov = transparent, for editing, without sound, about 0.75 GB a minute. webm = transparent, small, without sound. png = frames"},
        "quality": {"enum": ["small", "normal", "high", "best"], "description": "Of the mp4: 3, 6, 12 or 24 Mbit/s at 1080p; normal is about 47 MB a minute"}, "mbps": {**NUM_, "description": "Instead of `quality`: megabits a second. Megabytes of the file = this * seconds / 8"},
        "scale": {**NUM_, "description": "1 = the size of the project, 0.5 = half"}, "name": {**STR, "description": "Name of the file without its ending; left out: the name of the project"},
        "folder": {**STR, "description": "Full path of a folder that is there, instead of the usual one"}, "start": {**NUM_, "description": "Only a part: seconds of the project; they come into the name of the file"}, "end": NUM_,
        "replace": {**BOOL, "description": "Take the place of a file of the same name. Only when the person said so"}}, (), False),
    _t("render_status", "How far the finished video is, and when it is done its files with their sizes, or why it failed. Waits up to `wait` seconds (40, at most 50) for the end and says how long it still takes; then ask again.", {"wait": NUM_}),
    _t("stop_render", "Ends the render of the finished video, when an agent started it. A file of before stays.", read=False),
    _t("add_files", "Copies pictures, clips, sounds or SVG files into the open project and gives the `src` for a layer. Large clips can also be used with their full path, without a copy. When a file carries a note from when it was made (spoiled seconds, what to hide), it is shown: go by it. The folder of a web page (with its asset.json, `guide` “Web pages”) gives the `page` for a layer of type video.",
       {"files": {"type": "array", "items": STR, "description": "Full paths"}}, ["files"], False),
    _t("add_song", "Brings a song into the open project and finds its beats, for lyrics and moves on the beat. Music that is only heard is a layer of the type sound instead. `word_timing_file`: the JSON answer of WeSuno's get_word_timing saved as a file (words and sound); `audio`: only a sound file. Gives the `music` block to set.",
       {"word_timing_file": STR, "audio": STR, "name": {**STR, "description": "Folder name for a second song"}}, (), False),
    _t("catalog", "Every name that exists: presets, transitions, effects, edges, shapes, looks, fonts, behaviours. Without `search` only names; with it the settings of what matches, also of one setting by its name (\"slant\").", {"search": STR}),
    _t("reviews", "Stars and notes the person gave to finished projects. Only when they ask what worked before: first the list (without the workspace Tests), then one `project`.", {"project": STR, "without": WITHOUT}),
]
NAMES = {t["name"]: t for t in TOOLS}


def call(agent, name, args):
    tool = NAMES.get(name)
    try:
        if not tool: raise Say(f"There is no tool “{name}”")
        extra = set(args) - set(tool["inputSchema"]["properties"]); less = [k for k in tool["inputSchema"]["required"] if k not in args]
        if extra or less: raise Say(f"{name}: " + "; ".join(x for x in (f"unknown {sorted(extra)}" if extra else "", f"needs {less}" if less else "") if x))
        r = getattr(agent, name)(**args); return {"content": r if isinstance(r, list) else [{"type": "text", "text": r}]}
    except Say as e: return {"content": [{"type": "text", "text": str(e)}], "isError": True}
    except Exception as e:
        import traceback; traceback.print_exc()
        return {"content": [{"type": "text", "text": f"{type(e).__name__}: {e}"}], "isError": True}


def answer(agent, m):
    """The reply to one message, None when it needs none."""
    if not isinstance(m, dict): return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "not a request"}}
    way, p, i = m.get("method"), m.get("params") or {}, m.get("id")
    if i is None or way is None: return None
    if way == "initialize":
        who = p.get("clientInfo") or {}; agent.name = who.get("title") or {"claude-code": "Claude", "codex-mcp-client": "Codex"}.get(who.get("name"), who.get("name")) or "Agent"
        r = {"protocolVersion": p.get("protocolVersion") or "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "wemotion", "version": "1"}, "instructions": INSTRUCTIONS}
    elif way == "ping": r = {}
    elif way == "tools/list": r = {"tools": TOOLS}
    elif way == "tools/call": r = call(agent, p.get("name"), p.get("arguments") or {})
    else: return {"jsonrpc": "2.0", "id": i, "error": {"code": -32601, "message": f"unknown method {way}"}}
    return {"jsonrpc": "2.0", "id": i, "result": r}


def main():
    os.environ.setdefault("WEMOTION_LOOKS", looks.user_dir())
    out, sys.stdout = sys.stdout, sys.stderr       # what the engine prints must not get between the messages
    agent = Agent()
    for line in sys.stdin:
        if not line.strip(): continue
        try: m = json.loads(line)
        except ValueError: r = {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "not JSON"}}
        else: r = answer(agent, m)
        if r is not None: out.write(json.dumps(r, ensure_ascii=False) + "\n"); out.flush()


if __name__ == "__main__": main()
