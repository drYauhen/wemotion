"""Files of a project that were renamed or moved are found again.

`links.json` beside a scene remembers every picture, clip and song the project uses: path, Google Drive ID, size and content hash. It is refreshed
when the app opens or saves the project. When a file is not at its path any more, opening the project looks for it:
  1. by the Google Drive ID, which survives rename and move (Drive keeps it on the Mac as a file attribute, no internet needed)
  2. by size + content, in the project, the library and on Google Drive
and writes the new path into the scene. A PNG, MP4 or MOV is also compared by its picture and sound
data alone: notes written into the file may change.

The files that lie outside the project are also listed in ~/Library/Application Support/WeSang/Links: PinShell warns before one is renamed,
moved or deleted.

    python -m motion --links                the same for all projects of the library, and what is still missing
    python -m motion --links --whole-disk   the rescue plan without Google Drive: by content in the home folder and on other disks

The Blender add-on (wesang-blender-tools, links.py) does the same for edits and has the same hash; PinShell has it too (FileFingerprint)."""
import ctypes, glob, hashlib, json, os, stat, unicodedata

FILE = "links.json"
DRIVE_ID = b"com.google.drivefs.item-id#S"
HEAD, TAIL = 1_048_576, 65_536
MEDIA = {".mp4", ".mov", ".m4v", ".mkv", ".webm", ".avi", ".png", ".jpg", ".jpeg", ".webp", ".tif", ".tiff", ".svg", ".gif",
         ".exr", ".wav", ".mp3", ".m4a", ".aac", ".aif", ".aiff", ".flac", ".ogg"}

try:
    _libc = ctypes.CDLL(None)
    _libc.getxattr.restype = ctypes.c_ssize_t
    _libc.getxattr.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_uint32, ctypes.c_int)
except Exception:
    _libc = None


def drive_id(path):
    """Google Drive ID of a synced file, "" when there is none."""
    if _libc is None:
        return ""
    buf = ctypes.create_string_buffer(256)
    n = _libc.getxattr(os.fsencode(path), DRIVE_ID, buf, 256, 0, 0)
    return buf.raw[:n].decode("ascii", "ignore") if n > 0 else ""


def quick_hash(path):
    """The same hash as PinShell's FileFingerprint: size + first 1 MB + last 64 KB."""
    size = os.path.getsize(path)
    h = hashlib.sha256(str(size).encode())
    with open(path, "rb") as f:
        h.update(f.read(HEAD))
        if size > HEAD + TAIL:
            f.seek(size - TAIL)
            h.update(f.read(TAIL))
    return h.hexdigest()[:32]


def png_picture(path, header_only=False):
    """(header, hash) of a PNG's picture data alone: stays the same when text (roles, prompts) is written into the file."""
    with open(path, "rb") as f:
        if f.read(8) != b"\x89PNG\r\n\x1a\n":
            return "", ""
        header, h = "", hashlib.sha256()
        while len(head := f.read(8)) == 8:
            n, kind = int.from_bytes(head[:4], "big"), head[4:]
            if kind == b"IHDR":
                header = f.read(n).hex()
                if header_only:
                    return header, ""
                f.seek(4, 1)
            elif kind in (b"IDAT", b"PLTE", b"tRNS"):     # pixels, palette, transparency
                h.update(f.read(n))
                f.seek(4, 1)
            elif kind == b"IEND":
                break
            else:
                f.seek(n + 4, 1)
    return header, h.hexdigest()[:32]


