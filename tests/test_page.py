"""Web pages as clips. Run: .venv/bin/python tests/test_page.py"""
import json, os, sys, tempfile
os.environ["WEMOTION_CACHE"] = os.environ.get("WEMOTION_CACHE") or os.path.join(tempfile.gettempdir(), "wemotion-test-page")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np
from motion import check, page
from motion.scene import Scene

D = tempfile.mkdtemp(); F = os.path.join(D, "assets", "box"); os.makedirs(F)
A = {"size": [320, 180], "duration": 1, "transparent": True, "controls": [{"id": "tint", "name": "Tint", "kind": "color", "value": "#FF0000"}, {"id": "wide", "name": "Width", "kind": "number", "value": 40, "min": 10, "max": 100},
                                                                       {"id": "word", "name": "Word", "kind": "text", "value": ""}]}
CSS = """<!DOCTYPE html><style>body{margin:0;background:transparent}div{position:absolute;top:60px;left:0;height:60px;width:calc(var(--wide)*1px);background:var(--tint);animation:go 1s linear both}
@keyframes go{to{transform:translateX(200px)}}</style><div data-control="word"></div>"""


def write(html, folder=F, **more):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "asset.json"), "w") as f: json.dump({**A, **more}, f)
    with open(os.path.join(folder, "index.html"), "w") as f: f.write(html)
write(CSS)


def layer(folder="assets/box", **v): return {"type": "video", "page": {"folder": folder, "values": v}, "width": 320, "position": [160, 90], "end": "hold"}
def scene(l): return Scene({"width": 320, "height": 180, "fps": 20, "duration": 1, "layers": [l]}, D)
def shot(l, t):
    s = scene(l); im = np.asarray(s.render(t + 0.001)).astype(int); assert not s.warnings, s.warnings; return im


def test_moments_and_values():
    a = shot(layer(), 0.5)      # 100 px to the right
    assert abs(a[90, 120] - (255, 0, 0, 255)).max() < 8 and a[90, 90, 3] == 0 and a[90, 150, 3] == 0 and a[20, 120, 3] == 0
    a = shot(layer(tint="#00FF00", wide=90), 0.5); assert abs(a[90, 170] - (0, 255, 0, 255)).max() < 8
    assert len(page._clips(os.path.join(F, "clips"))) == 2


def test_the_same_page_has_the_same_clip():
    p, there, _ = page.clip(F, {}, 20, make=False); assert there and page.clip(F, {"wide": 40}, 20, make=False)[0] == p
    assert not page.clip(F, {"wide": 41}, 20, make=False)[1] and not page.clip(F, {}, 25, make=False)[1]
    import shutil; to = os.path.join(D, "assets", "copy"); shutil.copytree(F, to); assert os.path.basename(page.clip(to, {}, 20, make=False)[0]) == os.path.basename(p)
    write(CSS.replace("200px", "100px"), to); assert not page.clip(to, {}, 20, make=False)[1]


def test_own_clock_and_chance():
    to = os.path.join(D, "assets", "clock")
    write("""<!DOCTYPE html><style>body{margin:0;background:transparent}canvas{display:block}</style><canvas id=c width=320 height=180></canvas><script>const x=c.getContext("2d");let n=0,last=performance.now();setInterval(()=>n++,100);
const r=Math.random();function f(t){x.clearRect(0,0,320,180);x.fillStyle="#fff";x.fillRect(0,0,n*20,90);x.fillRect(0,90,r*320,90);requestAnimationFrame(f)}requestAnimationFrame(f)</script>""", to)
    a, b = shot(layer("assets/clock"), 0.55), None; assert a[40, 90, 3] == 255 and a[40, 110, 3] == 0
    p = page.clip(to, {}, 20)[0]; os.remove(p); b = shot(layer("assets/clock"), 0.55); assert (a == b).all()


def test_what_the_view_leaves_out_and_what_breaks():
    to = os.path.join(D, "assets", "deep"); write('<!DOCTYPE html><div style="perspective:300px"><p style="transform:rotateY(40deg)">A</p></div>', to)
    for _ in range(2): s = scene(layer("assets/deep"))      # it is still known when the clip is there
    assert any("flat" in w for w in s.warnings), s.warnings
    to = os.path.join(D, "assets", "bad"); write("<script>window.clip = {prepare() { throw new Error('no honey') }}</script>", to)
    s = scene(layer("assets/bad")); assert any("no honey" in w for w in s.warnings), s.warnings
    assert not [f for f in os.listdir(os.path.join(to, "clips"))]


def test_the_app_makes_its_clips_itself():
    page.MAKES = False
    try:
        to = os.path.join(D, "assets", "new"); write(CSS, to); s = scene(layer("assets/new")); assert any("not made yet" in w for w in s.warnings)
        assert page.clip(F, {}, 20)[1]; s = scene(layer(wide=77)); assert not s.warnings and np.asarray(s.render(0.501))[90, 120, 3] == 255      # the one before, until then
    finally: page.MAKES = True


