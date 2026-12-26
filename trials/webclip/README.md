# Trial: a web page as a clip (2026-12-25)
An agent writes a page, it becomes a clip with transparency. Not part of the program; nothing in `motion/` or `app/` knows about it.

An asset is a folder: a page with everything it needs, and `asset.json`: `size`, `duration`, `transparent`, `controls` (`id`, `name`, `kind`: number, color, text, check; `value`, `min`, `max`).
The page may offer `window.clip = {prepare(values, info), show(t)}`. `show` draws exactly the second `t`. A page of CSS animations needs neither.
`driver.js` goes in before the page's scripts and takes its clock: `performance.now`, `Date`, `requestAnimationFrame`, timers and `Math.random` are ours, CSS and SVG animations and videos are put on the time asked for.
Room for later: `info` can carry beats and words when `asset.json` says the page needs them; `show` can return moments and points.

    node render_chrome.mjs honey out.mov --set word=SLIME --set color=#5BD12A      # a Chromium browser that is installed
    swiftc -O WebClip.swift -o /tmp/webclip && cp driver.js /tmp/ && /tmp/webclip honey out.mov      # the web view of macOS

`fonts/` is ignored by git: `honey` needs BagelFatOne-Regular.ttf and Roboto[wdth,wght].ttf as Roboto-VF.ttf (both OFL). The whole asset is in the project Web Page Clip Demo. `project.py` made that project.

## Found (M4 Pro, 1920x1080, 150 frames, ProRes 4444)
| | web view of macOS | Chrome without a window |
|---|---|---|
| 5 s of clip | about 5 to 6 s | about 10 s |
| two runs | the same to the pixel | honey the same; text and 3D can differ in a few pixels |
| WebGL, canvas, CSS, SVG, blur, blend modes | right | right |
| CSS 3D (`preserve-3d`, perspective) | **flattened, without a word** | right |
| `backdrop-filter` | **left out, without a word** | right |
| video in the page | right frame, but the first one was empty | right frame |
| a script with its own clock, chance, timers | right | right |

- The snapshot of the web view is painted apart from what is on the screen, hence the two bold lines (WebKit bug 221662).
- Not taken over by the driver: workers and sound with their own clock, anything from the internet (blocked on purpose), WebGPU (not tried), three.js (not tried, only WebGL written by hand).
- A page that adds up its steps (particles) can not be shown at a second directly, it has to run there from the start. `show(t)` that computes from `t` can.
- **A video layer of WeMotion loses transparency**: `Clip._make` in `motion/video.py` unpacks frames as JPEG, the ground becomes black. The demo project works around it with 150 pictures in a slide.
