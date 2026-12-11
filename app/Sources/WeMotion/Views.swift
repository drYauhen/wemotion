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
    }
}

struct EditorView: View {
    @EnvironmentObject var model: AppModel
    @State private var showInspector = true

    var body: some View {
        NavigationSplitView {
            LayerList()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            VStack(spacing: 0) {
                if model.mode == .video { VideoPane() } else { PreviewCanvas() }
                Divider()
                if model.mode == .animate { TimelineBar(); Divider() }
                TimelineStrip()
                Divider()
                RenderBar()
            }
            .inspector(isPresented: $showInspector) {
                Inspector()
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 460)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.showLibrary() } label: { Label("Projects", systemImage: "square.grid.2x2") }
                    .help("Back to all projects")
            }
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $model.mode) {
                    ForEach(AppModel.Mode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
                .help("Edit: composition at rest · Animate: live preview · Video: smooth preview render")
            }
            ToolbarItemGroup {
                if model.projectDir == nil {
                    Button { model.save() } label: { Label("Save", systemImage: "square.and.arrow.down") }
                }
                Button { model.render() } label: {
                    Label(model.rendering ? "Stop" : "Render", systemImage: model.rendering ? "stop.fill" : "film")
                }
                Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
            }
        }
        .onChange(of: model.scene) { _, _ in
            if model.mode != .video { model.schedulePreview() }
            model.sceneChanged()
        }
        .onChange(of: model.time) { _, _ in model.schedulePreview() }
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
                    .onMove { from, to in
                        // indices in the reversed list -> in the scene array
                        var rev = Array(model.scene.layers.reversed())
                        rev.move(fromOffsets: from, toOffset: to)
                        model.scene.layers = rev.reversed()
                    }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in model.addImages(urls) }
            .onDeleteCommand { model.deleteSelected() }

            Divider()
            HStack(spacing: 4) {
                Menu {
                    Button("Text") { model.addText() }
                    Button("Image…") { model.chooseImages() }
                    Button("Shape") { model.addShape() }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                Button { model.deleteSelected() } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless).disabled(model.selection == nil)
                Spacer()
                Text("Drop PNGs here").font(.caption).foregroundStyle(.secondary)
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
        .dropDestination(for: URL.self) { urls, _ in model.addImages(urls) } isTargeted: { dropping = $0 }
        .overlay(alignment: .top) {
            if let e = model.engineError ?? model.previewError ?? (model.warnings.isEmpty ? nil : model.warnings.joined(separator: "\n")) {
                Text(e).font(.callout).foregroundStyle(.white).padding(8)
                    .background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8).textSelection(.enabled)
            }
        }
        .overlay(alignment: .bottomLeading) {
            Text(model.mode == .edit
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
            Slider(value: $model.time, in: 0...max(model.scene.duration, 0.01))
            Text("\(fmt(model.time)) / \(fmt(model.scene.duration)) s").monospacedDigit().frame(width: 100, alignment: .trailing)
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
