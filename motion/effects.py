"""Layer effects: GPU shader passes over a layer's frame (grain, light leaks, waves, glitch, beat punch).

A layer gets a stack in scene.yaml:
    effects:
      - effect: grain            # a file in the effects library: motion/effects/<name>.yaml or <library>/Effects
        amount: 0.6              # 0..1, how strong (the effect's own params may be given too)
        when: always             # always | beat | at | change | in | out | moves ... (motion/events.py, motion/lights.py)
      - effect: wave
        when: beat
        every: 8                 # every 8th beat (beat mode); strong: true = only downbeats
        duration: 1.4            # seconds one event lasts (progress 0..1 inside the shader)
        sections: [chorus]       # only in these section kinds (or names); omit = everywhere
      - effect: glitch
        when: at
        at: [62.1, 95.4]         # scene times
        duration: 0.3

An effect file holds: description, params {name: {default, min, max, help}}, the default timing (when/duration...)
and `shader:` — GLSL that defines `vec4 fx(vec2 uv)`. It can call src(uv) (the layer's pixels), and read
amount (0..1 envelope now), progress (0..1 inside the current event), time (s), res (px), px (1 scene px in uv),
seed, dep(uv) (0 far .. 1 near; effects with `needs: depth`), and its params by name (numbers → float, "#RRGGBB" → vec3; a param with `choices: [a, b, c]` is the index 0, 1, 2). hash12/hash13/vnoise are provided.

`reach: {x: ..., y: ...}` says how far outside the frame src() may look, in scene px: a number or a formula over the
effect's params, amount, w and h (the frame). The layer is drawn that much larger before its effects and cropped after,
so an effect that bends the picture finds the real picture behind the frame edge. Without `reach` the edge is stretched.
`spares_edge: true`: pic(uv) says how much of the pixel is the picture itself (1) and not the paper or the line around it, its
shadow or a light (0). Such an effect goes before the others, while everything is still in its place.
`resting: true`: it is seen in the editor's composition view, too, where nothing moves.
`fill: true`: where the picture itself ends inside that margin, it is enlarged just enough to cover it (depth).

`fits: [moves, always]`: the moments the effect is best for, the best one first. The app lists effects that fit what happens to a layer
before the others, and gives a new one its first moment there is when its own `when` does not exist. Without `fits` it is `when`, then
that something comes, goes or changes. `answers`: the only moments it does anything at, where there are such. `needs: depth` fits only where there is a picture to take it from.

`draw: flash` instead of a shader: the effect is drawn around the figure from its outline (motion/lights.py); with
`moves: true` it pushes the figure itself. `looks` {name: values}
are ready settings of an effect; a param may have a `label`, and `list: true` for several colors.
"""
import ast, bisect, functools, glob, operator, os, re
import numpy as np
import yaml
from PIL import Image
from . import events

BUILTIN = os.path.join(os.path.dirname(__file__), "effects")

PRELUDE = """#version 330
uniform sampler2D tex;
uniform sampler2D depthTex;
uniform sampler2D picTex;
uniform vec2 res;
uniform float time, amount, progress, seed, scale;
in vec2 uv;
out vec4 outColor;
vec2 px = 1.0 / res;
// uv 0..1 is the frame; the textures hold fxPad more on each side; fxLo..fxHi is where the picture has pixels
uniform vec2 fxPad, fxLo, fxHi;
vec2 fxMap(vec2 p) { return (clamp(p, fxLo, fxHi) + fxPad) / (1.0 + 2.0 * fxPad); }
vec4 src(vec2 p) { return texture(tex, fxMap(p)); }
float dep(vec2 p) { return texture(depthTex, fxMap(p)).r; }
float pic(vec2 p) { return texture(picTex, fxMap(p)).r; }
float hash12(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
float hash13(vec3 p3) { p3 = fract(p3 * 0.1031); p3 += dot(p3, p3.zyx + 31.32); return fract((p3.x + p3.y) * p3.z); }
float vnoise(vec2 p) { vec2 i = floor(p), f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash12(i), hash12(i + vec2(1, 0)), u.x), mix(hash12(i + vec2(0, 1)), hash12(i + vec2(1, 1)), u.x), u.y); }
"""
MAIN = "\nvoid main() { outColor = fx(uv); }\n"
VERT = """#version 330
in vec2 pos; out vec2 uv;
uniform vec2 fxPad;
void main() { uv = (pos * 0.5 + 0.5) * (1.0 + 2.0 * fxPad) - fxPad; gl_Position = vec4(pos, 0.0, 1.0); }
"""
TIMING = ("when", "every", "strong", "offset", "at", "duration", "attack", "sections", "amount", "start", "end", "fade_in", "fade_out")


