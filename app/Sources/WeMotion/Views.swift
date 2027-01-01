import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            switch model.screen {
            case .library: LibraryView()
            case .editor: EditorView()
            }
        }
        .overlay { WaitCover(waiting: model.waiting) }
        .overlay(alignment: .top) { if let c = model.agentNews { AgentBanner(change: c).transition(.move(edge: .top).combined(with: .opacity)) } }
        .animation(.easeOut(duration: 0.2), value: model.agentNews)
        .modifier(WindowTitle(hidden: model.screen == .editor))
        .onDisappear { dismissWindow(id: "script") }      // the app ends with its main window
        .sheet(isPresented: $model.showNewProject) { NewProjectSheet() }
        .sheet(isPresented: $model.showTemplates) { TemplatePicker() }
        .sheet(isPresented: $model.showLooks) { LooksBrowser() }
        .onReceive(NotificationCenter.default.publisher(for: .openLooks)) { _ in model.showLooks = true }
        .sheet(isPresented: $model.showCast) { CastBrowser() }
        .onReceive(NotificationCenter.default.publisher(for: .openCast)) { _ in model.showCast = true }
    }
}

/// In a project the path in the toolbar says what is open (Breadcrumbs), so the title is only for the Window menu and Mission Control.
struct WindowTitle: ViewModifier {
    @EnvironmentObject var model: AppModel
    let hidden: Bool
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.navigationTitle(model.title).toolbar(removing: hidden ? .title : nil) }
        else { content.navigationTitle(hidden ? "" : model.title) }
    }
}

/// Covers the window while a project or a slide is being opened, so nothing can be clicked before it works.
/// A short wait only blocks; the loader comes up when it lasts.
struct WaitCover: View {
    let waiting: String?
    @State private var text: String?
    @State private var step = 0   // 0: nothing is seen yet, 1: the loader, 2: it takes long
    @State private var since: Date?      // when the loader came
    static let least = 0.5

    /// A loader that came stays long enough to be seen as one, not as a flicker.
    static func left(since: Date?, now: Date = Date()) -> Double { since.map { max(least - now.timeIntervalSince($0), 0) } ?? 0 }

    var body: some View {
        ZStack {
            if let text = waiting ?? text {
                Rectangle().fill(.black.opacity(step == 0 ? 0.001 : 0.25)).contentShape(Rectangle())
                if step > 0 {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(text).font(.headline).lineLimit(1).truncationMode(.middle)
                        if step > 1 {
                            Text("Preparing pictures and videos. The first time takes longer.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(24).frame(minWidth: 260, maxWidth: 420)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: step)
        .animation(.easeOut(duration: 0.15), value: waiting ?? text)
        .task(id: waiting == nil) {
            func rest(_ s: Double) async -> Bool { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)); return !Task.isCancelled }
            if waiting != nil {
                text = waiting
                if step == 0 { guard await rest(0.3) else { return }; step = 1; since = Date() }
                if await rest(3) { step = 2 }
            } else {
                let s = Self.left(since: since)
                if s > 0 { guard await rest(s) else { return } }
                text = nil; step = 0; since = nil
            }
        }
        .onChange(of: waiting) { _, w in if let w { text = w } }
    }
}

struct ScriptToolbarButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button { openWindow(id: "script") } label: { Label("Script", systemImage: "text.book.closed") }.help("The script: what happens and who says what") }
}

struct EditorView: View {
    @EnvironmentObject var model: AppModel
    @State private var showInspector = true
    @State private var showReview = false
    @State private var showAgentLog = false

