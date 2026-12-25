import SwiftUI
import AppKit

// Held poses: evenly, so many a second, or on the beats of the song (motion/poses.py).

struct PoseSheet { var times: [Double]; var images: [NSImage?]; var from = 0.0, to = 1.0, fps = 24.0 }

extension AppModel {
    /// Poses of a video layer with small pictures: the given ones, or new ones found in the clip.
    func poses(of layer: Dict, times: [Double]? = nil, count: Int? = nil, height: Int = 150) async throws -> PoseSheet {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-poses-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var req: [String: Any] = ["cmd": "poses", "layer": JSONValue.object(layer).any, "scene": ["music": JSONValue.object(musicBlock ?? [:]).any],
                                  "base": assetBase?.path ?? root.path, "dir": dir.path, "height": height]
        if let times { req["times"] = times }
        if let count { req["count"] = count }
        let r = try await server.call(req)
        let ts = (r["times"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
        func n(_ k: String, _ v: Double) -> Double { (r[k] as? NSNumber)?.doubleValue ?? v }
        return PoseSheet(times: ts, images: (r["paths"] as? [String] ?? []).map { NSImage(data: (try? Data(contentsOf: URL(fileURLWithPath: $0))) ?? Data()) },
                         from: n("from", 0), to: n("to", 1), fps: n("fps", 24))
    }

    /// Finds the poses of the layer anew and stores them in it.
    func findPoses(_ id: Layer.ID, count: Int? = nil) {
        guard !findingPoses, let layer = scene.layers.first(where: { $0.id == id }) else { return }
        findingPoses = true
        Task {
            defer { findingPoses = false }
            do {
                let r = try await poses(of: layer.d, count: count)
                guard let i = scene.layers.firstIndex(where: { $0.id == id }) else { return }
                var o = scene.layers[i].d["pose_beats"]?.object ?? ["every": .string("even")]
                o["frames"] = .array(r.times.map { .number($0) })
                scene.layers[i].d["pose_beats"] = .object(o)
            } catch { alert("Couldn't find poses", error.localizedDescription) }
        }
    }
}

/// When the pose changes: of poses from one picture, and in Stop Motion of any picture or video.
struct PoseRhythm: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    private var rate: Double { d["poses"]?.double ?? 0 }
    private var onBeat: Bool { d["pose_beats"]?.object.map { $0["every"] != .string("even") } ?? false }
    private var isVideo: Bool { d["type"]?.string == "video" }
    private var slow: Bool { isVideo || isSheet }                    // these can change less than once a second
    private var isSheet: Bool { FigureSheet.windows(d).count > 0 }   // poses from one picture: always held

    var body: some View {
        if isVideo || isSheet {
            Picker("Poses change", selection: Binding(
                get: { onBeat ? "beat" : "even" },
                set: { v in
                    if v == "beat" {
                        if d["poses"] == nil { d["poses"] = .number(5) }
                        let frames = d["pose_beats"]?.object?["frames"]      // chosen poses stay when the rhythm changes
                        d["pose_beats"] = .object(["every": .string("beat")].merging(frames.map { ["frames": $0] } ?? [:]) { $1 })
                        if isVideo, frames == nil, let id = model.selection { model.findPoses(id) }
                    } else {
                        let frames = isVideo ? d["pose_beats"]?.object?["frames"] : nil
                        d["pose_beats"] = frames.map { .object(["every": .string("even"), "frames": $0]) }
                        d["poses"] = .number(rate > 0 ? rate : isSheet ? 5 : 12)
                    }
                })) {
                Text("evenly").tag("even"); if onBeat || model.musicBlock != nil { Text("on the beat").tag("beat") }
            }
            .help("On the beat: the figure stands still and jumps to its next pose with the music, wherever the layer stands on the timeline.")
        }
        if onBeat { BeatPoses(d: $d) }
        SliderField(label: onBeat ? "Without a song, per second" : isSheet ? "Poses per second" : "Steps per second", value: Binding(
            get: { rate > 0 ? rate : 5 }, set: { d["poses"] = .number(slow && $0 > 0 && $0 < 1 ? $0 : max($0.rounded(), 1)) }), range: 1...24,
            help: onBeat ? "The even rhythm where there is no song: before it, after it, or in a project without music. In and Out move at this rhythm too."
                         : "12 looks like a cutout film shot by hand, 5 like rough paper animation.")
        if slow, !onBeat {
            NumField(label: "A new one every, s", value: Binding(
                get: { (100 / (rate > 0 ? rate : 5)).rounded() / 100 },
                set: { if $0 > 0 { d["poses"] = .number((10000 / min(max($0, 0.04), 60)).rounded() / 10000) } }))
                .help("The same rhythm in seconds: 0.5 is two a second, 3 is one every three seconds.")
        }
        if isVideo, !onBeat { PoseStrip(d: $d) }
        SliderField(label: "Hand jitter, px", value: $d.num("jitter", 0), range: 0...12)
    }
}

private struct BeatPoses: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let o = $d.obj("pose_beats")
        Picker("New pose", selection: o.str("every", "beat")) {
            Text("twice a beat").tag("half"); Text("every beat").tag("beat"); Text("every second beat").tag("two"); Text("once a bar").tag("bar")
        }
        Picker("In quiet parts", selection: o.str("quiet", "bar")) {
            Text("once a bar").tag("bar"); Text("stand still").tag("hold"); Text("go on as usual").tag("keep")
        }
        .help("A whisper, a stop, a fade: found in the sound of the song")
        SliderField(label: "Extra on hits", value: o.num("hits", 0), range: 0...1,
                    help: "Adds a pose on the strongest hits of the real sound between the beats. 0 = only the beats, 1 = up to four more a bar.")
        if model.musicBlock?["audio"] == nil && model.musicBlock?["beats"] == nil {
            Text("This project has no song yet, so the poses change evenly.").font(.caption).foregroundStyle(.secondary)
        }
        if d["type"]?.string == "video" { PoseStrip(d: $d) }
    }
}

