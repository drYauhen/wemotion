"""Helpers for the GUI shell: preset catalog, YAML saving, preview server mode."""
import ast, copy, glob, inspect, json, math, os, queue, re, shutil, sys, threading, traceback
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from . import arrange, bubble, collage, easing, edges, frames, palette, presets, relay, restyle, ribbon, transitions
from .graphics import FONT_DIRS

_PARAM_RE = re.compile(r'k\.get\(\s*"(\w+)"\s*,\s*([^()]+?|\[[^\]]*\])\s*\)')


def _params(fn, key=None):
    """A preset's parameters and defaults: the declared schema first, then the k.get("name", default) calls in its code."""
    out = {n: p.default for n, p in presets.SCHEMA.get(key, {}).items()}
    for name, default in _PARAM_RE.findall(inspect.getsource(fn)):
        try: out.setdefault(name, ast.literal_eval(default))
        except Exception: out.setdefault(name, default)
    return out


def _schema(fn, key):
    """Full schema per parameter: {default, type, min?, max?, doc?, unit?}. Undeclared ones carry default + type only."""
    decl = presets.SCHEMA.get(key, {})
    return {n: (decl[n].to_json() if n in decl else {"default": d, "type": type(d).__name__})
            for n, d in _params(fn, key).items()}


def _doc(fn):
    return (inspect.getdoc(fn) or "").split("\n")[0]


def fonts():
    names = set()
    for d in FONT_DIRS:
        if not os.path.isdir(d): continue
        for ext in ("ttf", "otf", "ttc"):
            for p in glob.glob(os.path.join(d, "**", f"*.{ext}"), recursive=True):
                n = os.path.splitext(os.path.basename(p))[0]
                if "[" not in n: names.add(n)   # variable font files are listed by their named styles below
    from .graphics import variable_fonts
    names.update(variable_fonts())
    return sorted(names, key=str.lower)


def catalog():
    return {
        "enter": [{"name": n, "easing": presets.DEFAULTS[n]["easing"], "pivot": presets.DEFAULTS[n]["pivot"],
                   "duration": presets.DEFAULTS[n].get("duration"), "out_easing": presets.DEFAULTS[n].get("out_easing", "inCubic"),
                   "params": _params(fn, n), "schema": _schema(fn, n), "doc": _doc(fn)} for n, fn in presets.ENTER.items()],
        "react": [{"name": n, "params": _params(fn, "react:" + n), "schema": _schema(fn, "react:" + n), "doc": _doc(fn)}
                  for n, fn in presets.REACT.items()],
        "transitions": [{"name": n, "easing": transitions.DEFAULTS[n]["easing"], "duration": transitions.DEFAULTS[n]["duration"],
                         "params": _params(fn, "transition:" + n), "schema": _schema(fn, "transition:" + n), "order": list(_params(fn, "transition:" + n)), "doc": _doc(fn)}
                        for n, fn in transitions.TRANSITIONS.items()],
        "collage": {k: [{"name": n, "params": _params(fn, "collage:" + n), "schema": _schema(fn, "collage:" + n), "doc": _doc(fn)} for n, fn in w.items()]
                    for k, w in (("in", collage.IN), ("middle", collage.MIDDLE), ("out", collage.OUT))},
        "edges": edges.listing(), "frames": frames.listing(),
        **{k: {n: p.to_json() for n, p in presets.SCHEMA[k].items()} for k in ("panels", "state", "camera", "carousel", "relay", "travel", "passes", "bubble", "inset", "ribbon", "stripes")}, "colors": palette.USUAL, "color_sets": [{"name": n, "colors": c} for n, c in palette.SETS.items()],
        "fields": {k: [{"key": n, **p.to_json()} for n, p in presets.SCHEMA[k].items()] for k in ("ribbon", "stripes")},
        "all_styles": restyle.listing(), "roles": [{"name": n, "doc": d} for n, d in restyle.ROLES.items()],
        "easings": list(easing.EASINGS),
        "formats": ["mp4", "mov", "webm", "png"],
        "fonts": fonts(),
    }


