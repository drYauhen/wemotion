"""The MCP server (motion/agent.py) against a small stand-in for the app.
Run: .venv/bin/python tests/test_agent.py"""
import copy, json, os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from motion import agent
from motion.agent import Agent, Say, change, find


def scene():
    text = lambda t: {"type": "text", "text": t, "size": 60}
    return {"width": 320, "height": 180, "fps": 24, "duration": 6, "shared": {"Dance": {"layers": [text("Shared")]}}, "layers": [
        {"type": "shape", "name": "Ground", "size": [320, 180], "color": "#203040"},
        {"type": "slide", "name": "Trio", "start": 1, "duration": 3, "layers": [text("Hi"), text("Hi"), {"type": "slide", "name": "Deep", "start": 1, "duration": 1, "layers": []}]},
        {"type": "slide", "name": "Copy", "start": 4, "duration": 1, "use": "Dance"}]}


class App:
    """Does what the app does: keeps a project and a revision."""
    def __init__(self): self.p, self.rev, self.dir, self.log, self.quick, self.work = scene(), 1, tempfile.mkdtemp(), [], 0, agent.Work()
    def state(self): return {"ok": True, "open": True, "name": "T", "dir": self.dir, "library": os.path.dirname(self.dir), "revision": self.rev, "slide": [], "selected": [], "time": 2, "duration": 6}
    def __call__(self, cmd, **r):
        if cmd == "engine": return {"ok": True, "result": json.loads(json.dumps(getattr(self.work, r["do"])(**json.loads(json.dumps(r["args"])))))}
        if cmd == "project": return {**self.state(), "project": copy.deepcopy(self.p)}
        if cmd == "apply":
            if self.quick: self.quick -= 1; self.p["layers"][0]["color"] = "#FF0000"; self.rev += 1     # the person moves first
            if r["revision"] != self.rev: return {"ok": True, "changed": True}
            self.p = r["project"]; self.rev += 1; self.log.append((r["agent"], r["summary"], r["place"]))
        return self.state()


def fails(f, *words):
    try: f()
    except Say as e: assert all(w in str(e) for w in words), str(e); return
    raise AssertionError("it went through")


def test_operations():
    s = scene()
    assert change(s, [{"op": "set", "at": ["Trio", 0], "key": "in.preset", "value": "pop"}, {"op": "set", "at": ["Trio", 0], "key": "effects.+", "value": {"effect": "sparks"}},
                      {"op": "set", "at": ["Trio", 0], "key": "effects.0.when", "value": "in"}]) == [1, 0]
    assert s["layers"][1]["layers"][0] == {"type": "text", "text": "Hi", "size": 60, "in": {"preset": "pop"}, "effects": [{"effect": "sparks", "when": "in"}]}
    change(s, [{"op": "remove", "at": ["Trio", 0], "key": "effects.0"}]); assert s["layers"][1]["layers"][0]["effects"] == []
    assert change(s, [{"op": "add", "at": ["Copy"], "layer": {"type": "zone"}, "index": 0}]) == [2, 0] and len(s["shared"]["Dance"]["layers"]) == 2 and "layers" not in s["layers"][2]
    change(s, [{"op": "set", "at": ["Copy"], "key": "panels.gap", "value": 5}, {"op": "set", "at": ["Copy"], "key": "start", "value": 5}])
    assert s["shared"]["Dance"]["panels"] == {"gap": 5} and s["layers"][2]["start"] == 5 and "panels" not in s["layers"][2]
    assert change(s, [{"op": "move", "at": ["Ground"], "to": ["Trio", "Deep"]}]) == [0, 2, 0] and find(s, ["Trio", "Deep", 0])[0]["name"] == "Ground"
    assert change(s, [{"op": "move", "at": ["Trio"], "index": 9}]) == [1] and [l["name"] for l in s["layers"]] == ["Copy", "Trio"]
    fails(lambda: change(s, [{"op": "move", "at": ["Trio"], "to": ["Trio", "Deep"]}]), "into itself")
    fails(lambda: change(s, [{"op": "set", "at": ["Trio", "Hi"], "key": "size", "value": 1}]), "more than once", "operation 1")
    fails(lambda: change(s, [{"op": "set", "at": ["Nobody"], "key": "size", "value": 1}]), "Trio")
    fails(lambda: change(s, [{"op": "set", "at": [], "key": "layers", "value": []}]), "`at`")
    fails(lambda: change(s, [{"op": "remove", "at": []}]), "needs `at`"); fails(lambda: change(s, [{"op": "remove", "at": [], "key": "nothing"}]), "nothing")
    change(s, [{"op": "set", "at": ["1", "0"], "key": "position", "value": "[10, 20]"}, {"op": "set", "at": ["1", "0"], "key": "size", "value": "90"}, {"op": "set", "at": ["1", "0"], "key": "text", "value": "1984"}])
    assert [s["layers"][1]["layers"][0][k] for k in ("position", "size", "text")] == [[10, 20], 90, "1984"]      # from programs that send text only


