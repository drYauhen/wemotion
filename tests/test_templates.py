"""Roles, styles and templates: python tests/test_templates.py"""
import copy, json, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.environ["WEMOTION_LOOKS"] = os.path.join(tempfile.mkdtemp(), "Looks")
from PIL import Image, ImageDraw
from motion import check, restyle, templates
from motion.agent import Say, Work
from motion.scene import Scene

T = tempfile.mkdtemp(); os.makedirs(os.path.join(T, "music"))


def ok(name, cond, more=""):
    print(("ok   " if cond else "FAIL ") + name, more if not cond else "")
    if not cond: ok.bad = True
ok.bad = False


def song():
    lines, t = [], 10.0
    for text, kind in (("I am the wild card", "lead"), ("oh yes", "backing"), ("Come and get me, tonight", "lead"), ("I am the wild card", "lead")):
        ws = [{"text": w, "start_s": round(t + i * 0.4, 3), "end_s": round(t + i * 0.4 + 0.35, 3)} for i, w in enumerate(text.split())]
        lines.append({"text": text, "kind": kind, "start_s": ws[0]["start_s"], "end_s": ws[-1]["end_s"], "words": ws}); t = ws[-1]["end_s"] + 0.2
    with open(os.path.join(T, "music/song.json"), "w") as f: json.dump({"lines": lines, "sections": []}, f)
    with open(os.path.join(T, "music/beats.json"), "w") as f: json.dump({"beat_s": [round(i * 0.5, 3) for i in range(120)], "downbeat_s": []}, f)
    return {"song": "music/song.json", "beats": "music/beats.json"}


def girl(name, top):
    """A figure on nothing: its head is cut off when top is 0."""
    im = Image.new("RGBA", (600, 1000)); d = ImageDraw.Draw(im); d.rounded_rectangle((200, top - 60 if top == 0 else top, 400, 999), 60, fill="#CC5533"); p = os.path.join(T, name); im.save(p); return p


def scene(**k): return {"width": 1080, "height": 1920, "fps": 30, "duration": 40, "music": song(), "layers": [], **k}


def named(l, n): return next(x for x in l["layers"] if x.get("name") == n)


whole, cut = girl("whole.png", 100), girl("cut.png", 0); keep = lambda p: p

# --- the title of the song
T0 = scene(); made, _, _ = templates.make("Song Title", T0, T, keep, start=1.0, text="Sunny | Afternoon"); w = named(made, "Title")
ok("a title takes the text that is asked for, as large as its place", w["text"].split() == ["Sunny", "Afternoon"] and 100 < w["size"] <= 330 and "template" not in w and "place" not in w, w)
ok("the badge comes later", named(made, "Badge")["start"] > 1 and named(made, "Badge")["pin"])
with open(os.path.join(T, "music/song.json")) as f: so = json.load(f)
with open(os.path.join(T, "music/song.json"), "w") as f: json.dump({**so, "title": "Wild Card"}, f)
made, _, _ = templates.make("Song Title", T0, T, keep, start=1.0); ok("without a text the title of the song", named(made, "Title")["text"].split() == ["Wild", "Card"])
T0["layers"] = [made]; ok("it passes the check", not [x for x in check.check(T0, T) if x["level"] == "error"], check.check(T0, T))
made, _, _ = templates.make("Song Title", {"width": 1080, "height": 1920, "duration": 10, "layers": []}, T, keep); ok("without a song its own words", named(made, "Title")["text"].split() == ["Song", "Title"])

# --- scenery: drawings of the program that take the colors of their slide
import numpy as np
from motion import palette
P0 = {"width": 1920, "height": 1080, "fps": 12, "duration": 9, "layers": []}; D = os.path.join(T, "place"); os.makedirs(D)
def place(**k): return Work().use_template(P0, D, "London", start=0, **k)[0]
def seen(l, t=1.0, **own):
    l = copy.deepcopy(l); l["layers"] = [x for x in l["layers"] if x["name"] != "People"]
    for n, c in own.items(): next(x for x in l["layers"] if x["name"].replace(" ", "") == n)["colors"] = c
    return np.asarray(Scene({**P0, "layers": [l]}, D).render(t, scale=0.2).convert("RGB")).astype(int)
