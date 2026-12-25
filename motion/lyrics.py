"""The `lyrics` layer: a generator that turns the project's song data into ordinary units.

Every sung word becomes a paper plate (one sprite) that pops in when it is sung, bobs on the beat and leaves in the
style of its section. Lines are groups (a verse line is tilted as a whole). Backing vocals become oval stickers.
The compositor learns nothing new: units carry cues, reactions and a group.

    - type: lyrics
      seed: 7
      cast:                                # which role each word plays (the look decides how a role looks)
        - {match: [angel, saint, trouble], role: hero, why: key words of the chorus}
        - {match: [cinderella, cleopatra], role: name, why: names}        # any role name; unknown ones fall back
        - {kind: chorus, n: 3, match: [perfect], role: shout, why: last chorus louder}
        - {ids: [L24.W6], role: hero}
      hero: [angel, saint, trouble]        # older shortcut for a cast rule with role hero
      scroll: (in a section or line)       # giant row that scrolls instead of plates: see motion/scroll.py
      around: (in a section or line)       # the line stands on both sides of a figure: see motion/around.py
      divider: Dancer                      # that figure: the name of a layer next to this one
      zone: Left (in a section or line)    # the line stands in that rectangle of the picture: see motion/zones.py
      size: 0.7 (in a section or line)     # plates of this size, 1 = as usual
      stair_words: [perfect]               # a line with 2+ of these becomes a staircase that slams down
      font: [Bowlby One, Arial Black]      # first one found is used
      hero_font: [Shrikhand, Georgia Bold Italic]
      sections:                            # by section kind; overrides the defaults below. A name (Verse 1), or the n-th of
                                           # that name ("Chorus #2"), wins over the kind
        verse: {angle: 7, y: 690, small: true, exit: knock}
        bridge: {soft: true, enter: fade_up, exit: float, beat: false, y: 520}
      title: {text: "Perfect, Perfect, Perfect", intro: [1.2, 10.9], outro: [207.6, 219.0], sticker: We Sang}
      lines:   {L14: {...}}                # per line overrides (stable ids from the song data)
      wings: auto                          # auto = no wings while a flight layer is on screen | always
      words:   {L24.W6: {role: hero}}      # per word overrides (set by hand; win over cast rules)
      effects: [{effect: sparks, when: in, roles: [hero]}]   # every word is a figure of its own, see motion/lights.py. Words bob on the
                                           # beat by themselves (BOB, `beat: false` in a section: not there) until there is a bounce here

Cast rules apply in order, later ones win. A rule's selectors are all optional and must all hold:
`match` (words, any form: "Cinderella's" matches cinderella), `ids` (word ids like L24.W6 or line ids like L14),
`kind` (section kind), `section` (section name), `n` (the n-th section of that kind or name, from 1), `lines`
(lead | backing). `why` is a note for people and agents.
"""
import json
import math
import os
import numpy as np
from PIL import Image
from . import presets
from .presets import P
from .graphics import Sprite
from . import around, looks, scroll, zones
from .rand import rng


SECTION_DEFAULTS = {
    "default": {"y": 560, "alt": 85, "angle": 0, "small": False, "enter": "plate_pop", "exit": "knock", "beat": True,
                "soft": False, "maxw": 1680},
    "verse": {"y": 690, "angle": 7, "small": True, "exit": "knock", "maxw": 1500},
    "pre": {"exit": "fall"},
    "chorus": {"exit": "knock"},
    "bridge": {"y": 520, "alt": 0, "small": True, "soft": True, "enter": "fade_up", "exit": "float", "beat": False},
    "intro": {}, "outro": {}, "post": {}, "other": {},
}
BOB = {"effect": "bounce", "when": "beat", "height": 0, "squash": 0, "swell": 0.045, "weak": 0.02 / 0.045, "time": 0.3, "anchor": 1}   # words by themselves
CORNERS = [((1560, 200), 9), ((360, 220), -8), ((1540, 880), -6), ((380, 870), 7)]


# ---------- sprites: drawn by the look (motion/looks.py) ----------


# ---------- motion presets used by lyrics ----------

def _spring(t, k, d): return 0.0 if t <= 0 else 1 - math.exp(-d * t) * math.cos(k * t)
def _clamp(x, a=0.0, b=1.0): return min(max(x, a), b)


@presets.enter("plate_pop", easing="linear", params={
    "dur": P(0.8, 0.2, 3.0, "length of the move (set to the duration)", "s"),
    "spin": P(0.0, -45, 45, "turn while it lands", "deg"), "lift": P(50, 0, 300, "drops in from this high", "px"),
    "stiffness": P(20.0, 5, 40, "spring speed"), "damping": P(7.5, 1, 20, "spring damping")})
def plate_pop(p, k, ctx=None):
    """Pops in on a spring, turning a little and dropping into place (a paper plate)."""
    d = p * k.get("dur", 0.8)
    s = max(_spring(d, k.get("stiffness", 20.0), k.get("damping", 7.5)), 0.0)
    return {"sx": s, "sy": s, "rot": (1 - _clamp(d / 0.3)) * k.get("spin", 0.0),
            "y": -(1 - _clamp(d / 0.25)) * k.get("lift", 50)}


@presets.enter("fade_up", easing="linear", params={"dur": P(0.6, 0.1, 3, "length (set to the duration)", "s"),
                                                   "rise": P(40, 0, 300, "comes up from this low", "px")})
