import SwiftUI
import AppKit

// Named points on a figure: a hand, a heel, a microphone (motion/points.py). An effect that needs a place can start there.

/// The `points` of a layer: a name with one place [x, y], or with a place for every pose [{pose, at}]. Places are fractions of the whole file.
enum FigurePoints {
    static let sides = ["left", "right", "top", "bottom", "middle"]     // there by themselves
    static let kinds = ["image", "video", "svg"]

    static func names(_ d: Dict) -> [String] { (d["points"]?.object ?? [:]).keys.sorted() }

    private static func pair(_ v: JSONValue?) -> CGPoint? {
        guard let a = v?.array, a.count == 2, let x = a[0].double, let y = a[1].double else { return nil }
        return CGPoint(x: x, y: y)
    }
    private static func value(_ p: CGPoint) -> JSONValue { .array([p.x, p.y].map { .number((Double($0) * 10000).rounded() / 10000) }) }

    /// Whether the point was put anywhere at all; a new one is only a name.
    static func placed(_ v: JSONValue?) -> Bool { v?.array?.isEmpty == false }

    static func same(_ a: JSONValue?, _ b: JSONValue?) -> Bool {
        let n = { (v: JSONValue?) in v?.array?.compactMap(\.double) ?? v?.double.map { [$0] } ?? [] }
        let x = n(a), y = n(b); return x.count == y.count && !x.isEmpty && zip(x, y).allSatisfy { abs($0 - $1) < 0.002 }
    }

    /// Where the point was put in this pose (nil = a layer without poses); nil: nowhere yet.
    static func place(_ v: JSONValue?, _ pose: JSONValue?) -> CGPoint? {
        if let p = pair(v) {
            guard let w = pose?.array?.compactMap(\.double), w.count == 4 else { return p }
            return CGRect(x: w[0], y: w[1], width: w[2], height: w[3]).contains(p) ? p : nil
        }
        let marks = v?.array?.compactMap(\.object) ?? []
        return pair((pose == nil ? marks.first : marks.first { same($0["pose"], pose) })?["at"])
    }

    /// The point with a new place in this pose. What was one place for all poses stays in the others.
    static func put(_ v: JSONValue?, _ at: CGPoint, _ pose: JSONValue?, of poses: [JSONValue]) -> JSONValue {
        guard let pose else { return value(at) }
        var marks = pair(v) == nil ? v?.array?.compactMap(\.object) ?? []
            : poses.compactMap { p in place(v, p).map { ["pose": p, "at": value($0)] } }
        marks.removeAll { same($0["pose"], pose) }
        return .array((marks + [["pose": pose, "at": value(at)]]).map { .object($0) })
    }

    /// A new name, also where the layer's own effects use it. to = nil: the point is removed.
    static func rename(_ d: inout Dict, _ from: String, to: String?, settings: (String) -> [String]) {
        var o = d["points"]?.object ?? [:]; let v = o.removeValue(forKey: from)
        if let to { o[to] = v }
        d["points"] = o.isEmpty ? nil : .object(o)
        guard let to, let fx = d["effects"]?.array else { return }
        d["effects"] = .array(fx.map { e in
            guard var e = e.object else { return e }
            for k in settings(e["effect"]?.string ?? "") where e[k] == .string(from) { e[k] = .string(to) }
            return .object(e)
        })
    }
}

struct PosePicture: Identifiable { let id: Int; let pose: JSONValue?; let image: NSImage; let box: CGRect }

extension AppModel {
    /// Every pose of a layer as a picture to mark points on.
    func pointPictures(_ layer: Dict) async throws -> [PosePicture] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-points-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = try await server.call(["cmd": "points", "layer": JSONValue.object(layer).any, "base": assetBase?.path ?? root.path, "dir": dir.path])
        return (r["pictures"] as? [[String: Any]] ?? []).enumerated().compactMap { i, o in
            guard let b = (o["box"] as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), b.count == 4, let f = o["path"] as? String,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: f)), let im = NSImage(data: data) else { return nil }
            return .init(id: i, pose: o["pose"] is NSNull ? nil : o["pose"].map { JSONValue(any: $0) }, image: im, box: CGRect(x: b[0], y: b[1], width: b[2], height: b[3]))
        }
    }
}

