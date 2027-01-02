"""Everything that comes with the program still works: the ready templates (motion/templates) and the ready pages (motion/pages). Run: .venv/bin/python tests/test_ready.py
(about a minute; with a word, `test_ready.py Paper`, only those with it in their name)

They are a part of the program, so whoever changes the form of a scene, a setting or the engine brings them along in the same change, and this says what was forgotten.
It finds them by itself, a new one needs nothing here: every template is put into a project, by beats and on a line of a song, in each of its styles, every place filled;
of every page each option of each setting is shown once. All of it has to pass the check without a word, to be drawn without a remark, and to leave the folder of the program as it was."""
import concurrent.futures as cf, glob, hashlib, json, multiprocessing, os, shutil, sys, tempfile
T = os.environ.setdefault("WEMOTION_TEST_READY", tempfile.mkdtemp()); sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); os.environ["WEMOTION_LOOKS"] = os.path.join(T, "Looks")
os.environ.setdefault("WEMOTION_CACHE", os.path.join(tempfile.gettempdir(), "wemotion-test-ready"))
import numpy as np
from PIL import Image, ImageDraw
from motion import check, page, palette, templates
DRAWINGS = os.path.join(os.path.dirname(templates.BUILTIN), "drawings")
from motion.agent import Work
from motion.scene import Scene

bad = []
def ok(name, cond, more=""):
    print(("ok   " if cond else "FAIL ") + name, more if not cond else "", flush=True)
    if not cond: bad.append(name)


def state():
    """What lies in the folders of the program, without the clips that pages leave behind."""
    return {p: hashlib.sha1(open(p, "rb").read()).hexdigest() for f in (templates.BUILTIN, page.PAGES, DRAWINGS) for p in glob.glob(os.path.join(f, "**"), recursive=True) if os.path.isfile(p) and f"{os.sep}clips{os.sep}" not in p and "__pycache__" not in p}


def figure(d):
    im = Image.new("RGBA", (1920, 1080)); g = ImageDraw.Draw(im); g.ellipse((840, 60, 1080, 300), fill="#E0A080"); g.rounded_rectangle((780, 280, 1140, 1079), 80, fill="#CC5533"); im.save(os.path.join(d, "who.png")); return "who.png"


def project(d, size):
    """A folder with a song: 120 beats a minute, one line from 4 s on."""
    os.makedirs(os.path.join(d, "music")); ws = [{"text": w, "start_s": 4 + i * 0.5, "end_s": 4.4 + i * 0.5} for i, w in enumerate("I am the wild card tonight".split())]
    with open(os.path.join(d, "music/song.json"), "w") as f: json.dump({"title": "Wild Card", "lines": [{"text": "I am the wild card tonight", "kind": "lead", "start_s": 4, "end_s": ws[-1]["end_s"], "words": ws}], "sections": []}, f)
    with open(os.path.join(d, "music/beats.json"), "w") as f: json.dump({"beat_s": [i * 0.5 for i in range(80)], "downbeat_s": []}, f)
    return {"width": size[0], "height": size[1], "fps": 12, "duration": 24, "music": {"song": "music/song.json", "beats": "music/beats.json"}, "layers": []}


def drawn(spec, folder, at):
    """(what is wrong, the frames)"""
    wrong = [f"{x['level']}: {x.get('where', '')} {x.get('text', x)}" for x in check.check(spec, folder)]; s = Scene(spec, folder); pics = [np.asarray(s.render(t, scale=0.2)).astype(int) for t in at]
    return wrong + list(s.warnings), pics


def one_template(t, style, line, colors=None):
    d = tempfile.mkdtemp(dir=T); spec = project(d, t["size"]); who = figure(d); files = {n: who for n in t["places"]}
    l, styles, say = Work().use_template(spec, d, t["name"], files=files, **({"line": "I am the wild card tonight"} if line else {"start": 2.0}), **({"style": style} if style else {}), **({"colors": colors} if colors else {}))
    spec.update(layers=[l], styles=styles); a = l["start"]; wrong, pics = drawn(spec, d, [a + l["duration"] * k for k in (0.3, 0.6, 0.85)]); wrong += [x for x in say if "empty" in x]
    if '"template"' in json.dumps(l): wrong.append("`template` is still in the slide")
    if "../" in json.dumps(l): wrong.append("it points back into the program")
    if max(p[..., 3].max() for p in pics) < 200 or max(p[..., :3].std() for p in pics) < 4: wrong.append("nothing is to be seen")
    return wrong


def looks(a):
    """Sets of values with every option of every choice, both ends of every number and both sides of every switch: as few as there are options, for each value of the control that the others hang on."""
    hubs = [c for c in a["controls"] if c["kind"] == "choice" and any(c["id"] in x.get("when", {}) for x in a["controls"]) and c.get("when") is None]; sets = [{}]
    for h in hubs: sets = [{**s, h["id"]: o} for s in sets for o in h["options"]]
    def of(c): return {"choice": c.get("options"), "check": [True, False], "number": [c.get("min"), c.get("max")], "color": ["#3366CC"], "text": ["Word"]}[c["kind"]]
    for s in sets:
        rest = [c for c in a["controls"] if c["id"] not in s and not page.unused(a, {**s, c["id"]: c["value"]})]
        for i in range(max([len(of(c)) for c in rest] or [1])): v = {**s, **{c["id"]: of(c)[i % len(of(c))] for c in rest}}; yield {k: x for k, x in v.items() if k not in page.unused(a, v)}


