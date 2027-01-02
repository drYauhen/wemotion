# WeMotion: start here (for any agent)

WeMotion makes animated visuals for songs: lyric videos, collages, titles, loops, with or without a transparent background. A project is one
text file, `scene.yaml`. A Python engine (`motion/`) draws it, a macOS app (`app/`) edits the same file. Same file, same video, every time.

Two kinds of work:
- **Design** in a project: read this page, then only the parts you need. Do not change the code in `motion/` or `app/`.
- **Code** of the program: `README.md` (engine, file format), `app/README.md` (the app). The templates and pages that come with it (`motion/templates/`, `motion/pages/`, `motion/drawings/`) are a part of the code: a change of the file format or of a setting
  brings them along at once, and `.venv/bin/python tests/test_ready.py` has to pass before anything goes to main (`README.md`, "What comes with the program").

Talk with Eugene in Russian. Everything written into the program, projects and docs is in English.

## Five words
1. **Slide**: holds layers, also other slides, to any depth. The project itself is a slide.
2. **Behaviour**: what a slide does with what is in it, one level down. One per slide: Panels (with a route: a comic), Carousel, Relay, Travel (the world passes by) or Collage.
3. **Look**: the edge and the shadow of a thing (torn paper, scissors, a line, film, flowers, color bands that move). It does not depend on the behaviour.
4. **Template**: a saved slide with empty places. Some come in several styles and on the words of a line.
5. **Effect**: an answer to a moment (it comes, a new pose, a beat): flash, sparks, bounce, blur, grain, color (grey, one tint)... What moves in its place
   is an effect, too: bounce (a push at a moment), sway (floats, breathes, a wave through letters), spin, flicker; with `part: "#wheel"` it moves one part of a drawing.

Every layer is a piece on the timeline: `start` and `duration`, seconds of the slide it lies in; without `duration` it stays until the end. Pictures and clips
one after another are layers with their times. Do not wrap each one in a slide only to make a cut; a slide is for things that belong together.
A clip that goes back over its movement: `backwards: true`, it begins at `to` and runs towards `from` (`README.md`, "Backwards").
Words that come when they are sung are tied to the song, not typed as seconds: `pin: {start: {word: Fine, line: "Bad day, fine"}}` (any layer; also `beat: 34`). The words with their
seconds: the tool `song_words`, or `--words` after the scene file. `start` and `duration` stay as the last known times (`README.md`, "Pins").
The later one can take over with a `transition: {preset: fade, duration: 0.6}`: it starts where the other ends and stands after it in the list.

Layers are `text`, `bubble`, `image`, `video`, `svg`, `shape`, `ribbon`, `lyrics`, `zone`, `slide`, `sound`.

## The program or your own hands
Eugene's view of the whole (2026-12-29), for design and for code. It is a direction, not a rule with numbers: weigh it anew each time.
- **The program is not the limit of an idea.** What WeMotion cannot do you may build yourself, a web page as a clip, a drawing made by code, a script that writes the scene, and put it into the project. This is welcome:
  an idea that has to fit the features there are gets small. Look first whether the program has it already (`--catalog`, `README.md`): what is a layer Eugene can change himself.
- **It need not be adjustable.** Something of your own that has fixed values and lives a life of its own is fine. Give it a few sliders where they cost little.
- **Never in secret.** When you hand the work over, say what you built outside of the program, where it lies (keep its source in the project) and what cannot be changed in the app because of it.
- **Look back afterwards.** Is there something in it that will be needed again? Then it is a wish for the program: tell Eugene, he decides. A trick for one video stays where it is.
- **Not everything belongs in the program.** Something that is hard to build in, hard to put in a category or a few settings, or quicker for an agent to make by hand than for anybody to set up, stays with the agent.
  What speaks for building it in: it comes back from project to project, a few clear settings describe it, Eugene wants to turn them himself, it has to move together with slides, words and beats.

## From a folder of assets to a video
1. **Look at the assets** and ask what is missing: song, format (16:9, 9:16), mood. Read what was noted about each when it was made: which seconds are spoiled, what to hide
   (PinShell, `add_files` and `read_scene` show it; `.venv/bin/python -m motion --notes clip.mp4`). "Important, leave it alone" = whole and calm, no graphics on it; "the face is off" = small, fast, in pieces. Look into clips too: `ffmpeg -i clip.mp4 -vf fps=2,scale=320:-1,tile=6x2 sheet.png`.
2. **Make a project folder** in the library, `~/Documents/WeMotion Projects/<Name>/`: `scene.yaml` and `assets/` with **copies** of the pictures.
   Clips and songs may stay where they are, with a full path. Never work in somebody's finished project, copy it first.
   A project made to try something out or to test the program goes into the workspace Tests: `.venv/bin/python -m motion --put "<Name>" Tests`.