def test_editing():
    app = agent.ask = App(); a = Agent(); a.name = "Codex"
    big = [{"op": "set", "at": ["Trio", "Deep"], "key": "duration", "value": 2}]
    fails(lambda: a.edit_scene("x", big), "read_scene")
    seen = a.read_scene(); assert "Trio" in seen and "linked copy" in seen and "Deep" in seen
    assert a.edit_scene("Longer", big).startswith("Done") and app.log == [("Codex", "Longer", [1, 2])]
    was = copy.deepcopy(app.p)
    fails(lambda: a.edit_scene("x", [*big, {"op": "set", "at": ["Trio", "Deep"], "key": "duratoin", "value": 3}]), "Nothing was changed", "duratoin"); assert app.p == was
    assert "would work" in a.edit_scene("x", [{"op": "set", "at": ["Trio"], "key": "start", "value": 0}], check_only=True) and app.p == was
    app.quick = 1; assert "kept" in a.edit_scene("Sooner", [{"op": "set", "at": ["Trio"], "key": "start", "value": 0}])      # both changes are there
    assert app.p["layers"][0]["color"] == "#FF0000" and app.p["layers"][1]["start"] == 0
    app.rev += 1; fails(lambda: a.edit_scene("x", [{"op": "remove", "at": [0]}]), "numbers")
    app.p["layers"][0]["colr"] = 1; app.rev += 1       # an error that was there before does not stop other work
    assert a.edit_scene("Back", [{"op": "set", "at": ["Trio"], "key": "start", "value": 1}]).startswith("Done")
    app.dir = tempfile.mkdtemp(); fails(lambda: a.edit_scene("x", big), "not read")


def test_the_finished_video():
    said, states = [], [{"state": "running", "progress": .25, "seconds": 60}, {"state": "done", "seconds": 240, "files": [{"path": "/r/T.mp4", "bytes": 188e6}]}]
    def app(cmd, **r):
        said.append((cmd, r)); s = states.pop(0) if cmd == "render_state" else {"state": "running"}
        return {"ok": True, "project": "T", "what": "MP4 about 188 MB", "by": "Codex", "folder": "/r", **s}
    agent.ask = app; a = Agent(); a.name = "Codex"
    assert "render_status" in a.render(quality="high") and said == [("render", {"agent": "Codex", "quality": "high"})]
    got = a.render_status(wait=0); assert "25%" in got and "3 min left" in got, got
    got = a.render_status(); assert got.startswith("Done") and "/r/T.mp4, 188.0 MB" in got, got
    states.append({"state": "failed", "seconds": 3, "error": "12.5 s. Girl: no file"}); fails(a.render_status, "failed", "12.5 s")
    states.append({"state": "none"}); assert "Nothing" in a.render_status()


def test_the_app_lets_all_work_through():
    """What the tools ask of the engine goes through the app, and it has a list of its own (Agent.swift)."""
    import re
    asked = set(re.findall(r"""self\.work\(["'](\w+)""", open(agent.__file__, encoding="utf-8").read()))
    lets = re.search(r"let does = \[(.*?)\]", open(os.path.join(agent.ROOT, "app/Sources/WeMotion/Agent.swift"), encoding="utf-8").read())[1]
    assert "mouths" in asked and asked == set(re.findall(r'"(\w+)"', lets)), asked ^ set(re.findall(r'"(\w+)"', lets))


def test_look_and_files():
    app = agent.ask = App(); a = Agent()
    for args in ({}, {"times": [0, 1, 2]}, {"slide": ["Trio", "Deep"], "count": 2}, {"slide": ["Copy"], "times": [0.5]}):
        r = a.look(**args); assert r[1]["mimeType"] == "image/jpeg" and len(r[1]["data"]) > 500, args
    f = os.path.join(tempfile.mkdtemp(), "a.png"); open(f, "wb").write(b"1")
    assert a.add_files([f]) == a.add_files([f]) == "src: assets/a.png"; open(f, "wb").write(b"2"); assert a.add_files([f]) == "src: assets/a 2.png"
    assert "sparks" in a.catalog() and "color" in a.catalog("sparks") and "Slides" in a.guide() and a.guide("Slides").startswith("## Slides")
    assert "clock" in a.catalog("inset") and "panels.slant" in a.catalog("slant") and "route" in a.catalog("panels") and "burst" in a.catalog() and "magnifying" in a.guide("insets") and "yaml" in a.guide("a whole small comic")


