import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Growing figures: the settings of the way in, out and transition "shapes" (motion/shapes.py)

struct ShapeInfo: Identifiable, Equatable {
    var name: String, path: String, own: Bool
    var takesColor = true         // else it is a drawing with colors of its own
    var outlines: [[Double]]      // each x, y, x, y, … from 0 to 1
    var id: String { name }

    static func parse(_ v: Any?) -> [ShapeInfo] {
        (JSONValue(any: v).array ?? []).compactMap(\.object).map { o in
            ShapeInfo(name: o["name"]?.string ?? "?", path: o["path"]?.string ?? "", own: o["own"] == .bool(true), takesColor: o["color"] != .bool(false),
                      outlines: (o["outlines"]?.array ?? []).map { ($0.array ?? []).compactMap(\.double) })
        }
    }
}

/// Which figures are chosen, as the file has it.
enum ShapeChoice {
    static func names(_ d: Dict) -> [String] {
        let n = d["figures"]?.array?.compactMap(\.string) ?? d["figures"]?.string.map { [$0] } ?? []
        return n.isEmpty ? ["star"] : n
    }

    /// A click takes a figure in or out; one always stays.
    static func toggle(_ d: inout Dict, _ name: String) {
        var n = names(d)
        if let i = n.firstIndex(of: name) { if n.count > 1 { n.remove(at: i) } } else { n.append(name) }
        d["figures"] = .array(n.map { .string($0) })
    }

    static func add(_ d: inout Dict, _ more: [String]) {
        let n = names(d); d["figures"] = .array((n + more.filter { !n.contains($0) }).map { .string($0) })
    }

    /// Another map of the same figures.
    static func shuffle(_ d: inout Dict) { d["seed"] = .number(((d["seed"]?.double ?? 1).rounded()).truncatingRemainder(dividingBy: 9999) + 1) }
}

@MainActor
final class ShapeCatalog: ObservableObject {
    static let shared = ShapeCatalog()
    @Published var shapes: [ShapeInfo] = []
    @Published var dir: String?
    private var loading = false

    func load(_ model: AppModel, force: Bool = false) {
        guard force || (shapes.isEmpty && !loading) else { return }
        loading = true
        Task { @MainActor in
            defer { loading = false }
            guard let r = try? await model.server.call(["cmd": "shapes"]) else { return }
            shapes = ShapeInfo.parse(r["shapes"]); dir = r["dir"] as? String
        }
    }

    /// Copies files into the library; gives the names they have there.
    func add(_ urls: [URL], _ model: AppModel) async -> [String] {
        do {
            let r = try await model.server.call(["cmd": "add_shapes", "paths": urls.map(\.path)])
            shapes = ShapeInfo.parse(r["shapes"]); dir = r["dir"] as? String; return r["added"] as? [String] ?? []
        } catch { model.alert("Couldn't add the figure", error.localizedDescription); load(model, force: true); return [] }
    }

    /// Asks for files and copies them into the library.
    func pick(_ model: AppModel, _ then: @escaping ([String]) -> Void) {
        let p = NSOpenPanel(); p.allowedContentTypes = [.svg, .png]; p.allowsMultipleSelection = true
        p.message = "Figures for the library: SVG or PNG with a transparent background, or dark on white"
        guard p.runModal() == .OK else { return }
        let urls = p.urls
        Task { let names = await add(urls, model); if !names.isEmpty { then(names) } }
    }

    func remove(_ s: ShapeInfo, _ model: AppModel) {
        guard s.own else { return }
        do { try FileManager.default.trashItem(at: URL(fileURLWithPath: s.path), resultingItemURL: nil); load(model, force: true) }
        catch { model.alert("Couldn't move to Trash", error.localizedDescription) }
    }
}

