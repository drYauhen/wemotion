"""Roles and styles: what a layer is for in the picture, and how every such thing looks in one style.

    layers:
    - {type: shape, name: Wall, role: background, size: [1080, 1920], color: cool}
    - {type: ribbon, name: Floor, role: floor, ribbon: {width: 215}}
    - {type: video, name: Her, role: figure, src: ...}

A role is only a label. There are few of them (`ROLES`), the same for the whole program. A style is a file, motion/styles/<name>.yaml or
<library>/Styles/<name>.yaml, that says how each role looks:

    name: Thin Line
    about: Thin rings and lines on paper, figures with a thin outline, one very heavy font
    roles:
      figure: {edge: {kind: bands, params: {colors: "light light light dark", width: "4%"}}}      # a part of the size of the thing it goes on
      floor: {ribbon: {colors: "dark light light light dark", width: 200, below: the last color}}

`restyle` writes these settings into the layers, once; nothing stays linked, afterwards everything is changed by hand as ever. A layer takes only
what its type has. A role the style does not know gets the simple look of `Plain`. A layer without a role is left alone, so is a locked one.
What a style gave is noted in the layer (`styled`): what is different by now was changed by hand and stays when the next style comes,
unless `over`. Colors are named by their roles (motion/palette.py), so the colors of the project stay whatever the style is.
Where a thing stands and how it moves is not a matter of the style."""
import copy, glob, os
from functools import lru_cache
import yaml
from .looks import user_dir as looks_dir

ROLES = {"background": "What lies behind everything", "ornament": "A wheel, rays, rings, figures behind or around the main thing", "floor": "What the figures stand on",
         "ribbon": "A band or a strip that goes through the picture", "figure": "A person or a thing cut out of its picture", "frame": "A picture, a clip or a slide with an edge around it",
         "word": "A word or a line, also the lyrics"}
MOTION = {"comes", "comes_in", "stands", "moves", "speed", "goes", "goes_in", "from", "picture"}      # of an edge: how it moves, not how it looks
PLAIN = "Plain"
BUILTIN = os.path.join(os.path.dirname(__file__), "styles")
_FILL = ("color", "gradient", "gradient_bands", "stripes", "empty")
_SHAPE, _FILE, _TEXT = (*_FILL, "edge"), ("edge", "effects"), ("font", "color", "gradient", "gradient_bands", "stroke", "shadow", "tracking")
TAKES = {"shape": _SHAPE, "ribbon": ("ribbon",), "image": _FILE, "video": _FILE, "svg": _FILE, "slide": _FILE, "text": _TEXT, "lyrics": ("look",)}


def user_dir(): return os.path.join(os.path.dirname(looks_dir()), "Styles")


@lru_cache(128)
def _load(path, stamp):
    try:
        with open(path, encoding="utf-8") as f: d = yaml.safe_load(f)
    except (OSError, yaml.YAMLError): return {}
    return d if isinstance(d, dict) else {}


def files():
    """{name: path}; one of the user's takes the place of a ready one of the same name."""
    return {str(_load(p, os.path.getmtime(p)).get("name") or os.path.splitext(os.path.basename(p))[0]): p
            for folder in (BUILTIN, user_dir()) for p in sorted(glob.glob(os.path.join(glob.escape(folder), "*.yaml")))}


def get(name):
    p = files().get(name)
    if p is None: raise ValueError(f"there is no style “{name}”. There is: " + ", ".join(files()))
    return _load(p, os.path.getmtime(p))


def listing():
    own = user_dir()
    return [{"name": n, "about": str(get(n).get("about", "")), "roles": list(get(n).get("roles") or {}), "own": os.path.dirname(p) == own, "path": p} for n, p in files().items()]


def _size(l):
    """How large a thing is, px, for widths in percent."""
    if l.get("type") == "text": return float(l.get("size") or 160)
    box = l.get("size") if isinstance(l.get("size"), list) else (l.get("place") or {}).get("size")
    return float(max(box)) if box else float(l.get("width") or 800)


def _px(v, size):
    """`"4%"` in px of that size."""
    if isinstance(v, dict): return {k: _px(x, size) for k, x in v.items()}
    if isinstance(v, list): return [_px(x, size) for x in v]
    if isinstance(v, str) and v.endswith("%"):
        try: return max(1, round(float(v[:-1]) * size / 100))
        except ValueError: return v
    return v


