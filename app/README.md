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
      links.json    what each file is, to find it again after a rename or a move
      review.json   stars and notes, when there are any

**Renamed or moved files** are found again when the project opens, by their Google Drive ID or their content, and the new path is saved; the line beside the
Render button says which. Code: `motion/links.py`.

Projects save automatically a moment after each change. An image that is missing renders as a red placeholder
and the preview shows a warning. Loose scene files still open (⌘O); More → Import Scene File… turns one into a project.
On first launch the demo scenes from `scenes/` are imported as sample projects.

**Workspaces** are folders of the list: click one to open it, drag a project onto it, or right-click a project → Move to Workspace. A project is in one or
in none; a new one goes where you are. New Workspace… is in the More menu, Rename and Delete behind the three dots (the projects stay).
The folder button in the toolbar switches them off: one list of everything. Search looks everywhere. They are names in `workspaces.json` of the library,
the project folders do not move. **Tests** is for experiments and work on the program. Code: `Workspaces.swift`.

**Stars and Notes** (the star in the toolbar, or a right click on a project): 0 to 5 stars, a line on what is special, and notes: worked well,
done for the first time, did not work. A note is about the project, a slide, or a moment or range of it; a click on its place goes there. They lie in
`review.json`, not in the scene, so undo and renders do not know of them; a duplicate begins without. Code: `Review.swift`.

## The timeline
Everything is a piece on a track, a picture, a clip, words, a shape, a slide, and any kinds can lie on one track one after another (`Pieces.swift`, `Rows.swift`).
- **Drag** a piece to move it, also up or down to another track; a higher track is in front of a lower one. Dropped on a track that is taken at that time, it gets a new one beside it.
  **Drag an edge** to trim. The left edge of a clip cuts off its beginning, the rest stays at its moment. Edges stick to the playhead, markers, sections and other pieces.
- **The active zone** is what can get into the video. The green flag in the Marks lane is its end, with a line down the timeline; it cannot be removed. Only you move it: drag it, type it (*Active zone* in the inspector),
  or double-click it to put it at the end of the last piece. In a new project the first things you put in, or its song, set it once. What lies after it is hatched: kept aside, to be looked at and moved, but never in the video.
  The timeline is always a bit longer than the last thing on it (15 %, at least 2 s), so there is room to put something on a track that is full. With the mark lanes closed the end is a green triangle on the ruler.
  **In a slide** three things can be told apart: bright is seen outside, dark is trimmed off in this place and can be pulled out again, hatched lies after the zone and never gets out. Outside, the edge of a slide stops at the end of its zone;
  a wider zone does not make it longer, only lets it be pulled further, a narrower one makes it shorter. Linked copies share the zone (`Whole.swift`, `active_until` in the file).
- Nothing else moves: a gap stays a gap. A piece that runs into another one steps to a free track. Tracks are remembered as `track` in the file, which the engine does not read.
- **Split** (⌘B, the scissors beside Time, or right-click) cuts the selected pieces at the playhead. The picture stays as it was: the first part keeps the way in, the second the way out (`Cuts.swift`).
  Not for clips with poses, or panels and screens of a behavior.
- **⌥-drag** a clip or a slide pulls what is in it, the piece stays where it is: another part of the clip is seen. It stops at the ends of the clip.
- **Speed** of a clip: a number in the inspector, or *Speed Curve…* there or with a right click, large under the timeline. Across are the seconds of the clip's file, so a point stays on its picture when the
  piece is moved, trimmed, split or slipped. *+ Point* adds one at the playhead, a double click where you click; drag it, or type its moment and speed exactly. Nothing sticks: ⇧ drags slowly, ⌘ sticks to the lines and to
  tenths of a second. *Softness*: how the speed comes to a point, from a jump (0) to all the way from the point before (100). *Curves* has ready ones, your own (`speed_curves.json` of the library), copy and paste, also onto several
  clips at once. The piece stays as long as it is, whatever the speed, and begins on the same picture: more or less of the clip is seen in it, only its edges make it longer or shorter. *Length Follows the Speed* turns that round for a piece: a faster one becomes shorter, a slower one longer, it ends where the next one begins and is whole again when there is room. Nothing is rendered ahead; slowed down, frames
  are repeated; a clip whose speed changes is silent. *Stands*: the clip stops on the picture of the point for so many seconds and goes on, an orange line shows where; the piece does not get longer by it, unless its length follows the speed.
  A cut in the middle of a stop leaves the rest of it to the second part (`Speed.swift`, `SpeedCurve.swift`, `motion/pace.py`).
