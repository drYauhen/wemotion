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
            model.sceneChanged()
        }
        .onChange(of: model.time) { _, _ in if model.mode != .video { model.schedulePreview() } }
    }
}

// MARK: - Layer list

struct LayerList: View {
    @EnvironmentObject var model: AppModel
    @State private var words = ""

    /// When it is there, for what is not there all the time.
    private func badge(_ l: Layer) -> String? {
        if l.isSlide { return fmt(model.scene.length(l)) + " s" }
        guard !l.isOpen || (l.d["start"]?.double ?? 0) > 0, let i = model.scene.layers.firstIndex(where: { $0.id == l.id }) else { return nil }
        let s = model.scene.span(i); return "\(clock(s.lowerBound))–\(clock(s.upperBound))"
    }

    var body: some View {
        let looking = !words.trimmingCharacters(in: .whitespaces).isEmpty
        let mine = { (l: Layer) in !looking || model.scene.answers(l, words) }
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(model.musicBlock?["song"] == nil ? "Find a layer" : "Find a layer or a sung line", text: $words).textFieldStyle(.plain).onExitCommand { words = "" }
                if looking { Button { words = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help("Show everything again (Esc)") }
            }
            .font(.callout).padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7)).padding(8)
            List(selection: $model.selected) {
                if !looking {
                    Section {
                        Button { model.selection = nil } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(model.trail.isEmpty ? "Project \(Int(model.scene.width))×\(Int(model.scene.height)), \(fmt(model.scene.duration)) s"
                                      : "This slide, \(fmt(model.seenPart.upperBound - model.seenPart.lowerBound)) s", systemImage: "rectangle.dashed")
                                if let b = model.openBehaviorSummary { Label(b, systemImage: SceneDoc.icon(model.openBehavior)).font(.caption) }
                            }
                            .foregroundStyle(model.selected.isEmpty ? Color.accentColor : .primary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if model.lockedAround != nil {
                            Button { model.unlockAround() } label: { Label("Locked. Click to unlock", systemImage: "lock.fill").foregroundStyle(.orange) }.buttonStyle(.plain)
                                .help("This slide, or one around it, is locked: nothing in it can be changed")
                        }
                    }
                }
                if model.scene.zones.contains(where: mine) {
                    Section("Zones — for the lyrics") {
                        ForEach(model.scene.zones.reversed().filter(mine)) { z in
                            let s = z.zoneSpan(model.scene.duration)
                            LayerRow(layer: z, note: z.zoneOnly ? "only lines sent to it" : nil, badge: "\(clock(s.start))–\(clock(s.end))", tint: .pink).tag(z.id)
                        }
                        .onMove(perform: looking ? nil : { from, to in
                            var rev = Array(model.scene.zones.reversed()); rev.move(fromOffsets: from, toOffset: to)
                            model.scene.layers = model.scene.layers.filter { !$0.isZone } + rev.reversed()
                        })
                    }
                }
                Section(looking ? "Layers" : "Layers — top is frontmost") {
                    // shown reversed: the top of the list draws over the rest
                    ForEach(model.scene.layers.filter { $0.isPicture && mine($0) }.reversed()) { layer in
                        let own = layer.isSlide ? SceneDoc.title(model.behavior(of: layer)).nonEmpty : nil
                        LayerRow(layer: layer, note: [model.role(layer), own.map { "inside: " + $0 }].compactMap({ $0 }).joined(separator: " · ").nonEmpty,
                                 badge: badge(layer))
                            .tag(layer.id).moveDisabled(layer.isLocked)
                    }
                    .onInsert(of: ImageDrop.types) { _, providers in
                        ImageDrop.load(providers) { model.addImages($0) }
                    }
                    .onMove(perform: looking ? nil : { from, to in
                        // indices in the reversed list -> in the scene array
                        var rev = Array(model.scene.layers.filter(\.isPicture).reversed())
                        rev.move(fromOffsets: from, toOffset: to)
                        model.scene.layers = rev.reversed() + model.scene.layers.filter { !$0.isPicture }
                    })
                }
                if model.scene.layers.contains(where: { $0.isSound && mine($0) }) {
                    Section("Sounds") { ForEach(model.scene.layers.filter { $0.isSound && mine($0) }) { l in LayerRow(layer: l, note: nil, badge: badge(l), tint: .green).tag(l.id) } }
                }
                if looking { FoundRows(words: words) }
            }
            .contextMenu(forSelectionType: Layer.ID.self) { ids in
                if !ids.isEmpty { LayerMenu(ids: ids) }
            } primaryAction: { ids in      // a double click
                guard ids.count == 1, let id = ids.first else { return }
                model.openThing(id)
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
                    Menu("Scattered Figures") {
                        Button("Along an Empty Frame") { model.addEmptyFrame() }
                        Button("All over the Screen") { model.addEmptyFrame(allOver: true) }
                        Button("Place to Keep Clear") { model.addKeepClear() }
                    }
                    if model.musicBlock != nil { Menu("Zone for Lyrics") { ForEach(ZoneKind.allCases, id: \.self) { k in Button(k.label) { model.addZone(k) } } } }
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
}