    var body: some View {
        NavigationSplitView {
            LayerList()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            VStack(spacing: 0) {
                if let c = model.openedClip { ClipView(index: c.i, layer: c.l) } else {
                    if model.mode == .video { VideoPane() } else { PreviewCanvas() }
                    Divider()
                    TimelineBar()
                    Divider()
                    TimelineStrip()
                    SpeedCurvePanel()
                }
                Divider()
                RenderBar()
            }
            .inspector(isPresented: $showInspector) {
                Inspector()
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 460)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { Breadcrumbs() }
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $model.mode) {
                    ForEach(AppModel.Mode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
                .help("Edit: composition at rest · Animate: live preview · Video: smooth preview render")
            }
            ToolbarItemGroup {
                Button { model.undoCommand() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.disabled(!model.canUndo).help("Undo (⌘Z)")
                Button { model.undoCommand(redo: true) } label: { Label("Redo", systemImage: "arrow.uturn.forward") }.disabled(!model.canRedo).help("Redo (⇧⌘Z)")
                if model.projectDir == nil {
                    Button { model.save() } label: { Label("Save", systemImage: "square.and.arrow.down") }
                }
                if !model.agentChanges.isEmpty {
                    Button { showAgentLog.toggle() } label: { Label("Changed by Agents", systemImage: "ellipsis.bubble") }.help("What agents changed here")
                        .popover(isPresented: $showAgentLog) { AgentLog() }
                }
                if let dir = model.projectDir {
                    Button { showReview.toggle() } label: { Label("Stars and Notes", systemImage: "star") }.help("Stars and notes: what worked in this project and what did not")
                        .popover(isPresented: $showReview) { ReviewView(dir: dir, inEditor: true) }
                }
                ScriptToolbarButton()
                Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
            }
        }
        .onChange(of: model.project) { _, _ in
            if model.mode == .video { model.followSound() } else { model.schedulePreview(); model.readySoundSoon() }
            model.refreshSlideThumbs()
            model.sceneChanged(); model.recheckTroubles()
        }
        .background(Timed(playhead: model.playhead) { t in Color.clear.onChange(of: t) { _, _ in if model.mode != .video { model.schedulePreview() } } })
        .overlay { if model.watching { WatchView().ignoresSafeArea() } }
        .overlay { if model.mode == .video { PeekView(peek: model.peek).ignoresSafeArea() } }
        .task(id: model.mode == .video ? model.videoURL : nil) { await model.peek.watch(model.mode == .video ? model.videoURL : nil) }
        .background(ToolbarHider(hidden: model.watching))
    }
}

// MARK: - Layer list

struct LayerList: View {
    @EnvironmentObject var model: AppModel
    @State private var words = ""
    @State private var folded = false      // the whole list, only its name is left

    var body: some View {
        let looking = !words.trimmingCharacters(in: .whitespaces).isEmpty
        let rows = model.outline(all: looking).filter { !looking || model.scene.answers($0.layer, words) }
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(model.musicBlock?["song"] == nil ? "Find a layer" : "Find a layer or a sung line", text: $words).textFieldStyle(.plain).onExitCommand { words = "" }
                if looking { Button { words = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help("Show everything again (Esc)") }
            }
            .font(.callout).padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7)).padding(8)
            ScrollViewReader { scroll in
            List(selection: Binding(get: { model.selected }, set: { model.pick($0, looking: looking) })) {
                if looking {
                    let here = rows.filter(\.mine), far = rows.filter { !$0.mine }
                    if !here.isEmpty { Section(model.trail.isEmpty ? "In the project" : "In this slide") { ForEach(here) { OutlineLine(model: model, row: $0, looking: true) } } }
                    if !far.isEmpty { Section(model.trail.isEmpty ? "Inside the slides" : "Elsewhere in the project") { ForEach(far) { OutlineLine(model: model, row: $0, looking: true) } } }
                    SungRows(words: words)
                } else {
                    Section { top }
                    Section {
                        ForEach(folded ? [] : rows) { r in
                            OutlineLine(model: model, row: r).moveDisabled(!r.mine || r.layer.isLocked || r.layer.isSound)
                                .listRowBackground(ground(r))
                        }
                        .onInsert(of: ImageDrop.types) { _, providers in
                            ImageDrop.load(providers) { model.addImages($0) }
                        }
                        .onMove { model.moveRows($0, to: $1) }
                    } header: {
                        HStack(spacing: 0) {
                            Text("Layers").help("The top one is frontmost")
                            FoldArrow(open: !folded) { folded.toggle() }
                            Spacer(minLength: 0)
                            if !folded, rows.contains(where: \.holds) {
                                let all = model.allUnfolded, way = Set(model.trail.map(\.id))
                                Button { model.foldOrUnfoldAll() } label: { Image(systemName: all ? "rectangle.compress.vertical" : "rectangle.expand.vertical").frame(width: 22, height: 16).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).disabled(all && !rows.contains { $0.holds && !way.contains($0.id) })      // only the way to the open slide is there
                                    .help(all ? "Collapse All, but the way to the open slide" : "Expand All: show what is in every slide").accessibilityLabel(all ? "Collapse All" : "Expand All")
                            }
                        }
                    }
                    .collapsible(false)      // the arrow of the system comes only under the pointer and pushes the rest aside
                }
            }
            .onChange(of: model.trail.last?.id) { _, open in if let id = model.selection ?? open { scroll.scrollTo(id) } }
            .contextMenu(forSelectionType: Layer.ID.self) { ids in
                if !model.layers(ids).isEmpty { LayerMenu(ids: Set(model.layers(ids).map(\.id))) }
                else if let r = rows.first(where: { ids.contains($0.id) }) {
                    Button("Go to This Layer") { model.go(to: r.way) }
                    if r.layer.isSlide, r.id != model.trail.last?.id { Button("Open Slide") { model.go(to: r.way); model.openSlide(r.id) } }
                }
            } primaryAction: { ids in      // a double click
                guard ids.count == 1, let id = ids.first else { return }
                if model.layers(ids).isEmpty, id != model.trail.last?.id, let r = rows.first(where: { $0.id == id }) { model.go(to: r.way) }
                model.openThing(id)
            }
            }
            .onDeleteCommand { model.deleteSelected() }