struct PointsFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var open = false

    var body: some View {
        let names = FigurePoints.names(d)
        LabeledContent(names.isEmpty ? "A hand, a heel, a microphone" : names.joined(separator: ", ")) {
            Button("Place Points…") { open = true }
        }
        .help("Places on the figure with names. Effects can start there or turn around them: Sparks, Fly off; Bounce, Moves around.")
        .sheet(isPresented: $open) { PointsEditor(d: $d).environmentObject(model) }
    }
}

/// The figure, pose by pose. A click puts the chosen point there, a drag moves it.
struct PointsEditor: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var catalog = EffectCatalog.shared
    @State private var pictures: [PosePicture] = []
    @State private var pose = 0
    @State var chosen: String?
    @State private var drag: CGPoint?       // the chosen point under the mouse, in fractions of the file
    @State private var failed: String?
    @State private var looking = false

    private var names: [String] { FigurePoints.names(d) }
    private var points: Dict { d["points"]?.object ?? [:] }
    private var now: PosePicture? { pictures[safe: pose] }
    private func color(_ n: String) -> Color { [.orange, .cyan, .pink, .green, .purple, .yellow][(names.firstIndex(of: n) ?? 0) % 6] }

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                list.frame(width: 210)
                VStack(spacing: 8) {
                    canvas.frame(width: 560, height: 520)
                    Text(hint).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            if pictures.count > 1 { strip }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16).frame(width: 816)
        .task {
            catalog.load(model); if chosen == nil { chosen = names.first }
            do { pictures = try await model.pointPictures(d); if pictures.isEmpty { failed = "There is no picture to mark." } }
            catch { failed = error.localizedDescription }
        }
    }

    private var hint: String {
        guard let n = chosen else { return "Add a point, then click its place on the figure." }
        guard let p = now else { return " " }
        if FigurePoints.place(points[n], p.pose) != nil { return pictures.count > 1 ? "Drag “\(n)” or click its place. Every pose has its own." : "Drag “\(n)” or click its place." }
        return FigurePoints.placed(points[n]) ? "“\(n)” is not placed in this pose: it is taken from another one. Click its place." : "Click where “\(n)” is."
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Points").font(.headline)
            ForEach(names, id: \.self) { n in
                let some = FigurePoints.placed(points[n]), here = some && (now == nil || FigurePoints.place(points[n], now?.pose) != nil)
                HStack(spacing: 6) {
                    Circle().fill(here ? color(n) : .clear)
                        .overlay(Circle().strokeBorder(some ? color(n) : .secondary, style: StrokeStyle(lineWidth: 1.5, dash: some ? [] : [2.5, 2])))
                        .frame(width: 10, height: 10)
                    Text(n).lineLimit(1).foregroundStyle(some ? .primary : .tertiary)
                    Spacer()
                    if !some { Text("not placed").font(.caption).foregroundStyle(.secondary) }
                    else if pictures.count > 1 { Text("\(pictures.filter { FigurePoints.place(points[n], $0.pose) != nil }.count) of \(pictures.count)").font(.caption).foregroundStyle(.secondary) }
                    Menu("") {
                        Button("Rename…") { rename(n) }
                        Button("Remove", role: .destructive) { change(n, to: nil) }
                    }
                    .menuStyle(.borderlessButton).frame(width: 18)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(n == chosen ? Color.accentColor.opacity(0.22) : .clear))
                .contentShape(Rectangle()).onTapGesture { chosen = n }
                .help(!some ? "Not placed yet: choose it and click its place" : here ? "Placed in this pose" : "Not placed in this pose, only in others")
            }
            Button("Add Point…") { if let n = ask("Add a Point", "") { var o = points; o[n] = .array([]); d["points"] = .object(o); chosen = n } }
            if ["image", "video"].contains(d["type"]?.string) {
                Button(looking ? "Looking…" : "Find Mouths") {
                    looking = true
                    Task { let p = await model.findMouths(d); looking = false; if !p.isEmpty { d["points"] = .object(points.merging(p) { a, b in FigurePoints.placed(a) ? a : b }); chosen = chosen ?? names.first } }
                }
                .disabled(looking).help("For speech bubbles. In a clip the mouth is followed as it moves; a place put by hand is one for the whole clip")
            }
            Text("Left, right, top, bottom and middle are there by themselves.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var canvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.5))
            if let p = now {
                GeometryReader { g in
                    let k = min(g.size.width / p.image.size.width, g.size.height / p.image.size.height)
                    let w = p.image.size.width * k, h = p.image.size.height * k
                    let at = { (q: CGPoint) in CGPoint(x: (q.x - p.box.minX) / p.box.width * w, y: (q.y - p.box.minY) / p.box.height * h) }
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: p.image).resizable().frame(width: w, height: h)
                        ForEach(names, id: \.self) { n in
                            if let q = n == chosen ? drag ?? FigurePoints.place(points[n], p.pose) : FigurePoints.place(points[n], p.pose) {
                                let c = at(q)
                                Circle().fill(color(n)).overlay(Circle().stroke(.white, lineWidth: n == chosen ? 3 : 1.5)).frame(width: 14, height: 14)
                                    .shadow(radius: 2).position(c)
                                Text(n).font(.caption).padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.6), in: Capsule()).foregroundStyle(.white)
                                    .fixedSize().position(x: c.x, y: c.y - 18)
                            }
                        }
                    }
                    .frame(width: w, height: h).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        if drag == nil, let n = names.first(where: { FigurePoints.place(points[$0], p.pose).map { let c = at($0); return hypot(c.x - v.startLocation.x, c.y - v.startLocation.y) < 12 } ?? false }) { chosen = n }
                        guard chosen != nil else { return }
                        drag = CGPoint(x: p.box.minX + (v.location.x / w).clamped(0, 1) * p.box.width, y: p.box.minY + (v.location.y / h).clamped(0, 1) * p.box.height)
                    }.onEnded { _ in if let n = chosen, let q = drag { put(n, q) }; drag = nil })
                    .position(x: g.size.width / 2, y: g.size.height / 2)
                }
                .padding(8)
            } else if let failed { Text(failed).foregroundStyle(.white) } else { ProgressView() }
        }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(pictures) { p in
                    Button { pose = p.id } label: {
                        VStack(spacing: 2) {
                            Image(nsImage: p.image).resizable().scaledToFit().frame(height: 78).padding(3)
                                .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.id == pose ? Color.accentColor : .clear, lineWidth: 2))
                            HStack(spacing: 3) {
                                Text("\(p.id + 1)").font(.caption2).foregroundStyle(.secondary)
                                ForEach(names.filter { FigurePoints.place(points[$0], p.pose) != nil }, id: \.self) { Circle().fill(color($0)).frame(width: 5, height: 5) }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
        }
    }

    private func put(_ n: String, _ q: CGPoint) {
        var o = points; o[n] = FigurePoints.put(o[n], q, now?.pose, of: pictures.compactMap(\.pose)); d["points"] = .object(o)
    }

    private func ask(_ title: String, _ value: String) -> String? {
        guard let s = model.askText(title, info: "What it is on the figure: hand, heel, microphone. Layers whose points have the same name can share their effects.", value: value)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if Int(s) != nil || names.contains(s) || FigurePoints.sides.contains(s.lowercased()) { model.alert("Another name, please", "It is taken already, or it is only a number."); return nil }
        return s
    }
    private func rename(_ n: String) { if let s = ask("Rename the Point", n) { change(n, to: s) } }
    private func change(_ n: String, to: String?) {
        FigurePoints.rename(&d, n, to: to) { fx in catalog.info(fx)?.params.filter(\.points).map(\.key) ?? [] }
        chosen = to ?? names.first
    }
}
