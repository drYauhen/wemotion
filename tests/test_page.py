"""Web pages as clips. Run: .venv/bin/python tests/test_page.py"""
import shutil, json, os, sys, tempfile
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


def test_a_dance_goes_round_with_the_song():
    from motion.music import Clock
    from motion.video import Dance
    def beats(bpm, n=400, first=0.2): return {"beat_s": [first + i * 60 / bpm for i in range(n)], "bpm": bpm}
    def dance(bpm=None, start=0.0, offset=0.0, **s): return Dance(s, Clock(beats(bpm), offset=offset) if bpm else None, start, 16, 8.0)      # 120 a minute by itself
    d = dance(); assert abs(d.place(3) - 3) < 1e-9 and abs(d.place(180 * 8 + 3) - 3) < 1e-6
    for bpm, step in ((120, 1), (97.3, 1), (160, 1), (62, 2), (230, .5)):
        for start, offset in ((0, 0), (12.34, -31.0)):
            d = dance(bpm, start, offset); c = d.clock; at = [d.place(t / 30) / .5 for t in range(5400)]      # three minutes, in beats of the dance
            assert d.step == step, (bpm, d.step)
            way = np.diff(at) % 16; assert way.min() > 0 and way.max() < 0.12 and np.ptp(way) < 1e-6, (bpm, way.min(), way.max())      # no jump and no rest, also where it begins again
            assert min(at[0], 16 - at[0]) <= .5 + 1e-9      # it begins with its beginning
            on = [d.place(offset + b - start) / .5 for b in c.beats if 0 <= offset + b - start < 180]; on = np.array(on) / min(step, 1); assert abs(on - np.round(on)).max() < 1e-6, bpm      # never late
            cut = 100.0; rest = dance(bpm, start + cut, offset, **{"from": d.place(cut)}); assert all(abs((rest.place(t) - d.place(cut + t) + 4) % 8 - 4) < 1e-6 for t in (0, .7, 33))      # cut in two it goes on
    once = dance(97.3, 1.0, end="hold"); assert once.place(5) < 8 and once.place(12) == 8 == once.place(100) and dance(97.3, 1.0, end="hide").place(12) is None
    assert dance(120, speed=.5, first=0).place(4) < 2.3 and not dance(120, speed=[[0, 1], [1, 2]]).whole and abs(dance(60 * 97.3 / 97.3 * 2, backwards=True).seconds(3) - 3) < 1e-6
    # as a layer, longer than its clip and over the place where it begins again; a page that is not a dance does as before
    box = CSS.replace("linear both", "steps(4) both").replace("to{transform:translateX(200px)}", "50%{transform:translateX(200px)}to{transform:none}"); f = os.path.join(D, "assets", "dance"); write(box, f, beats=2)
    l = {**layer("assets/dance"), "duration": 9}; del l["end"]; s = Scene({"width": 320, "height": 180, "fps": 20, "duration": 9, "layers": [l]}, D); src = s.layers[0].units[0].sprite.source
    assert not s.warnings and [src.index(t) for t in (0, .5, 1, 7.25)] == [0, 10, 0, 5] and Scene({"width": 320, "height": 180, "fps": 20, "duration": 1, "layers": [layer()]}, D).layers[0].units[0].sprite.source.dance is None
    write(CSS, f, beats="many"); assert "beats" in str(_try(f))


