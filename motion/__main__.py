"""CLI:  python -m motion scenes/plop.yaml -f mov,webm,preview -o out
         python -m motion scenes/plop.yaml --still 1.2   # один кадр в PNG для быстрой проверки"""
import argparse, os, time
from .scene import Scene, load
from .export import export

def main():
    ap = argparse.ArgumentParser(prog="motion")
    ap.add_argument("scene"); ap.add_argument("-o", "--out", default="out")
    ap.add_argument("-f", "--formats", default="mov,webm,preview")
    ap.add_argument("--still", type=float, help="отрендерить один кадр на этой секунде")
    a = ap.parse_args()
    spec = load(a.scene); name = os.path.splitext(os.path.basename(a.scene))[0]
    sc = Scene(spec); os.makedirs(a.out, exist_ok=True)
    if a.still is not None:
        p = os.path.join(a.out, f"{name}_{a.still:.2f}s.png"); sc.render(a.still).save(p); print(p); return
    t = time.time()
    for p in export(sc, a.out, name, a.formats.split(","), spec.get("preview_bg", "#2B2F3A")): print(p)
    print(f"{sc.frames} кадров за {time.time() - t:.1f} c")

main()