def test_the_clip_most_like_it_until_then():
    """The engine of the app draws again when the clip is there, with the same scene."""
    import subprocess
    to = os.path.join(D, "assets", "near"); write(CSS, to); red = page.clip(to, {}, 20)[0]; page.clip(to, {"tint": "#0000FF", "wide": 90}, 20)
    p = subprocess.Popen([sys.executable, "-m", "motion", "--serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    def ask(**r): p.stdin.write(json.dumps(r) + "\n"); p.stdin.flush(); r = json.loads(p.stdout.readline()); assert r["ok"], r; return r
    from PIL import Image
    s = {"width": 320, "height": 180, "fps": 20, "duration": 1, "layers": [layer("assets/near", tint="#FF00FF")]}; out = os.path.join(D, "a.png")
    def color(): ask(cmd="still", scene=s, t=0.501, path=out, base=D); return Image.open(out).convert("RGBA").getpixel((120, 90))
    try:
        c = color(); assert c[0] > 240 and c[2] < 15 and c[3] == 255, c
        r = ask(cmd="page_clip", folder=to, values={"tint": "#FF00FF", "wide": 40}, fps=20); assert page.clip(to, {"tint": "#FF00FF"}, 20, make=False)[1], r
        c = color(); assert c[0] > 240 and c[2] > 240, c
    finally: p.stdin.close(); p.wait()


def test_an_agent_sees_the_right_clip():
    from motion import agent
    to = os.path.join(D, "assets", "seen"); write(CSS, to); page.MAKES = False
    try:
        w = agent.Work(); s = {"width": 320, "height": 180, "fps": 20, "duration": 1, "layers": [layer("assets/seen")]}
        w.look(s, D, [0.5]); a = w.built[1]; assert not a.warnings and page.clip(to, {}, 20)[1] and not page.MAKES
        w.look(s, D, [0.5]); assert w.built[1] is a
        write(CSS.replace("200px", "100px"), to); w.look(s, D, [0.5]); assert w.built[1] is not a
    finally: page.MAKES = True


def test_check():
    def found(l): return [x["message"] if "message" in x else str(x) for x in check.check({"width": 320, "height": 180, "duration": 1, "layers": [l]}, D) if x["level"] == "error"]
    assert not found(layer(wide=50)) and "no control" in found(layer(wid=50))[0] and "from 10 to 100" in found(layer(wide=500))[0] and found(layer("assets/none"))


def test_controls_that_depend_on_others():
    f = os.path.join(D, "assets", "dep"); mood = {"id": "mood", "name": "Mood", "kind": "choice", "value": "calm", "options": ["calm", "wild"], "shared": True}
    def bad(w): write(CSS, f, controls=[mood, {**A["controls"][1], "when": w}]); return next((str(e) for e in [_try(f)] if e), "")
    assert not bad({"mood": ["wild"]}) and not bad({"mood": "wild"}) and "no such" in bad({"mod": ["wild"]}) and "can not be" in bad({"mood": ["mad"]}) and "`when`" in bad(3)
    write(CSS, f, controls=[mood, {**A["controls"][1], "when": {"mood": ["wild"]}}]); assert page.values(page.asset(f), {"wide": 70}) == {"mood": "calm", "wide": 70.0}      # kept, though it is not shown
def _try(f):
    try: page.asset(f)
    except ValueError as e: return e


def test_only_the_last_clips_stay():
    for i in range(page.KEEP + 1): page.clip(F, {"wide": 50 + i}, 4)
    assert len(page._clips(os.path.join(F, "clips"))) == page.KEEP and len(os.listdir(os.path.join(F, "clips"))) == 2 * page.KEEP


def test_what_the_project_shows_stays():
    d = tempfile.mkdtemp(); f = os.path.join(d, "assets", "box"); write(CSS, f); n = page.KEEP + 3; file = os.path.join(d, "scene.yaml")
    with open(file, "w") as o: json.dump({"fps": 4, "layers": [{"type": "slide", "layers": [layer(wide=20 + i) for i in range(n)]}]}, o)
    mine = [page.clip(f, {"wide": 20 + i}, 4)[0] for i in range(n)]; assert all(map(os.path.exists, mine))
    for i in range(page.KEEP + 2): page.clip(f, {"wide": 60 + i}, 4)
    assert all(map(os.path.exists, mine)) and len(page._clips(os.path.join(f, "clips"))) == n + page.KEEP
    with open(file, "w") as o: o.write("layers: [")          # half written: nothing is thrown away
    page.clip(f, {"wide": 90}, 4); assert len(page._clips(os.path.join(f, "clips"))) == n + page.KEEP + 1


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