def user_dir():
    d = os.environ.get("WEMOTION_EFFECTS")
    if d: return d
    looks = os.environ.get("WEMOTION_LOOKS")
    return os.path.join(os.path.dirname(looks), "Effects") if looks else None


def _files():
    out = {}
    for d in (BUILTIN, user_dir()):
        if d and os.path.isdir(d):
            for p in sorted(glob.glob(os.path.join(d, "*.yaml"))):
                out[os.path.splitext(os.path.basename(p))[0]] = p
    return out


@functools.lru_cache(maxsize=64)
def _load(path, mtime):
    with open(path, encoding="utf-8") as f: return yaml.safe_load(f) or {}


def get(name):
    p = _files().get(name)
    return _load(p, os.path.getmtime(p)) if p else None


def fits(fx):
    """The moments an effect is best for, the best one first."""
    got = [w for w in fx.get("fits") or [] if w in events.ALL or w in ("always", "beat", "at", "change")]
    return got or list(dict.fromkeys([fx.get("when", "always"), "change", "in", "out", "pose"]))


def listing():
    out = []
    for name, p in _files().items():
        e = _load(p, os.path.getmtime(p))
        out.append({"name": name, "description": e.get("description", ""), "params": e.get("params", {}),
                    "timing": {k: e[k] for k in TIMING if k in e}, "order": list(e.get("params") or {}), "draw": bool(e.get("draw")), "moves": bool(e.get("moves")), "fits": fits(e), "answers": e.get("answers") or [], "needs": e.get("needs"),
                    "looks": [{"name": n, "values": v or {}} for n, v in (e.get("looks") or {}).items()], "builtin": p.startswith(BUILTIN), "path": p})
    return out


# ---------- presets: sets of effects with their settings, under a name ----------
# In the library: a file per set, {effects: [entries as in a layer], relay: {...}}. It comes into a project as a copy, so a finished
# project never changes by itself.
# In a project: `effect_sets: {name: {effects: [...], relay: {...}}}`, once for the whole project. Any list of effects names one with
# {set: name}; a change of the set is seen wherever it is named. `own: {bounce: {height: 120}}` is what is different in this place, by
# effect (null: as if the set did not say it). An effect that is in a set twice has an `id`, its name there is "sparks 2".
# relay / carousel: settings of the behavior, for slides that have this behavior and name the set in `inside_effects`.

BEHAVIORS = ("relay", "carousel")


def _with(x, own): return {k: v for k, v in {**x, **(own if isinstance(own, dict) else {})}.items() if v is not None and k != "id"}


def unfold(stack, sets, warn=lambda m: None):
    """A list of effects with the entries of its sets in place of their names."""
    out = []
    for e in stack or []:
        if not isinstance(e, dict): continue
        if "set" not in e: out.append(e); continue
        s = (sets or {}).get(e["set"]); own = e.get("own") or {}
        if not isinstance(s, dict): warn(f"The set of effects \"{e['set']}\" is not in the project"); continue
        if e.get("off"): continue
        out += [_with(x, own.get(f"{x['effect']} {x['id']}" if x.get("id") else x["effect"])) for x in s.get("effects") or [] if isinstance(x, dict) and "effect" in x]
    return out