l = place(); ok("its drawings come into the project, each once", all(x["src"].startswith("assets/") and os.path.isfile(os.path.join(D, x["src"])) for x in l["layers"] if x["type"] == "svg") and len(os.listdir(os.path.join(D, "assets"))) == len({x["src"] for x in l["layers"] if x["type"] == "svg"}))
ok("it has colors of its own", l["colors"] == palette.SETS["postcard"]); ok("or a ready set", place(colors="night")["colors"] == palette.SETS["night"]); ok("or those of the project", "colors" not in place(colors="project"))
ok("or some that are given, the rest stays", place(colors={"main": "#123456"})["colors"] == {**palette.SETS["postcard"], "main": "#123456"})
for c in ("nigth", {"mian": "#123456"}, {"main": "blue"}):
    try: place(colors=c); ok(f"{c} is refused", False)
    except Say: ok(f"{c} is refused", True)
a = seen(l); b = seen({**l, "colors": palette.SETS["berries"]}); c = seen(l, Phonebox={"main": "#00FF00"}); box = (slice(96, 190), slice(9, 42))
ok("the colors of the slide paint all of it", (abs(a - b).sum(2) > 30).mean() > 0.6); ok("colors of one thing only this thing", (abs(a - c).sum(2) > 30)[box].mean() > 0.3 and (abs(a - c).sum(2) > 30).mean() < 0.06)
ok("a mixture", palette.mixed("dark 25 light", {"dark": "#000000", "light": "#FFFFFF"}) == "#BFBFBF" and palette.mixed("main", {"main": "#ABCDEF"}) == "#ABCDEF" and palette.mixed("puce", {}) is None)
bad = {**P0, "layers": [{**l, "layers": [{**l["layers"][0], "colors": {"main": "no color"}}]}]}; ok("the check knows colors of a drawing", any("colors" in str(x.get("where")) + x["text"] for x in check.check(bad, D) if x["level"] == "error"), check.check(bad, D))

# --- styles
spec = scene(layers=[{"type": "slide", "name": "S", "start": 0, "duration": 4, "layers": [
    {"type": "shape", "name": "Wall", "role": "background", "size": [1080, 1920], "color": "#123456"},
    {"type": "ribbon", "name": "Floor", "role": "floor", "ribbon": {"width": 215, "swing": 0.3}},
    {"type": "shape", "name": "Wheel", "role": "ornament", "shape": "ellipse", "size": [800, 800], "edge": {"kind": "bands", "params": {"stands": "turning"}}},
    {"type": "text", "name": "W", "role": "word", "text": "GO", "size": 300},
    {"type": "shape", "name": "Mine", "size": [100, 100], "color": "#ABCDEF"},
    {"type": "shape", "name": "Shut", "role": "background", "locked": True, "size": [10, 10], "color": "#000000"}]}])