            Divider()
            HStack(spacing: 4) {
                Menu {
                    Button("Text") { model.addText() }
                    Button("Speech Bubble") { model.addBubble() }
                    Button("Image…") { model.chooseImages() }
                    Button("Video…") { model.chooseVideos() }
                    Button("Web Page…") { model.choosePage() }
                    Button("Sound…") { model.chooseSounds() }
                    Button("SVG…") { model.chooseSvg() }
                    Button("Shape") { model.addShape() }
                    Button("Ribbon") { model.addRibbon() }
                    if model.musicBlock != nil { Button("Zone for Lyrics") { model.addZone(.free) } }
                    else { Button("Attach a Song…") { model.chooseSongFile(for: nil) }.disabled(model.lockedAround != nil) }
                    Divider()
                    Button("Blank Slide") { model.addBlankSlide() }
                    Button("Slide from a Template…") { model.showTemplates = true }
                    Button("Slides from Images…") { model.chooseImageSlides() }
                    if !model.insertableShared.isEmpty {
                        Menu("Linked Slide") { ForEach(model.insertableShared, id: \.self) { n in Button(n) { model.insertShared(n) } } }
                    }
                    if !model.selected.isEmpty { Button("Slide from Selected Layers") { model.makeSlide() } }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                Button { model.deleteSelected() } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless).disabled(model.selected.isEmpty || model.all(model.selected, .locked))
                Spacer()
                Text("Drop pictures, videos, sounds").font(.caption).foregroundStyle(.secondary)
            }
            .padding(8)
        }
    }

    /// The project, always on top; a click shows its settings.
    @ViewBuilder private var top: some View {
        let doc = model.trail.first?.doc ?? model.scene
        Button { if !model.trail.isEmpty { model.closeSlides(to: 0) }; model.selection = nil } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label("Project \(Int(doc.width))×\(Int(doc.height)), \(fmt(doc.duration)) s", systemImage: "rectangle.dashed")
                if let b = doc.behaviorSummary { Label(b, systemImage: SceneDoc.icon(doc.behavior)).font(.caption) }
            }
            .foregroundStyle(model.trail.isEmpty && model.selected.isEmpty ? Color.accentColor : .primary)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(model.trail.isEmpty ? "The settings of the project" : "Back to the project")
        if model.lockedAround != nil {
            Button { model.unlockAround() } label: { Label("Locked. Click to unlock", systemImage: "lock.fill").foregroundStyle(.orange) }.buttonStyle(.plain)
                .help("This slide, or one around it, is locked: nothing in it can be changed")
        }
    }

    /// The open slide stands out, and a little what is in it: that is what the timeline shows.
    @ViewBuilder private func ground(_ r: OutlineRow) -> some View {
        if let open = model.trail.last?.id, r.id == open || r.mine, !model.selected.contains(r.id) {
            RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(r.id == open ? 0.28 : 0.08)).padding(.horizontal, 10)
        }
    }
}

