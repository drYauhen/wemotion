"""The editor's preview: the same picture as the finished frame, and answers that follow every change."""
import json, os, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import numpy as np
from PIL import Image
from motion import graphics
from motion.scene import Scene

ROOT = os.path.join(os.path.dirname(__file__), "..")


def box(x, w=300, h=300, **k):
    return {"type": "shape", "shape": "rect", "size": [w, h], "color": "#E04030", "position": [x, 540], **k}


def screen(*layers, **k):
    return {"type": "slide", "duration": 3, "layers": [{"type": "shape", "shape": "rect", "size": [1920, 1080], "color": "#203050", "position": [960, 540]}, *layers], **k}


def carousel(**k):
    return {"width": 1920, "height": 1080, "carousel": {}, "layers": [screen(box(500), start=0), screen(box(900), start=3), screen(box(1300), start=6)], **k}


def pixels(im, size=(480, 270)):
    return np.asarray(Image.alpha_composite(Image.new("RGBA", im.size, "#808080"), im).convert("RGB").resize(size, Image.BOX)).astype(int)


def test_the_preview_shows_the_finished_frame():
    turned = {"width": 1920, "height": 1080, "duration": 4, "layers": [box(600, rotation=17, **{"in": {"preset": "pop"}}), box(1300, 80, 700, rotation=-31)]}
    small = lambda **k: {"width": 1920, "height": 1080, "duration": 4, "layers": [{**screen(box(700, rotation=20)), "start": 0, "duration": 4, "scale": 0.6, **k}]}
    specs = [carousel(), carousel(inside_effects=[{"effect": "blur"}]), turned, small(), small(ground_shadow={}), small(edge={"kind": "torn"}),
             small(strip={"gap": 30}), small(strip={"gap": 30, "offset": 0.3}, edge={"kind": "line"}), small(layers=small()["layers"])]
    for n, spec, part in [(n, s, p) for n, s in enumerate(specs) for p in (1, 0.75, 0.5, 0.25)]:
        s = Scene(spec)
        for t in (0.3, 1.1, 2.9, 3.2):
            if t >= s.duration: continue
            full = s.render(t)
            with graphics.quick(part): fast = s.render(t, scale=part)
            assert fast.size == (round(1920 * part), round(1080 * part))
            off = abs(pixels(full) - pixels(fast)).max(2)
            assert (off > 40).mean() < 0.01, (n, part, t, (off > 40).mean())


def test_a_finished_frame_is_not_touched_by_the_preview():
    a = Scene(carousel()).render(2.9).tobytes(); s = Scene(carousel())
    with graphics.quick(0.5): s.render(2.9, scale=0.5); s.inside_has()
    assert s.render(2.9).tobytes() == a and not graphics._quick


def test_clips_are_read_small_and_stay_in_their_place():
    """A clip in a rough preview comes from a smaller reading of its file; whole, cropped and cut-out ones keep place and size."""
    from motion import video
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "c.mp4")
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=24:duration=1", "-pix_fmt", "yuv420p", p], check=True)
        os.environ["WEMOTION_CACHE"] = d
        cut = {"mask": "points", "points": [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]}
        for spec in ({"width": 1920}, {"width": 1500, "crop": [0.21, 0.13, 0.37, 0.61]}, {"width": 1920, "outline": cut}):
            src = video.VideoSource(p, spec); full = src.frame(0.5); assert full.size == src.size
            for part in (0.75, 0.5, 0.25):
                with graphics.quick(part): im = src.frame(0.5)
                if "outline" in spec: assert im.tobytes() == full.tobytes(); continue
                assert im.size == (round(src.w * part), round(src.h * part)), (spec, part, im.size)
                want, got = (np.asarray(x.convert("L"), float) for x in (full.resize(im.size, Image.LANCZOS), im))
                off = lambda dx, dy: abs(np.roll(got, (dy, dx), (0, 1)) - want)[2:-2, 2:-2].mean()
                assert off(0, 0) < 0.6 * min(off(1, 0), off(-1, 0), off(0, 1), off(0, -1)), (spec, part, off(0, 0), off(1, 0), off(0, 1))   # not a pixel aside
        del os.environ["WEMOTION_CACHE"]


def ask(reqs):
    with tempfile.TemporaryDirectory() as d:
        lines = "".join(json.dumps({"id": i, "cmd": "still", "path": os.path.join(d, "p.png"), **r}) + "\n" for i, r in enumerate(reqs))
        out = subprocess.run([sys.executable, "-m", "motion", "--serve"], input=lines, capture_output=True, text=True, cwd=ROOT).stdout
    return [json.loads(x) for x in out.splitlines()]


