import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            switch model.screen {
            case .library: LibraryView()
            case .editor: EditorView()
            }
        }
        .navigationTitle(model.title)
        .sheet(isPresented: $model.showNewProject) { NewProjectSheet() }
        .sheet(isPresented: $model.showLooks) { LooksBrowser() }
        .onReceive(NotificationCenter.default.publisher(for: .openLooks)) { _ in model.showLooks = true }
        .sheet(isPresented: $model.showCast) { CastBrowser() }
        .onReceive(NotificationCenter.default.publisher(for: .openCast)) { _ in model.showCast = true }
    }
}

struct EditorView: View {
    @EnvironmentObject var model: AppModel
    @State private var showInspector = true

    var body: some View {
        NavigationSplitView {
            Group {
                if model.level == .sequence { SlideList() } else { LayerList() }
            }
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            VStack(spacing: 0) {
                if model.mode == .video { VideoPane() } else { PreviewCanvas() }
                Divider()
                if model.mode != .edit || model.level == .sequence { TimelineBar(); Divider() }
                if model.level == .sequence { SlideTimeline() } else { TimelineStrip() }
                Divider()
                RenderBar()
            }
            .inspector(isPresented: $showInspector) {
                Group {
                    if model.level == .sequence { Form { SlideInspector() }.formStyle(.grouped) } else { Inspector() }
                }
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 460)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.showLibrary() } label: { Label("Projects", systemImage: "square.grid.2x2") }
                    .help("Back to all projects")
            }
            ToolbarItem(placement: .navigation) { Breadcrumbs() }
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $model.mode) {
                    ForEach(AppModel.Mode.allCases.filter { model.level == .slide || $0 != .edit }, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: model.level == .slide ? 210 : 150)
                .help("Edit: composition at rest · Animate: live preview · Video: smooth preview render")
            }
            ToolbarItemGroup {
                if model.projectDir == nil {
                    Button { model.save() } label: { Label("Save", systemImage: "square.and.arrow.down") }
                }
                Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
            }
        }
        .onChange(of: model.project) { _, _ in
            if model.mode != .video { model.schedulePreview() }
            if model.level == .sequence { model.refreshSlideThumbs() }
            model.sceneChanged()
        }
        .onChange(of: model.level) { _, _ in model.schedulePreview() }
        .onChange(of: model.time) { _, _ in if model.mode != .video { model.schedulePreview() } }
    }
}

// MARK: - Layer list

struct LayerList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $model.selection) {
                Section {
                    Button { model.selection = nil } label: {
                        Label("Canvas \(Int(model.scene.width))×\(Int(model.scene.height)), \(fmt(model.scene.duration)) s",
                              systemImage: "rectangle.dashed")
                            .foregroundStyle(model.selection == nil ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                }
                Section("Layers — top is frontmost") {
                    // shown reversed: the top of the list draws over the rest
                    ForEach(model.scene.layers.reversed()) { layer in
                        Label(layer.title, systemImage: layer.icon)
                            .lineLimit(1)
                            .tag(layer.id)
                            .contextMenu {
                                Button("Duplicate") { model.selection = layer.id; model.duplicateSelected() }
                                Button("Delete", role: .destructive) { model.selection = layer.id; model.deleteSelected() }
                            }
                    }
                    .onInsert(of: ImageDrop.types) { _, providers in
                        ImageDrop.load(providers) { model.addImages($0) }
                    }
                    .onMove { from, to in
                        // indices in the reversed list -> in the scene array
                        var rev = Array(model.scene.layers.reversed())
                        rev.move(fromOffsets: from, toOffset: to)
                        model.scene.layers = rev.reversed()
                    }
                }
            }
            .onDeleteCommand { model.deleteSelected() }

            Divider()
            HStack(spacing: 4) {
                Menu {
                    Button("Text") { model.addText() }
                    Button("Image…") { model.chooseImages() }
                    Button("SVG…") { model.chooseSvg() }
                    Button("Shape") { model.addShape() }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                Button { model.deleteSelected() } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless).disabled(model.selection == nil)
                Spacer()
                Text("Drop PNG / SVG here").font(.caption).foregroundStyle(.secondary)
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

    var body: some View {
        GeometryReader { geo in
            let sw = model.scene.width, sh = model.scene.height
            let k = min((geo.size.width - 40) / sw, (geo.size.height - 40) / sh)
            let w = max(sw * k, 10), h = max(sh * k, 10)
            ZStack {
                if model.showBackground {
                    Color(hex: model.scene.props["preview_bg"]?.string ?? "#2B2F3A")
                } else {
                    Checkerboard()
                }
                if let img = model.previewImage {
                    Image(nsImage: img).resizable().interpolation(.high)
                }
                if model.mode == .edit {
                    EditOverlay(k: k)
                    SliceOverlay(k: k)
                }
            }
            .frame(width: w, height: h)
            .coordinateSpace(name: "canvas")
            .clipped()
            .overlay(Rectangle().stroke(dropping ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: dropping ? 3 : 1))
            .gesture(
                // Edit mode: press selects what's under the pointer, dragging moves it
                DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        if !pressed {
                            pressed = true
                            let p = CGPoint(x: v.startLocation.x / k, y: v.startLocation.y / k)
                            if let (id, region) = model.hit(p) {
                                if model.selection != id { model.selection = id }
                                model.selectedRegion = region
                            } else {
                                model.selection = nil
                            }
                        }
                        if hypot(v.translation.width, v.translation.height) > 2 {
                            model.dragSelected(by: CGSize(width: v.translation.width / k, height: v.translation.height / k))
                        }
                    }
                    .onEnded { _ in pressed = false; model.endDrag() },
                including: model.mode == .edit ? .all : .subviews
            )
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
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
        .overlay(alignment: .bottomLeading) {
            Text(model.level == .sequence
                 ? "Sequence: all slides in time. Double-click a slide below to edit it. Drop images to add one slide per image."
                 : model.mode == .edit
                 ? "Edit: everything at rest. Click to select a layer or region, drag to move, corner handle to resize. Drop images here."
                 : "Animate: live engine preview — may skip frames. Video gives smooth playback.")
                .font(.caption).foregroundStyle(.secondary).padding(8)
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
            Slider(value: $model.time, in: 0...max(model.activeDuration, 0.01))
            Text("\(fmt(model.time)) / \(fmt(model.activeDuration)) s").monospacedDigit().frame(width: 100, alignment: .trailing)
            if model.level == .slide, model.project.slides.count > 1 {
                Text("project \(clock((model.project.starts[safe: model.slideIndex] ?? 0) + model.time))")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .help("Where the playhead is in the whole project")
            }
            if model.level == .sequence, let ps = model.playheadSlide, let s = model.project.slides[safe: ps.index] {
                Text("\(s.name) · \(fmt(ps.local)) s")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).frame(minWidth: 120, alignment: .leading)
                    .help("The slide under the playhead and the time inside it")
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
                .help("Add a named marker at the playhead (⇧⌘M). It stays with its slide.")
            if model.mode == .video {
                Toggle("Full size", isOn: $model.videoFullSize).toggleStyle(.checkbox)
                    .help("Render the preview video at full size. Off: half size, about four times faster.")
            }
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
