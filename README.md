# wemotion — animated text with transparency

A scene is described in YAML/JSON (text, font, animation presets, timing),
rendered to RGBA frames with Pillow and encoded by FFmpeg into formats with an alpha channel.

**Agents start at [AGENTS.md](AGENTS.md).**

What goes into the program and what stays the own work of an agent: `AGENTS.md`, "The program or your own hands". Read it before you add a feature.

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

    ./app/build_app.sh --run

### The inspector: what a thing is, and what was added to it
On top is what a thing cannot be without: its file or text, size, place, time. Everything else is an add-on: it is on the panel only
where it was added, and always found under **+ Add**, in groups and by search. The power sign switches one off and keeps its settings, **Delete
Section** behind the three dots takes it away; both are undone with ⌘Z. The rule is the same for pictures, videos, texts, slides and the project.

All add-ons are one list, `AddOn.all` in `app/Sources/WeMotion/AddOns.swift`. **A new feature is one more entry there**: its name and
group, what it fits, its keys in the file, what it begins with, and its rows. `AddOnTests` tries every entry on everything it fits.

In the file an add-on is there when its keys are. What is switched off waits in `switched_off` of the layer, or in `inside_off` when it
belongs to what is in a slide (its song, behavior, effects on everything inside). The engine does not look there.

    - type: image
      src: assets/girl.png
      switched_off: {edge: {kind: torn}, ground_shadow: {}}

## Command line
    python3 -m motion scenes/plop.yaml                       # the finished video, an mp4 with its sound, into ./out; --quality high, --mbps 8
    python3 -m motion scenes/plop.yaml -f mov,png            # ProRes 4444 + PNG sequence
    python3 -m motion scenes/plop.yaml --still 1.2           # a single PNG frame for a quick check
    python3 -m motion scenes/plop.yaml --check-frames        # draws all of it small, also inside every transition: all errors at once, with their seconds
    python3 -m motion scenes/plop.yaml --errors              # errors somebody met while watching or rendering, and whether they are still there
    python3 -m motion scenes/plop.yaml --here 12.5           # what is on the picture there, in words and as a frame; --marks: the quick marks, --marks 3: one of them
    python3 -m motion scenes/plop.yaml --check               # what is wrong in the file: misspelled keys, unknown names, missing files
    python3 -m motion song.yaml -f preview --range 44.1-74.4 # only that part (file name gets _44.1-74.4s)
    python3 -m motion song.yaml -f preview --draft           # quick look: half size, half fps (or --scale 0.5 --fps 15)
    python3 -m motion --templates                            # templates: what happens in each, when it suits, its places and styles; --templates Go also makes a picture of it
    python3 -m motion song.yaml --use-template Go --style "Thin Line" --line "I'm not a saint" --place "Heroine=coco.mp4@1.2"   # puts one in; @1.2 = the clip begins there
    python3 -m motion song.yaml --restyle "Thin Line"        # everything with a role in another style; names of slides after it = only these, --over = also what was changed by hand

The engine leaves out what it does not know, so a misspelled key renders without a word. `--check` is the strict reader: errors with the place and
the nearest right name, notes for what only looks odd; exit code 1 when there are errors, `--json` for programs. Presets, effects and edges are
taken from their own lists; a new fixed key of a layer is added in `motion/check.py`, too. Checks: `tests/test_check.py`.

`--reviews` prints the stars and notes of finished projects (`review.json` beside a scene, written in the app), one line each; `--reviews "Name"`
the notes of one. Code: `motion/reviews.py`; checks: `tests/test_reviews.py`.

`--links` finds renamed or moved files of all projects in the library (the app does it when it opens one) and remembers the rest in `links.json` beside each
scene; `--whole-disk` looks by content in the home folder and on other disks, without Google Drive. Close the project in the app first. Code:
`motion/links.py`; checks: `tests/test_links.py`.

`--projects` lists the library by workspaces, the folders of the project list in the app; `--without Tests` leaves a workspace out, of this list and of
`--reviews`. `--put "Name" Tests` puts a project into a workspace (made when it is not there), `--put "Name" ""` takes it out. They are only names in
`workspaces.json` of the library, no folder is moved. Code: `motion/workspaces.py`; checks: `tests/test_workspaces.py`.

## Agents: the MCP server
`motion/agent.py` lets an agent work in the project that is open in the app. Nothing to install beside the engine:

    claude mcp add -s user wemotion -- "$PWD/.venv/bin/python" "$PWD/motion/agent.py"

or for Codex in `~/.codex/config.toml`, with full paths:

    [mcp_servers.wemotion]
    command = "<this folder>/.venv/bin/python"
    args = ["<this folder>/motion/agent.py"]

