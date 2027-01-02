"""Reads a scene the way a careful person would and says what is wrong in it: `python -m motion scene.yaml --check`.

The engine is forgiving: it leaves out what it does not know, so a misspelled `colr` renders without a word. This is the strict
reader for whoever writes a scene by hand, an agent above all. It finds keys and names nobody knows (with the nearest right one),
missing files and fonts, values of the wrong kind, and settings outside their range. When nothing is wrong it also builds the scene
and passes on what the engine warns about.

    check(spec, base) -> [{"level": "error" | "note", "where": "layers[2] Dancers > in", "text": "..."}]

error: this does not do what was meant. note: it works, but look at it.

Presets, effects, edges, looks and their settings come from the engine's own lists, so a new one is known here by itself. Only the
fixed keys of a scene are written down below; `tests/test_check.py` holds them against the scenes there are."""
import difflib, os
from . import script as scripts
from . import arrange, collage, easing, edges, effects, events, figure, figures, form, frames, graphics, inset, looks, pace, palette, presets, restyle, ribbon, route, score, shapes, slides, transitions
from .scene import resolve

# ---------- kinds of values: each is (what it is called, a test) ----------
_n = lambda v: isinstance(v, (int, float)) and not isinstance(v, bool)
_nums = lambda k: lambda v: isinstance(v, (list, tuple)) and len(v) == k and all(map(_n, v))


def _is_color(v):
    if v in palette.ROLES: return True      # a role of the project's `colors`
    try: graphics.rgba(v); return True
    except Exception: return False


ANY = ("anything", lambda v: True)
NUM, TEXT, YES = ("a number", _n), ("a text", lambda v: isinstance(v, str)), ("true or false", lambda v: isinstance(v, bool))
COLOR, XY, BOX = ("a color like \"#FFAA00\" or a role of the project like main", _is_color), ("[x, y]", _nums(2)), ("[x, y, width, height]", _nums(4))
LIST, DICT = ("a list", lambda v: isinstance(v, list)), ("a block of settings", lambda v: isinstance(v, dict))
COLORS = ("a list of colors", lambda v: isinstance(v, list) and len(v) > 1 and all(map(_is_color, v)))
ONOFF = ("a block of settings or false", lambda v: isinstance(v, (dict, bool)))
PATH = ("the name of a layer or the way to it, [Slide, Layer]", lambda v: isinstance(v, str) or isinstance(v, list) and v and all(isinstance(x, str) for x in v))
EDGE = ("an edge like {kind: torn}, or the name of a frame of the library", lambda v: isinstance(v, (dict, str)))
POINT = ("a point of the layer `to`, or [x, y] on the canvas", lambda v: isinstance(v, str) or XY[1](v))
NAME = ("a name or a list of names", lambda v: isinstance(v, (str, list)))
def one(*names): return "one of: " + ", ".join(map(str, names)), lambda v: v in names

# ---------- the fixed keys of a scene ----------
CONTENT = {"music": DICT, "styles": DICT, "panels": DICT, "carousel": DICT, "relay": DICT, "travel": DICT, "inside_effects": LIST, "markers": LIST, "quick_marks": LIST, "layers": LIST, "clip_sound": YES, "tracks": LIST, "active_until": NUM,
           "inside_off": DICT, "switched_off": DICT, "name": TEXT, "score": DICT, "cues": DICT, "colors": DICT}
SCENE = {**CONTENT, "style": TEXT, "width": NUM, "height": NUM, "fps": NUM, "duration": NUM, "preview_bg": COLOR, "effect_sets": DICT, "outfits": DICT, "shared": DICT, "script": DICT}
SHARED = {**CONTENT, "size": XY}
LAYER = {"type": TEXT, "role": one(*restyle.ROLES), "styled": DICT, "template": DICT, "tone": one("light", "dark"), "name": TEXT, "off": YES, "hidden": YES, "locked": YES, "start": NUM, "duration": NUM, "pin": DICT, "track": NUM, "position": XY, "pivot": one("center", "bottom", "left", "top", "right"), "seed": NUM, "row": NUM,
         "in": DICT, "out": DICT, "move": DICT, "effects": LIST, "ground_shadow": ONOFF, "jitter": NUM, "switched_off": DICT,
         "aside": one("over", "behind"), "comes_last": YES, "passes": DICT, "visit": TEXT, "pose_spots": one("spread", "place")}
HOLD = ("true, or how many seconds one cut stays at least", lambda v: isinstance(v, bool) or _n(v) and v > 0)
PACE = ("a number, or a curve: {points: [[second of the clip, speed, softness 0..1, seconds it stands there], ...]}", lambda v: _n(v) or isinstance(v, dict) and set(v) == {"points"} and isinstance(v["points"], list) and len(v["points"]) > 0
        and all(isinstance(p, list) and len(p) in (2, 3, 4) and all(map(_n, p)) and p[1] > 0 and (len(p) < 4 or p[3] >= 0) for p in v["points"]))
HEARD = {"src": TEXT, "from": NUM, "to": NUM, "speed": NUM, "backwards": YES, "hold_length": YES, "full_length": NUM, "sound": YES, "volume": NUM, "fade_in": NUM, "fade_out": NUM}
FILE = {"transition": DICT, "src": TEXT, "width": NUM, "scale": NUM, "place": DICT, "points": DICT, "edge": EDGE}
KINDS = {
    "text": {"transition": DICT, "text": TEXT, "font": TEXT, "size": NUM, "color": COLOR, "gradient": COLORS, "gradient_bands": YES, "stroke": DICT, "shadow": DICT, "tracking": NUM, "line_height": NUM,
             "align": one("center", "left", "right"), "split": one("chars", "words", "lines", "none"), "place": DICT, "line": ANY},
    "bubble": {"transition": DICT, "text": TEXT, "line": ANY, "font": TEXT, "size": NUM, "color": COLOR, "align": one("center", "left", "right"), "line_height": NUM, "place": DICT,
               "kind": TEXT, "to": PATH, "point": POINT, "reach": NUM, "width": NUM, "padding": NUM, "paper": COLOR, "stroke": DICT},
    "image": {**FILE, "crop": BOX, "outline": DICT, "pieces": DICT, "figures": LIST, "poses": NUM, "pose_beats": DICT,
              "end": one("loop", "bounce", "hold", "hide")},
    "video": {**FILE, **HEARD, "speed": PACE, "crop": BOX, "outline": DICT, "end": one("loop", "bounce", "hold", "hide"), "poses": NUM, "pose_beats": DICT, "page": DICT},
    "svg": {**FILE, "colors": DICT, "animate": LIST, "outfit": TEXT, "poses": NUM, "pose_beats": DICT},
    "shape": {"transition": DICT, "shape": TEXT, "empty": YES, "clear": YES, "line": ("a list of [x, y], parts of the size", lambda v: isinstance(v, list) and len(v) > 1 and all(map(_nums(2), v))), "size": XY, "radius": NUM, "color": COLOR, "gradient": COLORS, "stripes": DICT, "edge": EDGE},
    "ribbon": {"transition": DICT, "ribbon": DICT},
    "slide": {**CONTENT, "style": TEXT, "sound": YES, "outline": DICT, "from": NUM, "clock": one("own", "project"), "transition": DICT, "use": TEXT, "size": XY, "scale": NUM, "edge": EDGE,
              "strip": DICT, "collage": DICT, "focus": XY, "place": DICT, "states": DICT, "inset": DICT, "shape": TEXT},
    "sound": {**HEARD, "end": one("loop", "hide")},
    "zone": {"box": BOX, "size": NUM, "only": YES},
}
HOW = {"scroll": one("auto", "jump", "follow", "steady", "off", "plates", True, False), "scroll_size": NUM, "scroll_y": NUM, "around": YES, "divider": TEXT,
       "space": NUM, "break": TEXT, "zone": ("the name of a zone or false", lambda v: isinstance(v, str) or v is False), "size": NUM, "y": NUM, "alt": NUM,
       "angle": NUM, "small": YES, "soft": YES, "beat": YES, "balance": YES, "maxw": NUM, "enter": TEXT, "exit": TEXT, "exit_params": DICT}   # of a section or a line