def test_the_answers_follow_every_change():
    """What the lists of effects are made of: the same after each edit as if the project was opened anew."""
    plain = {"width": 1920, "height": 1080, "duration": 4, "layers": [box(960, 1920, 1080)]}
    figure = {**plain, "layers": [*plain["layers"], box(500, **{"in": {"preset": "pop"}})]}
    grown = {**figure, "layers": [figure["layers"][0], {**figure["layers"][1], "size": [1920, 1080], "position": [960, 540]}]}
    inside = {"width": 1920, "height": 1080, "layers": [screen(box(500))]}
    empty = {"width": 1920, "height": 1080, "layers": [screen()]}
    steps = [plain, figure, grown, figure, inside, empty, carousel(), carousel(carousel={"begin": "seen"}), plain, carousel(inside_effects=[{"effect": "blur"}])]
    keys = ("layout", "inside_moments", "inside_roles", "duration", "warnings")
    got = ask([{"scene": s, "t": 1.0 + i / 10, "preview": 0.5} for s in steps for i in range(2)])
    for i, s in enumerate(steps):
        new = ask([{"scene": s, "t": 1.0}])[0]
        for r in got[2 * i:2 * i + 2]: assert r["ok"] and {k: r[k] for k in keys} == {k: new[k] for k in keys}, (i, r)
    assert got[0]["inside_moments"] is None and got[2]["inside_moments"] and got[4]["inside_moments"] is None   # the list does change


def test_it_says_whether_clips_are_still_made_ready():
    """The wheel in the editor goes round until the clips ahead of the playhead are unpacked."""
    with tempfile.TemporaryDirectory() as d:
        clip = os.path.join(d, "a.mp4"); subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=24:duration=20", "-pix_fmt", "yuv420p", clip], check=True)
        spec = {"width": 640, "height": 360, "duration": 20, "layers": [{"type": "video", "src": clip, "position": [320, 180]}]}
        p = subprocess.Popen([sys.executable, "-m", "motion", "--serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, cwd=ROOT, env={**os.environ, "WEMOTION_CACHE": os.path.join(d, "cache")})
        def say(**r): p.stdin.write(json.dumps({"id": 1, **r}) + "\n"); p.stdin.flush(); return json.loads(p.stdout.readline())
        assert say(cmd="ahead")["ahead"] is False      # nothing is open
        still = dict(cmd="still", scene=spec, path=os.path.join(d, "p"), preview=0.5)
        assert say(**still, t=0, rest=True)["ahead"] is False and say(**still, t=0)["ahead"] is True      # at rest nothing is unpacked ahead
        end = time.time() + 30
        while say(cmd="ahead")["ahead"]: assert time.time() < end; time.sleep(0.1)
        assert say(**still, t=15)["ahead"] is True     # from a new place it looks once more, all is there
        p.stdin.close(); p.wait()


def test_a_full_frame_gives_way():
    """While nothing moves the full frame is drawn. Somebody who asks for another moment does not wait for the end of it, and what was ready of it is not lost."""
    from motion import paper, svg
    with tempfile.TemporaryDirectory() as d:
        ls = []
        for i in range(4):
            with open(os.path.join(d, f"{i}.svg"), "w") as f: f.write(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100"><circle cx="50" cy="50" r="{20 + i}" fill="#3366CC"/></svg>')
            ls.append({"type": "svg", "src": f"{i}.svg", "width": 200, "position": [300 + 400 * i, 500]})
        spec = {"width": 1920, "height": 1080, "duration": 4, "layers": [{"type": "slide", "start": 0, "duration": 4, "scale": 2, "clock": "project", "layers": ls}]}
        want = Scene(spec, d).render(1.0).tobytes(); paper._memo.clear()
        s, n, real = Scene(spec, d), [0], svg.ResvgRenderer.render
        def count(self, *a, **k): n[0] += 1; return real(self, *a, **k)
        svg.ResvgRenderer.render = count
        try:
            s.render(1.0, scale=0.25); paper._memo.clear(); n[0] = 0
            for done in (2, 3):
                try:
                    with graphics.giving_way(lambda: n[0] >= done): s.render(1.0)
                    assert False, "it did not give way"
                except graphics.GaveWay: assert n[0] == done
            assert s.render(1.0).tobytes() == want and n[0] == 4      # each was drawn once, and the picture is whole
        finally: svg.ResvgRenderer.render = real
        p = subprocess.Popen([sys.executable, "-m", "motion", "--serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, cwd=ROOT)
        still = dict(cmd="still", scene=spec, base=d, path=os.path.join(d, "p"), t=1, preview=1)
        out = p.communicate("".join(json.dumps(r) + "\n" for r in ({"id": 1, **still, "gives_way": True}, {"cmd": "hurry"}, {"id": 2, **still}, {"id": 3, **still, "gives_way": True})))[0]
        a, b, c = map(json.loads, out.splitlines())
        assert a == {"ok": True, "gave_way": True, "id": 1} and b["id"] == 2 and b["size"] and c["id"] == 3 and c["size"], (a, b, c)


if __name__ == "__main__":
    for n, f in list(globals().items()):
        if n.startswith("test_"): f(); print("ok", n)
