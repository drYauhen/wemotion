"""CLI:  python -m motion scenes/plop.yaml -f mov,webm,preview -o out
         python -m motion scenes/plop.yaml --still 1.2   # один кадр в PNG для быстрой проверки

Служебные режимы для оболочки (app/):
         python -m motion --catalog                # JSON: пресеты, их параметры, easing, шрифты
         python -m motion scene.yaml --to-json     # сцена как JSON в stdout
         python -m motion scene.json --save-yaml out.yaml
         python -m motion --serve                  # JSON-строки в stdin -> ответы в stdout (превью)"""
import argparse, json, os, sys, time
from .scene import Scene, load
from .export import export
from . import tools


def main():
    ap = argparse.ArgumentParser(prog="motion")
    ap.add_argument("scene", nargs="?"); ap.add_argument("-o", "--out", default="out")
    ap.add_argument("-f", "--formats", default="mov,webm,preview")
    ap.add_argument("--still", type=float, help="отрендерить один кадр на этой секунде")
    ap.add_argument("--progress", action="store_true", help="печатать PROGRESS i n по ходу рендера")
    ap.add_argument("--catalog", action="store_true")
    ap.add_argument("--to-json", action="store_true")
    ap.add_argument("--save-yaml", metavar="PATH")
    ap.add_argument("--serve", action="store_true")
    a = ap.parse_args()

    if a.catalog: print(json.dumps(tools.catalog(), ensure_ascii=False)); return
    if a.serve: tools.serve(); return
    if not a.scene: ap.error("нужен файл сцены")
    spec = load(a.scene); name = os.path.splitext(os.path.basename(a.scene))[0]
    if a.to_json: print(json.dumps(spec, ensure_ascii=False)); return
    if a.save_yaml: tools.save_yaml(spec, a.save_yaml); print(a.save_yaml); return

    sc = Scene(spec); os.makedirs(a.out, exist_ok=True)
    if a.still is not None:
        p = os.path.join(a.out, f"{name}_{a.still:.2f}s.png"); sc.render(a.still).save(p); print(p); return
    t = time.time()
    cb = None
    if a.progress:
        def cb(i, n): print(f"PROGRESS {i} {n}", flush=True)
    for p in export(sc, a.out, name, a.formats.split(","), spec.get("preview_bg", "#2B2F3A"), progress=cb):
        print(p, flush=True)
    print(f"{sc.frames} кадров за {time.time() - t:.1f} c")


main()