def fade_up(p, k, ctx=None):
    """Calm: fades in, grows a little and rises into place."""
    d = p * k.get("dur", 0.6); e = 1 - (1 - _clamp(d / 0.45)) ** 3
    s = 0.85 + 0.15 * e
    return {"opacity": e, "sx": s, "sy": s, "y": (1 - e) * k.get("rise", 40)}


@presets.enter("slam", easing="linear", params={"dur": P(0.22, 0.05, 1, "fall time (set to the duration)", "s"),
                                                "height": P(700, 0, 2000, "falls from this high", "px"),
                                                "tilt": P(25, -90, 90, "turn while falling", "deg")})
def slam(p, k, ctx=None):
    """Falls from above with gravity and hits hard (pair it with a jolt reaction at the landing)."""
    q = _clamp(p)
    return {"y": -(1 - q * q) * k.get("height", 700), "rot": -(1 - q) * k.get("tilt", 25)}


@presets.enter("sticker_pop", easing="linear", params={"dur": P(0.6, 0.1, 2, "length", "s")})
def sticker_pop(p, k, ctx=None):
    """A sticker slaps on: overshooting scale and a wobble."""
    d = p * k.get("dur", 0.6); x = _clamp(d / 0.35) - 1; s = 2.6
    sc = x * x * ((s + 1) * x + s) + 1
    return {"sx": sc, "sy": sc, "rot": 10 * math.sin(d * 14) * math.exp(-d * 4)}


@presets.idle("beat_bob", params={"amp": P(1.0, 0, 4, "strength"), "strong": P(0.045, 0, 0.2, "kick on strong beats"),
                                  "weak": P(0.02, 0, 0.2, "kick on weak beats"), "decay": P(0.09, 0.02, 0.5, "kick length", "s")})
def beat_bob(t, i, k, ctx=None):
    """Kicks a little on every beat of the project's music (stronger on downbeats). Needs `music:` with beats."""
    clock = getattr(ctx, "clock", None)
    if not clock: return {}
    dt, strong = clock.since_beat(t)
    if dt is None: return {}
    s = 1 + k.get("amp", 1.0) * (k.get("strong", 0.045) if strong else k.get("weak", 0.02)) * math.exp(-dt / k.get("decay", 0.09))
    return {"sx": s, "sy": s}


@presets.enter("wing_open", easing="linear", params={
    "dur": P(0.9, 0.2, 3, "length (set to the duration)", "s"), "side": P(1, -1, 1, "1 = right wing, -1 = left"),
    "fold": P(95, 0, 180, "how far down it is folded at first", "deg"), "delay": P(0.12, 0, 1, "wait for the plate to land", "s")})
def wing_open(p, k, ctx=None):
    """A wing swings open from behind its plate and overshoots a little."""
    d = p * k.get("dur", 0.9) - k.get("delay", 0.12)
    q = _spring(d, 13, 6) if p < 1 else 1.0
    s = 0.25 + 0.75 * _clamp(d / 0.22)
    return {"rot": -k.get("side", 1) * k.get("fold", 95) * (1 - q), "sx": s, "sy": s}


@presets.idle("wing_beat", params={"side": P(1, -1, 1, "1 = right wing, -1 = left"), "amp": P(9, 0, 60, "stroke on a beat", "deg"),
                                   "sway": P(2.5, 0, 20, "slow sway between the beats", "deg")})
def wing_beat(t, i, k, ctx=None):
    """Wings dip on every beat (deeper on strong ones) and sway slowly in between."""
    a = k.get("sway", 2.5) * math.sin(t * 2.2)
    clock = getattr(ctx, "clock", None)
    if clock:
        dt, strong = clock.since_beat(t)
        if dt is not None: a -= k.get("amp", 9) * (1.0 if strong else 0.5) * math.sin(_clamp(dt / 0.42) * math.pi)
    return {"rot": k.get("side", 1) * a}


@presets.react("soar", params={"g": P(2600, 0, 8000, "upward pull", "px/s²"), "spin": P(0, -200, 200, "spin", "deg/s")})
def soar(dt, k, ctx=None):
    """Takes off: flies straight up, faster and faster."""
    return {"y": -k.get("g", 2600) * dt * dt, "rot": k.get("spin", 0) * dt}


@presets.react("knock", params={"vx": P(700, 0, 3000, "sideways speed", "px/s"), "ax": P(2600, 0, 8000, "sideways pull", "px/s²"),
                                "vy": P(-300, -2000, 2000, "upward kick (negative = up)", "px/s"),
                                "g": P(2200, 0, 8000, "gravity", "px/s²"), "spin": P(160, -720, 720, "spin", "deg/s")})
def knock(dt, k, ctx=None):
    """Knocked off to the left by the next line and falls (inside a tilted line it slides down the slope)."""
    return {"x": -(k.get("ax", 2600) * dt * dt + k.get("vx", 700) * dt), "y": k.get("g", 2200) * dt * dt + k.get("vy", -300) * dt,
            "rot": k.get("spin", 160) * dt}


@presets.react("part", params={"side": P(1, -1, 1, "1 = to the right, -1 = to the left"), "v": P(1300, 0, 5000, "speed", "px/s"),
                               "a": P(7000, 0, 20000, "pull", "px/s²")})
def part(dt, k, ctx=None):
    """Slides off sideways, faster and faster (the two halves of a line leave the figure between them)."""
    return {"x": k.get("side", 1) * (k.get("v", 1300) * dt + k.get("a", 7000) * dt * dt)}


@presets.react("fall", params={"g": P(2600, 0, 8000, "gravity", "px/s²"), "spin": P(0, -200, 200, "spin", "deg/s")})
def fall(dt, k, ctx=None):
    """Drops straight down."""
    return {"y": k.get("g", 2600) * dt * dt, "rot": k.get("spin", 0) * dt}