| Tools | |
|---|---|
| see | `status` (what is open, selected, marked), `read_scene`, `look` (frames), `check`, `list_projects`, `reviews` |
| words of the song | `song_words` (lines and words with their seconds, for `pin`) |
| comics | `find_mouths` (points for the tails), `bubble_spot` (a free place); both change nothing |
| learn | `guide` (AGENTS.md, chapters of this file, design moves), `catalog` (every name, settings by search) |
| change | `edit_scene`, `undo` (only its own last change), `add_files`, `add_song`, `create_project` |
| whole pieces | `templates` (what there is, when it suits, pictures), `use_template`, `change_style` |
| lead the person | `open_project`, `show` |
| finish | `render` (the finished video or a part of it, made by the app with the person's settings or others, into `renders` or any folder; never in place of a file that is there, unless `replace`), `render_status` (waits, says how long it still takes, gives the files or the reason), `stop_render` (only what an agent started) |

An edit is a list of operations (`set`, `remove`, `add`, `move`) on the live scene, layers are named by their way: `["Three panels", "Girl"]`. It is
checked (`motion/check.py`) and arrives as one step of undo. A new error stops the whole edit. When the person changed something in the
meantime, the edit is done again on their version; numbers of layers are then refused, names are not. With the app closed, reading works by project
name. The app side: `app/README.md`, "Agents". Checks: `tests/test_agent.py`.

### What is wrong, and what is meant
Three things an agent need not search for, the program works them out (`motion/walk.py`, `motion/trouble.py`, `motion/here.py`, `tests/test_moments.py`):

- **The pass** (`check_frames`, `--check-frames`): the strict reader reads the file, this draws it, small: all along, inside every transition and every way in and out, at any depth. An error stops
  nothing, so all of them come at once, each with the seconds from where to where. About half a minute for a song. Over MCP it stops after 80 s and says where to go on. Run it before you say that something is done.
- **The log of errors** (`errors`, `--errors`): what the canvas or a render ran into, in words, with the place, the bare error for the agent, the seconds of the project, and whether it is still there (it is drawn
  once more). One file for all projects, `~/Library/Application Support/WeMotion/errors.json`, the last 100. The words come from the strict reader when it knows the mistake.
- **What is here** (`here`, `--here`, `--marks 3`): for a second or a quick mark: the frame with small ones of the second before, the slide with its own second, the line and the word that is sung, and every layer that is
  seen, from above: how much of the frame, its box, what covers it, what is coming, going or in a transition, notes of the person. Sizes are measured, not calculated: the frame is drawn with the layer
  and without it, so they are right under any camera, edge or effect. `quick_marks` (`--marks`) gives all quick marks on one sheet with a line for each. The small pictures are files: `marks/3 at 12.400 s.jpg` in the project is what the person saw when the mark was set (the app keeps it and takes it away with the mark), the others are drawn when they are asked for.

**Quick marks** are set by the person while they watch (the key M in the app): `quick_marks: [{n: 3, t: 12.4}]` in the project or in the slide that was open, `t` in its own seconds, `n` counted through the whole project.
`text` is a comment, if there is one. An agent sets its own with the tool `mark`, where it is not sure: `{n: 4, t: 136, text: "...", by: Claude}`, always with a comment; it removes only marks of agents. Nothing is drawn from them. A person presses a little late, so look at the small frames, too.

## Formats
- `mov` — ProRes 4444 with alpha. The main format for CapCut (Mac), Final Cut, DaVinci, Premiere.
- `webm` — VP9 with alpha. Small; Blender, OBS, browsers.
- `png` — PNG sequence. Universal and lossless (Blender VSE, After Effects, anything).
- `preview` — mp4 over a solid background, just for viewing.

`mov`, `webm` and `preview` are written with the colors of HD (bt709) and say so in the file, so a player, an editor or YouTube shows the colors of the scene.

## Layers
- `text` — `split: chars | words | lines`, `font`, `size`, `color` or `gradient`, `stroke`, `shadow`, `tracking`, `align`
- `bubble` — words in a speech bubble with a tail to the one who speaks ("Comics")
- `image` — any PNG (for example from an image generator), `width`/`scale`
- `shape` — `rect | ellipse`, cloud, burst or a figure of the library, `size`, `radius`, `color`/`gradient`, or `stripes` that can run ("Ribbon, stripes and the colors of a project")
- `ribbon` — color bands across the frame: straight, a wave or through points, also as a floor (the same place)
- `svg` — an SVG file rendered with resvg, `width`/`scale`, plus `animate`: tracks on elements inside it (see below)

### Off, hidden, locked
Any layer, slides and zones too, can say:
- `off: true`: not on the picture, not heard and not in the video, but kept here with its settings. Its place and time stay empty: a panel leaves a hole, anything else its seconds.
- `hidden: true`: only the app hides it while somebody works. The video has it, the engine does not look at it.
- `locked: true`: seen, but nobody moves, changes or removes it or anything in it. The app and the MCP server (`edit_scene`) refuse, only the person takes the lock off.

### When a layer is there
Every layer is a piece on a timeline, like in a video editor: `start` (0 when nothing is said) and `duration`, seconds of the slide it lies in.
Without a `duration` it stays until the end (a slide: 3 s). Several pictures or clips one after another are just layers with their times, no slides around them:

    - {type: video, src: assets/run.mp4, width: 1920, start: 0, duration: 2.5}
    - {type: video, src: assets/run.mp4, width: 1920, start: 2.5, duration: 2, from: 6}    # the same clip from its 6th second
    - {type: image, src: assets/stop.png, start: 4.5, duration: 3, out: {preset: pop}}

- Nothing is drawn before the start and after the end. Where two overlap, the one lower in the list is in front.
- What is in it counts from its start: `in`, `out`, `move`, the times of its effects. So it can be moved as a whole. Lyrics follow the song, `start` and `duration` only cut off lines.
- `transition` lets a layer take over from the one that ends where it starts, see Transitions under Slides.
- `pin` puts the start or the end on a mark, see Slides. The app remembers the track of a piece as `track`; the engine does not read it.
- `python -m motion scene.yaml --check` says what is never seen and what leaves after its end.

## Layer animation
    in:   {preset: drop, duration: 0.9, stagger: 0.09, order: forward|reverse|center|random, easing: outBack, params: {...}}
    out:  {preset: pop, duration: 0.35, easing: inBack}      # it is gone at its end; at: 2.9 = that long after its start

Enter presets: appear, fade, slide, pop, blur_in, spin, typewriter, wipe, drop ("plop"), rise,
zoom_in, zoom_out, stamp, flip, bounce_in, back_in, spring_in, spring_pop, fly, reveal_up, shapes.
What it does while it is there is an effect: `sway` (wave, float, breathe, heartbeat, rock, jelly, tremble), `spin`, `flicker`, `bounce`, see [Effects](#effects).
An exit (`out`) plays any enter preset backwards.
`appear` moves nothing: the layer is simply there at `delay`, or gone at `at`. Light, sparks and the like around it are effects, see
[Effects](#effects).

`shapes` is a mask: the picture comes in through growing figures, and as an `out` it goes away through holes of that shape. One
figure or a scatter of them, until nothing is left between them:

    out: {preset: shapes, at: 4, duration: 1.6, params: {figures: [turtle, shark, starfish, jellyfish], count: 30, begin: from_left, rim: 8}}

Only the figures and their `count` are given, the map is made by the program: even but not in line, every figure equally often, the
same ones not side by side, each turned by up to `turn` degrees. It is the same in every render; another `seed` gives another map.
`count: 1` is one figure at `x`, `y` (parts of the picture). `begin`: at_random, from_center, from_left / right / top / bottom, `spread` =
how much later the last one begins. `size` = how large they pop up, `rim` + `paper` = a paper edge around the holes. The same preset is
a transition between slides. Figures are files: `motion/shapes/*.svg` and your own SVG or PNG in `<library>/Shapes/` (what is not
transparent is the figure; without transparency, what is dark). See `motion/shapes.py`.

Easings: the full Penner set (`in/out/inOut` × Sine, Quad, Cubic, Quart, Quint, Expo, Circ, Back, Elastic, Bounce),
`linear` and `spring`. See `motion/easing.py`.

## Moving a whole layer
`move:` keyframes move a layer as a whole around `origin` (default: its `position`, else the canvas center), in layer time.
For a camera, set `origin: [960, 540]` so it zooms around the middle of the frame.
Props: `x`, `y`, `scale`, `rot`, `opacity`; keys are `[time, value]` or `[time, value, easing]` (as in SVG tracks).
A slow camera over a background image:

    - type: image
      src: assets/cover.jpg
      width: 1960
      move:
        scale: [[0, 1.0], [220, 1.12]]
        x: [[0, 0], [220, -130]]

The editor's Edit mode shows the layer at rest, without the move.

## Music
A song is an extension of a project: it brings beats, words and sections. Music that is only heard, noises and the sound of clips need none,
see [Sounds](#sounds). A project can reference a song; it is never copied into the project. The preview mp4 gets the audio
(cut to the same range for `--range`). `offset` is the scene time where the audio starts. A missing file is a warning.

    music:
      audio: /path/to/Song [Audio, Processed, Release].wav
      offset: 0
      volume: 0.8                  # 1 = as it is
      fade_in: 1                   # s, 0 by default
      fade_out: 3

The song fades out where the video ends, the end of the active zone, or where its file is over before that. Move the end and the fade goes with it.
The song of a slide fades where that slide begins and ends in its place. Words, beats and sections stay as they are.
With song data the project also has beats, word timings and sections, and the `lyrics` layer can use them:

    music:
      audio: /path/to/song.wav
      song: music/song.json        # snapshot of WeSuno's get_word_timing (lines, words, sections)
      beats: music/beats.json      # detected from the audio
      offset: 0

`motion.music.import_song(project_dir, word_timing, name="too-high")` writes the snapshot into `music/<name>/`, detects the beats
and returns this block.

**A song on any slide.** `music` can lie on the project or on any slide in it, and everything inside listens to the nearest
song above it: beats, words, sections, pins, poses. A song of a slide runs on the slide's own time (`offset: -43.3` = the slide
begins 43.3 s into the song) and moves with the slide. So a long clip of three songs is three slides, each with its `music`, and
none in the project. What is heard when songs meet:

- a song of its own silences the one around it while the slide is on screen; the outer song runs on unheard and is back afterwards
- with a transition the sound crosses over during the same time as the picture
- in a carousel only the main screen sounds; the change happens while the next screen comes to the middle
- of two songs at the same moment the one that started last is heard

`styles` are looked up the same way: the slide's own first, then those around it. A pin of a slide stands on the song around the
slide, the pins inside it on the slide's own song. Code: `motion/sound.py`; checks: `tests/test_songs.py`.

## Sounds
    - type: sound
      src: /path/to/steps.wav     # any sound file, or a clip: only its sound is used. Referenced, not copied
      start: 2
      duration: 6                 # without it, until the file is over
      from: 3.5                   # seconds of the file; `to` defaults to its end
      speed: 1                    # the pitch stays
      end: loop                   # begins again; without it, silence when the file is over
      volume: 0.5                 # 1 = as it is
      fade_in: 1
      fade_out: 2

A fade lies at the edge of the piece, wherever it is trimmed to, and at the end of the active zone when the piece goes on after it.
A sound is a layer that is not drawn. Sounds are added to each other and to the song, none silences another. **Clips** keep their sound: `sound: true`
on a `video` layer lets it be heard, cut, sped up and repeated with the picture, with the same `volume`, `fade_in` and `fade_out`. Without `sound: true` a clip is silent.
`sound: false` mutes a sound, or a slide with everything in it, its song too. `clip_sound: false` on the project or a slide mutes all clips in it at
once, at any depth. `tracks: [{n: -1, sound: false}]` of the project or a slide mutes a track of the editor: every layer in it with `track: -1`. What lies in a slide goes with the slide: it crosses over in a transition, and a panel or a screen that stands still is silent.
Only the `preview` mp4 has sound; `mov` and `webm` are pictures. `-f preview --picture-of old_preview.mp4` lays new sound under a preview
without drawing it again. Code: `motion/sound.py`; checks: `tests/test_sounds.py`.

## Lyrics layer
Turns the song into paper plates: every word pops in when it is sung, bobs on the beat (a `bounce`, see [Effects](#effects)) and leaves in its section's
style. Backing vocals become oval stickers; a line with two or more `stair_words` slams down as a staircase.
Settings cascade: defaults → `sections` by kind (`verse`, `pre`, `chorus`, `bridge`, …) → `lines` by id → `words` by id.

    - type: lyrics
      seed: 7
      hero: [angel, saint, trouble]          # bigger, hero font, polka dots
      stair_words: [perfect]
      font: [Bowlby One, Arial Black]        # the first installed one is used
      hero_font: [Shrikhand, Georgia Bold Italic]
      sections:
        verse: {angle: 7, exit: knock}       # exits: knock, fall, float, fade_out (or any reaction)
        bridge: {exit: float, beat: false}
      words: {L24.W6: {hero: true}}

Layout positions are made for 1920×1080 for now. See `motion/lyrics.py`.

### Scrolling lines

Instead of plates a line can stand as one giant row of letters that moves through the frame while it is sung:

```yaml
      sections: {chorus: {scroll: auto}}      # auto | jump | follow | steady; without it: plates
      lines: {L10: {scroll: jump}, L12: {scroll: off}}
      scroll_size: 0.57                       # letter size, part of the frame height (also per section or line)
      scroll_y: 0.52
```

`jump` hops from word to word (fast singing, long lines), `follow` keeps the sung word near the middle, `steady` moves at
one speed. `auto` picks for each line: fast or long lines jump, slow short ones follow or go steady. Lines without a pause
between them make one row. A look can set `scroll: {font, color, key, line}`; otherwise the colors come from its palette and
hero plate. The `cast` command reports per line `scroll`, `mode`, `suggest` and `rushed` (too fast to read at this size).
In the app: Lyrics inspector → Plates or scrolling line; single lines in Words & Roles. See `motion/scroll.py`.

### Lines around a figure
A line can stand on both sides of a figure: its beginning on the left, its end on the right.

```yaml
      divider: Dancer                          # the `name` of a layer next to the lyrics layer
      sections: {chorus: {around: true}}       # or per line; the nearest of `around` and `scroll` wins
      lines: {L8: {around: true, break: L8.W3}}   # break = the first word on the right
      space: 0.26                              # free room in the middle, part of the width (default: the figure's own)
```

Without `break` the line is divided after the punctuation mark nearest to its middle, else before a joining word, else in
the middle. The plates get the size that fills both sides. The figure is an ordinary layer (image, video, svg, shape): it is
on screen only with its lines, with its own `in` / `out`, and stays while lines follow each other; a slide keeps its own time.
Without `divider` the middle just stays free, for a figure that is already in the background. The halves part sideways
before the next line; a line's own `exit` wins. In the app: Lyrics inspector → How lines are shown, single lines and their
break in Words & Roles. Code: `motion/around.py`; checks: `tests/test_around.py`.

### Zones: where lines stand
A zone is a rectangle where lyric lines stand, so they leave the rest of the picture free. It is a layer that is not drawn, with a time of
its own. It lies in a slide, or above several slides and covers all of them.

```yaml
layers:
  - {type: slide, ...}
  - {type: zone, name: Left, box: [0.02, 0.05, 0.45, 0.9], start: 0, duration: 12}    # x, y, width, height: fractions of the canvas
  - {type: zone, name: Titles, box: [0.1, 0.84, 0.8, 0.13], size: 0.5, only: true}   # size of the plates; only: lines that are sent to it
  - type: lyrics
    sections: {default: {size: 0.9}, verse: {size: 0.8}, Verse 1: {zone: Titles}, "Chorus #2": {zone: false}}   # default = all lines
    lines: {L4: {zone: panel 1, size: 0.7}}                                           # zone: false = as if there were no zones
```

Where a line goes: to the zone that it or its section names; else to the highest zone on screen that takes all lines (not `only`); else it
stands as usual. "On screen" means in the middle of the line. Zones lie above those of the slides under them, later ones in the list above
earlier ones. Without `start` and `duration` a zone is there as long as the slide around it. Zones may share a name at different times.
Every panel is a zone too: `panel 1`, `panel 2`..., for lines sent to it. `free panel` is the panel that a figure walking over the
panels (a layer `aside: over` or `behind`, or one with a `move`) has left last: lines take turns with the figure. Before it has left any,
a line takes the nearest panel it stays away from; without a figure the line stands as if no zone was named. Rows break to the width of the zone and the plates get smaller
when they do not fit. A line goes away with its zone, unless words are still to be sung. In a zone `knock` drops the words down, not
sideways. `size` works without zones too. A section is found by kind (`verse`), then name (`Verse 1`), then its number among those of the
same name (`Chorus #2`). Scrolling lines, lines around a figure and backing vocals do not use zones.
In the app: + → Zone, the Zones lane of the timeline, Lyrics inspector → Where lines stand, Words & Roles. Code: `motion/zones.py`; checks: `tests/test_zones.py`.

### Words and roles
Every word plays a **role** (`body`, `hero`, `backing`, or any name such as `name`, `shout`); the look decides how
a role is drawn, the project decides who plays it. `cast:` rules apply in order, later ones win; selectors are all
optional: `match` (word forms), `ids` (word or line ids), `kind` / `section` + `n` (the n-th chorus…), `lines`
(lead | backing); `why` says the reason. There is one rule for the same words in the same place: choosing a role again replaces it and puts it last, and there is
none when the words have that role anyway. “Every i” and “every i in the choruses” are two rules. A rule that changes no word is grey in the app, “no effect”. Hand changes per word go to `words: {L24.W6: {role: hero}}` and win.
A role the look has no recipe for falls back (`fallback:` in the look, then name/accent/title/shout → hero,
whisper → body), so new roles never break old looks. In the app: Lyrics inspector → Words & Roles….
A line that is not shown like its section has a colored menu there; a line around a figure has a menu for a figure of its own (`lines: {L6: {divider: Name}}`).

### Looks
How the plates look (colors, fonts, plate recipe) is a **look**, kept apart from motion and layout
(`motion/looks.py`). A look is one YAML file: `palette` and `fonts` (tokens) → `roles` (body, hero, backing: font,
sizes, plate) → `plates` (recipes made of parts: `shape`, `fill`, `text`, `shadow`, `dots`, `grain`; `looks.SCHEMA`
lists their params). `colors.cycle` are [plate, text] pairs given to the words in turn (one counter through the
whole song, so neighbors differ); `colors.soft` for soft sections; a role with its own `pairs:` cycles through
those instead (e.g. every hero red, or one color for everything).

A look can `extends:` another and hold only what differs (dicts merge deeply, other values replace); plates can
extend plates. Built-in looks are in `motion/looks/` (Paper Pop, Swiss Minimal, Garage Linocut, Color Bands); the user's are in the library's
`Looks/` folder (`$WEMOTION_LOOKS`) and win on equal names. In the layer:

      look: Swiss Minimal                                  # a library look
      look: {extends: Paper Pop, palette: {orange: "#3A7BD5"}}   # changes kept in the project

**Color Bands** goes with the Color Bands girls and ribbons: words are pieces cut from the ribbon, `hero` words are letters made of bands, the role `band` is a word with bands under it.
The bands of the letters should differ from the ground of the scene: `look: {extends: Color Bands, plates: {letters: {text: {bands: [light, bright, main, warm]}}}}` for a dark one.
Any look can have them: `bands: {where: edges | under, width: 0.09, colors: [...], by_fill: {dark: [...]}}` in a plate, `bands: [...]` in its `text`.

`font`, `hero_font` and `palette` on the layer still work as shortcuts. Serve commands: `looks`, `look_sample`
(a sheet of sample plates), `look_new`. In the app: Lyrics inspector → Look → Browse….

## Slides
A project is a slide, and a slide can hold slides: `slide` is one more layer kind, with `layers` of its own. Everything
works the same at any depth, and a slide takes `position`, `scale`, `in` / `out`, `move` and `effects` like any layer.

    width: 1920
    height: 1080
    layers:
      - {type: image, src: assets/cover.jpg}
      - type: slide
        name: Dancers
        start: 44.1          # its place on the timeline around it
        duration: 7
        from: 0.5            # own time cut off its beginning (default 0)
        in: {preset: fade, duration: 0.5}
        layers: [...]
      - type: slide
        start: 51.1
        duration: 3
        layers: [...]
      - {type: lyrics}       # above the slides: runs through all of them

- **Two clocks.** Animations inside a slide run on its own time, from 0. The song (beats, sections, words) is heard at the
  slide's real place on the timeline, at any depth.
- Without `duration` the project ends with its last layer that has an end.
- **The active zone** is what can get into the video: until `duration` of the project, and in a slide until `active_until`, in its own seconds (without it: all there is in the slide).
  What lies later is kept aside. It is never drawn or heard outside, however long the slide is there, also not under the transition of the next one; what lies over the end of the zone stands still from there on.
  Trimming is another thing: `from` and `duration` of a slide say which part of its zone is seen in this place, and a transition may show a little more of it. Linked copies share the zone.
- Fps and the size of the finished video belong to the project alone. `music` and `styles` can lie on any slide, the nearest above
  counts (see Music). `styles` are named animations; any in/out can use one with `{style: name}` plus overrides.
- **Pins.** Instead of numbers the start and / or end of a slide, or of any other layer, can stand on marks and move with them:
  `pin: {start: {section: Chorus, n: 2, plus: -0.3}, end: {section: Chorus, n: 2, edge: end}}`, or `{marker: Drop}` for a
  marker (`markers: [{t: 51.2, name: Drop}]`) of the slide around it. `n` counts sections of the same name. Song sections work
  at any depth. `start` / `duration` in the file are then the last known values, used when the mark is gone (with a warning).
  **A word or a beat** of the song is a mark, too: `pin: {start: {word: Fine, line: "Bad day, fine"}, end: {word: Fine, line: "Bad day, fine", edge: end}}`,
  `edge: line` = when its line is over; `pin: {start: {beat: 34}, end: {beat: 36}}`. Capitals and commas do not matter, `n` is the n-th such word in lines
  with this text. The line belongs to the mark: when the lyrics change and it is gone, the layer stays where it was and `--check` says so, it never
  jumps to another word. The song is the nearest one above the layer. `--words` after the scene file lists lines, words and their seconds (`--words "Slide"`
  = in the time of that slide). Code: `motion/words.py`; checks: `tests/test_slides.py`.
- **Transitions.** `transition: {preset: tear, duration: 0.7, easing: inOutCubic, params: {from: left}}` on a slide: how it takes over
  from the one before. Presets: fade, push, cover, zoom, flash, iris, wipe, tear (torn paper), shapes (growing figures, see Layer animation), overgrow (the figures of the frame before it cover the screen, see Scattered figures), bands (its colored bands do, and land as the next frame, see Color bands). It begins at the slide's start; the
  slide that ends there plays on underneath until it is over, so nothing has to overlap. The new slide must lie above the old
  one in the list. Layers above both (lyrics) are not touched. Add one in `motion/transitions.py`.
  A picture, a clip, words, a shape or an SVG can have one, too: it takes over from the nearest layer below it in the list that ends where it
  starts (of the same `track`, when there is one). That one stays under the transition, a clip goes on or holds its last frame; `--check` says when there is none.
  `before: hold` in the transition stops the one before at the moment it was trimmed to: a clip whose next shot begins right after the cut does not show it. Its sound ends at the cut, too.
  Without it (`before: plays`) it goes on into what was trimmed off.
- **One slide in several places.** The content lies once in `shared: {dancer: {size, layers, markers}}` of the project, and every
  place is `{type: slide, use: dancer, start: …, duration: …}`. A change in the content is seen everywhere; time, length, position,
  scale, motion, effects and transition belong to the place. Shared slides that stand nowhere are dropped on saving.
- **The time of a place.** `from: 4` shows a slide from its second 4 on. With `clock: project` on the place it goes by the time of the project instead, at any depth: at second 12 of the video
  its second 12 is seen, and `from` is only the last known number. For film shots of one place: every shot is a slide with a linked copy of the same street, larger or smaller (`scale`), and its own clip of people.
  The street goes on over each cut and stays right when a shot is moved. Give a shot `from` instead (and no `clock`) when its street should begin somewhere else. In a panel the page says what time it is, `clock` does nothing there.
  Drawings (SVG) in an enlarged slide are drawn at the size they are seen at, pictures and clips give the pixels they have.
- **Small slides.** `size: [w, h]` gives a slide a canvas of its own: a transparent picture that stands at `position` at any
  `scale`; what is outside the canvas is cut off. Without `size` a slide is as big as what is around it.
- **Running strip.** `strip: {direction: left, speed: 150, gap: 40, rows: 2, row_gap: 60, counter: true, stagger: true, offset: 0.4}`
  on a slide repeats it in an endless row across the canvas; made for small slides (`size`). Only figures in view are drawn, and the
  slide is rendered at most 8 times a frame however many there are (once without `offset`, the head start of each figure in seconds).
- **Edge.** `edge: {kind: torn, params: {rim: 10, rough: 0.7}, seed: 1}` goes around any slide, see Edges. It belongs to the place, like effects.
- **Panels.** `panels:` in a slide (or in the project) puts the slides in it side by side, all at once (`motion/arrange.py`):

      panels: {gap: 26, margin: 26, direction: across, widths: [1.15, 0.9, 1], color: "#FFFFFF", shadow: true, edge: {kind: torn}}

  `edge` is one edge for all, a slide's own wins. A panel shows its slide as large as it takes to fill it; `focus: [0.5, 0.5]` is the
  part that is seen, `scale` above 1 comes closer. `aside: over` on a slide: it is no panel and lies over them.
  With a `route` they live: only the active one plays and the camera goes to it, see "Comics".
  `aside: behind` on any layer: it is seen only through the panels, so it passes from one to the next under the edges.
- **Aside.** Whatever the behaviour of a slide is, what lies in it takes part, unless it says `aside: over` (it is just there, in its place in the
  list) or `aside: behind` (the same, and panels cover it with their frames and dividers; elsewhere it is as `over`).
- **Carousel.** `carousel:` makes the slides whole screens in a row that scrolls from one to the next, the neighbours smaller and darker:

      carousel: {time: 3.4, front: 0.66, side: 0.46, shade: 0.38, gap: 70, direction: across, fill: true, ring: true, begin: front}

  The middle of a change is the start of the next slide. `begin: front`: a screen stands still until its own start; `seen`: it plays as
  soon as it is seen. `fill: false`: the neighbours are always in view. `in`, `out` and `transition` of the screens are not used;
  `aside: over` on a slide keeps it out of the row. Both are part of the slide's content, shared slides included, and see one level down only.
- **Relay.** `relay:` lets what is in the slide appear one after another, each in its own place, and go again:

      relay: {direction: right, every: beat, stay: 1.1, end: again}
      inside_effects: [{effect: flash, trail: 2.4}]     # how each one looks when it comes and goes; without it they are simply there

  `direction`: right, left, down, up, layers (their order). `every`: half, beat, two, bar. `stay`: how many of these steps each one stays.
  `end`: again, together (all at once, then again), stay (all at once, and they stay).
  A layer with poses takes part once per pose: poses of a picture are spread over the frame, those of a video stand where the figure was
  in the clip (`pose_spots: spread | place` says it for one layer). `aside: over` on a layer: it is just there. What fills the frame takes no part.
  In and out of the layers are not used. Code: `motion/relay.py`.
- **Travel.** `travel:` lets the world pass by as if the camera went with the people, who walk in place. One behaviour for a city, a beach, a desert, space:

      travel: {speed: 300, direction: right, pace: [{at: 6, go: 0}, {at: 9.5, go: 1}], soft: 0.6, life: 1.5}
      layers:
      - {type: svg, name: Sun, ...}                                            # says nothing: it stays, like the people
      - {type: svg, name: Lighthouse, ..., passes: {distance: 14}}             # 14 times as far: 14 times slower
      - {type: svg, name: Palm, ..., passes: {distance: 1.2, vary: 0.4}}

  `speed`: px a second of what is beside the people (distance 1); set it so that their feet do not slide. `direction`: where the people go. `pace`: from a second of the slide
  on they go so many times as fast (0 = they stand), everything starts and stops together; `soft` seconds it takes. `life`: how fast things move by themselves (Spin, Sway, `move`,
  parts of a drawing, `drives`), it goes on while they stand; clips, words and what answers to the beat keep their time.
  `passes` of a layer: `distance`; `again: true` (it comes again), `false` (once), a number (after so many px), `mirrored` / `joined` (edge to edge); `drives`, px a second of its own, a bus or a cloud
  (less than 0: towards the people); `vary` 0..1, smaller and elsewhere each time it comes again. Things of the same distance are one row and come again together, rows differ in length, so the picture
  never repeats as a whole. What lies outside of the frame is the road ahead: put more things there to make a row richer. What is as wide as the frame has no end by itself, every other copy mirrored.
  A thing of several layers gets the same `passes` on all of them and no `vary`. `aside: over`: it takes no part. Code: `motion/travel.py`, checks: `tests/test_travel.py`.
- **Places.** `place: {name: Panel 1, size: [600, 900]}` on a picture, video, svg, text or slide makes it a place of a template. A place
  with no `src` (a slide: no `layers`) is drawn as a dashed box with its name. A template itself is a scene with one slide, kept by the app.
  Templates that come in a style and on the words of a song: "Roles, styles and templates".
- **Crop.** `crop: [x, y, w, h]` shows a part of an image, as it does for a video: fractions of it, `width` is that of the whole picture.
- **Collage motion.** One setting moves all the layers of a slide, whatever the design is:

      collage:
        in: {preset: one_by_one, params: {pace: auto}}      # or jump_and_fill {missing: 0.35, pace}, fly_together {time}
        middle: {preset: burst_and_back, at: 6, params: {away: 1.6, time: 1.5}}
        out: {preset: burst, params: {time: 1.5}}           # `at` (seconds from the slide's start) is optional in both

  The motion reads the collage: a layer that covers the frame is the base and stays, big elements come first, nothing lands before
  what it lies on, landings fall on the beats (without a song a beat is 0.5 s). A layer inside can say `comes_last: true`,
  or `aside: over`: it does not move, like the base. Elements keep their own in / out. The slide before is seen under a sheet that jumps in. It belongs to
  the place, so linked copies of one collage can move differently. Code: `motion/collage.py`; checks: `tests/test_collage.py`.
- **Older forms** are not read any more (`slides:`, `cutout`, `frame` and `gap` of a slide): the check names what took their place. A project with a list `slides:` is not opened at all, so its file stays as it is.

Try `scenes/sequence.yaml`. Code: `motion/slides.py`; checks: `tests/test_slides.py`.

## Comics: script, speech bubbles, a route through the panels
A page is a slide with `panels` and a route, a panel is a slide with a picture or a clip, a bubble is a `bubble` layer.
Bubbles work on any picture or clip, a page is not needed.

**Script.** `script:` of the project holds what happens and who says what, read from top to bottom like a book. It is not drawn by itself:

```yaml
script:
  about: Two agents at a party. A stone has to leave the house before midnight.
  cast:
    Nova: {about: "the lead, throws energy with her hands", color: "#C6453A"}
  scenes:
    - name: The bar
      lines:
        - {what: "Nova at the bar. A man with a glass comes closer."}
        - {id: d1, who: Nova, say: "Smile. He is looking."}
        - {id: c1, say: "One song later"}            # nobody says it: words of the storyteller
```

A bubble or a text with `line: d1` takes its words from there, so a line is written and corrected in one place. When it is said is the business of
the layer (`in: {delay: 2.4}`), not of the script.

**Speech bubble.** A layer of the type `bubble`: words in a shape that grows with them, with a tail to the one who speaks:

```yaml
- type: bubble
  line: d1                             # or text: "..."
  position: [620, 240]                 # the middle of the bubble
  size: 46                             # of the letters; `font`, `color`, `align`, `line_height` as for a text
  kind: speech
  to: Nova
  point: mouth
  in: {preset: pop, delay: 2.4, duration: 0.3}
```

`kind`: speech, thought, shout, whisper, caption (a box of the storyteller), sound (KRAK!, a burst of its own). The last two have no tail, and their line in the script has no `who`.
A bubble stays until its visit is over; what lasts a moment leaves by itself: `out: {preset: pop, at: 3, duration: 0.2}`, seconds of the visit. `to` is a layer of this slide, or a way into a slide in it
(`[Bar, Nova]`); `point` is one of its Points (see Effects), or a place `[x, y]` on this canvas, without `to`. The tail follows the point through a
clip, poses and moves. More: `width` (longest row, else it finds a good form itself), `paper` (its color), `stroke: {width: 5, color: "#1B1714"}` (the line around it), `padding`, `reach` (how far
the tail goes to the point).

**Mouths and a free place** are found by macOS Vision, offline (`motion/faces.py`). Mouths become points `mouth`, `mouth 2`... from left to right, and in a
clip they are followed. Heads thrown back, small and drawn faces can be missed: set such a point by eye. The free place is near the speaker, off
faces and other bubbles, inside what the panel shows, and free all the time that the bubble is there. It is read after the bubbles that came before it, so ask for the places
in the order in which the lines are said, and set each one before you ask for the next.
Agents use `find_mouths` and `bubble_spot`; on the command line `--mouths Page Bar "Bar clip"` and `--bubble-spot Page d1`, the way to the layer; the engine has `{"cmd": "mouths"}` and `{"cmd": "bubble_spot"}` in `--serve`.

**The page.** Panels with a **route** live one after another: a comic, or a living collage. It says who is active and when. Paper and ink frames are only a look,
in the app *Ready Looks, Comic Page*; the route works on any panels:

```yaml
panels:
  gap: 22
  color: "#F3EAD6"                     # the paper
  shadow: false
  widths: [1, 1.5, 1]
  edge: {kind: comic, params: {width: 5, style: double, shadow: 0.35}}
  camera: {time: 1.0, room: 0.03}      # how long a move takes, how much is seen around the panel
  route:
    - {active: Terrace, at: 1.2, stay: 6, focus: [0.5, 0.06]}   # focus: the part that is seen when a panel is higher or wider than the screen
    - {active: Office, stay: 4, name: The call}
    - {active: Terrace, name: The answer, stay: 8}   # the same panel again: its clip goes on where it stopped
    - {active: [Office, Terrace], stay: 5}           # two at once, both bright and alive, the camera shows both
    - {}                                             # nobody: the whole page is seen
```

A visit begins at `at`, else when the one before it is over (`stay`, 4 s when nothing is said), so a longer visit moves the ones after it along. `active: all` = all of them.
Who is active and what is seen are two things: `camera: page`, a name or a list of names in a visit looks somewhere else.

**A panel that stands** while something is read is a visit of its own: the same panel three times, and the one in the middle has its clock off. Clip, sound and all that is in the panel stop and go on from there; what lies over the page lives,
so put the name, the bubbles and a flash there, with `visit: Freeze`. A longer `stay` moves everything after it along. Another panel may be visited in between:

      route:
        - {active: Runner, at: 1, stay: 2}
        - {active: Runner, name: Freeze, stay: 3, states: {active: {plays: false}}}      # in the app: Stands still
        - {active: Office, stay: 3}                                                       # meanwhile
        - {active: Runner, name: Goes on, stay: 4}

Everything a panel does is a setting. The usual ones make a comic:

| Setting | Values, the usual one first |
|---|---|
| `states: {inactive: {plays: …}}` | false: a panel stands still, all that is in it, until it is active / true |
| `states: {inactive: {bright: …}}` | 0.55 / 1 = as it is. While nobody is active all are bright |
| `states: {active: {open: …}}` | 0: the frame stays in its place / 1: it opens, as far as what is in it lets it. In between: a part of the way |
| `states: {active: {opens_to: …}}` | picture: until the whole picture is seen, in the form the picture has / page: over the whole page, the picture is cut off to fit |
| `neighbors`, of the page or of one visit | shrink: while a frame is open the dividers move, the others get smaller and stay whole / leave: they keep their size and move out, the border of the page cuts them / under: it lies over them |
| `states: {active: {view: …}}` | which view of its frame, when the frame has several, see Frames with views |
| `color` | none: what lies under the page is seen between the frames / the color of the paper |
| `states: {inactive: {zoom: …, focus: …}}` | 1 / 2 = twice as close, `focus: [0.5, 0.9]` = its lower part: first only the feet are seen, then the whole dance |
| `enlarge` | 2: frames open and the camera comes close until a picture is twice as large as its own pixels / 0 = no limit |
| `states: {active: {frame: …}}` | held: its whole frame stays on the screen, sides that would be cut off move in, the picture stays where it is / own |
| `begin`, of the page or of one visit | continue / start; a visit also takes a marker of the panel or a second: `begin: Act 2` plays another clip when we come back |
| `clip_end` | hold: a clip that is over keeps its last frame / loop / bounce. The `end` of a clip itself wins |
| `bubbles` | close: they go back into the mouth when their panel is left / stay |
| `camera: {follow: …}` | true: it goes to what is active / false: the whole page is seen |
| `camera: {close: …}` | 0.4; 0 shows all of a high panel, 1 fills the screen |

There are four states, `waiting`, `next`, `active` and `shown`; `inactive` means the three that are not active, each of them can differ from it. A panel (`states` of its slide) and
a visit can have settings of their own; the nearest to the moment wins: page, panel, visit. A living collage is `states: {inactive: {plays: true, bright: 1}}`, `clip_end: loop`, `camera: {follow: false}`.

**What is in a frame says how far it opens** (`motion/window.py`). A vertical clip of 720p would get blurred over the whole width of the screen, so its frame stops before that; a 4K
picture may fill it. A `zoom` is a wish of its own and has no limit. Pictures and clips that have more
pixels than their layer is wide are drawn from them when they are seen from near. Cut-out ones are not, nor pictures with an edge.

**Lines** (`motion/lines.py`). The dividers can lean, on a page and in `panels`: `slant: [12, -8]`, degrees, one for each, or one number for all. More than 0 leans like /, and
between panels that stand one below the other it rises to the right. Up to 40. The space between the panels is as wide as before, rows follow the slanted lines around them, the outer borders
of the page are straight. A line keeps its angle when it moves, for an open frame or for the camera: the middle of the side stays on the screen, a corner may leave it. When a frame opens
(`neighbors: shrink`), the lines around it go along and the other panels share what is left, however little it is; one that has no room at all goes out over the border. With `neighbors: leave`
they keep their size and slide out: the part that is still seen has no line along the edge of the screen, so it reads as a neighbor and not as a small frame of its own. Inside the page,
between two open frames, there is no border to leave over, there they share the room.

**Pages that turn.** Pages can be the screens of a `carousel` in the slide around them: end the route of each with `{}`, so that the whole page is seen when it turns, and put something under
the carousel, it is seen between the pages. When the paper should stay and only the frames fly, give the pages `color: null` and the carousel
`{front: 1, side: 1, shade: 1, gap: 0, fill: false}`, and lay the paper under it as a layer of its own.

**Somebody who shows the pictures.** A hostess who walks over the empty page and points at the frames needs no frame herself. Either she is a panel with `edge: {kind: none}` and
`states: {inactive: {plays: true, bright: 1}}`, and is active together with the clip she shows, or she is a cut-out figure over the page, `aside: over`.

**Several active panels** that open share the page: they stand side by side, each gets a part as large as what is in it needs, the others make room. With
`states: {active: {open: 1, opens_to: page}}` in the visit two of them split the screen, a phone call. The camera shows both. One that is active is never pushed out by another one.

**Any form.** `shape: circle` in the slide of a panel gives its frame another form in its place: box, circle, cloud, burst, or a figure of the library (`motion/form.py`). Every edge goes
around slanted panels and figures; only the cut corners of the comic frame are rounded there.

A panel that stood still has a clock of its own. Its beats are those of the song at the time when it plays; lyrics, a Relay or a Collage in it hear the song of its first visit.
Without a route all panels play. A row of the page is a slide with `panels: {direction: down}`: it takes the gap, the shadow and the frames of the page. With a route of its own it is no row but a page by itself.

**Insets.** A slide with `inset` is a window that lies over the page (`motion/inset.py`): the boss in a circle while the others talk, a thought with a clip in it, a magnifying glass.

```yaml
- type: slide
  name: Call
  position: [745, 205]                 # the middle of the window, on the page
  scale: 1.9                           # closer; `focus` = the part that is seen, both as in a panel
  focus: [0.95, 0.12]
  visit: Terrace                       # it goes with the visit; `start` counts from it. Without a `duration` it stays until the visit is over
  in: {preset: pop, delay: 1}
  inset: {of: Office, size: [270, 270], shape: circle}
```

| Setting | Values, the usual one first |
|---|---|
| `of` | a panel, `[Row, Office]` in a row; without it the slide shows its own `layers` |
| `shape` | circle / box / cloud / burst, or a figure of the library (Growing figures). `size` is the box it fills |
| `clock` | scene: the time of the panel. Both show the same moment, and the panel goes on while the inset is there / own: the panel stands still |
| `begin`, `plays` | only with a clock of its own: where it begins (start, seconds, a marker) and false = one still moment |
| `clip_end` | as on the page / hold / loop / bounce |
| `tail: {to, point}` | small clouds that lead to the one who thinks it; also `paper`, `stroke`, `reach` |

It has the edge of the page, if it says nothing else. A bubble finds the one in it by its name: `to: [Call, Office clip], point: mouth`. The same panel as the active one
with a larger `scale` is a magnifying glass. The place of an inset is on the page, so the camera moves over it. It works on slides without a page, too.

**An inset grows.** A visit that names it, `{active: Call}`, makes it active: the window grows over the page and gets a straight frame, and goes back when the visit is over. In its slide
`states: {active: {opens_to: page}}` fills the whole page, without it the frame opens until the picture is seen, `open: 0` leaves it as it is. Without a `duration` it stays until it is small again.

The edge `comic` is in the library of edges, so any picture can have it: `width`, `color`, `radius`, `shadow` inside (`deep`: how far it reaches) and `style`:
double (the usual one), plain, corners, hand. Every other edge works on a page, too.

**Bubbles over the page.** A bubble can lie in the slide of the page, after the panels, instead of inside one: `to: [Terrace, Nova]`. Then it may cross the
frame and lie on a darker neighbour, away from the figure. Its positions and sizes are those of the page. With `visit: The answer` (the name of a visit, or its panel) it counts
its time from the beginning of that visit, moves along with it and goes when it is over; any layer over the panels can have `visit`. Without it, it goes when its panel is
not active any more, if it has no `out` of its own. A bubble inside a panel is cut off by it, and pushed along when its frame moves in.

Code: `motion/route.py`, `motion/window.py`, `motion/lines.py`, `motion/form.py`, `motion/inset.py`, `motion/arrange.py`, `motion/script.py`, `motion/bubble.py`; checks: `tests/test_route.py`, `tests/test_window.py`, `tests/test_inset.py`, `tests/test_lines.py`, `tests/test_comic.py`.

**A whole small comic** that works as it is, with drawn shapes in the place of pictures: a phone call in a circle that grows, an answer, a split page.

```yaml
width: 1920
height: 1080
fps: 24
duration: 25
preview_bg: "#F3EAD6"
script:
  about: Nova climbs a tower. Ada watches her on the radar.
  cast: {Nova: {about: the climber}, Ada: {about: the voice on the phone}}
  scenes:
  - name: The call
    lines:
    - {what: "Nova hangs on a rope. A phone call from the office."}
    - {id: d1, who: Ada, say: You have company.}
    - {id: d2, who: Nova, say: I know. Say something nice.}
    - {id: d3, who: Ada, say: One helicopter. Yours.}
layers:
- type: slide
  name: Page
  start: 0
  duration: 25
  panels:
    gap: 22
    color: "#F3EAD6"                     # paper, and the frames of a comic
    edge: {kind: comic}
    shadow: false
    widths: [1, 1.2, 1]
    slant: [9, -7]                       # the dividers lean
    route:
    - {active: Tower, at: 1.5, stay: 5}
    - {active: Call, stay: 4, name: Ada calls}                 # the inset grows into the whole picture
    - {active: Tower, stay: 4.5, name: Answer}                 # the same panel again, with a name of its own
    - {active: [Tower, Office], stay: 5, name: Both, states: {active: {open: 1, opens_to: page}}}      # they split the page
    - {}                                                       # the whole page
  layers:
  - type: slide                          # a panel. In a real one lies an image or a video, and bubbles point at a `mouth` that `find_mouths` gave it
    name: Tower
    start: 0
    duration: 25
    size: [900, 1200]
    layers:
    - {type: shape, size: [900, 1200], color: "#2E5E8C", position: [450, 600]}
    - {type: shape, name: Nova, shape: ellipse, size: [260, 260], color: "#D9583B", position: [420, 380]}
  - type: slide
    name: Office
    start: 0
    duration: 25
    size: [900, 1200]
    layers:
    - {type: shape, size: [900, 1200], color: "#4F7A5B", position: [450, 600]}
    - {type: shape, name: Ada, shape: ellipse, size: [260, 260], color: "#3A2A24", position: [500, 380]}
  - type: slide
    name: Disco
    start: 0
    duration: 25
    size: [900, 1200]
    layers: [{type: shape, size: [900, 1200], color: "#C98A2B", position: [450, 600]}]
  - type: slide                          # over the panels: Ada in a circle while Nova is active
    name: Call
    visit: Tower
    position: [640, 330]
    scale: 1.6
    focus: [0.6, 0.2]
    in: {preset: pop, delay: 0.8, duration: 0.4}
    inset: {of: Office, size: [280, 280], shape: circle}
    states: {active: {opens_to: page}}
  - {type: bubble, line: d1, visit: Tower, position: [880, 230], size: 30, to: [Call, Ada], point: right, in: {preset: pop, delay: 1.6, duration: 0.3}}
  - {type: bubble, line: d2, visit: Answer, position: [600, 210], size: 30, to: [Tower, Nova], point: right, in: {preset: pop, delay: 1.2, duration: 0.3}}
  - {type: bubble, line: d3, visit: Both, position: [1130, 180], size: 40, to: [Office, Ada], point: left, in: {preset: pop, delay: 1.3, duration: 0.3}}
```

**What the check says of a comic**: a bubble that comes when its visit is over, words that are seen for less time than reading takes, two visits with one name, an inset that is
made active when it is not there, lines of the script that nobody says yet, a tail that
ends too early to say who speaks, a bubble that lies on the mouth, more numbers in `slant` than there are dividers.

A picture whose parts come one by one is the same picture several times, each with its own `crop: [left, top, width, height]` in parts of the picture, its place and its own `in`: `scenes/slices.yaml`.

## Shapes and edges
What shape a thing has and what its edge is made of are two settings that do not know of each other. Any edge goes around any
shape: a picture, a clip, the poses of a sheet, an svg, a shape, a slide, all panels (`panels: {edge: ...}`), the pieces of a torn
picture (`pieces: {edge: ...}`). The recipe is kept, never a finished PNG. Sizes are scene pixels.

    - type: image           # or video
      src: assets/band.jpg
      width: 1500
      outline:              # its shape; without it all of the picture, or what is not transparent in it
        mask: auto          # auto = the main figure (macOS Vision, offline) | points | full (all of it, the points are kept) | form
        form: circle        # for mask: form: circle, ellipse, cloud, burst or a figure of the library; in the middle, not stretched. A slide takes only this one
        points: [[0.2, 0.1], [0.8, 0.1], [0.5, 0.9]]   # for mask: points, fractions of the picture
      edge: {kind: scissors, params: {rim: 12, snip: 9}, seed: 1}
      in: {preset: paper_fall, params: {from: top_left}}
      ground_shadow: {after: fade}   # keep | fade after the landing; `false` = none

`radius` rounds the corners of a frame before the edge goes around it, also between lines that lean; every edge but `film` and `scatter` has it.

| kind | settings | |
|---|---|---|
| `scissors` | rim, sheet, paper, border, border_color, snip, smooth, gaps, least, radius | straight snips, white paper left around; `smooth: 1` = the scissors go round in one soft flowing line, `0` = chopped; `sheet` = what the paper is, `border` = a white outline around it, see below |
| `torn` | rim, rough, size, solid, gaps, least, radius, paper | ripped by hand; `size: 0.25` = seen from far away, `solid: 0.5` = the picture is seen through the white rim |
| `worn` | wear, reach, size, corners, radius, paper | an old print: a straight outline, the ink rubbed off in patches and specks, more in the corners |
| `mixed` | rim, snip, smooth, rough, side, part, gaps, least, radius, paper | cut, one side torn |
| `line` | width, radius, color | inside a full picture or a slide, outside around a figure, like on a sticker |
| `film` | width, color | perforations along the long sides; around a figure the strip follows its outline |
| `flowers` | size, count, radius, color, second, middle, leaf | small flowers all along the outline |
| `scatter` | fill, count, size, uneven, loose, turn, spin, appear, halo | any figures along the outline, see Scattered figures |
| `bands` | colors, width, side, comes, comes_in, stands, moves, speed, pieces, gap, goes, goes_in, from, picture, radius | rings of color that are drawn, turn, fly apart, see Color bands |
| `comic` | width, style, color, radius, shadow, deep | the ink line of a comic page; `width: 0` = no line, only round corners and the shadow inside |
| `none` | | no edge at all: for a panel on a page whose panels have one, or for a whole page |

**What the paper is** (`motion/backing.py`, demo project Paper from the Background). A figure filmed before one plain pale wall need not be cut out along its hair: `sheet: background` of `scissors` leaves the background
of the clip or picture on the paper, the scissors go around both, so hair, fingers and heels stay as they are. `sheet: bright background` is the same with the wall brightened to white. `sheet: color` (the usual one) cuts along the figure and lays it
on paper of the color `paper`. `border: 7` puts all of it on a second sheet, white or `border_color`, that is seen all around, with any `sheet`. What works best: `{rim: 18, sheet: background, border: 7}`, or `{rim: 18, sheet: bright background}` without one.
Not for a wall with a pattern or a dark one. Clips, pictures and the poses of a sheet have it; what is transparent already has no background and gets paper of one color. With `crop` a neighbour that reaches into the cut is painted over with the wall.

**Scattered figures** (`motion/filler.py`, demo project Scattered Figures Demo). One frame, any filler: `fill: "blossom #F48FB1 #FFF6EC 70%, circle #F6B93B 30%"` names figures of the
library of growing figures (own SVG and PNG too), their colors and their part of all. A drawing keeps its colors, what is `currentColor` in an SVG takes the given one. `turn: 180` lets them
lie any way round, `turn: 0` keeps the top up, between them they lean a little. `spin` turns them all the time (they rock when the top stays up), `appear: 1` lets them pop up one after another.
**An empty frame** is a shape without a fill: `{type: shape, shape: heart, size: [900, 800], empty: true, edge: {kind: scatter, ...}}`, only its edge is seen. It lies over anything; when it ends
where the next layer with `overgrow` begins, its figures are the ones that grow, whatever else ends there is covered by them. `move: {scale: ...}` makes them grow as well, always sharp.
`where: all over` spreads the figures over the whole form instead: an empty `rect` as large as the canvas throws them over the screen. A shape with `clear: true` is not seen and keeps them away, put it on a face;
only when they grow over the screen they cover it. It stands still. `line: [[0, 0.8], [0.4, 0.2], [1, 0.6]]` of an empty shape, parts of its size, is a line that need not be closed.
Few and `loose` ones are no frame any more, only figures thrown around. In panels, strips, torn pieces and around a figure cut out of a clip they lie still. The next layer takes them over with

    transition: {preset: overgrow, duration: 2.4, params: {end: burst}}      # or vanish: gone at once

they grow and turn until the whole screen is covered, the scene changes under them, they burst apart. After a layer without such a frame it throws its own: `fill`, `count`, `size`.

**Color bands** (`motion/bands.py`, demo project Band Frames Demo). Rings of color around a picture, a clip, a slide or a shape, drawn anew in every frame, sharp at any size:

    outline: {mask: form, form: circle}      # round; without it they go around what is there
    edge: {kind: bands, params: {colors: "#2C8C8A #FFF6E2 none #F3A92B", width: 110, comes: drawn, stands: turning, pieces: 5, goes: as a ribbon}}

`colors` go from the picture outwards, `none` leaves the ground seen, `width` is that of all together. `comes` and `goes`: at once, drawn, from the middle, in pieces, as a ribbon; `stands`: still, turning, running colors,
on the beat of the song or evenly. `picture: opens with it` opens and closes the picture with its frame. For what fills the screen take `side: inside`. An empty shape (above) is a frame over anything.
They throw no shadow unless `ground_shadow` is given. In panels, strips, torn pieces and around a figure found in a clip they lie still. They grow over the screen and become the frame of what comes:

    transition: {preset: bands, duration: 1.8, params: {lands: on the next frame}}      # or nowhere: they run out over the border

`covered` = when the screen is full, `rounds` = how many times the colors are repeated over it, `colors` = others than those of the frame before it. The next frame may have another form and other colors, also in a slide.
Without a next frame they run out, without one before it they come from the middle.

**Gaps inside a figure**, such as between an arm and the body, are cut out too and get the same paper edge. `gaps: closed` cuts only around the figure, the
picture stays in them, as when somebody cuts roughly. A gap narrower than `least` (16 px) stays closed and one up to twice as wide opens little by little, so nothing flickers in
a clip; a gap that is there for one frame alone is passed over, unless the layer holds poses. A wide `rim` fills a narrow gap with paper.

**Frames with views** (`motion/frames.py`). A frame of the library is an edge with any number of views on one base: thinner, thicker, another color, a shadow under it, even another kind of
edge. Each view says in words what it is meant for, and `roles` is the advice which one goes with which state, so the frame works on a page as it is. The ready ones lie in
`motion/frames/*.yaml`, the user's in `<library>/Frames`; one with the same name takes the place of a ready one.

```yaml
name: Ink
about: The double ink line of a comic page. The active frame is heavier and lies on a shadow
kind: comic
params: {width: 5, style: double}
views:                                # only what differs from the base
  thin: {about: quiet, for frames that wait, params: {width: 3.5}}
  thick: {about: for the frame that matters now, params: {width: 7.5}, shadow: {rest: 0.55, distance: 2.2, softness: 2}}
roles: {inactive: thin, active: thick}     # also waiting, next, shown; rest = nobody is active; moving = on the way
```

A project names it wherever an `edge` can stand: `edge: Ink`, or with changes `edge: {extends: Ink, params: {color: "#1D3FBB"}, roles: {active: thin}}`. `view: thick` is always that view, on a
picture for example. On panels with a route `states: {active: {view: thick}}` gives the roles as well, for the page, one panel or one visit, the nearest wins; the frame goes smoothly from one view to
the next along with the change. `states: {rest: …}` and `{moving: …}` take only a `view`.

It is a reference: a change of the file is seen in every project that names it. When the old projects should stay as they are, save the better one under a new name and archive the old one,
`archived: true` in its file: it is left out of the lists and of the catalog, projects that use it do not notice. Never rename or delete one that is in use; `--check` says when a frame is missing.

**A new edge** is one file in `motion/edges/` with one function that gets the shape and returns the edge and how much of the picture is
seen over it (`motion/edges/__init__.py`). It is found by itself, the editor takes its title and settings from it, and
`tests/test_edges.py` tries it on every kind of layer. Files with the older `cutout` and `frame` are read as before and written in
this form when they are saved; a copy of the old file stays beside it.

The shadow is a setting of its own: what has an `outline`, an `edge` or `pieces` throws one unless told otherwise, a slide only when
asked. It is drawn from the piece's height (state key `h`, set by `paper_fall`, `shatter`, `put_back`): pale, soft
and far away in the air, thin on the table. Any layer can have a `ground_shadow`. `poses: 12` with `jitter: 3` makes an
image or video layer move like a cutout film shot by hand.

### Poses on the beat
`pose_beats` on a video layer holds each pose until the music asks for the next one:

      pose_beats:
        every: beat          # beat | half (two poses a beat) | two (every second beat) | bar | even (not on the music: `poses` a second)
        quiet: bar           # in quiet parts: bar = once a bar | hold = stand still | keep = go on
        hits: 0.25           # 0..1: extra poses on the strongest real hits between the beats (1 = up to 4 a bar)
        frames: [0.1, 1.25]  # the poses, moments of the clip; without them its own frame at every beat is held
      poses: 5               # the even rhythm where there is no song; 0.5 = one every two seconds

The scene keeps the rule, not the times: a layer or slide moved along the song takes the beats of its new place, the list of
poses stays. Beats are a steady grid fitted to the audio; hits and quiet parts are read from the sound itself and cached.
**Any clip as a row of stills.** `poses: 2` alone shows the clip's own frame every half second, whole clips too, and follows its speed: `speed: 0.3` with `poses: 6` makes
a second of six pictures out of 0.3 s of movement. `pose_beats: {every: even, frames: [...]}` shows chosen moments in the same even rhythm; the speed does not change those.
With chosen poses, or fewer than one a second, In and Out are smooth. `effects: [{effect: crossfade}]` melts each one into the next, `flash` with `when: pose` lights it up.
Code: `motion/poses.py`; checks: `tests/test_poses.py`.

### Poses from one picture
A still picture with the same figure in several poses side by side can dance: the poses are shown one after another on one spot.

    - type: image
      src: assets/dance.png        # transparent, or on a plain background
      width: 3200                  # of the whole picture
      figures: [[0.02, 0.03, 0.17, 0.94], [0.21, 0.03, 0.17, 0.94]]   # the poses in playing order; one may stand there twice
      poses: 5                     # so many a second, or
      pose_beats: {every: beat}    # on the beats, with the settings above
      end: loop                    # loop | bounce | hold | hide

In the editor: + Add → Poses in the Picture. The windows are placed by the middle of the body (head and feet) with the feet on
one line, so a raised knee does not push the figure aside; faint haze in the transparent background is dropped. The figures must
not touch each other. A window that cuts a tip off a transparent picture (a hand, a heel) is named by `--check`, the same for `crop`. An `edge` goes around every pose. Code: `motion/figures.py`; checks: `tests/test_figures.py`.

`pieces: {count: 26, style: torn | mosaic, rim, loose, seams, border, seed}` tears an image into pieces and every piece
follows the layer's in / out: `out: {preset: shatter, at: 1}` bursts it, `in: {preset: paper_fall, stagger: 0.09,
params: {from: around}}` lets the pieces fly together, `in: {preset: put_back, stagger: 0.4}` puts a torn photo back by hand.

## Ribbon, stripes and the colors of a project

**Colors by what they do** (`motion/palette.py`). A project can have six: `colors: {main: "#EE6B2D", bright: "#F3A92B", warm: "#E8567F", dark: "#5B2333", cool: "#2C8C8A", light: "#FFF6E2"}`.
Any color of a layer, an edge, a transition or an effect can be the name of a role instead of a hex color: `color: main`, `colors: "light bright none dark"`. A change of `colors` changes them all.
A role nobody gives is the one above, so a name works without `colors` too. A slide can have `colors` of its own, for itself and what is in it. The names are those of the lyric looks and the drawn girls;
a web page has its own choice of colors, and the words of a lyric look keep their `palette`, which takes role names: `palette: {main: main}`. A template takes no colors along, it gets those of the project it comes to, unless its slide has `colors` of its own (Scenery).

**A drawing that takes the colors.** In an SVG an element says `data-color="main"`, or a mixture, `data-color="dark 45 light"` = 45 % of `dark` in `light` (`data-stroke` for its line); `fill` beside it is only for other programs.
It gets the colors of the slide it lies in. An svg layer with `colors: {main: "#00AA88"}` has its own, in the app *+ Add → Its Own Colors*. A drawing in which nothing moves is drawn and cut out once, so a place of thirty things stays quick.

**Ribbon** (`motion/ribbon.py`), a layer of its own:

```yaml
- type: ribbon
  position: [540, 1810]          # the middle of its width; without it the middle of the frame
  ribbon: {colors: "light bright main warm dark", width: 215, swing: 0.2, below: the last color, comes: from below}
- type: ribbon
  ribbon: {line: wave, height: 34, length: 760, runs: left, beats: 2, tilt: -10, comes: from the side, goes: from the side}
- type: ribbon
  ribbon: {line: through points, points: [[-60, 1200], [300, 800], [760, 1100], [1140, 700]]}
```
From the top down, any number of colors, `none` = the ground is seen. It always reaches over both sides of the frame; only a line through `points` (px of the canvas, a `position` moves them all) ends where they end.
`below: the last color` makes a floor of it. `beats: 2`: in two beats a wave runs on by its own length, `moves: on the beat` does it in steps. `swing` 0..1 lets it jump on every beat.
`comes` and `goes`: at once, from the side, from below; with `at once` the usual `in` and `out` of a layer work. Without a song a beat is half a second.

**Stripes**, a fill for any shape: `{type: shape, shape: heart, size: [600, 600], color: main, stripes: {colors: "bright none none warm none none", width: 70, tilt: -24, runs: forward, beats: 2}}`.
All stripes are as wide as each other; the same color twice, or `none`, makes a wide one or a gap. In a `none` the `color` of the shape is seen, without a `color` what lies below. `beats`: when all colors have gone by once.

**A wheel** is no thing of its own: a filled ellipse with a wide edge of color bands (`pieces`, `stands: turning`). In the app it is a ready look of a shape.

## Roles, styles and templates

**A role** says what a layer is for in the picture: `role: figure`. There are seven, for all of WeMotion: `background`, `ornament`, `floor`, `ribbon`, `figure`, `frame`, `word`. It is only a label. They are not the
roles of colors (`main`, `dark`...) and not those of sung words. A new one is added only when none of these fits and more than one template needs it (`ROLES` in `motion/restyle.py`).

**A style** (`motion/styles/*.yaml`, own ones in `Styles/` of the library) is a plain list: how each role looks.
```yaml
name: Thin Line
about: Paper, thin dark lines and rings...
roles:
  background: {color: light}
  figure: {edge: {kind: bands, params: {colors: "light light light dark", width: "1.8%"}}}     # "1.8%" = of the size of the thing
  word: {font: Titan One, color: main, stroke: {width: "2.5%", color: dark}}
```
Changing the style (`--restyle`, `change_style` for agents, **Style** in the inspector of a slide or the project) writes these settings into every layer with a role, at any depth, and `style: Thin Line` on the slide. Nothing stays linked.
- Only the look changes. Places, times, motion and how an edge comes, stands and goes stay.
- `styled` in a layer remembers what the last style wrote. What differs from it was changed by hand and stays, unless it is asked for (`--over`). A layer without a role, or a locked one, is left alone.
- A role the style does not mention gets a simple flat look. Percent are counted once: a thing that is made larger afterwards keeps its widths until the style is given again.
- A shared slide changes in all its copies.

**A template with styles** is a scene with one slide (`motion/templates/<Name>/scene.yaml`, own ones in `Templates/` of the library, with `thumb.png` and `thumb <Style>.png`). Its layers have roles, and the key `template`, which exists only there:
- on the slide `{about, suits, beats, style}`: what happens, when it fits, how long it is without a sung line, its usual style;
- on a layer `{word: 3, beat: 2}`: it comes on the third word of the line, without words on this beat. On the text `{words: 3, upper: true}`: the sung words, about three at a time, one text layer for each group;
- `place: {name: Heroine, size: [860, 1300], fit: figure}`: the figure is found in the file and made as large as the place, standing on its lower edge. When its head is cut off by the file, the words go down over the cut.

- `fit: cover` in a place: the file fills it also when an outline cuts it out (a clip in a round window). `place: {with: Outside, size: [2240, 1260]}` is no place of its own: it gets the file that `Outside` gets,
  the same people a second time, in front of something.

A slide saved in the app has no such timing: it is put in as it was saved, with its own length, and gets a style only when one is asked for.
- on a text `{title: true}`: the title of the song (or the text that is asked for), as large as its `place`. The template `Song Title` makes one with a badge for the artist; use it at the beginning and again at the end.
  The lyrics layer shows only what is sung.
`use_template` makes an ordinary slide of it, with pins to the words (or beats), everything in it can be changed, no link stays. `Go` is made for 9:16; on another canvas it stands whole and smaller in the middle.
`Paper Landscape` (people before hills of pastel clocks) and `Paper Window` (a dial is a window into a second clip) are made for 16:9 and use the ready page `Paper World`; what the hills and the window are made of is its setting `thing`.
Code: `motion/restyle.py`, `motion/templates.py`; checks: `tests/test_templates.py`.

**Scenery** is a family of templates: places as a background, cut out of paper, `Paris`, `London`, `Beach`, with an empty place `People` for a clip that is cut out with the same scissors. A town and a landscape are the same kind of thing.
Every thing in it is an svg layer. The slide has six `colors`; `use_template` takes `colors`: a ready set (`candy`, `night`...), six of your own (from the clothes of the people), or `project`. `--use-template London --colors night` in the command line.
Keys in the `template` of the slide: `group: Scenery` puts it under this heading in the app, `drawn: Paper Cutout` names the one style its things are drawn in. They are made for 16:9. A style moves over as a rule, not as a drawing: another one needs its things drawn anew.
Each place can travel: its things know how far they are (`passes`), `travel: {speed: 0}` of the slide stands still until a speed is given, for a clip of people who walk.
The things lie once for all places in `motion/drawings/Paper Cutout/` and are copied into the project. They, the templates and their pictures are written by `motion/drawings/cut_paper.py`: change that and run it, its head says how a new place is made.

**What comes with the program** lies beside its code: templates in `motion/templates/`, drawn pages (Girls, Paper World) in `motion/pages/`, drawings that templates share in `motion/drawings/`. Where it lies is the mark, there is no second list. Nothing in the app or the tools changes, renames or removes it;
what a person opens or puts into a project is a copy, a page is brought along into `assets/`. A ready one keeps its name: one of the person's that is called the same is listed as `Go, mine`.
Whoever changes the form of a scene, a setting or a page brings all of them along **in the same change**, and runs `tests/test_ready.py` before it goes to main: it finds them by itself, puts every template into a project in each style, shows every option of
every page and fails on each word of the check. Projects of the person are not migrated, that is agreed.
A new template: a folder with `scene.yaml` (`about`, `suits`, `beats`) and `thumb.png`, nothing to register. A page that several use is named where it lies: `page: {folder: ../../pages/Paper World/paper-world}`.

## Notes inside the files
A picture or a clip can say about itself what was seen when it was made: `0-4 s: morphing, don't use. 4-8 s: good. The face is off: only small and fast`.
PinShell writes it into a video (its comment field), an agent into a PNG (the `wesang` text). `add_files` and `read_scene` of a layer show it to the
agent, `--notes clip.mp4` in the command line. WeMotion only reads it; a clip copied into a project keeps the note it had then. Code: `motion/notes.py`.
`motion/links.py` knows a PNG, MP4 or MOV by its picture and sound alone, so a renamed file is found again whatever was noted in it.

## Video layers
    - type: video
      src: /path/to/Short.mp4     # referenced, not copied; its sound: see Sounds
      width: 560
      from: 3.5                   # seconds of the clip; `to` defaults to its end
      to: 8
      speed: 1                    # one number, or a curve, see below
      end: loop                   # loop | bounce | hold | hide
      outline: {mask: auto}       # cuts the moving figure out of every frame; mask: points = a fixed torn or cut piece
      crop: [0.34, 0.05, 0.3, 0.9]   # only this part of the clip: x, y, width, height as fractions of it

**A transparent clip** (ProRes 4444, HEVC and WebM with alpha, PNG or Animation in mov) stays transparent. Its own shape is its figure: `outline: {mask: auto}` and an `edge`
follow it at once, nothing is searched for. A file that could be transparent and is not is treated like any other. Frames are kept as PNG then, larger than the usual JPEG (`tests/test_clear_clips.py`).

**A speed that changes.** `speed: {points: [[1.2, 1], [2, 3.5], [2.6, 1, 0.3]]}`: points `[second of the clip, speed, softness]`. They are tied to
pictures of the clip's file, not to the timeline, so a change stays with its movement when the piece is moved or trimmed. Before the first and after
the last point the speed stays. Softness says which part of the way from the point before the change takes: 1 (the usual) all of it, 0.3 the end of
it, 0 is a jump right at the point. Slowed down, frames are repeated. A clip whose speed changes is silent for now. `duration` is the time on the timeline,
as ever: a faster clip is over sooner, then `end` says what happens. Cutouts, edges and points on a figure follow by themselves, and nothing is
rendered ahead: a curve only says which frame is shown (`motion/pace.py`). In the app a new speed leaves `duration` as it is; `hold_length: false` lets it follow the speed, `full_length` is a note of the app.
**Backwards.** `backwards: true` runs the same part from its end to its beginning, on a clip and on a `sound`: the first picture is the one at `to` (default: the end of the file), then it goes
back as far as `from` (default 0), as long as the layer lasts. `{from: 2, to: 5, backwards: true}` begins at 5. To turn only a part around, make two layers of the clip, one after another: `from: 2` for 3 s, then `to: 5, backwards: true`
for 3 s comes back over the same movement. All else is as for any clip: speed, curves and stops belong to their pictures, `end`, edges, cutouts, effects, transitions; chosen poses (`frames`) come in the opposite order,
its sound is heard backwards.
**A freeze frame.** The fourth number of a point is how long the clip stands there: `speed: {points: [[2, 1, 1, 3]]}` runs to its second 2, stands on that picture for 3 s and goes on. For a soft stop let it get slow before
and fast again after it: `[[1.5, 1], [2, 0.1, 1, 3], [2.5, 1]]`. The stop belongs to the picture, too. The piece does not get longer by it: give `duration` 3 s more, or the end of the clip is not seen. With one speed all the way (all points
the same) the clip is heard, and silent while it stands. Only the clip stands, all else goes on; poses chosen by hand (`frames`) do not follow the speed. In a comic, where a whole panel waits for its bubbles, use a visit that stands instead (Comics).
Without `end` a clip starts again; the app writes `end: hold` when a piece becomes longer than its clip.

**A figure that comes nearer.** Every frame is cut out anew, so the rim and the snips stay as wide as they are set, however large the
figure gets. `edge: {kind: scissors, params: {rim: 12}, grow: true}` lets them grow with it, as if the camera came nearer to one
paper cutout: the settings are for the first frame shown, a figure twice as large gets a rim twice as wide. Works with every edge,
around the main figure of a clip (`outline: {mask: auto}`). In the editor: Edge → When the figure grows. The size is measured by
following points on the figure (`_growth` in `motion/video.py`), so it is also right when the frame cuts the figure off. The first time
the masks of the whole part between `from` and `to` are made at once.

**A cut that is held.** `edge: {kind: scissors, params: {rim: 40}, hold: true}`: the paper stays as it is while the figure moves inside it, and is cut anew only when the figure would leave
it, like cutout animation shot by hand. The clip is known as a whole, so every cut is made around all that the figure does while it lasts and nothing is cut off. The `rim` says how much room
there is: `rim: 8` stays close and changes often, `rim: 25` lies easy, `rim: 60` is a deliberately rough outline that does not go round the fingers, closes the gaps it fills and can stay for seconds.
White paper is seen where the figure is not. With a wide rim `smooth: 1` (scissors) gives a calm flowing line, another mood than the chopped one. However fast it dances, one cut stays 0.125 s; `hold: 0.5` = at least half a second. Goes with every edge and with `grow`; around the main figure of a clip
(`outline: {mask: auto}`). In the editor: Edge → When the figure moves. How the cuts are chosen: `motion/held.py`.

**Several figures in one clip.** `crop` puts a frame around one of them: the cutout and the search for poses look only inside,
a neighbour's hand that reaches in is left out. The frame's center stands at `position` and `width` stays the width of the whole
clip, so figures from frames of one size follow each other on the same spot at the same scale. One file, any number of places.
In the editor: Video → Part of the clip → Choose. The figures are found over the whole clip and get frames of one size with
their feet on one line (`figures` in `motion/video.py`).

Frames and masks are unpacked by ffmpeg, only where needed, into `~/Library/Caches/WeMotion` (or `$WEMOTION_CACHE`;
the oldest clips go above 8 GB). The figure finder needs macOS 14 and the Swift compiler (Xcode or its command line tools).
While the app rests the engine unpacks the clips of the rest of the project ahead (`motion/ahead.py`, up to 3 GB a run), so a jump to a new place does not wait for them. The command `ahead` of `--serve` says whether it is still at it.
What the engine found out about a slide by drawing it (`motion/keep.py`) and what ffprobe said about a clip lie there as small notes, too (`rest`, `probe`), so a long project opens
without drawing all of its slides first. A new version of the program does not use the old notes of slides; notes that nobody asked for in 60 days go.

## Web pages
What layers cannot do (liquid letters, WebGL, generated drawing) an agent can write as a small web page. On the timeline it is an ordinary transparent clip: a layer of type `video` with `page` instead of `src`.

    - {type: video, name: Honey, page: {folder: assets/honey, values: {word: JAM, thick: 0.9}}, width: 1920, start: 0, duration: 5}

Everything else is as for a clip: trimming, speed, edges, effects. The clip is made when it is needed and kept in `clips/` of the folder (all that the project shows and the last 8 others, they can be deleted); another value or a
changed file of the page makes a new one, nobody renders by hand. In the app the opened clip is the live page and its controls are in the inspector (`app/README.md`).

**The folder** holds the page and all it needs: fonts, pictures, libraries. Nothing is loaded from the internet. `asset.json` is all that WeMotion knows of it:

    {"name": "Honey", "page": "index.html", "size": [1920, 1080], "duration": 5, "transparent": true,
     "controls": [{"id": "word", "name": "Word", "kind": "text", "value": "HONEY"},
                  {"id": "color", "name": "Color", "kind": "color", "value": "#FF9A00"},
                  {"id": "thick", "name": "Thickness", "kind": "number", "value": 0.5, "min": 0, "max": 1},
                  {"id": "small", "name": "Small line", "kind": "check", "value": true},
                  {"id": "mood", "name": "Mood", "kind": "choice", "value": "calm", "options": ["calm", "wild"]}]}

`fps` can be there too, else it is that of the project. Choose the controls that this page asks for, a few that change much; every page has others.
`"when": {"mood": ["wild"]}` shows a control only while another one has that value (a list, all of the named ones must fit); what was set is kept. `"shared": true` on a choice
is for what mostly stays the same in a project, such as the style of its characters: under it the inspector lists what the other clips of this page have, and a new clip begins with that.

A value whose control is not there with the others that are set changes nothing: the check gives a note.

**Ready pages** lie in `motion/pages/<name>/`: the folder of the page, `about.md` for agents and pictures of what it can be (`guide` with the name shows all, with the settings read from `asset.json`). So far `Girls`, drawn heroines that dance;
its pictures are made by `motion/pages/Girls/sheet.py`. A project gets a copy, so a later change of the ready page does not touch it.

**A dance**: `"beats": 16` in `asset.json` says that the page lasts 16 beats and ends where it began. Such a layer can be as long as you like: it goes round without a jump, in the tempo of the song
that is heard there, a beat of the dance on every beat of the song. It begins on the beat nearest to the start of the layer. `end: hold` lets it dance once and stop. No slider for the tempo is needed;
`duration` is how long 16 beats last in the clip, `show(t)` counts its beats as `t / info.duration * 16`. Without a song it keeps this tempo.

**A page that listens**: `"song": true` in `asset.json` gives the page the words and the beats of the song that is heard around the clip (the nearest `music` above it), in `info.song` of `prepare`.
Never copy words and seconds into a page by hand. All times are seconds of the clip, so `show(t)` compares them with `t` as they are:

    {at: 28.0,                    // the second of the song with which the clip begins; `t + song.at` is the second of the song
     lines: [{id: "L6", text: "I pin my hair,", section: "Pre-Chorus", kind: "lead", start: 2.978, end: 6.172, words: [{text: "I", start: 2.978, end: 3.38}, ...]}, ...],
     sections: [{name: "Chorus", kind: "chorus", start: 8.663, end: 34.823}, ...],
     beats: [-27.58, -26.929, ...], strong: [...], period: 0.65131}

It is the whole song: what is before the clip has times less than 0, what is after it later ones than its `duration`. `info.song` is `null` where no song is heard, the page should show something then too.
The clip is made anew when the layer moves along the song or the words get other times; trimming and cutting it does not. `duration` has to be as long as the longest layer that shows the page.
`speed` should be one number, the words go along with it. It does not go together with `beats`.
Begin the pictures of such a scene with lines of the song, not with seconds written into it, share the words of a line among rows by their number and make the letters smaller when a line is long: then it works with another song too.

**The page** is free inside. The time is not: WeMotion says which second is shown, forward, back or with a jump.
- CSS and SVG animations need no script. Every control is a CSS variable (`var(--thick)`, `var(--color)`; a check is 0 or 1), and an element with `data-control="word"` gets the text.
- A page that draws itself gives `window.clip = {prepare(values, info), show(t)}`, both may be async. `prepare` comes at the beginning and with new values (`info`: size, duration, fps, song),
  `show` draws second `t`. Compute the picture from `t` alone, do not add up steps: then it can jump, and moving in the live page is quick.
- A script that lives by `requestAnimationFrame` or timers works too, on a clock of ours; to go back it has to begin again. `Math.random` gives the same numbers every time.
- 3D is made with WebGL: 3D transforms of CSS come out flat and `backdrop-filter` is missing in the clip. It says so when a page has them. No GSAP, its license does not fit.
- For transparency leave the background of the page empty and set `transparent`.

Errors in the page come as warnings, `--check` checks `asset.json` and the values, `--still` shows the page in the scene. `motion/page.py`, `motion/web/`, `tests/test_page.py`; how it was found out: `trials/webclip/README.md`.

## SVG layers
The animation lives in the scene, not in the SVG. The layer's own in / out move the whole drawing. What moves in its place is an
effect, and with a `part` it moves only that part: an element by `#id`, `.class` or tag, or a part of a figure by its name (`hand-left`,
it turns in its joint). Same effects, same settings and moments as for a whole layer, so a wheel can turn on every bar; pixels are those of the
canvas. What goes over the edge of the drawing is cut off. Values that change by keys are tracks in `animate`. See `motion/svg.py`; try `scenes/svg.yaml`.

    - type: svg
      src: assets/shapes.svg
      width: 1200
      effects:
        - {effect: bounce, part: '#ball', height: 220, squash: 0.18}      # on the beat
        - {effect: spin, part: '#tri', time: 3}
        - {effect: sway, part: .dot, up: 0, grow: 0.25, later: 0.17}     # one after another
      animate:
        - {target: '#label', prop: fill, keys: [[0, '#FFFFFF'], [1, '#FFD23F']], loop: 1, yoyo: true}

A new preset is a decorated function in `motion/presets.py`. `params` declares its schema (range, unit, a short doc)
for the inspector and for agents; `ctx` tells it the scene time, the unit (`ctx.uid`, `ctx.cues`) and, later, the music clock.

    @enter("zoom_out", easing="outExpo", params={"from_scale": P(3.0, 1.0, 10.0, "starting size")})
    def zoom_out(p, k, ctx=None):
        s = 1 + (k.get("from_scale", 3.0) - 1) * (1 - p)
        return {"sx": s, "sy": s, "opacity": p}

`@react("name")` adds a reaction: a short impulse `(dt, params, ctx)` that starts at an event, e.g. `shake` when a
neighbour lands. Layers that generate their units (the coming `lyrics` layer) give each unit its own times
(`cues: {in, out}`), reactions, a stable `uid` and a parent `Group` (a tilted line that moves as one).
Randomness should come from `motion.rand.rng(seed, uid, purpose)`, so one edit never reshuffles everything.

Tests: `.venv/bin/python tests/test_foundation.py`, and the same for the other files in `tests/`.

Relative image paths are looked up next to the scene file first (`--base` overrides that folder), then in the working directory.
A missing image renders as a red placeholder with a warning instead of failing the render.

A font is given by its file name without extension (searched in ./fonts, ~/Library/Fonts, /Library/Fonts,
/System/Library/Fonts) or by a path to a .ttf/.otf.
Friendly names work too: `Bowlby One` finds `BowlbyOne-Regular.ttf`. Variable fonts (`Montserrat[wght].ttf`) are used by
style: `Montserrat-Black`, `Montserrat Black`, `Montserrat-BoldItalic`.

## Effects

A slide, a behaviour, a way in or out and the song make **moments**. An effect answers to a moment and knows nothing about what it lies
on but its outline. By default a layer has none. Any layer, a slide too, can have a stack of them; they add up, top to bottom, and each
entry is one block with all its own settings:

```yaml
effects:
  - {effect: flash, when: change, width: 90}              # whenever it comes, goes or changes its pose
  - {effect: sparks, when: in, from: 1}                   # where it lands, from under its feet
  - {effect: grain, amount: 0.5}                          # always
  - {effect: wave, when: beat, every: 16, duration: 1.6}  # on every 16th beat
  - {effect: glitch, when: beat, every: 2, strong: true, sections: [chorus]}  # every 2nd bar
  - {effect: punch, when: at, at: [62.1, 95.4]}           # at these times, counted from its start
```

`when`: always, beat, at, or a moment of the layer: `in` (it is there: a drop has landed, a collage put it down, a relay or a carousel has
its turn), `out`, `pose`, `change` (all three), `land` (it is on the ground again after a jump of a `bounce` that lies on it, too). Without a way in, an effect on `in` or `change` lets the layer appear at its start.
`active`: a panel or an inset of a page with a route becomes active, at the beginning of its visit. The effect lies on the panel, or in `inside_effects` of the page or of the row.
Some things last, and an effect can go on just as long: `moves`, `grows`, `shrinks` (as strong as it goes on: the speed of a move). Where they
begin and end there are moments, too: `starts`, `stops`, `grown`. A carousel, a collage and the ways in and out say these.
`roles: [side]` keeps an effect to what the layer is at the time in its behaviour: in a carousel `front` (the center) or `side` (a neighbor).
An effect whose moment does not exist on its layer draws nothing; `Scene.layout()` tells which moments a layer has (`moments`, `inside_moments`).

`inside_effects:` of a slide or of the project has the same form and goes to every layer inside but the base and lyrics (in a relay:
to all that take part). An own effect of the same name wins; `{effect: flash, off: true}` on a layer switches it off there.

**Animations and effects meet in names only.** `motion/events.py` holds the common names of what can happen (`moment`, `lasting`, `role`), and
each behaviour declares there what it says (`behaviour`). An effect knows no behaviour and a behaviour no effect, so a new one of either kind
works with all the others, and the app takes its lists from the engine. A behaviour declares a name of its own, in its own module, only
when no common one fits ("it stops", not "the carousel has arrived"). An effect's file may say `fits: [moves, always]`, the moments it is best
for: the app puts effects that fit a layer first and the others below them. `tests/test_together.py` tries every effect on every behaviour and
way in at every moment there is; it takes them from the engine's lists, so a new one is tried by itself.

The editor's preview (`{"cmd": "still", "preview": 0.5}`) is one number, the part of the size to draw at. It reaches everything inside
(`graphics.quick`, `graphics.detail`): slides and clips at any depth are drawn at that size at once, only cut-out clips stay at full size. The
frame is handed over as plain RGBA bytes. A finished video never takes this way. While nothing moves the editor asks for the full frame with
`"gives_way": true`: a line that comes in meanwhile (`{"cmd": "hurry"}`, no answer) ends it, the answer is `"gave_way": true` and no picture. Large drawings that were ready stay ready, so the next try goes on from there
(`graphics.give_way` stands before each of them). What can take effects is found once for a built scene.
After an edit the editor builds only the slide that was changed; the others stay ready with their pictures (`motion/keep.py`). A slide is built anew when its layers, its settings, the song at its place, a file in it or a library has changed;
slides that a page, a carousel, a collage motion or a score moves about from outside are built each time. A render builds everything once and does not use this. `tests/test_keep.py` makes random edits and compares with a project opened anew.
`tests/test_quick.py` holds the preview against the finished frame at every size, and the answers after every edit against a project opened anew.

Three kinds, in one library:
- **around the figure**, drawn from its outline: `flash` (the outline lights up 0.19 s before, the figure comes in over-bright and cools down
  to exactly the picture, melts when it goes, the halo dies after it) and `sparks`. `color` may be a list. On a light ground light works as
  paint, darker colors are seen better there. Code: `motion/lights.py` (moments), `motion/flash.py`, `motion/sparks.py`; checks:
  `tests/test_flash.py`.
- **melts what was there into what comes**: `crossfade` (`time`, its length). On `pose` the old pose stays under the new one until that is all there, so
  nothing shines through; a figure comes and goes by fading; on `active` a frame melts from what it showed before the visit into what it shows now, seen only
  where the picture jumps (a visit with `begin`). Where nothing becomes something else, on a beat, it does nothing: `answers` in its file lists its moments.
  Code: `motion/crossfade.py`; checks: `tests/test_crossfade.py`.
- **moves the figure in its place**: `bounce` (jumps, squashes, grows, rocks, shakes; ready kinds Hop, Big Jump, Bob, Squash, Sway,
  Shake). `in` and `out` change whether the figure is there, an effect only pushes it for a moment. On the beat by default, weaker on weak
  beats (`weak`); its halo and shadow go along, sparks that flew off do not. Code: `motion/bounce.py`.
  `sway` lasts: up and down, to the sides, rocking, growing, stretching, evenly, like a heart or trembling; `later` lets letters follow each other
  (kinds Wave, Float, Breathe, Pulse, Heartbeat, Rock, Pendulum, Jelly, Tremble). It begins at rest and dies away where a section, `start` or `end`
  cuts it. `spin` turns on and on, or makes whole turns at a moment. `flicker` fades and comes back, like neon or evenly. All four take
  a `part` of a drawing ("SVG layers"). Checks: `tests/test_in_place.py`.
- **over the whole layer**, GPU shader passes (ModernGL): `grain`, `vignette_leak`, `wave`, `glitch`, `punch`, `blur` (out of focus, or smeared along a line or towards the middle), `depth` (2.5D parallax),
  `color`.
- **`color`**: `saturation` (0 = grey), `brightness`, `contrast`, `tint` with `tint_color` (everything in one tone); kinds Grey, Faded, Brighter, Vivid, Old Photo,
  Night. It colors the picture, not the paper or the line around it (`on_edge: 1`: that, too), nor its shadow. On a slide it takes the slide as one picture, with all
  edges inside; in `inside_effects` every layer keeps its own. Grey that gets its colors back: `{effect: color, when: in, duration: 0.9}` as the layer
  comes, or `{effect: color, end: 1.9, fade_out: 0.5}` at a time. It is seen at rest in the editor, too. Checks: `tests/test_color.py`.

**Points.** A layer of type image, video or svg can have named places on its figure: `points: {mouth: [0.42, 0.31]}`, or one for every pose,
`hand: [{pose: 1.26, at: [0.52, 0.20]}, ...]` (`pose`: the moment in the clip or the window from `figures`; places are fractions of the whole
file). `left`, `right`, `top`, `bottom`, `middle` are there by themselves on every figure and word. A setting with `points: true` in the
effect's file takes a name in place of its number: `{effect: sparks, when: pose, from: hand}`, `{effect: bounce, tilt: 9, anchor: heel}`; a
figure without that point gets the usual start. An effect's module finds the place with `look.spot(name)` and `look.placed(time)`. See
`motion/points.py`; checks: `tests/test_points.py`.

Timing keys: `when`, `every` (N-th beat, or N-th bar with `strong: true`), `strong`, `offset`, `at`, `duration`, `attack`, `sections`
(kinds or names), `start`/`end` (seconds of the layer), `fade_in`/`fade_out` (it comes and goes softly over so many seconds; without `start` and `end`, with its layer), `amount`, `off`. Each effect is one YAML file (`motion/effects/`, or the user's
`<library>/Effects`): `description`, `params` {name: {default, min, max, help, label}}, default timing, `looks` (ready
kinds: {name: values}), and either `draw: flash | sparks` | bounce` (your own variant of it; `moves: true` for bounce) or `shader:`
GLSL defining `vec4 fx(vec2 uv)` with `src(uv)`, `pic(uv)` (with `spares_edge: true`: 1 = the picture itself, 0 = its edge), `amount`, `progress`, `time`, `res`, `px`, `scale`, `seed`,
the params as uniforms (numbers → float, "#RRGGBB" → vec3) and `hash12`/`hash13`/`vnoise`. See `motion/effects.py`.

**On lyrics** every word is a figure of its own: `in` is the word that is sung, `out` the word that goes, `line` the first word of a line,
`line_out` all words of a line that goes. `roles: [hero, winged]` keeps a drawn or moving effect to words of these roles, `sections` asks for the
section of the word's line. Words bob on the beat by themselves: this is a `bounce` (`BOB` in `motion/lyrics.py`) that is there until the
layer has one of its own; `beat: false` in a section leaves it out there. Checks: `tests/test_words.py`.

**Presets** are sets of effects with their settings under a name: `motion/effects/presets/*.yaml` and the user's `<library>/Effects/Presets`,
each `{effects: [...], relay: {...}}`. A project gets a copy, so a finished project does not change when a preset does.

**Linked sets**, inside one project: the set is written once, any list of effects names it, a change is seen in all its places.

```yaml
effect_sets:                                  # of the project
  Dancers: {effects: [{effect: bounce, height: 60}, {effect: sparks, when: beat}]}
  Relay in Light: {effects: [{effect: flash}], relay: {stay: 1.6}}
layers:
- {type: image, effects: [{set: Dancers}]}
- {type: image, effects: [{set: Dancers, own: {bounce: {height: 230}}}]}     # different here; null: as if the set did not say it
- {type: slide, relay: {}, inside_effects: [{set: Relay in Light, own: {relay: {direction: left}}}]}
```

A set may hold the settings of a relay or a carousel, for slides that have this behavior. Panels and Collage are not in sets: their settings
belong to the slides they were made for. A slide saved as a template takes plain effects along. Code: `unfold` in `motion/effects.py`.

Effects that bend the picture look past the frame edge. `reach: {x: ..., y: ...}` in the effect file says how far, in
scene pixels, as a formula over its params, `amount`, `w` and `h`; the layer is drawn that much larger, then cropped, so
the margin grows with the settings. An effect without `reach` stretches the last pixels of the frame. Where the picture
itself ends inside the margin, `fill: true` (used by `depth`) enlarges it just enough. To keep your exact framing,
leave some picture outside the frame.

`depth` (and any effect with `needs: depth`) uses a depth map of the image layer's picture, made once by
Depth Anything V2 Small (Apache-2.0, via torch + transformers, model in the Hugging Face cache) and cached in
`<project>/depth/`. The map is drawn with the layer's own move, so the parallax follows the camera.
