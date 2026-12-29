"""What went wrong while a frame was drawn: in words, with the place in the project, and a log of it for whoever repairs it.

    explain(e, spec, base) -> {"text", "place", "way", "part", "what", "trace", "key"}

text: what is wrong, for a person. The strict reader (motion/check.py) is asked first, it knows the right values. place: where, also
for a person. way: names of the layers from the scene down. what, trace: the bare error, for an agent. key: the same trouble has the same.

The log is one file for all projects, `errors.json` beside the socket of the app. The same trouble is one entry that grows: from, to =
the seconds of the project where it was met, times = how often. Agents read it with the tool `errors`, or `--errors` after the scene file."""
import datetime, fcntl, json, os

KEEP = 100


def path(): return os.environ.get("WEMOTION_ERRORS") or os.path.expanduser("~/Library/Application Support/WeMotion/errors.json")


def _frames(e):
    tb = e.__traceback__
    while tb: yield tb.tb_frame, tb.tb_lineno; tb = tb.tb_next


def _found(e):
    """([(number, layer as it is written)] from the scene down, "transition" or None): read from the frames the error went through."""
    from .scene import Layer, Scene
    way, part, scene, last = [], None, None, None
    def put(i, spec, who):
        nonlocal last
        if who != last: way.append((i, spec)); last = who
    for f, _ in _frames(e):
        if f.f_globals.get("__name__") != Scene.__module__: continue
        name, v = f.f_code.co_name, f.f_locals; me = v.get("self")
        if name == "_render" and isinstance(me, Scene): scene, part = me, None
        elif name in ("_draw", "_taking_over") and isinstance(v.get("layer"), Layer) and scene:
            l = v["layer"]; l = getattr(l, "of", l)      # a ghost in a carousel
            i = next((i for i, x in enumerate(scene.layers) if x is l), None); put(i, l.spec, id(l)); part = "transition" if name == "_taking_over" else part
        elif name == "__init__" and isinstance(me, Layer):      # it was not even put together
            i = next((i for i, x in enumerate(v["scene"].get("layers") or []) if x is v.get("spec")), None); put(i, v.get("spec") or {}, id(me)); part = None
    return way, part


def _said(e, way, part, spec, base):
    """What the strict reader says about that layer: (text, the setting it is in)."""
    from . import check
    d, at = spec, []
    for i, _ in way:
        made = d if d is spec or d.get("use") is None else (spec.get("shared") or {}).get(d["use"]) or {}
        if made is not d: at = [f"shared {d['use']}"]
        ls = made.get("layers") or []
        if i is None or i >= len(ls): return None
        d = ls[i]; at = [*at, f"layers[{i}] {d.get('name') or d.get('type') or ''}".rstrip()]
    here = " > ".join(at) or "scene"; best = None
    for x in check.check(spec, base, build=False):
        rest = x["where"][len(here):] if x["where"] == here or x["where"].startswith(here + " > ") else None
        if x["level"] != "error" or rest is None or "layers[" in rest: continue
        fits = 2 * (isinstance(e, KeyError) and repr(e.args[0] if e.args else None) in x["text"]) + (part is not None and rest.endswith(part))
        if best is None or fits > best[0]: best = (fits, x["text"], rest.removeprefix(" > "))
    return best and best[1:]


def explain(e, spec=None, base=None):
    from .agent import title
    try: way, part = _found(e)
    except Exception: way, part = [], None      # the explanation must never be the next trouble
    try: said = _said(e, way, part, spec, base) if isinstance(spec, dict) else None
    except Exception: said = None
    text = said[0] if said else f"a value that is not known here: {e.args[0]!r}" if isinstance(e, KeyError) and e.args else f"file not found: {e.filename}" if isinstance(e, FileNotFoundError) and e.filename else \
        f"the engine cannot draw it ({type(e).__name__}: {e})"
    part = said and said[1] or part; part = {"in": "the way in", "out": "the way out"}.get(part, part); names = [title(l) for _, l in way]; own = f"“{names[-1]}”" if names else ""
    place = "" if not names else (f"transition into {own}" if part == "transition" else own + (f", {part}" if part else "")) + (("," if part and part != "transition" else "") + f" in “{names[-2]}”" if len(names) > 1 else "")
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + os.sep
    trace = [f"{f.f_code.co_filename.removeprefix(here)}:{n} {f.f_code.co_name}" for f, n in _frames(e)][-3:]; what = f"{type(e).__name__}: {e}"[:500]
    return {"text": text, "place": place, "way": names, "part": part or "", "what": what, "trace": trace, "key": json.dumps([[i for i, _ in way], part, what], ensure_ascii=False)}