3. **Song**: words and timings come from the WeSuno app (its MCP). `motion.music.import_song(project_dir, word_timing)` writes them into the
   project, finds the beats and returns the `music:` block. Without WeSuno, `audio` alone gives only the sound.
   A project needs no song. Background music, a noise or steps are `{type: sound, src: ...}` layers; a clip is silent until it has `sound: true` (`README.md`, "Sounds").
   An excerpt that would end abruptly: `fade_out: 3` in `music`, or on a sound or a clip (`fade_in` too, seconds). Do not put the song in as a plain sound for that, it would lose its words and beats.
   Look first whether a template fits a moment (`templates`, or `--templates`): it says what happens in it, when it suits and which places it has. `use_template` puts it on a line of the song in a style, as an ordinary slide. The title of the song, with a badge for the artist, is the template `Song Title`.
   Dancers cut out with scissors before a place of colored paper: the templates of the kind Scenery (`Paris`, `London`, `Beach`), give `colors` from their clothes.
   People filmed before a plain pale wall: do not cut along their hair, let the wall be the paper: `edge: {kind: scissors, params: {rim: 18, sheet: background, border: 7}, hold: true}`, or `sheet: bright background` without a border (`README.md`, "What the paper is").
   People who walk in place, and the world passes by: `travel` on the slide, `passes: {distance: ...}` on what passes (`README.md`, "Travel"). In Scenery the distances are there, give `travel` a `speed`. In several film shots: a linked copy of the place in each, with `clock: project` (`README.md`, "The time of a place").
   People cut out of a clip before a calm pastel landscape: `Paper Landscape`. One clip seen through a window in another: `Paper Window`. Both of clocks or of photo frames (`guide` with the topic `Paper World`).
4. **Write the scene.** Rough first: what is there and when (`start`, `duration`), slides where things belong together, then motion, effects last.
5. **Check it** after every edit, until it says OK:

       .venv/bin/python -m motion "<project>/scene.yaml" --check

   The engine leaves out what it does not know without a word, so a misspelled key is found only here.
   When the scene is complete, and before you say it is done: `--check-frames` instead of `--check`. It draws the whole project small, also inside every transition, and gives all errors with their seconds.
6. **Look at frames** and open the pictures. Judge them as a designer: is it readable, does one thing lead, is anything cut off by accident?

       .venv/bin/python -m motion "<project>/scene.yaml" --still 12.5 -o /tmp/look