@presets.react("float", params={"speed": P(220, 0, 1000, "rise speed", "px/s"), "fade": P(0.5, 0.05, 3, "fade time", "s")})
def float_away(dt, k, ctx=None):
    """Floats up and fades (calm exits)."""
    return {"y": -k.get("speed", 220) * dt, "opacity": max(0.0, 1 - dt / k.get("fade", 0.5))}


@presets.react("fade_out", params={"time": P(0.6, 0.05, 5, "fade time", "s")})
def fade_out(dt, k, ctx=None):
    """Fades away where it is."""
    return {"opacity": max(0.0, 1 - dt / k.get("time", 0.6))}


# ---------- building ----------

def _core(text):
    return text.strip(",.!?;:\"“”()").lower().replace("’", "'")


def _clean_words(words):
    """Words without times (a lone dash) are glued to the word before them."""
    out = []
    for w in words:
        if "start_s" not in w or "end_s" not in w:
            if out: out[-1] = dict(out[-1], text=out[-1]["text"] + " " + w["text"])
            continue
        parts = [p for p in w["text"].split("—") if _core(p)]
        if len(parts) < 2: out.append(dict(w)); continue
        # "high—look" is two sung words: share the time by length; the first keeps the id, then W3b, W3c…
        t, per = w["start_s"], (w["end_s"] - w["start_s"]) / sum(len(p) for p in parts)
        for i, p in enumerate(parts):
            e = t + per * len(p)
            out.append(dict(w, id=w["id"] + ("" if i == 0 else chr(97 + i)), text=p, core=_core(p), start_s=round(t, 3), end_s=round(e, 3))); t = e
    return out


def _merge(*ds):
    out = {}
    for d in ds:
        if d: out.update(d)
    return out


def _look(s):
    """The layer's look: `look:` (a name, or {extends: name, ...changes}), plus the older shortcuts
    palette / font / hero_font, which change the look for this layer only."""
    spec = s.get("look") or looks.DEFAULT
    look = looks.resolve(spec)
    extra = {}
    if s.get("palette"): extra["palette"] = s["palette"]
    if s.get("font"): extra.setdefault("fonts", {})["body"] = s["font"]
    if s.get("hero_font"): extra.setdefault("fonts", {})["hero"] = s["hero_font"]
    return looks.merge(look, extra) if extra else look


def _cast_rules(s):
    rules = []
    if s.get("hero"): rules.append({"match": s["hero"], "role": "hero", "why": "hero list"})
    rules += [r for r in (s.get("cast") or []) if isinstance(r, dict) and r.get("role")]
    return rules


def _selector(r):
    """What a rule is about and where: two rules with the same one are one rule said twice."""
    low = lambda v: tuple(sorted({_core(str(x)) for x in (v if isinstance(v, list) else [v])}))
    return {k: low(v) if k == "match" else sorted(map(str, v if isinstance(v, list) else [v])) if k in ("ids", "n") else v for k, v in r.items() if k not in ("role", "why")}


def tidy_cast(cast):
    """The rules without those that are said again later for the same words in the same place. No word changes its role: the later one won anyway."""
    cast = [r for r in cast or [] if r]
    return [r for i, r in enumerate(cast) if not (isinstance(r, dict) and r.get("role") and any(isinstance(q, dict) and q.get("role") and _selector(q) == _selector(r) for q in cast[i + 1:]))]


def _sung(song):
    """Everything that has a role: (its word, line, section, the role it has without rules)."""
    secs = _sections(song)
    for L in song.get("lines", []):
        ws = _clean_words(L.get("words", []))
        if not ws: continue
        sec = _section_at(secs, L, ws[0]["start_s"])
        if L.get("kind") != "lead":
            text = (L.get("text") or " ".join(w["text"] for w in ws)).strip().strip("()"); yield {"id": L["id"], "text": text}, L, sec, "backing"
        else: yield from ((w, L, sec, "body") for w in ws)


def set_rule(s, song, rule):
    """`cast` with this rule chosen: it takes the place of the one for the same words, as the last one, and keeps its reason. When these
    words have that role without it anyway, there is no rule for them."""
    old = tidy_cast(s.get("cast")); key = _selector(rule); mine = [r for r in old if isinstance(r, dict) and _selector(r) == key]
    rest = [r for r in old if r not in mine]; rules = _cast_rules({**s, "cast": rest}); every = [{**rule}]
    about = [x for x in _sung(song) if role_of(every, {}, *x)[1]]
    if about and all(role_of(rules, {}, *x)[0] == rule["role"] for x in about): return rest
    return rest + [{**rule, **({"why": mine[-1]["why"]} if mine and mine[-1].get("why") else {})}]


def idle_rules(s, song):
    """Numbers of the rules (as in `_cast_rules`) that change no word: all of them can go and every word keeps its role."""
    by_hand = s.get("words") or {}; words = [x for x in _sung(song) if role_of([], by_hand, *x)[1] is None]
    rules = _cast_rules(s); left = set(range(len(rules)))
    takes = [[role_of([{**r, "why": "it"}], {}, *x)[1] is not None for x in words] for r in rules]
    def roles(some): return [next((rules[i]["role"] for i in sorted(some, reverse=True) if takes[i][k]), x[3]) for k, x in enumerate(words)]
    now, out = roles(left), []
    for i in range(len(rules)):
        if roles(left - {i}) == now: left.discard(i); out.append(i)
    return out