# key order in saved YAML, so the file reads naturally
_ORDER = ["type", "name", "role", "style", "template", "off", "hidden", "locked", "place", "line", "text", "kind", "to", "point", "reach", "paper", "padding", "src", "shape", "font", "box", "size", "only", "width", "crop", "figures", "scale", "radius", "line_height", "tracking",
          "align", "position", "pivot", "color", "gradient", "gradient_bands", "stripes", "ribbon", "stroke", "shadow", "outline", "edge", "pieces",
          "ground_shadow", "clock", "from", "to", "speed", "backwards", "hold_length", "full_length", "end", "sound", "volume", "fade_in", "fade_out", "poses", "pose_beats", "jitter", "split", "seed", "start",
          "duration", "pin", "transition", "panels", "states", "visit", "inset", "carousel", "relay", "travel", "inside_effects", "aside", "passes", "pose_spots", "focus", "collage", "comes_last", "strip", "track", "in", "out", "move", "animate", "effects", "clip_sound", "music", "styles", "markers", "quick_marks", "switched_off", "inside_off", "styled", "use", "layers"]
_SCENE_ORDER = ["width", "height", "fps", "name", "duration", "preview_bg", "colors", "style", "script", "tracks", "clip_sound", "music", "styles", "panels", "carousel", "relay", "travel", "inside_effects", "markers", "quick_marks", "inside_off", "effect_sets", "shared", "layers"]
_ANIM_ORDER = ["preset", "at", "delay", "duration", "stagger", "order", "easing", "params"]
_SUB_ORDER = ["width", "color", "offset", "blur", "opacity"]


def _ordered(d, order):
    keys = [k for k in order if k in d] + [k for k in d if k not in order]
    return {k: d[k] for k in keys}


def save_yaml(spec, path):
    spec = _ordered(spec, _SCENE_ORDER)
    if "layers" in spec: spec["layers"] = [_order_layer(l) for l in spec["layers"]]
    if isinstance(spec.get("shared"), dict):   # shared slides that stand nowhere any more are dropped
        from .slides import used
        keep = used(spec)
        spec["shared"] = {n: _order_layer(v) for n, v in spec["shared"].items() if n in keep}
        if not spec["shared"]: del spec["shared"]
    _dump_yaml(spec, path)


def _order_layer(l):
    l = _ordered(l, _ORDER)
    if isinstance(l.get("layers"), list): l["layers"] = [_order_layer(x) for x in l["layers"]]
    for k in ("in", "out", "transition"):
        if isinstance(l.get(k), dict): l[k] = _ordered(l[k], _ANIM_ORDER)
    for k in ("stroke", "shadow"):
        if isinstance(l.get(k), dict): l[k] = _ordered(l[k], _SUB_ORDER)
    return l


def _dump_yaml(spec, path):
    import yaml
    class Dumper(yaml.SafeDumper): pass
    def _str(d, v):  # multiline text as a | block, not a quoted string with blank lines
        return d.represent_scalar("tag:yaml.org,2002:str", v, style="|" if "\n" in v else None)
    Dumper.add_representer(str, _str)
    with open(path, "w", encoding="utf-8") as f:
        yaml.dump(spec, f, Dumper=Dumper, allow_unicode=True, sort_keys=False, default_flow_style=None, width=120)


def _outline(layer, base):
    from . import masks
    from .scene import resolve
    if layer.get("type") == "video":
        from . import page
        p = page.file(layer, {"_base": base})[0]
        from .video import VideoSource, _tidy
        src = VideoSource(p, {k: v for k, v in layer.items() if k not in ("outline", "edge")})
        m = masks.usable(_tidy(src.mask(src.index(0.0))))
    else: m = masks.subject_mask(resolve(layer["src"], {"_base": base}))
    if m is None: raise ValueError("no clear figure found in this picture")
    return masks.outline(m)


def _poses(req):
    """{times, paths, from, to, fps}. req: layer, scene, base, dir, times?, count? (default: so that the clip keeps its tempo)."""
    from . import page, poses
    from .music import load_music
    from .scene import resolve
    from .video import VideoSource
    layer = req["layer"]; warns = []
    src = VideoSource(page.file(layer, {"_base": req.get("base"), "fps": (req.get("scene") or {}).get("fps")})[0], layer, warns.append)
    times = req.get("times")
    if times is None:
        o = layer.get("pose_beats") or {}
        clock = load_music({**(req.get("scene") or {}), "_base": req.get("base")}, resolve)[0]
        times = poses.propose(src, req.get("count") or poses.how_many(src, clock, o.get("every", "beat"), float(layer.get("poses") or poses.EVEN)))
    return {"times": times, "paths": poses.thumbs(src, times, req["dir"], int(req.get("height", 150))), "warnings": warns,
            "from": src.a, "to": src.b, "fps": src.clip.info["fps"]}


