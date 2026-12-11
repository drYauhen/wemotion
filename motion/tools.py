"""Служебные функции для графической оболочки: каталог пресетов, сохранение YAML, режим сервера превью."""
import ast, glob, inspect, json, os, re, sys, traceback
from . import easing, presets
from .graphics import FONT_DIRS

_PARAM_RE = re.compile(r'k\.get\(\s*"(\w+)"\s*,\s*([^()]+?|\[[^\]]*\])\s*\)')


def _params(fn):
    """Параметры пресета и их значения по умолчанию — вытаскиваются из k.get("имя", default) в коде."""
    out = {}
    for name, default in _PARAM_RE.findall(inspect.getsource(fn)):
        try: out.setdefault(name, ast.literal_eval(default))
        except Exception: out.setdefault(name, default)
    return out


def _doc(fn):
    return (inspect.getdoc(fn) or "").split("\n")[0]


def fonts():
    names = set()
    for d in FONT_DIRS:
        if not os.path.isdir(d): continue
        for ext in ("ttf", "otf", "ttc"):
            for p in glob.glob(os.path.join(d, "**", f"*.{ext}"), recursive=True):
                names.add(os.path.splitext(os.path.basename(p))[0])
    return sorted(names, key=str.lower)


def catalog():
    return {
        "enter": [{"name": n, "easing": presets.DEFAULTS[n]["easing"], "pivot": presets.DEFAULTS[n]["pivot"],
                   "params": _params(fn), "doc": _doc(fn)} for n, fn in presets.ENTER.items()],
        "idle": [{"name": n, "params": _params(fn), "doc": _doc(fn)} for n, fn in presets.IDLE.items()],
        "easings": list(easing.EASINGS),
        "formats": ["mov", "webm", "png", "preview"],
        "fonts": fonts(),
    }


# порядок ключей в сохранённом YAML — чтобы файл читался глазами
_ORDER = ["type", "text", "src", "shape", "font", "size", "width", "scale", "radius", "line_height", "tracking",
          "align", "position", "pivot", "color", "gradient", "stroke", "shadow", "split", "seed", "start",
          "in", "idle", "out"]
_SCENE_ORDER = ["width", "height", "fps", "duration", "preview_bg", "layers"]


def _ordered(d, order):
    keys = [k for k in order if k in d] + [k for k in d if k not in order]
    return {k: d[k] for k in keys}


def save_yaml(spec, path):
    import yaml
    spec = _ordered(spec, _SCENE_ORDER)
    spec["layers"] = [_ordered(l, _ORDER) for l in spec.get("layers", [])]
    class Dumper(yaml.SafeDumper): pass
    def _str(d, v):  # многострочный текст — блоком |, а не в кавычках с пустыми строками
        return d.represent_scalar("tag:yaml.org,2002:str", v, style="|" if "\n" in v else None)
    Dumper.add_representer(str, _str)
    with open(path, "w", encoding="utf-8") as f:
        yaml.dump(spec, f, Dumper=Dumper, allow_unicode=True, sort_keys=False, default_flow_style=None, width=120)


def serve():
    """Читает по строке JSON из stdin, отвечает строкой JSON в stdout.
    {"id": 1, "cmd": "still", "scene": {...}, "t": 1.2, "path": "/tmp/f.png"}
    {"id": 2, "cmd": "catalog"}"""
    from .scene import Scene
    cache_key, scene = None, None
    out = sys.stdout
    for line in sys.stdin:
        line = line.strip()
        if not line: continue
        req = {}
        try:
            req = json.loads(line)
            cmd = req.get("cmd")
            if cmd == "still":
                key = json.dumps(req["scene"], sort_keys=True)
                if key != cache_key: scene, cache_key = Scene(req["scene"]), key
                img = scene.render(float(req.get("t", 0)))
                if req.get("max_width") and img.width > req["max_width"]:
                    k = req["max_width"] / img.width
                    img = img.resize((round(img.width * k), round(img.height * k)))
                img.save(req["path"])
                resp = {"ok": True, "path": req["path"], "frames": scene.frames}
            elif cmd == "catalog":
                resp = {"ok": True, "catalog": catalog()}
            elif cmd == "save_yaml":
                save_yaml(req["scene"], req["path"]); resp = {"ok": True, "path": req["path"]}
            elif cmd == "load":
                from .scene import load
                resp = {"ok": True, "scene": load(req["path"])}
            else:
                resp = {"ok": False, "error": f"неизвестная команда {cmd}"}
        except Exception as e:
            cache_key = None
            resp = {"ok": False, "error": f"{type(e).__name__}: {e}", "trace": traceback.format_exc(limit=3)}
        resp["id"] = req.get("id")
        out.write(json.dumps(resp, ensure_ascii=False) + "\n"); out.flush()