def _sections(song):
    """Section facts by index: name, kind, n (count of that kind so far), n_name (count of that name so far)."""
    out, by_kind, by_name = [], {}, {}
    for sec in song.get("sections", []):
        by_kind[sec["kind"]] = by_kind.get(sec["kind"], 0) + 1
        by_name[sec["name"]] = by_name.get(sec["name"], 0) + 1
        out.append({"name": sec["name"], "kind": sec["kind"], "n": by_kind[sec["kind"]], "n_name": by_name[sec["name"]],
                    "start": sec.get("start_s", 0), "end": sec.get("end_s", 0)})
    return out


def _section_at(secs, L, t):
    """The section a line belongs to: same name, and the one whose time holds the line's start (or the nearest)."""
    same = [x for x in secs if x["name"] == L.get("section")] or secs
    if not same: return None
    return min(same, key=lambda x: 0 if x["start"] - 0.5 <= t <= x["end"] + 0.5 else min(abs(t - x["start"]), abs(t - x["end"])))


def role_of(rules, word_over, w, L, sec, default="body"):
    """(role, why) of one word: the last cast rule that matches, then a hand override for the word."""
    role, why = default, None
    core = w.get("core") or _core(w["text"])
    for r in rules:
        if "match" in r and core not in {_core(x) for x in (r["match"] if isinstance(r["match"], list) else [r["match"]])}:
            continue
        if "ids" in r:
            ids = r["ids"] if isinstance(r["ids"], list) else [r["ids"]]
            if w["id"] not in ids and L["id"] not in ids: continue
        if "kind" in r and (sec or {}).get("kind") != r["kind"]: continue
        if "section" in r and (sec or {}).get("name") != r["section"]: continue
        if "n" in r:
            n = (sec or {}).get("n_name" if "section" in r else "n")
            if n not in (r["n"] if isinstance(r["n"], list) else [r["n"]]): continue
        if "lines" in r and L.get("kind") != r["lines"]: continue
        role, why = r["role"], r.get("why") or "cast rule"
    wo = word_over.get(w["id"]) or {}
    if wo.get("role"): role, why = wo["role"], wo.get("why") or "set by hand"
    elif "hero" in wo: role, why = ("hero" if wo["hero"] else "body"), "set by hand"
    return role, why


def cast_table(s, song, size=(1920, 1080)):
    """Every line and word with its role, the reason and its colors, for the app's word panel and for agents.
    A line also says how it is shown: scroll (what is asked: auto, jump... or None = plates), mode (what it does),
    suggest (what auto picks) and rushed (its words go by too fast to read at this size); around, break (the first word on
    the right of the figure, also when it is only what would be picked) and divider (the figure's name)."""
    look, lines, leads = _plan(s, song)
    scroll.plan(s, look, leads, *size)

    def hexc(c): return "#%02X%02X%02X" % looks.color(look, c)[:3]

    def recipe(role):
        return look.get("plates", {}).get(look["roles"].get(looks.base_role(look, role), {}).get("plate"), {})

    out = []
    for L in lines:
        sec = L.get("sec_info") or {}
        if L["kind"] == "lead":
            words = []
            for p in L["plan"]:
                rc = recipe(p["role"])
                fill = rc.get("fill", "pair"); tcol = (rc.get("text") or {}).get("color", "pair")
                bg = p["pair"][0] if fill == "pair" else fill
                fg = p["pair"][1] if tcol == "pair" else tcol
                words.append({"id": p["w"]["id"], "text": p["w"]["text"], "core": p["core"], "role": p["role"], "why": p["why"],
                              "bg": hexc(bg) if (rc.get("shape") or {}).get("kind", "rounded") != "none" else None,
                              "fg": hexc(fg), "dots": bool(rc.get("dots")) and bg not in ((rc.get("dots") or {}).get("skip_on") or [])})
            if L.get("scroll"):     # letters without plates
                for p, w in zip(L["plan"], words):
                    w.update(bg=None, dots=False, fg="#%02X%02X%02X" % scroll.letter_color(look, p, (s.get("words") or {}).get(w["id"]))[:3])
        else:
            rc = recipe(L["role"])
            fill = rc.get("fill", "pair")
            words = [{"id": L["id"], "text": L["text_clean"], "role": L["role"], "why": L["why"],
                      "bg": hexc(fill if fill != "pair" else "ink") if (rc.get("shape") or {}).get("kind", "rounded") != "none" else None,
                      "fg": hexc((rc.get("text") or {}).get("color", "cream")), "dots": bool(rc.get("dots"))}]
        out.append({"id": L["id"], "kind": L["kind"], "section": sec.get("name"), "section_kind": sec.get("kind"),
                    "n": sec.get("n"), "start": L["start"], "words": words,
                    **{k: L.get(k) for k in ("scroll", "mode", "suggest", "rushed")},
                    **({"around": around.on(L), "break": L["words"][L["break"]]["id"] if 0 < L["break"] < len(L["words"]) else None,
                        "divider": L["cfg"].get("divider", s.get("divider")) or None} if L["kind"] == "lead" else {})})
    idle = set(idle_rules(s, song))
    return {"lines": out, "rules": [{**r, "idle": i in idle} for i, r in enumerate(_cast_rules(s))], "look_roles": list(look.get("roles", {})),
            "known_roles": sorted(set(looks.CORE_ROLES) | set(looks.FALLBACK) | set(look.get("roles", {})))}


