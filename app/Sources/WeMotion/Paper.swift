import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

// Paper cutouts, video layers and pictures in pieces: the settings of motion/paper.py and motion/video.py.

enum VideoFile {
    static func isVideo(_ u: URL) -> Bool { UTType(filenameExtension: u.pathExtension)?.conforms(to: .movie) == true }

    /// Upright pixel size and length of a clip. Read on a background thread; the caller waits a moment for the header.
    static func info(_ u: URL) -> (size: CGSize, duration: Double)? {
        final class Box: @unchecked Sendable { var v: (CGSize, Double)? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        Task.detached {
            let asset = AVURLAsset(url: u)
            if let tr = try? await asset.loadTracks(withMediaType: .video).first,
               let (s, m) = try? await tr.load(.naturalSize, .preferredTransform), let d = try? await asset.load(.duration) {
                let r = CGRect(origin: .zero, size: s).applying(m)
                box.v = (CGSize(width: abs(r.width), height: abs(r.height)), d.seconds)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return box.v
    }
}

extension AppModel {
    func chooseVideos() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie]; p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        addImages(p.urls)
    }

    /// Asks the engine for the figure's outline and switches the cutout to points that can be dragged.
    func editOutline(_ id: Layer.ID) {
        guard let layer = scene.layers.first(where: { $0.id == id }) else { return }
        findingOutline = true
        let req: [String: Any] = ["cmd": "outline", "layer": JSONValue.object(layer.d).any, "base": assetBase?.path ?? root.path]
        Task {
            defer { findingOutline = false }
            var points = JSONValue.array([[0.1, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9]].map { .array($0.map { .number($0) }) })
            do {
                let r = try await server.call(req)
                if let p = JSONValue(any: r["points"]).array, p.count >= 3 { points = .array(p) }
            } catch { alert("No figure found", "Drag the four points and add more to draw the outline yourself.") }
            guard let i = scene.layers.firstIndex(where: { $0.id == id }) else { return }
            var c = scene.layers[i].d["cutout"]?.object ?? [:]
            c["mask"] = .string("points"); c["points"] = points
            scene.layers[i].d["cutout"] = .object(c)
            if mode != .edit { mode = .edit }
        }
    }
}

// MARK: - Inspector sections

struct SliderField: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var help = ""

    var body: some View {
        LabeledContent(label) {
            HStack {
                Slider(value: $value, in: range).frame(minWidth: 90)
                TextField("", value: $value, format: .number.precision(.fractionLength(0...2)))
                    .multilineTextAlignment(.trailing).frame(width: 52)
            }
        }
        .help(help)
    }
}

struct VideoSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Video") {
            HStack {
                Text(d["src"]?.string ?? "—").lineLimit(2).truncationMode(.middle).font(.caption)
                Spacer()
                Button("Replace…") {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.movie]
                    if p.runModal() == .OK, let u = p.url { d["src"] = .string(u.path); d["from"] = nil; d["to"] = nil }
                }
            }
            NumField(label: "Width, px", value: $d.num("width", 500))
            NumField(label: "From, s", value: $d.num("from", 0)).help("Where in the clip it starts")
            LabeledContent("To, s") {
                TextField("", text: Binding(
                    get: { d["to"]?.double.map { String(format: "%g", $0) } ?? "" },
                    set: { d["to"] = Double($0.replacingOccurrences(of: ",", with: ".")).map { .number($0) } }), prompt: Text("end of the clip"))
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 130)
            }
            SliderField(label: "Speed", value: $d.num("speed", 1), range: 0.1...3)
            Picker("At the end", selection: $d.str("end", "loop")) {
                Text("start again").tag("loop"); Text("play back and forth").tag("bounce")
                Text("hold the last frame").tag("hold"); Text("disappear").tag("hide")
            }
            Text("The file is not copied into the project. Its sound is not used.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct CutoutSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let c = $d.obj("cutout")
        let edge = d["cutout"]?.object?["edge"]?.string ?? "scissors"
        let mask = d["cutout"]?.object?["mask"]?.string ?? "auto"
        Section("Cut Out") {
            Toggle("Cut out of paper", isOn: $d.has("cutout") { .object(["mask": .string("auto"), "edge": .string("scissors")]) })
            if d["cutout"] != nil {
                Picker("Outline", selection: Binding(get: { mask }, set: { v in
                    if v == "points", (d["cutout"]?.object?["points"]?.array ?? []).count < 3, let id = model.selection {
                        model.editOutline(id)
                    } else { c.wrappedValue["mask"] = .string(v) }
                })) {
                    Text("main figure").tag("auto"); Text("my points").tag("points"); Text("whole picture").tag("full")
                }
                .help("Main figure: found automatically, in a video in every frame. My points: an outline you drag in Edit mode.")
                if model.findingOutline { ProgressView("Finding the figure…").controlSize(.small) }
                if mask == "points" {
                    Text("Drag the points in Edit mode. Click a small dot to add a point, right-click a point to remove it.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Start Again from the Main Figure") { if let id = model.selection { model.editOutline(id) } }
                }
                Picker("Edge", selection: c.str("edge", "scissors")) {
                    Text("scissors").tag("scissors"); Text("torn").tag("torn"); Text("partly torn").tag("mixed"); Text("clean, no paper").tag("clean")
                }
                if edge != "clean" {
                    SliderField(label: "White rim, px", value: c.num("rim", 12), range: 0...40)
                    if edge != "torn" { SliderField(label: "Snip length", value: c.num("snip", 9), range: 1...40, help: "Longer straight snips look rougher") }
                    if edge != "scissors" { SliderField(label: "Raggedness", value: c.num("rough", 1), range: 0...3) }
                    if edge == "mixed" {
                        Picker("Torn side", selection: c.str("torn_side", "bottom")) {
                            ForEach(["top", "bottom", "left", "right"], id: \.self) { Text($0).tag($0) }
                        }
                        SliderField(label: "Torn part", value: c.num("torn_part", 0.5), range: 0...1)
                    }
                    ColorPicker("Paper", selection: c.color("paper", "#F7F1E2"), supportsOpacity: false)
                    NumField(label: "Seed", value: c.num("seed", 1)).help("Another number cuts it a little differently")
                }
            }
        }
    }
}