KINDS["lyrics"] = {"look": ("the name of a look or its changes", lambda v: isinstance(v, (str, dict))), "palette": DICT, "font": NAME, "hero_font": NAME, "hero": NAME, "cast": LIST,
                   "sections": DICT, "lines": DICT, "words": DICT, "stair_words": LIST, "hold": NUM, "divider": TEXT, "space": NUM,
                   "scroll_size": NUM, "scroll_y": NUM}
MUSIC = {"audio": TEXT, "song": TEXT, "beats": TEXT, "offset": NUM, "volume": NUM, "fade_in": NUM, "fade_out": NUM, "source": DICT}
ANIM = {"preset": TEXT, "style": TEXT, "duration": NUM, "easing": TEXT, "params": DICT, "delay": NUM, "stagger": NUM, "order": one("forward", "reverse", "center", "random")}
BLOCKS = {     # small blocks: key of the layer -> its keys
    "stroke": {"width": NUM, "color": COLOR}, "shadow": {"offset": XY, "blur": NUM, "opacity": NUM, "color": COLOR},
    "ground_shadow": {"rest": NUM, "air": NUM, "after": one("keep", "fade"), "distance": NUM, "softness": NUM, "color": COLOR},
    "outline": {"mask": one("auto", "form", "points", "full"), "points": LIST, "form": TEXT}, "place": {"name": TEXT, "size": XY, "fit": one("figure", "cover"), "with": TEXT, "at": XY},
    "pieces": {"count": NUM, "style": one("torn", "mosaic"), "rim": NUM, "loose": NUM, "seams": YES, "border": NUM, "edge": EDGE, "paper": COLOR, "seed": NUM},
    "pose_beats": {"every": one("beat", "half", "two", "bar", "even"), "quiet": one("bar", "hold", "keep"), "hits": NUM, "frames": LIST},
    "strip": {"direction": one("left", "right", "up", "down"), "speed": NUM, "gap": NUM, "rows": NUM, "row_gap": NUM, "counter": YES, "stagger": YES, "offset": NUM},
}
MOVE = {"origin": XY, **dict.fromkeys(("x", "y", "scale", "rot", "opacity"), LIST)}
PIN = {"cue": TEXT, "section": TEXT, "marker": TEXT, "word": TEXT, "line": TEXT, "beat": NUM, "n": NUM, "plus": NUM, "edge": one("start", "end", "line")}
CAST = {"role": TEXT, "match": NAME, "ids": LIST, "kind": TEXT, "section": TEXT, "n": ANY, "lines": one("lead", "backing"), "why": TEXT, "plate": TEXT, "pairs": LIST, "from": ANY, "to": ANY}
WORD = {"role": TEXT, "why": TEXT, "bg": COLOR, "fg": COLOR, "hero": YES, "plate": TEXT}
SVG = {"target": TEXT, "prop": TEXT, "keys": LIST, "loop": ANY, "yoyo": YES, "origin": ANY, "delay": NUM, "stagger": NUM}
MORE_PANELS = {"route": LIST, "states": DICT, "begin": one("continue", "start"), "camera": DICT, "widths": LIST, "slant": ("a number of degrees, or a list of them, one for every divider", lambda v: NUM[1](v) or isinstance(v, list) and all(NUM[1](x) for x in v)), "color": COLOR, "shadow": YES, "edge": EDGE}
STATES = ("inactive", *route.STATES)
PANELS = ("the name of a panel or a list of them, or `all`", lambda v: isinstance(v, str) or isinstance(v, list) and all(PATH[1](x) for x in v))
MORE_CAROUSEL = {"fill": YES, "ring": YES}
MORE_TRAVEL = {"pace": ("a list of moments like {at: 6, go: 0}", lambda v: isinstance(v, list))}
MORE_PASSES = {"again": ("true, false, a number of px, `mirrored` or `joined`", lambda v: isinstance(v, bool) or _n(v) and v > 0 or v in ("mirrored", "joined"))}
ENTRY = {"effect": TEXT, "part": TEXT, "off": YES, "roles": LIST, "id": ANY, "every": NUM, "strong": YES, "offset": NUM, "duration": NUM, "attack": NUM,
         "sections": LIST, "amount": NUM, "start": NUM, "end": NUM, "fade_in": NUM, "fade_out": NUM, "when": TEXT, "at": ("a list of times", lambda v: isinstance(v, list) and all(map(_n, v)))}
TYPES = [*KINDS]
GONE = {"slides": "the form before December 2026, it is not read any more: `layers`, with slides in them", "cutout": "it is two settings now: `outline` (the shape) and `edge`", "frame": "it is `edge` now", "gap": "every slide has its own `start`", "in_panels": "one word for all behaviours now: `aside: over` or `aside: behind`", "in_carousel": "one word for all behaviours now: `aside: over`", "in_relay": "`still` is `aside: over` now, `spread` and `place` are `pose_spots`", "in_collage": "`still` is `aside: over` now, `last` is `comes_last: true`", "guides": "a picture is not sliced any more: the same picture several times, each with its own `crop`, place and `in` (scenes/slices.yaml)", "regions": "went with `guides`", "wings": "winged words always have their wings", "title": "the title of the song is a text of its own: the template “Song Title” makes one, at the beginning and at the end", "idle": "what moves while it is there is an effect: `effects: [{effect: sway}]`, also spin, flicker, bounce", "behavior": "a part of a drawing is moved by an effect: `effects: [{effect: spin, part: \"#wheel\"}]`"}
MEANT = {"top": "up", "bottom": "down", "above": "up", "below": "down"}      # what the sides are called elsewhere, the app says top and bottom, too


def nearest(name, names):
    """The end of a message about a name nobody knows."""
    names = [str(n) for n in names]; low = {n.lower(): n for n in names}
    got = difflib.get_close_matches(str(name).lower(), low, 1, 0.6)
    if got: return f", did you mean `{low[got[0]]}`?"
    return ". There is: " + ", ".join(names) if len(names) <= 40 else ""