s = spec["layers"][0]; r = restyle.restyle(spec, s, "Color Bands")
ok("every role is dressed", r["changed"] == 4 and r["locked"] == 1 and s["style"] == "Color Bands", r)
ok("no role, no change; locked stays", named(s, "Mine")["color"] == "#ABCDEF" and named(s, "Shut")["color"] == "#000000")
ok("a floor keeps its width and its motion", named(s, "Floor")["ribbon"]["width"] == 215 and named(s, "Floor")["ribbon"]["swing"] == 0.3 and "warm" in named(s, "Floor")["ribbon"]["colors"])
ok("an edge keeps its motion", named(s, "Wheel")["edge"]["params"]["stands"] == "turning" and named(s, "Wheel")["edge"]["params"]["width"] == 448)
ok("a part of the size becomes px", named(s, "W")["stroke"]["width"] == 21)
first = copy.deepcopy(s); restyle.restyle(spec, s, "Thin Line")
ok("nothing of the old style is left", "gradient" not in named(s, "W") and "gradient_bands" not in named(s, "W") and "pieces" not in named(s, "Wheel")["edge"]["params"])
restyle.restyle(spec, s, "Color Bands"); ok("there and back is the same", s == first)
named(s, "W")["font"] = "Anton"; named(s, "Wall")["color"] = "#FF0000"; named(s, "Wheel")["edge"]["params"]["speed"] = 2
r = restyle.restyle(spec, s, "Thin Line")
ok("what was changed by hand stays", named(s, "W")["font"] == "Anton" and named(s, "Wall")["color"] == "#FF0000" and named(s, "W")["color"] == "main", s)
ok("and it is said", r["kept"] == [["Wall", ["fill"]], ["W", ["font"]]], r["kept"])
r = restyle.restyle(spec, s, "Color Bands"); ok("also the next time", len(r["kept"]) == 2)
restyle.restyle(spec, s, "Thin Line", over=True); ok("over changes it", named(s, "W")["font"] == "Titan One" and named(s, "Wall")["color"] == "light")
own = restyle.user_dir(); os.makedirs(own)
with open(os.path.join(own, "Mine.yaml"), "w") as f: f.write("name: Mine\nroles: {background: {color: warm}}\n")
restyle.restyle(spec, s, "Mine"); ok("a role the style does not know is plain", named(s, "Wall")["color"] == "warm" and named(s, "Floor")["ribbon"]["colors"] == "dark" and "edge" not in named(s, "Wheel"))
try: restyle.restyle(spec, s, "Nope"); ok("an unknown style is said", False)
except ValueError as e: ok("an unknown style is said", "Thin Line" in str(e))
for st in restyle.files():
    x = copy.deepcopy(spec); restyle.restyle(x, x["layers"][0], st, over=True); bad = check.check(x, T); ok(f"{st} is in order", not [b for b in bad if b["level"] == "error"], bad); Scene(x, T).render(1.0, scale=0.2)
bad = check.check(scene(layers=[{"type": "shape", "role": "flor", "size": [9, 9]}], style="Nope"), T); ok("the check knows roles and styles", len([b for b in bad if b["level"] == "error"]) == 2, bad)
try: Work().restyle(scene(layers=[{"type": "shape", "size": [9, 9]}]), [], "Thin Line"); ok("nothing with a role", False)
except Say as e: ok("nothing with a role", "role" in str(e))