- **Play Backwards**, for a clip or a sound, in the inspector or with a right click: the piece stays where it is and as long as it is, the same part runs from its end to its beginning, with its sound. ◀◀ on the piece says so. Pulled longer it
  shows what comes next in its own direction. To turn only a part around, split it first (⌘B). The speed curve and the inside of the clip are drawn turned around then, so time always goes to the right
  (`backwards`, `Speed.swift`, `Pieces.swift`, `Cuts.swift`).
- **Inside a clip**: a double click on a clip (or ⌘↩, *Open the Whole Clip*) shows its whole file in its own seconds, as a slide is opened. What the piece shows is bright, the rest is dark, and the speed curve lies over
  all of it, also over what is trimmed off, so an edge that is pulled out later has its speed already. *Curves* are laid over the whole file there. ⌘P plays it with its speed. Out again: *Done*, ⌘↑ or the path. In the project the clip stays
  one layer; after a split each part has a curve of its own (`Clip.swift`).
- **A web page** (*Add Web Page…*, or drop its folder; `README.md`, "Web pages") is a clip that an agent has written. Opened it is the page itself, alive, with its own sliders in the inspector: a change is seen at once. Some hear the song around them: moved along the song or with other words, such a clip is made anew by itself. Some show only what fits the choice above them (its style), and under a style it says which one the others in the project have.
  *Done*, and the clip is made anew by itself; until it is there the one most like it is shown, with “Making …” over the picture. A file of the page that is changed outside is noticed too. The project keeps only the folder
  and the values, so undo needs no rendering. `Page.swift`: `PageClips` looks twice a second for clips that are missing, `LivePage` is the page in the window.
  Clips of one page are a family. The **pipette** beside a control shows the others that have it too, with portraits, slides and values: *Take* copies the value from one, *Give* gives it this one's, *Give to All* does it for
  everybody, in slides that are not open too. It is one step of undo and nothing stays linked. Locked ones can only be taken from; those of another style do not have the control and are not in its list. One name with two looks is
  two members (`Family.swift`).
- **A piece longer than its clip** keeps the last picture, that part is hatched. *At the end* in the inspector can let it start again, play back and forth or disappear. A page that is a dance (`beats`, `README.md`, "Web pages") goes round by itself in the tempo of the song and stops after once only when *hold the last frame* is chosen (`Dance.swift`). A clip that began again before goes on doing so.
- **Close a gap**: right-click the empty place on a track → *Close This Gap*, or a piece → *Close the Gap Before It* (⌥⌘B). What comes after it on this track moves up, as far as the first locked or pinned piece; the other tracks stay.
- **Transition from the One Before**: right-click a piece that begins where another one on its track ends. It replaces the way in of the one and the way out of the other.
  *Hold the last frame of the one before* in the inspector: it stands still at the cut, nothing of what is trimmed off is seen or heard. Off, it plays on.
- **New things** stand at the playhead: a clip as long as it is, anything else 5 s, or to the end when less is left. A project without a song becomes longer when something is put past its end.
- **Sounds** lie on green tracks under the pictures. Drop a sound file like anything else, or *+ → Sound…*. They cover nothing, so they are added up. Trim, split and ⌥-drag work as for a clip; the
  inspector has the volume, the fades and the speed. The dark corners of a piece are its fades. A **clip** keeps its own sound: the speaker beside its name in the list lets it be heard or not, *Detach Sound*
  (right-click) makes it a piece of its own. The speaker of a track is for all pieces on it, *Clips* beside the timeline for all clips at once. New videos come without sound; Settings (⌘,) changes that. *Correct late sound* there plays what you hear in the app some milliseconds earlier, for Bluetooth headphones, with a number for each output (`SoundShift.swift`); renders stay as they are. In Video mode a change
  of the sound alone is there in a second, without a new picture (`Sounds.swift`).