// MARK: - Preview

private struct CanvasImage: View {
    @ObservedObject var picture: CanvasPicture
    var body: some View { if let i = picture.image { Image(nsImage: i).resizable().interpolation(.high) } }
}

struct PreviewCanvas: View {
    @EnvironmentObject var model: AppModel
    @State private var dropping = false
    @State private var pressed = false

    var body: some View {
        Stage(looking: model.looking, canvas: CGSize(width: model.scene.width, height: model.scene.height)) { k, seen in
            ZStack {
                if model.showBackground {
                    Color(hex: model.scene.props["preview_bg"]?.string ?? "#2B2F3A")
                } else {
                    Checkerboard().frame(width: seen.width, height: seen.height).position(x: seen.midX, y: seen.midY)      // enlarged, all of it would be a huge picture
                }
                CanvasImage(picture: model.canvas)
                if model.mode == .edit {
                    EditOverlay(k: k)
                    OutlineOverlay(k: k)
                    RibbonOverlay(k: k)
                }
                ZoneOverlay(k: k)
            }
            .coordinateSpace(name: "canvas")
            .clipped()
            .overlay(Rectangle().stroke(dropping ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: dropping ? 3 : 1))
            .gesture(
                // Edit mode: press selects what's under the pointer, dragging moves it.
                // With ⌥ a click goes one layer deeper, and dragging moves what is selected, even if it is covered.
                DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        if !pressed { pressed = true; model.pressCanvas(at: CGPoint(x: v.startLocation.x / k, y: v.startLocation.y / k)) }
                        if hypot(v.translation.width, v.translation.height) > 2 {
                            model.dragCanvas(by: CGSize(width: v.translation.width / k, height: v.translation.height / k))
                        }
                    }
                    .onEnded { _ in pressed = false; model.releaseCanvas() },
                including: model.mode == .edit ? .all : .subviews
            )
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .imageDrop(isTargeted: $dropping) { model.dropImages($0) }
        .overlay(alignment: .top) {
            TroubleStrip()
        }
        .overlay(alignment: .top) { if let n = model.lockNews { LockBanner(name: n) } else if let n = model.news { NewsBanner(text: n) } }
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .trailing, spacing: 0) {
            PagesMaking(pages: model.pages)
            if (model.soundWaits || model.drawing && !model.playing) && model.waiting == nil {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(model.soundWaits ? "Mixing the sound…" : "Drawing…").font(.callout) }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule()).padding(8).allowsHitTesting(false)
            }
            }
        }
        .overlay(alignment: .bottomLeading) { PreviewHint(looking: model.looking, edit: model.mode == .edit) }
    }
}

/// Gone while the picture is enlarged: it would lie over it.
private struct PreviewHint: View {
    @ObservedObject var looking: Looking
    let edit: Bool
    var body: some View {
        if looking.look.zoom == nil {
            Text(edit ? "Edit: everything at rest. Click to select a layer, ⌥-click for what lies under it, drag to move, corner handle to resize. Drop images here."
                      : "Animate: live engine preview with sound — may skip frames. Video gives smooth playback.")
                .font(.caption).foregroundStyle(.secondary).padding(8).allowsHitTesting(false)
        }
    }
}

struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 12
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.85)))
            for y in stride(from: 0, to: size.height, by: s) {
                for x in stride(from: 0, to: size.width, by: s) where (Int(x / s) + Int(y / s)) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Color(white: 0.7)))
                }
            }
        }
    }
}

// MARK: - Time

