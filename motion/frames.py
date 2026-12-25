"""Frames: edges of the library with several views of one design, for things that change their state.

    # motion/frames/<name>.yaml or <library>/Frames/<name>.yaml
    name: Ink
    about: The double line of a comic
    kind: comic                    # the base, as in any edge (motion/edges)
    params: {width: 5}
    views:                         # only what differs from the base; another `kind` begins anew
      thick: {about: heavier, on a shadow, for the frame that matters now, params: {width: 8}, shadow: {rest: 0.5, distance: 2}}
    roles: {active: thick}         # our advice: which view goes with which state. rest = nobody is active, moving = on the way
    archived: true                 # not shown in the lists any more; projects that use it still find it

A project names it wherever an edge can stand and may change the base, a view, or which view is shown when nothing says which:

    edge: Ink
    edge: {extends: Ink, params: {color: "#1D3FBB"}, views: {thick: {params: {width: 12}}}, view: thick}

It is a reference: a change of the file is seen in every project. To leave the old projects as they are, archive it and save the new one
under another name. Who is in which state is not known here: a page says it (motion/route.py), and may give the roles in its own way,
`states: {active: {view: thick}}`."""
import glob, os, re
from functools import lru_cache
import yaml
from . import edges
from .graphics import rgba
from .looks import merge, user_dir as looks_dir

BUILTIN = os.path.join(os.path.dirname(__file__), "frames")
SHADOW = {"rest": 0.0, "distance": 1.0, "softness": 1.0}
STEPS = 8        # pictures on the way from one view to the next


def user_dir(): return os.path.join(os.path.dirname(looks_dir()), "Frames")


@lru_cache(256)
def _load(path, stamp):
    try:
        with open(path, encoding="utf-8") as f: d = yaml.safe_load(f)
    except (OSError, yaml.YAMLError): return {}
    return d if isinstance(d, dict) else {}


def files():
    """{name: path}; one of the user's takes the place of a ready one of the same name."""
    return {str(d.get("name") or os.path.splitext(os.path.basename(p))[0]): p for folder in (BUILTIN, user_dir()) for p in sorted(glob.glob(os.path.join(glob.escape(folder), "*.yaml")))
            for d in [_load(p, os.path.getmtime(p))]}


def stamp(): return [os.path.getmtime(p) for p in files().values()]      # another one: a file has changed


def get(name): p = files().get(name); return p and _load(p, os.path.getmtime(p))


def listing():
    """All of them, the archived ones too, for the app and for agents."""
    own = user_dir()
    return [{"name": n, "about": str(d.get("about", "")), "archived": bool(d.get("archived")), "own": os.path.dirname(p) == own, "path": p, "kind": d.get("kind"), "params": d.get("params") or {},
             "views": [{"name": v, "about": str((o or {}).get("about", ""))} for v, o in (d.get("views") or {}).items()], "roles": d.get("roles") or {}} for n, p in files().items() for d in [get(n)]]


def whole(o):
    """A reference with everything the library says about it; None when the library has no such frame. Any other edge as it is."""
    if isinstance(o, str): o = {"extends": o}
    if not isinstance(o, dict) or "extends" not in o and "views" not in o: return o
    base = get(o["extends"]) if "extends" in o else {}
    if base is None: return None
    d = merge({k: v for k, v in base.items() if k not in ("name", "about", "archived")}, {k: v for k, v in o.items() if k != "extends"}); views = {}
    for n, v in (d.get("views") or {}).items():
        v = v or {}; same = v.get("kind", d.get("kind")) == d.get("kind")
        views[n] = {"kind": v.get("kind", d.get("kind")), "params": {**((d.get("params") or {}) if same else {}), **(v.get("params") or {})}, "shadow": v.get("shadow", d.get("shadow"))}
    if d.get("view") in views: d.update(views[d["view"]])
    d["views"] = views; d["room"] = max(edges.margin({**v, "room": 0}, w) for v in (d, *views.values()) for w in (True, False)); return d