- **Animate has sound**: Play is heard from the playhead on, all that the finished video has. The sound leads, a picture that is slow to draw leaves frames out. It is mixed after each edit, and what plays takes the new one over (`LiveSound.swift`).
  The speaker beside the zoom of the timeline silences all that plays in the app, in every mode, and is remembered. It changes nothing in the project or its videos.
- **A song** is attached, not always there: right-click a sound → *Make It the Song*, or *Attach a Song…*. Only then are there the lanes of the song, its beats, sections, words and zones. *Make It a Plain Sound* in its settings turns it back.
  Its settings have *Fade in* and *Fade out*, too, seconds: it gets silent up to the end of the active zone, or of its slide, and the dark corners in the lane *Song* show it.
- **An empty track**: the + beside Time, for pictures and clips or for sounds. It comes over the selected one, with nothing selected under the titles, and stays until you remove it (the cross on it);
  a track that came by itself goes with its last piece. Right-click the name of a track → *Add Track Above*.
- **A track remembers** that it is muted or locked, also for what comes on it later; nothing comes on a locked one (`tracks` in the file, `Tracks.swift`).
- **Files dropped on the timeline** land exactly where you let go, several in a row. When the whole row does not fit in there, it gets a new track right over that one, at the same moment. Nothing that is there moves. An outline shows
  it while you drag. Pictures and clips go on the track under the pointer, sounds that come with them on the first sound track. Over the highest and under the lowest track: a new one. On the canvas: at the playhead, in Edit one on top of the other, in Animate in a row.
- The inspector has the same as numbers (Time): starts at, ends after its duration, on a mark, or with the active zone.
- Lyrics can only be trimmed, the song says when words come. Panels and screens of a behavior move in time, their order stays. Zones have a lane of their own.
- The thin line at the bottom of a piece shows how it comes (blue) and goes (orange).

## Slides
A project is a slide, and a slide can hold other slides, like compound clips in a video editor. The window is the same at
every level: layers, timeline, inspector.
- **Open** a slide with a double-click or ⌘↩. The path at the top shows where you are; click a name in it to go back,
  or use ⌘↑ (one level) and ⌘0 (the project). The four squares, **All Projects** (⇧⌘L), close the project.
- **Turn into a Slide** (⌘G) puts the selected layers into a new slide where they were; **Take Apart** (⇧⌘G) undoes it. It is
  off for a slide that lacks its first seconds or has its own animation or effects, because taking it apart would change the picture.
- **New Blank Slide** (⇧⌘N) appears at the playhead, under the lyrics; with a song it lasts to the end of the section.
  Several images can become one slide each (Slides menu).
- **On a mark:** an edge let go on a section of the song or on a marker is pinned to it (a small pin on the block) and moves
  with it; pull the edge away to free it. It works for every piece. In the inspector: Begins / Ends → *on a mark*, with an offset in seconds.
- **On a word or a beat:** *+ Add → On a Word or a Beat* on any layer. Choose the word in the lyrics; the layer comes on it, moves with the song, and leaves at the end of
  the word, of the line, or after a set time. Such a piece has a note on the timeline. Dragged, it hops from word to word (beat to beat); pulled away from them
  it is free, and a line says so. When the word is gone from the lyrics the piece stays where it was, with a red sign. Deleting the section keeps the time.
- **Transition from the one before** in the inspector, for slides and any other piece: fade, push, cover, zoom, flash, iris, wipe, tear, shapes. It starts at the
  start of the piece, and the one before plays on underneath. The orange corner of a block shows how long it takes.
- **Shapes**, a preset of In, Out and Transition: the picture comes or goes through growing figures. Click the figures in the grid (several
  at once), set how many; *Shuffle* arranges them anew. *Add…* takes your own SVG or PNG into the library (`Shapes/`); a right click on
  your own figure shows it in the Finder or moves it to the Trash.
- **Collage**, one of the behaviors of a slide: how all its layers come together, burst and leave: *Comes in* (one by one; jump, then fill; fly
  together), *In the middle* (burst and back), *Leaves* (burst). It works on any design. Inside such a slide a layer has a *Role in the Collage*:
  in the collage (also *Comes last*), or just there. The same setting, *This is*, stands in the roles of panels, carousel, relay and travel.
