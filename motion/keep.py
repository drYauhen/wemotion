"""Slides that are ready stay ready: after an edit the editor builds only the slide that was changed (tools.serve).

What a slide is made of is a key: its layers and settings, the song it hears and from where, the files it shows. A slide with the same
key takes the scene that was built for it before, with all pictures in it. Only the editor does this; a render builds everything once.

One finished slide belongs to one project at a time, because the slide around it changes it: it plays on under a transition, its clock
moves. Whoever takes it puts it back to how it was built, and the scene that had it before is not used any more (`owners`)."""
import base64, functools, glob, hashlib, json, os
from collections import OrderedDict
import numpy as np
from . import cache

NOW = None        # the Keep of the build that is going on, or None
SPARE = 64        # finished slides that no open scene uses: for undo, and for the way back into the project
MASKS = 800       # where things lie at rest, small black and white pictures of 30 KB
STILL = ("text", "image", "video", "shape")      # what lies there by its own settings alone
OWN = ("_box", "_times", "_row", "_route", "_area", "_sides", "_lead", "collage", "cues", "score", "outfits")      # such a slide is moved about from outside, it is built each time


class Keep:
    def __init__(self): self.masks = OrderedDict(); self.made, self.turn, self.owners, self.memo = OrderedDict(), None, set(), {}; self.next = None

    def build(self, make):
        """make() -> a Scene, with the finished slides that fit. `owners`: the scenes that have lost some of theirs to it."""
        global NOW
        self.turn, self.owners, self.memo = object(), set(), {}; self.libs = _libraries(); NOW = self
        try: root = make()
        finally: NOW = None; self.memo = {}
        for s in _whole(root): s.turn, s.kept_by = self.turn, self
        self._trim(); return root

    def clear(self): self.made.clear(); self.masks.clear()

    def rest_key(self, layer, scene, q):
        """All that says where a thing that is no slide lies at rest."""
        said = {k: v for k, v in layer.spec.items() if k[0] != "_"}; self.memo = {}
        return json.dumps([said, layer.pivot, scene.w, scene.h, scene.fps, q, self._files(said, scene.spec), self.libs], sort_keys=True, default=repr)

    def rest(self, key, mask=None):
        """The mask that was found for it, or puts one there."""
        if mask is not None: self.masks[key] = mask
        if key not in self.masks: return None
        self.masks.move_to_end(key)
        while len(self.masks) > MASKS: self.masks.popitem(last=False)
        return self.masks[key]

    def _trim(self):
        free = [(k, s) for k, ss in self.made.items() for s in ss if s.turn is not self.turn]
        for k, s in free[:max(0, len(free) - SPARE)]:
            self.made[k].remove(s)
            if not self.made[k]: del self.made[k]

    def scene(self, layer, sub, around, make):
        """The scene of a slide: a finished one, or make(sub)."""
        key = self._key(layer, sub, around); old = next((o for o in self.made.get(key, ()) if all(s.turn is not self.turn for s in _whole(o))), None) if key else None      # two alike need two
        if old is not None:
            for s in _whole(old): self.owners.add(s.turn); s.turn = self.turn
            fresh = old.place, sub["_place"]; fresh[0].up, fresh[0].by = fresh[1].up, fresh[1].by
            if old.clock and sub.get("_clock"): old.clock.up = sub["_clock"].up
            old.as_built(); self.made.move_to_end(key); return old
        self.next = key; new = make(sub); new.turn = self.turn; new.keep_built()
        if key: self.made.setdefault(key, []).append(new); self.made.move_to_end(key)
        return new

    def _key(self, layer, sub, around):
        if any(layer.get(k) for k in OWN) or any(sub.get(k) for k in OWN): return None
        clock = around.get("_clock")
        if clock is not None and clock.moves: return None
        from .slides import origin, used
        use = sub.get("_inside", ())[-1]; said = {k: v for k, v in sub.items() if k[0] != "_" and k not in ("shared", "script", "preview_bg")}
        if _asks(said): return None
        if sub.get("shared"):
            said["shared"] = {n: sub["shared"].get(n) for n in sorted(used(sub))}
        if sub.get("script") and '"line"' in json.dumps(said["layers"]): said["script"] = sub["script"]
        if '"clock": "project"' in json.dumps([said["layers"], said.get("shared")], default=repr): said["origin"] = round(sub["_place"].by + origin(around), 6)      # what goes by the project in it shows another moment in another place
        own = bool(layer.get("music")); song = None if own else (self._song(around), sub["_place"].by if clock is not None else 0)
        return json.dumps([said, song, use, sub.get("_clip_end"), sub.get("_base"), self._files(said, sub), self.libs], sort_keys=True, default=repr)

    def _song(self, spec):
        """What is heard around, the same for the same song at the same place."""
        c = spec.get("_clock")
        if c is None: return None
        k = id(c)
        if k not in self.memo: self.memo[k] = c, hash_of((json.dumps(spec.get("_song"), sort_keys=True, default=repr), round(c.offset, 6), c.period, tuple(c.beats), tuple(sorted(c.downbeats)), str(c.audio)))      # with the clock itself: its id stays its own
        return self.memo[k][1]

    def _files(self, said, sub):
        from . import page
        out = []
        def look(o):
            if isinstance(o, dict):
                for v in o.values(): look(v)
            elif isinstance(o, list):
                for v in o: look(v)
            elif isinstance(o, str) and "." in o and len(o) < 500 and "\n" not in o: out.append(self._stamp(o, sub.get("_base")))
        look(said); return [out, page.shown(said, sub)]

    def _stamp(self, path, base):
        if path not in self.memo:
            try: st = os.stat(os.path.join(base or "", path)); self.memo[path] = [path, st.st_size, st.st_mtime_ns]
            except (OSError, ValueError): self.memo[path] = path
        return self.memo[path]


