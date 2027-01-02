"""The colors of a project by what they do, not by what they are: six roles that ribbons, stripes, bands, edges, shapes and texts can name.

    colors: {main: "#EE6B2D", bright: "#F3A92B", warm: "#E8567F", dark: "#5B2333", cool: "#2C8C8A", light: "#FFF6E2"}      # of the project
    layers:
    - {type: shape, size: [1080, 1920], color: cool}
    - {type: ribbon, ribbon: {colors: "light bright main warm dark"}}      # `main`, or a color of its own like "#FFAA00"

A change of `colors` changes everything that names a role. A slide can have `colors` too: they hold for the slide and what is in it, a role
it leaves out is that of the project. A role nobody gives is one of the usual set, so a name always means a color. The roles are those of
the lyric looks (motion/looks, `palette`) and of the drawn girls.
A drawing can take them, too: an element of an SVG says `data-color="main"`, or a mixture, `data-color="dark 45 light"`, 45 % of the one in the other (`data-stroke` for
its line). `fill` beside it is what other programs show. An svg layer may have `colors` of its own: only this thing changes.
The names are replaced before the scene is built, the rest of the engine only ever sees colors."""
import re

USUAL = {"main": "#EE6B2D", "bright": "#F3A92B", "warm": "#E8567F", "dark": "#5B2333", "cool": "#2C8C8A", "light": "#FFF6E2"}
ROLES = list(USUAL)
SETS = {"sunset": USUAL}      # ready ones, the same as those of the girls and the ribbons of web pages
SETS.update({n: dict(zip(ROLES, c.split())) for n, c in {
    "sea": "#1F7FA8 #7CC9C3 #F2A65A #17324F #E4586A #FBF3DF", "berries": "#C22E5B #F29CB2 #8E4A9E #3B1B3F #F2B134 #FFF1EA", "garden": "#4E8B4A #F2C53D #E9785B #24402F #8CB9D6 #FDF6E0",
    "night": "#5A4FCF #F25F9C #F9B24E #1E1B45 #35B6C4 #F4EEFF", "coffee": "#A9643A #E3B47C #D9825B #3E2723 #7B8F6A #FAEFDC",
    "candy": "#F2709C #FFD65C #FF8466 #3F5BD0 #2CBFBF #FFFCF6", "postcard": "#E5484D #FFC94D #F59A6B #2A4596 #45B4D0 #FFFBF4", "summer": "#FF6F61 #FFD24A #FF9E6B #2A62B8 #22BFC6 #FFFBF2"}.items()})
KEYS = {"color", "colors", "gradient", "paper", "fg", "bg", "preview_bg", "middle", "second", "leaf", "leak_color", "tint_color", "border_color"}      # settings that are colors (tests/test_ribbon.py holds them against the lists of the engine)
OWN = {"layers", "shared", "text", "script", "music", "tracks", "name", "styled"}      # not looked into: what is in a slide gets its colors there
_ROLE = re.compile(r"(?<![\w#-])(" + "|".join(ROLES) + r")(?![\w-])")


def of(spec, around=None):
    """The six colors of a project or a slide."""
    given = spec.get("colors"); own = {k: v for k, v in given.items() if k in USUAL and isinstance(v, str) and v not in USUAL} if isinstance(given, dict) else {}
    return {**(around or USUAL), **own}


def named(v, colors):
    """A color, a list of colors or several in one line, without names."""
    if isinstance(v, str): return _ROLE.sub(lambda m: colors[m[1]], v)
    return [named(x, colors) if isinstance(x, (str, list)) else x for x in v] if isinstance(v, list) else v


def painted(d, colors):
    """The settings `d` with colors instead of roles; what has none is given back as it is."""
    if isinstance(d, list):
        out = [painted(x, colors) for x in d]; return d if all(a is b for a, b in zip(out, d)) else out
    if not isinstance(d, dict): return d
    new = {}
    for k, v in d.items():
        if k in OWN or str(k).startswith("_"): continue
        if isinstance(v, dict): x = {n: named(c, colors) for n, c in v.items()} if k == "palette" else v if k == "colors" else painted(v, colors)
        elif k in KEYS: x = named(v, colors)
        else: x = painted(v, colors)
        if x is not v and x != v: new[k] = x
    return {**d, **new} if new else d


def mixed(v, colors):
    """`main`, `#AABBCC` or `dark 45 light` as a color; None when it is neither."""
    w = str(v).split(); ends = [colors.get(x, x) for x in (w[:1] + w[2:])]
    if len(w) not in (1, 3) or not all(re.fullmatch(r"#[0-9A-Fa-f]{6}", x) for x in ends): return None
    if len(w) == 1: return ends[0]
    try: k = min(max(float(w[1]) / 100, 0), 1)
    except ValueError: return None
    a, b = ([int(c[i:i + 2], 16) for i in (1, 3, 5)] for c in ends); return "#" + "".join(f"{round(x * k + y * (1 - k)):02X}" for x, y in zip(a, b))


def layer(l, colors):
    if l.get("type") == "svg": return painted({**l, "colors": of(l, colors)}, colors)      # the drawing asks for them by name (motion/svg.py)
    return painted(l, of(l, colors) if l.get("type") == "slide" else colors)