- **Behavior** in the inspector of a slide, of the open slide and of the project, one at a time: *no behavior* (everything lies as you put it), a **Collage** (slides only, see below), **Panels** (side by
  side, all at once, with *Add Panel*, room between them and one frame for all), a **Carousel** (whole screens in a row that scrolls
  to the next one) a **Relay** (one after another appears in its place and goes again; poses of a picture spread by themselves) or a **Travel** (the world passes by people who walk in place: speed, where they go, *Liveliness*,
  *They Stop at the Playhead*; a layer says in its *Role in the Travel* how far it is and how it comes again. Switched on for the first time it guesses the distances by the order of the layers). Turning it on gives the slides times that fit. The project is a slide too, only without a place, a role and an in and out of its own, so it can have a behavior like any slide. A behavior is set
  once, on what holds the slides (the top line of the layer list, with nothing selected). A slide in it shows only its *Role*,
  with a button to those settings: for panels its share of the
  room, which part is seen, or *over the panels* / *behind the frames* for a figure that walks from one into the next.
- **Templates**: a saved slide with empty places. The button **Templates** on the main screen has all of them: a click opens one like a project (`TemplatesPlace.swift`), of a ready one your own copy is made, it cannot be renamed or thrown away. Slides made from it before stay as they are. A single layer can be saved, too.
  **Scenery** is a heading of its own among them: places made of paper things. Under the cards one chooses the colors, the card shows them; later they are *Colors* of the slide, and one thing can have *Its Own Colors*.
  Mark the layers to replace with *Template → A place to fill* (a picture, a video, a text
  or a whole slide, at any depth), then *Save as Template…* on the slide. *+ → Slide from a Template…* puts a new slide in; its inspector
  lists the **Places**: choose or drop a file for each, or fill the empty ones at once. A picture fills its place and is cropped, a
  cutout figure fits inside. The new slide has no link back to the template. Templates are folders in `Templates/` of the library.
  Ready ones come with the program (`Go`). They also ask for a **style** and for the line of the song they are **made for**: things come on its words and stay tied to them; or by beats, from the playhead.
- **Style** of a slide, of the open slide and of the project: *Prepare for Another Style…* lists what is in it with a guessed role for each thing, you correct the list (*Roles…* later, *Role in a Style* on one layer). A style then changes colors, edges, stripes and fonts of all of them in one step of undo. What you changed
  by hand stays, the inspector names it, and *Change These Too* takes it along. Code: `Styles.swift`, the work is done by the engine (README.md, "Roles, styles and templates").
- **Song** in the inspector of a slide, of the open slide and of the project: which song is heard there and whose it is. A slide can get *a
  song of its own*, from another project of the library (with words, sections and beats) or any sound file (beats only), and
  begin at any second or section of it. Everything inside follows that song. Such a slide has a note sign on the timeline.
- **Edge** in the inspector of any layer but text: one list for pictures, clips, slides, all panels and the pieces of a torn picture. **Shadow** is apart from it.
  *Color bands* draw themselves, turn and fly apart; a click on a color changes it, its menu makes a band empty or moves it. A shape with *Fill → empty* and this edge is a frame with nothing in it, the transition *bands* takes it over into the next slide.
- **What a ready look sets.** A preset, kind or ready look sets what stands below it, down to the next title (`PartTitle`). What it does not set stands above it or under a title of its own, such as *When* of an animation.
  A menu that reaches into other sections is called *Make It…* and says in its help what it sets (Shape, Pieces). Keep this rule for every new one.
- **Ribbon** (`Ribbon.swift`): bands of color across the frame. *Ready Looks*: a wave, straight, a floor; its colors and width stay, they stand above it. *Through points* gives points to drag on the canvas in Edit mode; one that lies outside of the frame waits at its border.
  *Make It…* of a **Shape**: *Wheel* (a filled circle with a wide edge of bands) and *Stripes over the Screen* (a rectangle filled with stripes), *Figures along an Empty Frame*, *Figures over the Screen* and *Place to Keep Clear of Figures* (scattered figures). The rule of the + menu: only what cannot be made from something else in it; the kinds of one thing are inside it, everything put together or set to a taste is a template. *Stripes* is a fill of any shape, beside color and gradient.
- **Colors** (+ Add, on the project or a slide): six colors by what they do, and ready sets. The palette button beside a color, or the menu of a band, takes one by its name; then it changes with the project.
- **Make Linked Copy** (right-click a slide): the same slide in one more place. Open any of them, and a change inside is seen in
  all; time, length, place, size and transition stay separate. Linked slides have a chain sign. *+ → Linked Slide* puts one at
  the playhead, on any level; *Detach from the Others* makes it an ordinary slide again. Plain *Duplicate* is always independent.