class Reader:
    def __init__(self, spec, base):
        self.spec, self.base, self.found = spec, base, []

    def say(self, level, where, text):
        x = {"level": level, "where": " > ".join(where) or "scene", "text": text}
        if x not in self.found: self.found.append(x)

    def error(self, where, text): self.say("error", where, text)
    def note(self, where, text): self.say("note", where, text)

    # ---------- small things ----------
    def keys(self, d, known, where, what="setting"):
        """Every key is known and its value is of the right kind."""
        if not isinstance(d, dict): self.error(where, "should be a block of settings"); return False
        for k, v in d.items():
            if k not in known: self.error(where, f"`{k}`: {GONE[k]}" if k in GONE else f"unknown {what} `{k}`{nearest(k, known)}")
            elif v is not None and not known[k][1](v): self.error(where, f"`{k}` should be {known[k][0]}, it is {v!r}"[:300])
        return True

    def named(self, name, names, where, what):
        if name in names: return True
        self.error(where, f"unknown {what} `{name}`{nearest(name, names)}"); return False

    def params(self, given, schema, where, points=()):
        """Settings of a preset, an effect, an edge or a behaviour. schema: {name: {default, min, max, choices}}."""
        if not isinstance(given, dict): self.error(where, "`params` should be a block of settings"); return
        for k, v in given.items():
            if k not in schema:
                self.error(where, f"unknown setting `{k}`" + (nearest(k, schema) if schema else ", there are no settings here")); continue
            p = schema[k]; lo, hi, d = p.get("min"), p.get("max"), p.get("default")
            if p.get("kind") == "colors":
                bad = [c for c in str(v).split() if c != "none" and not _is_color(c)]
                if bad or not isinstance(v, str): self.error(where, f"`{k}` should be colors in one line, like \"#2C8C8A #F3A92B none\", not {bad[0] if bad else v!r}")
            elif p.get("choices") and _n(d):        # an effect takes the number of the choice
                if not (_n(v) and 0 <= v < len(p["choices"])) and not (k in points and isinstance(v, str)):
                    self.error(where, f"`{k}` should be a number: {', '.join(f'{i} = {c}' for i, c in enumerate(p['choices']))}; it is {v!r}")
            elif p.get("choices"):
                if v not in p["choices"]:
                    meant = MEANT.get(v) if isinstance(v, str) else None
                    self.error(where, f"`{k}` should be one of: {', '.join(map(str, p['choices']))}, it is {v!r}" + (f", did you mean `{meant}`?" if meant in p["choices"] else ""))
            elif _n(v):
                if lo is not None and v < lo or hi is not None and v > hi: self.note(where, f"`{k}: {v}` is outside its usual range {lo} … {hi}")
            elif _n(d) and v is not None and not (k in points and isinstance(v, str)): self.error(where, f"`{k}` should be a number, it is {v!r}")
            elif isinstance(d, str) and d.startswith("#") and v is not None and not all(map(_is_color, v if p.get("list") and isinstance(v, list) else [v])):
                self.error(where, f"`{k}` should be a color like \"#FFAA00\", it is {v!r}")

    def page(self, o, at, layer=None):
        from . import page
        self.keys(o, {"folder": TEXT, "values": DICT}, at); from .scene import resolve
        if not o.get("folder"): self.error(at, "needs `folder`, where the page and its asset.json are"); return
        try: a = page.asset(resolve(o["folder"], {"_base": self.base}))
        except ValueError as e: self.error(at, str(e)); return
        if a.get("song") and layer:
            speed, first, long = layer.get("speed", 1.0), layer.get("from") or 0.0, layer.get("duration")
            if not _n(speed) or layer.get("backwards"): self.note(at, "the page listens to the song, its words come in time only at a steady speed and forwards")
            elif _n(long) and _n(first) and long * speed > a["duration"] - first + 0.1: self.note(at, f"the page listens to the song for {a['duration'] - first:g} s, the layer lasts {long:g} s: make `duration` in its asset.json longer")
        there = {c["id"]: c for c in a["controls"]}
        for k, v in (o.get("values") or {}).items():
            if k not in there: self.error(at, f"the page has no control `{k}`{nearest(k, there)}")
            elif page.values({"controls": [there[k]]}, {k: v})[k] != v: self.error(at, f"`{k}` should be a {there[k]['kind']}" + (f" from {there[k]['min']:g} to {there[k]['max']:g}" if there[k]["kind"] == "number" else f", one of {', '.join(there[k]['options'])}" if there[k]["kind"] == "choice" else ""))
        by = {}
        for k, why in page.unused(a, o.get("values")).items(): by.setdefault(", ".join(f"`{x}: {v}`" for x, v in why.items()), []).append(f"`{k}`")
        for why, ks in by.items(): self.note(at, f"{', '.join(ks)} change{'s' * (len(ks) == 1)} nothing with {why}: that has no such setting")

    def file(self, path, where):
        if isinstance(path, str) and not os.path.exists(resolve(path, {"_base": self.base})): self.error(where, f"file not found: {path}")

    def font(self, name, where):
        names = name if isinstance(name, list) else [name]
        if not any(graphics.font_exists(n) for n in names if isinstance(n, str)): self.error(where, f"font not found: {', '.join(map(str, names))}")

    def schema(self, fn, key):
        from .tools import _schema
        return _schema(fn, key)

    # ---------- animations, effects, edges ----------
    def anim(self, a, key, where, styles):
        if a is None or a == {}: return
        known = {**ANIM, **({"at": NUM} if key == "out" else {})}
        if key == "transition": known = {k: ANIM[k] for k in ("preset", "duration", "easing", "params")} | {"before": one("plays", "hold")}
        if not self.keys(a, known, where): return
        table, tag = (transitions.TRANSITIONS, "transition:") if key == "transition" else (presets.ENTER, "")
        style = a.get("style")
        if style is not None and self.named(style, styles, where, "style"): name = a.get("preset", (styles[style] or {}).get("preset"))
        else: name = a.get("preset")
        if name is None:
            if style is None: self.error(where, "has no `preset`")
        elif self.named(name, table, where, "transition" if key == "transition" else "enter preset") and "params" in a:
            self.params(a["params"], self.schema(table[name], tag + name), where)
            for f in (a["params"].get("figures") or [] if name == "shapes" and isinstance(a["params"], dict) else []):
                for n in shapes.missing({"figures": [f]}): self.error(where, f"no figure `{n}` in the library")
        if a.get("easing") is not None:
            try: easing.get(a["easing"])
            except Exception: self.named(a["easing"], easing.EASINGS, where, "easing")

    def effect(self, e, where, sets):
        if not isinstance(e, dict): self.error(where, "should be a block like {effect: grain}"); return
        if "set" in e:
            self.keys(e, {"set": TEXT, "own": DICT, "off": YES}, where); self.named(e["set"], sets, where, "set of effects")
            inside = (sets.get(e["set"]) or {}) if isinstance(sets.get(e["set"]), dict) else {}
            ids = [f"{x['effect']} {x['id']}" if x.get("id") else x["effect"] for x in inside.get("effects") or [] if isinstance(x, dict) and "effect" in x]
            for n in e.get("own") or {}: self.named(n, [*ids, *effects.BEHAVIORS], where, "effect of the set")
            return
        name = e.get("effect")
        if name is None: self.error(where, "has no `effect`"); return
        if not self.named(name, effects._files(), where, "effect"): return
        ps = effects.get(name).get("params") or {}
        for k in e:
            if k not in ps and k not in ENTRY: self.error(where, f"unknown setting `{k}`{nearest(k, [*ps, *ENTRY])}")
        self.keys({k: v for k, v in e.items() if k in ENTRY and k not in ps}, ENTRY, where)
        self.params({k: v for k, v in e.items() if k in ps}, ps, where, [k for k, p in ps.items() if p.get("points")])
        if e.get("part") and not effects.get(name).get("moves"): self.error(where, f"`{name}` is not for a `part`: only what moves in its place is ({', '.join(n for n in effects._files() if effects.get(n).get('moves'))})")
        w = e.get("when")
        if isinstance(w, str): self.named(w, ["always", "beat", "at", *events.GROUPS, *events.ALL], where, "moment")
        can = effects.get(name).get("answers")
        if can and w in ("always", "beat", "at", *events.GROUPS, *events.ALL) and w not in can: self.note(where, f"`{name}` shows nothing at `when: {w}`, there nothing becomes something else. It answers to: {', '.join(can)}")
        if w == "at" and not e.get("at"): self.error(where, "`when: at` needs the times: `at: [12.5, 40]`")

    def effects(self, l, where, sets):
        for i, e in enumerate(l if isinstance(l, list) else []): self.effect(e, [*where, f"effects[{i}]" if not isinstance(e, dict) else f"effect {e.get('effect') or e.get('set') or i}"], sets)

    def edge(self, o, where, figure=False):
        """figure: it goes around a figure that is found in every frame of a clip."""
        if isinstance(o, str): o = {"extends": o}
        if o is None or not self.keys(o, {"kind": TEXT, "params": DICT, "seed": NUM, "grow": YES, "hold": HOLD, "extends": TEXT, "view": TEXT, "views": DICT, "roles": DICT, "shadow": DICT}, where): return
        for k in ("grow", "hold"):
            if o.get(k) and not figure: self.note(where, f"`{k}` works only around a figure that is found in a clip: a video with `outline: {{mask: auto}}`")
        if "extends" in o and not self.named(o["extends"], frames.files(), where, "frame of the library"): return
        all_ = frames.whole(o); views = all_.get("views") or {}; looks_ = [([], {**all_, "params": o.get("params")}), *(([f"view {n}"], {**views[n], "params": (v or {}).get("params")}) for n, v in (o.get("views") or {}).items())]
        for more, v in looks_:
            if self.named(v.get("kind"), ["none", *edges.EDGES], [*where, *more], "edge") and v.get("params"):
                self.params(v["params"], {n: p.to_json() for n, p in edges.EDGES[v["kind"]].params.items()} if v["kind"] != "none" else {}, [*where, *more])
        for n in [o.get("view"), *(o.get("roles") or {}).values()]:
            if n is not None: self.named(n, views, where, "view of the frame")

    def behaviour(self, o, kind, where, more):
        if o is None: return
        if not isinstance(o, dict): self.error(where, "should be a block of settings, `{}` for the usual ones"); return
        schema = {n: p.to_json() for n, p in presets.SCHEMA[kind].items()}
        for k in o:
            if k not in schema and k not in more: self.error(where, f"unknown setting `{k}`{nearest(k, [*schema, *more])}")
        self.keys({k: v for k, v in o.items() if k in more}, more, where); self.params({k: v for k, v in o.items() if k in schema}, schema, where)
        if "edge" in more: self.edge(o.get("edge"), [*where, "edge"])

    def states(self, o, where):
        """What a panel does in each state (motion/route.py)."""
        if o is None or not self.keys(o, dict.fromkeys((*STATES, *route.LOOKS), DICT), where): return
        schema = {n: p.to_json() for n, p in presets.SCHEMA["state"].items()}
        for n, s in o.items():
            if not isinstance(s, dict) or n not in (*STATES, *route.LOOKS): continue
            w = [*where, n]
            if n in route.LOOKS and set(s) - {"view"}: self.note(w, f"only `view` works in `{n}`")
            for k in s:
                if k not in schema and k not in ("plays", "focus", "view"): self.error(w, f"unknown setting `{k}`{nearest(k, ['plays', 'focus', 'view', *schema])}")
            self.keys({k: v for k, v in s.items() if k in ("plays", "focus", "view")}, {"plays": YES, "focus": XY, "view": TEXT}, w); self.params({k: v for k, v in s.items() if k in schema}, schema, w)
            if "frame" in s and n != "active": self.note(w, "`frame` is only for `active`")

    def living(self, o, where):
        c = o.get("camera"); self.states(o.get("states"), [*where, "states"])
        if isinstance(c, dict):
            w = [*where, "camera"]; schema = {n: p.to_json() for n, p in presets.SCHEMA["camera"].items()}
            for k in c:
                if k not in schema and k != "follow": self.error(w, f"unknown setting `{k}`{nearest(k, ['follow', *schema])}")
            self.keys({k: v for k, v in c.items() if k == "follow"}, {"follow": YES}, w); self.params({k: v for k, v in c.items() if k in schema}, schema, w)
        for i, s in enumerate(o.get("route") or [] if isinstance(o.get("route"), list) else []):
            w = [*where, f"route[{i}]" + (f" {s['name']}" if isinstance(s, dict) and s.get("name") else "")]
            if not self.keys(s, {"active": PANELS, "at": NUM, "stay": NUM, "name": TEXT, "time": NUM, "easing": TEXT, "close": NUM, "focus": XY, "camera": PANELS, "begin": ANY, "states": DICT, "neighbors": one(*presets.SCHEMA["panels"]["neighbors"].choices)}, w): continue
            if s.get("easing"): self.named(s["easing"], easing.EASINGS, w, "easing")
            self.states(s.get("states"), [*w, "states"])
            if i and "at" in s and _n(o["route"][i - 1].get("at") if isinstance(o["route"][i - 1], dict) else None) and s["at"] < o["route"][i - 1]["at"]: self.note(w, "begins before the visit above it")

    def views(self, d, where):
        """The views that the states name are there."""
        o = d["panels"]; ps = [l for *_, l in arrange.leaves(d.get("layers") or [], {**self.spec, **d})]; got = lambda e: list((frames.whole(e) or {}).get("views") or {}) if isinstance(e, (dict, str)) else []
        page = got(o.get("edge")); own = {id(l): got(l["edge"]) if "edge" in l else page for l in ps}; any_ = list(dict.fromkeys([*page, *(n for v in own.values() for n in v)]))
        for q, names, w in [(o, any_, "panels"), *((v, any_, f"panels > route[{i}]") for i, v in enumerate(o.get("route") or []) if isinstance(v, dict)), *((l, own[id(l)], str(l.get("name"))) for l in ps)]:
            for n, s in (q["states"].items() if isinstance(q.get("states"), dict) else ()):
                if isinstance(s, dict) and s.get("view") is not None: self.named(s["view"], names, [*where, w, "states", n], "view of the frame")

    def lean(self, o, d, where):
        k = o.get("slant") if isinstance(o, dict) else None; ks = k if isinstance(k, list) else [k]; n = sum(isinstance(l, dict) and arrange.is_panel(l) for l in d.get("layers") or []) - 1
        if isinstance(k, list) and len(k) > n: self.note(where, f"`slant` has {len(k)} numbers, there {'is 1 divider' if n == 1 else f'are {max(n, 0)} dividers'}")
        if any(_n(v) and abs(v) > 40 for v in ks): self.note(where, "`slant` goes up to 40 degrees, more is not drawn")

    def story(self, d, where):
        """A page read as somebody who watches it: is everything seen, and long enough?"""
        o = d["panels"]; layers = [l for l in d.get("layers") or [] if isinstance(l, dict)]; end = d["duration"] if _n(d.get("duration")) else float("inf"); living = [*where, "panels"]
        num = lambda v: float(v) if _n(v) else 0.0
        r = route.Route(o if isinstance(o.get("route"), list) else {**o, "route": []}, [], lambda m: None); vs = r.visits
        if not vs:
            if any(isinstance(s, dict) and s.get("open") for q in (o, *layers) for s in (q["states"].values() if isinstance(q.get("states"), dict) else ())): self.note(living, "a frame opens in a visit, and there is no `route`")
            return
        for v in vs:
            if v.at >= end: self.note(living, f"the visit at {v.at:g} s begins after the slide is over ({end:g} s)")
        for i, l in enumerate(d.get("layers") or []):
            if not isinstance(l, dict) or l.get("off"): continue
            at = [*where, f"layers[{i}] {l.get('name') or l.get('type') or ''}".rstrip()]; v = r.visit(l["visit"]) if l.get("visit") is not None else None
            if inset.is_inset(l) and l.get("name"):      # is it there when it is active?
                for k, w in enumerate(vs):
                    if [l["name"]] not in [[n] if isinstance(n, str) else n for n in route._names(w.spec.get("active"))]: continue
                    a = num(l.get("start")) + (v.at if v else 0.0); j = vs.index(v) if v else 0
                    stays = v and not _n(l.get("duration")) and j <= k and all(l["name"] in route._names(x.spec.get("active")) for x in vs[j + 1:k])
                    if not stays and not (a < w.end and a + (l["duration"] if _n(l.get("duration")) else 3.0) > w.at): self.note(at, f"a visit at {w.at:g} s makes it active, but it is not on the page then")
            if not v: continue
            same = [w for w in vs if route.Route.called(w) == l["visit"]]
            if len(same) > 1: self.note(at, f"{len(same)} visits are called `{l['visit']}`, it belongs to the first one. Give the other a `name` to use that one")
            a = v.at + num(l.get("start")) + (num(l["in"].get("delay")) if isinstance(l.get("in"), dict) and l.get("type") != "slide" else 0.0)
            gone = min(end, float("inf") if o.get("bubbles") == "stay" else v.end, v.at + num(l.get("start")) + l["out"]["at"] if isinstance(l.get("out"), dict) and _n(l["out"].get("at")) else float("inf"))
            if a >= gone: self.note(at, f"is never seen: it comes at {a:g} s, and its visit is over at {gone:g} s"); continue
            n = len(scripts.words(l, self.spec).split()) if l.get("type") in scripts.SAYS and l.get("kind") != "sound" else 0; need = max(1.5, 0.4 * n)
            if n and gone - a < 0.8 * need: self.note(at, f"{n} word{'s' * (n != 1)}, seen for {gone - a:.1f} s; reading takes about {need:.1f} s")

    def script(self, o):
        if o is None or not self.keys(o, {"about": TEXT, "cast": DICT, "scenes": LIST}, ["script"]): return
        cast = o.get("cast") if isinstance(o.get("cast"), dict) else {}; ids = set()
        for n, c in cast.items(): self.keys(c or {}, {"about": TEXT, "color": COLOR}, ["script", f"cast {n}"])
        for i, s in enumerate(o.get("scenes") or []):
            w = ["script", f"scenes[{i}]" + (f" {s['name']}" if isinstance(s, dict) and s.get("name") else "")]
            if not self.keys(s, {"name": TEXT, "lines": LIST}, w): continue
            for j, l in enumerate(s.get("lines") or []):
                v = [*w, f"lines[{j}]"]
                if not self.keys(l, {"what": TEXT, "id": ANY, "who": TEXT, "say": TEXT}, v): continue
                if ("what" in l) == ("say" in l): self.error(v, "is either `what` (what happens) or `say` (words, with `id` and `who`)"); continue
                if "say" not in l: continue
                if l.get("id") is None: self.error(v, "needs an `id`: a bubble or a text says it with `line: <id>`")
                elif str(l["id"]) in ids: self.error(v, f"`id: {l['id']}` is there more than once")
                ids.add(str(l.get("id")))
                if cast and l.get("who"): self.named(l["who"], cast, v, "speaker")

    # ---------- slides and layers ----------
    def content(self, d, where, styles, sets, shared, markers, row=False):
        """What the project and every slide have: a song, behaviours, layers. `row`: its panels are read with the page they stand on."""
        self.colors(d, where)
        if isinstance(d.get("style"), str): self.named(d["style"], restyle.files(), where, "style")
        for b, more in (("panels", MORE_PANELS), ("carousel", MORE_CAROUSEL), ("relay", {}), ("travel", MORE_TRAVEL)): self.behaviour(d.get(b), b, [*where, b], more)
        if sum(isinstance(d.get(b), dict) for b in ("panels", "carousel", "relay", "travel")) > 1: self.note(where, "has more than one behaviour (panels, carousel, relay, travel); a slide is meant to have one")
        if isinstance(d.get("travel"), dict):
            w = [*where, "travel"]; steps = d["travel"].get("pace") if isinstance(d["travel"].get("pace"), list) else []
            for i, s in enumerate(steps):
                if self.keys(s, {"at": NUM, "go": NUM}, [*w, f"pace[{i}]"]) and "at" not in s: self.error([*w, f"pace[{i}]"], "needs `at`, the second from which on it is so")
            if not any(isinstance(l, dict) and isinstance(l.get("passes"), dict) for l in d.get("layers") or []): self.note(w, "nothing passes by: give the things of the world `passes: {distance: 3}`, what has none stays where it is")
        if isinstance(d.get("panels"), dict):
            self.living(d["panels"], [*where, "panels"])
            if not row: self.views(d, where); self.story(d, where)
        self.lean(d.get("panels"), d, [*where, "panels"])
        m = d.get("music")
        if isinstance(m, dict) and self.keys(m, MUSIC, [*where, "music"]):
            for k in ("audio", "song", "beats"): self.file(m.get(k), [*where, "music"])
        self.score(d, where)
        for n, a in (d.get("styles") or {}).items() if isinstance(d.get("styles"), dict) else ():
            self.anim(a, "out", [*where, f"style {n}"], {})
        self.effects(d.get("inside_effects"), [*where, "inside_effects"], sets)
        for i, l in enumerate(d.get("layers") or [] if isinstance(d.get("layers"), list) else []): self.layer(l, i, where, d, styles, sets, shared, markers)

    def layer(self, l, i, where, holder, styles, sets, shared, markers):
        at = [*where, f"layers[{i}]" + (f" {l.get('name') or l.get('type') or ''}".rstrip() if isinstance(l, dict) else "")]
        if not isinstance(l, dict): self.error(at, "should be a block of settings"); return
        kind = l.get("type")
        if kind is None: self.error(at, "has no `type`. There is: " + ", ".join(TYPES)); return
        if kind == "flight": self.error(at, "there is no `flight` layer any more: a picture with a `move`, or a web page of your own as a clip"); return
        if not self.named(kind, TYPES, at, "type"): return
        known = {**LAYER, **KINDS[kind]}
        for k, v in l.items():
            if k in known or str(k).startswith("_"): continue
            others = [t for t in TYPES if k in KINDS[t]]
            self.error(at, f"`{k}`: {GONE[k]}" if k in GONE else f"`{k}` is not a setting of a layer of type {kind}, only of: {', '.join(others)}" if others else f"unknown setting `{k}`{nearest(k, known)}")
        self.keys({k: v for k, v in l.items() if k in known}, known, at)
        waiting = isinstance(l.get("place"), dict)        # an empty place of a template
        for k in {"text": () if l.get("line") is not None else ("text",), "image": ("src",), "video": () if isinstance(l.get("page"), dict) else ("src",), "svg": ("src",), "sound": ("src",), "zone": ("box",)}.get(kind, ()):
            if not l.get(k) and not waiting: self.error(at, f"needs `{k}`")
        if kind == "video" and isinstance(l.get("page"), dict): self.page(l["page"], [*at, "page"], l)
        elif kind in ("image", "video", "svg", "sound"): self.file(l.get("src"), at)
        if kind == "image" and isinstance(l.get("src"), str) and (l.get("figures") or l.get("crop")):
            boxes = figures.windows(l.get("figures")) or figures.windows([l.get("crop")]); cut = {}
            for i, side in figures.cut_off(resolve(l["src"], {"_base": self.base}), boxes): cut.setdefault(side, []).append(i + 1)
            for side, ns in cut.items(): self.note(at, f"`{'figures' if l.get('figures') else 'crop'}` cuts a tip off on the {side}{' in window ' + ', '.join(map(str, ns)) if l.get('figures') else ''}: make the box larger there")
        if kind == "video" and l.get("sound") is True and PACE[1](l.get("speed")) and isinstance(l.get("speed"), dict) and pace.steady(pace.curve(l["speed"])) is None: self.note(at, "a clip whose speed changes is silent")
        if kind == "sound": self.silent(l, at)
        if kind == "bubble" and l.get("font") or kind == "text" and (l.get("font") or isinstance(l.get("text"), str)): self.font(l.get("font", "Inter-ExtraBold"), at)
        here = {**styles, **(l["styles"] if kind == "slide" and isinstance(l.get("styles"), dict) else {})}
        for k in ("in", "out", "transition"): self.anim(l.get(k), k, [*at, k], styles)
        self.effects(l.get("effects"), at, sets); self.edge(l.get("edge"), [*at, "edge"], kind == "video" and isinstance(l.get("outline"), dict) and l["outline"].get("mask", "auto") == "auto" or isinstance(l.get("place"), dict))      # the edge of a place waits for a clip
        o = l.get("outline")
        if isinstance(o, dict) and o.get("mask") == "form": self.named(o.get("form", "circle"), [*form.CUTS, *shapes.files()], [*at, "outline"], "form")
        elif isinstance(o, dict) and l["type"] == "slide": self.note(at, "a slide can be cut out only as a form: `outline: {mask: form, form: circle}`")
        for k, keys in BLOCKS.items():
            if isinstance(l.get(k), dict): self.keys(l[k], keys, [*at, k])
        if l.get("passes") is not None:
            self.behaviour(l["passes"], "passes", [*at, "passes"], MORE_PASSES)
            if not isinstance(holder.get("travel"), dict): self.note(at, "`passes` does nothing here: the slide it lies in has no `travel`")
            elif l.get("aside"): self.note(at, "`passes` does nothing with `aside`: that takes no part")
        if isinstance(l.get("pieces"), dict): self.edge(l["pieces"].get("edge"), [*at, "pieces", "edge"])
        if isinstance(l.get("move"), dict) and self.keys(l["move"], MOVE, [*at, "move"]):
            for p, ks in l["move"].items():
                if p != "origin" and isinstance(ks, list) and not all(isinstance(q, list) and len(q) in (2, 3) and _n(q[0]) and _n(q[1]) for q in ks):
                    self.error([*at, "move"], f"`{p}` should be a list of [time, value] or [time, value, easing]")
        if kind in scripts.SAYS:
            if l.get("line") is not None and scripts.find(self.spec.get("script"), l["line"]) is None:
                self.error(at, f"the script has no line `{l['line']}`" + nearest(l["line"], [x.get("id") for _, x in scripts.said(self.spec.get("script"))]))
        if kind == "bubble":
            schema = {n: p.to_json() for n, p in presets.SCHEMA["bubble"].items()}; self.params({k: v for k, v in l.items() if k in schema}, schema, at)
            if isinstance(l.get("point"), str) and l.get("to") is None: self.error(at, f"`point: {l['point']}` needs `to`, the layer it is on")
        self.time(l, at, holder, markers)
        if kind == "svg":
            parts = [e for e in l.get("effects") or [] if isinstance(e, dict) and isinstance(e.get("part"), str)] if isinstance(l.get("effects"), list) else []; text = self.drawing(l) if l.get("animate") or parts else None
            self.svg(l.get("animate"), at, text)
            for e in parts:
                if text and not self.has_part(text, e["part"]): self.error(at, f"effect {e.get('effect')}: nothing in the drawing is `{e['part']}`")
        elif any(isinstance(e, dict) and e.get("part") for e in l.get("effects") or [] if isinstance(l.get("effects"), list)): self.error(at, "`part` is for a drawing (`type: svg`)")
        if kind == "svg":
            self.colors(l, at)
            if l.get("outfit"): self.named(l["outfit"], self.spec.get("outfits") or {}, at, "outfit")
        if kind == "lyrics": self.lyrics(l, at)
        for k in ("ribbon", "stripes"):
            if isinstance(l.get(k), dict): self.ribbon(l[k], k, [*at, k])
        page = arrange.lives(holder)
        if l.get("visit") is not None and not (page and not arrange.is_panel(l)): self.error(at, "`visit` is for a layer that lies over panels with a `route`, in the slide of the page itself")
        self.states(l.get("states"), [*at, "states"])
        if kind == "slide": self.slide(l, at, here, sets, shared, markers, isinstance(holder.get("panels"), dict) and arrange.is_row(l))

    def ribbon(self, o, what, where):
        """A ribbon, or the stripes in a shape (motion/ribbon.py)."""
        schema = {n: p.to_json() for n, p in presets.SCHEMA[what].items()}; pts = o.get("points") if what == "ribbon" else None
        self.params({k: v for k, v in o.items() if k != "points" or what != "ribbon"}, schema, where)
        if pts is not None and not (isinstance(pts, list) and len(pts) > 1 and all(map(_nums(2), pts))): self.error(where, "`points` should be a list of two or more [x, y], px of the canvas")
        if what == "ribbon" and (o.get("line") == "through points") != (pts is not None): self.note(where, "`points` are only used with `line: through points`" if pts is not None else "`line: through points` needs `points: [[x, y], ...]`, until then it is a straight one")

    def colors(self, d, where):
        """The colors of a project or a slide by their roles (motion/palette.py)."""
        if d.get("colors") is None or not isinstance(d["colors"], dict): return
        for k, v in d["colors"].items():
            if self.named(k, palette.ROLES, [*where, "colors"], "role") and (v in palette.ROLES or not _is_color(v)): self.error([*where, "colors"], f"`{k}` should be a color like \"#FFAA00\", it is {v!r}")

    def silent(self, l, at):
        for k in ("position", "in", "out", "move", "effects", "transition"):
            if l.get(k): self.note(at, f"`{k}` does nothing on a sound" + (": use `fade_in` and `fade_out`" if k in ("in", "out", "transition") else ""))

    def time(self, l, at, holder, markers):
        """When a layer comes and goes."""
        if isinstance(l.get("pin"), dict) and self.keys(l["pin"], {"start": DICT, "end": DICT}, [*at, "pin"]):
            for e, m in l["pin"].items():
                if isinstance(m, dict) and self.keys(m, PIN, [*at, "pin", str(e)]) and "marker" in m: self.named(m["marker"], markers, [*at, "pin", str(e)], "marker")
        a = l["start"] if _n(l.get("start")) else 0.0; long = l["duration"] if _n(l.get("duration")) else 3.0 if l["type"] == "slide" else None; o = l.get("out")
        if long is not None and long <= 0: self.error(at, f"`duration` should be more than 0, it is {long:g}"); return
        if not l.get("pin") and l.get("visit") is None and holder.get("clock") != "project" and _n(holder.get("duration")) and a >= holder["duration"] + (holder.get("from") or 0.0 if holder.get("type") == "slide" else 0.0) > 0:
            zone = holder.get("active_until") if holder.get("type") == "slide" else holder["duration"]
            if _n(zone) and a >= zone: self.note(at, f"is kept aside, not in the video: it starts at {a:g} s, after the end of the active zone ({zone:g} s). That is fine when it was put there on purpose, else give it an earlier `start` or a later `{'active_until' if holder.get('type') == 'slide' else 'duration'}`")
            else: self.note(at, f"is never seen: it starts at {a:g} s, and what it lies in is over by then")
        if long is not None and isinstance(o, dict) and _n(o.get("at")) and o["at"] >= long and not (l.get("pin") or {}).get("end"):
            self.note([*at, "out"], f"begins {o['at']:g} s after the start, but it is over after {long:g} s. Without `at` it leaves just before its end")

        if isinstance(l.get("transition"), dict) and l["type"] != "slide" and not l.get("pin"):
            before = []
            for x in holder.get("layers") or []:
                if x is l: break
                if isinstance(x, dict) and (_n(x.get("duration")) or x.get("type") == "slide"): before.append(x)
            if not any(x.get("pin") or abs((x["start"] if _n(x.get("start")) else 0.0) + (x["duration"] if _n(x.get("duration")) else 3.0) - a) <= 0.05 for x in before):
                self.note([*at, "transition"], f"does nothing: no layer below it in the list ends at {a:g} s, where it starts")

    def inset(self, o, l, where):
        """A window over the page (motion/inset.py)."""
        schema = {n: p.to_json() for n, p in presets.SCHEMA["inset"].items()}; tail = {n: presets.SCHEMA["bubble"][n].to_json() for n in inset.TAIL}
        more = {"of": PATH, "size": XY, "begin": ("`start`, seconds or a marker of what is seen", lambda v: _n(v) or isinstance(v, str)), "plays": YES, "tail": DICT}
        point = {"to": PATH, "point": POINT, "stroke": DICT}
        for d, known, extra, w in ((o, schema, more, where), (o.get("tail"), tail, point, [*where, "tail"])):
            if not isinstance(d, dict): continue
            for k in d:
                if k not in known and k not in extra: self.error(w, f"unknown setting `{k}`{nearest(k, [*known, *extra])}")
            self.keys({k: v for k, v in d.items() if k in extra}, extra, w); self.params({k: v for k, v in d.items() if k in known}, known, w)
        if isinstance(o.get("shape"), str): self.named(o["shape"], [*inset.FORMS, *shapes.files()], where, "shape")
        if o.get("of") is not None and l.get("layers"): self.note(where, "it shows the panel in `of`, its own layers are not seen")
        if o.get("clock", "scene") == "scene" and o.get("of") is not None:
            for k in ("begin", "plays"):
                if k in o: self.note(where, f"`{k}` needs `clock: own`, now it has the time of the panel it shows")

    def slide(self, l, at, styles, sets, shared, markers, row=False):
        if l["type"] == "shape" and isinstance(l.get("shape"), str): self.named(l["shape"], ["rect", "ellipse", *form.FORMS, *shapes.files()], at, "shape")
        if l["type"] == "slide" and isinstance(l.get("shape"), str): self.named(l["shape"], [*form.FORMS, *shapes.files()], at, "shape")
        if l.get("inset") is not None and self.keys(l["inset"], dict.fromkeys(l["inset"], ANY) if isinstance(l["inset"], dict) else {}, [*at, "inset"]): self.inset(l["inset"], l, [*at, "inset"])
        if l.get("use") is not None: self.named(l["use"], shared, at, "shared slide")
        elif not l.get("layers") and not isinstance(l.get("place"), dict) and not (inset.is_inset(l) and l["inset"].get("of") is not None): self.note(at, "is empty: no `layers`")
        c = l.get("collage")
        if isinstance(c, dict) and self.keys(c, dict.fromkeys(("in", "middle", "out"), DICT), [*at, "collage"]):
            for k, table in (("in", collage.IN), ("middle", collage.MIDDLE), ("out", collage.OUT)):
                a, w = c.get(k), [*at, "collage", k]
                if isinstance(a, dict) and self.keys(a, {"preset": TEXT, "at": NUM, "params": DICT}, w) and self.named(a.get("preset"), table, w, "collage motion") and a.get("params"):
                    self.params(a["params"], self.schema(table[a["preset"]], "collage:" + a["preset"]), w)
        self.content(l, at, styles, sets, shared, self.markers(l), row)

    @staticmethod
    def markers(d): return [m.get("name") for m in d.get("markers") or [] if isinstance(m, dict)]

    # ---------- figures that dance (motion/figure.py, motion/score.py) ----------
    def drawing(self, l):
        """The text of an SVG layer, or None."""
        p = resolve(l["src"], {"_base": self.base}) if isinstance(l.get("src"), str) else None
        try:
            with open(p, encoding="utf-8") as f: return f.read()
        except (OSError, TypeError, ValueError): return None

    def outfits(self, all_):
        for n, o in all_.items():
            w = [f"outfits {n}"]
            if not self.keys(o, {"light": DICT, "dark": DICT, "wear": DICT}, w): continue
            for k in ("light", "dark"):
                if o.get(k): self.keys(o[k], dict.fromkeys(figure.ROLES, COLOR), [*w, k], "colour")
                else: self.note(w, f"has no `{k}` palette, on a {k} background it keeps the other one")
            for part, v in (o.get("wear") or {}).items(): self.wears(v, [*w, "wear", str(part)])

    def wears(self, v, w):
        name = v.get("fill") if isinstance(v, dict) else v
        if not figure.worn(v): self.error(w, f"unknown fill `{name}`{nearest(name, [*figure.FILLS, *figure.ROLES, 'colors'])}")
        elif isinstance(v, dict) and name in figure.FILLS: self.params({k: x for k, x in v.items() if k != "fill"}, {k: {"default": d} for k, d in figure.FILLS[name][2].items()}, w)

    def score(self, d, where):
        o = d.get("score")
        if o is None or not self.keys(o, {"lines": LIST, "keep": DICT}, [*where, "score"]): return
        outfits = self.spec.get("outfits") if isinstance(self.spec.get("outfits"), dict) else {}; drawn = [l for l in d.get("layers") or [] if isinstance(l, dict) and l.get("type") == "svg" and not l.get("off")]
        names = {str(l.get("name")): figure.parts(t) for l in drawn if (t := self.drawing(l))}; known = set().union(*names.values()) if names else set(); asked = set()
        for i, l in enumerate(o.get("lines") or []):
            w = [*where, "score", f"line {i + 1}"]
            if not isinstance(l, dict): self.error(w, "should be {when, who, part, do}"); continue
            try: t = score.when(l.get("when")); who = score.who(l.get("who")); kind, value, more = score.what(l, outfits)
            except score.Bad as e: self.error(w, str(e)); continue
            for c in ([t["cue"]] if t["kind"] == "cue" else []) + ([t["inside"][1]] if t["inside"] and t["inside"][0] == "cue" else []):
                asked.add(c)
                if c not in (d.get("cues") or {}): self.note(w, f"waits for the cue `{c}`, and nothing says when it is. Until `cues: {{{c}: {{start: ...}}}}` on this slide does, the line is silent")
            if kind == "wear" and t["kind"] == "cue" and not l.get("long"): self.note(w, "a fill that begins on a cue stays to the end. `long: 4` = for four beats, or use `during cue`")
            if kind in ("move", "effect") and t["kind"] == "always": self.error(w, f"`{value}` needs a rhythm, like `beat 1 of 4` or `every bar`")
            if isinstance(value, list) and len(value) < len(drawn) and who == "each different": self.note(w, f"{len(value)} fills for {len(drawn)} figures, so two of them wear the same")
            usual = {**figure.MOVES[value][2]} if kind == "move" else (effects.get(value) or {}).get("params") if kind == "effect" else dict(figure.FILLS[value["fill"]][2]) if isinstance(value, dict) and value["fill"] in figure.FILLS else None
            given = {k: v for k, v in (value.items() if isinstance(value, dict) else more.items()) if k != "fill"}
            for k in given if usual is not None else ():
                if k not in usual and not (kind == "effect" and k in ENTRY): self.error(w, f"unknown setting `{k}`{nearest(k, usual)}")
            if l.get("part") and known:
                if not figure.meant(l["part"], known): self.error(w, self.no_part("no figure here", l["part"], known))
                elif miss := [n for n, ps in names.items() if not figure.meant(l["part"], ps)]: self.note(w, f"`{l['part']}` does nothing on {', '.join(miss)}, there is no such part")
        asked |= {m.get("cue") for l in d.get("layers") or [] if isinstance(l, dict) and isinstance(l.get("pin"), dict) for m in l["pin"].values() if isinstance(m, dict)}
        for c in set(d.get("cues") or {}) - asked: self.note([*where, "cues"], f"nothing in the score waits for `{c}`")
        for n, ps in (o.get("keep") or {}).items():
            if self.named(n, names, [*where, "score", "keep"], "figure"):
                for p in ps or []:
                    if not figure.meant(p, names[n]): self.error([*where, "score", "keep", n], self.no_part(n, p, names[n]))

    @staticmethod
    def no_part(who, part, names):
        """Why there is no such part: a pair that is one shape, a plural, or a slip of the pen."""
        whole = str(part).split("-")[0]
        if figure.meant(whole, names): return f"{who} has a part `{part}`, only " + ", ".join(f"`{n}`" for n in sorted(names) if figure.fits(figure.meant(whole, names), n))
        return f"{who} has a part `{part}`" + (f", did you mean `{whole[:-1]}`? Names are singular, and one word takes all of them" if figure.meant(whole[:-1], names) else nearest(part, sorted(names)))

    def svg(self, tracks, at, text=None):
        from . import svg
        for i, t in enumerate(tracks if isinstance(tracks, list) else []):
            w = [*at, f"animate[{i}]"]
            if not self.keys(t, SVG, w): continue
            if isinstance(t.get("target"), str) and text and not svg.SvgDoc(text).select(t["target"]): self.error(w, f"nothing in the drawing is `{t['target']}`")
            if not t.get("target"): self.error(w, "needs `target`: \"#id\", \".class\" or a tag")
            if not t.get("prop") or not t.get("keys"): self.error(w, "needs `prop` and `keys`")

    def has_part(self, text, part):
        from . import figure
        try: return figure.Figure(text).push(part, lambda n, t: None)
        except (ValueError, SyntaxError): return True      # the drawing itself is broken, that is said elsewhere

    def lyrics(self, l, at):
        look = l.get("look"); name = look.get("extends") if isinstance(look, dict) else look
        if name: self.named(name, looks._files(), at, "look")
        for part in ("sections", "lines"):
            for n, o in (l.get(part) or {}).items() if isinstance(l.get(part), dict) else ():
                w = [*at, f"{part} {n}"]
                if not isinstance(o, dict) or not self.keys(o, HOW, w): continue
                if o.get("exit") is not None: self.named(o["exit"], presets.REACT, w, "exit")
                if o.get("enter") is not None: self.named(o["enter"], presets.ENTER, w, "enter preset")
        for i, r in enumerate(l.get("cast") or [] if isinstance(l.get("cast"), list) else []): self.keys(r, CAST, [*at, f"cast[{i}]"])
        for n, o in (l.get("words") or {}).items() if isinstance(l.get("words"), dict) else (): self.keys(o, WORD, [*at, f"words {n}"])

    # ---------- the whole ----------
    def read(self):
        s = self.spec
        if not isinstance(s, dict): self.error([], "a scene is a block of settings: width, height, layers..."); return self.found
        self.keys(s, SCENE, [])
        for k in ("width", "height", "layers"):
            if not s.get(k): (self.note if k == "layers" else self.error)([], f"needs `{k}`")
        block = lambda k: s[k] if isinstance(s.get(k), dict) else {}
        styles, sets, shared = block("styles"), block("effect_sets"), block("shared")
        for n, o in sets.items():
            w = [f"effect_sets {n}"]
            if self.keys(o, {"effects": LIST, "relay": DICT, "carousel": DICT}, w):
                self.effects(o.get("effects"), w, {}); self.behaviour(o.get("relay"), "relay", [*w, "relay"], {}); self.behaviour(o.get("carousel"), "carousel", [*w, "carousel"], MORE_CAROUSEL)
        self.outfits(block("outfits")); self.script(s.get("script"))
        if isinstance(s.get("script"), dict) and scripts.used(s):      # somebody speaks already
            for l in scripts.waiting(s): self.note(["script"], f"nobody says the line `{l.get('id')}` yet: a bubble does it with `line: {l.get('id')}`")
        self.content(s, [], styles, sets, shared, self.markers(s))
        for n, o in shared.items():
            w = [f"shared {n}"]
            if self.keys(o, SHARED, w): self.content(o, w, {**styles, **(o.get("styles") or {})}, sets, shared, self.markers(o))
        return self.found