7. **Look at a part with sound**, then render the whole (into the project's `renders/`):

       .venv/bin/python -m motion "<project>/scene.yaml" -f preview --draft --range 40-52 -o /tmp/look
       .venv/bin/python -m motion "<project>/scene.yaml" -f mp4 -o "<project>/renders"

   `mp4` = the finished video with its sound, `--quality small | normal | high | best` or `--mbps 8`; normal is about 47 MB a minute in 1080p. `mov` = ProRes with transparency, for editing: no sound, about 0.75 GB a minute.
   `webm`, `png`; `preview` = a quick mp4 to look at. With the MCP tools: `render`, then `render_status` until it gives the files. `name` and `folder` put the video where Eugene wants it, a file that is there is never replaced (the new one is `name 2`); `start` and `end` make a part.

**Be silent.** Eugene works at this computer: nothing that an agent starts may come out of its speakers. `swift test` is silent by itself. A copy of the app for a try of your own is started with
`WEMOTION_SILENT=1 app/build/WeMotion.app/Contents/MacOS/WeMotion` (it plays, but nobody hears it). In the app that he uses do not press Play, and do not touch its speaker button or the sound of the Mac.
No `afplay`, `ffplay` or `open` of a sound or a video. Whether there is sound, and when, is measured in the file: `ffmpeg -i clip.mp4 -af volumedetect -vn -f null -`, `silencedetect`, `astats`.

**While a project is open in the app, do not touch its file.** The app saves by itself and would write over your change. Work through the
`wemotion` MCP tools instead: they change the open project in front of Eugene, he sees each change with your words and can undo it. Without
these tools ask him to go back to All Projects first, and to open the project again when you are done.

## With the MCP tools
Prefer them when you have them. `status` says what is open, selected and marked; `open_project` and `create_project` replace step 2 (`workspace: Tests` for a try), `add_files` copies the
assets, `edit_scene` changes and checks, `look` gives frames of what is open, saved or not. One idea per `edit_scene`, with a `summary` in Eugene's
language that says what and why: he learns from it. The finished video is made by `render`, only when Eugene asks for it; a part to look at stays with the command line (step 7). The app saves about a second after a change.

Before you say it is done: `check_frames`, it draws all of it and finds what breaks only in a transition. Something was red, or Play stopped: `errors`. The person speaks of a mark by its number ("mark 3"), or of a
second: `here` gives the frame and all that is on it at once, `quick_marks` all marks on one sheet; do not search in the scene first. The marks are the person's, leave them.
Both name files of small pictures with the number on them. "Let's go through the marks" = show the picture of the first one in the chat at once, wait for the person's words, then the next. "Show all marks" = the one sheet.
Not sure about a place in what you hand over? `mark` puts an orange flag of yours there with a comment, the person reads it under the pointer and looks. Only real doubts, a few, and name the numbers in your message. Settled: `remove`.

What starts after `duration` of the project, or after `active_until` of a slide (seconds of its own), is kept aside by Eugene and never in the video: leave it there. The end of this active zone is his, do not move it unasked in a project he works on.

A layer that is `locked` stays as it is, with everything in it: ask Eugene to unlock it. `off: true` takes a layer out of the video and keeps it, better than deleting; `hidden` only hides it in the app.

## A comic, or somebody speaks
A whole small one that works is at the end of `README.md`, "Comics" (`guide` with the topic `A whole small comic`). Copy its form, not its story.
1. Write the **script** first, all of it, into `script:` of the project: scenes, what happens, lines with an `id`. Read it as a book before you draw.
2. A page is a slide with `panels: {gap: 22, color: "#F3EAD6", edge: Ink, shadow: false, route: [{active: Bar, at: 1, stay: 5}, ...]}`: the route makes panels live, paper and ink are only a look, a panel is a slide with a picture or a clip. Name the slides, the route and the bubbles go by names.
   A frame can open: `states: {inactive: {zoom: 2, focus: [0.5, 0.9]}, active: {open: 1}}`, on the page or on one panel: first a detail, then the whole scene.
   Dividers can lean: `slant: [10, -8]`, degrees. A panel can be a circle or another figure: `shape: circle`. While a frame is open its neighbors make room:
   `neighbors: leave` on the page is what a comic mostly wants, they keep their size and move out over the border. `shrink` (the usual one) keeps all frames whole, `under` moves nothing. A visit can say it for itself.
   A frame with views shows who is active: `edge: Ink` on the page (`catalog` has the others, each says what its views are for). Without `edge` there is no frame at all.
   Somebody who walks over the empty page and shows the frames needs none: `README.md`, "Somebody who shows the pictures". Pages that turn, with their paper or over it: "Pages that turn".
   Another panel can be seen in a circle, a cloud or a magnifying glass over the page: a slide with `inset: {of: Bar, shape: circle}`, `README.md`, "Insets".
   A visit that names the inset lets it grow into the whole picture. A visit with two panels (`active: [Bar, Office]`) shows both, open ones split the page.
   Only the active panel plays; a panel can be visited again and goes on. A clip shorter than its talk keeps its last frame, choose `to` so that it is a good one.
3. `find_mouths` on each picture where somebody speaks, look which mouth is whose, set the points under clear names (`nova mouth`).
   Without the MCP tools: `--mouths Page Bar "Bar clip"` and `--bubble-spot Page d1` after the scene file.
   Too much moves to read a bubble, or somebody is introduced? Freeze it: visit the same panel again with `states: {active: {plays: false}}` and a `name`, give the text and bubbles `visit: <name>`, then visit it once more and it goes on.
   Outside of a comic a clip stands by itself: `speed: {points: [[2, 1, 1, 3]]}` = 3 s on its second 2 (`README.md`, "A freeze frame"); make its `duration` 3 s longer.
4. A line is a layer `type: bubble` with `line: <id>`, `to` and `point`, never a copy of the words. Put it into the slide of the page, over the
   panels (`to: [Bar, Nova]`, `visit: Bar`: its `start` counts from that visit), then `bubble_spot` and set what it gives, line by line in the order they are said, then `look`.
   Leave the tail as long as it is by itself, it shows who speaks. A noise is a bubble with `kind: sound`: no speaker, no tail, and it leaves after a moment (`duration: 3`).
5. Look at every bubble while the camera is on it: is it whole, off the faces, and is the first line read first (higher, or more to the left)?
   Leave time to read: about 0.4 s a word, and never less than 1.5 s. The check says when a bubble is too short or never seen.
6. Let it be a comic, not a row of slides. Give the whole page a moment, about 1.5 s, before the first visit, and end on it when it tells something (`{}` in the route).
   Not every frame has to open: one that stays small next to its neighbors shows the page. Change the number and the form of panels from page to page.
   Use what the story asks for, not everything: somebody far away who listens or calls = an inset; two things at once = two active panels; a reply to an earlier frame =
   a visit that comes back; a blow or a flash = an effect; a new place or time = a `transition` between pages.
7. Finish: watch the whole at a low size (`-f preview --draft`), render it into `renders/` (step 7 above), and say so if you made a project that you did not use.

## A small scene that works
```yaml
width: 1920
height: 1080
fps: 24
duration: 6
layers:                                  # the first one lies lowest
- {type: shape, name: Ground, size: [1920, 1080], color: "#E9DFC8"}
- type: slide
  name: Three panels
  start: 0
  duration: 6
  panels: {gap: 26, margin: 26, edge: {kind: torn, params: {rim: 10}}}
  layers:
  - {type: slide, name: Left, start: 0, duration: 6, layers: [{type: shape, size: [1920, 1080], color: "#1F7A7A"}]}
  - {type: slide, name: Middle, start: 0, duration: 6, layers: [{type: shape, size: [1920, 1080], color: "#E2725B"}]}
  - {type: slide, name: Right, start: 0, duration: 6, layers: [{type: shape, size: [1920, 1080], color: "#E8B04A"}]}
  - type: shape                          # passes from panel to panel, under their edges
    name: Walker
    shape: ellipse
    size: [260, 260]
    color: "#1B1714"
    aside: behind
    position: [960, 620]
    move: {x: [[0, -1100], [6, 1100]]}
- type: text
  name: Title
  text: HELLO
  font: Bowlby One
  size: 200
  split: chars
  position: [960, 250]
  in: {preset: drop, delay: 0.5, duration: 0.8, stagger: 0.08}
  effects: [{effect: sparks, when: in}]
```
Positions are pixels of the canvas, the middle of the thing. `start` and `duration` are seconds of the slide it lies in; `in`, `out`, `move` and the times of effects count
from the start of the layer itself. An `out` without `at` ends with the layer.

## Where to read more, only when needed
| You need | Read |
|---|---|
| every name that exists: presets, transitions, edges, behaviours and their settings | `.venv/bin/python -m motion --catalog` (large, search in it, do not print it whole) |
| lyrics: plates, looks, giant line, around a figure, zones | `README.md`, from "Lyrics layer" |
| slides, pins to song sections, transitions, panels, carousel, relay, travel, collage | `README.md`, "Slides" |
| cutting figures out, edges, poses on the beat, poses from one picture | `README.md`, "Shapes and edges" |
| video layers, several figures in one clip | `README.md`, "Video layers" |
| something no layer can do (liquid letters, WebGL, generated drawing): a web page of your own as a clip, with sliders for Eugene where they help; it can get the words and beats of the song (`"song": true`), never copy them into it by hand | `README.md`, "Web pages" |
| comics: the script, speech bubbles, a page with a camera | `README.md`, "Comics" |
| a ribbon or a floor of color bands, stripes that run in any shape, the six colors of a project by role (`color: main`) | `README.md`, "Ribbon, stripes and the colors of a project" |
| templates, another style for a slide or the whole project (`change_style`), roles of layers | `README.md`, "Roles, styles and templates" |
| effects and their moments, points on a figure | `README.md`, "Effects", and the files in `motion/effects/` |
| **a drawn heroine** who dances on the beat, in one of three styles (Thin Line, Paper Shapes, Color Bands), also one that resembles a real person; the same girl in several outfits | `guide` with the topic `Girls`, or `motion/pages/Girls/about.md` and the three pictures beside it; settings in `girl/asset.json` there |
| **design moves**: ideas that worked, when to use them, what they are made of | `WeVault/Tools/WeMotion/Design Moves/WeMotion Design Moves.md`. Read the table, open only the moves that fit |
| what the program can do, in short | `WeVault/Tools/WeMotion/WeMotion Capabilities.md` |

`WeVault` is Eugene's knowledge base: `~/Library/CloudStorage/GoogleDrive-*/My Drive/WeVault`. Its `AGENTS.md` says how to write there. Notes of other apps (WeVector, WeSuno) that touch WeMotion
have the tag `wemotion` and a line that begins with `For [[WeMotion]]`; a note of yours that touches another app gets its tag and such a line.

**Older projects are not a reading list.** Do not open them to "get the style": it costs a lot and copies yesterday. Open one when Eugene asks,
or when a design move names it as its example. When he asks what worked before, begin with the list of stars and notes, one line a project,
then the notes of one project, and only then its scene:

    .venv/bin/python -m motion --reviews --without Tests
    .venv/bin/python -m motion --reviews "Zones Demo"

The library has **workspaces**, folders of the project list. `--projects` lists them. Tests holds experiments: leave it out (`--without Tests`) when you
study what he made or liked, unless he asks for it.

## When the work is done
- Tell Eugene what was made, which file it is, and what you are not happy with.
- The stars are his. He gives them in the app (**Stars and Notes**), with notes on what worked, what was new and what did not come out. When he
  tells you such a thing in words, offer to write it down as a note in the project's `review.json` (form: `motion/reviews.py`).
- A new trick that he liked goes into the Design Moves as a short note. Something the program could not do: say so, it is a wish for the program.