def unfold_all(spec, warn):
    """Unfolds the sets a scene names: what its layers take is returned, what is for everything inside is put into `spec`."""
    sets = spec.get("effect_sets"); named = lambda l: any(isinstance(e, dict) and "set" in e for e in l or [])
    if named(spec.get("inside_effects")):
        for e in spec["inside_effects"]:
            s = (sets or {}).get(e.get("set")) if isinstance(e, dict) and not e.get("off") else None
            for k in BEHAVIORS:
                if isinstance(s, dict) and isinstance(s.get(k), dict) and isinstance(spec.get(k), dict): spec[k] = _with({**spec[k], **s[k]}, (e.get("own") or {}).get(k))
        spec["inside_effects"] = unfold(spec["inside_effects"], sets, warn)
    return [{**l, "effects": unfold(l["effects"], sets, warn)} if isinstance(l, dict) and named(l.get("effects")) else l for l in spec.get("layers") or []]


READY_SETS = os.path.join(BUILTIN, "presets")


def sets_dir():
    d = user_dir(); return os.path.join(d, "Presets") if d else None


def sets():
    """The presets: the ready ones, then the user's; one of the user's takes the place of a ready one of the same name."""
    out = {}
    for d in (READY_SETS, sets_dir()):
        for p in sorted(glob.glob(os.path.join(glob.escape(d), "*.yaml"))) if d else ():
            e = _load(p, os.path.getmtime(p)); l = [x for x in e.get("effects") or [] if isinstance(x, dict)] if isinstance(e, dict) else []
            if l: n = os.path.splitext(os.path.basename(p))[0]; out[n] = {"name": n, "effects": l, "behavior": {k: e[k] for k in BEHAVIORS if isinstance(e.get(k), dict)}, "builtin": d == READY_SETS, "path": p}
    return list(out.values())


def save_set(name, entries, behavior=None):
    """Writes a preset, over the one of the same name. Returns its path."""
    name = re.sub(r"[/:\\\x00-\x1f]", "-", name).strip().lstrip(".")
    if not name or not sets_dir(): raise ValueError("a preset needs a name and a library")
    os.makedirs(sets_dir(), exist_ok=True); p = os.path.join(sets_dir(), name + ".yaml")
    with open(p + ".new", "w", encoding="utf-8") as f: yaml.safe_dump({"effects": entries, **(behavior or {})}, f, allow_unicode=True, sort_keys=False)
    os.replace(p + ".new", p); return p


# ---------- timing: how strong the effect is at time t ----------

def _ease(x): return x * x * (3 - 2 * x)


def allowed(spec, t, clock):
    """Whether the entry works at t at all: its start, end and sections."""
    if "start" in spec and t < spec["start"] or "end" in spec and t > spec["end"]: return False
    secs = spec.get("sections")
    if secs:
        sec = clock.section(t) if clock else None
        if not sec or not (sec.get("kind") in secs or sec.get("name") in secs): return False
    return True


def later(spec, by):
    """An entry as it is on a layer that begins at `by`: its times (`at`, `start`, `end`) count from the start of the layer."""
    if not by: return spec
    out = {**spec, **{k: spec[k] + by for k in ("start", "end") if isinstance(spec.get(k), (int, float))}}
    if isinstance(spec.get("at"), list): out["at"] = [t + by for t in spec["at"]]
    return out


def faded(spec, a, b):
    """An entry that fades needs to know from when to when: without a `start` or an `end` of its own it is there as long as its layer (a to b)."""
    return {"start": a, "end": b, **spec} if spec.get("fade_in") or spec.get("fade_out") else spec


def fade(spec, t):
    """How much of an entry is there at t by its `fade_in` and `fade_out`, seconds from its start and before its end."""
    out = 1.0
    for k, edge, way in (("fade_in", "start", 1), ("fade_out", "end", -1)):
        long, at = spec.get(k), spec.get(edge)
        if isinstance(long, (int, float)) and long > 0 and isinstance(at, (int, float)): out *= _ease(min(max((t - at) * way / long, 0.0), 1.0))
    return out


def share(spec, cast, t):
    """How much an entry is for a layer at t, by its `roles`; cast: {role: fn(t) -> 0..1}. Roles that are not from here say nothing."""
    mine = [cast[r] for r in spec.get("roles") or () if r in cast] if cast else ()
    return min(sum(f(t) for f in mine), 1.0) if mine else 1.0


