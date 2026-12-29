import SwiftUI
import AVFoundation

// Inside a clip: the whole file in its own seconds, like a slide that is opened. What the piece shows is bright, what is trimmed off is
// dark, and the speed curve lies over all of it, so an edge that is pulled out later finds a speed that is already set. The clip stays one
// layer in the project (`from`, `duration`, `speed`): only the editor behaves as if it were a slide.
// Here is also what a piece does that is longer than its clip: it keeps the last picture, and that part of it is hatched.

extension AppModel {
    /// The clip that is open, when it is still there.
    var openedClip: (i: Int, l: Layer)? { clipOpen.flatMap { id in scene.layers.firstIndex { $0.id == id }.map { ($0, scene.layers[$0]) } } }

    func canOpenClip(_ l: Layer) -> Bool { l.type == "video" && fileLength(l) != nil }

    func openClip(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), canOpenClip(scene.layers[i]), clipOpen != id else { return }; let l = scene.layers[i]
        leaveClip(); playing = false; if mode == .video { mode = .animate }
        let at = secondNow(i) ?? clipRun(scene.layers[i]).a
        selected = [id]; speedPoint = nil
        if let a = pageAsset(l) { clipPage = LivePage(a, values: a.values(l.d["page"]?.object?["values"]?.object ?? [:]), fps: project.props["fps"]?.double ?? 30, root: root) { [weak self] in self?.clipTick($0) } }
        else if let f = clipFile(l) {
        let p = Speakers.player(AVPlayerItem(url: f)); p.actionAtItemEnd = .pause; clipPlayer = p
        clipWatch = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in MainActor.assumeIsolated { self?.clipTick(t.seconds) } }
        }
        looking.fit(); clipOpen = id; clipTime = at
    }

    /// Back to the timeline around it; the playhead stands on the same picture when it is seen there.
    func closeClip() {
        guard let (i, l) = openedClip else { return leaveClip() }
        let at = clipTime, r = shownPart(i, in: scene); leaveClip()
        if r.contains(at) { show(second: at, of: l.id) }
    }
    func leaveClip() {
        guard clipOpen != nil || clipPlayer != nil || clipPage != nil else { return }
        looking.fit()
        if let w = clipWatch { clipPlayer?.removeTimeObserver(w) }
        clipRest?.cancel(); clipRest = nil; clipPlayer?.pause(); clipPlayer = nil; clipPage?.close(); clipPage = nil; clipWatch = nil; clipOpen = nil; clipPlaying = false; speedPoint = nil
    }

    func seekClip() {
        clipPage?.show(clipTime)
        clipPlayer?.seek(to: CMTime(seconds: clipTime, preferredTimescale: 6000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Plays the whole file, as fast as the piece plays it there.
    func toggleClip() {
        guard clipPlayer != nil || clipPage != nil, let (_, l) = openedClip else { return }
        if clipPlaying { clipRest?.cancel(); clipRest = nil; clipRate(0); clipPlaying = false; return }
        let long = fileLength(l) ?? 0
        if l.isBackwards { if clipTime <= 0.05 { clipTime = max(long - 0.02, 0) } } else if clipTime >= long - 0.05 { clipTime = 0 }
        hushClip(); clipPlaying = true; clipRate(rate(l, clipTime))
    }
    func hushClip() { if let (_, l) = openedClip { clipPlayer?.isMuted = quiet || l.isMuted || !l.pace.isSteady } }
    private func rate(_ l: Layer, _ x: Double) -> Double { max(l.pace.speed(at: x), Pace.least) * (l.isBackwards ? -1 : 1) }
    /// How fast the film or the page runs, 0: it stands, less than 0: backwards.
    private func clipRate(_ v: Double) { clipPage?.rate = v; if let p = clipPlayer, abs(Double(p.rate) - v) > 0.01 * abs(v) || v == 0 { p.rate = Float(v) } }
    private func clipTick(_ t: Double) {
        guard clipPlaying, clipRest == nil, let (_, l) = openedClip else { return }
        let way = l.isBackwards ? -1.0 : 1, was = clipTime
        if let s = l.pace.points.first(where: { $0.hold > 0 && way * ($0.at - was) > 0.0005 && way * ($0.at - t) <= 0 }), abs(t - was) < 1 {      // it stands here for a while
            clipRate(0); clipTime = s.at
            clipRest = Task { [weak self] in
                try? await Task.sleep(for: .seconds(s.hold)); guard !Task.isCancelled, let self else { return }
                clipRest = nil; if clipPlaying { clipRate(rate(l, s.at)) }
            }
            return
        }
        clipFromPlayer = true; clipTime = t; clipFromPlayer = false; clipPage?.show(t)
        if way < 0 ? t <= 0.02 : t >= (fileLength(l) ?? 0) - 0.04 { clipRate(0); clipPlaying = false; return }
        clipRate(rate(l, t))
    }

    /// The part of the clip that a ready curve is laid over: all of it when the clip is open, else what the piece shows.
    func curvePart(_ i: Int) -> ClosedRange<Double> {
        if scene.layers[i].id == clipOpen, let long = fileLength(scene.layers[i]) { return 0...max(long, 0.1) }
        return shownPart(i, in: scene)
    }

    // MARK: a piece that is longer than its clip

    /// How long the clip of a piece runs once, nil: it cannot be read, or poses say what is seen.
    func onceThrough(_ l: Layer) -> Double? {
        guard l.type == "video" || l.isSound, l.d["poses"] == nil, l.d["pose_beats"] == nil, l.d["figures"] == nil else { return nil }
        if let d = dance(l, start: 0) { return d.once }
        let r = clipRun(l), p = l.pace; return r.b.isFinite ? p.time(from: r.first(p), to: r.last(p)) : nil
    }

    /// A clip that comes to be shorter than its piece keeps its last picture, unless it was told what to do. One that began again before goes on doing so.
    /// On a page the page says it (`clip_end`).
    func holdingLast(_ s: SceneDoc, since old: SceneDoc) -> SceneDoc {
        guard s.panelsKey == nil, !trail.contains(where: { $0.doc.panelsKey != nil }) else { return s }
        let was = Dictionary(old.layers.enumerated().map { ($1.id, $0) }) { a, _ in a }, keys = ["from", "to", "speed", "duration", "src"]; var out = s
        for (i, l) in s.layers.enumerated() where l.type == "video" && l.d["end"] == nil && !l.isOpen {
            guard let k = was[l.id], dance(l, start: 0) == nil else { continue }      // a dance goes round
            let o = old.layers[k]; guard keys.contains(where: { o.d[$0] != l.d[$0] }), let once = onceThrough(l), let before = onceThrough(o) else { continue }
            let long = s.span(i), wasLong = old.span(k)
            guard long.upperBound - long.lowerBound > once + 0.05, o.d["end"] == .string("hold") || wasLong.upperBound - wasLong.lowerBound <= before + 0.05 else { continue }
            out.layers[i].d["end"] = .string("hold")
        }
        return out
    }

    /// Seconds after the beginning of a piece from which on only the last picture is there, or nothing.
    func tail(_ l: Layer, _ long: Double) -> Double? {
        guard l.type == "video" ? ["hold", "hide"].contains(l.d["end"]?.string ?? "") : l.isSound && l.d["end"]?.string != "loop", let once = onceThrough(l), long > once + 0.05 else { return nil }
        return once
    }
}

/// Slanted lines over the part of a piece where its clip is over.
struct Hatch: View {
    var body: some View {
        Canvas { c, s in
            c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(.black.opacity(0.18)))
            var p = Path(); for x in stride(from: -s.height, to: s.width, by: 7) { p.move(to: .init(x: x, y: s.height)); p.addLine(to: .init(x: x + s.height, y: 0)) }
            c.stroke(p, with: .color(.primary.opacity(0.35)), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - The window while a clip is open

struct ClipView: View {
    @EnvironmentObject var model: AppModel
    let index: Int, layer: Layer
    @State private var size = CGSize.zero

    var body: some View {
        let file = model.fileLength(layer) ?? 0, r = model.shownPart(index, in: model.scene)
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let p = model.clipPage {
                    LivePageView(page: p).onChange(of: layer.d["page"]) { _, _ in p.give(p.asset.values(layer.d["page"]?.object?["values"]?.object ?? [:])) }
                } else if let p = model.clipPlayer {
                    Stage(looking: model.looking, canvas: size == .zero ? CGSize(width: model.scene.width, height: model.scene.height) : size, margin: 0) { _, _ in ClipPicture(player: p) }
                        .onReceive(p.publisher(for: \.currentItem?.presentationSize)) { size = $0 ?? .zero }
                }
            }
            Divider()
            HStack(spacing: 12) {
                Button { model.toggleClip() } label: { Image(systemName: model.clipPlaying ? "pause.fill" : "play.fill").frame(width: 16) }
                    .help("Plays the whole clip with its speed (⌘P)")
                Text(String(format: "%.2f / %.2f s", model.clipTime, file)).monospacedDigit().help("Seconds of the clip's own file")
                Text(String(format: "%.2f×", layer.pace.speed(at: model.clipTime))).monospacedDigit().foregroundStyle(.purple)
                if layer.isBackwards { Label("Backwards", systemImage: "backward.fill").foregroundStyle(.purple).help("It runs from its end to its beginning, so its last second is on the left") }
                Spacer()
                Text("Seen on the timeline: \(String(format: "%.2f – %.2f s", r.lowerBound, r.upperBound))").foregroundStyle(.secondary)
                Button("Done") { model.closeClip() }.help("Back to the timeline (⌘↑)")
            }
            .lineLimit(1).padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            SpeedCurvePanel(inside: true)
        }
    }
}

struct ClipPicture: NSViewRepresentable {
    let player: AVPlayer
    final class Screen: NSView {
        let film = AVPlayerLayer()
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; film.videoGravity = .resizeAspect; layer?.addSublayer(film) }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); film.frame = bounds; CATransaction.commit() }
    }
    func makeNSView(context: Context) -> Screen { let v = Screen(); v.film.player = player; return v }
    func updateNSView(_ v: Screen, context: Context) { if v.film.player !== player { v.film.player = player } }
}

/// The seconds of the file over the curve, of a clip that runs backwards from the last to the first. Drag it to move the playhead.
struct ClipRuler: View {
    @EnvironmentObject var model: AppModel
    let length: Double, side: CGFloat, back: Bool

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width - side, 10), pps = Double(w) / max(length, 0.1), step = [0.1, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300].first { $0 * pps >= 44 } ?? 600
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.secondary.opacity(0.12)).frame(width: w)
                ForEach(0...Int(length / step), id: \.self) { n in
                    let x = CGFloat((back ? length - Double(n) * step : Double(n) * step) * pps)
                    Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: 6).offset(x: x, y: 12)
                    Text(clock(Double(n) * step)).font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary).fixedSize().offset(x: x + 2, y: 1)
                }
                Rectangle().fill(.red).frame(width: 1.5, height: 18).offset(x: CGFloat((back ? length - model.clipTime : model.clipTime) * pps) - 0.75)
            }
            .frame(width: w, height: 18, alignment: .topLeading).clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in let t = Double(v.location.x) / pps; model.clipTime = (back ? length - t : t).clamped(0, length) })
        }
        .frame(height: 18)
    }
}