- **Fit to the Figure** cuts a slide's canvas down to what is drawn in it, so it becomes a small transparent figure to put anywhere.
  Do it before making linked copies.
- **Running Strip** in the inspector of a slide: the figure repeated in an endless row, with speed, direction, gap, rows and a head
  start for each figure so that they do not dance as one. Belongs to the place, so another linked copy can stand still.
- **Zoom** the timeline with a pinch or ⌘-scroll, move along it with a two-finger scroll.
- **A trimmed slide is whole inside**: the timeline goes on to the end of the last piece in it, and what is trimmed off outside, before and after, lies in the dark. It can be looked at, played
  and changed like the rest. The slide stays as long as it is outside; a linked copy shows its own trim (`Whole.swift`). In a slide with a behavior Video mode ends where the slide ends.
- Inside a slide the ruler shows its own time and where its zero stands in the project. The song around it is heard at the real place, a song of its own on the slide's time.
- Lyrics that should run over the whole clip are a layer of the project above the slides.
- **Lines around a figure**: Lyrics inspector → How lines are shown → around a figure, and the figure in the middle (a layer of the slide). In Words &
  Roles a line of its own can be set, and a click between two words moves the place where the figure divides it.
- **Zones** say where lyric lines stand. + → Zone for Lyrics puts one from the playhead to the end (or to the next zone) of what is open, its place is chosen in its settings (*Put It*: left half, right half, titles at the bottom, or by hand): in a slide it belongs to
  the slide, in the project it can lie above several slides. A zone is a layer that is not drawn: undo, Delete, ⌘D work as for all layers.
  - Zones have a lane of their own under the marks: drag to move, an edge to trim, right-click → Split at Playhead. Zones that are on at the same time stand one
    under the other, the highest takes the lines. The eye shows or hides their frames on the canvas; lines go to them either way.
  - Inside a slide thin strips over its zones are the zones of the slides around it, in the time of this slide: the project at the top, the nearest slide
    at the bottom. A zone or a strip is pale where the lines sung at that
    time go somewhere else: to a higher zone, or to the zone their section is sent to by name; pointing at it says where. They are only to look at: pointing at one
    shows whose it is, a double-click goes there and selects it. Levels without zones take no room. Not shown: zones that wait
    for lines sent to them and get no section here, and zones above the nearest Lyrics layer (a slide with Lyrics of its own is not touched by the zones around it).
  - On the canvas drag the frame to move it, the corner to resize it; one more click on a selected zone goes to what lies under it.
  - Inspector: name, text size, time, place, and whether the zone takes all lines while it is on or only those sent to it. Panels are zones for sent lines; *free panel* is the one a figure walking over the panels has left last, so lines take turns with it.
  - Lyrics inspector → **Where lines stand** sends all lines, all verses or only Verse 1 to a zone and gives them a size; the small rectangle before a line in Words & Roles does it for that line.
- **Video and timeline stay in sync**: in Video mode the red playhead follows the playing video, and clicking or
  dragging on a timeline seeks the video. A click there redraws only the playhead (`Playhead`, `Timed` in `Watch.swift`); the rest of the window follows when it rests. Animate does the same.
  Render in an open slide's window still exports the whole project.
  The pointer over the time bar shows the frame a click would go to (`Peek.swift`). It comes out of a tiny second video, `<name>.small.mp4` beside the preview: 8 pictures a second, all key frames, made by itself once.
- **The bar under the picture** is as long as the video, in every mode (`barSpan` in `Watch.swift`). The timeline is longer: with the playhead in what is kept aside after the active zone the bar stands at its end.
- **Something goes on inside**: a small wheel beside the time, whatever is being worked on: the picture, the clips ahead of the playhead, sound, web pages, small pictures, a preview or a render. The pointer on it says what. You can go on meanwhile. The picture at full size, drawn while nothing moves, is left as soon as the playhead moves, and goes on from there at the next rest.
  *Drawing…* over the picture means that what you see is not yet the moment of the playhead. All calls of an engine count by themselves (`Work.swift`).
