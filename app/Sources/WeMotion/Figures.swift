import SwiftUI
import AppKit

// Poses from one still picture: a sheet with the same figure in several poses, played one after another (motion/figures.py).

enum FigureSheet {
    /// The poses of an image layer in the order they are played; empty = an ordinary picture.
    static func windows(_ d: Dict) -> [JSONValue] {
        guard d["type"]?.string == "image" else { return [] }
        return (d["figures"]?.array ?? []).filter { ($0.array?.compactMap(\.double).count ?? 0) == 4 }
    }

    enum Act { case earlier, later, again, remove }

    /// The list after an edit of pose i, and the place where that pose (or its copy) stands now; nil = nothing to do.
    static func edited(_ f: [JSONValue], _ i: Int, _ a: Act) -> (list: [JSONValue], at: Int?)? {
        guard f.indices.contains(i) else { return nil }
        var f = f
        switch a {
        case .earlier: guard i > 0 else { return nil }; f.swapAt(i, i - 1); return (f, i - 1)
        case .later: guard i < f.count - 1 else { return nil }; f.swapAt(i, i + 1); return (f, i + 1)
        case .again: f.append(f[i]); return (f, f.count - 1)
        case .remove: guard f.count > 1 else { return nil }; f.remove(at: i); return (f, nil)
        }
    }
}

extension AppModel {
    /// The poses in a picture with small pictures of them: found anew, or the layer's own.
    func figures(of layer: Dict, find: Bool, height: Int = 150) async throws -> (windows: [JSONValue], images: [NSImage?]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-figures-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = try await server.call(["cmd": "figures", "layer": JSONValue.object(layer).any, "find": find,
                                       "base": assetBase?.path ?? root.path, "dir": dir.path, "height": height])
        return (JSONValue(any: r["figures"]).array ?? [],
                (r["paths"] as? [String] ?? []).map { NSImage(data: (try? Data(contentsOf: URL(fileURLWithPath: $0))) ?? Data()) })
    }

    /// Finds the figures of the picture and makes them the poses of the layer. With a song they change on the beat.
    func findFigures(_ id: Layer.ID) {
        guard !findingPoses, let layer = scene.layers.first(where: { $0.id == id }) else { return }
        findingPoses = true
        Task {
            defer { findingPoses = false }
            do {
                let w = try await figures(of: layer.d, find: true, height: 40).windows
                guard w.count > 1 else {
                    alert("Only one figure in this picture", "The poses must stand side by side without touching each other."); return
                }
                guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].d["src"] == layer.d["src"] else { return }
                var d = scene.layers[i].d
                if FigureSheet.windows(d).isEmpty {
                    if d["poses"] == nil { d["poses"] = .number(5) }
                    if musicBlock?["audio"] != nil || musicBlock?["beats"] != nil { d["pose_beats"] = .object(["every": .string("beat")]) }
                }
                d["figures"] = .array(w)
                scene.layers[i].d = d
            } catch { alert("Couldn't find figures", error.localizedDescription) }
        }
    }
}

struct FiguresSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let on = !FigureSheet.windows(d).isEmpty
        Section("Poses in the Picture") {
            if on {
                if model.scene.behavior == "relay", d["in_relay"]?.string != "still" {
                    Text("When each pose is seen: the settings of the relay.").font(.caption).foregroundStyle(.secondary)
                } else {
                    PoseRhythm(d: $d)
                    Picker("After the last pose", selection: $d.str("end", "loop")) {
                        Text("start again").tag("loop"); Text("play back and forth").tag("bounce")
                        Text("hold the last pose").tag("hold"); Text("disappear").tag("hide")
                    }
                }
                FigureStrip(d: $d)
            } else {
                HStack {
                    Button("Find Poses") { if let id = model.selection { model.findFigures(id) } }.disabled(model.findingPoses)
                    if model.findingPoses { ProgressView().controlSize(.small) }
                }
                Text("For one picture with the same figure in several poses side by side. They are shown one after another on one spot, evenly or on the beat.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The poses in the order they are played. A click opens one to move, repeat or remove it.
private struct FigureStrip: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var images: [JSONValue: NSImage] = [:]
    @State private var open: Int?

    var body: some View {
        let f = FigureSheet.windows(d)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Poses: \(f.count)")
                Spacer()
                if model.findingPoses { ProgressView().controlSize(.small) }
                Button("Find Again") { open = nil; if let id = model.selection { model.findFigures(id) } }
                    .disabled(model.findingPoses).help("All the poses of the picture again, in their own order")
                Button("Whole Picture") { open = nil; d["figures"] = nil; d["poses"] = nil; d["pose_beats"] = nil; d["end"] = nil }
                    .help("Back to an ordinary picture")
            }
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(Array(f.enumerated()), id: \.offset) { i, w in
                        Button { open = i } label: { thumb(i, w) }
                            .buttonStyle(.plain)
                            .popover(isPresented: Binding(get: { open == i }, set: { if !$0 && open == i { open = nil } })) { editor(i, w, f.count) }
                    }
                }
            }
            Text("Click a pose to change the order, repeat it or leave it out. The picture itself is not changed.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: [.array(f)] + ["src", "width", "cutout"].map { d[$0] ?? .null }) {
            try? await Task.sleep(for: .milliseconds(150))
            if Task.isCancelled { return }
            if let r = try? await model.figures(of: d, find: false, height: 300), !Task.isCancelled {
                images = Dictionary(zip(r.windows, r.images).compactMap { w, im in im.map { (w, $0) } }, uniquingKeysWith: { a, _ in a })
            }
        }
    }

    private func thumb(_ i: Int, _ w: JSONValue) -> some View {
        VStack(spacing: 2) {
            Group { if let im = images[w] { Image(nsImage: im).resizable().scaledToFit() } else { Color.clear } }
                .frame(minWidth: 34, minHeight: 80, maxHeight: 80).padding(3)
                .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
            Text("\(i + 1)").font(.caption2).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func editor(_ i: Int, _ w: JSONValue, _ n: Int) -> some View {
        VStack(spacing: 10) {
            Text("Pose \(i + 1) of \(n)").font(.headline)
            Group { if let im = images[w] { Image(nsImage: im).resizable().scaledToFit() } else { ProgressView() } }.frame(width: 260, height: 300)
            HStack {
                Button("Earlier") { act(i, .earlier) }.disabled(i == 0)
                Button("Later") { act(i, .later) }.disabled(i == n - 1)
                Spacer()
                Button("Repeat at the End") { act(i, .again) }.help("Adds this pose once more; move it with Earlier")
                Button("Remove", role: .destructive) { act(i, .remove) }.disabled(n < 2)
            }
        }
        .padding(14).frame(width: 380)
    }

    private func act(_ i: Int, _ a: FigureSheet.Act) {
        guard let r = FigureSheet.edited(FigureSheet.windows(d), i, a) else { return }
        open = r.at; d["figures"] = .array(r.list)
    }
}