struct TimelineBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View { Snug { row } }

    private var row: some View {
        HStack(spacing: 12) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.playing ? "pause.fill" : "play.fill").frame(width: 16)
            }
            HStack(spacing: 4) { FrameButtons() }.buttonStyle(.borderless)
            if model.mode != .video {
                Picker("Quality", selection: $model.previewPercent) {
                    ForEach(AppModel.videoPercents, id: \.self) { p in Text(p == 100 ? "Full" : "\(p)%").tag(p) }
                }
                .labelsHidden().fixedSize()
                .help("Size of the picture while you edit and play. Smaller is faster. When nothing moves, the frame is drawn at full size. The final render is always full size.")
            }
            Timed(playhead: model.playhead) { t in
                Slider(value: Binding(get: { model.mode == .video ? t.clamped(model.videoSpan.lowerBound, model.videoSpan.upperBound) : t }, set: { model.time = $0; model.peek.hide() }), in: model.mode == .video ? model.videoSpan : 0...max(model.timelineLength, 0.01)).frame(minWidth: 60).modifier(Peeks(inset: 8))
                Text("\(fmt(t)) / \(fmt(model.zoneEnd)) s").monospacedDigit().frame(width: 100, alignment: .trailing)
            }
            if !model.trail.isEmpty {
                Timed(playhead: model.playhead) { Text("project \(clock(model.timelineOrigin + $0))") }
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .help("Where the playhead is in the whole project")
            }
            if let r = model.previewRange {
                HStack(spacing: 4) {
                    Image(systemName: "scope")
                    Text("\(clock(r.lowerBound))–\(clock(r.upperBound))").monospacedDigit()
                    Button { model.previewRange = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).help("Clear the preview range")
                }
                .font(.callout)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.2), in: Capsule())
                .help("Preview range: Video mode renders only this part, Animate loops in it")
            }
            Button { model.addMarker() } label: { Label("Marker", systemImage: "flag") }
                .help("Add a named marker at the playhead (⇧⌘M). It belongs to the open slide.")
            HStack(spacing: 2) {
                Button { model.zoomTimeline(model.timelineZoom / 1.6) } label: { Image(systemName: "minus.magnifyingglass") }
                    .disabled(model.timelineZoom <= 1)
                Button { model.zoomTimeline(model.timelineZoom * 1.6) } label: { Image(systemName: "plus.magnifyingglass") }
            }
            .buttonStyle(.borderless)
            .help("Zoom the timeline. On a trackpad: pinch to zoom, two fingers sideways to move.")
            Button { model.quiet.toggle() } label: {
                Image(systemName: model.quiet ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20).foregroundStyle(model.quiet ? Color.orange : .primary)
            }
            .buttonStyle(.borderless)
            .help(model.quiet ? "Sound is off while you work. Click to hear it. The finished video has its sound either way." : "Play without sound while you work. Nothing changes in the project, the finished video keeps its sound.")
            ClipsButton()
            Toggle("Background", isOn: $model.showBackground).toggleStyle(.checkbox)
                .help("Show the preview on preview_bg instead of the transparency checkerboard")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

// MARK: - Render

struct RenderBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Menu {
                if model.projectDir != nil {
                    Button("Project’s renders folder") { model.setUseProjectRenders(true) }
                }
                Button("Choose Folder…") { model.chooseOutputDir() }
                Divider()
                Button("Show in Finder") { model.revealOutputs() }
            } label: {
                Label(model.renderDir.lastPathComponent, systemImage: "folder")
            }
            .fixedSize()
            .help("Renders go to " + model.renderDir.path)
            ForEach(model.catalog.formats, id: \.self) { f in
                Toggle(f, isOn: Binding(get: { model.formats.contains(f) }, set: { model.setFormat(f, $0) }))
                    .toggleStyle(.checkbox)
            }
            Spacer()
            if model.rendering {
                Timed(playhead: model.renderProgress) { ProgressView(value: $0) }.frame(width: 140)
            } else if let m = model.renderMessage {
                Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Button("Show in Finder") { model.revealOutputs() }
            Button(model.rendering ? "Stop" : "Render") { model.render() }
                .keyboardShortcut("r")
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
