"""Workspaces, the folders of the project list in the app: `workspaces.json` in the library. Only names; no project folder is moved.

    {"workspaces": [{"name": "Tests", "projects": ["Plop", "Slides Demo"]}]}

    python -m motion --projects [--without Tests]   the library, workspace by workspace
    python -m motion --put "Slides Demo" Tests      into a workspace, made when it is not there; "" takes it out"""
import json, os, tempfile, unicodedata


def same(name): return unicodedata.normalize("NFC", name)      # a folder name may come with its accents apart


def load(root):
    p = os.path.join(root, "workspaces.json")
    if not os.path.exists(p): return []
    try:
        with open(p, encoding="utf-8") as f: return [{"name": w["name"], "projects": [str(x) for x in w.get("projects") or []]} for w in json.load(f)["workspaces"]]
    except (OSError, ValueError, KeyError, TypeError, AttributeError): raise ValueError(f"{p} cannot be read, it is left as it is") from None


def inside(root, names):
    """The projects that lie in the workspaces of these names."""
    if not names: return set()
    names = {same(n).lower() for n in names}
    return {same(p) for w in load(root) if same(w["name"]).lower() in names for p in w["projects"]}


def projects(root): return [n for n in sorted(os.listdir(root)) if os.path.isfile(os.path.join(root, n, "scene.yaml"))] if os.path.isdir(root) else []


def listing(root, without=()):
    ws, names = load(root), projects(root); left = inside(root, without); hidden = {same(n).lower() for n in without}
    of = {same(p): w["name"] for w in ws for p in w["projects"]}
    out = [n for n in names if same(n) not in of]
    for w in ws:
        if same(w["name"]).lower() in hidden: continue
        out += [f"{w['name']}/"] + [f"  {n}" for n in names if of.get(same(n)) == w["name"] and same(n) not in left]
    return "\n".join(out) or "No projects."


def put(root, project, workspace):
    name = next((n for n in projects(root) if same(n) == same(project)), None)
    if not name: raise ValueError(f"no project “{project}” in {root}")
    ws = load(root); was = next((w for w in ws if same(w["name"]).lower() == same(workspace).lower()), None)
    for w in ws: w["projects"] = [p for p in w["projects"] if same(p) != same(name)]
    if workspace:
        if not was: was = {"name": workspace, "projects": []}; ws.append(was)
        was["projects"].append(name)
    fd, tmp = tempfile.mkstemp(dir=root, prefix=".workspaces")
    with os.fdopen(fd, "w", encoding="utf-8") as f: json.dump({"workspaces": ws}, f, ensure_ascii=False, indent=2)
    os.chmod(tmp, 0o644); os.replace(tmp, os.path.join(root, "workspaces.json"))
    return f"{name}: {was['name'] if was else 'no workspace'}"