def _figures(req):
    """{figures, paths}: the poses in a picture as windows, found (`find`) or the layer's own, with small pictures of them."""
    from . import figures, poses
    from .scene import resolve
    layer = {**req["layer"]}; p = resolve(layer["src"], {"_base": req.get("base")})
    if req.get("find"): layer["figures"] = figures.find(p)
    wins = figures.windows(layer.get("figures"))
    if not wins: raise ValueError("no figures found in this picture")
    paths = poses.thumbs(figures.FigureSource(p, layer), range(len(wins)), req["dir"], int(req.get("height", 150)))
    return {"figures": [list(f) for f in wins], "paths": paths}


def _points(req):
    """[{pose, path, box}]: a picture of every pose of a layer to mark points on (motion/points.py)."""
    from . import points
    from .scene import Scene
    l = {k: v for k, v in req["layer"].items() if k not in ("in", "out", "effects", "pieces", "start", "duration", "pin", "track", "end", "move")}
    if req["layer"].get("type") == "video" and "end" in req["layer"]: l["end"] = req["layer"]["end"]
    sc = Scene({"width": 1920, "height": 1080, "fps": 24, "duration": 1, "layers": [l]}, req.get("base"))
    return {"pictures": points.pictures(sc.layers[0], req["dir"], int(req.get("height", 900))), "warnings": sc.warnings}


def _clip_part(req):
    """The whole frame of a clip at `t`, to draw a frame on: {path, from, to, fps}; with `find` also the figures in it."""
    from . import page
    from .video import VideoSource, figures, on_gray
    l = {k: v for k, v in req["layer"].items() if k not in ("crop", "outline", "edge", "width")}
    src = VideoSource(page.file(l, {"_base": req.get("base")})[0], {**l, "width": 960})
    out = {"from": src.a, "to": src.b, "fps": src.clip.info["fps"]}
    if req.get("path"): on_gray(src.still(max(src.a, min(float(req.get("t", src.a)), src.b - 0.5 / out["fps"])))).save(req["path"]); out["path"] = req["path"]
    if req.get("find"): out["figures"] = figures(src)
    return out


def fit_slide(layer, spec, base=None, room=0.03):
    """A slide with a canvas just around what it draws: its size, its layers moved to fit, and the offset from the center of
    the old canvas to the center of the new one. The picture stays where it was. It looks at moments along the whole slide, so moving figures keep their room."""
    from .scene import Scene
    from .slides import inner
    from . import zones
    for l in layer.get("layers") or []:
        if l.get("type") == "lyrics": raise ValueError(f"{l['type']} needs the whole canvas")
    sc = Scene(inner(layer, spec), base); k = min(1.0, 480 / max(sc.w, sc.h)); box = None
    a, b = float(layer.get("from", 0)), sc.duration; n = 40
    for i in range(n + 1):
        got = sc.render(a + (b - a) * min(i / n, 0.9999), scale=k).getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
        if got: box = got if box is None else (min(box[0], got[0]), min(box[1], got[1]), max(box[2], got[2]), max(box[3], got[3]))
    if box is None: raise ValueError("the slide is empty")
    pad = room * max(box[2] - box[0], box[3] - box[1]) / k + 2 / k
    x0, y0, x1, y1 = (max(0, math.floor(box[0] / k - pad)), max(0, math.floor(box[1] / k - pad)),
                      min(sc.w, math.ceil(box[2] / k + pad)), min(sc.h, math.ceil(box[3] / k + pad)))
    made = copy.deepcopy(layer.get("layers") or [])
    for l in made:
        if l.get("type") == "zone":
            if zones._box(l): x, y, w, h = l["box"]; l["box"] = [round((x * sc.w - x0) / (x1 - x0), 4), round((y * sc.h - y0) / (y1 - y0), 4), round(w * sc.w / (x1 - x0), 4), round(h * sc.h / (y1 - y0), 4)]
            continue
        x, y = l.get("position") or [sc.w / 2, sc.h / 2]
        l["position"] = [x - x0, y - y0]
        if (l.get("move") or {}).get("origin"): l["move"]["origin"] = [l["move"]["origin"][0] - x0, l["move"]["origin"][1] - y0]
        if l.get("type") == "slide" and "use" not in l: l.setdefault("size", [sc.w, sc.h])   # keeps the canvas it had
    return {"size": [x1 - x0, y1 - y0], "layers": made, "offset": [(x0 + x1 - sc.w) / 2, (y0 + y1 - sc.h) / 2]}


