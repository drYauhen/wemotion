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
                    if p.runModal() == .OK, let u = p.url {
                        if d["place"] != nil, let i = model.selectedIndex { model.fillPlace([i], with: u) }
                        else { d["src"] = .string(u.path); d["from"] = nil; d["to"] = nil; d["crop"] = nil }
                    }
                }
            }
            NumField(label: d["crop"] == nil ? "Width, px" : "Whole clip width, px", value: $d.num("width", 500))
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
            if d["type"]?.string == "video" { ClipPartRow(d: $d) }
            Toggle("Cut out of paper", isOn: $d.has("cutout") { .object(["mask": .string("auto"), "edge": .string("scissors")]) })
            if d["cutout"] != nil {
                if FigureSheet.windows(d).isEmpty { Picker("Outline", selection: Binding(get: { mask }, set: { v in
                    if v == "points", (d["cutout"]?.object?["points"]?.array ?? []).count < 3, let id = model.selection {
                        model.editOutline(id)
                    } else { c.wrappedValue["mask"] = .string(v) }
                })) {
                    Text("main figure").tag("auto"); Text("my points").tag("points"); Text("whole picture").tag("full")
                }
                .help("Main figure: found automatically, in a video in every frame. My points: an outline you drag in Edit mode.") }
                if model.findingOutline { ProgressView("Finding the figure…").controlSize(.small) }
                if mask == "points", FigureSheet.windows(d).isEmpty {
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

/// Which part of the clip the layer shows: all of it, or a frame around one figure.
struct ClipPartRow: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var open = false
    @State private var before: CGRect?

    var body: some View {
        let part = ClipPart.rect(d["crop"])
        LabeledContent("Part of the clip") {
            HStack {
                Text(part == nil ? "all of it" : "one figure").foregroundStyle(.secondary)
                Button(part == nil ? "Choose…" : "Change…") { before = part; open = true }
                    .popover(isPresented: $open, arrowEdge: .leading) { ClipPartEditor(d: $d).environmentObject(model) }
            }
        }
        .help("One clip can hold several figures. Put it in several places and choose another figure in each: the cutout and the poses look only inside the frame, the file stays one.")
        .onChange(of: open) { _, now in
            // another figure has poses of its own; a frame that was only trimmed keeps the chosen ones
            guard !now, !ClipPart.sameFigure(before, ClipPart.rect(d["crop"])),
                  let n = d["pose_beats"]?.object?["frames"]?.array?.count, n > 0, let id = model.selection else { return }
            model.findPoses(id, count: n)
        }
    }
}

enum ClipPart {
    /// `crop` of a video layer as fractions of the clip; nil = the whole clip.
    static func rect(_ v: JSONValue?) -> CGRect? {
        guard let a = v?.array?.compactMap(\.double), a.count == 4 else { return nil }
        return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
    }
    static func value(_ r: CGRect) -> JSONValue {
        .array([r.minX, r.minY, r.width, r.height].map { .number((Double($0) * 10000).rounded() / 10000) })
    }
    static func sameFigure(_ a: CGRect?, _ b: CGRect?) -> Bool {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1), a = a ?? whole, b = b ?? whole, c = a.intersection(b)
        guard !c.isNull else { return false }
        let both = c.width * c.height
        return both > 0.5 * (a.width * a.height + b.width * b.height - both)
    }
    static let least = 0.04

    /// The frame moved by (dx, dy); it stays inside the clip.
    static func moved(_ r: CGRect, _ dx: Double, _ dy: Double) -> CGRect {
        CGRect(x: min(max(r.minX + dx, 0), 1 - r.width), y: min(max(r.minY + dy, 0), 1 - r.height), width: r.width, height: r.height)
    }
    /// One corner of the frame (0 or 1 across and down) put at p; the opposite corner stays.
    static func corner(_ r: CGRect, _ cx: Int, _ cy: Int, at p: CGPoint) -> CGRect {
        let x = cx == 0 ? min(max(p.x, 0), r.maxX - least) : max(min(p.x, 1), r.minX + least)
        let y = cy == 0 ? min(max(p.y, 0), r.maxY - least) : max(min(p.y, 1), r.minY + least)
        let ax = cx == 0 ? r.maxX : r.minX, ay = cy == 0 ? r.maxY : r.minY
        return CGRect(x: min(x, ax), y: min(y, ay), width: abs(ax - x), height: abs(ay - y))
    }
}

