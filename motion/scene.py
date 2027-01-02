"""Scene: loads YAML/JSON, splits layers into units and computes their transforms over time."""
import collections, copy, json, math, os
from PIL import Image, ImageChops, ImageDraw
from . import easing, graphics, keep, presets, keys
from .graphics import Sprite, LiveSprite, text_sprite, overhang, load_font, rgba, gradient, transform, mul, scale_matrix, ground_shadow
from .rand import rng
from . import arrange, around, bands, bounce, bubble, script, collage, edges, effects, events, figure, filler, form, frames, inset, music, palette, paper, ribbon, cache, slides, transitions, travel, poses, figures, lights, points, relay, score, shapes, zones
from . import lyrics   # registers the lyric presets

def load(path):
    with open(path, encoding="utf-8") as f:
        if path.endswith((".yaml", ".yml")):
            import yaml; return yaml.safe_load(f)
        return json.load(f)

def combine(a, b, w=1.0):
    out = dict(a)
    for k, v in b.items():
        if k in ("sx", "sy", "opacity"): out[k] = out.get(k, 1.0) * (1 + (v - 1) * w)
        else: out[k] = out.get(k, 0.0) + v * w
    return out

def resolve(path, scene):
    """Find a file referenced by a scene: absolute, next to the scene file (its project), or in the working dir."""
    if os.path.isabs(path): return path
    base = scene.get("_base")
    if base and os.path.exists(os.path.join(base, path)): return os.path.join(base, path)
    return path


def _open_image(src, scene):
    """Open an image layer's file; a missing file becomes a visible placeholder instead of failing the scene."""
    p = resolve(src, scene)
    if os.path.exists(p): return Image.open(p).convert("RGBA")
    scene.setdefault("_warnings", []).append(f"Missing image: {src}")
    return _placeholder(f"missing: {os.path.basename(src)}")


def cropped(img, s):
    """The part of a picture named by `crop: [x, y, w, h]`, fractions of it; `width` is that of the whole picture, as for a video."""
    from .video import part
    c = part(s.get("crop"))
    if not c: return img
    x, y, w, h = c; W, H = img.size; x0, y0 = round(x * W), round(y * H)
    return img.crop((x0, y0, max(round((x + w) * W), x0 + 1), max(round((y + h) * H), y0 + 1)))


def _sized(s, scene):
    """The picture of an image layer at its size."""
    img = _open_image(s["src"], scene); sc = s.get("scale", 1.0)
    if "width" in s: sc = s["width"] / img.width
    return cropped(img if sc == 1 else img.resize((round(img.width * sc), round(img.height * sc)), Image.LANCZOS), s)


def _sized_key(p, s): return "sized", cache.stamp(p), s.get("width"), s.get("scale"), str(s.get("crop"))


def _placeholder(label):
    w, h = 600, 400
    img = Image.new("RGBA", (w, h), (120, 120, 120, 140)); d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w - 1, h - 1), outline=(255, 80, 80, 255), width=8)
    d.line((0, 0, w, h), fill=(255, 80, 80, 255), width=6); d.line((0, h, w, 0), fill=(255, 80, 80, 255), width=6)
    d.text((20, 20), label, fill=(255, 255, 255, 255))
    return img


def _empty_place(size, name):
    """What stands in an empty place of a template until a picture, a video or a slide is put there."""
    w, h = (max(8, round(float(v))) for v in size); line = max(2, round(min(w, h) * 0.008)); dash = max(10, round(min(w, h) * 0.05))
    img = Image.new("RGBA", (w, h), (128, 134, 148, 150)); d = ImageDraw.Draw(img); ink = (255, 255, 255, 230); e = line * 2
    for a in range(e, w - e, dash * 2):
        for y in (e, h - e - line): d.rectangle((a, y, min(a + dash, w - e), y + line), fill=ink)
    for a in range(e, h - e, dash * 2):
        for x in (e, w - e - line): d.rectangle((x, a, x + line, min(a + dash, h - e)), fill=ink)
    arm = min(w, h) * 0.07; cx, cy = w / 2, h / 2 - arm * 0.6; t = max(line, arm * 0.12)
    d.rectangle((cx - arm, cy - t, cx + arm, cy + t), fill=ink); d.rectangle((cx - t, cy - arm, cx + t, cy + arm), fill=ink)
    if name:
        font = load_font("Inter-Bold", max(10, round(min(h * 0.09, w * 0.09))))
        while font.getlength(name) > w * 0.84 and len(name) > 2: name = name[:-2] + "…"
        d.text((w / 2, cy + arm * 1.5), name, font=font, fill=ink, anchor="ma")
    return img


def apply_style(anim, styles):
    """An animation may name a project style: {style: stripe_up, delay: 0.3} = the style's settings + overrides."""
    if not isinstance(anim, dict) or "style" not in anim: return anim
    base = dict(styles.get(anim["style"]) or {})
    over = {k: v for k, v in anim.items() if k != "style"}
    if "params" in over and isinstance(base.get("params"), dict):
        over["params"] = {**base["params"], **over["params"]}
    base.update(over)
    return base


def _pivot(mode, size):
    w, h = size
    return {"center": (w / 2, h / 2), "bottom": (w / 2, h), "left": (0, h / 2), "top": (w / 2, 0),
            "right": (w, h / 2)}[mode]

class Unit:
    """One animated piece of a layer: a glyph, a word, a whole image or one slice of it.
    `anims` overrides the layer's in/out for this unit (used by image slices).
    `cues` gives the unit its own times in layer time: {"in": 12.3, "out": 15.0} (a sung word); without them the
      layer's delay + order * stagger and out.at are used.
    `word` = (role, kinds and names of its section, whether it bobs by itself), `marks` = {"in", "out", "line", "line_out": when} for a sung
      word: what effects answer to, layer time. `carried`: a group moves it, effects do not move it once more; `quiet`: takes no effects.
    `reactions` are impulses [(t, name, params), ...] in layer time, added on top (e.g. shaken when a neighbour lands).
    `group` is a parent (a Group) whose transform moves the unit with its siblings (a lyric line).
    `uid` is a stable id (e.g. "L12.W3") for seeds and overrides.
    `offset` is where the unit rests, from the layer's center (a piece of a torn picture)."""
    def __init__(self, sprite, order, anims=None, cues=None, reactions=None, group=None, uid=None, offset=(0.0, 0.0)):
        self.offset = offset; self.role, self.section, self.bob, self.marks, self.carried, self.quiet = None, (), False, None, False, False
        self.sprite, self.order, self.anims = sprite, order, anims or {}
        self.cues, self.reactions, self.group, self.uid = cues or {}, reactions or [], group, uid


class Group:
    """A parent transform shared by several units: pivot is a point on the canvas.
    rest: the static part (e.g. {"rot": -7} for a tilted line), drawn also in the editor's rest view.
    fn(t, ctx) -> transform dict: the animated part, in scene time (e.g. the whole line is knocked off).
    parent: another Group (nesting)."""
    def __init__(self, pivot, rest=None, fn=None, parent=None):
        self.pivot, self.rest, self.fn, self.parent = pivot, rest or {}, fn, parent

    def state(self, t, ctx=None, rest=False):
        st = dict(self.rest)
        if self.fn and not rest: st = combine(st, self.fn(t, ctx) or {})
        return st

    def matrix(self, t, ctx=None, rest=False):
        """(matrix, opacity) of this group, its parents included."""
        st = self.state(t, ctx, rest)
        m, a = transform(st, self.pivot, self.pivot), st.get("opacity", 1.0)
        if self.parent:
            pm, pa = self.parent.matrix(t, ctx, rest); m, a = mul(pm, m), a * pa
        return m, a