def word_options(s, song, word_id, out_dir, k=0.42):
    """What one word (or backing line) would look like in every role, with the exact color it would get there
    (the plan is recomputed per role), plus the color variants each role has (tiny "Aa" plates) for rules that
    change every form of the word. -> {"this": {role: {"path"}}, "every": {role: [{"path"}]}}"""
    import copy, hashlib
    os.makedirs(out_dir, exist_ok=True)
    look, _, _ = _plan(s, song)
    roles = sorted(set(looks.CORE_ROLES) | set(looks.FALLBACK) | set(look.get("roles", {})))
    this = {}
    for role in roles:
        s2 = copy.deepcopy(s)
        words = s2.setdefault("words", {})
        words[word_id] = dict(words.get(word_id) or {}, role=role)
        words[word_id].pop("hero", None)
        lk, lines, _ = _plan(s2, song)
        found = None
        for L in lines:
            if L["kind"] == "lead":
                for p in L["plan"]:
                    if p["w"]["id"] == word_id: found = (p["role"], p["w"]["text"], p["size"], p["pair"])
            elif L["id"] == word_id:
                found = (L["role"], L["text_clean"], looks.size_of(lk, L["role"]), None)
        if not found: continue
        r, text, size, pair = found
        img, _, _ = looks.plate(lk, r, text, max(8, round(size * k)), pair)
        path = os.path.join(out_dir, hashlib.sha1(json.dumps([word_id, role, text, pair, size, str(lk.get("palette"))]).encode()).hexdigest()[:12] + ".png")
        img.save(path)
        this[role] = {"path": path}
    every = {r: v["plates"] for r, v in role_samples(s, song, out_dir, k=0.3, text="Aa").items()}
    return {"this": this, "every": every}


def role_samples(s, song, out_dir, k=0.42, text=None):
    """Small sample plates for every role the project can use: one per color variant the look gives that role
    (the shared cycle, the role's own pairs, the soft pairs), drawn in the role's font, on a word the song really
    casts to that role. -> {role: {"base": role the look draws it like, "plates": [{"path", "bg", "fg"}]}}"""
    import hashlib
    look, lines, _ = _plan(s, song)
    first = {}
    for L in lines:
        if L["kind"] == "lead":
            for p in L["plan"]: first.setdefault(p["role"], p["w"]["text"].strip(",.!?;:"))
        else:
            first.setdefault(L["role"], L["text_clean"])
    roles = sorted(set(looks.CORE_ROLES) | set(looks.FALLBACK) | set(look.get("roles", {})) | set(first))
    os.makedirs(out_dir, exist_ok=True)
    out = {}
    for role in roles:
        base = looks.base_role(look, role)
        r = look["roles"][base]
        rc = look.get("plates", {}).get(r.get("plate"), {})
        uses_pair = rc.get("fill", "pair") == "pair" or (rc.get("text") or {}).get("color", "pair") == "pair"
        variants = [tuple(p) for p in (r.get("pairs") or looks.pairs(look))] if uses_pair else [None]
        if uses_pair and not r.get("pairs") and look.get("colors", {}).get("soft"):
            variants += [tuple(p) for p in looks.pairs(look, soft=True) if tuple(p) not in variants]
        word = text or first.get(role) or role.replace("_", " ").capitalize()
        if len(word) > 14: word = word[:13] + "…"
        plates = []
        for pair in variants:
            img, _, _ = looks.plate(look, role, word, max(8, round(looks.size_of(look, role) * k)), pair)
            h = hashlib.sha1(json.dumps([role, word, pair, str(look.get("palette")), str(r), str(rc)]).encode()).hexdigest()[:12]
            path = os.path.join(out_dir, f"{h}.png")
            img.save(path)
            fill = rc.get("fill", "pair"); tcol = (rc.get("text") or {}).get("color", "pair")
            bg = pair[0] if (fill == "pair" and pair) else fill
            fg = pair[1] if (tcol == "pair" and pair) else tcol
            plates.append({"path": path, "bg": "#%02X%02X%02X" % looks.color(look, bg)[:3],
                           "fg": "#%02X%02X%02X" % looks.color(look, fg)[:3]})
        out[role] = {"base": base, "word": word, "plates": plates, "own": role in look.get("roles", {})}
    return out