/// The clip's whole frame: click a figure that was found, or draw and drag the frame by hand.
struct ClipPartEditor: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var image: NSImage?
    @State private var figures: [CGRect] = []
    @State private var looking = true
    @State private var failed = false
    @State private var t = 0.0
    @State private var from = 0.0
    @State private var to = 1.0
    @State private var frame: CGRect?          // while it is dragged; the layer changes when the mouse is let go
    @State private var origin: CGRect?

    var body: some View {
        let s = image?.size ?? CGSize(width: 16, height: 9)
        let k = min(640 / s.width, 460 / s.height), w = s.width * k, h = s.height * k
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if let image { Image(nsImage: image).resizable() } else { Color.black.opacity(0.2) }
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4).onChanged { v in   // a new frame drawn on the empty place
                        let a = v.startLocation, b = v.location
                        let x0 = max(min(a.x, b.x) / w, 0), y0 = max(min(a.y, b.y) / h, 0), x1 = min(max(a.x, b.x) / w, 1), y1 = min(max(a.y, b.y) / h, 1)
                        frame = CGRect(x: x0, y: y0, width: max(x1 - x0, 0), height: max(y1 - y0, 0))
                    }.onEnded { _ in
                        if let f = frame, f.width >= ClipPart.least, f.height >= ClipPart.least { store(f) } else { frame = nil }
                    })
                ForEach(figures.indices, id: \.self) { i in
                    let r = figures[i]
                    if !ClipPart.sameFigure(r, shown) || shown == nil {
                        RoundedRectangle(cornerRadius: 4).stroke(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .shadow(color: .black.opacity(0.6), radius: 1)
                            .background(Color.white.opacity(0.001)).contentShape(Rectangle())
                            .overlay(alignment: .top) { Text("\(i + 1)").font(.caption.bold()).padding(.horizontal, 6).background(.white, in: Capsule()).foregroundStyle(.black).padding(4) }
                            .frame(width: r.width * w, height: r.height * h).offset(x: r.minX * w, y: r.minY * h)
                            .onTapGesture { store(r) }
                            .help("Take figure \(i + 1)")
                    }
                }
                if let r = shown {
                    Path { p in p.addRect(CGRect(x: 0, y: 0, width: w, height: h)); p.addRect(CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h)) }
                        .fill(.black.opacity(0.45), style: FillStyle(eoFill: true)).allowsHitTesting(false)
                    Rectangle().stroke(Color.accentColor, lineWidth: 2).contentShape(Rectangle())
                        .frame(width: r.width * w, height: r.height * h).offset(x: r.minX * w, y: r.minY * h)
                        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("clip")).onChanged { v in
                            let o = origin ?? r; origin = o
                            frame = ClipPart.moved(o, v.translation.width / w, v.translation.height / h)
                        }.onEnded { _ in done() })
                    ForEach(0..<4, id: \.self) { c in
                        let cx = c % 2, cy = c / 2
                        Circle().fill(.white).overlay(Circle().stroke(Color.accentColor, lineWidth: 2)).frame(width: 11, height: 11)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                            .offset(x: (cx == 0 ? r.minX : r.maxX) * w - 11, y: (cy == 0 ? r.minY : r.maxY) * h - 11)
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("clip")).onChanged { v in
                                let o = origin ?? r; origin = o
                                frame = ClipPart.corner(o, cx, cy, at: CGPoint(x: v.location.x / w, y: v.location.y / h))
                            }.onEnded { _ in done() })
                    }
                }
            }
            .frame(width: w, height: h, alignment: .topLeading).coordinateSpace(name: "clip")
            Slider(value: $t, in: from...max(to, from + 0.1)) { Text("Moment") }
                .labelsHidden().help("Look through the clip: a jump or a raised hand must stay inside the frame")
            HStack {
                if looking { ProgressView().controlSize(.small); Text("Looking for the figures…").foregroundStyle(.secondary) }
                else { Text(hint).foregroundStyle(.secondary) }
                Spacer()
                Button("Whole Clip") { frame = nil; d["crop"] = nil }.disabled(shown == nil)
            }
            .font(.caption)
        }
        .padding(14)
        .task { await look() }
        .task(id: Int(t * 12)) {
            try? await Task.sleep(for: .milliseconds(60))
            if !Task.isCancelled, let r = try? await ask(find: false), !Task.isCancelled { show(r) }
        }
    }

    private var shown: CGRect? { frame ?? ClipPart.rect(d["crop"]) }
    private var hint: String {
        failed ? "The clip can't be read." :
            figures.count > 1 ? "\(figures.count) figures found. Click one, or draw a frame yourself." : "Draw a frame around the figure, with room for its moves."
    }
    private func store(_ r: CGRect) { d["crop"] = ClipPart.value(r); frame = nil }
    private func done() { if let f = frame { store(f) }; origin = nil }

    private func ask(find: Bool) async throws -> [String: Any] {
        let p = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-clip-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: p) }
        var req: [String: Any] = ["cmd": "clip_part", "layer": JSONValue.object(d).any, "base": model.assetBase?.path ?? model.root.path]
        if find { req["find"] = true } else { req["path"] = p.path; req["t"] = t }
        var r = try await model.server.call(req)
        if !find, let data = try? Data(contentsOf: p) { r["image"] = NSImage(data: data) }
        return r
    }

    private func show(_ r: [String: Any]) {
        if let im = r["image"] as? NSImage { image = im }
        if let a = (r["from"] as? NSNumber)?.doubleValue, let b = (r["to"] as? NSNumber)?.doubleValue { from = a; to = b; if t < a { t = a } }
    }

    private func look() async {
        do {
            show(try await ask(find: false))
            let r = try await ask(find: true)
            figures = (r["figures"] as? [Any] ?? []).compactMap { ClipPart.rect(JSONValue(any: $0)) }
        } catch { failed = image == nil }
        looking = false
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
            if FigureSheet.windows(d).isEmpty { PoseRhythm(d: $d) }   // else it stands with the poses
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
           let c = model.scene.layers[i].d["cutout"]?.object, c["mask"]?.string == "points", FigureSheet.windows(model.scene.layers[i].d).isEmpty,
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