def times(spec, a, b, clock):
    """The times in (a, b] of an entry with `when: beat` or `at`, scene time."""
    if "_times" in spec: return [x for x in spec["_times"](a, b) if allowed(spec, x, clock)]      # a line of a score says when (motion/score.py)
    if spec.get("when") == "at": return [x for x in sorted(spec.get("at") or []) if a < x <= b and allowed(spec, x, clock)]
    if spec.get("when") != "beat" or not clock or not clock.beats: return []
    # every N-th beat, or every N-th strong beat (bar start) when strong: counted in that list
    every, off = max(1, int(spec.get("every", 1))), int(spec.get("offset", 0))
    ticks = clock.strong_beats() if spec.get("strong") else clock.beats
    i, j = (bisect.bisect_right(ticks, x - clock.offset) for x in (a, b))
    return [x for k in range(i, j) if (k - off) % every == 0 and allowed(spec, x := ticks[k] + clock.offset, clock)]


def envelope(spec, t, clock, moments=None):
    """(amount, progress) of one stack entry at scene time t. amount 0 = the pass is skipped.
    moments(when, a, b): the times in (a, b] when something of that kind happens to the layer. It may also have
    `during(when, t)` -> (how strong, how far 0..1) or None, for what lasts, and `cast`, the roles of the layer."""
    if not allowed(spec, t, clock): return 0.0, 0.0
    amt = float(spec.get("amount", 1.0)) * fade(spec, t)
    when = spec.get("when", "always")
    cast = getattr(moments, "cast", None)
    if when == "always": return amt * share(spec, cast, t), (t % 1.0)
    if events.lasts(when):
        now = moments.during(when, t) if hasattr(moments, "during") else None
        return (amt * now[0] * share(spec, cast, t), now[1]) if now else (0.0, 0.0)
    dur = max(float(spec.get("duration", 0.5)), 1e-3)
    attack = float(spec.get("attack", 0.0))
    if when in ("beat", "at"): past = times({k: v for k, v in spec.items() if k not in ("sections", "start", "end")}, t - dur - 1e-6, t, clock)
    else: past = moments(when, t - dur - 1e-6, t) if moments else []
    if cast and spec.get("roles"): past = [x for x in past if share(spec, cast, x) >= 0.5]
    if not past: return 0.0, 0.0
    p = (t - max(past)) / dur
    if p < 0 or p > 1: return 0.0, 0.0
    env = (p / attack * dur) if attack and p * dur < attack else 1.0
    env = min(env, 1.0) * (1 - _ease(p) if not attack else 1 - _ease(max(0.0, (p * dur - attack) / max(dur - attack, 1e-6))))
    return amt * env, p


# ---------- how far outside the frame the effects look ----------

_OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul, ast.Div: operator.truediv,
        ast.USub: operator.neg, ast.Lt: operator.lt, ast.LtE: operator.le, ast.Gt: operator.gt, ast.GtE: operator.ge}
_FUNCS = {"max": max, "min": min, "abs": abs}


def _formula(expr, names):
    """A number, or simple arithmetic over names: + - * /, comparisons, a if b else c, max, min, abs."""
    def ev(n):
        if isinstance(n, ast.Constant) and isinstance(n.value, (int, float)): return n.value
        if isinstance(n, ast.Name): return names[n.id]
        if isinstance(n, ast.BinOp): return _OPS[type(n.op)](ev(n.left), ev(n.right))
        if isinstance(n, ast.UnaryOp): return _OPS[type(n.op)](ev(n.operand))
        if isinstance(n, ast.Compare) and len(n.ops) == 1: return _OPS[type(n.ops[0])](ev(n.left), ev(n.comparators[0]))
        if isinstance(n, ast.IfExp): return ev(n.body) if ev(n.test) else ev(n.orelse)
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and not n.keywords:
            return _FUNCS[n.func.id](*map(ev, n.args))
        raise ValueError(f"not allowed in a formula: {ast.dump(n)[:60]}")
    return float(ev(ast.parse(str(expr), mode="eval").body))


def _params(fx, spec):
    params = {k: (v.get("default") if isinstance(v, dict) else v) for k, v in (fx.get("params") or {}).items()}
    params.update({k: v for k, v in spec.items() if k in params})
    return params