def _plan(s, song, warn=None):
    """Everything about the words that does not need pixels: lines in time order (with the song title added),
    each word's role, reason, size and color pair. build() draws from it; the app's word panel shows it."""
    look = _look(s)
    cycle, soft_pairs = looks.pairs(look), looks.pairs(look, soft=True)
    rules = _cast_rules(s)
    secs = _sections(song)
    stair = set(_core(h) for h in s.get("stair_words", []))
    sec_cfg = s.get("sections") or {}
    line_over = s.get("lines") or {}
    word_over = s.get("words") or {}
    kinds = {sec["name"]: sec["kind"] for sec in song.get("sections", [])}

    def cfg(kind, sec, line_id=None):
        name = (sec or {}).get("name")
        return around.pick(SECTION_DEFAULTS["default"], SECTION_DEFAULTS.get(kind), sec_cfg.get("default"), sec_cfg.get(kind),
                           *((sec_cfg.get(name) if name != kind else None, sec_cfg.get(f"{name} #{sec['n_name']}")) if name else ()),
                           line_over.get(line_id) if line_id else None)

    # lines with times
    lines = []
    for L in song.get("lines", []):
        ws = _clean_words(L.get("words", []))
        if not ws: continue
        lines.append(dict(L, words=ws, start=ws[0]["start_s"], end=ws[-1]["end_s"], sec=kinds.get(L.get("section"), "other"),
                          sec_info=_section_at(secs, L, ws[0]["start_s"])))
    t_cfg = s.get("title") or {}
    if t_cfg.get("text"):
        step = t_cfg.get("step", 0.7)
        row = t_cfg.get("row") or {}            # {outro: 960}: this title stands in one row at that height, not as a staircase
        spot = t_cfg.get("sticker_pos") or (1560, 900)      # one place, or {intro: [x, y], outro: [x, y]}
        for key in ("intro", "outro"):
            if key not in t_cfg: continue
            a, b = t_cfg[key]
            ws = [{"id": f"T{key}.W{i + 1}", "text": tx, "core": _core(tx), "start_s": a + i * step, "end_s": a + i * step + 0.4}
                  for i, tx in enumerate(t_cfg["text"].split())]
            lines.append({"id": f"T{key}", "kind": "lead", "words": ws, "start": a, "end": ws[-1]["end_s"], "sec": "title",
                          "out_fixed": b, "fade": key == "outro", "stair": key not in row, "row_y": row.get(key), "sec_info": {"name": "Title", "kind": "title"}})
            if t_cfg.get("sticker"):
                lines.append({"id": f"T{key}S", "kind": "backing", "text": t_cfg["sticker"], "words": ws[:1], "start": a + 2.2,
                              "end": a + 2.6, "sec": "title", "out_fixed": b - 0.3, "pos": (tuple(spot.get(key, (1560, 900)) if isinstance(spot, dict) else spot), 6), "big": True,
                              "fade": key == "outro", "sec_info": {"name": "Title", "kind": "title"}})
    lines.sort(key=lambda L: L["start"])
    leads = [L for L in lines if L["kind"] == "lead"]
    for i, L in enumerate(leads):
        nxt = leads[i + 1]["start"] if i + 1 < len(leads) else L["end"] + 2.8
        # `hold`: a line leaves at most this long after its last word starts (aligners stretch it over a solo)
        L["out"] = L.get("out_fixed", min(nxt, L["end"] + 2.8, L["words"][-1]["start_s"] + float(s.get("hold") or 1e9)))

    # colors: the look's shared cycle of [plate, text] pairs, given to words in time order; a role with its own
    # `pairs:` in the look cycles through those instead (e.g. every hero red)
    counters = {}
    def next_pair(role, soft):
        own = look["roles"].get(looks.base_role(look, role), {}).get("pairs")
        key, ps = (("role", role), own) if own else (("soft",) if soft else ("all",), soft_pairs if soft else cycle)
        i = counters.get(key, 0); counters[key] = i + 1
        return tuple(ps[i % len(ps)])

    for L in lines:
        if L["kind"] != "lead":
            text = (L.get("text") or " ".join(w["text"] for w in L["words"])).strip().strip("()")
            L["text_clean"] = text
            L["role"], L["why"] = role_of(rules, word_over, {"id": L["id"], "text": text}, L, L.get("sec_info"), "backing")
            continue
        c = cfg(L["sec"], L["sec_info"], L["id"]) if L["sec"] != "title" else _merge(
            SECTION_DEFAULTS["default"], {"exit": "knock"}, {"y": L["row_y"], "alt": 0} if L.get("row_y") else None)
        L["cfg"] = c
        L["break"] = around.find_break(L["words"], c.get("break"))
        cores = [w.get("core") or _core(w["text"]) for w in L["words"]]
        L["is_stair"] = is_stair = not around.on(L) and (L.get("stair") or stair and sum(1 for x in cores if x in stair) >= 2)
        k = c.get("size"); k = min(max(float(k), 0.05), 5.0) if isinstance(k, (int, float)) and not isinstance(k, bool) else 1.0
        plan = []
        for wi, w in enumerate(L["words"]):
            wo = word_over.get(w["id"], {})
            core = cores[wi]
            role, why = role_of(rules, word_over, w, L, L.get("sec_info"))
            if role == "body" and not wo and is_stair and (core in stair or L["sec"] == "title"):
                role, why = "hero", "staircase word"
            bg, fg = next_pair(role, c.get("soft"))
            bg, fg = wo.get("bg", bg), wo.get("fg", fg)
            plan.append({"w": w, "core": core, "role": role, "why": why, "hero": looks.is_kind_of(look, role, "hero"),
                         "size": looks.size_of(look, role, "small" if c.get("small") else None) if k == 1 else round(looks.size_of(look, role, "small" if c.get("small") else None) * k), "pair": (bg, fg)})
        L["plan"] = plan
    return look, lines, leads


