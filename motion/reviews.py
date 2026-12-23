"""What was thought of finished projects: `review.json` beside a scene, written in the app (Stars and Notes).

    {"stars": 4, "summary": "what is special about it",
     "notes": [{"kind": "good" | "first" | "bad", "text": "...", "date": "2026-12-23", "slide": ["Three panels"], "from": 12.5, "to": 18}]}

stars: 0..5. slide: names from the project down to the slide the note is about; without it the project. from / to: seconds of that slide.

Reading all projects costs a lot, so there is a list, one line each, and the notes of one project when they are wanted:

    python -m motion --reviews                    all projects that have a review, the best first
    python -m motion --reviews "Too High to Cry"  the notes of one"""
import json, os
from . import looks, workspaces

KINDS = {"good": "worked", "first": "first time", "bad": "did not work"}


def library(): return os.environ.get("WEMOTION_LIBRARY") or os.path.dirname(looks.user_dir())


def load(folder):
    try:
        with open(os.path.join(folder, "review.json"), encoding="utf-8") as f: d = json.load(f)
        return d if isinstance(d, dict) else None
    except (OSError, ValueError): return None


def _stars(d): return f"{d['stars']}/5" if isinstance(d.get("stars"), int) else "-"
def _notes(d): return [n for n in d.get("notes") or [] if isinstance(n, dict) and n.get("text")]


def listing(root=None, without=()):
    root = root or library(); out = []; left = workspaces.inside(root, without)
    for name in sorted(os.listdir(root)) if os.path.isdir(root) else ():
        d = None if workspaces.same(name) in left else load(os.path.join(root, name))
        if not d: continue
        count = [f"{k} {v}" for k, v in ((t, sum(n.get("kind") == key for n in _notes(d))) for key, t in KINDS.items()) if v]
        out.append((-(d["stars"] if isinstance(d.get("stars"), int) else -1), f"{_stars(d):4} {name}" + (f": {d['summary']}" if d.get("summary") else "") + (f"  ({', '.join(count)})" if count else "")))
    return "\n".join(t for _, t in sorted(out)) or "No project has stars or notes yet."


def one(name, root=None):
    d = load(os.path.join(root or library(), name))
    if not d: return f"“{name}” has no stars or notes. `--reviews` without a name lists the projects that have."
    lines = [f"{name}: {_stars(d)}", *([d["summary"]] if d.get("summary") else [])]
    for n in _notes(d):
        t = "" if n.get("from") is None else f"{n['from']:g} s" if n.get("to") is None else f"{n['from']:g}-{n['to']:g} s"
        at = ", ".join(x for x in (" > ".join(map(str, n.get("slide") or [])), t) if x)
        lines.append(f"- {KINDS.get(n.get('kind'), 'note')}{f' [{at}]' if at else ''}: {n['text']}")
    return "\n".join(lines)