struct PiecesSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let p = $d.obj("pieces")
        Section("Pieces") {
            Menu("Ready-made") {
                Button("Burst away, like a mosaic") {
                    d["pieces"] = pieces(["count": 34, "style": "mosaic", "rim": 3])
                    let at = max(((model.scene.duration - 2.2) * 100).rounded() / 100, 0)
                    d["out"] = .object(["preset": .string("shatter"), "at": .number(at)])
                }
                Button("Fly together into the picture") {
                    d["pieces"] = pieces(["count": 26, "style": "torn", "rim": 7])
                    d["in"] = .object(["preset": .string("paper_fall"), "duration": .number(0.7), "stagger": .number(0.08),
                                       "order": .string("random"), "params": .object(["from": .string("around"), "distance": .number(1300)])])
                }
                Button("Torn photo, put back by hand") {
                    d["pieces"] = pieces(["count": 11, "style": "torn", "rim": 8, "border": 30, "loose": 1])
                    d["in"] = .object(["preset": .string("put_back"), "delay": .number(0.5), "stagger": .number(0.4)])
                    d["poses"] = .number(12)
                }
            }
            .help("Sets the pieces and the In or Out animation. Everything can be changed afterwards.")
            Toggle("Torn into pieces", isOn: $d.has("pieces") { .object(["count": .number(26), "style": .string("torn")]) })
            if d["pieces"] != nil {
                SliderField(label: "How many", value: Binding(get: { p.num("count", 26).wrappedValue }, set: { p.num("count", 26).wrappedValue = $0.rounded() }), range: 2...80)
                Picker("Cut", selection: p.str("style", "torn")) { Text("torn by hand").tag("torn"); Text("mosaic, straight").tag("mosaic") }
                SliderField(label: "White rim, px", value: p.num("rim", 7), range: 0...30)
                SliderField(label: "Badly fitted", value: p.num("loose", 0), range: 0...3, help: "How far off the pieces lie from their exact place")
                NumField(label: "Photo border, px", value: p.num("border", 0))
                Toggle("Tears stay visible at rest", isOn: Binding(get: { p.wrappedValue["seams"] == .bool(true) },
                                                                  set: { p.wrappedValue["seams"] = $0 ? .bool(true) : nil }))
                NumField(label: "Seed", value: p.num("seed", 1))
                Text("In and Out below move every piece on its own. Slices are not used while this is on.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func pieces(_ v: [String: Any]) -> JSONValue { .object(v.mapValues { JSONValue(any: $0) }) }
}

/// The shadow a piece of paper throws, and the cutout-film look (12 poses a second).
struct PaperMotionSection: View {
    @Binding var d: Dict

    private var isPaper: Bool { d["cutout"] != nil || d["pieces"] != nil }
    private var kind: Binding<String> {
        Binding(
            get: {
                if let o = d["ground_shadow"]?.object { return o["after"]?.string ?? "keep" }
                return d["ground_shadow"] == nil && isPaper ? "keep" : "none"
            },
            set: { v in
                if v == "none" { d["ground_shadow"] = isPaper ? .bool(false) : nil; return }
                var o = d["ground_shadow"]?.object ?? [:]
                o["after"] = .string(v); d["ground_shadow"] = .object(o)
            })
    }

    var body: some View {
        Section("Shadow & Poses") {
            Picker("Shadow below", selection: kind) {
                Text("none").tag("none"); Text("stays, thin").tag("keep"); Text("fades out after landing").tag("fade")
            }
            .help("Soft and far away while the piece is in the air, thin when it lies on the picture. The paper_fall animation sets the height.")
            if kind.wrappedValue != "none" {
                let o = $d.obj("ground_shadow")
                SliderField(label: "Darkness", value: o.num("rest", 0.4), range: 0...1)
                SliderField(label: "In the air", value: o.num("air", 0.46), range: 0...1)
                SliderField(label: "Distance", value: o.num("distance", 1), range: 0...3)
                SliderField(label: "Softness", value: o.num("softness", 1), range: 0.2...3)
            }
            SliderField(label: "Poses per second", value: Binding(
                get: { d["poses"]?.double ?? 0 },
                set: { d["poses"] = $0 < 1 ? nil : .number($0.rounded()) }), range: 0...24,
                help: "0 = smooth. 12 looks like a cutout film shot by hand.")
            if (d["poses"]?.double ?? 0) > 0 {
                SliderField(label: "Hand jitter, px", value: $d.num("jitter", 0), range: 0...12)
            }
        }
    }
}

// MARK: - Outline editing on the canvas

/// Points of a hand-made outline over the preview: drag a point, click a dot between two points to add one.
struct OutlineOverlay: View {
    @EnvironmentObject var model: AppModel
    let k: CGFloat

    var body: some View {
        if let i = model.selectedIndex, i < model.layout.count, let f = model.layout[i].frame,
           let c = model.scene.layers[i].d["cutout"]?.object, c["mask"]?.string == "points",
           let pts = c["points"]?.array?.compactMap({ p -> CGPoint? in
               guard let a = p.array, let x = a[safe: 0]?.double, let y = a[safe: 1]?.double else { return nil }
               return CGPoint(x: x, y: y)
           }), pts.count >= 3 {
            let at = { (p: CGPoint) in CGPoint(x: (f.minX + p.x * f.width) * k, y: (f.minY + p.y * f.height) * k) }
            ZStack(alignment: .topLeading) {
                Path { path in path.addLines(pts.map(at)); path.closeSubpath() }
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])).allowsHitTesting(false)
                ForEach(pts.indices, id: \.self) { n in
                    let a = at(pts[n]), b = at(pts[(n + 1) % pts.count])
                    if hypot(a.x - b.x, a.y - b.y) > 26 {
                        Circle().fill(Color.accentColor.opacity(0.7)).frame(width: 6, height: 6)
                            .frame(width: 14, height: 14).contentShape(Circle())
                            .offset(x: (a.x + b.x) / 2 - 7, y: (a.y + b.y) / 2 - 7)
                            .onTapGesture {
                                var p = pts
                                p.insert(CGPoint(x: (pts[n].x + pts[(n + 1) % pts.count].x) / 2, y: (pts[n].y + pts[(n + 1) % pts.count].y) / 2), at: n + 1)
                                store(p, i)
                            }
                            .help("Add a point here")
                    }
                }
                ForEach(pts.indices, id: \.self) { n in
                    let a = at(pts[n])
                    Circle().fill(.white).overlay(Circle().stroke(Color.accentColor, lineWidth: 2)).frame(width: 10, height: 10)
                        .frame(width: 18, height: 18).contentShape(Circle())
                        .offset(x: a.x - 9, y: a.y - 9)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { v in
                            var p = pts
                            p[n] = CGPoint(x: ((v.location.x / k - f.minX) / f.width).clamped(0, 1), y: ((v.location.y / k - f.minY) / f.height).clamped(0, 1))
                            store(p, i)
                        })
                        .contextMenu { Button("Remove Point", role: .destructive) { if pts.count > 3 { var p = pts; p.remove(at: n); store(p, i) } } }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func store(_ p: [CGPoint], _ i: Int) {
        guard var c = model.scene.layers[safe: i]?.d["cutout"]?.object else { return }
        c["points"] = .array(p.map { .array([.number((Double($0.x) * 10000).rounded() / 10000), .number((Double($0.y) * 10000).rounded() / 10000)]) })
        model.scene.layers[i].d["cutout"] = .object(c)
    }
}
