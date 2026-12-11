# WeMotion — editor shell (macOS, SwiftUI)

A window on top of the Python `motion` engine: everything in the preview and in renders comes from the same code as the CLI.

## Running
- **From Xcode:** open `app/Package.swift` (double-click) → ⌘R.
- **As a regular app:** `./app/build_app.sh && open app/build/WeMotion.app`
  (you can drag WeMotion.app to /Applications or the Dock).

The engine must be set up at the repo root: `.venv` with dependencies (see the root README) and ffmpeg.
The app finds the engine folder by itself; change it under Canvas → Engine.

## What it does (v0.2)
- Open/save YAML scenes (⌘O / ⌘S / ⇧⌘S), new scene ⌘N.
- Layers: text, image, shape. Drop a PNG on the window to add it as a layer.
- Reorder layers by dragging in the list (top = frontmost), duplicate ⌘D, delete ⌫.
- Layer inspector: text, font, size, animate by characters/words/lines, color or gradient, stroke, shadow.
- Animation: In, Idle and Out — a preset from the list, timing, easing and preset parameters
  (the list comes from `motion/presets.py`; a new preset shows up after Restart Engine).
- Slices: select an image layer, add horizontal/vertical guides, drag them in the preview (right-click a guide to remove it).
  Each numbered region gets its own In / Idle / Out, or stays on “Same as layer”.
- Preview: time slider, ▶ (⌘P), transparency checkerboard or the scene background. Drag a layer in the preview to move it.
- Render (⌘R): output folder, formats mov / webm / png / preview, progress, Show in Finder.

## How it works
- `Engine.swift` keeps a `python -m motion --serve` process (JSON lines): preview frames, preset catalog, YAML load/save.
- Rendering runs the regular CLI: `python -m motion <scene> -o <folder> -f <formats> --progress`.
- The scene is kept as a dictionary, so keys the editor doesn't know yet survive saving.
- Saving rewrites the YAML file, so comments in it are not kept.
