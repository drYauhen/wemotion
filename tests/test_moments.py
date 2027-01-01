"""What an agent gets about a project without looking for it: .venv/bin/python tests/test_moments.py
The pass over all frames, the log of errors, quick marks and what is on the picture at a moment."""
import json, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TMP = tempfile.mkdtemp(); os.environ["WEMOTION_ERRORS"] = os.path.join(TMP, "errors.json")
from motion import here, trouble, walk
from motion.agent import Say, Work
from motion.scene import Scene

box = lambda color, **k: {"type": "shape", "size": [640, 360], "color": color, "position": [320, 180], **k}


def bad():
    """Three mistakes the strict reader knows, met only at their seconds: in a transition, in a word, in a shared slide."""
    return {"width": 640, "height": 360, "fps": 24, "duration": 9, "shared": {"card": {"layers": [box("#00ff00", **{"in": {"preset": "slide", "params": {"from": "top"}}})]}}, "layers": [
        {"type": "slide", "name": "One", "start": 0, "duration": 3, "layers": [box("#ff0000")]},
        {"type": "slide", "name": "Two", "start": 3, "duration": 3, "transition": {"preset": "push", "duration": 1, "params": {"from": "bottom"}}, "layers": [box("#0000ff"),
            {"type": "text", "text": "Hello", "font": "Helvetica", "size": 80, "start": 1.5, "in": {"preset": "fly", "duration": 0.5, "params": {"distance": "far"}}}]},
        {"type": "slide", "name": "Three", "start": 6, "duration": 3, "use": "card"}]}


def test_the_pass_finds_all_errors():
    r = walk.walk(bad()); es = r["errors"]; assert [round(x["from"], 1) for x in es] == [3.0, 4.5, 6.0], es
    assert es[0]["place"] == "transition into “Two”" and "did you mean `down`" in es[0]["text"] and es[0]["to"] < 4, es[0]
    assert es[1]["place"] == "“Hello”, the way in, in “Two”" and "`distance` should be a number" in es[1]["text"], es[1]
    assert es[2]["way"][0] == "Three" and "did you mean `up`" in es[2]["text"], es[2]
    good = bad(); good["layers"] = good["layers"][:1]; r = walk.walk(good); assert not r["errors"] and "Every one of them could be drawn" in walk.report(r)
    r = walk.walk(bad(), budget=0.0000001); assert r["until"] is not None and "NOT DONE YET" in walk.report(r)


def test_a_project_that_cannot_be_built():
    s = bad(); s["layers"].append({"type": "image", "src": "no.png"}); assert "NOTE  Missing image: no.png" in walk.report(walk.walk(s, TMP))
    s["layers"].append({"type": "picture"}); r = walk.walk(s, TMP); assert r["duration"] is None and "cannot be built" in walk.report(r) and "picture" in walk.report(r), walk.report(r)