class Layer:
    def __init__(self, spec, scene):
        self.spec = spec; self.start = spec.get("start", 0.0)
        self.is_slide = spec["type"] == "slide"; long = spec.get("duration", 3.0 if self.is_slide else None)
        self.end = self.start + float(long) if isinstance(long, (int, float)) else None   # None = it stays until the scene is over
        self._until = scene.get("duration", 1e9)                        # when that is
        self.tail, self.next = 0.0, []   # a slide plays on under the transitions of the next ones (Scene._hand_over)
        self.stands = None               # it lies over the end of the active zone of its slide: from this moment on it stands still (slides.aside)
        self.drawing = None              # the source of an svg layer: effects can move its parts
        self.stopped = False             # under those transitions it stands still at its last moment
        self.after_whom = []             # the layers it takes over from with its transition
        self.covered = None              # from then on they hide it; it is only followed to know where its figures are
        self.beside = []                 # other layers that end there too: figures that grow over the screen cover them first (motion/filler.py)
        self.rise, self.heirs = 0.0, []  # its sound takes over for so long, from the slides that have it as an heir (motion/sound.py)
        st = scene.get("styles") or {}
        self.anim_in = apply_style(spec.get("in"), st)
        self.anim_out = apply_style(spec.get("out"), st)
        default_pivot = presets.DEFAULTS.get(self.anim_in["preset"], {}).get("pivot", "center") if self.anim_in else "center"
        self.pivot = spec.get("pivot", default_pivot)
        self._center = (scene["width"] / 2, scene["height"] / 2)
        self.visits = None
        self.carry = None   # fn(t) -> (matrix, opacity, height): the move a collage gives the whole layer (motion/collage.py)
        self.stage = None   # fn(t) -> (matrix, brightness) or None: its place in a carousel (motion/arrange.py)
        self.clock = scene.get("_clock")
        self.beat_poses = poses.Timing(spec, self.clock, self.start) if poses.held(spec) and not slides.is_empty_place(spec) else None
        self.fx, self.glows, self.part_fx, self.events, self._touch = [], [], [], [], {}   # its effects, see take_effects; moments that come from what holds it
        self.lasting, self.cast = [], None   # what lasts (events.Span) and {role: fn(t) -> 0..1}, from what holds it, too
        held = figures.windows(spec.get("figures")) if spec["type"] == "image" else self.beat_poses or spec.get("poses") if spec["type"] == "video" else None
        self.pose_time = None if not held else self.beat_poses or poses.Timing(spec, None, self.start)
        self._pics, self._shown = {}, None
        self.whole = None   # sprite of the uncut picture, drawn instead of its pieces while they rest (see _pieces)
        self.placed = None  # the matrix it was drawn with the last time, see _draw
        self.frame = None   # [x, y, w, h] of the picture at rest, without the room for its edge
        self.fine = None    # how many pixels of its own a picture or a clip has for every px here (motion/window.py)
        empty = spec["type"] != "slide" and slides.is_empty_place(spec)   # a place of a template that waits for a file
        loose = not empty and filler.lives(spec)      # the figures of its edge are drawn over it one by one, they move
        self.units = getattr(self, "build_" + ("place" if empty else spec["type"]))({k: v for k, v in spec.items() if k != "edge" and not (k == "outline" and spec["type"] == "slide" and spec["edge"]["kind"] == "bands")} if loose else spec, scene)
        self.figures = filler.Around(spec, self.units[0].sprite, getattr(self, "mask", None), filler.kept_clear(spec, scene)) if loose and spec["edge"]["kind"] == "scatter" and len(self.units) == 1 else None
        self.bands = bands.Around(spec, self.units[0].sprite, getattr(self, "mask", None), self.clock, self.start, self.end) if loose and spec["edge"]["kind"] == "bands" and len(self.units) == 1 else None
        for n in filler.missing((spec["edge"].get("params") or {}).get("fill")) if edges.known(spec.get("edge")) and spec["edge"]["kind"] == "scatter" else (): self._warn(scene, f"No figure “{n}” in the library, a circle stands in for it")
        n = len(self.units); order = list(range(n))
        mode = (self.anim_in or {}).get("order", "forward")
        if mode == "reverse": order = order[::-1]
        elif mode == "center": order = sorted(order, key=lambda i: abs(i - (n - 1) / 2))
        elif mode == "random": rng(spec.get("seed", 1), "order").shuffle(order)
        for rank, i in enumerate(order): self.units[i].order = rank
        for a in [self.anim_in, self.anim_out, *(a for u in self.units for a in u.anims.values())]: self._know_shapes(a, scene)
        # what is cut out or has an edge throws a shadow unless told otherwise; any other layer, slides too, can ask for one
        o = spec.get("ground_shadow", {} if spec["type"] != "slide" and any(spec.get(k) for k in ("outline", "edge", "pieces")) and not self.bands else None)
        if spec.get("edge") and not edges.known(spec["edge"]) and spec["edge"].get("kind") != "none": self._warn(scene, f"{spec.get('name', spec['type'].capitalize())}: unknown edge: {spec['edge']}")
        self.shadow = (o if isinstance(o, dict) else {}) if o not in (None, False) else None
        if self.whole:
            self._whole_from = max([sum(self._in_time(u)) for u in self.units if self._anim(u, "in")[0]] or [-1e9])
            self._whole_to = min([self._out_time(u)[0] for u in self.units if self._anim(u, "out")[0]] or [1e9])

    @staticmethod
    def _know_shapes(a, scene):
        if isinstance(a, dict) and a.get("preset") == "shapes":
            for n in shapes.missing(a.get("params") or {}): Layer._warn(scene, f"No figure “{n}” in the library, a circle stands in for it")

        if isinstance(a, dict) and a.get("preset") == "overgrow":
            for n in filler.missing((a.get("params") or {}).get("fill")): Layer._warn(scene, f"No figure “{n}” in the library, a circle stands in for it")

    # ---------- the poses of a picture or a video ----------
    @property
    def source(self): return getattr(self.units[0].sprite, "source", None) if self.units else None

    @property
    def pose_end(self): return getattr(self.source, "end", "loop")

    def pose_list(self):
        """The chosen poses: windows of a picture or moments of a clip; empty when there are none."""
        if self.pose_time is None or self.source is None: return []
        return self.source.windows if self.spec["type"] == "image" else self.pose_time.frames

    def pose_number(self, i):
        """The number in the list of the pose that is the i-th one played, or None."""
        n = len(self.pose_list()); return self.pose_time.number(i, n, self.source.end) if n else None

    def part(self, pose=None):
        """The part of the file the layer's picture shows (in this pose of a picture): x, y, width, height as fractions of it."""
        if self.spec["type"] == "image" and pose is not None and hasattr(self.source, "part"): return self.source.part(pose)
        from .video import part
        return (part(self.spec.get("crop")) if self.spec["type"] in ("image", "video") else None) or (0.0, 0.0, 1.0, 1.0)

    def pose_picture(self, i, on=0.0):
        """A sprite with pose i of the row (it began at `on`), or None when the poses are over."""
        src, mine = self.source, self.pose_list()
        if src is None: return None
        if not mine: img = src.frame(max(on - self.start, 0.0))
        else:
            k = self.pose_time.number(i, len(mine), src.end)
            if k is None: return None
            img = src.still(k if self.spec["type"] == "image" else mine[k])
        if id(img) not in self._pics or self._pics[id(img)].img is not img:
            while len(self._pics) > 15: self._pics.pop(next(iter(self._pics)))
            u = self.units[0].sprite; self._pics[id(img)] = Sprite(img, u.pivot, u.pos)
        return self._pics[id(img)]

    def _pose_box(self, i):
        """Where the figure of pose i is, from the middle of the picture that `pose_picture` gives."""
        img = self.pose_picture(i).img
        if self.spec["type"] == "image": return -img.width / 2, -img.height / 2, img.width / 2, img.height / 2
        x0, y0, x1, y1 = img.getchannel("A").point(lambda v: 255 if v > 100 else 0).getbbox() or (0, 0, *img.size)
        return x0 - img.width / 2, y0 - img.height / 2, x1 - img.width / 2, y1 - img.height / 2

    def pose_middle(self, i): x0, y0, x1, y1 = self._pose_box(i); return (x0 + x1) / 2, (y0 + y1) / 2

    def pose_size(self, down=False):
        """The largest width (or height) of the figure among the poses."""
        return max(b[3] - b[1] if down else b[2] - b[0] for b in map(self._pose_box, range(len(self.pose_list()))))

    def pose_place(self, i):
        """(middle of the figure, shift of its picture) when pose i stands where it was in the whole picture or clip."""
        if self.spec["type"] == "video": return self.pose_middle(i), (0.0, 0.0)
        f, src = self.pose_list()[i], self.source
        at = ((f[0] + f[2] / 2 - 0.5) * src.width, (f[1] + f[3] / 2 - 0.5) * src.height)
        return at, at

    # ---------- its effects and the moments they answer to (motion/lights.py) ----------
    def take_effects(self, inherited, scene):
        """The stack of the layer: what the slide gives everything inside it, then its own; an own one of the same name wins."""
        own = [effects.later(e, self.start) for e in self.spec.get("effects") or [] if isinstance(e, dict)]; mine = {e.get("effect") for e in own if not e.get("part")}
        self.fx = [e for e in [*(e for e in inherited if e.get("part") or e.get("effect") not in mine), *own] if not e.get("off")]
        self.fx = [effects.faded(e, self.start, self._until if self.end is None else self.end) for e in self.fx]
        self.part_fx = [e for e in self.fx if e.get("part")]; self.fx = [e for e in self.fx if not e.get("part")]; self._move_parts(scene)
        self.implied = None       # words bob on the beat by themselves, until a Bounce of the layer says otherwise
        if self.spec["type"] == "lyrics" and "bounce" not in mine and any(u.bob for u in self.units):
            some = {u.section[0] for u in self.units if u.bob}; every = {u.section[0] for u in self.units if u.section}
            self.implied = {**lyrics.BOB, **({"sections": sorted(some)} if some != every else {})}
        self.glows = lights.ready(self.fx, self.clock, self.spec.get("seed", 1), lambda m: self._warn(scene, m), lyrics.BOB if self.implied else None)
        if self.whole is not None and any((effects.get(e.get("effect", "")) or {}).get("moves") for e in self.fx): self.whole = None      # the pieces move, each for itself
        if self.glows and self.is_slide: self.units[0].sprite.play_on(self.after)   # it melts after its end

    def _move_parts(self, scene):
        """The effects that move parts of a drawing (`part`): they answer to the same moments as those of the layer."""
        src = self.drawing
        if src is None: return
        for i, e in enumerate(self.part_fx):
            if not (effects.get(e.get("effect", "")) or {}).get("moves"): self._warn(scene, f"Effect {e.get('effect')}: it moves nothing, so it has no `part`"); continue
            got = lights.ready([e], self.clock, f"{self.spec.get('seed', 1)}:part{i}", lambda m: self._warn(scene, m))
            if got and not src.push(e["part"], lambda n, lt, g=got[0]: self._part(g, n, lt + self.start)): self._warn(scene, f"Nothing in the drawing is `{e['part']}`")

    def _part(self, glow, n, t):
        """What an effect does to the n-th element it moves, or None."""
        u = self.units[0]; came, gone = self.coming(u), self.going(u); spans, edges = self.ways(u)
        s = lights.Stay(n, moments=[m for m in (came, gone, *self.events, *edges) if m]); s.spans, s.cast, s.begin, s.order = self.lasting + spans, self.cast, self.start, n
        return glow.at(s, t)

    @property
    def before(self): return max([g.lead for g in self.glows] or [0.0]) if self._asks("in") else 0.0   # its light is there so long before it

    @property
    def after(self): return max([g.tail for g in self.glows] or [0.0]) if self._asks("out") or self.anim_out and self._asks_ways() else 0.0

    def _whens(self): return {e.get("when") or (effects.get(e.get("effect", "")) or {}).get("when") for e in [*self.fx, *self.part_fx]}
    def _asks(self, kind): return any(kind in events.kinds(w) for w in self._whens())
    def _asks_ways(self): return any(events.of_lasting(w) for w in self._whens())

    def during(self, name, a, b, force=None, gone=False):
        """For what holds the layer: `name` (motion/events.py) lasts from a to b, scene time. gone: at the end it is out of sight."""
        self.lasting.append(events.Span(name, a, b, force))
        self.events += [lights.Moment(t, {k}) for k, t in zip(events.ALL[name].edges, (a, b)[:1 if gone else 2]) if k]

    def ways(self, u):
        """What lasts in the unit's own way in and out: ([Span], [Moment] where it begins and ends)."""
        spans, edges = [], []
        for key in ("in", "out") if u.marks is None else ():
            a, own = self._anim(u, key)
            if not a or a["preset"] not in presets.ENTER or a["preset"] == "appear": continue
            t0, dur = (self._out_time if key == "out" else self._in_time)(u); d = presets.DEFAULTS[a["preset"]]; k = (id(u), key)
            if k not in self._touch:
                ease = easing.get(a.get("easing", d["easing"] if key == "in" else d.get("out_easing", "inCubic")))
                self._touch[k] = lights.travel(presets.ENTER[a["preset"]], ease, a.get("params", {}), presets.Ctx(t0, t0 - self.start, u, self.clock, self.spec.get("seed", 1)), key == "out")
            for name, p, q, force in self._touch[k]:
                s = events.Span(name, t0 + p * dur, t0 + q * dur, force); spans.append(s); first, last = events.ALL[name].edges
                edges += [lights.Moment(s.start, {first})] if first else []
                edges += [lights.Moment(s.end, {last})] if last and key == "in" else []     # where it ends on the way out, it is gone
        return spans, edges

    @property
    def is_brought(self): return any(m.kinds != {"active"} for m in self.events)      # what holds it says when it comes and goes

    def coming(self, u):
        """The Moment when a unit is there, or None when nothing says when."""
        a, own = self._anim(u, "in")
        if a and a["preset"] in presets.ENTER:
            t0, dur = self._in_time(u)
            if a["preset"] == "appear": return lights.Moment(t0, {"in"}, cut=True)
            if id(u) not in self._touch:
                d = presets.DEFAULTS[a["preset"]]
                self._touch[id(u)] = d.get("touch") or lights.touches(presets.ENTER[a["preset"]], easing.get(a.get("easing", d["easing"])), a.get("params", {}),
                                                    presets.Ctx(t0, t0 - self.start, u, self.clock, self.spec.get("seed", 1)))
            return lights.Moment(t0 + dur * self._touch[id(u)], {"in"}, begin=t0)
        return lights.Moment(self.start, {"in"}, cut=True) if self._asks("in") and not self.is_brought and not u.cues else None

    def going(self, u):
        o, own = self._anim(u, "out")
        if o and o["preset"] in presets.ENTER: return lights.Moment(self._out_time(u)[0], {"out"}, True, cut=o["preset"] == "appear")
        if self.end is None or self.is_brought or self.lasts or not self._asks("out"): return None
        return lights.Moment(self.end, {"out"}, True, cut=True)

    @property
    def lasts(self): return self.tail > 0 and bool(self.next) or self.end is None or self.end >= self._until - 1e-6   # a transition takes it over, or nothing comes after it

    def stays(self, u, t, back=0.0):
        """The figures of a unit whose picture or light is seen at t, or was `back` seconds before."""
        if u.marks is not None:
            ms = self.word_moments(u); at = lambda k: min([m.time for m in ms if k in m.kinds], default=None)
            s = lights.Stay(u.order, moments=ms); s.word, s.there, s.order = u, (at("in"), at("out")), u.order; s.begin = self.start if s.there[0] is None else s.there[0]; return [s]
        came, gone = self.coming(u), self.going(u)
        if self.pose_time is not None: out = lights.poses(self, t, self.glows, came, gone, back)
        else:
            out = [lights.Stay(u.order, on=came.time if came and came.cut else None, off=gone.time if gone and gone.cut else None, moments=[m for m in (came, gone) if m])]
        spans, edges = self.ways(u) if self._asks_ways() else ([], [])
        for s in out:
            s.spans, s.cast, s.begin, s.order = self.lasting + spans, self.cast, self.start, u.order
            s.moments += [m for m in self.events + edges if (s.on is None or m.time >= s.on - 0.02) and (s.off is None or m.time < s.off)]
        return out

    def word_moments(self, u):
        """What happens to a sung word."""
        m = {k: self.start + v for k, v in u.marks.items() if v is not None and k != "line"}; came = None if "in" in m else self.coming(u)
        out = [came or lights.Moment(m["in"], {"in"})] if came or "in" in m else []
        if out and u.marks.get("line"): out[0].kinds.add("line")
        return out + [lights.Moment(m[k], {k}, True) for k in ("out", "line_out") if k in m]

    def words(self):
        """For the app: the roles its words have, the most frequent first, and the effect they have by themselves."""
        n = collections.Counter(u.role for u in self.units if u.marks is not None)
        return {"roles": [r for r, _ in n.most_common()], "implied": self.implied}

    def pushed(self, u, st, t):
        """The transform of a word that carries others along (its wings), with the push of its effects."""
        for s in self.stays(u, t) if self.glows else ():
            for m in lights.seen(s, self.glows, t)[2]: st = bounce.moved(st, m, u.sprite, pivot=True, spot=lambda n, box: points.inside(self, u.sprite, n, box=box))
        return st

    def has(self, turns=None):
        """The kinds of moments this layer has at all: in, out, pose, land (when a Bounce lets it jump), beat, section.
        turns: its moments in a relay, where its own way in, out and poses are not used."""
        if turns is not None: kinds = set().union(*(m.kinds for m in turns))
        elif self.spec["type"] == "lyrics": kinds = set().union(*(m.kinds for u in self.units if u.marks is not None for m in self.word_moments(u)))
        else:
            kinds = set().union(*(m.kinds for m in self.events)); moves = lambda n: any((self._anim(u, n)[0] or {}).get("preset") in presets.ENTER for u in self.units)
            if moves("in") or not self.is_brought and any(not u.cues for u in self.units): kinds.add("in")    # without a way in it appears at its start
            if moves("out") or self.end is not None and not self.is_brought and not self.lasts: kinds.add("out")
            if self.pose_time is not None and len(self.pose_list()) != 1: kinds.add("pose")
            for spans, edges in map(self.ways, self.units): kinds |= {s.name for s in spans}.union(*(m.kinds for m in edges))
            kinds |= {s.name for s in self.lasting}
            if self.spec["type"] == "image": kinds.add("depth")      # there is a picture to take it from
        if any(lights.jumps(g) for g in self.glows): kinds.add("land")
        if self.clock and self.clock.beats: kinds.add("beat")
        if self.clock and self.clock.sections: kinds.add("section")
        return kinds

    def happened(self, when, a, b, turns=()):
        """The times in (a, b] of the moments of one kind, for effects that work on the whole layer."""
        kinds = events.kinds(when); ms = [*self.events, *turns]
        if when == "land":
            stays = [lights.Stay(0, moments=turns)] if turns else [s for u in self.units if not u.quiet for s in self.stays(u, b, b - a)] if self.glows else []
            return sorted({round(x, 6) for s in stays for x in lights.landed(self.glows, s, a, b)})
        for u in self.units if not turns else ():
            if u.marks is not None: ms += self.word_moments(u); continue
            if events.of_lasting(when): ms += self.ways(u)[1]
            ms += [m for m in (self.coming(u) if "in" in kinds else None, self.going(u) if "out" in kinds else None) if m]
        if self.pose_time is not None and "pose" in kinds and not turns:
            i, on = self.pose_time.at(b)
            while i > 0 and on > a: ms.append(lights.Moment(on, {"pose"})); i, on = self.pose_time.at(on - 1e-3)
        return [m.time for m in ms if m.kinds & kinds and a < m.time <= b]

    def told(self, turns=()):
        """What effects that work on the whole layer ask it (effects.envelope)."""
        def ask(when, a, b): return self.happened(when, a, b, turns)
        def during(when, t):
            spans = self.lasting + ([] if turns else [s for u in self.units for s in self.ways(u)[0]])
            return max((now for s in spans if s.name == when and (now := s.at(t))), default=None)
        ask.during, ask.cast = during, self.cast; return ask

    # ---------- a figure that comes with the lines it divides (motion/around.py) ----------
    def come_with(self, visits):
        """From now on the layer is on screen only in these times [(from, to)]; its in and out run in each of them."""
        self.visits = sorted(visits)
        self.anim_in = self.anim_in or {"preset": "spring_pop", "duration": 0.6}
        self.anim_out = {k: v for k, v in (self.anim_out or {"preset": "zoom_out", "duration": 0.3}).items() if k != "at"}

    def visit(self, t):
        """Sets the units' times to the visit at t; False = the figure is away."""
        v = next(((a, b) for a, b in self.visits if a <= t < b + 1.5), None)
        if v is None: return False
        nxt = next((a for a, _ in self.visits if a > v[0]), 1e9)
        if t >= nxt: v = next((a, b) for a, b in self.visits if a == nxt)
        a, b = v[0] - self.start, v[1] - self.start; last = 0.0
        for u in self.units:
            o, own = self._anim(u, "out")
            i, mine = self._anim(u, "in")
            u.cues = {"in": a + (0 if mine or not i else u.order * i.get("stagger", 0.05)),
                      "out": b + (0 if own or not o else u.order * o.get("stagger", 0))}
            if o: last = max(last, sum(self._out_time(u)))
        if self.whole:
            self._whole_from = max([sum(self._in_time(u)) for u in self.units if self._anim(u, "in")[0]] or [-1e9])
            self._whole_to = min([self._out_time(u)[0] for u in self.units if self._anim(u, "out")[0]] or [1e9])
        return t < max(last, v[1])

    # ---------- building units ----------
    def build_bubble(self, s, scene): return [Unit(bubble.BubbleSprite(self, s, scene), 0)]

    def build_text(self, s, scene):
        style = {k: s[k] for k in ("font", "size", "color", "gradient", "gradient_bands", "stroke", "shadow") if k in s}
        style.setdefault("font", "Inter-ExtraBold"); style.setdefault("size", 160)
        font = load_font(style["font"], style["size"]); split = s.get("split", "chars")
        lines = script.words(s, scene, lambda m: self._warn(scene, m)).split("\n"); lh = style["size"] * s.get("line_height", 1.15)
        cx, cy = s.get("position", [scene["width"] / 2, scene["height"] / 2])
        asc, desc = font.getmetrics(); top = cy - (lh * (len(lines) - 1) + asc + desc) / 2
        track = s.get("tracking", 0); align = s.get("align", "center"); units = []
        for li, line in enumerate(lines):
            if split == "chars": pieces = [(i, ch) for i, ch in enumerate(line)]
            elif split == "words":
                pieces, i = [], 0
                for wd in line.split(" "):
                    pieces.append((i, wd)); i += len(wd) + 1
            else: pieces = [(0, line)]
            width = font.getlength(line) + track * max(0, len(line) - 1)
            x0 = {"center": cx - width / 2, "left": cx, "right": cx - width}[align]
            y = top + li * lh
            for i, piece in pieces:
                if not piece.strip(): continue
                img, pv, pad, _, two = text_sprite(piece, style, self.pivot)
                x = x0 + font.getlength(line[:i]) + track * i
                sp = Sprite(img, pv, (x - pad + pv[0], y - pad + pv[1])); sp.pad = overhang(font, piece); units.append(Unit(sp, 0))
                if two and len(pieces) > 1: sp.two = [Sprite(p, sp.pivot, sp.pos) for p in two]
        return units

    def build_place(self, s, scene):
        o = s["place"]; img = Image.new("RGBA", (8, 8)) if o.get("with") else _empty_place(o.get("size") or [scene["width"] * 0.4, scene["height"] * 0.4], str(o.get("name") or ""))
        self._set_frame(s, scene, img.size)
        return [Unit(Sprite(img, self._pv(img.size), self._pos(s, scene, img.size)), 0)]

    def build_image(self, s, scene):
        if figures.windows(s.get("figures")) and os.path.exists(p := resolve(s["src"], scene)):
            try: return self._figures(p, s, scene)
            except (OSError, ValueError, RuntimeError) as e: self._warn(scene, f"Poses of {os.path.basename(p)}: {e}")
        p = resolve(s["src"], scene); img = paper.memo(_sized_key(p, s), lambda: _sized(s, scene)) if os.path.exists(p) else _sized(s, scene)
        self._set_frame(s, scene, img.size)
        pad, whole = 0, img
        if isinstance(s.get("outline"), dict) or edges.known(s.get("edge")): img, pad = self._cut(img, s, scene)
        if isinstance(s.get("pieces"), dict): return self._pieces(img, s, scene)
        u = Unit(Sprite(img, self._pv(img.size), self._pos(s, scene, img.size)), 0)
        if os.path.exists(p):
            with Image.open(p) as im: self.fine = im.width / (s["width"] if "width" in s else im.width * s.get("scale", 1.0))
            if whole is not img: self.fine = min(self.fine, 1.0)      # a cut-out picture is made at its size
            elif self.fine > 1.05:
                def finer(q, most=self.fine):
                    q = min(q, most); return paper.memo(("finer", cache.stamp(p), s.get("width"), s.get("scale"), str(s.get("crop")), q), lambda: cropped((im := _open_image(s["src"], scene)).resize((round(im.width * q / most), round(im.height * q / most)), Image.LANCZOS), s))
                u.sprite.finer = finer
        self._attach_depth(u, s, scene, img, pad, whole.size)
        return [u]

    def _figures(self, path, s, scene):
        """The poses of a sheet, one at a time (motion/figures.py)."""
        src = figures.FigureSource(path, s)
        if self.beat_poses: self.beat_poses.frames = list(range(len(src.windows)))
        sprite = LiveSprite(src, self._pv(src.size), self._pos(s, scene, src.size))
        self._set_frame(s, scene, (src.w, src.h))
        if "depth" in effects.needs(s.get("effects")): self._warn(scene, "The depth effect does not work on poses from a picture")
        return [Unit(sprite, 0)]

    def _set_frame(self, s, scene, size):
        cx, cy = s.get("position", [scene["width"] / 2, scene["height"] / 2])
        self.frame = [cx - size[0] / 2, cy - size[1] / 2, size[0], size[1]]

    def _cut(self, img, s, scene):
        """The picture in the shape of its `outline`, with its `edge` (motion/edges): (piece, pad)."""
        o = {"mask": "auto", **s["outline"]} if isinstance(s.get("outline"), dict) else {"mask": "full"}; p = resolve(s["src"], scene)
        def mask():
            if o["mask"] == "form": return form.cut_out(o, img.size)
            if o["mask"] == "points" and len(o.get("points") or []) >= 3: return paper.polygon(img.size, o["points"])
            if o["mask"] == "auto" and os.path.exists(p):
                from . import masks
                try: m = masks.subject_mask(p)
                except Exception as e: self._warn(scene, f"Cutout of {os.path.basename(p)}: {e}"); m = None
                else:
                    if m is None: self._warn(scene, f"Cutout: no clear figure found in {os.path.basename(p)}, draw the outline by hand")
                if m is not None: return cropped(m, s).resize(img.size, Image.BILINEAR)
            return None
        key = ("cut", cache.stamp(p) if os.path.exists(p) else p, img.size, str(s.get("crop")), json.dumps([o, s.get("edge")], sort_keys=True))
        # warnings must come back on every rebuild, so only a real cut is remembered
        n = len(scene.setdefault("_warnings", [])); r = paper.memo(key, lambda: edges.cut(img, mask(), s.get("edge")))
        if len(scene["_warnings"]) > n: paper.forget(key)
        return r

    @staticmethod
    def _warn(scene, msg):
        w = scene.setdefault("_warnings", [])
        if msg not in w: w.append(msg)

    def _pieces(self, img, s, scene):
        """The picture torn into pieces, each a unit of its own (motion/paper.py)."""
        o = {**paper.PIECES, **s["pieces"]}; p = resolve(s["src"], scene)
        if o["border"] > 0:   # a photo print: white paper around the picture
            b = round(o["border"]); big = Image.new("RGBA", (img.width + 2 * b, img.height + 2 * b), rgba(o["paper"]))
            big.alpha_composite(img, (b, b)); own = Image.new("L", big.size); own.paste(graphics.own_part(img) or 255, (b, b, b + img.width, b + img.height)); img = graphics.with_part(big, own)
        key = ("tear", cache.stamp(p) if os.path.exists(p) else p, img.size, json.dumps([o, s.get("outline"), s.get("edge"), s.get("crop")], sort_keys=True))
        parts = paper.memo(key, lambda: paper.tear(img, o))
        cx, cy = s.get("position", [scene["width"] / 2, scene["height"] / 2]); w, h = img.size
        units, loose = [], float(o["loose"])
        for i, (im, (x, y), (px, py)) in enumerate(parts):
            pos = (cx - w / 2 + px, cy - h / 2 + py); off = (px - w / 2, py - h / 2); g = None
            if loose > 0:
                r = rng(o["seed"], i, "loose")
                g = Group(pos, {"x": (off[0] * 0.035 + r.uniform(-7, 7)) * loose, "y": (off[1] * 0.035 + r.uniform(-6, 6)) * loose,
                                "rot": r.uniform(-2.6, 2.6) * loose})
            units.append(Unit(Sprite(im, (px - x, py - y), pos), 0, group=g, uid=f"P{i + 1}", offset=off))
        if not o["seams"] and loose <= 0:
            self.whole = Sprite(img, (w / 2, h / 2), (cx, cy))
        if "depth" in effects.needs(s.get("effects")): self._warn(scene, "The depth effect does not work on a picture in pieces")
        return units

    def build_video(self, s, scene):
        from .video import Dance, VideoSource
        named = os.path.basename(s.get("src") or (s.get("page") or {}).get("folder") or "")
        try:
            from . import page
            p, notes = page.file(s, scene)
            for n in notes: self._warn(scene, f"Page {named}: {n}")
            if not os.path.exists(p): raise ValueError("file not found")
            a = page.asset(resolve(s["page"]["folder"], scene)) if s.get("page") else {}; dances = a.get("beats") if not self.pose_time else None
            if "_clip_end" in scene and "end" not in s and not self.pose_time and not dances: s = {**s, "end": scene["_clip_end"]}
            src = VideoSource(p, s, lambda m: self._warn(scene, m))
            if dances: src.goes_round(Dance(s, self.clock, self.start, dances, a["duration"]))
            sprite = LiveSprite(src, self._pv(src.size), self._pos(s, scene, src.size))
        except (OSError, ValueError, RuntimeError) as e:
            self._warn(scene, f"Video {named}: {e}")
            img = _placeholder(f"video: {named}")
            self._set_frame(s, scene, img.size)
            return [Unit(Sprite(img, self._pv(img.size), self._pos(s, scene, img.size)), 0)]
        self._set_frame(s, scene, (src.w, src.h)); self.fine = src.fine
        return [Unit(sprite, 0)]

    def _attach_depth(self, unit, s, scene, img, pad=0, size=None):
        """Effects that need depth get the image's depth map as a twin sprite (same size, pivot and place)."""
        if "depth" not in effects.needs(s.get("effects")): return
        p = resolve(s["src"], scene)
        if not os.path.exists(p): return
        try:
            from . import depth
            d = cropped(Image.open(depth.depth_map(p, scene.get("_base"))).convert("L"), s).resize(size or img.size, Image.BILINEAR)
            if pad: d = paper.spread(d, pad)
        except Exception as e:
            scene.setdefault("_warnings", []).append(f"Depth map for {os.path.basename(p)} failed: {e}")
            return
        twin = Image.merge("RGBA", (d, d, d, img.getchannel("A")))
        unit.depth = Sprite(twin, unit.sprite.pivot, unit.sprite.pos)

    def build_svg(self, s, scene):
        from .svg import SvgSource
        p = resolve(s["src"], scene)
        try:
            if not os.path.exists(p): raise OSError("file not found")
            with open(p, encoding="utf-8") as f: text = f.read()
            drawn = figure.parts(text)      # with named parts it can be dressed (motion/score.py)
            self.drawing = src = (figure.Figure if drawn else SvgSource)(text, width=s.get("width"), scale=s.get("scale", 1.0), animate=s.get("animate"), **({} if drawn else {"colors": s.get("colors")}))
            if drawn:
                self.figure = src; src.rough = not edges.known(s.get("edge"))
                if self.beat_poses: order = [int(k) for k in self.beat_poses.frames] or list(range(len(src.poses))); src.pose = lambda lt: order[self.beat_poses.at(lt + self.start)[0] % len(order)]
        except (OSError, ValueError, SyntaxError) as e:   # ET.ParseError is a SyntaxError
            scene.setdefault("_warnings", []).append(f"SVG {s['src']}: {e}")
            img = _placeholder(f"svg: {os.path.basename(s['src'])}")
            return [Unit(Sprite(img, self._pv(img.size), self._pos(s, scene, img.size)), 0)]
        if edges.known(s.get("edge")): self._set_frame(s, scene, src.size); src = edges.Edged(src, s["edge"])
        return [Unit(LiveSprite(src, self._pv(src.size), self._pos(s, scene, src.size)), 0)]

    def build_flight(self, s, scene):
        """Gone since 2026-12-29: the rest of an old project is drawn without it."""
        scene.setdefault("_warnings", []).append("there is no layer type `flight` any more"); return []

    def build_lyrics(self, s, scene):
        return lyrics.build(self, s, scene)

    def build_slide(self, s, scene):
        bad = slides.content(s, scene)[1]
        if bad: self._warn(scene, f"{s.get('name', 'Slide')}: {bad}")
        lead = s.get("_lead", 0.0)   # a screen of a carousel that plays before its turn
        sub = slides.inner({**s, "start": s["start"] - lead, "duration": s["duration"] + lead} if lead else s, scene); make = lambda sub: Scene(sub, scene.get("_base"))
        sc = keep.NOW.scene(s, sub, scene, make) if keep.NOW else make(sub)
        self.full = (sc.w, sc.h) == (scene["width"], scene["height"])
        for w in sc.warnings: self._warn(scene, f"{s.get('name', 'Slide')}: {w}")
        if isinstance(s.get("collage"), dict):
            made = collage.Collage(s["collage"], sc, float(s.get("from", 0.0)), s.get("seed", 1),
                                   lambda m: self._warn(scene, f"{s.get('name', 'Slide')}: {m}"))
            at = s.get("position", self._center)
            if made.jumps and not s.get("_row"): self.carry = lambda t: made.sheet(t - self.start, at)
        k, window = arrange.window(s, (sc.w, sc.h)) if s.get("_box") else (float(s.get("scale", 1.0)), None)
        edge = s.get("edge")
        size = (max(1, round(sc.w * k)), max(1, round(sc.h * k)))
        if s.get("strip"):
            at = s.get("position", [scene["width"] / 2, scene["height"] / 2])
            return [Unit(slides.StripSprite(sc, float(s.get("from", 0.0)), k, s["strip"], (scene["width"], scene["height"]), at, self._pv, edge), 0)]
        sprite = slides.SlideSprite(sc, float(s.get("from", 0.0)), k, self._pv(size), self._pos(s, scene, size)); sprite.ahead = lead
        if s.get("_times"): sprite.lives(*s["_times"])
        if window:   # the edge goes around the panel, not around the slide it shows
            f = form.of(s); made = f.made(s["_box"], s["_form"].get("box")) if f else edges.around(edge, s["_box"]); view = slides.ViewSprite(sprite, made, window, edge=edge, form=f, box=f and s["_form"].get("box"))
            if not inset.is_inset(s): return [Unit(view, 0)]
            out = [Unit(view, 0)]; o = s["inset"].get("tail")
            if isinstance(o, dict): out.append(Unit(bubble.BubbleSprite(self, {**o, "kind": "thought", "text": "", "position": s.get("position", self._center), "seed": s.get("seed", 1)}, scene, s["_box"]), 0))
            return out
        cut = isinstance(s.get("outline"), dict) and s["outline"].get("mask") == "form"
        if cut:
            made = edges.make(edge, form.cut_out(s["outline"], (sc.w, sc.h)), depth=None); made.back = None; sprite = slides.ViewSprite(sprite, made if k == 1 else made.sized(size))
        elif edge or s.get("_row"): sprite = slides.ViewSprite(sprite, edges.around(edge, (sc.w, sc.h), k))
        return [Unit(sprite, 0)]

    def build_sound(self, s, scene):
        """Nothing to draw: it is heard (motion/sound.py)."""
        if s.get("src") and not os.path.exists(resolve(s["src"], scene)): self._warn(scene, f"Missing file: {s['src']}")
        return []

    def build_zone(self, s, scene):
        """Nothing to draw: it only says where lyric lines stand (motion/zones.py)."""
        return []

    def build_ribbon(self, s, scene):
        return [Unit(ribbon.Ribbon(s, (scene["width"], scene["height"]), self.clock, self.start, (self._until if self.end is None else self.end) - self.start), 0)]

    def build_shape(self, s, scene):
        kind = s.get("shape", "rect"); mask = form.of_shape(s); w, h = mask.size
        if s.get("clear"): return [Unit(Sprite(Image.new("RGBA", (w, h)), self._pv((w, h)), self._pos(s, scene, (w, h))), 0)]      # not seen, scattered figures stay out of it (motion/filler.py)
        self.mask = mask; stripes = ribbon.Stripes(s["stripes"], (w, h), s.get("color", "#00000000"), self.clock, self.start) if isinstance(s.get("stripes"), dict) and not s.get("empty") else None
        if stripes and stripes.runs:
            made = edges.make(s["edge"], mask, mask.getextrema()[0] == 255) if edges.known(s.get("edge")) else None; size = (w + 2 * made.pad, h + 2 * made.pad) if made else (w, h)
            if made: self._set_frame(s, scene, size)
            return [Unit(ribbon.Filled(stripes, mask, made, self._pv(size), self._pos(s, scene, size)), 0)]
        fill = stripes.frame(0.0, (w, h)) if stripes else gradient((w, h), s["gradient"]) if "gradient" in s else Image.new("RGBA", (w, h), rgba(s.get("color", "#FFFFFF")))
        fill.putalpha(ImageChops.multiply(fill.getchannel("A"), mask) if stripes else mask)
        if kind not in ("rect", "ellipse") and not form.known(kind): self._warn(scene, f"No figure “{kind}” in the library, a rectangle stands in for it")
        if s.get("empty"):      # only its edge is seen
            fill = Image.new("RGBA", (w, h))
            if edges.known(s.get("edge")): fill = edges.make(s["edge"], mask, mask.getextrema()[0] == 255).put(fill)
        elif edges.known(s.get("edge")): self._set_frame(s, scene, fill.size); fill = edges.cut(fill, None, s["edge"])[0]
        return [Unit(Sprite(fill, self._pv(fill.size), self._pos(s, scene, fill.size)), 0)]

    def _pv(self, size): return _pivot(self.pivot, size)

    # ---------- the layer's own move (keyframes on the whole layer) ----------
    def move_matrix(self, t, rest=False):
        """`move:` keyframes move the whole layer around `origin` (default: its `position`, else the canvas center):
        {x: [[0, 0], [220, 130]], y: [...], scale: [[0, 1], [220, 1.12]], rot: [...], opacity: [...]}, layer time.
        A slow camera over a background is a move on an image layer."""
        mv = self.spec.get("move")
        if not mv or rest: return None, 1.0
        lt = t - self.start; st = {}
        for prop, ks in mv.items():
            if prop == "origin": continue
            v = keys.value_at(ks, lt)
            if v is None: continue
            if prop == "scale": st["sx"] = st["sy"] = v
            else: st[prop] = v
        pv = tuple(mv.get("origin") or self.spec.get("position", self._center))
        return transform(st, pv, pv), st.get("opacity", 1.0)

    def _pos(self, s, scene, size):
        cx, cy = s.get("position", [scene["width"] / 2, scene["height"] / 2]); w, h = size; pv = self._pv(size)
        return (cx - w / 2 + pv[0], cy - h / 2 + pv[1])

    # ---------- animation ----------
    def _anim(self, unit, key):
        """The unit's own animation if it has one (a preset-less dict means 'none'), else the layer's."""
        if key in unit.anims:
            a = unit.anims[key]
            return (a, True) if a and a.get("preset") else (None, True)
        return getattr(self, "anim_" + key), False

    def _in_time(self, unit):
        """(start, duration) of the unit's enter, scene time."""
        a, own = self._anim(unit, "in")
        if "in" in unit.cues:   # the unit's own time (a sung word)
            t0 = self.start + unit.cues["in"] + a.get("delay", 0)
        else:   # an animation of its own is timed by its delay alone; shared ones step by stagger
            t0 = self.start + a.get("delay", 0) + (0 if own else unit.order * a.get("stagger", 0.05))
        return t0, max(a.get("duration", presets.DEFAULTS[a["preset"]].get("duration", 0.6)), 1e-6)

    def _out_time(self, unit):
        o, own = self._anim(unit, "out")
        if "out" in unit.cues: t0 = self.start + unit.cues["out"] + o.get("delay", 0)
        elif "at" in o: t0 = self.start + o["at"] + (0 if own else unit.order * o.get("stagger", 0))      # seconds from its start
        else:   # without a set time it leaves just before its end, the last piece of it too
            t0 = (self._until if self.end is None else self.end) - self._out_length(o) - (0 if own else (len(self.units) - 1 - unit.order) * o.get("stagger", 0))
        return t0, self._out_length(o)

    def _out_length(self, o):
        return max(o.get("duration", presets.DEFAULTS[o["preset"]].get("duration", 0.4)), 1e-6)

    def whole_alpha(self, t):
        """How much of the uncut picture covers its resting pieces: 1 = only the picture is drawn."""
        if self.whole is None or t >= self._whole_to or t < self._whole_from: return 0.0
        return min(1.0, (t - self._whole_from) / 0.35)

    def posed(self, t, unit):
        """With `poses: 12` the layer is shot like a cutout film: 12 poses a second, each laid down by hand
        (`jitter`, px). Returns (time of the pose, small shift of this unit). `pose_beats` only shifts here: the way in and
        out would stumble if it waited for the beats, so it stays on the even rhythm of `poses`, and is smooth with poses that
        are chosen for an even rhythm or change less than once a second."""
        n = self.spec.get("poses") or 0
        if self.beat_poses:
            return (self.start + math.floor((t - self.start) * n + 1e-6) / n if n > 0 and not self.beat_poses.even else t), self._by_hand(unit, self.beat_poses.at(t)[0])
        if n <= 0: return t, None
        i = math.floor((t - self.start) * n + 1e-6)
        return self.start + i / n, self._by_hand(unit, i if self.spec.get("figures") else i // 2)

    def _by_hand(self, unit, i):
        """How far off pose i of a unit was laid down (`jitter`, px)."""
        j = float(self.spec.get("jitter") or 0)
        if j <= 0: return None
        r = rng(self.spec.get("seed", 1), unit.uid or unit.order, "pose", i)
        return {"x": r.uniform(-j, j), "y": r.uniform(-j, j), "rot": r.uniform(-j, j) * 0.4}

    def show(self, unit, t, lt):
        """Sets the unit's picture: at layer time lt, or for a video on the beat, its pose at scene time t."""
        src, p = getattr(unit.sprite, "source", None), self.beat_poses
        if p is None or not hasattr(src, "still"): unit.sprite.at(lt); return
        i, t0 = p.at(t)
        if p.frames: unit.sprite.img = src.still(p.moment(i, src.end))
        else: unit.sprite.at(t0 - self.start)

    def state(self, unit, t, now=None):
        """now: the real time when t is that of a held pose; what simply appears does not wait for the next pose."""
        ctx = presets.Ctx(t, t - self.start, unit, self.clock, self.spec.get("seed", 1))
        st = {}; pin = 1.0
        a, own = self._anim(unit, "in")
        if a:
            name = a["preset"]; ease = easing.get(a.get("easing", presets.DEFAULTS[name]["easing"]))
            t0, dur = self._in_time(unit); at = now if name == "appear" and now is not None else t
            pin = min(1.0, max(0.0, (at - t0) / dur)); st["age"] = at - t0 - dur; st["pin"] = pin
            if name != "appear": st = combine(st, presets.ENTER[name](ease(pin), a.get("params", {}), ctx))
            elif not self.glows and at < t0 - 1e-6: st["opacity"] = 0.0      # with drawn effects its stay says so
            if name == "shapes" and 0 < pin < 1: st["cut"] = [(a.get("params") or {}, ease(pin), False)]
        o, own = self._anim(unit, "out")
        if o:
            name = o["preset"]; ease = easing.get(o.get("easing", presets.DEFAULTS[name].get("out_easing", "inCubic")))
            t0, dur = self._out_time(unit)
            q = min(1.0, max(0.0, (t - t0) / dur))
            if name == "appear": st["opacity"] = 0.0 if not self.glows and (t if now is None else now) >= t0 - 1e-6 else st.get("opacity", 1.0)
            elif q > 0: st = combine(st, presets.ENTER[name](1 - ease(q), o.get("params", {}), ctx))
            if name == "shapes" and 0 < q < 1: st["cut"] = [*st.get("cut", ()), (o.get("params") or {}, ease(q), True)]
        for rt, name, params in unit.reactions:
            dt = t - (self.start + rt)
            if dt >= 0: st = combine(st, presets.REACT[name](dt, params or {}, ctx))
        return st

def _slide_of(layer): sp = layer.units[0].sprite; return getattr(sp, "slide", sp)      # behind its frame


class Scene:
    def __init__(self, spec, base=None):
        """base: folder that relative asset paths are resolved against (the scene's project folder)."""
        self.key = keep.name()     # of a slide that the editor keeps
        self.args = (spec, base)   # to rebuild the same scene in another process (parallel export)
        said = []; spec = frames.filled(slides.refuse_old(spec), said.append); spec["_base"] = base; spec["_warnings"] = said
        self.spec = spec; self.w, self.h = spec["width"], spec["height"]
        self.audio = self._audio(spec)
        music.tune(spec); spec["_warnings"] += spec.pop("_heard", [])
        self.clock = spec.get("_clock"); self.place = spec.get("_place") or slides.Place(cues=spec.get("cues"), own=spec)
        self.fps = spec.get("fps", 30)
        layers = effects.unfold_all(spec, lambda m: Layer._warn(spec, m)); spec["colors"] = colors = palette.of(spec)      # roles become colors before anything is built
        spec.update({k: palette.painted({k: spec[k]}, colors)[k] for k in ("panels", "carousel", "relay", "inside_effects", "styles", "preview_bg") if spec.get(k)}); layers = [palette.layer(l, colors) for l in layers]
        layers, warns = slides.settle(layers, spec)
        spec["_warnings"] += warns; until = spec.get("active_until"); spec["layers"] = layers = slides.aside(layers, until)
        self.duration = spec["duration"] = spec["duration"] if "duration" in spec else slides.length(layers)
        layers = relay.strip(arrange.panels(layers, spec, lambda m: Layer._warn(spec, m)), spec)
        self.order = arrange.order(layers) if isinstance(spec.get("panels"), dict) else list(range(len(layers)))
        layers = travel.lively(layers, spec)
        self.carousel, row = arrange.row(layers, spec); self.ghosts = []
        for j, i in enumerate(row):   # its screens come and go with the row, not in ways of their own
            l = layers[i] = {**{k: v for k, v in layers[i].items() if k not in ("in", "out", "transition", "strip")}, "_row": True}
            if self.carousel.begin == "seen": l["_lead"] = max(0.0, l["start"] - self.carousel.seen_from(j))
        self.layers = self._build(layers, spec)
        for l in self.layers if isinstance(until, (int, float)) else (): l.stands = until if l.end is not None and l.end > until + 1e-3 else None
        self._hand_over()
        if self.carousel: self._line_up([self.layers[i] for i in row])
        self.travel = travel.Travel(self) if isinstance(spec.get("travel"), dict) else None
        self.relay = relay.Relay(spec["relay"], self) if isinstance(spec.get("relay"), dict) else None
        if self.relay:
            for l in self.layers:
                if id(l) in self.relay.layers: l.whole = None   # the pieces of a torn picture light up themselves
            if not self.relay.spots: Layer._warn(spec, "Relay: there is nothing in this slide to light up, only a base")
        for l in self.layers:
            for u in l.units:
                if isinstance(u.sprite, bubble.BubbleSprite): u.sprite.meet(self, lambda m: Layer._warn(spec, m))
        self.camera = arrange.camera(self, lambda m: Layer._warn(spec, m))
        for l in self.layers if self.camera and arrange.bubbles_go(self) else ():
            if l.anim_out and "at" in l.anim_out or l.end is not None or not l.units or not isinstance(l.units[0].sprite, bubble.BubbleSprite): continue      # a bubble goes with its visit, or when its panel is not active any more
            at, w = l.spec.get("_leaves"), l.units[0].sprite.way
            if at is None and w: at = self.camera.route.leaves_it(arrange.numbers(self, w), l.start + float((l.anim_in or {}).get("delay") or 0))
            if at is not None and at < self.duration: l.anim_out = {"preset": "pop", "duration": 0.3, **(l.anim_out or {}), "at": at - l.start}
        self._found = None; spec["_scene"] = self
        self.score = score.Score(self, lambda m: Layer._warn(spec, m)) if spec.get("score") or spec.get("outfits") else None
        self._share_effects(spec.get("inside_effects"))
        self.warnings = spec["_warnings"]

    masks = None     # where it lies when it rests, for each place it had (collage._mask); only of a kept one
    kept_by = None   # the Keep of the editor
    turn = None      # the build of the editor that it belongs to (motion/keep.py)

    def keep_built(self):
        """Remembers what the slide around it may change."""
        self.masks = {}; self._built = [(l, l.tail, _slide_of(l).tail if l.is_slide else None, getattr(l.source, "over", None)) for l in self.layers]; self._said = list(self.warnings)

    def as_built(self):
        """Back to how it was before a slide around it took it."""
        self.warnings[:] = self._said
        for l, tail, inner, over in self._built:
            l.tail = tail
            if l.is_slide:
                _slide_of(l).tail = inner; sc = _slide_of(l).scene
                if hasattr(sc, "_built"): sc.as_built()
            if hasattr(l.source, "over"): l.source.over = over

    def _share_effects(self, inside):
        """Gives every layer its effects. `inside_effects` of a slide go to everything in it but the base and lyrics; in
        a relay to everything that takes part."""
        inside = [e for e in inside or [] if isinstance(e, dict)]
        who = self._takers() if inside else set()
        for l in self.layers: l.take_effects(inside if id(l) in who else [], self.spec)
        for g in self.ghosts:      # only what asks for a role or for something that lasts: other effects never were on them
            g.fx = [e for e in g.of.fx if set(e.get("roles") or ()) & set(g.cast) or events.of_lasting(e.get("when") or (effects.get(e.get("effect", "")) or {}).get("when"))]
            g.glows = lights.ready(g.fx, g.clock, g.spec.get("seed", 1), lambda m: None)

    def _takers(self):
        """The layers that `inside_effects` go to. Found once: the layers are drawn for it, and at rest they stay as they are."""
        if self.relay: return self.relay.layers
        if self._found is None:
            row = {id(l) for l in self.layers if l.stage}       # the screens of a carousel fill the frame and are no background
            self._found = row | {id(l) for l in keep.movers(self, lambda: collage.movers(self, row))}
        return self._found

    def has(self, layer): return layer.has(self.relay.moments(layer) if self.relay and id(layer) in self.relay.layers else None)

    def inside_has(self):
        """What the layers that `inside_effects` go to have, all together; None when there are none."""
        who = self._takers(); return set().union(*(self.has(l) for l in self.layers if id(l) in who)) if who else None

    def inside_roles(self):
        """The roles there are among the layers that `inside_effects` go to."""
        who = self._takers(); return list(dict.fromkeys(r for l in self.layers if id(l) in who for r in l.cast or ()))

    @staticmethod
    def _build(layers, spec):
        """The layers. Lyrics come last: a line around a figure must know how wide it is, and tells it when to be there."""
        made = {i: Layer(l, spec) for i, l in enumerate(layers) if l.get("type") != "lyrics"}
        asked = set().union(*(around.names(l) for l in layers if l.get("type") == "lyrics"))
        named = {}
        for i, l in made.items():
            if l.spec.get("name") in asked: named.setdefault(l.spec["name"], l)
        spec["_figures"], spec["_visits"] = {n: around.box(l) for n, l in named.items()}, {}
        if len(made) < len(layers): spec["_rooms"] = zones.rooms(spec, [made[i] for i in sorted(made)])
        made.update((i, Layer(l, spec)) for i, l in enumerate(layers) if l.get("type") == "lyrics")
        for n, v in spec["_visits"].items():
            if n in named and not named[n].is_slide: named[n].come_with(v)
        return [made[i] for i in range(len(layers))]

    def _line_up(self, ls):
        """Gives the screens their places in the carousel; in a ring the last one is also seen before the first, and the
        first after the last, as they look at their end."""
        c, n = self.carousel, len(ls)
        for j, (a, b) in enumerate(zip(ls, ls[1:])): a.heirs, b.rise = [b], max(0.0, c.arrives(j) - b.start)
        for j, l in enumerate(ls):
            l.stage, l.cast = c.stage(j), c.cast(j)
            l.units[0].sprite.play_on(max(0.0, (c.changes[j + 1][1] if j + 1 < n - 1 else self.duration) - l.end))
            if j: l.events.append(lights.Moment(c.arrives(j - 1), {"in"}))
            if j < n - 1: l.events.append(lights.Moment(c.changes[j][0], {"out"}, True, handed=True))
            c.tell(l, j)
        for j, l in ((-1, ls[-1]), (n, ls[0])) if c.ring else ():
            g = copy.copy(l); sp = l.units[0].sprite; g.of, g.stage, g.cast, g.events, g.lasting = l, c.stage(j), c.cast(j), [], []; c.tell(g, j)
            still = slides.ViewSprite(sp.slide, sp.made, sp.window, still=True); g.units = [Unit(still, 0)]
            self.ghosts.append(g)

    def _hand_over(self):
        """A slide with a transition keeps the slides that end at its start on screen, under it, until it has taken over."""
        ls = [l for l in self.layers if l.is_slide]
        for i, b in enumerate(ls):
            tr = b.spec.get("transition"); d = min(max(transitions.length(tr), collage.lead(b.spec)), b.end - b.start)
            if isinstance(tr, dict) and tr.get("preset") and tr["preset"] not in transitions.TRANSITIONS:
                Layer._warn(self.spec, f"Unknown transition: {tr['preset']}")
            Layer._know_shapes(tr, self.spec)
            if d <= 0: continue
            holds = transitions.holds(tr); b.rise = 0.0 if holds else d      # what is trimmed off is not heard either
            for j, a in enumerate(ls):
                if a is b or not (a.start < b.start and b.start - 0.05 <= a.end < b.start + d): continue
                if j > i: Layer._warn(self.spec, f"{b.spec.get('name', 'Slide')}: the slide before it lies above it and hides its transition"); continue
                a.tail = max(a.tail, b.start + d - a.end); a.units[0].sprite.play_on(a.tail); a.stopped = a.stopped or holds
                a.next.append(b); a.heirs.append(b); b.after_whom.append(a)
        # any other layer takes over from the one before it on its track: the nearest below it in the list that ends where it starts
        ls = [] if self.spec.get("relay") else [l for l in self.layers if l.spec["type"] not in ("lyrics", "zone", "sound") and l.spec.get("visit") is None and l.spec.get("aside") != "behind"]
        for i, b in enumerate(ls):
            tr = b.spec.get("transition"); d = min(transitions.length(tr), (self.duration if b.end is None else b.end) - b.start)
            if d <= 0 or b.after_whom: continue
            fits = [(l.spec.get("track") == b.spec.get("track"), j, l) for j, l in enumerate(ls[:i]) if l.end is not None and l.start < b.start and abs(l.end - b.start) <= 0.05]
            if not fits: continue
            a = max(fits, key=lambda f: f[:2])[2]; a.tail = max(a.tail, b.start + d - a.end); a.next.append(b); a.heirs.append(b); b.after_whom.append(a)
            holds = transitions.holds(tr); b.rise = 0.0 if holds else d; a.stopped = a.stopped or holds
            sp = a.units[0].sprite if a.units else None
            if a.is_slide: sp.play_on(a.tail)
            elif hasattr(getattr(sp, "source", None), "over"): sp.source.over = a.end - a.start      # a clip that is over keeps its last frame, it does not begin again
        for b in self.layers:      # the figures or the bands of a frame go over to the transition that lets them grow
            how = transitions.GROWS.get((b.spec.get("transition") or {}).get("preset"))
            if not how or b.spec.get("off") or not (b.is_slide or b.after_whom): continue
            d = transitions.length(b.spec["transition"]) * how.moments(b.spec["transition"].get("params") or {})[0]
            for a in self.layers:      # all that ends here stays until the screen is covered, an empty frame over the clip too
                if a is b or a in b.after_whom or a.spec["type"] in ("lyrics", "zone", "sound") or a.spec.get("off") or a.spec.get("visit") is not None or a.end is None or a.start >= b.start or abs(a.end - b.start) > 0.05: continue
                b.beside.append(a); a.covered = b.start + d; a.tail = max(a.tail, b.start + transitions.length(b.spec["transition"]) - a.end); sp = a.units[0].sprite if a.units else None
                if a.is_slide: sp.play_on(a.tail)
                elif hasattr(getattr(sp, "source", None), "over"): sp.source.over = a.end - a.start
            how.hand_over(b)

    def file(self, src): return resolve(src, self.spec)

    def tone(self, t): return score.tone(self, t)

    @staticmethod
    def _audio(spec):
        """(path, offset) of the scene's own song, or None. `music: {audio: path, offset: s}`: the audio is referenced,
        never copied; offset = scene time where the audio starts. A missing file is a warning, not an error."""
        m = spec.get("music") or {}
        if not m.get("audio"): return None
        p = resolve(m["audio"], spec)
        if not os.path.exists(p):
            spec["_warnings"].append(f"Missing audio: {m['audio']}"); return None
        return p, float(m.get("offset", 0.0))

    def slide_times(self):
        """[(start, duration)] of each slide that lies in this one."""
        return [(l.start, l.end - l.start) for l in self.layers if l.is_slide]

    def on_screen(self, layer, t, rest=False):
        """Everything is drawn only in its own time; what lasts to the end stays when the clip is over."""
        if layer.visits is not None and not rest and not layer.visit(t): return False
        early, late = (0.0, 0.0) if rest else (layer.before, layer.tail if layer.lasts else max(layer.tail, layer.after))
        return layer.start - early - 1e-6 <= t and (layer.end is None or t < layer.end + late - 1e-6 or (t >= self.duration and layer.end >= self.duration))

    @property
    def frames(self): return round(self.duration * self.fps)

    def render(self, t, rest=False, scale=1.0):
        """rest=True draws every layer at rest (no animation) — the editor's composition view.
        scale < 1 renders a smaller frame (draft previews): sprites are drawn straight at that size."""
        if self.camera: self.camera.hold(None if rest else t)
        z, near = self.camera.at(t) if self.camera and not rest else (1.0, None)
        if z > 1.001:
            with graphics.closer(math.ceil(z * 4) / 4): return self._render(t, rest, scale, near)
        return self._render(t, rest, scale)

    def _render(self, t, rest, scale, near=None):
        canvas = Image.new("RGBA", (max(1, round(self.w * scale)), max(1, round(self.h * scale))))
        root = None if scale == 1.0 else scale_matrix(scale)
        if near: root = near if root is None else mul(root, near)
        color = (self.spec.get("panels") or {}).get("color"); ghosts = [] if rest else [g for g in self.ghosts if not g.spec.get("off")]
        made, before = {}, {}      # pictures of layers that take over, and how much there is of the one before them
        def alone(l):
            if id(l) not in made: made[id(l)] = Image.new("RGBA", canvas.size); self._draw(made[id(l)], l, t, rest, scale, root)
            return made[id(l)]
        lit = [l for l in self.layers if not rest and self.relay and id(l) in self.relay.layers and not l.spec.get("off")]; dark = bool(lit)
        for i in self.order if rest else arrange.lifted(self):
            layer = self.layers[i]
            if dark and layer is lit[0]:   # all halos of a relay lie under all its figures
                for l in lit:
                    if self.on_screen(l, t): self._draw(canvas, l, t, rest, scale, root, part="light")
                dark = False
            if color and arrange.is_panel(layer.spec): canvas.alpha_composite(Image.new("RGBA", canvas.size, rgba(color))); color = None
            if layer.spec.get("off"): continue      # turned off, or hidden in the editor (`off: hidden`, the app sends it): its place and its time stay empty
            if layer.stage and not rest:
                for g in ghosts:
                    if g.stage(t): self._draw(canvas, g, g.end - 0.02, rest, scale, root, g.stage(t), now=t)
                ghosts = []; at = layer.stage(t)
                if at: self._draw(canvas, layer, t, rest, scale, root, at)
                continue
            if not self.on_screen(layer, t, rest) or near and layer.spec.get("_box") and self.camera.misses(layer, near): continue
            if not rest and layer.spec.get("_box") and layer.units[0].sprite.gone: continue
            if layer.covered is not None and not rest and t >= layer.covered - 1e-6: alone(layer); continue
            if self.spec.get("panels") is not None and layer.spec.get("aside") == "behind": self._behind(canvas, layer, t, rest, scale, root); continue
            if not rest: arrange.clear(canvas, layer, root)
            fx = None if rest or not layer.is_slide and not layer.after_whom else self._taking_over(layer, t, canvas.size, scale)
            away = [] if rest else [(b, f) for b in layer.next if not b.spec.get("off") and (f := self._taking_over(b, t, canvas.size, scale)) and (f.get("old") or not b.is_slide)]
            if fx is None and not away: self._draw(canvas, layer, t, rest, scale, root, part="figures" if layer in lit else None); continue
            own = alone(layer)
            for b, f in away:
                own = transitions.moved(own, f.get("old") or {})
                if not b.is_slide: own = transitions.left(own, alone(b), f); before[id(b)] = own.getchannel("A")
            transitions.lay(canvas, own, fx or {}, before.get(id(layer)))
        for b in self.layers if not rest else ():
            how = transitions.GROWS.get((b.spec.get("transition") or {}).get("preset"))
            if not how or b.spec.get("off") or not (b.is_slide or b.after_whom): continue
            fx = self._taking_over(b, t, canvas.size, scale)
            if fx: how.overgrow(canvas, b, fx["grown"], (self.w, self.h), scale)
        return canvas

    def _behind(self, canvas, layer, t, rest, scale, root):
        """A layer that passes behind the frames of the panels: it is seen only where the panels show their slides."""
        own, holes = Image.new("RGBA", canvas.size), Image.new("RGBA", canvas.size)
        self._draw(own, layer, t, rest, scale, root)
        for p in self.layers:
            if not arrange.is_panel(p.spec) or p.spec.get("off") or not self.on_screen(p, t, rest): continue
            sp = p.units[0].sprite; sp.bare = True
            try: self._draw(holes, p, t, rest, scale, root, bare=True)
            finally: sp.bare = False
        own.putalpha(ImageChops.multiply(own.getchannel("A"), holes.getchannel("A")))
        canvas.alpha_composite(own)

    @staticmethod
    def _taking_over(layer, t, size, scale):
        """What the layer's transition does at t (transitions.look), or None."""
        tr = layer.spec.get("transition")
        return transitions.look(tr, t - layer.start, size, scale, layer.spec.get("seed", 1), (layer._until if layer.end is None else layer.end) - layer.start) if tr else None

    def _draw(self, canvas, layer, t, rest, scale, root, stage=None, bare=False, part=None, now=None, way=None):
        """One layer with its effects onto the canvas. stage: its place in a carousel (matrix, brightness); bare: only its
        shape, without effects and shadow; part: only the `light` or only the `figures` of a layer in a relay;
        now: the time for its effects when the layer itself stands still at t; way: where a slide with Travel has brought this copy of it."""
        if layer.stopped and not rest: t = min(t, layer.end - 1e-3)
        if layer.stands is not None and not rest: t = min(t, layer.stands - 1e-3)
        if now is None: now = t
        from .graphics import place
        if self.travel and way is None and not rest and (many := self.travel.seen(layer, t)) is not None:
            for m, cut in many: self._pass(canvas, layer, t, scale, root, m, cut, bare=bare, part=part, now=now)
            return
        if stage: layer.units[0].sprite.shade = stage[1]
        if layer.is_slide and not bare and (rest or layer.carry is None and (stage is None or stage[0] is None)) and (rest or not self.camera) and way is None and self._plain(layer, rest) and (rest or part is None):   # the slide fills the frame as it is: no resampling
            sp = layer.units[0].sprite; layer.placed = graphics.IDENTITY
            canvas.alpha_composite(sp.scene.render(sp.time(t - layer.start), rest, scale)); return
        stack = None if bare else [e for e in layer.fx if (fx := effects.get(e.get("effect", "")) or {}).get("resting") or not rest and not fx.get("draw")]   # those over the whole layer
        glows = [] if rest or bare else layer.glows                                                                         # those drawn around its figures
        target, dcanvas, pcanvas, pad, bounds = canvas, None, None, (0, 0), None
        lm, la = layer.move_matrix(t, rest)
        cm, ca, lift = layer.carry(t) if layer.carry and not rest else (None, 1.0, 0.0)
        if ca <= 0.003: return
        la *= ca
        if cm is not None: lm = cm if lm is None else mul(cm, lm)
        if way is not None: lm = way if lm is None else mul(way, lm)
        if stage and stage[0]: lm = stage[0] if lm is None else mul(stage[0], lm)
        shadow = None if bare else layer.shadow
        base = lm if root is None else (root if lm is None else mul(root, lm))
        lt = t - layer.start
        if stack:
            warned = self.spec.setdefault("_fx_warned", set())
            def warn(msg):
                if msg not in warned: warned.add(msg); self.warnings.append(msg)
            moments = layer.told(self.relay.moments(layer) if self.relay and id(layer) in self.relay.layers else ())
            base, pad, bounds = self._fx_room(layer, stack, now, base, scale, warn, moments)
            # the layer alone (with room around the frame for effects that look past its edge), then its effects,
            # then composited
            size = (canvas.width + 2 * pad[0], canvas.height + 2 * pad[1])
            canvas = Image.new("RGBA", size)
            if any(getattr(u, "depth", None) for u in layer.units): dcanvas = Image.new("RGBA", size)
            if effects.spares(stack): pcanvas = Image.new("RGBA", size)
        whole = 0.0 if rest and layer.whole is None else 1.0 if rest else layer.whole_alpha(t)
        turns = self.relay.seen(layer, t) if part else self.relay.all(layer) if rest and self.relay else None
        drawn = []   # (unit, state, parent matrix, opacity, its time, its picture instead of the unit's own, looks of its drawn effects)
        for u in layer.units:
            if whole >= 1 or (not rest and lt < -layer.before and layer.spec["type"] == "video"): break   # a video starts at its start
            if u.cues and (lt < u.cues.get("show", -1e9) or lt > u.cues.get("gone", 1e9)): continue   # not on screen now
            tu, shift = (t, None) if rest else layer.posed(t, u)
            parent, alpha = base, la
            if u.group is not None:
                gm, ga = u.group.matrix(t, presets.Ctx(t, t - layer.start, u, layer.clock), rest)
                parent = gm if parent is None else mul(parent, gm); alpha *= ga
            st = {} if rest else layer.state(u, tu, t)
            if turns is None and not glows: many = [None]
            elif turns is not None and (turns or part): many = turns
            elif not glows or u.quiet: many = [None]
            else:
                many = layer.stays(u, now)
                if layer.pose_time is not None: shift = None
            for stay in many:
                if stay is None: drawn.append((u, combine(st, shift or {}), parent, alpha, tu - layer.start, None, [])); continue
                seen, got, moves = (1.0, [], []) if rest else lights.seen(stay, glows, now)
                more = stay.extra if part or rest or stay.pic is None else layer._by_hand(u, stay.n) or {}
                s1 = combine(combine(combine(st, more), shift or {}), {"opacity": seen}); still = s1
                then = (lambda x, u=u: (layer.state(u, x), self._parent(layer, u, x, base))) if turns is None and layer.pose_time is None and not shift else None
                sp = stay.pic or u.sprite; live = stay.pic is None and layer.spec["type"] in ("video", "slide", "svg")
                spot = lambda name, box=None, sp=sp, pose=stay.pose: points.inside(layer, sp, name, pose, box)
                def push(s, moves, u=u, sp=sp, live=live, spot=spot):
                    for m in moves if not u.carried else ():
                        s = bounce.moved(s, m, sp, (layer.frame or [sp.pos[0] - sp.pivot[0], sp.pos[1] - sp.pivot[1], *sp.pixels()[1]]) if live else None, u.marks is not None, spot)
                    return s
                def placed(x, then=then, still=still, parent=parent, stay=stay, push=push):
                    s, p = then(x) if then else (still, parent); return push(s, lights.seen(stay, glows, x)[2]), p
                s1 = push(s1, moves); melts = None if rest else lights.melting(stay, glows, now)
                if melts and melts[1] is None: s1 = {**s1, "melt": melts[0]}
                if layer.is_slide: u.sprite.melts = (melts[0], melts[1] - layer.start - 1e-3) if melts and melts[1] is not None else None
                drawn.append((u, s1, parent, alpha, tu - layer.start, stay.pic, [(g, lights.Look(sp, still if getattr(g.how, "LOOSE", False) else s1, parent, alpha, v, g.o, stay.n, g.seed, scale, then, spot, placed)) for g, v in got]))
        drawn = [d for d in drawn if d[6] or d[1].get("opacity", 1.0) * d[3] > 0.003]
        if layer.spec.get("pieces"): drawn.sort(key=lambda d: d[1].get("h", 0.0))   # the higher piece covers the lower
        def show(u, lu):
            if rest: u.sprite.at(lu, rest)
            else: layer.show(u, t, t - layer.start if layer.is_slide else lu)
        light = any(d[6] for d in drawn)
        ready = part == "figures" and layer._shown == (t, scale)   # the pictures are there from the first time around
        if light and part != "figures":
            for u, st, parent, alpha, lu, pic, looks in drawn:   # every halo lies under every figure of the layer
                if pic is None: show(u, lu)
                for g, l in looks: g.how.under(canvas, l)
            ready = True; layer._shown = (t, scale)
        page, mixed = canvas, None      # poses that melt into each other are mixed first, then laid down as one
        melt = part != "light" and any("melt" in d[1] for d in drawn)
        apart = lambda u, st, pic, looks: None if melt or bare or pic or looks or st.get("cut") else getattr(u.sprite, "two", None)      # letters whose edge and shadow lie under all letters
        if part != "light":
            for u, st, parent, alpha, lu, pic, looks in drawn:
                if two := apart(u, st, pic, looks): place(canvas, two[0], st, parent, alpha)
        for u, st, parent, alpha, lu, pic, looks in drawn if part != "light" else ():
            if pic is None and not ready: show(u, lu)
            if st.get("opacity", 1.0) * alpha <= 0.003: continue
            if melt: canvas = Image.new("RGBA", page.size)
            sprite = pic or u.sprite
            if layer.bands and not bare: sprite = layer.bands.veil(sprite, t - layer.start, rest)
            if st.get("cut"): sprite = shapes.cut(sprite, st["cut"])
            if shadow is not None:
                ground_shadow(canvas, sprite, {**st, "h": st.get("h", 0.0) + lift} if lift else st, shadow, parent, alpha, scale, st.get("age", 1e9))
            for g, l in looks: sprite = g.how.figure(lights.Look(sprite, *(getattr(l, k) for k in lights.Look.__slots__[1:])))
            two = apart(u, st, pic, looks); place(canvas, two[1] if two else sprite, st, parent, alpha)
            for g, l in looks: g.how.over(canvas, l)
            if dcanvas is not None and getattr(u, "depth", None): place(dcanvas, u.depth, st, parent, alpha)
            if pcanvas is not None: place(pcanvas, graphics.part_twin(sprite), st, parent, alpha)
            if melt: mixed = graphics.mix(mixed or Image.new("RGBA", page.size), canvas, st["melt"]) if "melt" in st else Image.alpha_composite(mixed, canvas) if mixed else canvas
        if mixed: page.alpha_composite(mixed)
        canvas = page
        if (layer.figures or layer.bands or layer.is_slide) and drawn and part != "light" and not bare:
            u, st, parent, alpha = drawn[-1][:4]; at = graphics.transform(st, u.sprite.pivot, u.sprite.pos)
            if parent is not None: at = mul(parent, at)
            layer.placed = mul(scale_matrix(1 / scale), mul((1, 0, -pad[0], 0, 1, -pad[1]), at))      # where it stands now, for those who take its figures over
            if layer.figures or layer.bands: (layer.figures or layer.bands).draw(canvas, t - layer.start, at, alpha * st.get("opacity", 1.0), rest)
        if part != "light":
            for d in drawn:
                for g, l in d[6]:
                    if hasattr(g.how, "top"): g.how.top(canvas, l)
        if whole > 0:
            if shadow is not None and whole >= 1:
                ground_shadow(canvas, layer.whole, {"h": lift} if lift else {}, shadow, base, la, scale, 1e9 if rest else t - layer._whole_from)
            place(canvas, layer.whole, {}, base, la * whole)
            if pcanvas is not None: place(pcanvas, graphics.part_twin(layer.whole), {}, base, la * whole)
        if stack:
            target.alpha_composite(effects.apply(canvas, stack, now, self.clock, scale, warn, dcanvas, pad, bounds, moments, pcanvas))
            canvas = target

    def _pass(self, canvas, layer, t, scale, root, way, cut, **how):
        """One copy of a layer that passes by (motion/travel.py). cut: where it ends on both sides, its neighbours go on from there."""
        if cut is None: self._draw(canvas, layer, t, False, scale, root, way=way, **how); return
        i = self.travel.axis; a, b = (min(max(round(v * scale), 0), canvas.size[i]) for v in cut)
        if b <= a: return
        own = Image.new("RGBA", canvas.size); self._draw(own, layer, t, False, scale, root, way=way, **how)
        box = (0, a, canvas.width, b) if i else (a, 0, b, canvas.height); canvas.alpha_composite(own.crop(box), box[:2])

    @staticmethod
    def _plain(layer, rest):
        s = layer.spec
        if s.get("scale", 1) != 1 or "position" in s or s.get("strip") or s.get("edge") or s.get("outline") or s.get("_box") or not layer.full: return False
        if rest: return not any((effects.get(e.get("effect", "")) or {}).get("resting") for e in layer.fx)
        return not any(s.get(k) for k in ("in", "out", "move", "ground_shadow")) and \
            not layer.fx

    @staticmethod
    def _parent(layer, u, t, base):
        """What moves a unit with its siblings, as it is at t."""
        if u.group is None: return base
        m = u.group.matrix(t, presets.Ctx(t, t - layer.start, u, layer.clock))[0]; return m if base is None else mul(base, m)

    def _fx_room(self, layer, stack, t, base, scale, warn, moments=None):
        """Room around the frame for the layer's effects: (matrix, pad, bounds).
        pad: extra pixels on each side, from the settings of the effects active now (effects.reach).
        bounds: the part of that larger frame where the layer has pixels (see effects.apply), or None = all of it.
        A picture that ends inside the room a `fill` effect needs is enlarged around the frame center to cover it."""
        w, h = max(1, round(self.w * scale)), max(1, round(self.h * scale))
        need = effects.reach(stack, self.w, self.h, t, self.clock, warn=warn, moments=moments)
        # not only while active: the picture must not jump when a beat-timed effect starts
        fill = [v * scale for v in effects.reach(stack, self.w, self.h, fill=True)]
        pad = tuple(math.ceil(v * scale) + 2 if v > 0 else 0 for v in need)
        if not any(pad) and not any(fill): return base, pad, None
        frame = (0, 0, w, h); bounds = None
        if len(layer.units) == 1 and layer.units[0].group is None:
            u = layer.units[0]; u.sprite.at(t - layer.start, False)
            iw, ih = u.sprite.pixels()[1]
            m = transform(layer.state(u, t), u.sprite.pivot, u.sprite.pos)
            if base is not None: m = mul(base, m)
            if abs(m[1]) < 1e-3 and abs(m[3]) < 1e-3:
                xs, ys = sorted((m[2], m[0] * iw + m[2])), sorted((m[5], m[4] * ih + m[5]))
                x0, x1, y0, y1 = *xs, *ys
                z = 1.0   # each side where the picture covers the frame edge (else it is not a full-frame picture)
                for dist, half, r in ((w / 2 - x0, w / 2, fill[0]), (x1 - w / 2, w / 2, fill[0]),
                                      (h / 2 - y0, h / 2, fill[1]), (y1 - h / 2, h / 2, fill[1])):
                    if r > 0 and dist >= half - 1: z = max(z, (half + r + 1) / dist)
                if z > 1.0:
                    zm = (z, 0.0, w / 2 * (1 - z), 0.0, z, h / 2 * (1 - z))
                    base = zm if base is None else mul(zm, base)
                    x0, x1 = (v * z + w / 2 * (1 - z) for v in (x0, x1)); y0, y1 = (v * z + h / 2 * (1 - z) for v in (y0, y1))
                bounds = (max(-pad[0], x0 + 1) if x0 <= 1 else -pad[0], max(-pad[1], y0 + 1) if y0 <= 1 else -pad[1],
                          min(w + pad[0], x1 - 1) if x1 >= w - 1 else w + pad[0],
                          min(h + pad[1], y1 - 1) if y1 >= h - 1 else h + pad[1])
            else:   # tilted: use the room only when the picture covers all of it
                def covers(px, py):
                    det = m[0] * m[4] - m[1] * m[3]
                    def inside(x, y):
                        x, y = x - m[2], y - m[5]
                        return 0 <= (m[4] * x - m[1] * y) / det <= iw and 0 <= (m[0] * y - m[3] * x) / det <= ih
                    return abs(det) > 1e-8 and all(inside(x, y) for x in (-px, w + px) for y in (-py, h + py))
                if covers(0, 0) and not covers(*pad): bounds = frame
        elif layer.spec["type"] in ("image", "video"): bounds = frame   # the pieces may move apart, keep the frame's edge
        if any(pad):
            shift = (1.0, 0.0, float(pad[0]), 0.0, 1.0, float(pad[1]))
            base = shift if base is None else mul(shift, base)
        return base, pad, bounds

    def layout(self):
        """Rest-state boxes [x, y, w, h] in scene pixels: per layer, its bounding box and each unit's box."""
        out = []
        def inside(l):
            if l.spec["type"] != "slide" or not l.units: return None
            got = l.units[0].sprite.scene.inside_has(); return None if got is None else sorted(got)
        def cast(l):
            if l.spec["type"] == "lyrics": return l.words()
            return {**({"roles": list(l.cast)} if l.cast else {}), **({"inside_roles": l.units[0].sprite.scene.inside_roles()} if l.spec["type"] == "slide" and l.units else {})}
        for layer in self.layers:
            boxes = []
            for u in layer.units:
                sp = u.sprite
                p = getattr(sp, "pad", 0)   # the slide, not the room around it for a torn edge
                w, h = sp.pixels()[1]; x0, y0, x1, y1 = p, p, w - p, h - p
                if layer.spec["type"] != "slide" and (layer.spec.get("outline") or layer.spec.get("edge")):   # the figure, not the empty picture around it
                    x0, y0, x1, y1 = sp.img.getchannel("A").getbbox() or (x0, y0, x1, y1)
                if hasattr(sp, "body"): boxes.append(list(sp.body)); continue     # a bubble without its tail
                boxes.append([sp.pos[0] - sp.pivot[0] + x0, sp.pos[1] - sp.pivot[1] + y0, x1 - x0, y1 - y0])
            if boxes:
                x0 = min(b[0] for b in boxes); y0 = min(b[1] for b in boxes)
                x1 = max(b[0] + b[2] for b in boxes); y1 = max(b[1] + b[3] for b in boxes)
                box = [x0, y0, x1 - x0, y1 - y0]
            else:
                box = [0, 0, 0, 0]
            if self.relay and boxes and any(s.layer is layer and s.pose is not None for s in self.relay.spots):   # all its poses are seen at once
                bs = []
                for s in self.relay.spots:
                    if s.layer is not layer: continue
                    w, h = layer.pose_picture(s.pose).img.size; a, b, c, d = layer._pose_box(s.pose); m = (sp.pos[0] - sp.pivot[0] + w / 2 + s.dx, sp.pos[1] - sp.pivot[1] + h / 2 + s.dy)
                    bs.append((m[0] + a * s.k, m[1] + b * s.k, m[0] + c * s.k, m[1] + d * s.k))
                x0, y0 = min(b[0] for b in bs), min(b[1] for b in bs)
                box = [x0, y0, max(b[2] for b in bs) - x0, max(b[3] for b in bs) - y0]; boxes = [box]
            out.append({"box": box, "units": boxes, "frame": layer.frame, "moments": sorted(self.has(layer)), "inside_moments": inside(layer), **cast(layer)})
        return out