def bubble_spot(spec, way, t=None, base=None):
    """A free place [x, y] for a bubble near the one who speaks. way: numbers of layers from the project down to the bubble; t: one moment, own time
    of the slide it lies in; without it, all the time that the bubble is there. It is read after the bubbles that came before it. Only the part of the slide that its panel shows counts."""
    from . import faces
    from .bubble import BubbleSprite, at_end, on_canvas, where
    from .scene import Scene
    sc = Scene(spec, base); box = [0, 0, sc.w, sc.h]
    for i in way[:-1]:
        L = sc.layers[i]; sp = L.units[0].sprite; w = getattr(sp, "window", None); k = getattr(sp, "slide", sp).k; m = on_canvas(sc, L, 0.0, True); sc = sp.scene
        back = lambda x, y: ((x - m[2]) / m[0] / k + (w[0] / k if w else 0), (y - m[5]) / m[4] / k + (w[1] / k if w else 0))      # a place around the slide -> in it
        inner = [v / k for v in w] if w else [0, 0, sc.w, sc.h]
        a, b = back(*box[:2]), back(*box[2:]); inner = [max(inner[0], a[0]), max(inner[1], a[1]), min(inner[2], b[0]), min(inner[3], b[1])]
        box = inner
    L = sc.layers[way[-1]]; sp = L.units[0].sprite if L.units else None
    if not isinstance(sp, BubbleSprite): raise ValueError("this layer is not a bubble")
    if t is not None: ts = [t]
    else: a, b = sp.span(); ts = [a, (a + b) / 2, b] if b - a > 0.6 else [a]
    others = [o for o in sc.layers if o is not L and o.units and not o.spec.get("off") and isinstance(o.units[0].sprite, BubbleSprite)]; come = lambda o: o.units[0].sprite.span()[0]
    more = any(come(L) < come(o) < ts[-1] for o in others)      # somebody answers while it is there
    hide = {id(L), *map(id, others)}; sc.order = [i for i in sc.order if id(sc.layers[i]) not in hide]; camera, views = sc.camera, []
    for t in ts:
        here, main = box, None; sc.camera = camera
        if camera and sp.way:      # a bubble of the page: what the camera sees, and the panel of the one who speaks
            from . import arrange
            from .bubble import rect
            camera.open(t); z, x, y, sides = camera.view(t); here = [x - sc.w / z / 2, y - sc.h / z / 2, x + sc.w / z / 2, y + sc.h / z / 2]
            if len(sp.way) > 1: a, b, w, h = rect(sc, sp.way[:-1]); l, u, r, d = sides.get(arrange.numbers(sc, sp.way[:-1]), (0,) * 4); main = [a + l * w, b + u * h, w * (1 - l - r), h * (1 - u - d)]
        seen = [o for o in others if o.state(o.units[0], t).get("opacity", 1) > 0.01 and (come(o) <= come(L) or len(ts) == 1 or t == ts[0])]
        known = [p for o in (L, *others) if (p := o.units[0].sprite.aim(t, False))]      # who speaks on this slide, and the other mouths of the one who does now
        if sp.way: known += [p for n in at_end(sc, sp.way).spec.get("points") or {} if "mouth" in n.lower() and (p := where(sc, sp.way, n, t))]
        sc.camera = None; views.append((here, main, sc.render(t), sp.aim(t, False), [b for o in seen for b in o.units[0].sprite.covers(t)], known, [o.units[0].sprite.body for o in seen if come(o) < come(L)]))
    each = [v[0] for v in views]; x, y, r, d = max(b[0] for b in each), max(b[1] for b in each), min(b[2] for b in each), min(b[3] for b in each)      # what is seen all the time
    if r - x < sp.body[2] or d - y < sp.body[3]: views = views[:1]; x, y, r, d = views[0][0]
    x, y, r, d = max(0, math.floor(x)), max(0, math.floor(y)), min(sc.w, math.ceil(r)), min(sc.h, math.ceil(d)); off = lambda b: [b[0] - x, b[1] - y, *b[2:]]
    px, py = faces.spot([{"img": img.crop((x, y, r, d)), "main": main and off(main), "to": tip and off(tip), "taken": [off(b) for b in taken], "mouths": [off(p) for p in known], "before": [off(b) for b in before]}
                         for _, main, img, tip, taken, known, before in views], sp.body[2:], more)
    return [px + x, py + y]