- **Quick marks**: the key M while it plays (the song goes on), or a double click on an empty place of the Marks lane. A blue flag with a number, to talk about that moment: an agent asks for it by its number. What you see at that moment is kept as a small picture in the folder `marks` of the project, for an agent to show in the chat; it goes with the mark.
  An orange one was set by an agent that is not sure and says why. The pointer on a flag (or on its triangle on the ruler) opens a small window with the comment: write or change it there, or take the mark away with **Checked**.
  Numbers go through the whole project, when 2 is deleted 3 stays 3. Drag to move, right click to delete one or all (then it begins with 1 again).
- **A frame that cannot be drawn** stops Play there. The red strip stays, with the second (click: go there), the place and what is wrong, until it is closed, played on or repaired. Play goes on past the same error, a new one
  stops again; after a change each counts anew. Red marks on the ruler lead back to them and are gone once the frame can be drawn. Agents read all of it with the tool `errors`.
- **Markers** (⇧⌘M) belong to the slide that is open and keep their time inside it. They don't affect renders.
- Projects made before nested slides (a list `slides:` in the file) do not open any more, the app says so and leaves the file alone.

Tests: `swift test` in `app/`, they make no sound (`Speakers` in `LiveSound.swift`; whatever plays something goes through it). `WindowTests` draw the real window off screen on a copy of a library (see the file).

## Comics
- **Script** (⇧⌘K, or the button in the toolbar) is a window of its own: characters, scenes, what happens and who says what, to read and to edit like a book.
  A line on the picture shows its time and slide, a click goes there; a line that is not there yet has **Add Bubble**.
- **Speech Bubble** (⇧⌘B, or the + menu) is a layer of its own: it has a kind, a speaker and a point the tail goes to. *Find a Free Place* moves it off the faces and other
  bubbles. The words of a line are the same in the inspector and in the script; *Make Its Own* takes them out of the script.
- **Find Mouths** in Place Points… marks the mouths of a picture or a clip.
- **Frames of the library** are in the list of edges, below the edges themselves. One with views has a choice which view goes with which state, *as meant* is what the frame says itself. *Library of
  Frames* saves an edge with its settings as a new one and archives one: it leaves the list, *Show Archived* brings it back, projects that use it keep it.
- **Panels with a route.** *Add a Visit at the Playhead* in the behavior Panels begins a route, a list of visits; *Ready Looks, Comic Page* gives paper and ink frames. A visit says which panels
  are active (one, several, all, nobody), how long it stays and what the camera shows. The others stand still and are darker; each of these things is a switch, and
  *Ready Sets* under *How it lives* sets that part for a comic or a living collage. The active frame can open over
  its neighbors, on the page or for one panel (*Role in the Panels*), as far as the pixels of its picture allow. Every divider can lean, neighbors of an open
  frame get smaller, leave over the border or lie under it, for the page or for one visit, *Paper between them* can be switched on and off, and *Form of its frame* makes a panel a circle, a cloud or a figure of the library. *Add an Inset* lays a window over the page that shows
  another panel in a circle, a cloud or another form, with the time of that panel or its own. A visit can
  make an inset active, it grows into the whole picture then, or several panels, which share the page when they open. A bubble over the panels belongs to a visit and moves along with it.

Code: `Script.swift`, `Comic.swift`, `Route.swift`; tests: `ComicTests`, `RouteTests`, `WindowTests.testComic`. The format: main README, "Comics".

## Agents
An agent can work in the open project through the MCP server (`motion/agent.py`, setup in the main README). What it changes is seen at once: a banner
says who did what, with **Show** (goes to the place) and **Undo**. The bubble button in the toolbar lists the latest changes. Each is one step for ⌘Z.
Nothing is taken out of your hand: an agent waits while the mouse is down or something is being opened, and it can undo only its own last change.
An agent can also start the finished video and hears when it is done and where it lies; the bar below says who renders. It may name the file and the folder; a file that is there is not replaced, the new one gets a number (your own Render button does replace the one of before). An agent stops only a render that an agent started.
**Let Agents Work Here** in the menu closes the door.