def test_a_page_hears_the_song():
    d = tempfile.mkdtemp(); f = os.path.join(d, "assets", "ear")      # a bar from 0 to the second of the first word in the clip, 100 px a second, and green on a strong beat
    write("""<!DOCTYPE html><style>body{margin:0;background:transparent}div{position:absolute;top:60px;height:60px}</style><div id=a></div><script>let s;
window.clip = {prepare(v, i) { s = i.song }, show(t) { a.style.width = (s ? s.lines[1].words[0].start * 100 : 300) + "px"; a.style.background = s && s.strong.some(b => Math.abs(b - t) < .02) ? "#00FF00" : "#FF0000" }}</script>""", f, song=True, controls=[], duration=2)
    def say(p, o):
        with open(os.path.join(d, p), "w") as x: json.dump(o, x)
    song = {"audio": {"path": "/secret/me.wav"}, "sections": [{"name": "Verse", "kind": "verse", "start_s": 10, "end_s": 20}], "lines": [
        {"id": "L1", "text": "One", "start_s": 5.0, "end_s": 6.0, "words": [{"text": "One", "start_s": 5.0, "end_s": 6.0}]}, {"id": "L2", "text": "Two", "start_s": 12.0, "end_s": 13.0, "words": [{"text": "Two", "start_s": 12.0, "end_s": 13.0}]}]}
    say("song.json", song); say("beats.json", {"beat_s": [10 + i / 2 for i in range(20)], "period": .5, "downbeat_s": [10, 12, 14]})
    m = {"song": "song.json", "beats": "beats.json", "offset": -10}
    def at(l, music=m, **up): return Scene({"width": 320, "height": 180, "fps": 20, "duration": 9, "music": music, "layers": [l], **up}, d)
    def wide(s, t): im = np.asarray(s.render(t + .001)).astype(int); assert not s.warnings, s.warnings; return int((im[90, :, 3] > 128).sum()), "green" if im[90, 5, 1] > 128 else "red"
    ear = {**layer("assets/ear"), "start": 1.0}      # its second 0 is second 11 of the song
    assert wide(at(ear), 1) == (100, "red") and wide(at(ear), 2)[1] == "green"
    clips = lambda: len(page._clips(os.path.join(f, "clips"))); assert clips() == 1
    assert wide(at({**ear, "start": 1.5, "from": .5}), 2) == (100, "green") and clips() == 1      # trimmed, it is the same clip
    assert wide(at({**ear, "start": 1.5}), 1.5)[0] == 50 and clips() == 2
    assert abs(wide(at({**ear, "start": 0, "speed": .5}), 1)[0] - 100) <= 1      # half as fast: the word is in its second 1
    inside = {"type": "slide", "start": .5, "from": .25, "duration": 5, "layers": [{**ear, "start": .75}]}; n = clips(); assert wide(at(inside), 1.2)[0] == 100 and clips() == n      # in a slide it is the same place in the song
    own = {**inside, "music": {**m, "offset": -11}}; assert wide(at(own, None), 1.2)[0] == 25      # the nearest song
    assert wide(at(ear, None), 1)[0] == 300      # no song
    # what the app asks for: every one with what it hears, nothing is made for it, and nothing but words and beats gets out
    n = clips(); got = page.listening({"fps": 20, "duration": 9, "width": 320, "height": 180, "music": m, "layers": [{**ear, "start": 3.0}, inside]}, d); assert clips() == n and page.HEARS is None and page.MAKES
    assert [g["at"] for g in got] == [13.0, 11.0] and got[1]["song"]["lines"][0] == {"id": "L1", "text": "One", "start": -6.0, "end": -5.0, "words": [{"text": "One", "start": -6.0, "end": -5.0}]} and "secret" not in json.dumps(got)
    assert got[1]["song"]["sections"] == [{"name": "Verse", "kind": "verse", "start": -1.0, "end": 9.0}] and got[1]["song"]["strong"] == [-1.0, 1.0, 3.0]
    p = page.clip(f, {}, 20, make=True, song=got[1]["song"])[0]; assert os.path.basename(p) == got[1]["key"] + ".mov" and clips() == n
    def whole(v): return {k: whole(x) for k, x in v.items()} if isinstance(v, dict) else [whole(x) for x in v] if isinstance(v, list) else int(v) if isinstance(v, float) and v.is_integer() else v
    sent = whole(got[1]["song"]); assert json.dumps(sent) != json.dumps(got[1]["song"])      # the app sends 5 for 5.0: the same clip, no second one
    assert page.clip(f, {}, 20, make=True, song=sent)[0] == p and clips() == n
    # one that is not made yet is shown as the nearest place in the song; a layer without a scene around it takes any
    page.MAKES = False
    try: assert page.file({**ear, "start": 1.1}, {**at(ear).spec, "_base": d})[0] == p and page.file(ear, {"_base": d})[0]
    finally: page.MAKES = True
    song["lines"][1]["words"][0]["start_s"] = 12.5; say("song.json", song); assert wide(at(ear), 1)[0] == 150      # other times of the words
    say("scene.yaml", {"fps": 20, "music": m, "layers": [{**ear, "start": i / 10} for i in range(12)]})      # all that are shown stay, though only the scene knows what they hear
    for i in range(12): at({**ear, "start": i / 10})
    assert clips() >= 12
    def notes(l): return " ".join(map(str, check.check({"width": 320, "height": 180, "fps": 20, "duration": 9, "music": m, "layers": [l]}, d)))
    assert "longer" in notes({**ear, "duration": 5}) and "steady" in notes({**ear, "speed": [[0, 1], [1, 2]]}) and "the page listens" not in notes({**ear, "duration": 2})
    write(CSS, f, song=True, beats=4); assert "not both" in str(_try(f)); write(CSS, f, song="yes"); assert "`song`" in str(_try(f))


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


def test_a_setting_that_changes_nothing():
    from motion import check
    to = os.path.join(D, "assets", "girl"); shutil.copytree(os.path.join(page.ready()["Girls"], "girl"), to, ignore=shutil.ignore_patterns("clips"))
    def said(**v): return [(x["level"], x["text"]) for x in check.check({"width": 320, "height": 180, "layers": [layer("assets/girl", **v)]}, D) if "nothing" in x["text"]]
    got = said(style="thin line", wear="trousers", length=0.1, hair="flip"); assert len(got) == 1 and got[0][0] == "note" and all(w in got[0][1] for w in ("`wear`", "`length`", "`style: thin line`")) and "hair" not in got[0][1], got
    assert not said(style="color bands", wear="trousers", length=0.1) and not said(style="thin line", dress="long", holds="heart") and not said()
    assert "`holds`" in said(holds="heart")[0][1]      # without `style` she is of the usual one


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"): fn(); print("ok", name)