def mp4_picture(path, header_only=False):
    """The same for MP4 and MOV: (size, hash) of the picture and sound data alone, whatever notes are written beside it. As quick as quick_hash."""
    sizes, h, end = [], hashlib.sha256(), os.path.getsize(path)
    with open(path, "rb") as f:
        at = 0
        while at + 8 <= end:
            f.seek(at)
            head = f.read(16)
            n, kind, skip = int.from_bytes(head[:4], "big"), head[4:8], 8
            if n == 1:
                n, skip = int.from_bytes(head[8:16], "big"), 16
            elif n == 0:                                   # up to the end of the file
                n = end - at
            if n < skip or at + n > end or (at == 0 and kind not in (b"ftyp", b"wide", b"mdat", b"moov", b"free", b"skip")):
                return "", ""                              # not such a file, or a damaged one
            if kind == b"mdat":
                size = n - skip
                sizes.append(str(size))
                if not header_only:
                    f.seek(at + skip)
                    h.update(f.read(min(size, HEAD)))
                    if size > HEAD + TAIL:
                        f.seek(at + n - TAIL)
                        h.update(f.read(TAIL))
            at += n
    return " ".join(sizes), h.hexdigest()[:32] if sizes and not header_only else ""


PICTURE = {".png": png_picture, ".mp4": mp4_picture, ".mov": mp4_picture, ".m4v": mp4_picture, ".m4a": mp4_picture}


def picture(path, header_only=False):
    """(header, hash) without the texts in the file; ("", "") for a kind of file that has none of its own."""
    read = PICTURE.get(os.path.splitext(path)[1].lower())
    return read(path, header_only) if read else ("", "")


def identity(path, old=None):
    """What we remember about a file; hashed again only when its size or date changed."""
    st = os.stat(path)
    if old and old.get("size") == st.st_size and old.get("mtime") == st.st_mtime and old.get("hash") and "picture" in old:
        rec = dict(old)
    else:
        rec = {"size": st.st_size, "mtime": st.st_mtime, "hash": quick_hash(path), "picture": list(picture(path))}
    rec["abs"], rec["drive"] = path, drive_id(path)
    return rec


def same_content(path, rec):
    try:
        if os.path.getsize(path) == rec["size"] and quick_hash(path) == rec["hash"]:
            return True
        header, content = rec.get("picture") or ("", "")
        return bool(content) and picture(path, True)[0] == header and picture(path)[1] == content
    except OSError:
        pass
    return False

def shared_folder():
    return os.environ.get("WESANG_LINKS") or os.path.expanduser("~/Library/Application Support/WeSang/Links")


def tell(app, project, name, records):
    """Tell PinShell which files this project uses: one small list per project, replaced on every save."""
    if not os.environ.get("WESANG_LINKS") and os.path.realpath(project).startswith(("/private/tmp/", "/private/var/")):
        return                                     # tests and throwaway copies
    files = [{k: r.get(k) for k in ("drive", "size", "hash")} | {"path": r["abs"]} for r in records]
    new = json.dumps({"app": app, "project": project, "name": name, "files": sorted(files, key=lambda f: f["path"])}, ensure_ascii=False, indent=1)
    to = os.path.join(shared_folder(), hashlib.sha256(project.encode()).hexdigest()[:20] + ".json")
    try:
        with open(to, encoding="utf-8") as f:
            if f.read() == new:
                return
    except OSError:
        pass
    os.makedirs(shared_folder(), exist_ok=True)
    with open(to + ".new", "w", encoding="utf-8") as f:
        f.write(new)
    os.replace(to + ".new", to)


def drive_roots():
    home = os.path.expanduser("~")
    return [p for p in glob.glob(home + "/Library/CloudStorage/GoogleDrive-*/*") if os.path.isdir(p) and not os.path.basename(p).startswith(".")]


def disk_roots():
    """Home and other disks. ~/Library holds caches of apps, only the cloud folders in it can hold media."""
    home = os.path.expanduser("~")
    others = [p for p in glob.glob("/Volumes/*") if os.path.isdir(p) and not os.path.islink(p)]
    return [home, *glob.glob(home + "/Library/CloudStorage/*"), *others]


def media_files(roots):
    seen, library = set(), os.path.expanduser("~/Library")
    for root in roots:
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if not x.startswith(".") and os.path.join(d, x) != library]
            for f in files:
                if os.path.splitext(f)[1].lower() in MEDIA:
                    p = os.path.join(d, f)
                    if p not in seen:
                        seen.add(p)
                        yield p