# --- templates
def make(**k): return templates.make("Go", scene(**k.pop("scene", {})), T, keep, **k)
l, _, say = make(line="I am the wild card", files={"Heroine": whole})
ok("it stands on its line", abs(l["start"] - 9.96) < 1e-6 and l["pin"]["start"]["word"] == "I" and l["pin"]["end"]["line"] == "Come and get me, tonight", l.get("pin"))
ok("the friends come with the third and fourth word", abs(named(l, "Friend, left")["start"] - 0.8) < 1e-6 and named(l, "Friend, left")["pin"]["start"]["word"] == "the" and named(l, "Friend, right")["pin"]["start"]["word"] == "wild")
said = [x for x in l["layers"] if x["name"].startswith("Words")]; ok("every word once", " ".join(x["text"] for x in said).replace("\n", " ") == "I AM THE WILD CARD", [x["text"] for x in said])
ok("one after another", all(abs(a["start"] + a["duration"] - b["start"]) < 2e-3 for a, b in zip(said, said[1:])))
ok("nothing of the template is left", "template" not in json.dumps(l) and any("Friend" in x for x in say), say)
sc = scene(); sc["layers"] = [l]; bad = check.check(sc, T); ok("in order", not [b for b in bad if b["level"] == "error"], bad)
built = Scene(sc, T); ok("the ties hold", not [w for w in built.warnings if "mark" in w], built.warnings); built.render(11, scale=0.2)
h = named(l, "Heroine"); foot = h["position"][1] + h["width"] * 1000 / 600 / 2; ok("the figure fills the height of its place", abs(h["width"] * 1000 / 600 * 0.9 - 1300) < 12 and abs(foot - 1750) < 12, (h["width"], foot))
y = said[0]["position"][1]; l2, _, say = make(line="I am the wild card", files={"Heroine": cut}); y2 = named(l2, "Words 1")["position"][1]; ok("a cut head is covered by the words", y == 300 and y2 > 420 and any("cut" in x for x in say), (y, y2))
l3, _, _ = make(line="I am the wild card", near=13); ok("the same line, sung later", l3["start"] > 13 and l3["pin"]["start"]["n"] == 2, l3["pin"]); sc["layers"] = [l3]; ok("and its ties are the later ones", abs(Scene(sc, T).slide_times()[0][0] - l3["start"]) < 0.01 if Scene(sc, T).slide_times() else True)
l4, _, _ = make(line="I am the wild card", to_line="Come and get me, tonight"); ok("two lines", "TONIGHT" in " ".join(x.get("text", "") for x in l4["layers"]))
l5, _, _ = make(start=3.0, text="GO | GO | GIRL!"); ok("by beats", l5["pin"] == {"start": {"beat": 7}, "end": {"beat": 15}} and named(l5, "Friend, left")["pin"]["start"] == {"beat": 9} and named(l5, "Words 3")["text"] == "GIRL!", l5)
l6, _, _ = make(start=1, scene={"music": None}); ok("without a song by half seconds", l6["duration"] == 4 and named(l6, "Friend, left")["start"] == 1 and "pin" not in named(l6, "Friend, left"))
l7, _, say = templates.make("Go", {**scene(), "width": 1920, "height": 1080}, T, keep, start=0); ok("another format: whole and said", l7["size"] == [1080, 1920] and l7["scale"] == 0.562 and "1080x1920" in say[0], say)
for bad_ in ({"line": "never sung"}, {"start": 0, "files": {"Nobody": whole}}):
    try: make(**bad_); ok("a mistake is said", False)
    except ValueError as e: ok("a mistake is said", True)
t = next(t for t in templates.listing() if t["name"] == "Go"); ok("the list says what an agent needs", t["about"] and t["suits"] and t["places"] == ["Heroine", "Friend, left", "Friend, right"] and set(t["styles"]) >= {"Color Bands", "Thin Line"} and t["words"], t)

# a slide somebody saved in the app: it has roles, but no timing of its own
import yaml
mine = {"type": "slide", "name": "Mine", "duration": 3, "layers": [{"type": "shape", "name": "Wall", "role": "background", "size": [1080, 1920], "color": "#123456"}, {"type": "text", "name": "Late", "text": "A", "start": 1}]}
os.makedirs(os.path.join(templates.user_dir(), "Mine")); yaml.safe_dump({"width": 1080, "height": 1920, "layers": [mine]}, open(os.path.join(templates.user_dir(), "Mine", "scene.yaml"), "w"))
ok("a saved slide has no timing", [x["timed"] for x in templates.listing() if x["name"] in ("Go", "Mine")] == [True, False])
around = {"width": 1080, "height": 1920, "duration": 40, "music": song(), "layers": []}
l, _, _ = templates.make("Mine", around, T, lambda p: p, start=2)
ok("it keeps its length, its times and its look", (l["start"], l["duration"], l["layers"][0]["color"], l["layers"][1]["start"], l.get("style"), l.get("pin")) == (2.0, 3.0, "#123456", 1, None, None), l)
l, _, _ = templates.make("Mine", around, T, lambda p: p, line="Come and get me, tonight", style="Thin Line")
ok("on a line it begins with it and keeps its length", l["duration"] == 3.0 and set(l["pin"]) == {"start"} and l["layers"][0]["color"] == "light", l)

sys.exit(ok.bad)
