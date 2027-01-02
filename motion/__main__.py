"""CLI:  python -m motion scenes/plop.yaml -f mov,webm,preview -o out
         python -m motion scenes/plop.yaml --still 1.2   # one PNG frame for a quick check
         python -m motion scenes/plop.yaml --check       # what is wrong in the file: misspelled keys, missing files (--json for programs)

         python -m motion scenes/plop.yaml --check-frames   # draws all of it small, also inside every transition: all errors with their seconds
         python -m motion scenes/plop.yaml --errors      # errors met in the project while somebody watched or rendered it, and whether they are still there
         python -m motion scenes/plop.yaml --here 12.5   # what is on the picture there, --marks: the same in short for all quick marks

         python -m motion --reviews ["Project"]          # stars and notes of finished projects: the list, or one project
         python -m motion --projects --without Tests     # the library by workspaces; --put "Project" Tests moves one
         python -m motion --links                        # find renamed or moved files of all projects (--whole-disk: by content, everywhere)

Helper modes for the GUI shell (app/):
         python -m motion --catalog                # JSON: presets, their params, easings, fonts
         python -m motion scene.yaml --to-json     # the scene as JSON on stdout
         python -m motion scene.json --save-yaml out.yaml
         python -m motion --serve                  # JSON lines on stdin -> replies on stdout (preview)"""
import argparse, json, multiprocessing, os, re, signal, sys, threading, time
from .scene import Scene, load
from .export import QUALITIES, Broken, export, give_up, mbps, new_sound
from . import looks, tools


def _ends_with(parent):
    """A render for the app ends when the app does, also when that crashes: nobody waits for it any more."""
    while os.getppid() == parent: time.sleep(0.5)
    _stop()


def _stop():
    """In a thread of its own: the main one may be waiting for the very thing that is ended here. Whatever goes wrong, the process ends."""
    try:
        give_up()
        for p in multiprocessing.active_children(): p.kill()    # to stop the pool in good order can hang: a process that was stopped keeps the lock of the others
    finally: os._exit(1)