# What was found out about a slide by drawing it is also kept on the disk (cache "rest"): a project that is opened again does not draw all of its slides first.

def name():
    """The key of the slide that is being built now, for its scene."""
    if NOW is None: return None
    key, NOW.next = NOW.next, None; return key


@functools.lru_cache(1)
def _engine():
    """Another version of the program may draw something else."""
    return hash_of(sorted((f, os.stat(f).st_mtime_ns) for f in glob.glob(os.path.join(os.path.dirname(__file__), "**", "*.py"), recursive=True)))


def hash_of(o): return hashlib.sha1(json.dumps(o, default=repr).encode()).hexdigest()
def _fine(sc): return not any(s.spec["_warnings"] for s in _whole(sc))      # what goes wrong is said when it is drawn: then it is drawn each time


def movers(sc, make):
    """make() -> the layers of a slide that `inside_effects` go to."""
    if sc.key is None: return make()
    k = _engine() + "movers" + sc.key; got = cache.recall("rest", k)
    if got is not None and all(i < len(sc.layers) for i in got): return [sc.layers[i] for i in got]
    made = make()
    if _fine(sc): cache.keep("rest", k, [i for i, l in enumerate(sc.layers) if any(l is m for m in made)])
    return made


def looked(sc): return sc.key is not None and cache.recall("rest", _engine() + "movers" + sc.key) is not None


def seen(sc, key):
    """Where a slide lies at rest, if that was found before."""
    d = cache.recall("rest", _engine() + key + sc.key) if sc.key else None
    return None if d is None else np.unpackbits(np.frombuffer(base64.b64decode(d["bits"]), np.uint8), count=d["size"][0] * d["size"][1]).reshape(d["size"]).astype(bool)


def see(sc, key, m):
    if sc.key and _fine(sc): cache.keep("rest", _engine() + key + sc.key, {"size": m.shape, "bits": base64.b64encode(np.packbits(m)).decode()})


def _asks(o):
    """Something in it waits for a moment or a tone from around: that is bound to the slide it lies in."""
    if isinstance(o, dict): return any(o.get(k) for k in ("cue", "cues", "score", "outfit", "outfits", "tone")) or any(_asks(v) for v in o.values())
    return isinstance(o, list) and any(_asks(v) for v in o)


def _slides(scene): return [l.units[0].sprite.scene for l in scene.layers if l.is_slide and l.units and hasattr(l.units[0].sprite, "scene")]


def _whole(scene): return [scene, *(x for s in _slides(scene) for x in _whole(s))]



def _libraries():
    """The files of the user's libraries: another look, effect or figure is another picture."""
    from . import effects, looks, shapes
    out = []; top = os.path.dirname(looks.user_dir())
    for d in {looks.user_dir(), effects.user_dir(), shapes.user_dir(), os.path.join(top, "Frames"), os.path.join(top, "Styles")} - {None}:
        for p, _, fs in os.walk(d):
            for f in fs:
                try: st = os.stat(os.path.join(p, f)); out.append([os.path.join(p, f), st.st_size, st.st_mtime_ns])
                except OSError: pass
    return hash_of(sorted(out))