def options(fx, spec):
    """The settings of a drawn effect, each within its range."""
    out = _params(fx, spec)
    for k, p in (fx.get("params") or {}).items():
        v = out[k]
        if isinstance(p, dict) and p.get("points") and isinstance(v, str) and v: continue      # a named point of the figure (motion/points.py)
        if isinstance(p, dict) and isinstance(p.get("default"), (int, float)):
            v = float(v) if isinstance(v, (int, float)) else float(p["default"]); out[k] = min(max(v, p.get("min", 0.0)), p.get("max", max(len(p.get("choices", ())) - 1, v)))
        elif not v: out[k] = p["default"]
    return out


def reach(stack, w, h, t=None, clock=None, fill=False, warn=None, moments=None):
    """(x, y): scene px the stack needs around a w x h frame. Passes feed each other, so their reaches add up.
    With t only the effects active at that moment count. It comes from the settings, not from the momentary
    strength, so the margin holds still while an effect moves. fill=True: only effects with `fill: true`."""
    out = [0.0, 0.0]
    for spec in stack or []:
        if not isinstance(spec, dict) or spec.get("off"): continue
        fx = get(spec.get("effect", ""))
        if not fx or not fx.get("reach") or (fill and not fx.get("fill")): continue
        merged = {**{k: fx[k] for k in TIMING if k in fx}, **spec}
        if t is not None and envelope(merged, t, clock, moments)[0] <= 1e-4: continue
        r = fx["reach"] if isinstance(fx["reach"], dict) else {"x": fx["reach"], "y": fx["reach"]}
        try:
            names = {k: float(v) for k, v in _params(fx, spec).items() if not isinstance(v, str)}
            names.update(w=w, h=h, amount=float(merged.get("amount", 1.0)))
            got = [_formula(r.get(k, 0), names) for k in "xy"]
        except (KeyError, ValueError, SyntaxError, TypeError, ZeroDivisionError) as e:
            if warn is not None: warn(f"Effect {spec['effect']}: bad reach: {e}")
            continue
        for i, size in enumerate((w, h)): out[i] += min(max(got[i], 0.0), size)
    return min(out[0], w), min(out[1], h)


# ---------- GPU ----------

class _GPU:
    def __init__(self):
        import moderngl
        self.ctx = moderngl.create_standalone_context()
        self.vbo = self.ctx.buffer(np.array([-1, -1, 1, -1, -1, 1, 1, 1], dtype="f4").tobytes())
        self.progs, self.size, self.tex, self.fbo, self.extra = {}, None, None, None, {}

    def prog(self, name, shader):
        key = (name, hash(shader))
        if key not in self.progs:
            p = self.ctx.program(vertex_shader=VERT, fragment_shader=PRELUDE + shader + MAIN)
            self.progs[key] = (p, self.ctx.vertex_array(p, [(self.vbo, "2f", "pos")]))
        return self.progs[key]

    def more(self, unit, img):
        """One more picture for the shaders, as texture `unit`."""
        t = self.extra.get(unit)
        if t is None or t.size != img.size:
            t = self.extra[unit] = self.ctx.texture(img.size, 4); t.filter = (self.ctx.LINEAR, self.ctx.LINEAR)
        t.write(img.convert("RGBA").transpose(Image.FLIP_TOP_BOTTOM).tobytes()); return t

    def textures(self, size):
        if self.size != size:
            self.tex = [self.ctx.texture(size, 4) for _ in range(2)]
            for t in self.tex: t.filter = (self.ctx.LINEAR, self.ctx.LINEAR); t.repeat_x = t.repeat_y = False
            self.fbo = [self.ctx.framebuffer([t]) for t in self.tex]
            self.size = size
        return self.tex, self.fbo


_gpu = None
_gpu_error = None


def gpu():
    global _gpu, _gpu_error
    if _gpu is None and _gpu_error is None:
        try: _gpu = _GPU()
        except Exception as e: _gpu_error = str(e)
    return _gpu


def _hex(v):
    v = v.lstrip("#")
    return tuple(int(v[i:i + 2], 16) / 255 for i in (0, 2, 4))


def needs(stack):
    """Extra inputs the stack's effects need (e.g. {"depth"})."""
    out = set()
    for spec in stack or []:
        fx = get(spec.get("effect", "")) if isinstance(spec, dict) and not spec.get("off") else None
        if fx and fx.get("needs"): out.update([fx["needs"]] if isinstance(fx["needs"], str) else fx["needs"])
    return out