def _in(path, *folders):
    return any(x in folders for x in path.split(os.sep))


def _plain(name):
    return unicodedata.normalize("NFC", name).lower()


def find(wanted, roots, by_name=False):
    """wanted: {stored path: what is remembered or None} -> ({stored path: (file, how)}, {stored path: file in a Trash})."""
    found, trashed, left = {}, {}, {}
    for raw, rec in wanted.items():
        if rec and os.path.isfile(rec["abs"]) and same_content(rec["abs"], rec):
            found[raw] = (rec["abs"], "old place")
        else:
            left[raw] = rec
    if not left:
        return found, trashed
    known = {raw: r for raw, r in left.items() if r}
    ids = {r["drive"] for r in known.values() if r["drive"]}
    sizes = {r["size"] for r in known.values()}
    headers = {r["picture"][0] for r in known.values() if r.get("picture") and r["picture"][1]}
    names = {_plain(os.path.basename(raw)) for raw in left}
    by_id, by_size, by_head, same_name = {}, {}, {}, {}
    for p in media_files(roots):
        try:
            st = os.stat(p)
        except OSError:
            continue
        if ids and (i := drive_id(p)) in ids:
            by_id.setdefault(i, []).append(p)
        if st.st_size in sizes:
            by_size.setdefault(st.st_size, []).append(p)
        if headers and os.path.splitext(p)[1].lower() in PICTURE and not getattr(st, "st_flags", 0) & getattr(stat, "SF_DATALESS", 0x40000000):
            try:                                   # (a file that is only in the cloud is not downloaded for this)
                h = picture(p, True)[0]
            except OSError:
                h = ""
            if h in headers:
                by_head.setdefault(h, []).append(p)
        if _plain(os.path.basename(p)) in names:
            same_name.setdefault(_plain(os.path.basename(p)), []).append(p)

    for raw, rec in left.items():
        name = _plain(os.path.basename(raw))
        best = lambda ps: sorted(ps, key=lambda p: (_in(p, "_to_delete"), _plain(os.path.basename(p)) != name, len(p), p))
        hits, how = [], ""
        if rec:
            mine = by_id.get(rec["drive"], []) if rec["drive"] else []
            same = [p for p in mine if same_content(p, rec)]        # a copy can carry the ID of its original
            if same:
                hits, how = same, "Drive ID"
            if not [p for p in hits if not _in(p, "_Trash", ".Trash")]:
                more = by_size.get(rec["size"], []) + (by_head.get(rec["picture"][0], []) if rec.get("picture") else [])
                same = [p for p in dict.fromkeys(more) if same_content(p, rec)]
                if same:
                    hits, how = hits + same, "content"
            if not hits and len(mine) == 1:
                hits, how = mine, "Drive ID, content changed"
        elif by_name:
            hits, how = same_name.get(name, []), "name"
        live = [p for p in hits if not _in(p, "_Trash", ".Trash")]
        if how == "name" and len(live) > 1:
            continue                               # which of them it was is not for us to guess
        if live:
            found[raw] = (best(live)[0], how)
        elif hits:
            trashed[raw] = hits[0]
    return found, trashed


def _places(o):
    """(the dict, its key) of every path to a media file in a scene."""
    if isinstance(o, dict):
        for k, v in o.items():
            if k in ("src", "audio") and isinstance(v, str):
                if os.path.splitext(v)[1].lower() in MEDIA: yield o, k
            else: yield from _places(v)
    elif isinstance(o, list):
        for x in o: yield from _places(x)


def _at(raw, folder):
    from .scene import resolve
    return os.path.abspath(resolve(raw, {"_base": folder}))


def load(folder):
    try:
        with open(os.path.join(folder, FILE), encoding="utf-8") as f: d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError): return {}


def _write(folder, store):
    to = os.path.join(folder, FILE)
    with open(to + ".new", "w", encoding="utf-8") as f: json.dump(store, f, ensure_ascii=False, indent=1)
    os.replace(to + ".new", to)