def filled(d, warn):
    """A layer or a scene with every reference to a frame filled in."""
    if isinstance(d, list): return [filled(x, warn) for x in d]
    if not isinstance(d, dict): return d
    d = dict(d)
    for k in ("layers", "panels", "living_frame", "pieces"):
        if isinstance(d.get(k), (dict, list)): d[k] = filled(d[k], warn)
    if isinstance(d.get("shared"), dict): d["shared"] = {n: filled(v, warn) for n, v in d["shared"].items()}
    if d.get("edge"):
        o = whole(d["edge"])
        if o is None: warn(f"{d.get('name', 'Edge')}: there is no frame “{d['edge'] if isinstance(d['edge'], str) else d['edge']['extends']}” in the library")
        d["edge"] = {} if o is None or isinstance(o, dict) and o.get("kind") == "none" and not o.get("views") else o
    return d


def role(o, state):
    """The view that is meant for a state when nobody says another one."""
    if "view" in o: return o["view"]
    r = o.get("roles") or {}; return r.get(state) or (r.get("inactive") if state not in ("active", "rest", "moving") else None)


def view(o, name):
    """One view as an edge like any other; the base when there is none of that name."""
    v = (o.get("views") or {}).get(name) or o; return {"kind": v.get("kind"), "params": v.get("params") or {}, "seed": o.get("seed", 1), "room": o.get("room", 0), "shadow": v.get("shadow")}


def _mixed(a, b, p):
    if isinstance(a, str): return ("#" + "".join(f"{round(x + (y - x) * p):02X}" for x, y in zip(rgba(a), rgba(b)))) if a.startswith("#") and str(b).startswith("#") else a if p < 0.5 else b
    return a + (b - a) * p


def between(a, b, p):
    """The edge on the way from one view to another: the same kind changes its settings, of two kinds one appears over the other."""
    p = round(p * STEPS) / STEPS
    if p <= 0 or a == b: return a
    if p >= 1: return b
    if a["kind"] != b["kind"]: return {**a, "mix": [b, p]}
    if a["kind"] not in edges.EDGES: return a
    x, y = edges.setting(a), edges.setting(b); return {**a, "params": {n: _mixed(x(n), y(n), p) for n in edges.EDGES[a["kind"]].params}}


def lifted(a, b, p):
    """The shadow under the frame on that way, or None."""
    if not a.get("shadow") and not b.get("shadow"): return None
    x, y = ({**SHADOW, **(v["shadow"] or {})} for v in (a, b))
    return {k: x[k] + (y[k] - x[k]) * p for k in SHADOW}


def save(name, o, about=""):
    """Writes the edge `o` of a project as a frame of the user's library, over their own one of the same name. Returns its path."""
    name = re.sub(r"[/:\\\x00-\x1f]", "-", name).strip().lstrip(".")
    if not name: raise ValueError("a frame needs a name")
    if o.get("extends") is not None and get(o["extends"]) is None: raise ValueError(f"there is no frame {o['extends']} in the library")
    base = (get(o["extends"]) if "extends" in o else None) or {}; d = merge(base, {k: v for k, v in o.items() if k != "extends"}); d.pop("archived", None)
    return _write(files().get(name), {**d, "name": name, "about": about or d.get("about", "")}, name)


def archive(name, on=True):
    """Out of the lists, or back; the projects that use it do not notice."""
    p = files()[name]
    return _write(p, {**{k: v for k, v in get(name).items() if k != "archived"}, "name": name, **({"archived": True} if on else {})}, name)


def _write(path, d, name):
    own = user_dir(); os.makedirs(own, exist_ok=True)
    p = path if path and os.path.dirname(path) == own else os.path.join(own, name + ".yaml")      # a ready one is changed as a copy in the library
    with open(p + ".new", "w", encoding="utf-8") as f: yaml.safe_dump(d, f, allow_unicode=True, sort_keys=False, width=140)
    os.replace(p + ".new", p); return p