def given(l, style):
    """What a style gives to this layer: {setting: value}, those of a ribbon as `ribbon.width`."""
    role, kind = l.get("role"), l.get("type"); roles = style.get("roles") or {}
    d = roles[role] if role in roles else (get(PLAIN).get("roles") or {}).get(role) or {}
    out = {k: _px(copy.deepcopy(v), _size(l)) for k, v in d.items() if k in TAKES.get(kind, ()) and k != "ribbon"}
    if kind == "ribbon": out.update({f"ribbon.{k}": copy.deepcopy(v) for k, v in (d.get("ribbon") or {}).items()})
    return out


def _unit(key): return "fill" if key in _FILL else key      # a color and the stripes over it are one thing: who changed one of them has made another fill


def _read(l, key): return (l.get("ribbon") or {}).get(key[7:]) if key.startswith("ribbon.") else l.get(key)


def _still(v):
    """An edge without its motion, anything else as it is."""
    return {**v, "params": {k: x for k, x in v["params"].items() if k not in MOTION}} if isinstance(v, dict) and isinstance(v.get("params"), dict) else v


def _write(l, key, v):
    d = l
    if key == "edge" and isinstance(v, dict) and isinstance(l.get("edge"), dict) and l["edge"].get("kind") == v.get("kind"):      # it goes on moving as it did
        v = {**v, "params": {**(v.get("params") or {}), **{k: x for k, x in (l["edge"].get("params") or {}).items() if k in MOTION}}}
    if key.startswith("ribbon."): d, key = l.setdefault("ribbon", {}), key[7:]
    if v is None: d.pop(key, None)
    else: d[key] = copy.deepcopy(v)


def by_hand(l):
    """The parts of a layer that are not any more as the last style gave them."""
    was = l.get("styled")
    if not isinstance(was, dict): return set()
    keys = {*was, *(_FILL if any(k in _FILL for k in was) else ())}
    return {_unit(k) for k in keys if _still(_read(l, k) or None) != _still(was.get(k) or None)}


def dress(l, style, over=False):
    """One layer in a style. Gives the parts that were left because they were changed by hand."""
    was, new = l.get("styled") if isinstance(l.get("styled"), dict) else {}, given(l, style); kept = set() if over else by_hand(l)
    note = {k: v for k, v in was.items() if _unit(k) in kept}
    if any(_unit(k) == "fill" for k in new) and "fill" not in kept:
        for k in _FILL:
            if k in TAKES[l["type"]]: _write(l, k, None)
    for k in was:
        if k not in new and _unit(k) not in kept: _write(l, k, None)
    for k, v in new.items():
        if _unit(k) not in kept: _write(l, k, v); note[k] = _still(copy.deepcopy(v))
    l["styled"] = note
    return kept


def restyle(spec, slide, name, over=False):
    """Everything with a role in `slide` (or in the project, when it is `spec` itself) in the style `name`, at any depth.
    Gives {"changed": n, "kept": [[name of the layer, what stays], ...], "locked": n}."""
    style = get(name); done = {"changed": 0, "kept": [], "locked": 0}; seen = set()
    def go(d):
        if d.get("locked"): done["locked"] += 1; return
        if d.get("role") in ROLES and d is not spec:
            kept = dress(d, style, over); done["changed"] += 1
            if kept: done["kept"].append([str(d.get("name") or d.get("text") or d.get("type")), sorted(k.removeprefix("ribbon.") for k in kept)])
        inside = d
        if d.get("use") is not None:      # a linked copy: its content is changed once, for every copy
            inside = (spec.get("shared") or {}).get(d["use"]) or {}
            if d["use"] in seen: return
            seen.add(d["use"])
        for l in inside.get("layers") or []:
            if isinstance(l, dict): go(l)
    go(slide)
    if done["changed"]: slide["style"] = name
    return done


def count(spec, slide):
    """How many things in it have a role."""
    def n(d, seen):
        inside = d
        if d.get("use") is not None:
            if d["use"] in seen: return 0
            seen = {*seen, d["use"]}; inside = (spec.get("shared") or {}).get(d["use"]) or {}
        return int(d is not spec and d.get("role") in ROLES) + sum(n(l, seen) for l in inside.get("layers") or [] if isinstance(l, dict))
    return n(slide, set())