struct FigureOutline: Shape {
    let outlines: [[Double]]
    func path(in r: CGRect) -> Path {
        var p = Path(); let k = min(r.width, r.height), x0 = r.midX - k / 2, y0 = r.midY - k / 2
        for o in outlines where o.count >= 6 {
            p.addLines(stride(from: 0, to: o.count - 1, by: 2).map { CGPoint(x: x0 + o[$0] * k, y: y0 + o[$0 + 1] * k) }); p.closeSubpath()
        }
        return p
    }
}

struct ShapesParams: View {
    let info: PresetInfo
    @Binding var params: Dict
    @EnvironmentObject var model: AppModel
    @ObservedObject private var catalog = ShapeCatalog.shared

    private var chosen: [String] { ShapeChoice.names(params) }
    private var count: Double { params["count"]?.double ?? def("count") }
    private var begin: String { params["begin"]?.string ?? "at_random" }
    private func def(_ k: String) -> Double { info.params.first { $0.key == k }?.value.double ?? 0 }
    private func num(_ label: String, _ k: String) -> some View { NumField(label: label, value: $params.num(k, def(k))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Figures"); Spacer()
                Button("Add…") { catalog.pick(model) { ShapeChoice.add(&params, $0) } }.help("Your own SVG or PNG: what is not transparent becomes the figure")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 4)], spacing: 4) {
                ForEach(catalog.shapes) { s in
                    FigureTile(shape: s, on: chosen.contains(s.name)) { ShapeChoice.toggle(&params, s.name) }
                        .contextMenu { Button("Only This One") { params["figures"] = .array([.string(s.name)]) }; OwnFigureButtons(shape: s) }
                }
            }
            ForEach(chosen.filter { n in !catalog.shapes.isEmpty && !catalog.shapes.contains { $0.name == n } }, id: \.self) { n in
                HStack {
                    Text("“\(n)” is not in the library").font(.caption).foregroundStyle(.orange); Spacer()
                    if chosen.count > 1 { Button("Remove") { ShapeChoice.toggle(&params, n) }.controlSize(.small) }
                }
            }
        }
        .onAppear { catalog.load(model) }
        LabeledContent("How many") {
            HStack {
                TextField("", value: $params.num("count", def("count")), format: .number.precision(.fractionLength(0))).multilineTextAlignment(.trailing).frame(width: 60)
                Stepper("", value: $params.num("count", def("count")), in: 1...200).labelsHidden()
            }
        }
        if count > 1 {
            LabeledContent("Places") {
                Button { ShapeChoice.shuffle(&params) } label: { Label("Shuffle", systemImage: "shuffle") }.help("Another arrangement of the same figures")
            }
            Picker("Begin", selection: $params.str("begin", "at_random")) {
                ForEach(info.choices["begin"] ?? [], id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) }
            }
            num("Last one later, 0–0.8", "spread")
            num("Turned by up to, °", "turn")
        }
        if count <= 1 || begin == "from_center" { num("Center X, 0–1", "x"); num("Center Y, 0–1", "y") }
        num("Size at first", "size")
        num("Paper rim, px", "rim")
        if (params["rim"]?.double ?? 0) > 0 { ColorPicker("Paper", selection: $params.color("paper", "#F4EFE4")) }
    }
}

/// A figure of the library to click on.
struct FigureTile: View {
    let shape: ShapeInfo, on: Bool, act: () -> Void

    var body: some View {
        Button(action: act) {
            FigureOutline(outlines: shape.outlines).fill(on ? Color.white : Color.primary.opacity(0.75), style: FillStyle(eoFill: true))
                .padding(5).frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(shape.name).accessibilityLabel(shape.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// In the menu of a figure that the user has put into the library.
struct OwnFigureButtons: View {
    let shape: ShapeInfo
    @EnvironmentObject var model: AppModel

    var body: some View {
        if shape.own {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: shape.path)]) }
            Button("Move to Trash", role: .destructive) { ShapeCatalog.shared.remove(shape, model) }
        }
    }
}