/// The figure's poses in their order. A click opens one to change it.
private struct PoseStrip: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var sheet: PoseSheet?
    @State private var open: Int?

    private var frames: [Double] { d["pose_beats"]?.object?["frames"]?.array?.compactMap { $0.double } ?? [] }
    private var onBeat: Bool { d["pose_beats"]?.object.map { $0["every"] != .string("even") } ?? false }
    private func store(_ f: [Double]) {
        var o = d["pose_beats"]?.object ?? [:]
        o["frames"] = f.isEmpty ? nil : .array(f.map { .number(($0 * 1000).rounded() / 1000) })
        if o["every"] == nil { o["every"] = .string(onBeat ? "beat" : "even") }
        d["pose_beats"] = f.isEmpty && !onBeat ? nil : .object(o)
    }
    private var key: [JSONValue] { [.array(frames.map { .number($0) })] + ["src", "width", "crop", "outline", "edge"].map { d[$0] ?? .null } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(frames.isEmpty ? "Poses" : "Poses: \(frames.count)")
                Spacer()
                if model.findingPoses { ProgressView().controlSize(.small) }
                Menu(frames.isEmpty ? "Choose Poses" : "Find Again") {
                    Button("As many as fit the rhythm") { find(nil) }
                    ForEach([3, 4, 6, 8, 12, 16], id: \.self) { n in Button("\(n) poses") { find(n) } }
                    if !frames.isEmpty { Divider(); Button("None, the Clip's Own Frames") { open = nil; store([]) } }
                }
                .fixedSize().disabled(model.findingPoses)
                .help("Looks for clear poses that differ from each other. Replaces the ones below.")
            }
            if !frames.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(Array(frames.enumerated()), id: \.offset) { i, t in
                            Button { open = i } label: { thumb(i, t) }
                                .buttonStyle(.plain)
                                .popover(isPresented: Binding(get: { open == i }, set: { if !$0 && open == i { open = nil } })) {
                                    PoseEditor(d: d, index: i, count: frames.count, time: t, sheet: sheet, set: { set(i, $0) }, act: { act(i, $0) })
                                        .environmentObject(model)
                                }
                        }
                    }
                }
                Text("Click a pose to change it. They are moments of the clip, its speed does not change them." + (onBeat ? " Wherever the layer stands they stay the same, only the times follow the music." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            } else if !model.findingPoses {
                Text("No poses chosen: the clip's own frame at every \(onBeat ? "beat" : "step") is held.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: key) {
            guard !frames.isEmpty else { sheet = nil; return }
            try? await Task.sleep(for: .milliseconds(150))
            if Task.isCancelled { return }
            if let s = try? await model.poses(of: d, times: frames, height: 140), !Task.isCancelled { sheet = s }
        }
    }

    @ViewBuilder private func thumb(_ i: Int, _ t: Double) -> some View {
        VStack(spacing: 2) {
            Group {
                if let s = sheet, let k = s.times.firstIndex(where: { abs($0 - t) < 0.002 }), let im = s.images[safe: k] ?? nil {
                    Image(nsImage: im).resizable().scaledToFit()
                } else { Color.clear }
            }
            .frame(minWidth: 34, minHeight: 70, maxHeight: 70).padding(3)
            .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
            Text("\(i + 1)").font(.caption2).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func find(_ n: Int?) { open = nil; if let id = model.selection { model.findPoses(id, count: n) } }
    private func set(_ i: Int, _ t: Double) { var f = frames; guard f.indices.contains(i) else { return }; f[i] = t; store(f) }

    private func act(_ i: Int, _ a: PoseEditor.Act) {
        var f = frames; guard f.indices.contains(i) else { return }
        switch a {
        case .add: f.insert(f[safe: i + 1].map { (f[i] + $0) / 2 } ?? f[i], at: i + 1); open = i + 1
        case .remove: guard f.count > 1 else { return }; open = nil; f.remove(at: i)
        case .left: guard i > 0 else { return }; f.swapAt(i, i - 1); open = i - 1
        case .right: guard i < f.count - 1 else { return }; f.swapAt(i, i + 1); open = i + 1
        }
        store(f)
    }
}

/// One pose: slide through the clip until the figure stands right.
private struct PoseEditor: View {
    enum Act { case add, remove, left, right }
    let d: Dict
    let index: Int, count: Int
    let time: Double
    let sheet: PoseSheet?
    let set: (Double) -> Void
    let act: (Act) -> Void
    @EnvironmentObject var model: AppModel
    @State private var t = 0.0
    @State private var image: NSImage?

    var body: some View {
        let fps = sheet?.fps ?? 24, a = sheet?.from ?? 0, b = max(sheet?.to ?? 1, a + 0.1)
        VStack(spacing: 10) {
            Text("Pose \(index + 1) of \(count)").font(.headline)
            Group { if let image { Image(nsImage: image).resizable().scaledToFit() } else { ProgressView() } }
                .frame(width: 260, height: 300)
            HStack {
                Button { move(-1 / fps, a, b) } label: { Image(systemName: "chevron.left") }.help("One frame back")
                Slider(value: Binding(get: { t }, set: { t = $0 }), in: a...b) { if !$0 { set(t) } }
                Button { move(1 / fps, a, b) } label: { Image(systemName: "chevron.right") }.help("One frame on")
            }
            Text(String(format: "%.2f s of the clip", t)).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Earlier") { act(.left) }.disabled(index == 0)
                Button("Later") { act(.right) }.disabled(index == count - 1)
                Spacer()
                Button("Add After") { act(.add) }
                Button("Remove", role: .destructive) { act(.remove) }.disabled(count < 2)
            }
        }
        .padding(14).frame(width: 330)
        .onAppear { t = time }
        .onChange(of: time) { _, v in t = v }
        .task(id: Int((t * fps).rounded(.down))) {
            try? await Task.sleep(for: .milliseconds(60))
            if Task.isCancelled { return }
            if let s = try? await model.poses(of: d, times: [t], height: 600), !Task.isCancelled { image = s.images.first ?? nil }
        }
    }

    private func move(_ by: Double, _ a: Double, _ b: Double) { t = min(max(t + by, a), b); set(t) }
}
