"""The whole project is drawn once, small, to find what breaks only while a frame is made: `python -m motion scene.yaml --check-frames`.

The strict reader (motion/check.py) reads the file; this looks. Frames are taken all along the project, and on purpose where things change:
inside every transition, every way in and out, at the beginning and the end of every layer, at any depth. An error stops nothing, the next
frame is drawn, so all of them come at once, each with the seconds from where to where it is met."""
import json, time as clock
from . import graphics, transitions, trouble

SIZE = 320      # px, the longer side


def moments(sc, every=None):
    """The times to look at, on the timeline of the scene."""
    end = sc.duration; every = every or max(0.5, end / 240); fps = max(sc.fps, 1); out = {i * every for i in range(int(end / every) + 1)}
    def go(s, outside, a0, b0):
        for l in s.layers:
            if l.spec.get("off") or l.spec["type"] in ("sound", "zone"): continue
            a, b = l.start, min(l.end if l.end is not None else s.duration, s.duration); ts = [a + 0.01, (a + b) / 2, b - 1 / fps]
            if d := transitions.length(l.spec.get("transition")): ts += [a + d * q for q in (0.1, 0.35, 0.65, 0.9)]
            for u in {id(u): u for u in (l.units[:1] + l.units[-1:])}.values():
                for way, when in (("in", l._in_time), ("out", l._out_time)):
                    if l._anim(u, way)[0]: t0, d = when(u); ts += [t0 + d * q for q in (0.1, 0.5, 0.9)]
            for t in ts:
                if a <= t <= b:
                    t = outside(t)
                    if t is not None and a0 <= t <= b0: out.add(t)
            if l.is_slide and l.units:
                sp = l.units[0].sprite
                def deeper(t, l=l, sp=sp, outside=outside):
                    try: return outside(l.start + sp.when(t))
                    except (TypeError, ValueError, IndexError): return None      # a panel that never shows it
                x, y = outside(a), outside(b)
                if x is not None and y is not None: go(sp.scene, deeper, max(a0, x), min(b0, y))
    go(sc, lambda t: t, 0.0, end)
    last = max(0, int(end * fps + 1e-6) - 1); return [i / fps for i in sorted({min(max(round(t * fps), 0), last) for t in out})]


def walk(spec, base=None, start=0.0, end=None, budget=None, progress=None):
    """{errors: [{from, to, + what trouble.explain gives}], notes: [(second, text)], frames, until, duration, took}. until: how far it came
    before `budget` seconds were over, None = to the end."""
    from .scene import Scene
    began = clock.time(); out = {"errors": [], "notes": [], "frames": 0, "until": None, "duration": None, "took": 0.0}
    try: sc = Scene(json.loads(json.dumps(spec)), base)
    except Exception as e: out["errors"].append({"from": None, "to": None, **trouble.explain(e, spec, base)}); return out
    out["duration"] = sc.duration; k = min(1.0, SIZE / max(sc.w, sc.h)); tell = trouble.Teller(spec, base)
    def draw(t):
        """None, or the trouble there."""
        out["frames"] += 1
        try:
            with graphics.quick(k): sc.render(t, scale=k)
        except Exception as e: return tell(e)
    ts = [t for t in moments(sc) if t >= start and (end is None or t <= end)]; seen, warned = [], len(sc.warnings)
    out["notes"] += [(None, w) for w in sc.warnings]
    for n, t in enumerate(ts):
        if budget and clock.time() - began > budget: out["until"] = t; break
        seen.append((t, draw(t)))
        out["notes"] += [(t, w) for w in sc.warnings[warned:]]; warned = len(sc.warnings)
        if progress: progress(n + 1, len(ts))
    def edge(good, bad, key):
        """The first bad frame on the way from a good one, both given in frames."""
        while abs(bad - good) > 1:
            m = (good + bad) // 2; x = draw(m / sc.fps)
            if x and x["key"] == key: bad = m
            else: good = m
        return bad / sc.fps
    i = 0
    while i < len(seen):      # neighbours with the same trouble are one
        x = seen[i][1]
        if x is None: i += 1; continue
        j = i
        while j + 1 < len(seen) and seen[j + 1][1] and seen[j + 1][1]["key"] == x["key"]: j += 1
        at = lambda n: round(seen[n][0] * sc.fps)
        a = edge(at(i - 1), at(i), x["key"]) if i else seen[i][0]; b = edge(at(j + 1), at(j), x["key"]) if j + 1 < len(seen) else seen[j][0]
        out["errors"].append({"from": a, "to": b, **x}); i = j + 1
    out["took"] = clock.time() - began
    return out


def report(r):
    if r["duration"] is None: return "The project cannot be built, so no frame was drawn.\nERROR " + trouble.line(r["errors"][0]) + f" ({r['errors'][0]['what']})"
    lines = [f"ERROR {x['from']:.2f}" + (f"-{x['to']:.2f}" if x["to"] - x["from"] > 0.001 else "") + f" s, {trouble.line(x)} ({x['what']}" + (f" at {x['trace'][-1]}" if x["trace"] else "") + ")" for x in r["errors"]]
    lines += [f"NOTE  {'' if t is None else f'{t:.2f} s, '}{w}" for t, w in dict.fromkeys(r["notes"])]
    n = len(r["errors"]); head = f"{r['frames']} frames drawn, {'all' if r['until'] is None else f'up to {r['until']:.2f}'} of {r['duration']:g} s, also inside every transition and every way in and out, in {r['took']:.0f} s. "
    return head + (f"{n} error{'s' * (n != 1)}, seconds of the project:" if n else "Every one of them could be drawn." if r["until"] is None else "No error so far.") + "".join("\n" + l for l in lines) + \
        ("" if r["until"] is None else f"\nNOT DONE YET: call it again with `start: {r['until']:.2f}`")