def serve():
    """Reads one JSON line from stdin, answers with one JSON line on stdout.
    {"id": 1, "cmd": "still", "scene": {...}, "t": 1.2, "path": "/tmp/f.png", "base": "/project", "bg": "#223344"}
    {"id": 2, "cmd": "catalog"}"""
    from .scene import Scene
    from . import ahead, cache, graphics, keep, page, trouble, video
    page.MAKES = False; cache.prune(); video.keep(1024)   # a changed setting builds the scene again: its clips are ready then
    scenes = OrderedDict()   # the last two: going into a slide and back does not build the project again
    ready = keep.Keep()      # and the slides in them: an edit builds only the one it was made in
    def built(req):
        ahead.files(req["scene"], req.get("base"), many)
        new = ready.build(lambda: Scene(req["scene"], req.get("base")))
        ahead.rests(new, many)
        for k in [k for k, s in scenes.items() if s.turn in ready.owners]: del scenes[k]      # they have lost slides to it; when they are asked for again, the slides go back
        return new
    out = sys.stdout; helper = None; soon, pool, many = ahead.Ahead(), ThreadPoolExecutor(4), ThreadPoolExecutor(8); lines = queue.SimpleQueue()
    def read():      # beside, so that there is something to do while nothing is asked for
        for line in sys.stdin: lines.put(line)
        lines.put(None)
    threading.Thread(target=read, daemon=True).start()
    def asked():
        while True:
            try: line = lines.get(timeout=0.03 if lines.empty() and soon.step() else None)
            except queue.Empty: continue
            if line is None: return
            yield line
    for line in asked():
        line = line.strip()
        if not line: continue
        req, tried = {}, None
        try:
            req = json.loads(line)
            cmd = req.get("cmd")
            if cmd == "hurry": continue      # it only had to lie here while a frame was drawn that gives way; no answer
            if req.get("looks_dir"): os.environ["WEMOTION_LOOKS"] = req["looks_dir"]
            if cmd == "still":
                key = json.dumps([req["scene"], req.get("base"), frames.stamp(), page.shown(req["scene"], {"_base": req.get("base"), "fps": req["scene"].get("fps")})], sort_keys=True)
                if key not in scenes:
                    scenes[key] = new = built(req); new.tell = trouble.Teller(req["scene"], req.get("base"))
                scenes.move_to_end(key); scene = tried = scenes[key]
                while len(scenes) > 2: scenes.popitem(last=False)
                at, rest = float(req.get("t", 0)), bool(req.get("rest"))
                if req.get("preview"):   # the editor: drawn at this part of its size, handed over as plain RGBA bytes
                    if not rest: ahead.ready(scene, at, pool); soon.go(scene, at)
                    with graphics.quick(req["preview"]), graphics.giving_way((lambda: not lines.empty()) if req.get("gives_way") else None):
                        img = scene.render(at, rest, req["preview"]); boxes, m, roles = scene.layout(), scene.inside_has(), scene.inside_roles()
                    with open(req["path"], "wb") as f: f.write(img.tobytes())
                else:
                    img = scene.render(at, rest); boxes, m, roles = scene.layout(), scene.inside_has(), scene.inside_roles()
                    if req.get("bg"):  # flatten onto a color (thumbnails)
                        from PIL import Image
                        flat = Image.new("RGBA", img.size, req["bg"]); flat.alpha_composite(img); img = flat
                    if req.get("max_width") and img.width > req["max_width"]:
                        k = req["max_width"] / img.width
                        img = img.resize((round(img.width * k), round(img.height * k)))
                    img.save(req["path"])
                resp = {"ok": True, "path": req["path"], "size": img.size, "frames": scene.frames, "warnings": scene.warnings,
                        "layout": boxes, "inside_moments": None if m is None else sorted(m), "inside_roles": roles, "duration": scene.duration, "slides": scene.slide_times(), "ahead": soon.busy()}
            elif cmd == "ahead":     # whether clips are still unpacked while nothing is asked for
                resp = {"ok": True, "ahead": soon.busy()}
            elif cmd == "sound":     # what is heard in all of the scene, for the editor; nothing is drawn
                from . import sound
                resp = {"ok": True, "heard": sound.wav(built(req), req["path"])}
            elif cmd == "agent":     # the part of the MCP server that needs the files (motion/agent.py)
                from . import agent
                helper = helper or agent.Work(); resp = {"ok": True, "result": getattr(helper, req["do"])(**req["args"])}
            elif cmd == "restyle":   # a slide, or the scene itself, in another style (motion/restyle.py)
                spec = req["scene"]; r = restyle.restyle(spec, spec if req.get("index") is None else spec["layers"][req["index"]], req["style"], bool(req.get("over"))); resp = {"ok": True, "scene": spec, **r}
            elif cmd == "templates":
                from . import templates
                resp = {"ok": True, "templates": templates.listing()}
            elif cmd == "own_template":      # a copy of a ready one, for the person to change
                from . import templates
                templates.own(req["name"], req["to"]); resp = {"ok": True}
            elif cmd == "use_template":
                from . import agent
                l, styles, say = agent.Work().use_template(req["scene"], req["base"], req["name"], req.get("way") or [], **req["given"]); resp = {"ok": True, "layer": l, "styles": styles, "say": say}
            elif cmd == "fill_place":   # a figure into its place, and the words over the cut when its head is cut off
                from . import templates
                l = req["slide"]; p = l
                for i in req["way"]: p = p["layers"][i]
                cut = templates.fill(p, req["src"], req["base"], req["canvas"])
                if cut is not None: templates.words_down(l, cut)
                resp = {"ok": True, "slide": l}
            elif cmd == "outline":   # the figure's outline as points a person can drag
                resp = {"ok": True, "points": _outline(req["layer"], req.get("base"))}
            elif cmd == "poses":   # poses of a video layer: found in the clip (or the given `times`), with small pictures
                resp = {"ok": True, **_poses(req)}
            elif cmd == "figures":   # the poses of the figure in a still picture
                resp = {"ok": True, **_figures(req)}
            elif cmd == "points":   # the poses of a layer, to mark points on them
                resp = {"ok": True, **_points(req)}
            elif cmd == "mouths":   # places for the points of a picture or a clip, where the mouths are
                from . import faces
                resp = {"ok": True, "points": faces.mouths(req["layer"], req.get("base"))}
            elif cmd == "bubble_spot":   # a free place for a bubble
                resp = {"ok": True, "position": bubble_spot(req["scene"], req["way"], req.get("t"), req.get("base"))}
            elif cmd == "clip_part":   # the clip's whole frame and the figures in it, to choose one of them
                resp = {"ok": True, **_clip_part(req)}
            elif cmd == "fit_slide":
                resp = {"ok": True, **fit_slide(req["layer"], req["scene"], req.get("base"))}
            elif cmd == "page_clip":     # the clip of a web page, made when it is not there (motion/page.py)
                p, _, notes = page.clip(req["folder"], req.get("values"), req.get("fps", 30), make=True, song=req.get("song"))
                resp = {"ok": True, "file": os.path.relpath(p, req["folder"]), "notes": notes}
            elif cmd == "page_songs":    # the pages that listen to the song, each with what it hears where it stands
                resp = {"ok": True, "pages": page.listening(req["scene"], req.get("base"))}
            elif cmd == "video_info":
                from . import video
                resp = {"ok": True, **video.probe(req["path"])}
            elif cmd == "effects":
                from . import effects, events
                resp = {"ok": True, "effects": effects.listing(), "dir": effects.user_dir(), "presets": effects.sets(), **events.listing()}
            elif cmd == "save_effect_preset":
                from . import effects
                resp = {"ok": True, "path": effects.save_set(req["name"], req["effects"], req.get("behavior")), "presets": effects.sets()}
            elif cmd in ("shapes", "add_shapes"):   # the figures that masks grow from; adding copies files into the library
                from . import shapes
                names = shapes.add(req["paths"]) if cmd == "add_shapes" else []
                if names: scenes.clear(); ready.clear()    # a figure that was missing may be there now
                resp = {"ok": True, "shapes": shapes.listing(), "dir": shapes.user_dir(), "added": names}
            elif cmd in ("save_frame", "archive_frame"):   # frames of the library (motion/frames.py)
                if cmd == "save_frame": frames.save(req["name"], req["edge"], req.get("about", ""))
                else: frames.archive(req["name"], bool(req["on"]))
                resp = {"ok": True, "frames": frames.listing()}
            elif cmd == "looks":
                from . import looks
                resp = {"ok": True, "looks": looks.listing(), "dir": looks.user_dir(), "schema": looks.SCHEMA}
            elif cmd == "look_sample":
                from . import looks
                looks.sample(req.get("look"), width=int(req.get("width", 1000))).save(req["path"])
                resp = {"ok": True, "path": req["path"]}
            elif cmd == "look_new":
                from . import looks
                resp = {"ok": True, "path": looks.create(req["name"], req.get("extends") or looks.DEFAULT,
                                                         copy_all=bool(req.get("copy")))}
            elif cmd == "cast":
                from . import lyrics
                with open(req["song"]) as f: song = json.load(f)
                resp = {"ok": True, **lyrics.cast_table(req.get("layer") or {}, song, tuple(req.get("size") or (1920, 1080)))}
            elif cmd == "cast_rule":     # the rules with one more chosen, or without `rule` only without those said twice
                from . import lyrics
                s = req.get("layer") or {}
                if req.get("rule"):
                    with open(req["song"]) as f: song = json.load(f)
                resp = {"ok": True, "cast": lyrics.set_rule(s, song, req["rule"]) if req.get("rule") else lyrics.tidy_cast(s.get("cast"))}
            elif cmd == "word_options":
                from . import lyrics
                with open(req["song"]) as f: song = json.load(f)
                resp = {"ok": True, **lyrics.word_options(req.get("layer") or {}, song, req["word"], req["dir"])}
            elif cmd == "role_samples":
                from . import lyrics
                with open(req["song"]) as f: song = json.load(f)
                resp = {"ok": True, "roles": lyrics.role_samples(req.get("layer") or {}, song, req["dir"])}
            elif cmd == "songs":   # the songs of all projects in the library
                from . import music
                resp = {"ok": True, "songs": music.library(req["dir"])}
            elif cmd == "bring_song":   # a song for a slide or a project, its words and beats copied into the project
                from . import music
                resp = {"ok": True, "music": music.bring(req["music"], req.get("dir"))}
            elif cmd == "catalog":
                resp = {"ok": True, "catalog": catalog()}
            elif cmd == "save_yaml":
                from . import links
                save_yaml(req["scene"], req["path"]); links.saved(req["scene"], req["path"]); resp = {"ok": True, "path": req["path"]}
            elif cmd == "load":
                from . import links
                from .scene import load
                from .slides import refuse_old
                spec = refuse_old(load(req["path"])); found = links.opened(spec, req["path"])   # files that were renamed or moved
                resp = {"ok": True, "scene": spec, "found": found}
            else:
                resp = {"ok": False, "error": f"unknown command {cmd}"}
        except graphics.GaveWay: resp = {"ok": True, "gave_way": True}
        except Exception as e:
            if tried is None or isinstance(e, OSError): scenes.clear(); ready.clear()      # else it stays: the next frame may be a good one
            resp = {"ok": False, "error": str(e) if cmd == "load" and isinstance(e, ValueError) else f"{type(e).__name__}: {e}", "trace": traceback.format_exc(limit=3)}
            if req.get("cmd") == "still":      # a frame of somebody's work: said in words, and written down when it is the canvas that asks (motion/trouble.py)
                x = tried.tell(e) if tried else trouble.explain(e, req.get("scene"), req.get("base")); o = req.get("log")
                resp["error"], resp["trouble"] = trouble.line(x), {"text": trouble.line(x), "key": x["key"]}
                if isinstance(o, dict): trouble.note(x, req.get("base"), float(req.get("t", 0)), o.get("slide") or (), float(o.get("origin") or 0))
        resp["id"] = req.get("id")
        out.write(json.dumps(resp, ensure_ascii=False) + "\n"); out.flush()
