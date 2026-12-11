# wemotion — animated text with transparency

A scene is described in YAML/JSON (text, font, animation presets, timing),
rendered to RGBA frames with Pillow and encoded by FFmpeg into formats with an alpha channel.

## Setup (macOS)
    brew install ffmpeg
    brew install --cask font-inter        # the scenes use Inter
    python3 -m venv .venv
    .venv/bin/pip install -r requirements.txt
    source .venv/bin/activate             # the commands below then work as-is

Renders go to `./out` and are not committed (see `.gitignore`).

## Editor (GUI)
A SwiftUI shell with layers, drag-and-drop images, presets, preview and rendering, no terminal needed.
See [app/README.md](app/README.md).

    ./app/build_app.sh && open app/build/WeMotion.app

## Command line
    python3 -m motion scenes/plop.yaml                       # mov + webm + preview mp4 into ./out
    python3 -m motion scenes/plop.yaml -f mov,png            # ProRes 4444 + PNG sequence
    python3 -m motion scenes/plop.yaml --still 1.2           # a single PNG frame for a quick check

## Formats
- `mov` — ProRes 4444 with alpha. The main format for CapCut (Mac), Final Cut, DaVinci, Premiere.
- `webm` — VP9 with alpha. Small; Blender, OBS, browsers.
- `png` — PNG sequence. Universal and lossless (Blender VSE, After Effects, anything).
- `preview` — mp4 over a solid background, just for viewing.

## Layers
- `text` — `split: chars | words | lines`, `font`, `size`, `color` or `gradient`, `stroke`, `shadow`, `tracking`, `align`
- `image` — any PNG (for example from an image generator), `width`/`scale`
- `shape` — `rect | ellipse`, `size`, `radius`, `color`/`gradient`

## Layer animation
    in:   {preset: drop, duration: 0.9, stagger: 0.09, order: forward|reverse|center|random, easing: outBack, params: {...}}
    idle: {preset: wave, params: {...}}     # while on screen
    out:  {preset: pop, at: 2.9, duration: 0.35, easing: inBack}

Enter presets: fade, slide, pop, blur_in, spin, typewriter, wipe, drop ("plop"), rise.
Idle: wave, float, pulse, shake. Easings: see `motion/easing.py`.

A new preset is a decorated function in `motion/presets.py`:

    @enter("zoom_out", easing="outExpo")
    def zoom_out(p, k):
        s = 1 + 2 * (1 - p)
        return {"sx": s, "sy": s, "opacity": p}

A font is given by its file name without extension (searched in ./fonts, ~/Library/Fonts, /Library/Fonts,
/System/Library/Fonts) or by a path to a .ttf/.otf.