def test_notes_of_clips():
    """A note that lies in a clip reaches the agent: when it adds the clip, in the outline, and at the layer."""
    app = agent.ask = App(); a = Agent(); f = os.path.join(tempfile.mkdtemp(), "clip.mp4"); note = json.dumps({"wesang": 1, "note": "0-4 s: morphing"})
    subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=64x36:d=1", "-metadata", "comment=" + note, f], check=True)
    r = a.add_files([f]); assert r.startswith("src: assets/clip.mp4\n") and "note: 0-4 s: morphing" in r, r
    assert "noted when" not in a.read_scene(); app.p["layers"].append({"type": "video", "name": "Clip", "src": "assets/clip.mp4"})
    assert "“Clip”" in a.read_scene().split("noted when")[1] and "0-4 s: morphing" in a.read_scene(at=["Clip"])


def test_protocol():
    env = {**os.environ, "WEMOTION_SOCKET": "/nowhere/x.sock"}; here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ms = [{"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26", "clientInfo": {"name": "t"}}}, {"method": "notifications/initialized"}, {"id": 2, "method": "tools/list"},
          {"id": 3, "method": "tools/call", "params": {"name": "status"}}, {"id": 4, "method": "tools/call", "params": {"name": "look", "arguments": {"nope": 1}}}, {"id": 5, "method": "x"}]
    p = subprocess.run([sys.executable, os.path.join(here, "motion/agent.py")], input="\n".join(json.dumps({"jsonrpc": "2.0", **m}) for m in ms) + "\nrubbish\n", capture_output=True, text=True, env=env, cwd="/", timeout=60)
    r = [json.loads(x) for x in p.stdout.splitlines()]; assert [x["id"] for x in r] == [1, 2, 3, 4, 5, None], p.stderr
    assert r[0]["result"]["protocolVersion"] == "2025-03-26" and len(r[1]["result"]["tools"]) == len(agent.TOOLS) and all(hasattr(Agent, t["name"]) for t in agent.TOOLS)
    assert r[2]["result"]["isError"] and "not open" in r[2]["result"]["content"][0]["text"] and "nope" in r[3]["result"]["content"][0]["text"] and r[4]["error"]["code"] == -32601


def test_marks_of_an_agent():
    app = agent.ask = App(); app.p["quick_marks"] = [{"n": 2, "t": 1.0}]; a = Agent(); a.name = "Codex"; a.read_scene()
    fails(lambda: a.mark(), "remove"); fails(lambda: a.mark([{"time": 1, "text": " "}]), "text"); fails(lambda: a.mark([{"time": 7, "text": "x"}]), "outside")
    got = a.mark([{"time": 3, "text": "Is it too small? Look until 0:05"}, {"time": 4, "text": "Dark"}]); assert "3, 4" in got, got
    assert app.p["quick_marks"][1] == {"n": 3, "t": 3, "text": "Is it too small? Look until 0:05", "by": "Codex"} and app.p["quick_marks"][0] == {"n": 2, "t": 1.0}
    assert "5" in a.mark([{"time": 0.5, "text": "Here"}], slide=["Trio"]) and app.p["layers"][1]["quick_marks"][0]["n"] == 5
    text = a.quick_marks()[0]["text"]; assert "set by the agent Codex: Dark" in text, text
    assert "Set by the agent Codex. The comment: Dark" in a.here(mark=4)[0]["text"]
    fails(lambda: a.mark(remove=[2]), "person"); fails(lambda: a.mark(remove=[9]), "no quick mark 9")
    a.mark(remove=[3, 5]); assert [m["n"] for m in app.p["quick_marks"]] == [2, 4] and "quick_marks" not in app.p["layers"][1]


def test_every_tool_answers_by_its_name():
    """A thing kept under the name of a tool hides the tool: `here` was not callable over MCP once."""
    a = Agent()
    for name in agent.NAMES: assert callable(getattr(a, name)), name
    app = App(); agent.ask = app
    for name, args in (("here", {"time": 2}), ("quick_marks", {}), ("errors", {}), ("check_frames", {"start": 0, "end": 1})):
        r = agent.call(a, name, args); assert "Error" not in r["content"][0]["text"], r
        assert not r.get("isError") or name == "quick_marks", r


def test_ready_pages():
    from motion import page
    w = agent.Work(); got = w.guide("Girls"); said = got[0]["text"]; folder = os.path.join(page.ready()["Girls"], "girl")
    assert sum(x["type"] == "image" for x in got) == 3 and folder in said and "{folder}" not in said and w.guide("girl")[0]["text"] == said
    a = page.asset(folder); assert all(f"- `{c['id']}` (" in said for c in a["controls"])
    thin = said.split("**Only with `style: thin line`**")[1].split("**Only with")[0]; assert "`dress`" in thin and "`holds`" in thin and "`wear`" not in thin
    assert "Girls" in w.guide() and "Girls" in w.catalog() and all("Girls" in w.catalog(q) for q in ("thin line", "ponytail", "girl"))
    d = tempfile.mkdtemp(); assert w.add_files([folder], d) == "page: {folder: assets/girl}" and sorted(os.listdir(os.path.join(d, "assets", "girl"))) == sorted(x for x in os.listdir(folder) if x != "clips")


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
