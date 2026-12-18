"""Layer effects: GPU shader passes over a layer's frame (grain, light leaks, waves, glitch, beat punch).

A layer gets a stack in scene.yaml:
    effects:
      - effect: grain            # a file in the effects library: motion/effects/<name>.yaml or <library>/Effects
        amount: 0.6              # 0..1, how strong (the effect's own params may be given too)
        when: always             # always | beat | at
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
"""
import functools, glob, os
import numpy as np
import yaml
from PIL import Image

BUILTIN = os.path.join(os.path.dirname(__file__), "effects")

PRELUDE = """#version 330
uniform sampler2D tex;
uniform sampler2D depthTex;
uniform vec2 res;
uniform float time, amount, progress, seed, scale;
in vec2 uv;
out vec4 outColor;
vec2 px = 1.0 / res;
vec4 src(vec2 p) { return texture(tex, clamp(p, 0.0, 1.0)); }
float dep(vec2 p) { return texture(depthTex, clamp(p, 0.0, 1.0)).r; }
float hash12(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
float hash13(vec3 p3) { p3 = fract(p3 * 0.1031); p3 += dot(p3, p3.zyx + 31.32); return fract((p3.x + p3.y) * p3.z); }
float vnoise(vec2 p) { vec2 i = floor(p), f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash12(i), hash12(i + vec2(1, 0)), u.x), mix(hash12(i + vec2(0, 1)), hash12(i + vec2(1, 1)), u.x), u.y); }
"""
MAIN = "\nvoid main() { outColor = fx(uv); }\n"
VERT = """#version 330
in vec2 pos; out vec2 uv;
void main() { uv = pos * 0.5 + 0.5; gl_Position = vec4(pos, 0.0, 1.0); }
"""
TIMING = ("when", "every", "strong", "offset", "at", "duration", "attack", "sections", "amount", "start", "end")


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


def listing():
    out = []
    for name, p in _files().items():
        e = _load(p, os.path.getmtime(p))
        out.append({"name": name, "description": e.get("description", ""), "params": e.get("params", {}),
                    "timing": {k: e[k] for k in TIMING if k in e}, "builtin": p.startswith(BUILTIN), "path": p})
    return out


# ---------- timing: how strong the effect is at time t ----------

def _ease(x): return x * x * (3 - 2 * x)


def envelope(spec, t, clock):
    """(amount, progress) of one stack entry at scene time t. amount 0 = the pass is skipped."""
    amt = float(spec.get("amount", 1.0))
    if "start" in spec and t < spec["start"]: return 0.0, 0.0
    if "end" in spec and t > spec["end"]: return 0.0, 0.0
    secs = spec.get("sections")
    if secs:
        sec = clock.section(t) if clock else None
        if not sec or not (sec.get("kind") in secs or sec.get("name") in secs): return 0.0, 0.0
    when = spec.get("when", "always")
    if when == "always": return amt, (t % 1.0)
    dur = max(float(spec.get("duration", 0.5)), 1e-3)
    attack = float(spec.get("attack", 0.0))
    t0 = None
    if when == "at":
        past = [a for a in (spec.get("at") or []) if a <= t]
        t0 = max(past) if past else None
    elif when == "beat" and clock and clock.beats:
        # every N-th beat, or every N-th strong beat (bar start) when strong: counted in that list
        every, off = max(1, int(spec.get("every", 1))), int(spec.get("offset", 0))
        ticks = clock.strong_beats() if spec.get("strong") else clock.beats
        import bisect
        st = t - clock.offset
        i = bisect.bisect_right(ticks, st) - 1
        while i >= 0 and ticks[i] > st - dur - 1e-6:
            if (i - off) % every == 0: t0 = ticks[i] + clock.offset; break
            i -= 1
    if t0 is None: return 0.0, 0.0
    p = (t - t0) / dur
    if p < 0 or p > 1: return 0.0, 0.0
    env = (p / attack * dur) if attack and p * dur < attack else 1.0
    env = min(env, 1.0) * (1 - _ease(p) if not attack else 1 - _ease(max(0.0, (p * dur - attack) / max(dur - attack, 1e-6))))
    return amt * env, p