class Teller:
    """Explains the troubles of one scene. An explanation reads all of the scene, so each kind is worked out once."""
    def __init__(self, spec, base): self.spec, self.base, self.known = spec, base, {}
    def __call__(self, e):
        try: kind = (type(e), str(e), *((f.f_code, n) for f, n in _frames(e)), *(id(l) for _, l in _found(e)[0]))
        except Exception: return explain(e, self.spec, self.base)
        if kind not in self.known: self.known[kind] = explain(e, self.spec, self.base)
        return self.known[kind]


def line(x):
    """One line for a person: the place and what is wrong."""
    return f"{x['place'][:1].upper() + x['place'][1:]}: {x['text']}" if x["place"] else x["text"][:1].upper() + x["text"][1:]


# ---------- the log ----------
def _read(f):
    f.seek(0)
    try: d = json.loads(f.read() or "[]")
    except ValueError: d = []
    return [x for x in d if isinstance(x, dict)] if isinstance(d, list) else []


def note(x, folder, t=None, slide=(), origin=0.0, during="preview"):
    """Writes it down. t: seconds of what is open, `slide`: names of the open slides, `origin`: where second 0 of it is in the project."""
    try:
        os.makedirs(os.path.dirname(path()), exist_ok=True); now = datetime.datetime.now().isoformat(timespec="seconds")
        with open(path(), "a+", encoding="utf-8") as f:
            fcntl.flock(f, fcntl.LOCK_EX); every = _read(f); at = None if t is None else round(t + origin, 3); slide = list(slide)
            same = next((y for y in every if (y.get("folder"), y.get("slide"), y.get("key")) == (folder, slide, x["key"])), None)
            if same: every.remove(same)
            else: same = {**x, "project": os.path.basename(folder or "") or "?", "folder": folder, "slide": slide, "from": at, "to": at, "first": now, "times": 0}
            same.update({**x, "last": now, "times": same["times"] + 1, "during": during})
            if at is not None: same["from"], same["to"] = min(at, at if same["from"] is None else same["from"]), max(at, at if same["to"] is None else same["to"])
            f.seek(0); f.truncate(); f.write(json.dumps([*every, same][-KEEP:], ensure_ascii=False, indent=1))
    except OSError: pass      # no place to write: the frame matters more


def entries(folder=None):
    """What was written down, the latest first."""
    try:
        with open(path(), encoding="utf-8") as f: fcntl.flock(f, fcntl.LOCK_SH); every = _read(f)
    except OSError: return []
    same = lambda a, b: a and b and os.path.realpath(a) == os.path.realpath(b)
    return [x for x in reversed(every) if folder is None or same(x.get("folder"), folder)]


def listing(spec, folder, count=20):
    """The errors met in a project, and whether they are still there: each is drawn once more."""
    from . import graphics
    from .scene import Scene
    got = entries(folder)[:count]
    if not got: return "No error was met in this project. That says only what somebody has looked at: `check_frames` goes over all of it"
    sc, broken = None, None
    try: sc = Scene(json.loads(json.dumps(spec)), folder)
    except Exception as e: broken = explain(e, spec, folder)
    out = []
    for x in got:
        t = x.get("from")
        if broken: now = "STILL THERE" if broken["what"] == x["what"] else "not known, the project cannot be built: " + line(broken)
        elif t is None or t >= sc.duration: now = "not looked at again" + (", it lies after the end of the active zone" if t is not None else "")
        else:
            now = "gone"; k = min(1.0, 320 / max(sc.w, sc.h))
            for q in {t, x["to"]}:
                try:
                    with graphics.quick(k): sc.render(q, scale=k)
                except Exception as e: now = "STILL THERE" if (y := explain(e, spec, folder))["what"] == x["what"] else "now something else: " + line(y)
        when = "" if t is None else f"{t:.2f} s" if x["to"] - t < 0.01 else f"{t:.2f}-{x['to']:.2f} s"
        out.append(f"{now} | {when or 'no second'} | {line(x)} | {x['what']} at {x['trace'][-1] if x['trace'] else '?'} | {x['during']}, last {x['last'].replace('T', ' ')}" + (f", open was {' > '.join(x['slide'])}" if x["slide"] else ""))
    return "Seconds of the project, the latest first. They say where it was met, it can go on longer\n" + "\n".join(out)