def build(layer, s, scene):
    from .scene import Unit, Group
    song = scene.get("_song")
    if not song:
        scene.setdefault("_warnings", []).append("lyrics layer: the project has no song data (music: song:)")
        return []
    seed = s.get("seed", 1)
    look, lines, leads = _plan(s, song)
    W = scene["width"]
    units, bi = [], 0
    figures = scene.get("_figures") or {}
    scene.setdefault("_visits", {}).update({n: [(a + s.get("start", 0.0), b + s.get("start", 0.0)) for a, b in v] for n, v in around.visits(leads, s).items()})
    for n in around.names(s) - set(figures): scene.setdefault("_warnings", []).append(f"lyrics: the figure \"{n}\" is not among the layers next to it")
    # wings and a flying hawk compete: while a flight layer is on screen, winged plates keep their wings hidden
    birds = []
    if s.get("wings", "auto") != "always":
        from . import flight
        birds = [(a - s.get("start", 0.0), b - s.get("start", 0.0)) for a, b in flight.on_screen(scene)]

    giant = {id(L): lines_ for lines_ in scroll.plan(s, look, leads, W, scene["height"]) for L in lines_} \
        if any(scroll.mode_of(L["cfg"].get("scroll")) for L in leads) else {}
    at = s.get("start", 0.0)
    seen = [{**r, "from": r["from"] - at, "to": r["to"] - at, "at": at} for r in scene.get("_rooms") or []]
    for k, L in enumerate(leads):
        if id(L) in giant:
            if giant[id(L)][0] is L: units += scroll.build(s, look, giant[id(L)], W, scene["height"], seed)
            continue
        c = L["cfg"]
        is_stair = L["is_stair"]
        items = []
        for p in L["plan"]:
            w = p["w"]
            img, pv, (pw, ph) = looks.plate(look, p["role"], w["text"], p["size"], p["pair"])
            r = rng(seed, w["id"])
            items.append({"w": w, "img": img, "pv": pv, "pw": pw, "ph": ph, "hero": p["hero"], "core": p["core"], "role": p["role"],
                          "rot": r.uniform(-4, 4), "spin": r.uniform(-18, 18), "drop": r.uniform(0.0, 0.10)})
        # layout
        both = around.on(L)
        zone, until = (None, None) if both else zones.find(L, seen)
        if zone:
            zones.lay(look, L, items, zone); is_stair = False
            angle, cx, cy = 0, W / 2, 540
        elif both:
            around.lay(look, L, items, s, W, scene["height"], figures.get(str(c.get("divider", s.get("divider")))))
            angle, cx, cy = 0, W / 2, 540
        elif is_stair:
            steps = [it for it in items if it["hero"]] or items
            others = [it for it in items if it not in steps]
            x0, y0 = 330, (330 if others else 260); px = 230
            for j, it in enumerate(steps):
                it["x"], it["y"] = x0 + j * 330, y0 + j * 175; it["rot"] = [7, -3, 2][j % 3]
            for it in others:
                it["x"], it["y"] = px, 150; px += it["pw"] + 18
            angle, cx, cy = 0, W / 2, 540
        else:
            maxw = c.get("maxw", 1680)
            rows, row, rw = [], [], 0
            for it in items:
                if row and rw + it["pw"] + 16 > maxw: rows.append(row); row, rw = [], 0
                row.append(it); rw += it["pw"] + 16
            rows.append(row)
            if len(rows) > 1 and c.get("balance"):   # even rows instead of one lonely word on the last one
                total = sum(it["pw"] + 16 for it in items); share = total / len(rows); run, even = 0, [[] for _ in rows]
                for it in items:
                    even[min(int((run + it["pw"] / 2) / share), len(rows) - 1)].append(it); run += it["pw"] + 16
                rows = [r for r in even if r]
            rh = max(it["ph"] for it in items) + 20
            cy = c["y"] + (c.get("alt", 0) if k % 2 else -c.get("alt", 0))
            y = cy - rh * len(rows) / 2
            for r_i, row in enumerate(rows):
                tot = sum(it["pw"] for it in row) + 16 * (len(row) - 1)
                x = (W - tot) / 2 + ((r_i * 60 - 30) if c.get("angle") and len(rows) > 1 else 0)
                for it in row:
                    it["x"], it["y"] = x, y + (rh - it["ph"]) / 2; x += it["pw"] + 16
                y += rh
            angle, cx = c.get("angle", 0), W / 2
        group = Group((cx, cy), rest={"rot": angle}) if angle else None
        out = around.leaves(L) if both else L["out"] - 0.05
        ends = c["exit"] if not zone or c["exit"] != "knock" else "fall"       # nothing flies sideways over what is next to the zone
        gone = L["out"] + 1.4
        if zone and L["words"][-1]["start_s"] < until: gone = min(gone, until)     # with its slide, but no word is lost
        apart = both and "exit" not in ((s.get("lines") or {}).get(L["id"]) or {})
        landings, wings = [], []
        for idx, it in enumerate(items):
            w = it["w"]; t_in = w["start_s"] - 0.07
            anims, reactions = {}, []
            if is_stair and it["hero"]:
                anims["in"] = {"preset": "slam", "duration": 0.22, "params": {"dur": 0.22}}
                reactions.append((t_in + 0.22, "jolt", {"amp": 0.18, "decay": 10}))
                landings.append((t_in + 0.22, it))
            elif c.get("enter") == "fade_up":
                anims["in"] = {"preset": "fade_up", "duration": 0.6, "params": {"dur": 0.6}}
            else:
                anims["in"] = {"preset": "plate_pop", "duration": 0.8, "params": {"dur": 0.8, "spin": it["spin"]}}
            anims["idle"] = {}
            leaves = len(reactions)
            if L.get("fade"):
                reactions.append((out, "fade_out", {"time": 0.6}))
            elif apart:
                reactions.append((out, "part", {"side": it["side"]}))
            elif ends == "fall":
                reactions.append((out + it["drop"], "fall", {"spin": it["spin"] * 3}))
            elif ends == "float":
                reactions.append((out + 0.04 * idx, "float", {}))
            elif ends in presets.REACT and ends != "knock":
                reactions.append((out + 0.035 * idx, ends, c.get("exit_params") or {}))
            else:
                reactions.append((out + 0.035 * idx, "knock", c.get("exit_params") or {}))
            it["reactions"] = reactions
            sp = Sprite(it["img"], it["pv"], (it["x"] + it["pw"] / 2, it["y"] + it["ph"] / 2))
            u = Unit(sp, idx, anims, cues={"in": t_in, "show": t_in - 0.05, "gone": gone},
                     reactions=reactions, group=group, uid=w["id"])
            u.rest_rot = it["rot"]
            _tell(u, L, it["role"], bool(c.get("beat", True)), line=w is L["words"][0],
                  **({"out": reactions[leaves][0], "line_out": out} if gone > reactions[leaves][0] else {}))
            wing = looks.wing(look, it["role"], it["ph"])
            if both: wing = None    # it would cover the figure
            if wing and any(t_in < b and a < L["out"] + 0.6 for a, b in birds): wing = None   # 0.6 = its exit
            if wing:   # the plate, its wings and its motion become one group, so they stay together
                center = sp.pos
                body = Group(center, rest={"rot": it["rot"]}, fn=lambda t, ctx, u=u: layer.pushed(u, layer.state(u, t), t), parent=group)
                show = {k: u.cues[k] for k in ("show", "gone")}
                for side, img in ((1, wing[0]), (-1, wing[1])):
                    root = (img.width * (0.2 if side > 0 else 0.8), img.height * 0.55)
                    at = (center[0] + side * (it["pw"] / 2 - it["ph"] * 0.12), center[1] - it["ph"] * 0.1)
                    pre = {"in": {"preset": "wing_open", "duration": 0.9, "params": {"dur": 0.9, "side": side}},
                           "idle": {"preset": "wing_beat", "params": {"side": side}}, "out": {}}
                    tilt = Group(at, rest={"rot": side * wing[2]}, parent=body)
                    wings.append(_quiet(Unit(Sprite(img, root, at), idx, pre, cues=dict(show, **{"in": t_in}), group=tilt, uid=f"{w['id']}.wing{side:+d}")))
                u.rest_rot = 0
                plate = Unit(sp, idx, {"in": {}, "idle": {}, "out": {}}, cues=show, group=body, uid=w["id"])
                plate.role, plate.section, plate.bob, plate.carried = u.role, u.section, u.bob, True
                plate.marks = {**u.marks, "in": layer.coming(u).time - layer.start}
                units.append(plate); continue
            units.append(u)
        if wings: units[len(units) - len(items):len(units) - len(items)] = wings   # wings go behind the whole line
        # each landing shakes the plates that landed before it
        for t_land, it in landings:
            for t0, other in landings:
                if t0 < t_land: other["reactions"].append((t_land, "shake", {"amp": 14, "tilt": 3}))

    for L in lines:
        if L["kind"] == "lead": continue
        text, brole = L["text_clean"], L["role"]
        t0 = L["start"]; t_out = L.get("out_fixed", t0 + 2.4)
        big = looks.size_of(look, brole, "big" if L.get("big") else None)
        if _core(text).count("perfect") >= 3 or text.lower().count("perfect") >= 3:
            spots = [((360, 190), 8), ((960, 130), -5), ((1570, 200), -9)]
            for j, (pos, rot) in enumerate(spots):
                units.append(_badge("Perfect!", look, looks.size_of(look, "backing", "badge"), pos, rot, t0 + j * 0.28, t_out, f"{L['id']}.S{j}",
                                    L.get("fade"))); _tell(units[-1], L, "backing", True, out=t_out, line=j == 0, line_out=t_out)
            continue
        pos, rot = L.get("pos") or CORNERS[bi % 4]
        if not L.get("pos"): bi += 1
        units.append(_badge(text, look, big, pos, rot, t0, t_out, L["id"], L.get("fade"), brole)); _tell(units[-1], L, brole, True, out=t_out, line=True, line_out=t_out)

    # static tilt of each plate as its rest rotation (part of the layout, shown in the editor too)
    for u in units:
        if getattr(u, "rest_rot", 0):
            u.sprite = _Tilted(u.sprite, u.rest_rot)
    return units


