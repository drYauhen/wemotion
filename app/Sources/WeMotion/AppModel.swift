import Foundation
import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    /// The whole project: the root slide with everything in it.
    @Published var project = SceneDoc.blank() { didSet { if project != oldValue { revision += 1; if project.props["script"] != oldValue.props["script"] { Script.remember(project.props) } } } }
    /// Counts the changes of `project`, so an agent notices that a person was quicker (Agent.swift).
    private(set) var revision = 0
    var agentDoor: AgentDoor?
    @Published var agentChanges: [AgentChange] = []
    @Published var agentNews: AgentChange?
    var agentUnseen = 0
    /// Works for agents, so that their frames do not hold up the previews.
    lazy var agentEngine = EngineServer(root: root)
    @Published private(set) var savedProject = SceneDoc.blank()
    /// The slides around the open one, from the root down. Empty = the root itself is open.
    @Published private(set) var trail: [Opened] = []
    /// The tree on the left (Outline.swift): the slides that are unfolded there, what was in each slide, and its rows.
    @Published var unfolded: Set<Layer.ID> = []
    var insides: [Layer.ID: (from: Layer, doc: SceneDoc)] = [:], outlineMemo: OutlineMemo?
    var zoneMemo: (scene: SceneDoc, trail: [Opened], sections: [SongSection], plan: ZonePlan)?     // see zonePlan
    struct Opened: Equatable { var doc: SceneDoc; var id: Layer.ID }   // id: the layer of `doc` that was opened
    /// Part of the timeline to focus on: Video mode renders only this part, Animate mode loops in it.
    /// Times are on the timeline of the open slide. Not saved.
    @Published var previewRange: ClosedRange<Double>? {
        didSet { if previewRange != oldValue, mode == .video { ensureVideo(asked: true) } }
    }
    /// Mark lanes above the layer rows: open (names) or collapsed (triangles on the ruler).
    @Published var marksExpanded = UserDefaults.standard.bool(forKey: "marksExpanded") {
        didSet { UserDefaults.standard.set(marksExpanded, forKey: "marksExpanded") }
    }
    /// How close the picture is looked at (Look.swift).
    let looking = Looking()
    @Published var hiddenMarkLayers: Set<MarkLayer> = []
    /// Settings of the app: a video that is put in is heard at once. Off: it is silent until its sound is switched on.
    /// The sound a little earlier than the picture, for late headphones (SoundShift.swift): on or off, and milliseconds by the id of the output.
    @Published var shiftsSound = UserDefaults.standard.bool(forKey: "shiftsSound") { didSet { UserDefaults.standard.set(shiftsSound, forKey: "shiftsSound"); watchOutput() } }
    @Published var soundShifts = UserDefaults.standard.dictionary(forKey: "soundShifts") as? [String: Double] ?? [:] { didSet { UserDefaults.standard.set(soundShifts, forKey: "soundShifts") } }
    @Published var output: SoundOutput?
    var watchesOutput = false
    @Published var clipsWithSound = UserDefaults.standard.bool(forKey: "clipsWithSound") { didSet { UserDefaults.standard.set(clipsWithSound, forKey: "clipsWithSound") } }
    /// Files of clips by path: is there sound in them (Sounds.swift).
    @Published var heardFiles: [String: Bool] = [:]
    var askedFiles: Set<String> = []
    var soundTask: Task<Void, Never>?       // see followSound and readySoundSoon
    /// Preview ranges of projects closed in this session, so each project gets its own back.
    var savedRanges: [URL: ClosedRange<Double>] = [:]
    /// Size of the Video mode preview, percent of the canvas. The final render is always full size.
    static let videoPercents = [100, 75, 50, 25]
    @Published var videoPercent = AppModel.storedVideoPercent {
        didSet {
            UserDefaults.standard.set(videoPercent, forKey: "videoPercent")
            if videoPercent != oldValue, mode == .video { ensureVideo(asked: true) }
        }
    }
    /// Size of the picture while editing, percent of the canvas; everything in it is drawn at that size.
    @Published var previewPercent = AppModel.videoPercents.first { $0 == UserDefaults.standard.integer(forKey: "previewPercent") } ?? 50 {
        didSet { UserDefaults.standard.set(previewPercent, forKey: "previewPercent"); if previewPercent != oldValue { schedulePreview() } }
    }
    private static var storedVideoPercent: Int {
        let d = UserDefaults.standard
        let p = d.integer(forKey: "videoPercent")
        if videoPercents.contains(p) { return p }
        return d.bool(forKey: "videoFullSize") ? 100 : 50   // the old "Full size" checkbox
    }
    private var syncing = false
    /// The name of a locked thing that somebody just tried to change.
    @Published var lockNews: String?
    /// Something to know about what was just done.
    @Published var news: String?
    /// Where the files that are being dragged over the timeline would come to lie, nil: nothing is dragged.
    @Published var landing: [Landing]?
    /// The open slide. An edit goes up through the slides around it into the project.
    @Published var scene = SceneDoc.blank() {
        didSet {
            guard !syncing else { return }
            if let name = refused(oldValue, scene) { syncing = true; scene = oldValue; syncing = false; lockNews = name; return }      // Locks.swift
            let before = EditState(project: project, trail: trail, scene: oldValue, selected: selected, time: time)
            // pieces follow the marks they are pinned to and keep their tracks
            let zones = zoned(settled(scene), since: oldValue).keepingZones(of: oldValue)
            if let l = zones.stopped { let s = "“\(l.title)” stops at the end of its active zone. Open it to make the zone longer"; if news != s { news = s } }
            let s = zones.doc.keepingRows(of: rowsOrigin ?? oldValue, wanted: rowsWanted).takingOver(), held = holdingLast(s, since: oldValue)
            if held != scene { syncing = true; scene = held; syncing = false }
            commit()
            record(before)
        }
    }
    /// Selected layers. `selection` is the one the inspector shows, when exactly one is selected.
    @Published var selected: Set<Layer.ID> = [] {
        didSet { if selected != oldValue { reached = nil; speedPoint = nil; if clipOpen != nil, selected != Set([clipOpen!]) { leaveClip() } } }
    }
    /// The speed curve under the timeline (SpeedCurve.swift): is it open, its selected point, a copied curve, and the scene when the mouse was pressed on a speed.
    @Published var speedOpen = false
    @Published var speedPoint: Int?
    @Published var copiedSpeed: Pace?
    /// The clip that is open (Clip.swift), and the second of its file under the playhead there.
    @Published var clipOpen: Layer.ID?
    @Published var clipTime: Double = 0 { didSet { if !clipFromPlayer, clipOpen != nil { seekClip() } } }
    @Published var clipPlaying = false
    var clipPage: LivePage?        // a web page instead of a film (Page.swift)
    let pages = PageClips()
    var clipPlayer: AVPlayer?, clipWatch: Any?, clipFromPlayer = false, clipRest: Task<Void, Never>?
    var speedOrigin: (id: Layer.ID, scene: SceneDoc)?
    /// Steps to undo and redo (Undo.swift). They belong to the open project and are gone when it is closed.
    @Published var history = EditHistory()
    var eventMonitor: Any?
    /// Edits made in one go belong to one command, so they are one step. Tests make many edits in one go and turn it off.
    var joinsCommand = true
    private var sameCommand = false
    /// Whether the mouse button is held; tests set their own.
    var mouseDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    var optionDown: () -> Bool = { NSEvent.modifierFlags.contains(.option) }
    var selection: Layer.ID? {
        get { selected.count == 1 ? selected.first : nil }
        set { selected = newValue.map { [$0] } ?? [] }
    }
    @Published var reached: Reached?        // by ⌥-clicks on the canvas (Editing.swift)
    var deeper: CGPoint?                    // pressed there with ⌥: let go without a drag, it goes one layer deeper

    // editor mode
    enum Mode: String, CaseIterable { case edit = "Edit", animate = "Animate", video = "Video" }
    @Published var mode: Mode = .edit {
        didSet { if mode != oldValue { modeChanged() } }
    }
    /// Rest-state boxes of layers and their units, from the engine's last frame.
    @Published var layout: [LayerBox] = []
    @Published var insideMoments: Set<String>?   // of all layers in what is open, see LayerBox
    @Published var insideRoles: [String] = []    // and what they can be there

    // video mode
    /// The preview videos of this project, by the way to the slide (Watch.swift).
    @Published var films: [[Layer.ID]: Film] = [:]
    /// Video mode: the video alone in the window.
    @Published var watching = false
    var seeking: AVPlayer?, seekAgain = false
    @Published var videoRendering = false
    /// How far the video is that is being made, 0...1. Apart from the model like the playhead: it changes with every frame, the window does not.
    let videoProgress = Playhead()
    /// What the current preview video was rendered from.
    var videoJob: RenderJob?
    /// The person has just asked for a video (Video mode, its size or range, the button): it plays when it is there. See `videoStarts`.
    var videoAsked = false
    /// Whether the person is in the app; tests set their own.
    var inFront: () -> Bool = { NSApp?.isActive ?? false }
    @Published var fileURL: URL?

    // preview
    @Published var heldZone: Double?        // where the end of the active zone is dragged to
    @Published var heldLength: Double?      // how long the timeline stays while a piece is dragged on it (Whole.swift)
    let playhead = Playhead()
    /// The small picture above the time bar (Peek.swift).
    let peek = Peek()
    /// Where the playhead is. Only what stands in `Timed` follows it at once: to draw the whole window anew takes longer than a frame. Composing at rest is another thing, nothing moves there.
    var time: Double {
        get { playhead.time }
        set {
            let old = playhead.time
            if mode == .edit { objectWillChange.send() }
            playhead.time = newValue
            guard mode != .edit, newValue != old else { return }
            if mode == .video, !timeFromVideo { seekVideo() }       // the playhead and the video move together
            settle()
        }
    }
    var settling: Task<Void, Never>?
    weak var videoPlayer: AVPlayer?
    private var timeFromVideo = false

    /// Called by the video player as it plays.
    func videoTick(_ t: Double, playing isPlaying: Bool) {
        timeFromVideo = true
        let t = t + videoOffset
        if abs(t - time) > 0.0005, seeking == nil { time = min(max(t, 0), timelineLength) }
        timeFromVideo = false
        if playing != isPlaying { playing = isPlaying; if !isPlaying { videoAsked = false } }      // paused while a new one is made: that one waits, too
    }
    let canvas = CanvasPicture()
    var previewImage: NSImage? { get { canvas.image } set { canvas.image = newValue } }
    @Published var previewError: String?
    /// Frames that cannot be drawn (Troubles.swift): the red marks, the one it stopped at, and those that Play goes on past in this version of the scene.
    @Published var troubles: [Trouble] = []
    @Published var stuck: Trouble?
    var passed: Set<String> = [], passedIn: Dict?, troubleTask: Task<Void, Never>?
    /// The editor is covered while this is set: a project or a slide was opened and its first frame is not drawn yet.
    @Published var waiting: String?
    var openingProject = false
    /// The frame on the canvas is behind what was asked for, for long enough to say so.
    @Published var drawing = false
    @Published var showBackground = false
    /// The eye of the Zones lane: their frames on the canvas. Lines go to the zones either way.
    @Published var showZones = UserDefaults.standard.object(forKey: "showZones") as? Bool ?? true { didSet { UserDefaults.standard.set(showZones, forKey: "showZones") } }
    @Published var playing = false { didSet { if !playing { liveSound.stop() } } }
    /// What is heard in Animate mode (LiveSound.swift), and whether Play waits for it.
    let liveSound = LiveSound()
    @Published var soundWaits = false
    /// Nothing is heard while it plays here, in any mode. The project and its videos know nothing of it.
    @Published var quiet = UserDefaults.standard.bool(forKey: "quiet") { didSet { UserDefaults.standard.set(quiet, forKey: "quiet"); if quiet != oldValue { hush() } } }

    // engine and preset catalog
    @Published var catalog = Catalog()
    @Published var engineError: String?
    @Published var root: URL

    // render
    @Published var outputDir: URL
    @Published var formats: Set<String>
    @Published var rendering = false
    let renderProgress = Playhead()
    @Published var renderMessage: String?
    @Published var lastOutputs: [URL] = []
    @Published var useProjectRenders: Bool

    // projects library
    enum Screen { case library, editor }
    @Published var screen: Screen = .library
    @Published var projectDir: URL?
    @Published var projects: [ProjectInfo] = []
    @Published var workspaces = Workspaces()
    @Published var showWorkspaces = UserDefaults.standard.object(forKey: "showWorkspaces") as? Bool ?? true { didSet { UserDefaults.standard.set(showWorkspaces, forKey: "showWorkspaces") } }
    /// The workspace that is open in the list, nil = the top.
    @Published var openWorkspace: String?
    /// The main screen shows the templates instead of the projects (TemplatesPlace.swift).
    @Published var inTemplates = false
    @Published var libraryDir: URL { didSet { EnginePaths.looksDir = libraryDir.appendingPathComponent("Looks").path } }
    // look library
    @Published var showLooks = false
    @Published var showCast = false
    @Published var looks: [LookInfo] = []
    @Published var lookSamples: [String: NSImage] = [:]
    @Published var showNewProject = false
    @Published var showTemplates = false
    @Published var warnings: [String] = []
    var autosaveTask: Task<Void, Never>?
    /// Pictures of the quick marks, by the names of their files, and the names that are there (MarkPictures.swift).
    var markPictures: [String: Data] = [:], markNames: Set<String>?, markTask: Task<Void, Never>?

    /// The engine is looking for the figure of a cutout.
    @Published var findingOutline = false
    @Published var findingPoses = false
    /// The engine is looking for a free place for a bubble.
    @Published var findingSpot = false
    /// The engine is measuring what a slide draws.
    @Published var fittingSlide = false
    /// A song is being copied into the project and its beats are being found.
    @Published var fetchingSong = false

    // timeline zoom: 1 = the whole slide fits; scroll = the time at its left edge
    @Published var timelineZoom = 1.0
    @Published var timelineScroll = 0.0

    // thumbnails of the slides on the open timeline
    @Published var slideThumbs: [Layer.ID: NSImage] = [:]
    var slideThumbKeys: [Layer.ID: Dict] = [:]
    /// Slides whose thumbnail is still to be drawn.
    @Published var thumbsPending: Set<Layer.ID> = []
    var thumbTask: Task<Void, Never>?

    let server: EngineServer
    /// A second engine for thumbnails, so that they never hold up the canvas.
    let helper: EngineServer
    private var renderJob: RenderJob?
    private var previewBusy = false
    private var previewPending = false
    private var drawingTask: Task<Void, Never>?
    /// Counts what is open: a frame asked for before the last change of project or slide is not shown.
    private var opened = 0
    /// False between closing one project and opening the next. The old one must not be drawn then: its folder is gone,
    /// so all its pictures would come out as red "missing" frames.
    private(set) var docOpen = false
    private var playTask: Task<Void, Never>?
    var dragOrigin: [Double]?
    var resizeOrigin: Dict?
    /// The scene when the drag on the timeline began: rows are counted from it, so a slide dragged across others comes back.
    var rowsOrigin: SceneDoc?
    var rowsWanted: [Layer.ID: Double] = [:]
    private let previewPath = FileManager.default.temporaryDirectory
        .appendingPathComponent("wemotion-preview-\(ProcessInfo.processInfo.processIdentifier).rgba")
    private var sharpTask: Task<Void, Never>?

    private let defaults = UserDefaults.standard

    init() {
        let r = UserDefaults.standard.string(forKey: "engineRoot").map { URL(fileURLWithPath: $0) } ?? EnginePaths.defaultRoot
        root = r
        server = EngineServer(root: r)
        helper = EngineServer(root: r)
        outputDir = UserDefaults.standard.string(forKey: "outputDir").map { URL(fileURLWithPath: $0) }
            ?? r.appendingPathComponent("out")
        formats = Set(UserDefaults.standard.stringArray(forKey: "formats") ?? ["mov", "preview"])
        useProjectRenders = UserDefaults.standard.object(forKey: "useProjectRenders") as? Bool ?? true
        libraryDir = UserDefaults.standard.string(forKey: "libraryDir").map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/WeMotion Projects")
        EnginePaths.looksDir = libraryDir.appendingPathComponent("Looks").path
        watchOutput(); liveSound.quiet = quiet
        pages.watch(self)
        Task { await boot() }
    }

    var isDirty: Bool { project != savedProject }
    func setSaved(_ p: SceneDoc? = nil) { savedProject = p ?? project }

    /// Replaces the whole document (open, new, import). The folder comes with it, so that the first preview
    /// already looks for pictures in the right place.
    func loadDoc(_ p: SceneDoc, dir: URL? = nil, file: URL? = nil) {
        slideThumbs = [:]; slideThumbKeys = [:]; thumbsPending = []
        project = p; savedProject = p
        projectDir = dir; fileURL = file
        markTask?.cancel(); markPictures = [:]; markNames = nil
        docOpen = true
        history = EditHistory()
        previewImage = nil; previewError = nil; warnings = []; forgetTroubles()
        show(p, trail: []); insides = [:]; unfolded = []
        forgetFilms()      // every way into a project: opened, created, a loose file
        // several slides are seen in time; a single picture is composed at rest
        mode = p.layers.contains(where: \.isSlide) ? .animate : .edit
    }

    /// The project is closed: nothing of it is drawn any more.
    func unloadDoc() {
        docOpen = false; opened += 1; waiting = nil
        thumbTask?.cancel(); thumbsPending = []
        projectDir = nil
        history = EditHistory()
    }

    /// Opens a slide of the project without counting it as an edit.
    func show(_ s: SceneDoc, trail t: [Opened]) {
        looking.fit()
        previewRange = nil   // a range belongs to the timeline it was made on
        opened += 1; layout = []; insideMoments = nil; insideRoles = []
        if s.width != scene.width || s.height != scene.height { previewImage = nil }
        rememberOpen()
        syncing = true
        put(s, trail: t)
        syncing = false
        unfolded.formUnion(t.map(\.id))
        selected = []
        timelineZoom = 1; timelineScroll = 0; heldLength = nil; heldZone = nil; leaveClip()
    }

    /// First it is what is open, then its pins are worked out: which song is heard, and from when, depends on what is open.
    private func put(_ s: SceneDoc, trail t: [Opened]) { trail = t; scene = s; scene = settled(s) }

    /// Another version of what is open, with the same slides around it (Agent.swift).
    func replaceOpen(_ s: SceneDoc, trail t: [Opened]) {
        syncing = true; put(s, trail: t); syncing = false
    }
    func recordAgent(_ before: EditState, _ who: String) { history.record(before, editState, mouseDown: false, agent: who); history.close() }
    /// The project with the open slide written back into it.
    func foldedUp() -> SceneDoc { commit(); return project }

    private func commit() {
        var s = scene
        for i in trail.indices.reversed() {
            let was = trail[i].doc.layers.first { $0.id == trail[i].id }, zone = was.map { trail[i].doc.zoneEnd(of: $0) } ?? 0
            trail[i].doc.put(s, into: trail[i].id)
            if let name = was?.use, s.zoneEnd < zone - 0.0005 { trail[i].doc.shorten(copiesOf: name, to: s.zoneEnd) }
            s = trail[i].doc
        }
        if project != s { project = s }
    }

    var editState: EditState { EditState(project: project, trail: trail, scene: scene, selected: selected, time: time) }
    func record(_ before: EditState) {
        guard before.project != project else { return }
        history.record(before, editState, mouseDown: mouseDown(), together: sameCommand)
        guard joinsCommand, !sameCommand else { return }
        sameCommand = true
        DispatchQueue.main.async { self.sameCommand = false }
    }

    /// Back to how it was at a step. When that was in another slide, that slide is opened.
    func restore(_ s: EditState) {
        playing = false
        if s.trail.map(\.id) == trail.map(\.id) {
            syncing = true
            trail = s.trail; scene = s.scene
            syncing = false
            time = min(time, timelineLength)
        } else {
            if mode == .video { mode = .animate }
            show(s.scene, trail: s.trail)
            time = s.time.clamped(0, timelineLength)
        }
        project = s.project
        selected = s.selected.intersection(scene.layers.map(\.id))
        schedulePreview(); refreshSlideThumbs()
    }

    /// Where time 0 of the open slide is on the project's timeline.
    var timelineOrigin: Double {
        trail.reduce(0) { sum, o in
            guard let i = o.doc.layers.firstIndex(where: { $0.id == o.id }) else { return sum }
            return sum + (o.doc.starts[i] ?? 0) - o.doc.layers[i].slideFrom
        }
    }

    /// A slide as a scene of its own for the engine. `t`: where its time 0 is on the open timeline. What it takes from the slides
    /// around it comes along: the styles, and the nearest song from the moment where it stands.
    func engineJSON(_ s: SceneDoc, at t: Double = 0) -> Dict {
        var o = s.json
        let st = styles.merging(s.props["styles"]?.object ?? [:]) { $1 }
        if !st.isEmpty { o["styles"] = .object(st) }
        let mine = roleColors.merging(s.props["colors"]?.object ?? [:]) { $1 }
        if !mine.isEmpty { o["colors"] = .object(mine) }
        let worn = outfits.merging(s.props["outfits"]?.object ?? [:]) { $1 }
        if !worn.isEmpty { o["outfits"] = .object(worn) }
        if !s.sharedSlides.isEmpty {   // only what is seen here
            let seen = s.uses(in: s.layers.map { .object($0.d) }), some = s.sharedSlides.filter { seen[$0.key] != nil }
            o["shared"] = some.isEmpty ? nil : .object(some)
        }
        if s.song == nil, var m = musicBlock {
            if songOrigin + t != 0 { m["offset"] = .number((m["offset"]?.double ?? 0) - songOrigin - t) }
            o["music"] = .object(m)
        }
        return o.withoutQuickMarks
    }

    /// What the engine draws right now: the open slide with everything in it.
    var activeJSON: Dict { engineJSON(scene) }
    /// What a preview video depends on: the open slide without markers (they don't change the picture).
    var videoKey: Dict {
        func clean(_ d: Dict) -> Dict {
            var d = d
            d["markers"] = nil; d["track"] = nil; d["row"] = nil; d["hidden"] = nil; d["locked"] = nil
            if let ls = d["layers"]?.array { d["layers"] = .array(ls.map { $0.object.map { .object(clean($0)) } ?? $0 }) }
            if let made = d["shared"]?.object { d["shared"] = .object(made.mapValues { $0.object.map { .object(clean($0)) } ?? $0 }) }
            return d
        }
        return clean(playedJSON)
    }
    /// The part of it that is seen. When only the rest has changed, the picture of the preview video can stay.
    static func seen(_ key: Dict) -> Dict {
        func clean(_ d: Dict) -> Dict {
            var d = d; for k in ["sound", "volume", "fade_in", "fade_out", "clip_sound", "tracks"] { d[k] = nil }
            if var m = d["music"]?.object { for k in ["volume", "fade_in", "fade_out", "_lies"] { m[k] = nil }; d["music"] = .object(m) }
            if let ls = d["layers"]?.array { d["layers"] = .array(ls.filter { $0.object?["type"] != .string("sound") }.map { $0.object.map { .object(clean($0)) } ?? $0 }) }
            if let made = d["shared"]?.object { d["shared"] = .object(made.mapValues { $0.object.map { .object(clean($0)) } ?? $0 }) }
            return d
        }
        // on which track a picture lies is written only when it has to be
        let doc = SceneDoc(json: key), rows = doc.rows; var d = clean(key); d["duration"] = .number(doc.duration)
        let on = doc.layers.indices.filter { !doc.layers[$0].isSound }.map { rows[$0] }
        if let ls = d["layers"]?.array, ls.count == on.count { d["layers"] = .array(zip(ls, on).map { l, r in var o = l.object ?? [:]; o["track"] = r.map { .number(Double($0)) }; return .object(o) }) }
        return d
    }
    var sceneName: String {
        projectDir?.lastPathComponent ?? fileURL?.deletingPathExtension().lastPathComponent ?? "untitled"
    }
    var title: String {
        if screen == .library { return "Projects" }
        return sceneName + (isDirty && projectDir == nil ? " — edited" : "")
    }
    /// Folder that relative asset paths in the scene are resolved against.
    var assetBase: URL? { projectDir ?? fileURL?.deletingLastPathComponent() }

    // MARK: launch

    private func boot() async {
        await loadCatalog()
        await prepareLibrary()
    }

    func loadCatalog() async {
        do {
            let r = try await server.call(["cmd": "catalog"])
            catalog = Catalog(json: JSONValue(any: r["catalog"]).object ?? [:])
            engineError = nil
        } catch {
            engineError = error.localizedDescription
        }
    }

    func chooseEngineRoot() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = "The wemotion folder (contains motion/ and .venv)"
        p.directoryURL = root
        guard p.runModal() == .OK, let u = p.url else { return }
        root = u; defaults.set(u.path, forKey: "engineRoot")
        for e in [server, helper, agentEngine, pages.engine] { e.stop(); e.root = u }
        Task { await loadCatalog(); schedulePreview() }
    }

    func restartEngine() {
        server.restart(); helper.restart(); agentEngine.restart(); pages.engine.restart()
        Task { await loadCatalog(); schedulePreview() }
    }

    // MARK: files

    func newScene() {
        guard confirmDiscard() else { return }
        time = 0; loadDoc(.new())
        schedulePreview()
    }

    func open() {
        guard confirmDiscard() else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = ["yaml", "yml", "json"].compactMap { UTType(filenameExtension: $0) }
        p.directoryURL = fileURL?.deletingLastPathComponent() ?? root.appendingPathComponent("scenes")
        guard p.runModal() == .OK, let u = p.url else { return }
        Task { await load(u) }
    }

    func load(_ url: URL) async {
        await leaveProject()
        do {
            let r = try await server.call(["cmd": "load", "path": url.path])
            loadDoc(SceneDoc(json: JSONValue(any: r["scene"]).object ?? [:]), file: url)
            time = min(time, timelineLength)
            screen = .editor
            waiting = "Opening “\(sceneName)”"
            schedulePreview()
        } catch {
            if !docOpen { refreshProjects(); screen = .library }
            alert("Couldn't open \(url.lastPathComponent)", error.localizedDescription)
        }
    }

    func save() {
        if projectDir != nil { Task { await saveProject() }; return }
        guard let u = fileURL else { saveAs(); return }
        Task { await write(to: u) }
    }

    func saveAs() {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "yaml")!]
        p.nameFieldStringValue = sceneName + ".yaml"
        p.directoryURL = fileURL?.deletingLastPathComponent() ?? root.appendingPathComponent("scenes")
        guard p.runModal() == .OK, let u = p.url else { return }
        Task { await write(to: u) }
    }

    private func write(to url: URL) async {
        do {
            let snapshot = project
            let json = JSONValue.object(snapshot.json).any
            if url.pathExtension.lowercased() == "json" {
                let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: url)
            } else {
                _ = try await server.call(["cmd": "save_yaml", "scene": json, "path": url.path])
            }
            setSaved(snapshot); fileURL = url
        } catch {
            alert("Couldn't save", error.localizedDescription)
        }
    }

    func confirmDiscard() -> Bool {
        guard isDirty, projectDir == nil else { return true }
        let a = NSAlert()
        a.messageText = "Scene “\(sceneName)” has unsaved changes"
        a.informativeText = "Your changes will be lost."
        a.addButton(withTitle: "Don't Save"); a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    // MARK: layers

    var selectedIndex: Int? { scene.layers.firstIndex { $0.id == selection } }

    /// The layer of the open slide, in the slide around it; nil when the project itself is open.
    var openLayer: Layer? { trail.last.flatMap { o in o.doc.layers.first { $0.id == o.id } } }

    /// The settings of its place: what is inside is in `scene`.
    var openLayerBinding: Binding<Dict> {
        Binding(get: { [weak self] in self?.openLayer?.d ?? [:] },
                set: { [weak self] v in
                    guard let self, let n = self.trail.indices.last, let i = self.trail[n].doc.layers.firstIndex(where: { $0.id == self.trail[n].id }) else { return }
                    var now = self.trail; now[n].doc.layers[i].d = v
                    self.replaceAround(now)
                })
    }

    /// Changes the slides around the open one.
    func editAround(_ f: (inout SceneDoc) -> Void) {
        var now = trail; for n in now.indices { f(&now[n].doc) }
        if now != trail { replaceAround(now) }
    }
    private func replaceAround(_ now: [Opened]) {
        for n in now.indices {
            if n > 0, let l = lockedAround, l < n, now[n].doc != trail[n].doc { lockNews = trail[l].doc.layers.first { $0.id == trail[l].id }?.title; return }
            if let name = trail[n].doc.brokenLock(by: now[n].doc) { lockNews = name; return }
        }
        let before = editState; trail = now; commit(); record(before)
    }
    /// Without asking the locks, for the padlock itself.
    func changeAround(_ f: (inout [Opened]) -> Void) { var now = trail; f(&now); trail = now; commit() }

    func layerBinding(_ id: Layer.ID) -> Binding<Dict> {
        Binding(get: { [weak self] in self?.scene.layers.first { $0.id == id }?.d ?? [:] },
                set: { [weak self] v in
                    guard let self, let i = self.scene.layers.firstIndex(where: { $0.id == id }) else { return }
                    self.scene.layers[i].d = v
                })
    }

    private var center: JSONValue { .array([.number((scene.width / 2).rounded()), .number((scene.height / 2).rounded())]) }

    private var defaultFont: String {
        catalog.fonts.contains("Inter-Black") ? "Inter-Black" : (catalog.fonts.first { $0.hasPrefix("Helvetica") } ?? "Helvetica")
    }

    func addText() {
        add(Layer(d: ["type": .string("text"), "text": .string("Text"), "font": .string(defaultFont),
                      "size": .number(180), "color": .string("#FFFFFF"), "split": .string("chars"),
                      "position": center,
                      "in": .object(["preset": .string("pop"), "duration": .number(0.5), "stagger": .number(0.05)])]))
    }

    func addShape() {
        add(Layer(d: ["type": .string("shape"), "shape": .string("rect"),
                      "size": .array([.number(600), .number(40)]), "radius": .number(20),
                      "color": .string("#FFD23F"), "position": center,
                      "in": .object(["preset": .string("wipe"), "duration": .number(0.6)])]))
    }

    func chooseImages() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true
        p.directoryURL = root.appendingPathComponent("assets")
        guard p.runModal() == .OK else { return }
        addImages(p.urls)
    }

    @discardableResult
    func addImages(_ urls: [URL]) -> Bool {
        let new = urls.filter(ImageDrop.takes).map { standing(mediaLayer($0, canvas: scene.width, scene.height), at: time) }   // image, svg, video or sound layers
        guard let last = new.last else { return false }
        var s = scene; s.layers += new; scene = s; selection = last.id
        return true
    }

    /// Paths inside the engine folder are stored relative, so the scene stays portable.
    func relativePath(_ u: URL) -> String {
        let p = u.standardizedFileURL.path, r = root.standardizedFileURL.path + "/"
        return p.hasPrefix(r) ? String(p.dropFirst(r.count)) : p
    }

    /// A new layer on top, from the playhead on.
    func add(_ l: Layer) {
        let l = standing(l, at: time); var s = scene
        s.layers.append(l); scene = s; selection = l.id; tellAside(scene.span(scene.layers.count - 1).upperBound)
    }

    func deleteSelected() {
        guard !selected.isEmpty else { return }
        let gone = Set(layers(selected).filter { !$0.isLocked }.map(\.id))
        guard !gone.isEmpty else { lockNews = layers(selected).first?.title; return }
        scene.layers.removeAll { gone.contains($0.id) }
        selected = []      // after the edit: undo selects them again
    }

    func duplicateSelected() {
        guard let i = selectedIndex else { return }
        var l = scene.layers[i]; l.id = UUID(); l.set(.locked, false); l.d = l.d.withoutQuickMarks      // a number is there once
        let span = scene.span(i); l.d["track"] = nil
        // the copy stands right after it; what is there until the end gets it on top
        if !l.isZone, !l.isOpen, l.d["visit"] == nil, !scene.isPlaced(l) || scene.behavior == "carousel", scene.behavior != "relay" { l.setStart(span.upperBound) }
        l.d["pin"] = nil
        if l.isSlide {
            l = scene.content(l); l.d["use"] = nil   // with content of its own; see linkedCopy
            l.d["name"] = .string(l.title + " copy")
        }
        else if l.isZone {   // later in time when there is room, else on top of it
            let s = l.zoneSpan(scene.duration)
            if s.end + 0.1 < scene.duration { l.setZoneSpan(s.end, min(s.end + s.end - s.start, scene.duration), scene.duration) }
        }
        else { l.d["name"] = nil }   // lines around a figure find it by its name
        var s = scene; s.layers.insert(l, at: i + 1); scene = s; selection = l.id
        if !l.isZone, let i = selectedIndex { tellAside(scene.span(i).upperBound) }
    }

    /// Dragging the selected layer in the preview (offset in scene pixels).
    func dragSelected(by t: CGSize) {
        guard let i = selectedIndex, !scene.isPanel(scene.layers[i]), !scene.layers[i].isLocked else { return }
        let pos = scene.layers[i].d["position"]?.array?.compactMap { $0.double } ?? [scene.width / 2, scene.height / 2]
        if dragOrigin == nil { dragOrigin = pos }
        guard let o = dragOrigin, o.count >= 2 else { return }
        scene.layers[i].d["position"] = .array([.number((o[0] + t.width).rounded()), .number((o[1] + t.height).rounded())])
    }

    func endDrag() { dragOrigin = nil }

    private var imageSizeCache: [String: CGSize] = [:]

    /// Pixel size of an image file (path relative to the engine folder or absolute).
    func imagePixelSize(_ src: String) -> CGSize? {
        if let s = imageSizeCache[src] { return s }
        let url = resolveAsset(src)
        guard let rep = NSImageRep(contentsOf: url), rep.pixelsWide > 0 else { return nil }
        let s = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        imageSizeCache[src] = s
        return s
    }

    /// Where an image layer sits on the canvas, in scene pixels (at rest, ignoring animation).
    func imageFrame(_ layer: Layer) -> CGRect? {
        guard let src = layer.d["src"]?.string, let px = imagePixelSize(src) else { return nil }
        var scale = layer.d["scale"]?.double ?? 1
        if let w = layer.d["width"]?.double { scale = w / px.width }
        let w = px.width * scale, h = px.height * scale
        let pos = layer.d["position"]?.array?.compactMap { $0.double } ?? [scene.width / 2, scene.height / 2]
        let part = ClipPart.rect(layer.d["crop"]) ?? CGRect(x: 0, y: 0, width: 1, height: 1), pw = w * part.width, ph = h * part.height
        return CGRect(x: pos[0] - pw / 2, y: pos[1] - ph / 2, width: pw, height: ph)
    }

    // MARK: preview

    /// Ask the engine for a frame; while it draws, new requests collapse into one.
    func schedulePreview() { requestPreview(after: nil) }

    private struct Frame: Equatable { var scene: Dict; var t: Double; var rest: Bool; var opened: Int }

    /// `after`: the frame that was just drawn; the same one is not drawn again. `sharp`: at full size, once nothing moves.
    private func requestPreview(after done: Frame?, sharp: Bool = false) {
        sharpTask?.cancel()
        guard docOpen, screen == .editor else { return }
        if previewBusy { previewPending = true; return }
        let f = Frame(scene: Self.forCanvas(time > scene.duration + 0.0005 ? wholeJSON : activeJSON), t: time, rest: mode == .edit, opened: opened)
        if f == done { return }
        previewBusy = true
        let percent = sharp ? 100 : previewPercent
        if drawingTask == nil, !sharp {
            drawingTask = Task { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { drawing = true } }
        }
        let req: [String: Any] = ["cmd": "still", "scene": JSONValue.object(f.scene).any,
                                  "t": f.t, "path": previewPath.path, "preview": Double(percent) / 100,
                                  "rest": f.rest,
                                  "base": assetBase?.path ?? root.path,
                                  "log": ["slide": Array(pathNames.dropFirst().prefix(trail.count)), "origin": timelineOrigin] as [String: Any]]
        Task {
            var drawn: Frame?
            do {
                let r = try await server.call(req)
                if f.opened == opened {
                    // only what is another one: each of these draws the whole window anew
                    let w = r["warnings"] as? [String] ?? []; if w != warnings { warnings = w }
                    let boxes = LayerBox.parse(r["layout"]); if boxes != layout { layout = boxes }
                    let inside = (r["inside_moments"] as? [String]).map(Set.init)
                    if inside != insideMoments { insideMoments = inside }
                    let roles = r["inside_roles"] as? [String] ?? []; if roles != insideRoles { insideRoles = roles }
                    if let size = r["size"] as? [Int], let data = try? Data(contentsOf: previewPath) { previewImage = NSImage(rgba: data, size) }
                    if previewError != nil { previewError = nil }; drawn = f; drew(at: f.t)
                }
            } catch {
                if f.opened == opened { previewError = error.localizedDescription; met(error, at: f.t, in: f.scene) }
            }
            if f.opened == opened, waiting != nil { waiting = nil }
            previewBusy = false
            if previewPending { previewPending = false; requestPreview(after: drawn) }
            if !previewBusy, drawn != nil, percent < 100, !playing {
                sharpTask = Task { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { requestPreview(after: nil, sharp: true) } }
            }
            if !previewBusy { drawingTask?.cancel(); drawingTask = nil; if drawing { drawing = false } }
        }
    }

    func togglePlay() {
        if clipOpen != nil { toggleClip(); return }
        if mode == .video, let p = videoPlayer {
            if p.rate > 0 { p.pause() } else { p.play() }; playing = p.rate > 0
            return
        }
        if mode != .animate { mode = .animate }
        playing.toggle(); if playing { stuck = nil }
        playTask?.cancel()
        guard playing else { schedulePreview(); return }
        playTask = Task { await playLive() }
    }

    // MARK: render

    func chooseOutputDir() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.directoryURL = outputDir
        p.message = "Where to put renders"
        guard p.runModal() == .OK, let u = p.url else { return }
        outputDir = u; defaults.set(u.path, forKey: "outputDir"); setUseProjectRenders(false)
    }

    func setFormat(_ f: String, _ on: Bool) {
        if on { formats.insert(f) } else { formats.remove(f) }
        defaults.set(Array(formats), forKey: "formats")
    }

    func render() {
        if rendering { renderJob?.cancel(); return }
        let fmts = catalog.formats.filter { formats.contains($0) }
        guard !fmts.isEmpty else { renderMessage = "No format selected"; return }
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-render")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let outDir = renderDir
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent(sceneName + ".json")
            try JSONSerialization.data(withJSONObject: JSONValue.object(project.json).any).write(to: file)
            let job = RenderJob()
            rendering = true; renderProgress.time = 0; renderMessage = "Rendering…"; lastOutputs = []
            try job.start(root: root, sceneFile: file, base: assetBase ?? root, outDir: outDir, formats: fmts,
                          onProgress: { [weak self] done, total in self?.renderProgress.time = Double(done) / Double(max(total, 1)) },
                          onFinish: { [weak self] ok, outs, err in
                              guard let self else { return }
                              self.rendering = false; self.renderJob = nil
                              if ok {
                                  self.lastOutputs = outs.map { URL(fileURLWithPath: $0) }
                                  self.renderMessage = "Done: " + self.lastOutputs.map { $0.lastPathComponent }.joined(separator: ", ")
                              } else {
                                  self.renderMessage = "Render failed"
                                  self.alert("Render failed", err.isEmpty ? "The process was stopped" : err)
                              }
                          })
            renderJob = job
        } catch {
            rendering = false
            alert("Render didn't start", error.localizedDescription)
        }
    }

    /// Where renders go: the project's renders/ folder, or the folder picked in the render bar.
    var renderDir: URL {
        if useProjectRenders, let p = projectDir { return p.appendingPathComponent("renders") }
        return outputDir
    }

    func setUseProjectRenders(_ on: Bool) {
        useProjectRenders = on; defaults.set(on, forKey: "useProjectRenders")
    }

    func revealOutputs() {
        if lastOutputs.isEmpty {
            try? FileManager.default.createDirectory(at: renderDir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(renderDir)
        }
        else { NSWorkspace.shared.activateFileViewerSelecting(lastOutputs) }
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = String(text.suffix(2000)); a.runModal()
    }
}

extension NSImage {
    /// A picture from plain RGBA bytes, `size` = [width, height].
    convenience init?(rgba: Data, _ size: [Int]) {
        guard size.count == 2, rgba.count == size[0] * size[1] * 4, let p = CGDataProvider(data: rgba as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let im = CGImage(width: size[0], height: size[1], bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size[0] * 4, space: space,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        self.init(cgImage: im, size: NSSize(width: size[0], height: size[1]))
    }
}