The door (`Agent.swift`) is a socket file, `~/Library/Application Support/WeMotion/agent.sock`, that only this user can open; nothing listens on the
network. One JSON line in, one out. Everything that reads or writes files of projects is done by the app's engine for the agent
(`Work` in `motion/agent.py`): macOS lets the app into Documents, but not every program an agent runs in. To try things on another library: `WEMOTION_SOCKET=/tmp/x.sock .build/debug/WeMotion -libraryDir <copy>`.
Tests: `AgentTests`, `WindowTests.testAgent`.

## Editing modes
The project window has three modes (toolbar, or ⌘1 / ⌘2 / ⌘3):
- **Edit** — the composition at rest, no animation, so nothing is hidden. Click to select a layer,
  drag to move, use the corner handle to resize. Drop images from Finder onto the canvas.
  **⌥-click** selects what lies under the selected layer, one deeper with each click, down to the last one and then from the top again, also what is fully covered: its frame is drawn over everything,
  with its name and *2 of 5*. **⌥-drag** moves the selected layer from under the others. Locked and hidden layers are passed over; what is inside a slide is reached when the slide is open.
- **Animate** — live preview from the engine with a time slider. Exact pixels, but playback may skip frames.
- **Video** — a player: it renders a preview video in the background when there is none, and then nothing is calculated any more. The last video of a project stays (`~/Library/Caches/WeMotion/previews`, the last 12 projects), also when
  the app was closed. After an edit the old one is still shown, to watch and to mark; *Old, Make Anew* above it, with the round orange sign of a warning (red is for errors), makes the next. ← → go one frame, with ⇧ a second, space plays (the arrows also in Animate).
  *Only the Video* gives it the whole window of the app, on black: the buttons stand beside it, one bar under it is for the time, a thin strip right above that for the marks (M). The bar is as wide as the video, but at least 55% of the window. Esc goes back. In code: `Watch.swift`. The bar above it shows
  the preview's size and switches it: Full, 75%, 50% (default), 25%. Smaller is faster. **Render Final Video** there, like Render below, always makes the whole project in the size set at the gear.
  A video you asked for (the mode, a size, a range, the button) plays when it is ready, unless you have gone to another app meanwhile. One that is made anew after an edit, also an agent's,
  goes on only when the one before it was playing: music never starts by itself.

**Looking closer**: pinch over the picture (or ⌘-scroll), it grows around the pointer; two fingers move it; a double tap with two fingers is 1:1 and back.
In its corner: **Fit** (⌥⌘0), **1:1** (⌥⌘1: one pixel of the video is one pixel of the screen) and how close it is; also ⌘= and ⌘-. Out ends at Fit;
only 1:1 is smaller, when the window is larger than the video. It works in all three modes and inside an open clip, and is not saved: another slide or project begins with Fit.
In code: `Look.swift`. The picture is laid out larger, so overlays need nothing but their `k`.

A preview range (⌥-drag on the time ruler) belongs to the project it was made in: it comes back when you reopen that
project, until you quit the app.

Under the canvas is the timeline (above). Click a piece to select it; click or drag on the empty part of a track to move the playhead (switches to Animate). Zoomed in, it has a scrollbar below.
Dropping images on the Projects grid starts a new Image project with them.

## What it does (v0.5)
- Open/save YAML scenes (⌘O / ⌘S / ⇧⌘S), new scene ⌘N.
- Layers: text, image, shape. Drop a PNG on the window to add it as a layer.
- The list on the left is the whole project as a tree, wherever you are. The small arrow after the name of a slide shows what is in it, the one after *Layers* folds the whole list.
  The button on the right unfolds everything; when all is unfolded it folds everything but the way to the open slide, which is tinted. A click on a layer of the open slide selects it; a click on any other opens the slide it lies in, selects it there and goes to its start;
  a click on the open slide shows its settings. Dragging changes the order in the open slide only. A chain marks linked slides: what is in them stands under each of their places (`Outline.swift`).
- Search finds layers in the whole project and sung lines. Of the open slide, what is on screen now is bright, the rest is paler.
  A double click opens a slide or a clip; on anything else it moves the playhead to its start (for a slide: right click, Go to Its Start).
- **Eye**: hides while you work, the video still has it; ⌥-click shows only this one. **Turn Off** (right click, several at once): gone from the video too, kept with its settings.
  **Padlock**: seen, but not grabbed, changed or deleted, a slide with all that is in it. In the list, and per track on the timeline (`Locks.swift`).