def _tell(u, L, role, bob, **marks):
    """What effects have to know about a word."""
    sec = L.get("sec_info") or {}
    u.role, u.section, u.bob, u.marks = role, tuple(k for k in (L["sec"], sec.get("name")) if k), bob, marks


def _quiet(u): u.quiet = True; return u


def _badge(text, look, size, pos, rot, t_in, t_out, uid, fade, role="backing"):
    from .scene import Unit
    img, pv, _ = looks.plate(look, role, text, size)
    anims = {"in": {"preset": "sticker_pop", "duration": 0.6, "params": {"dur": 0.6}}, "idle": {}}
    reactions = [(t_out, "fade_out", {"time": 0.6})] if fade else []
    if not fade: anims["out"] = {"preset": "pop", "duration": 0.35, "easing": "linear"}
    u = Unit(Sprite(img, pv, pos), 0, anims, cues={"in": t_in, "out": t_out, "show": t_in - 0.05, "gone": t_out + 0.7},
             reactions=reactions, uid=uid)
    u.rest_rot = rot
    return u


class _Tilted(Sprite):
    """A sprite drawn turned by a fixed angle (its rest pose). Rotated on first use, so units that a
    preview range never shows cost nothing."""
    def __init__(self, sp, deg):
        self._sp, self._deg, self.pos = sp, deg, sp.pos
        self._img = self._pivot = None

    def _make(self):
        sp, deg = self._sp, self._deg
        w, h = sp.img.size
        img = sp.img.rotate(deg, resample=Image.BICUBIC, expand=True)
        # where the pivot lands after rotating about the image center
        a = math.radians(deg); cx, cy = w / 2, h / 2
        dx, dy = sp.pivot[0] - cx, sp.pivot[1] - cy
        rx, ry = dx * math.cos(a) + dy * math.sin(a), -dx * math.sin(a) + dy * math.cos(a)
        self._img, self._pivot = img, (img.width / 2 + rx, img.height / 2 + ry)

    @property
    def img(self):
        if self._img is None: self._make()
        return self._img

    @property
    def pivot(self):
        if self._pivot is None: self._make()
        return self._pivot