def one_look(src, v):
    """A very short clip of the page, in a folder of its own. What is wrong, and the picture."""
    d = tempfile.mkdtemp(dir=T); f = os.path.join(d, "page"); shutil.copytree(src, f, ignore=shutil.ignore_patterns("clips"))
    with open(os.path.join(f, "asset.json")) as o: a = json.load(o)
    a["duration"] = 0.25; a.pop("beats", None)
    with open(os.path.join(f, "asset.json"), "w") as o: json.dump(a, o)
    W, H = a["size"]; spec = {"width": W, "height": H, "fps": 8, "duration": 0.25, "layers": [{"type": "video", "name": "Page", "page": {"folder": f, "values": v}, "width": W, "position": [W / 2, H / 2], "end": "hold"}]}
    wrong, (p,) = drawn(spec, d, [0.1]); shutil.rmtree(d)
    return wrong + ([] if p[..., 3].max() > 200 else ["nothing is to be seen"])


def run(j):
    try: return j[0](*j[1:])
    except Exception as e: return [f"{type(e).__name__}: {e}"]


if __name__ == "__main__":
    before = state()

    # --- whose they are
    every = {t["name"]: t for t in templates.listing()}; here = sorted(n for n in os.listdir(templates.BUILTIN) if not n.startswith("."))
    ok("every ready template can be read and is marked as ready", sorted(every) == here and all(t["ready"] for t in every.values()), (sorted(every), here))
    for n, t in every.items(): ok(f"{n}: says what it is, when it suits, and has its pictures", t["about"] and t["suits"] and t["timed"] and t["thumb"] and (not t["styles"] or t["style"] in t["thumbs"]), t)
    for n in here:
        theirs = os.path.join(templates.user_dir(), n); os.makedirs(theirs); open(os.path.join(theirs, "scene.yaml"), "w").write("layers: [{type: slide, name: X, duration: 1, layers: []}]")
    got = {t["name"]: t["ready"] for t in templates.listing()}
    ok("one of the person's with the same name does not stand in its way, both are there", all(got.get(n) is True and got.get(f"{n}, mine") is False for n in here), got)
    shutil.rmtree(templates.user_dir())
    for n in here:
        to = os.path.join(templates.user_dir(), f"{n}, mine"); templates.own(n, to)
        with open(os.path.join(to, "scene.yaml")) as f: said = f.read()
        ok(f"{n}: a copy of it stands on its own", "../" not in said and templates.read(f"{n}, mine") and not [x for x in check.check(templates.read(f"{n}, mine")[0], to) if x["level"] == "error"])
    shutil.rmtree(templates.user_dir())

    # --- each of them in use, several at a time
    jobs = {f"{n}, {style or 'as it is'}, {'on a line' if line else 'by beats'}": (one_template, t, style, line) for n, t in every.items() for style in (t["styles"] or [None]) for line in (False, True)}
    jobs.update({f"{n}, colors {c}": (one_template, t, None, False, c) for n, t in every.items() if t["colors"] for c in ("project", *palette.SETS)})
    for n, t in every.items():
        if t["colors"]: ok(f"{n}: has a picture in every set of colors, and its own are one of them", set(t["color_thumbs"]) == set(palette.SETS) and t["colors"] in palette.SETS.values())
    named = {os.path.basename(l["src"]) for n in here for l in templates.read(n)[1]["layers"] if str(l.get("src", "")).startswith("../")}
    lies = {os.path.basename(p) for p in glob.glob(os.path.join(DRAWINGS, "*", "*.svg"))}; ok("every drawing of the program is used, and none is missing", named == lies, named ^ lies)
    for n, home in page.ready().items():
        said, pics = page.about(n); ok(f"{n}: the page says what it is and has pictures", len(said) > 300 and pics and "{folder}" not in said)
        src = next(os.path.dirname(p) for p in glob.glob(os.path.join(glob.escape(home), "*", "asset.json")))
        for i, v in enumerate(looks(page.asset(src))): jobs[f"{n} {i + 1}, " + ", ".join(str(x) for x in list(v.values())[:4])] = (one_look, src, v)
    if sys.argv[1:]: jobs = {n: j for n, j in jobs.items() if sys.argv[1].lower() in n.lower()}
    with cf.ProcessPoolExecutor(6, mp_context=multiprocessing.get_context("spawn")) as pool:
        for name, wrong in zip(jobs, pool.map(run, jobs.values())): ok(name, not wrong, wrong)
    ok("the folders of the program are as they were", state() == before)
    print(f"\n{len(bad)} of them do not work: " + "; ".join(bad) if bad else f"\nAll that comes with the program works: {len(every)} templates, {len(page.ready())} pages"); shutil.rmtree(T, ignore_errors=True); sys.exit(bool(bad))