def check(spec, base=None, build=True):
    """What is wrong in a scene, the first thing first. build: also put the scene together when it reads well."""
    r = Reader(spec, base); found = r.read()
    if build and not any(x["level"] == "error" for x in found):
        from .scene import Scene
        try:
            sc = Scene(spec, base)
            for w in sc.warnings: r.note([], w)
            tails(sc, r, [])
        except Exception as e: r.error([], f"the engine cannot build it: {type(e).__name__}: {e}")
    return found


def tails(sc, r, where):
    """Bubbles whose tail does not get to the one who speaks, or that lie on the mouth."""
    from .bubble import BubbleSprite, _inner
    for i, L in enumerate(sc.layers):
        if not L.units: continue
        at = [*where, f"layers[{i}] {L.spec.get('name') or L.spec.get('type')}"]; sp = L.units[0].sprite
        if isinstance(sp, BubbleSprite):
            t = sp.span()[0]
            if sc.camera: sc.camera.open(t)      # the panels as they are then
            got = sp.short(t)
            if got is None: continue
            gap, usual = got; what = f"`{sp.o['point']}`" if isinstance(sp.o.get("point"), str) else "its point"
            if gap == 0: r.note(at, f"the bubble lies on {what}, so it has no tail")
            elif gap > 1.5 * usual and gap > L.spec.get("size", 46): r.note(at, f"its tail ends {gap:.0f} px before {what}, so it is not clear who speaks; without `reach: {sp.reach:g}` it ends {usual:.0f} px before it")
        elif L.spec.get("type") == "slide" and (inner := _inner(L)): tails(inner, r, at)


def report(found):
    """The findings as lines of text."""
    bad = sum(x["level"] == "error" for x in found); rest = len(found) - bad
    lines = [f"{x['level'].upper():5} {x['where']}: {x['text']}" for x in found]
    return "\n".join([*lines, "OK" if not found else f"{bad} error{'s' * (bad != 1)}, {rest} note{'s' * (rest != 1)}"])