- Reorder layers by dragging in the list (top = frontmost), duplicate ⌘D, delete ⌫ (also after a click on the timeline or the canvas).
- **Undo** ⌘Z, **redo** ⇧⌘Z, also in the toolbar: everything that changes the project, up to 300 steps back. One drag is one step, so is typing
  in one field without a pause. A step made inside another slide opens that slide. The steps are gone when the project is closed.
  In code nothing has to be done for a new kind of edit: whatever goes through `AppModel.scene` can be undone (`Undo.swift`).
- Layer inspector: text, font, size, animate by characters/words/lines, color or gradient, stroke, shadow.
- Animation: In and Out — a preset from the list, timing, easing and preset parameters
  (the list comes from `motion/presets.py`; a new preset shows up after Restart Engine).
- **Effects** of a layer: Add Effect opens the library. Around the figure: Flash, Sparks. Moves the figure and brings it back: Bounce. Over the whole layer: Color (grey, brighter, one tint; the paper edge stays), Grain, Glitch, Wave, Depth
  and others. Each row has its own moment (it comes, goes, a new pose, on the beat, at times, always), ready kinds and its own settings;
  several add up. The list of moments shows only what happens to this layer; an effect whose moment is gone (its poses were taken away,
  no song is heard) keeps its settings and says so in its row. A slide and the project also have **Effects on Everything Inside**: one list for all layers in it, a layer can switch
  one off or take Its Own Settings. On lyrics every word is a figure: A word is sung / goes, A line begins / goes, and **Words** keeps an effect to some
  roles. The bobbing of the words is a Bounce in the same list. **Presets** lists the linked sets of the project and those of the library (they come into the project as a copy). A linked set changes in all its places at once; **Only here** inside an effect keeps a change to one place, **Detach** makes plain effects of it. Effects are seen in Animate, Edit shows everything at rest.
- **Moves in its place** (Bounce, Sway, Spin, Flicker): in + Add with the other effects. On an SVG each of them has “Moves”: the whole drawing, or one of its parts
- **Points**: Place Points… of a picture, a clip or an SVG shows the figure pose by pose. Name a point (hand, heel), click its place, drag to
  correct it; every pose can have its own. Sparks can Fly off a point, Bounce Moves around it. With a Bounce that jumps, effects also have the
  moment It lands after a jump.
- Video layers: drop a clip or Add → Video…; from / to, speed, what happens at the end. The file is referenced, not copied.
- A clip with several figures: Cut Out → Part of the clip → Choose… shows its whole frame with the figures found in it. Click one,
  or draw a frame by hand; the cutout and the poses look only inside it. Copies of the layer can each show another figure.
- Cut Out (image and video layers): the main figure is found automatically, or drag your own outline points in Edit mode;
  *a form* cuts out a circle, a heart or any figure of the library, from a slide too;
  the edge around it is chosen below, in Edge. Poses: the 12-poses-a-second look. For a video, Poses change can
  be set to "on the beat": the figure's poses are found in the clip, shown as small pictures (click one to change it), and
  follow the music wherever the layer stands. Evenly, Choose Poses does the same without music; A new one every, s sets rhythms slower than one a second.
- Pieces (image layers): *Make It…* sets up a burst, pieces flying together, or a torn photo put back by hand.
- Preview: time slider, ▶ (⌘P), transparency checkerboard or the scene background. Drag a layer in the preview to move it.
- Render (⌘R): output folder, progress, Show in Finder. The **gear** beside it, and beside *Render Final Video*, says how: MP4 with its sound (the usual one), MOV (for editing, never with sound), WebM, PNG; the quality of the MP4 as a bitrate,
  the size. An MP4 is as large as its bitrate says, so its size is shown before (simple pictures can take less); that of a MOV is a guess. One setting for all projects. The file has its name only when it is finished, one that was there before stays until then. In code: `Render.swift`.

## How it works
- `Engine.swift` keeps a `python -m motion --serve` process (JSON lines): preview frames, preset catalog, YAML load/save.
- Rendering runs the regular CLI: `python -m motion <scene> -o <folder> -f <formats> --mbps <n> --progress`.
- The scene is kept as a dictionary, so keys the editor doesn't know yet survive saving.
- Saving rewrites the YAML file, so comments in it are not kept.