def main():
    ap = argparse.ArgumentParser(prog="motion")
    ap.add_argument("scene", nargs="?"); ap.add_argument("-o", "--out", default="out")
    ap.add_argument("-f", "--formats", default="mp4", help="mp4: the finished video with its sound; mov, webm: transparent, without sound, for editing; png: frames; preview: a quick mp4; several with commas")
    ap.add_argument("--still", type=float, help="render a single frame at this second")
    ap.add_argument("--range", help="render only this part, in seconds: 44.1-74.4")
    ap.add_argument("--draft", action="store_true", help="quick look: half size, half fps")
    ap.add_argument("--scale", type=float, help="render size factor, e.g. 0.5")
    ap.add_argument("--fps", type=float, help="frames per second for this render")
    ap.add_argument("--quality", choices=list(QUALITIES), default="normal", help="of the mp4, the finished video"); ap.add_argument("--mbps", type=float, help="the same as a number: megabits a second; size of the file = this * seconds / 8")
    ap.add_argument("--picture-of", metavar="MP4", help="with -f preview: only the sound is new, the picture is taken from this preview of the same part")
    ap.add_argument("--progress", action="store_true", help="print PROGRESS i n while rendering")
    ap.add_argument("--catalog", action="store_true")
    ap.add_argument("--check", action="store_true", help="say what is wrong in the scene and stop; exit code 1 when there are errors")
    ap.add_argument("--check-frames", action="store_true", help="draw the whole project small and name all errors with their seconds; --range for a part; exit code 1 when there are errors")
    ap.add_argument("--opened", help=argparse.SUPPRESS)      # the slide of the project that the app renders alone, for the log of errors
    ap.add_argument("--errors", action="store_true", help="errors that were met in this project, and whether they are still there")
    ap.add_argument("--here", type=float, metavar="SECOND", help="what is on the picture at this second: layers, sizes, what covers what, what moves, the line that is sung")
    ap.add_argument("--marks", nargs="?", type=int, const=0, metavar="N", help="the quick marks of the project in short, or what is on the picture at one of them")
    ap.add_argument("--mouths", nargs="+", metavar="LAYER", help='find the mouths in a picture or a clip, the way to it by names or numbers: --mouths Page Bar "Bar clip"')
    ap.add_argument("--bubble-spot", nargs="+", metavar="LAYER", help="propose a free place for a speech bubble that is in the scene, the way to it by names or numbers")
    ap.add_argument("--words", nargs="*", metavar="SLIDE", help="the words and beats of the song with their seconds, in the project or in a slide: marks for `pin`")
    ap.add_argument("--templates", nargs="?", const="", metavar="NAME", help="ready stagings: what happens in them, when to take them, their places and styles; with a name also a picture into -o")
    ap.add_argument("--use-template", metavar="NAME", help="put a template on top of the scene file, as a slide; with --line or --at, --style, --place. The file is written anew, comments in it are lost")
    ap.add_argument("--line", help="with --use-template: the whole line of the song it is made for"); ap.add_argument("--to-line", help="and the last one, when it is made for several")
    ap.add_argument("--at", type=float, metavar="SECOND", help="with --use-template: where it begins without a line, or which of the same lines is meant"); ap.add_argument("--text", help='without a line: "GO GO | GIRL"')
    ap.add_argument("--place", action="append", default=[], metavar="PLACE=FILE", help="what stands in a place of the template; FILE@1.2 = the clip begins at its second 1.2"); ap.add_argument("--style", help="with --use-template: its style"); ap.add_argument("--colors", metavar="SET", help="with --use-template, for scenery: a ready set of six colors by its name, or `project`")
    ap.add_argument("--restyle", nargs="+", metavar=("STYLE", "SLIDE"), help="give everything with a `role` in the scene, or in one slide, the look of another style; the file is written anew")
    ap.add_argument("--over", action="store_true", help="with --restyle: also what was changed by hand")
    ap.add_argument("--notes", nargs="+", metavar="FILE", help="what pictures and clips say about themselves: spoiled seconds, what to hide")
    ap.add_argument("--json", action="store_true", help="with --check: the findings as JSON")
    ap.add_argument("--reviews", nargs="?", const="", metavar="PROJECT", help="stars and notes of the projects in the library, one line each, or all notes of one")
    ap.add_argument("--projects", action="store_true", help="the projects of the library by workspaces")
    ap.add_argument("--without", action="append", default=[], metavar="WORKSPACE", help="with --projects and --reviews: leave a workspace out")
    ap.add_argument("--put", nargs=2, metavar=("PROJECT", "WORKSPACE"), help='put a project into a workspace; "" takes it out')
    ap.add_argument("--links", action="store_true", help="find renamed or moved files of all projects in the library, remember the rest")
    ap.add_argument("--whole-disk", action="store_true", help="with --links: look by content in the home folder and on other disks, slow")
    ap.add_argument("--to-json", action="store_true")
    ap.add_argument("--save-yaml", metavar="PATH")
    ap.add_argument("--serve", action="store_true")
    ap.add_argument("--base", help="folder for relative asset paths (default: the scene file's folder)")
    a = ap.parse_args()
    if a.progress: threading.Thread(target=_ends_with, args=(os.getppid(),), daemon=True).start(); signal.signal(signal.SIGTERM, lambda *_: threading.Thread(target=_stop, daemon=True).start())

    if a.catalog: print(json.dumps(tools.catalog(), ensure_ascii=False)); return
    if a.serve: tools.serve(); return
    if a.notes:
        from . import notes
        for f in a.notes: print(f"{f}\n{notes.read(f) or 'nothing noted'}\n")
        return
    os.environ.setdefault("WEMOTION_LOOKS", looks.user_dir())   # the user's own effects and shapes lie beside the looks
    if a.reviews is not None:
        from . import reviews
        print(reviews.one(a.reviews) if a.reviews else reviews.listing(without=a.without)); return
    if a.templates is not None:
        import base64
        from .agent import Say, Work
        try: got = Work().templates(a.templates or None)
        except Say as e: sys.exit(str(e))
        for x in got:
            if x["type"] == "text": print(x["text"]); continue
            os.makedirs(a.out, exist_ok=True); p = os.path.join(a.out, f"template {a.templates}.jpg")
            with open(p, "wb") as f: f.write(base64.b64decode(x["data"]))
            print(p)
        return
    if a.links:
        from . import links, reviews
        print(links.library(reviews.library(), a.whole_disk)); return
    if a.projects or a.put:
        from . import reviews, workspaces
        root = reviews.library()
        try: print(workspaces.put(root, *a.put) if a.put else workspaces.listing(root, a.without)); return
        except ValueError as e: sys.exit(str(e))
    if not a.scene: ap.error("a scene file is required")
    spec = load(a.scene); name = os.path.splitext(os.path.basename(a.scene))[0]
    if a.to_json: print(json.dumps(spec, ensure_ascii=False)); return
    if a.save_yaml: tools.save_yaml(spec, a.save_yaml); print(a.save_yaml); return

    if a.words is not None:
        from .agent import Say, Work
        try: print(Work().words(spec, a.base or os.path.dirname(os.path.abspath(a.scene)), a.words)); return
        except Say as e: sys.exit(str(e))
    if a.use_template or a.restyle:
        from .agent import Say, Work
        folder = a.base or os.path.dirname(os.path.abspath(a.scene))
        try:
            if a.restyle: spec, said = Work().restyle(spec, a.restyle[1:], a.restyle[0], a.over); said = [said]
            else:
                l, styles, said = Work().use_template(spec, folder, a.use_template, line=a.line, to_line=a.to_line, start=a.at, text=a.text, style=a.style, colors=a.colors, files={n: {"src": f, **({"from": float(t)} if t else {})} for p in a.place for n, _, f in [p.partition("=")] for f, _, t in [f.rpartition("@") if re.search(r"@[\d.]+$", f) else (f, "", "")]})
                spec.setdefault("layers", []).append(l); spec["styles"] = {**styles, **(spec.get("styles") or {})}; said = [f"“{l['name']}” stands at {l['start']:g}-{l['start'] + l['duration']:.2f} s", *said]
                if not spec["styles"]: del spec["styles"]
        except Say as e: sys.exit(str(e))
        tools.save_yaml(spec, a.scene); print("\n".join(said)); return
    if a.mouths or a.bubble_spot:
        from .agent import Say, Work
        try: print((Work().mouths if a.mouths else Work().bubble_spot)(spec, a.base or os.path.dirname(os.path.abspath(a.scene)), a.mouths or a.bubble_spot))
        except Say as e: sys.exit(str(e))
        return
    base = a.base or os.path.dirname(os.path.abspath(a.scene))
    if a.errors:
        from . import trouble
        print(trouble.listing(spec, base)); return
    if a.here is not None or a.marks is not None:
        import base64
        from .agent import Say, Work
        try: got = Work().quick_marks(spec, base) if a.marks == 0 else Work().here(spec, base, time=a.here, mark=a.marks)
        except Say as e: sys.exit(str(e))
        for x in got:
            if x["type"] == "text": print(x["text"]); continue
            os.makedirs(a.out, exist_ok=True); p = os.path.join(a.out, f"{name}_{'marks' if a.marks == 0 else f'mark{a.marks}' if a.marks else f'{a.here:.2f}s'}.jpg")
            with open(p, "wb") as f: f.write(base64.b64decode(x["data"]))
            print(p)
        return
    if a.check_frames:
        from . import check, walk
        said = [x for x in check.check(spec, base, build=False) if x["level"] == "error"]
        if said: print(check.report(said))
        t0, t1 = (float(x) for x in a.range.replace(":", "-").split("-", 1)) if a.range else (0.0, None)
        r = walk.walk(spec, base, t0, t1); print(walk.report(r)); sys.exit(bool(said or r["errors"]))
    if a.check:
        from . import check
        found = check.check(spec, a.base or os.path.dirname(os.path.abspath(a.scene)))
        print(json.dumps(found, ensure_ascii=False) if a.json else check.report(found)); sys.exit(any(x["level"] == "error" for x in found))

    sc = Scene(spec, a.base or os.path.dirname(os.path.abspath(a.scene)))
    for w in sc.warnings: print("WARNING", w, file=sys.stderr)
    os.makedirs(a.out, exist_ok=True)
    scale = a.scale or (0.5 if a.draft else 1.0)
    fps = a.fps or (sc.fps / 2 if a.draft else None)
    if a.still is not None:
        p = os.path.join(a.out, f"{name}_{a.still:.2f}s.png"); sc.render(a.still, scale=scale).save(p); print(p); return
    t0, t1 = 0.0, None
    if a.range:
        t0, t1 = (float(x) for x in a.range.replace(":", "-").split("-", 1))
        name += f"_{t0:g}-{t1:g}s"
    if a.draft: name += "_draft"
    t = time.time()
    cb = None
    if a.progress:
        def cb(i, n): print(f"PROGRESS {i} {n}", flush=True)
    if a.picture_of: print(new_sound(sc, a.picture_of, os.path.join(a.out, f"{name}_preview.mp4"), t0, t1), flush=True); return
    try: made = export(sc, a.out, name, a.formats.split(","), sc.spec.get("preview_bg") or "#2B2F3A", progress=cb, t0=t0, t1=t1, scale=scale, fps=fps, rate=a.mbps or mbps(a.quality, sc.w * scale, sc.h * scale, fps or sc.fps))
    except Broken as e:
        from . import trouble
        o = json.loads(a.opened or "{}"); trouble.note(e.x, base, e.t, o.get("slide") or (), o.get("origin") or 0, during="render")
        sys.exit(str(e) if a.progress else f"{e}\n({e.x['what']}{' at ' + e.x['trace'][-1] if e.x['trace'] else ''})")
    for p in made: print(p, flush=True)
    print(f"done in {time.time() - t:.1f} s")


main()