# ---------- GPU ----------

class _GPU:
    def __init__(self):
        import moderngl
        self.ctx = moderngl.create_standalone_context()
        self.vbo = self.ctx.buffer(np.array([-1, -1, 1, -1, -1, 1, 1, 1], dtype="f4").tobytes())
        self.progs, self.size, self.tex, self.fbo, self.depth = {}, None, None, None, None

    def prog(self, name, shader):
        key = (name, hash(shader))
        if key not in self.progs:
            p = self.ctx.program(vertex_shader=VERT, fragment_shader=PRELUDE + shader + MAIN)
            self.progs[key] = (p, self.ctx.vertex_array(p, [(self.vbo, "2f", "pos")]))
        return self.progs[key]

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


def apply(img, stack, t, clock, scale=1.0, warn=None, depth=None):
    """Run the layer's effect stack over its frame (an RGBA PIL image of the whole canvas).
    depth: the layer drawn with its depth map instead of its pixels (same size), for effects that need it."""
    passes = []
    for i, spec in enumerate(stack or []):
        if not isinstance(spec, dict) or spec.get("off"): continue
        fx = get(spec.get("effect", ""))
        if not fx:
            if warn is not None: warn(f"Unknown effect: {spec.get('effect')}")
            continue
        merged = {**{k: fx[k] for k in TIMING if k in fx}, **spec}
        amount, progress = envelope(merged, t, clock)
        if amount <= 1e-4: continue
        params = {k: (v.get("default") if isinstance(v, dict) else v) for k, v in (fx.get("params") or {}).items()}
        params.update({k: v for k, v in spec.items() if k in params})
        if fx.get("needs") == "depth" and depth is None:
            if warn is not None: warn(f"Effect {spec['effect']}: no depth map for this layer (image layers only)")
            continue
        passes.append((spec["effect"], fx["shader"], amount, progress, params, spec.get("seed", i + 1)))
    if not passes: return img
    g = gpu()
    if g is None:
        if warn is not None: warn(f"Effects are off: no GPU context ({_gpu_error})")
        return img
    w, h = img.size
    tex, fbo = g.textures((w, h))
    # GL rows go bottom-up: flip in, flip out
    tex[0].write(img.transpose(Image.FLIP_TOP_BOTTOM).tobytes())
    dtex = None
    if depth is not None:
        if g.depth is None or g.depth.size != (w, h):
            g.depth = g.ctx.texture((w, h), 4); g.depth.filter = (g.ctx.LINEAR, g.ctx.LINEAR)
        g.depth.write(depth.convert("RGBA").transpose(Image.FLIP_TOP_BOTTOM).tobytes())
        dtex = g.depth
    cur = 0
    for name, shader, amount, progress, params, seed in passes:
        try: prog, vao = g.prog(name, shader)
        except Exception as e:
            if warn is not None: warn(f"Effect {name}: shader error: {str(e).strip()[:300]}")
            continue
        for k, v in dict(time=t, amount=amount, progress=progress, seed=float(seed), scale=float(scale)).items():
            if k in prog: prog[k].value = v
        if "res" in prog: prog["res"].value = (float(w), float(h))
        for k, v in params.items():
            if k not in prog: continue
            prog[k].value = _hex(v) if isinstance(v, str) and v.startswith("#") else float(v)
        tex[cur].use(0)
        if "tex" in prog: prog["tex"].value = 0
        if dtex is not None and "depthTex" in prog:
            dtex.use(1); prog["depthTex"].value = 1
        fbo[1 - cur].use()
        vao.render(mode=5)   # triangle strip
        cur = 1 - cur
    data = fbo[cur].read(components=4)
    return Image.frombytes("RGBA", (w, h), data).transpose(Image.FLIP_TOP_BOTTOM)