def spares(stack):
    """Whether an effect of the stack has to know what is the picture and what the edge around it."""
    return any((get(e.get("effect", "")) or {}).get("spares_edge") for e in stack or [])


def apply(img, stack, t, clock, scale=1.0, warn=None, depth=None, pad=(0, 0), bounds=None, moments=None, picture=None):
    """Run the layer's effect stack over its frame (an RGBA PIL image of the whole canvas).
    depth: the layer drawn with its depth map instead of its pixels (same size), for effects that need it.
    picture: the same, white where the picture itself is and black where its edge is, for effects that spare the edge.
    pad: img is larger than the frame by this many pixels on each side; the result is cropped to the frame.
    bounds: (x0, y0, x1, y1) in frame pixels, where the layer has picture to show; beyond it the edge is stretched."""
    frame = (img.width - 2 * pad[0], img.height - 2 * pad[1])
    def crop(im): return im.crop((pad[0], pad[1], pad[0] + frame[0], pad[1] + frame[1])) if any(pad) else im
    passes = []
    for i, spec in enumerate(stack or []):
        if not isinstance(spec, dict) or spec.get("off"): continue
        fx = get(spec.get("effect", ""))
        if not fx:
            if warn is not None: warn(f"Unknown effect: {spec.get('effect')}")
            continue
        if not fx.get("shader"): continue
        merged = {**{k: fx[k] for k in TIMING if k in fx}, **spec}
        amount, progress = envelope(merged, t, clock, moments)
        if amount <= 1e-4: continue
        params = _params(fx, spec)
        if fx.get("needs") == "depth" and depth is None:
            if warn is not None: warn(f"Effect {spec['effect']}: no depth map for this layer (image layers only)")
            continue
        passes.append((spec["effect"], fx["shader"], amount, progress, params, spec.get("seed", i + 1), not fx.get("spares_edge")))
    if not passes: return crop(img)
    passes.sort(key=lambda p: p[-1])
    g = gpu()
    if g is None:
        if warn is not None: warn(f"Effects are off: no GPU context ({_gpu_error})")
        return crop(img)
    w, h = img.size
    fw, fh = frame
    x0, y0, x1, y1 = bounds or (-pad[0], -pad[1], fw + pad[0], fh + pad[1])
    where = {"fxPad": (pad[0] / fw, pad[1] / fh), "fxLo": (x0 / fw, 1 - y1 / fh), "fxHi": (x1 / fw, 1 - y0 / fh)}
    tex, fbo = g.textures((w, h))
    # GL rows go bottom-up: flip in, flip out
    tex[0].write(img.transpose(Image.FLIP_TOP_BOTTOM).tobytes())
    more = {name: (unit, g.more(unit, im)) for unit, name, im in ((1, "depthTex", depth), (2, "picTex", picture if not all(p[-1] for p in passes) else None)) if im is not None}
    cur = 0
    for name, shader, amount, progress, params, seed, _ in passes:
        try: prog, vao = g.prog(name, shader)
        except Exception as e:
            if warn is not None: warn(f"Effect {name}: shader error: {str(e).strip()[:300]}")
            continue
        for k, v in dict(time=t, amount=amount, progress=progress, seed=float(seed), scale=float(scale)).items():
            if k in prog: prog[k].value = v
        if "res" in prog: prog["res"].value = (float(fw), float(fh))
        for k, v in where.items():
            if k in prog: prog[k].value = v
        for k, v in params.items():
            if k not in prog: continue
            prog[k].value = _hex(v) if isinstance(v, str) and v.startswith("#") else float(v)
        tex[cur].use(0)
        if "tex" in prog: prog["tex"].value = 0
        for k, (unit, t2) in more.items():
            if k in prog: t2.use(unit); prog[k].value = unit
        fbo[1 - cur].use()
        vao.render(mode=5)   # triangle strip
        cur = 1 - cur
    data = fbo[cur].read(components=4)
    return crop(Image.frombytes("RGBA", (w, h), data).transpose(Image.FLIP_TOP_BOTTOM))
