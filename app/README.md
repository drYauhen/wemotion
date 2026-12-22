# WeMotion — editor shell (macOS, SwiftUI)

A window on top of the Python `motion` engine: everything in the preview and in renders comes from the same code as the CLI.

## Running
- **From Xcode:** open `app/Package.swift` (double-click) → ⌘R.
- **As a regular app:** `./app/build_app.sh --run` builds, quits the running copy (it saves first) and launches the new one.
  Without `--run` it only builds. You can drag WeMotion.app to /Applications or the Dock.

The engine must be set up at the repo root: `.venv` with dependencies (see the root README) and ffmpeg.
The app finds the engine folder by itself; change it under Canvas → Engine.

## Projects
The app opens on a library of projects with thumbnails, most recent first. Click to open, right-click to rename,
duplicate, show in Finder or move to Trash. New Project (⌘N) asks for a name, a starting point (Image, Text, Blank;
Vector is planned) and a canvas size.

Storage: one library folder, `~/Documents/WeMotion Projects` by default (More → Choose Library Folder…). Each project is a folder:

    My Clip/
      scene.yaml    the scene; asset paths inside are relative to this folder
      thumb.png     library thumbnail, refreshed on every save
      assets/       images you drop in are copied here, so moving or deleting the originals breaks nothing
      renders/      default render output

Projects save automatically a moment after each change. An image that is missing renders as a red placeholder
and the preview shows a warning. Loose scene files still open (⌘O); More → Import Scene File… turns one into a project.
On first launch the demo scenes from `scenes/` are imported as sample projects.

## Slides
A project is a sequence of slides. Each slide is a small scene of its own: layers, slices, animations, duration.
- The **sequence view** shows all slides on one timeline. Slides play back to back; a slide's *Gap before* adds a
  pause after the previous slide, a negative gap overlaps it. Click a slide to select it, double-click (or ⌘↩) to edit it.
- Inside a slide you get the usual editor; **All Slides** in the toolbar (⌘0) goes back. **All Projects** (⇧⌘L) closes the project.
- Add slides with + in the slide list or the Slides menu (⇧⌘N blank). Dropping several images on the sequence view
  creates one slide per image, in file name order. Right-click a slide to duplicate, move or delete it.
- Render always exports the whole sequence as one clip.
- **Video and timeline stay in sync**: in Video mode the red playhead follows the playing video, and clicking or
  dragging on a timeline seeks the video. In the sequence view the bar also shows which slide is under the playhead
  and the time inside it (e.g. “Title · 1.35 s”).
- **Markers**: pause where something looks wrong and press Marker (⇧⌘M) to give it a name. A marker belongs to the
  slide under the playhead (the one that started last if slides overlap) and keeps its time inside that slide, so it
  moves when the slide moves. Markers show on the sequence timeline and on the slide's own timeline; click one to go
  there, right-click to rename or delete. They are saved in the project (`markers:` per slide) and don't affect renders.
- A project with one slide opens straight into that slide; older single-scene projects load as one slide.

## Editing modes
The project window has three modes (toolbar, or ⌘1 / ⌘2 / ⌘3):
- **Edit** — the composition at rest, no animation, so nothing is hidden. Click to select a layer or a region of a
  sliced image, drag to move, use the corner handle to resize, drag guides. Drop images from Finder onto the canvas.
- **Animate** — live preview from the engine with a time slider. Exact pixels, but playback may skip frames.
- **Video** — renders a preview video in the background and plays it smoothly in the window. The bar above it shows
  the preview's size and switches it: Full, 75%, 50% (default), 25%. Smaller is faster; Render always uses full size.

A preview range (⌥-drag on the time ruler) belongs to the project it was made in: it comes back when you reopen that
project, until you quit the app.

Under the canvas, a timeline shows one row per layer and per region with its In (blue), Idle (green) and Out (orange).
Click a row to select it; click or drag on the bars to move the playhead (switches to Animate).
Dropping images on the Projects grid starts a new Image project with them.

## What it does (v0.5)
- Open/save YAML scenes (⌘O / ⌘S / ⇧⌘S), new scene ⌘N.
- Layers: text, image, shape. Drop a PNG on the window to add it as a layer.
- Reorder layers by dragging in the list (top = frontmost), duplicate ⌘D, delete ⌫.
- Layer inspector: text, font, size, animate by characters/words/lines, color or gradient, stroke, shadow.
- Animation: In, Idle and Out — a preset from the list, timing, easing and preset parameters
  (the list comes from `motion/presets.py`; a new preset shows up after Restart Engine).
- Slices: select an image layer, add horizontal/vertical guides, drag them in Edit mode (right-click a guide to remove it).
  Click a region to give it its own In / Idle / Out, or leave it on “Same as layer”.
- Video layers: drop a clip or Add → Video…; from / to, speed, what happens at the end. The file is referenced, not copied.
- Cut Out (image and video layers): the main figure is found automatically, or drag your own outline points in Edit mode;
  scissors, torn or partly torn edge. Shadow & Poses: the shadow below and the 12-poses-a-second look.
- Pieces (image layers): Ready-made sets up a burst, pieces flying together, or a torn photo put back by hand.
- Preview: time slider, ▶ (⌘P), transparency checkerboard or the scene background. Drag a layer in the preview to move it.
- Render (⌘R): output folder, formats mov / webm / png / preview, progress, Show in Finder.

## How it works
- `Engine.swift` keeps a `python -m motion --serve` process (JSON lines): preview frames, preset catalog, YAML load/save.
- Rendering runs the regular CLI: `python -m motion <scene> -o <folder> -f <formats> --progress`.
- The scene is kept as a dictionary, so keys the editor doesn't know yet survive saving.
- Saving rewrites the YAML file, so comments in it are not kept.