def remember(spec, folder):
    """Refresh what is known about the files. A missing file keeps what was known, so it can still be found."""
    old, new = load(folder), {}
    for d, k in _places(spec):
        raw = d[k]
        if raw in new: continue
        path, rec = _at(raw, folder), old.get(raw)
        try: rec = identity(path, rec) if os.path.isfile(path) else rec
        except OSError: pass
        if rec: new[raw] = rec
    if new != old: _write(folder, new)
    folder = os.path.abspath(folder)       # copies inside the project are its own, nobody renames them in PinShell
    tell("WeMotion", folder, os.path.basename(folder), [r for r in new.values() if not r["abs"].startswith(folder + os.sep)])


def missing(spec, folder): return sorted({d[k] for d, k in _places(spec) if not os.path.isfile(_at(d[k], folder))})


def heal(spec, folder, roots=None, by_name=False):
    """Points the scene at files that were renamed or moved. -> (lines on what was found, paths still missing). Changes `spec`."""
    lost = missing(spec, folder)
    if not lost: return [], []
    folder = os.path.abspath(folder); store = load(folder)
    wanted = {raw: store.get(raw) for raw in lost}; found, trashed = {}, {}
    for where in ([folder], roots or [os.path.dirname(folder), *drive_roots()]):   # its own folder first: another project can hold the same picture
        got, bin_ = find({raw: r for raw, r in wanted.items() if raw not in found}, where, by_name); found.update(got); trashed.update(bin_)
    trashed = {raw: p for raw, p in trashed.items() if raw not in found}
    new = {raw: os.path.relpath(p, folder) if p.startswith(folder + os.sep) else p for raw, (p, _) in found.items()}
    for d, k in list(_places(spec)):
        if d[k] in new: d[k] = new[d[k]]
    for raw, to in new.items():
        if raw in store: store[to] = {**store.pop(raw), "abs": found[raw][0]}
    if new: _write(folder, store)
    lines = [f"Found by {how}: {os.path.basename(raw)} -> {new[raw]}" for raw, (_, how) in found.items()]
    return lines + [f"In the Trash, put it back: {os.path.basename(p)}" for p in trashed.values()], [r for r in lost if r not in found]


def opened(spec, path):
    """When the app opens a project: find what is lost, write the new paths, remember the rest. Never stands in the way of opening."""
    if os.path.basename(path) != "scene.yaml": return []
    folder = os.path.dirname(os.path.abspath(path))
    try:
        lines, _ = heal(spec, folder)
        if any(x.startswith("Found") for x in lines):
            from .tools import save_yaml
            save_yaml(spec, path)
        remember(spec, folder); return lines
    except Exception as e: return [f"The search for moved files failed: {e}"]


def saved(spec, path):
    if os.path.basename(path) != "scene.yaml": return
    try: remember(spec, os.path.dirname(os.path.abspath(path)))
    except Exception: pass   # never stands in the way of saving


def library(root, whole_disk=False):
    """All projects of the library: remember their files, find the lost ones. Leave the project that is open in the app closed for this."""
    from .scene import load as read
    from .slides import upgrade
    from .tools import save_yaml
    out, count = [], 0
    for path in sorted(glob.glob(os.path.join(glob.escape(root), "*", "scene.yaml"))):
        folder = os.path.dirname(path); name = os.path.basename(folder); count += 1
        try:
            spec = read(path)
            if missing(spec, folder):
                spec = upgrade(spec)
                lines, left = heal(spec, folder, disk_roots() if whole_disk else None, by_name=True)
                if any(x.startswith("Found") for x in lines): save_yaml(spec, path)
                out += [f"{name}: {x}" for x in lines + [f"still missing: {r}" for r in left]]
            remember(spec, folder)
        except Exception as e: out.append(f"{name}: {type(e).__name__}: {e}")
    return "\n".join(out + [f"{count} projects looked at" + ("" if out else ", all files are in place")])