def test_the_canvas_says_it_in_words_and_writes_it_down():
    ask = [{"cmd": "still", "scene": bad(), "base": TMP, "t": t, "log": {"slide": [], "origin": 0}, "preview": 0.5, "path": os.path.join(TMP, "f.rgba")} for t in (1.0, 3.2, 3.6, 1.2)]      # the wrong word further on spoils no frame before it
    with open(os.path.join(TMP, "ask"), "w+") as f:      # a file, not a pipe: both sides would wait for each other
        f.writelines(json.dumps(x) + "\n" for x in ask); f.seek(0)
        p = subprocess.run([sys.executable, "-m", "motion", "--serve"], stdin=f, capture_output=True, text=True, timeout=60, cwd=os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    got = [json.loads(l) for l in p.stdout.splitlines() if l.startswith("{") and "ok" in l]; assert [x["ok"] for x in got] == [True, False, False, True], (got, p.stderr[-800:])
    assert got[1]["trouble"]["key"] == got[2]["trouble"]["key"] and got[1]["error"].startswith("Transition into “Two”: `from` should be"), got[1]
    x, = trouble.entries(TMP); assert (x["from"], x["to"], x["times"]) == (3.2, 3.6, 2), x
    said = trouble.listing(bad(), TMP); assert "STILL THERE | 3.20-3.60 s" in said, said
    s = bad(); s["layers"][1]["transition"]["params"]["from"] = "down"; assert "gone | 3.20" in trouble.listing(s, TMP)
    assert "No error was met" in trouble.listing(s, "/somewhere/else")


def test_the_log_does_not_grow_for_ever():
    for i in range(trouble.KEEP + 20): trouble.note({"text": "t", "place": "", "way": [], "part": "", "what": "w", "trace": [], "key": str(i)}, "/many", i)
    assert len(trouble.entries()) == trouble.KEEP and trouble.entries()[0]["key"] == str(trouble.KEEP + 19)


def nested():
    return {"width": 640, "height": 360, "fps": 24, "duration": 8, "quick_marks": [{"n": 2, "t": 1.0}], "layers": [
        {**box("#222222"), "name": "Ground"},
        {"type": "slide", "name": "Room", "start": 2, "duration": 4, "from": 1, "quick_marks": [{"n": 1, "t": 2.0}, {"n": 5, "t": 0.5}], "layers": [
            {**box("#ff0000"), "name": "Covered", "size": [100, 100]}, {**box("#00ff00"), "name": "Large", "size": [320, 180]},
            {**box("#ffffff"), "name": "Small", "size": [64, 36], "position": [320, 180]}, {**box("#ffffff"), "name": "Off", "off": True}]}]}


def test_marks_are_counted_over_the_whole_project():
    assert [m[:3] for m in here.marks(nested())] == [(1, 2.0, [1]), (2, 1.0, []), (5, 0.5, [1])]
    sc = Scene(nested(), TMP); own, t, seen = here.reach(sc, [1], 2.0)
    if nested()["layers"][1].get("from"): assert seen and abs(t - (2 + sc.layers[1].units[0].sprite.when(2.0))) < 1e-6


def test_what_is_on_the_picture():
    s = nested(); s["layers"][1].pop("from"); text = Work().here(s, TMP, time=4.0)[0]["text"]; lines = text.split("\n")
    assert "4.00 s of the project, in “Room” at 2.00 s" in lines[0], text
    row = lambda n: next(l for l in lines if l.strip().startswith(f'- "{n}"'))
    assert "1.1% of the frame; " in row("Small"), row("Small")
    assert "24% of the frame" in row("Large") and "middle at [320, 18" in row("Large"), row("Large")
    assert 'wholly covered: ["Room", "Covered"]' in text and "Off" not in text and "75% of the frame; fills it" in row("Ground"), text
    assert lines.index(row("Small")) < lines.index(row("Large")) < lines.index(row("Ground"))
    text = Work().here(s, TMP, mark=1)[0]["text"]; assert text.startswith("quick mark 1") and "4.00 s of the project" in text, text


def test_all_marks_at_once():
    s = nested(); s["layers"][1].pop("from"); s["quick_marks"].append({"n": 7, "t": 20}); got = Work().quick_marks(s, TMP); text = got[0]["text"]; assert got[1]["type"] == "image"
    assert [l.split(" |")[0] for l in text.split("\n")[1:]] == ["1", "2", "5", "7"] and "7 | not in the video" in text, text
    try: Work().here(s, TMP, mark=3); assert False
    except Say as e: assert "There are: 1, 2, 5, 7" in str(e)
    s.pop("quick_marks"); s["layers"][1].pop("quick_marks")
    try: Work().quick_marks(s, TMP); assert False
    except Say as e: assert "no quick marks" in str(e)


def test_small_pictures_of_marks():
    from pathlib import Path
    from PIL import Image
    tmp_path = Path(tempfile.mkdtemp(dir=TMP))
    s = nested(); d = str(tmp_path); (tmp_path / "marks").mkdir(); Image.new("RGB", (640, 360), "#FF0000").save(tmp_path / "marks" / "2 at 1.000 s.jpg")
    text, pic = Work().quick_marks(s, d); rows = {l.split(" |")[0]: l.split(" | ")[-1] for l in text["text"].split("\n")[1:]}
    assert "WeMotion marks" in rows["2"] and len({os.path.dirname(f) for f in rows.values()}) == 1 and Image.open(rows["2"]).getpixel((300, 300))[0] > 240 and "as it was seen then" in text["text"]                     # what the person saw
    assert all(os.path.exists(p) for p in rows.values()) and d not in rows["1"], rows      # the others are drawn, outside of the project
    sheet = Image.open(text["text"].split("in the chat: ")[1].split("\n")[0]); assert sheet.width == 3 * 330 + 10 and sheet.getpixel((10 + 330 + 160, 100))[0] > 200
    s["quick_marks"][0]["t"] = 1.5; assert "WeMotion marks" in Work().here(s, d, mark=2)[0]["text"]      # moved: another picture
    assert os.listdir(tmp_path / "marks") == ["2 at 1.000 s.jpg"]


def test_a_moment_that_cannot_be_drawn(): assert "THIS FRAME CANNOT BE DRAWN. Transition into “Two”" in Work().here(bad(), TMP, time=3.4)[0]["text"]


def test_the_marks_change_nothing():
    """They lie in the scene file and the check knows them."""
    from motion import check
    assert not [x for x in check.check(nested(), TMP) if x["level"] == "error"], check.check(nested(), TMP)


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