// MARK: - Preview

struct PreviewCanvas: View {
    @EnvironmentObject var model: AppModel
    @State private var dropping = false
    @State private var pressed = false
    @State private var under: Bool?      // pressed with ⌥: is the click still to go one layer deeper

    var body: some View {
        Stage(looking: model.looking, canvas: CGSize(width: model.scene.width, height: model.scene.height)) { k, seen in
            ZStack {
                if model.showBackground {
                    Color(hex: model.scene.props["preview_bg"]?.string ?? "#2B2F3A")
                } else {
                    Checkerboard().frame(width: seen.width, height: seen.height).position(x: seen.midX, y: seen.midY)      // enlarged, all of it would be a huge picture
                }
                if let img = model.previewImage {
                    Image(nsImage: img).resizable().interpolation(.high)
                }
                if model.mode == .edit {
                    EditOverlay(k: k)
                    SliceOverlay(k: k)
                    OutlineOverlay(k: k)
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
                        if !pressed {
                            pressed = true
                            let p = CGPoint(x: v.startLocation.x / k, y: v.startLocation.y / k)
                            if model.optionDown() {
                                under = !model.pressUnder(at: p)
                            } else if let (id, region) = model.hit(p) {
                                if model.selection != id { model.selection = id }
                                model.selectedRegion = region; model.reached = nil
                            } else {
                                model.selection = nil
                            }
                        }
                        if hypot(v.translation.width, v.translation.height) > 2 {
                            under = nil
                            model.dragSelected(by: CGSize(width: v.translation.width / k, height: v.translation.height / k))
                        }
                    }
                    .onEnded { v in
                        if under == true { model.selectUnder(at: CGPoint(x: v.startLocation.x / k, y: v.startLocation.y / k)) }
                        pressed = false; under = nil; model.endDrag()
                    },
                including: model.mode == .edit ? .all : .subviews
            )
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .imageDrop(isTargeted: $dropping) { model.dropImages($0) }
        .overlay(alignment: .top) {
            if let e = model.engineError ?? model.previewError ?? (model.warnings.isEmpty ? nil : model.warnings.joined(separator: "\n")) {
                Text(e).font(.callout).foregroundStyle(.white).padding(8)
                    .background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8).textSelection(.enabled)
            }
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
            Text(edit ? "Edit: everything at rest. Click to select a layer or region, ⌥-click for what lies under it, drag to move, corner handle to resize. Drop images here."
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

    var body: some View {
        HStack(spacing: 12) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.playing ? "pause.fill" : "play.fill").frame(width: 16)
            }
            if model.mode != .video {
                Picker("Quality", selection: $model.previewPercent) {
                    ForEach(AppModel.videoPercents, id: \.self) { p in Text(p == 100 ? "Full" : "\(p)%").tag(p) }
                }
                .labelsHidden().fixedSize()
                .help("Size of the picture while you edit and play. Smaller is faster. When nothing moves, the frame is drawn at full size. The final render is always full size.")
            }
            Slider(value: $model.time, in: 0...max(model.timelineLength, 0.01))
            Text("\(fmt(model.time)) / \(fmt(model.zoneEnd)) s").monospacedDigit().frame(width: 100, alignment: .trailing)
            if !model.trail.isEmpty {
                Text("project \(clock(model.timelineOrigin + model.time))")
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
                ProgressView(value: model.renderProgress).frame(width: 140)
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
