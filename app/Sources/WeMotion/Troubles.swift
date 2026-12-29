import SwiftUI

// A frame that cannot be drawn. While it plays, the song stops there and the strip stays: which second, where, what is wrong, in words
// (the engine writes them, motion/trouble.py, and keeps them in the log that agents read). Play goes on past the same trouble until
// something is changed; a new one stops again. A red mark on the ruler leads back to each and is gone when the frame can be drawn.

struct Trouble: Identifiable, Equatable {
    var key: String, text: String
    var t: Double                  // of the open slide
    var way: [Layer.ID]            // the slides that were open
    var id: String { key + way.map(\.uuidString).joined() }
}

extension AppModel {
    private var openWay: [Layer.ID] { trail.map(\.id) }
    /// Those of what is open now.
    var troublesHere: [Trouble] { troubles.filter { $0.way == openWay } }
    /// The strip that waits for the person, when it belongs to what is open.
    var stuckHere: Trouble? { stuck.flatMap { $0.way == openWay ? $0 : nil } }

    /// A frame of the canvas could not be drawn.
    func met(_ e: Error, at t: Double, in scene: Dict) {
        let key: String; if case .frame(_, let k)? = e as? EngineError { key = k } else { key = "\(e.localizedDescription)" }
        let x = Trouble(key: key, text: e.localizedDescription, t: t, way: openWay)
        if case .frame? = e as? EngineError, mode == .animate {
            if let i = troubles.firstIndex(where: { $0.id == x.id }) { if t < troubles[i].t { troubles[i].t = t } } else { troubles.append(x) }
        }
        if scene != passedIn { passed = []; passedIn = scene }      // changed since: each is worth a stop again
        guard playing, mode == .animate, passed.insert(key).inserted else { return }
        playing = false; time = t; stuck = x
    }

    /// A frame could be drawn: what was wrong at that moment is repaired.
    func drew(at t: Double) {
        guard mode == .animate else { return }
        let way = openWay, near = { (x: Trouble) in x.way == way && abs(x.t - t) < 0.0005 }
        if troubles.contains(where: near) { troubles.removeAll(where: near) }
        if let s = stuck, near(s) { stuck = nil }
    }

    /// After an edit: are they still there? Drawn small by the second engine, so the canvas does not wait.
    func recheckTroubles() {
        troubleTask?.cancel(); guard !troublesHere.isEmpty else { return }
        troubleTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-trouble-\(ProcessInfo.processInfo.processIdentifier).rgba")
            for x in troublesHere {
                guard !Task.isCancelled, docOpen else { return }
                let json = Self.forCanvas(x.t > scene.duration + 0.0005 ? wholeJSON : activeJSON)
                do {
                    _ = try await helper.call(["cmd": "still", "scene": JSONValue.object(json).any, "t": x.t, "path": f.path, "preview": 0.2, "base": assetBase?.path ?? root.path])
                    if !Task.isCancelled { drew(at: x.t) }
                } catch {}      // still there
            }
        }
    }

    func forgetTroubles() { troubleTask?.cancel(); troubles = []; stuck = nil; passed = []; passedIn = nil }
}

/// The red strip over the canvas.
struct TroubleStrip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let s = model.stuckHere, model.engineError == nil {
            HStack(alignment: .top, spacing: 8) {
                Button { model.playing = false; model.time = s.t } label: { Text(clock(s.t)).monospacedDigit().bold().underline() }.buttonStyle(.plain).help("Go there")
                Text(s.text).textSelection(.enabled)
                Button { model.stuck = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help("Close. Play goes on past it")
            }
            .modifier(Red())
        } else if let e = model.engineError ?? model.previewError ?? (model.warnings.isEmpty ? nil : model.warnings.joined(separator: "\n")) {
            Text(e).textSelection(.enabled).modifier(Red())
        }
    }
    private struct Red: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.callout).foregroundStyle(.white).padding(8).background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6)).padding(8)
        }
    }
}

/// Red marks on the ruler, one for each.
struct TroubleTicks: View {
    @EnvironmentObject var model: AppModel
    let width: CGFloat
    let duration: Double
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.troublesHere) { x in
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.red)
                    .frame(width: 14, height: height).contentShape(Rectangle())
                    .offset(x: CGFloat(x.t / duration) * width - 7)
                    .help("\(clock(x.t)) · \(x.text)")
                    .onTapGesture { model.playing = false; model.time = min(x.t, duration) }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}
