import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var showInspector = true

    var body: some View {
        NavigationSplitView {
            LayerList()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            VStack(spacing: 0) {
                PreviewCanvas()
                Divider()
                TimelineBar()
                Divider()
                RenderBar()
            }
            .inspector(isPresented: $showInspector) {
                Inspector()
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 460)
            }
        }
        .navigationTitle(model.title)
        .toolbar {
            ToolbarItemGroup {
                Button { model.open() } label: { Label("Открыть", systemImage: "folder") }
                Button { model.save() } label: { Label("Сохранить", systemImage: "square.and.arrow.down") }
                Button { model.render() } label: {
                    Label(model.rendering ? "Стоп" : "Рендер", systemImage: model.rendering ? "stop.fill" : "film")
                }
                Button { showInspector.toggle() } label: { Label("Свойства", systemImage: "sidebar.right") }
            }
        }
        .onChange(of: model.scene) { _, _ in model.schedulePreview() }
        .onChange(of: model.time) { _, _ in model.schedulePreview() }
    }
}

// MARK: - Список слоёв

struct LayerList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $model.selection) {
                Section {
                    Button { model.selection = nil } label: {
                        Label("Холст \(Int(model.scene.width))×\(Int(model.scene.height)), \(fmt(model.scene.duration)) с",
                              systemImage: "rectangle.dashed")
                            .foregroundStyle(model.selection == nil ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                }
                Section("Слои — сверху передний план") {
                    // показываем в обратном порядке: верх списка рисуется поверх остальных
                    ForEach(model.scene.layers.reversed()) { layer in
                        Label(layer.title, systemImage: layer.icon)
                            .lineLimit(1)
                            .tag(layer.id)
                            .contextMenu {
                                Button("Дублировать") { model.selection = layer.id; model.duplicateSelected() }
                                Button("Удалить", role: .destructive) { model.selection = layer.id; model.deleteSelected() }
                            }
                    }
                    .onMove { from, to in
                        // индексы в перевёрнутом списке -> в массиве сцены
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
                    Button("Текст") { model.addText() }
                    Button("Картинка…") { model.chooseImages() }
                    Button("Фигура") { model.addShape() }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                Button { model.deleteSelected() } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless).disabled(model.selection == nil)
                Spacer()
                Text("PNG можно бросить сюда").font(.caption).foregroundStyle(.secondary)
            }
            .padding(8)
        }
    }
}

// MARK: - Превью

struct PreviewCanvas: View {
    @EnvironmentObject var model: AppModel
    @State private var dropping = false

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
            }
            .frame(width: w, height: h)
            .clipped()
            .overlay(Rectangle().stroke(dropping ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: dropping ? 3 : 1))
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { v in model.dragSelected(by: CGSize(width: v.translation.width / k, height: v.translation.height / k)) }
                    .onEnded { _ in model.endDrag() }
            )
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .dropDestination(for: URL.self) { urls, _ in model.addImages(urls) } isTargeted: { dropping = $0 }
        .overlay(alignment: .top) {
            if let e = model.engineError ?? model.previewError {
                Text(e).font(.callout).foregroundStyle(.white).padding(8)
                    .background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8).textSelection(.enabled)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if model.selection != nil {
                Text("Тяни мышью, чтобы двигать выбранный слой").font(.caption).foregroundStyle(.secondary).padding(8)
            }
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

// MARK: - Время

struct TimelineBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.playing ? "pause.fill" : "play.fill").frame(width: 16)
            }
            Slider(value: $model.time, in: 0...max(model.scene.duration, 0.01))
            Text("\(fmt(model.time)) / \(fmt(model.scene.duration)) с").monospacedDigit().frame(width: 100, alignment: .trailing)
            Toggle("Фон", isOn: $model.showBackground).toggleStyle(.checkbox)
                .help("Показать превью на цвете preview_bg вместо шахматки прозрачности")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

// MARK: - Рендер

struct RenderBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Button { model.chooseOutputDir() } label: {
                Label(model.outputDir.lastPathComponent, systemImage: "folder")
            }
            .help(model.outputDir.path)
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
            Button("В Finder") { model.revealOutputs() }
            Button(model.rendering ? "Стоп" : "Рендер") { model.render() }
                .keyboardShortcut("r")
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
