import SwiftUI
import AppKit
import AVKit

// Editor modes:
//   Edit    — the composition at rest (no animation): select, move, resize, slice with guides
//   Animate — live preview from the engine with a time slider
//   Video   — a quick preview render played smoothly in the window

struct LayerBox: Equatable {
    var box: CGRect
    var units: [CGRect]
    var sliced: Bool
    var frame: CGRect? = nil   // the picture itself, without a cutout's paper margin
    var moments: Set<String>? = nil         // what happens to the layer at all: in, out, pose, beat, section (nil: not known)
    var insideMoments: Set<String>? = nil   // the same for everything inside a slide, together

    var roles: [String]? = nil              // lyrics: the roles of the words, the most frequent first; else what the layer can be in a behavior (center, neighbor)
    var insideRoles: [String]? = nil        // the same for everything inside a slide
    var implied: Dict? = nil                // lyrics: the effect the words have by themselves (they bob on the beat)

    static func parse(_ any: Any?) -> [LayerBox] {
        guard let arr = any as? [[String: Any]] else { return [] }
        func rect(_ a: Any?) -> CGRect {
            let v = (a as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
            return v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : .zero
        }
        return arr.map { o in
            LayerBox(box: rect(o["box"]), units: (o["units"] as? [Any] ?? []).map(rect), sliced: o["sliced"] as? Bool ?? false,
                     frame: o["frame"] is [Any] ? rect(o["frame"]) : nil,
                     moments: (o["moments"] as? [String]).map(Set.init), insideMoments: (o["inside_moments"] as? [String]).map(Set.init),
                     roles: o["roles"] as? [String], insideRoles: o["inside_roles"] as? [String], implied: o["implied"] is [String: Any] ? JSONValue(any: o["implied"]).object : nil)
        }
    }
}

/// The layer that ⌥-clicks have come to: the n-th from the top of those under the pointer.
struct Reached: Equatable { var id: Layer.ID, n: Int, of: Int }

/// When a layer (or one of its regions) enters, idles and exits, in seconds.
struct Spans {
    var visible: ClosedRange<Double>
    var enter: ClosedRange<Double>?
    var idle: ClosedRange<Double>?
    var exit: ClosedRange<Double>?
}

extension AppModel {
    // MARK: modes

    func modeChanged() {
        playing = false; leaveClip()
        switch mode {
        case .edit: schedulePreview()
        case .animate: schedulePreview(); readySoundSoon()
        case .video: ensureVideo()
        }
    }

    // MARK: selection on the canvas

    /// The frontmost layer under a point (scene pixels); for a sliced image also the region.
    func hit(_ p: CGPoint) -> (Layer.ID, Int?)? { stack(at: p).first }

    /// All layers under a point, the frontmost first, also those that others cover.
    func stack(at p: CGPoint) -> [(Layer.ID, Int?)] {
        var out: [(Layer.ID, Int?)] = []
        let there = scene.pieces
        for i in scene.layers.indices.reversed() where i < layout.count {
            let lb = layout[i], l = scene.layers[i]
            if l.isLocked || l.isGone { continue }
            // everything is on the canvas only in its own time; what lasts to the end is there at the end, too
            if let p = there[i], time < p.lowerBound - 0.0005 || time >= p.upperBound && (p.upperBound < scene.duration - 0.0005 || time > scene.duration + 0.0005 && !l.isOpen) { continue }
            guard lb.box.contains(p) else { continue }
            if lb.sliced, let r = lb.units.firstIndex(where: { $0.contains(p) }) { out.append((l.id, r)) }
            else if !lb.sliced { out.append((l.id, nil)) }
        }
        return out
    }

    /// The mouse goes down on the canvas. With ⌥ what is selected stays, so that it can be dragged from under others; if it is not here,
    /// the frontmost layer is taken at once.
    func pressCanvas(at p: CGPoint) {
        deeper = nil
        if !optionDown() { select(at: p) }
        else if stack(at: p).contains(where: { $0.0 == selection }) { deeper = p }
        else { selectUnder(at: p) }
    }
    func dragCanvas(by t: CGSize) { deeper = nil; dragSelected(by: t) }
    func releaseCanvas() {
        if let p = deeper { selectUnder(at: p) }
        deeper = nil; endDrag()
    }

    /// Selects the next layer under the selected one, after the last one the frontmost again.
    func selectUnder(at p: CGPoint) {
        let s = stack(at: p)
        guard !s.isEmpty else { selection = nil; return }
        let n = s.firstIndex { $0.0 == selection }.map { ($0 + 1) % s.count } ?? 0
        if selection != s[n].0 { selection = s[n].0 }
        selectedRegion = s[n].1
        reached = Reached(id: s[n].0, n: n + 1, of: s.count)
    }

    func select(at p: CGPoint) {
        guard let (id, region) = hit(p) else { selection = nil; return }
        if selection != id { selection = id }
        selectedRegion = region; reached = nil
    }

    var selectedBox: LayerBox? {
        guard let i = selectedIndex, i < layout.count else { return nil }
        return layout[i]
    }

    /// Scales the selected layer from its size when the resize began.
    func resizeSelected(by f: Double) {
        guard let i = selectedIndex, !scene.layers[i].isLocked else { return }
        if resizeOrigin == nil { resizeOrigin = scene.layers[i].d }
        guard let o = resizeOrigin else { return }
        let f = max(f, 0.05)
        var d = scene.layers[i].d
        switch d["type"]?.string {
        case "image", "svg", "video":
            let base = o["width"]?.double ?? Double(selectedBox?.frame?.width ?? selectedBox?.box.width ?? 500)
            d["width"] = .number((base * f).rounded())
            d["scale"] = nil
        case "slide":
            d["scale"] = .number(((o["scale"]?.double ?? 1) * f * 1000).rounded() / 1000)
        case "text", "bubble":
            d["size"] = .number(max(4, ((o["size"]?.double ?? (o["type"]?.string == "bubble" ? 48 : 160)) * f).rounded()))
        case "shape":
            let sz = o["size"]?.array?.compactMap { $0.double } ?? [400, 40]
            d["size"] = .array(sz.map { .number(max(1, ($0 * f).rounded())) })
        case "ribbon":
            var r = o["ribbon"]?.object ?? [:]; r["width"] = .number(max(4, ((r["width"]?.double ?? 200) * f).rounded())); d["ribbon"] = .object(r)
        default: return
        }
        scene.layers[i].d = d
    }

    func endResize() { resizeOrigin = nil }

    // MARK: timing (mirrors motion/scene.py)

    private func naturalDuration(_ a: Dict) -> Double? {
        catalog.enter.first { $0.name == a["preset"]?.string }?.duration
    }

    func spans(layer d: Dict, units: Int, region r: Dict?) -> Spans {
        func anim(_ k: String) -> (Dict?, Bool) {
            if let r, let v = r[k] {
                let o = v.object ?? [:]
                return (o["preset"] == nil ? nil : o, true)
            }
            return (d[k]?.object, false)
        }
        let visit = scene.visitSpan(d), start = (visit?.lowerBound ?? 0) + (d["start"]?.double ?? 0)      // the times of a visit's layer count from the visit
        let end = max(d["duration"]?.double.map { start + $0 } ?? visit?.upperBound ?? scene.duration, start)
        var enter: ClosedRange<Double>?, exit: ClosedRange<Double>?, idle: ClosedRange<Double>?
        let (a, ownIn) = anim("in")
        if let a {
            let n = ownIn ? 1 : max(units, 1)
            let t0 = start + (a["delay"]?.double ?? 0)
            let t1 = t0 + Double(n - 1) * (ownIn ? 0 : (a["stagger"]?.double ?? 0.05)) + (a["duration"]?.double ?? naturalDuration(a) ?? 0.6)
            enter = t0...max(t1, t0)
        }
        let (o, ownOut) = anim("out")
        if let o {
            let n = ownOut ? 1 : max(units, 1)
            let long = Double(n - 1) * (ownOut ? 0 : (o["stagger"]?.double ?? 0)) + (o["duration"]?.double ?? naturalDuration(o) ?? 0.4)
            let t0 = o["at"]?.double.map { $0 + start } ?? max(end - long, start), t1 = t0 + long
            exit = t0...max(t1, t0)
        }
        if anim("idle").0 != nil {
            let a = enter?.upperBound ?? start, b = exit?.lowerBound ?? end
            if b > a { idle = a...b }
        }
        let vEnd = min(exit?.upperBound ?? end, end)
        return Spans(visible: start...max(vEnd, start), enter: enter, idle: idle, exit: exit)
    }

    // MARK: video mode

    /// The preview video on screen matches the scene, the range and the chosen size.
    var videoIsCurrent: Bool {
        videoURL != nil && videoScene == videoKey && videoRange == previewRange && videoRenderedPercent == videoPercent
    }

    /// Pixel size of a preview at this percent; rounded like the engine does (even sizes for video).
    func videoSize(_ percent: Int) -> String {
        func px(_ v: Double) -> Int {
            let n = max(1, Int((v * Double(percent) / 100).rounded(.toNearestOrEven)))
            return n + n % 2
        }
        return "\(px(scene.width))×\(px(scene.height))"
    }

    func cancelVideo() {
        videoJob?.cancel()
        videoJob = nil; videoRendering = false
    }

    /// The same for what is seen in it.
    var pictureIsCurrent: Bool {
        guard videoURL != nil, videoRange == previewRange, videoRenderedPercent == videoPercent, let was = videoScene else { return false }
        return Self.seen(was) == Self.seen(videoKey)
    }

    /// After an edit in Video mode: new sound is laid under the picture at once, it takes a second. A new picture waits for the button.
    func followSound() {
        soundTask?.cancel()
        guard mode == .video, !videoIsCurrent, pictureIsCurrent else { return }
        soundTask = Task { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled, mode == .video, pictureIsCurrent { ensureVideo() } }
    }

    /// Renders a preview video for the current scene unless the last one is still current.
    func ensureVideo() {
        cancelVideo()
        guard !videoIsCurrent else { return }
        let range = previewRange
        let percent = videoPercent
        do {
            // a folder of its own for every render: a cancelled one may still be writing its file,
            // and the player only loads a file with a new name
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("wemotion-video-\(ProcessInfo.processInfo.processIdentifier)")
                .appendingPathComponent(String(UUID().uuidString.prefix(8)))
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let snapshot = videoKey
            let file = dir.appendingPathComponent("clip.json")
            try JSONSerialization.data(withJSONObject: JSONValue.object(snapshot).any).write(to: file)
            let job = RenderJob()
            videoRendering = true; videoProgress = 0
            var extra = percent == 100 ? [] : ["--scale", String(Double(percent) / 100)]
            if !trail.isEmpty, let o = try? JSONSerialization.data(withJSONObject: ["slide": Array(pathNames.dropFirst().prefix(trail.count)), "origin": timelineOrigin] as [String: Any]) { extra += ["--opened", String(decoding: o, as: UTF8.self)] }      // for the log of errors
            if let r = range { extra += ["--range", String(format: "%.3f-%.3f", r.lowerBound, r.upperBound)] }
            // only the sound has changed: the picture is taken from the video there is
            if let old = videoURL, pictureIsCurrent { extra += ["--picture-of", old.path] }
            try job.start(root: root, sceneFile: file, base: assetBase ?? root, outDir: dir, formats: ["preview"], extraArgs: extra,
                          onProgress: { [weak self, weak job] a, b in
                              guard let self, let job, self.videoJob === job else { return }
                              self.videoProgress = Double(a) / Double(max(b, 1))
                          },
                          onFinish: { [weak self, weak job] ok, outs, err in
                              guard let self, let job, self.videoJob === job else {
                                  try? FileManager.default.removeItem(at: dir)   // cancelled or replaced
                                  return
                              }
                              self.videoRendering = false; self.videoJob = nil
                              if ok, let p = outs.first(where: { $0.hasSuffix(".mp4") }) {
                                  self.videoScene = snapshot
                                  self.videoRange = range
                                  self.videoRenderedPercent = percent
                                  self.videoOffset = range?.lowerBound ?? 0
                                  if let old = self.videoURL { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
                                  self.videoURL = URL(fileURLWithPath: p)
                              } else if !err.isEmpty {
                                  self.previewError = err
                              }
                          })
            videoJob = job
        } catch {
            videoRendering = false
            previewError = error.localizedDescription
        }
    }
}

// MARK: - Edit-mode overlay: selection box, resize handle, selected region

struct EditOverlay: View {
    @EnvironmentObject var model: AppModel
    let k: CGFloat

    var body: some View {
        if let lb = model.selectedBox, lb.box.width > 0 {
            let r = CGRect(x: lb.box.minX * k, y: lb.box.minY * k, width: lb.box.width * k, height: lb.box.height * k)
            ZStack(alignment: .topLeading) {
                Rectangle().stroke(Color.accentColor, lineWidth: 1.5)
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
                if let ri = model.selectedRegion, ri < lb.units.count {
                    let u = lb.units[ri]
                    Rectangle().fill(Color.accentColor.opacity(0.18))
                        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 3))
                        .frame(width: u.width * k, height: u.height * k)
                        .offset(x: u.minX * k, y: u.minY * k)
                        .allowsHitTesting(false)
                }
                if !model.all(model.selected, .locked) {
                    ResizeHandle(center: CGPoint(x: r.midX, y: r.midY))
                        .offset(x: r.maxX - 6, y: r.maxY - 6)
                }
                // it can be covered, or as large as the others: say which one it is
                if let a = model.reached, a.id == model.selection, let l = model.scene.layers.first(where: { $0.id == a.id }) {
                    Text("\(l.title) · \(a.n) of \(a.of)").font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Color.accentColor)
                        .offset(x: max(r.minX, 0), y: max(r.minY, 0)).allowsHitTesting(false)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)      // a layer larger than the canvas must not stretch it
        }
    }
}

struct ResizeHandle: View {
    @EnvironmentObject var model: AppModel
    let center: CGPoint
    @State private var startCenter: CGPoint?

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.accentColor, lineWidth: 2))
            .frame(width: 12, height: 12)
            .onHover { h in if h { NSCursor.crosshair.push() } else { NSCursor.pop() } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        let c = startCenter ?? center
                        if startCenter == nil { startCenter = center }
                        let d0 = hypot(v.startLocation.x - c.x, v.startLocation.y - c.y)
                        let d1 = hypot(v.location.x - c.x, v.location.y - c.y)
                        if d0 > 1 { model.resizeSelected(by: Double(d1 / d0)) }
                    }
                    .onEnded { _ in startCenter = nil; model.endResize() }
            )
            .help("Drag to resize")
    }
}

// MARK: - Video mode

struct VideoPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            VideoSizeBar()
            Divider()
            player
        }
    }

    private var player: some View {
        ZStack {
            Color.black
            if let u = model.videoURL {
                Stage(looking: model.looking, canvas: CGSize(width: model.scene.width, height: model.scene.height), margin: 0) { _, _ in
                    LoopingPlayer(url: u, model: model, ahead: model.soundAhead, bare: model.looking.look.zoom != nil)
                        .allowsHitTesting(model.looking.look.zoom == nil)
                }
            }
            if model.videoRendering {
                VStack(spacing: 8) {
                    ProgressView(value: model.videoProgress).frame(width: 220)
                    Text("Rendering preview · \(model.videoSize(model.videoPercent))…").font(.callout).foregroundStyle(.white)
                }
                .padding(16)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            } else if model.videoURL != nil && !model.videoIsCurrent {
                VStack {
                    Spacer()
                    Button("Scene changed — re-render video") { model.ensureVideo() }
                        .buttonStyle(.borderedProminent).padding()
                }
            }
        }
    }
}

/// Above the preview video: says that it is a preview, at which size, and switches the size.
struct VideoSizeBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Text("Preview").font(.callout).fontWeight(.semibold)
            Picker("Preview size", selection: $model.videoPercent) {
                ForEach(AppModel.videoPercents, id: \.self) { p in
                    Text(p == 100 ? "Full" : "\(p)%").tag(p)
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Size of the preview video. Smaller is faster. The final render is always full size.")
            Text(status).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if model.rendering { ProgressView(value: model.renderProgress).frame(width: 120) }
            Button { model.render() } label: { Label(model.rendering ? "Stop Final Render" : "Render Final Video", systemImage: model.rendering ? "stop.fill" : "film") }
                .help("The whole project at full size, in the formats chosen below, into the folder \(model.renderDir.lastPathComponent). What plays here is only a preview.")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    /// What is on screen now; while a new size renders, the old video stays until it is ready.
    private var status: String {
        let full = model.videoSize(100)
        let shown = model.videoURL == nil ? model.videoPercent : model.videoRenderedPercent
        let size = model.videoSize(shown)
        if model.videoRendering, model.videoURL != nil, shown != model.videoPercent {
            return "\(size) → \(model.videoSize(model.videoPercent))"
        }
        return shown == 100 ? "\(size), native size" : "\(size) of \(full)"
    }
}

/// Plays the preview video in a loop and keeps the model's playhead on the video's time (and back).
struct LoopingPlayer: NSViewRepresentable {
    let url: URL
    let model: AppModel
    var ahead = 0.0             // the sound before its picture, seconds (SoundShift.swift)
    var bare = false            // enlarged: its own controls would lie somewhere outside, the ones of the timeline stay

    final class Coordinator {
        var url: URL?
        var ahead = 0.0
        var player: AVPlayer?
        var timeObserver: Any?
        var endObserver: NSObjectProtocol?

        /// While the sound is being moved there is no player yet.
        var shifting: Task<Void, Never>?
        var waiting = true
        var wantsPlay: Bool {
            get { shifting != nil ? waiting : (player?.rate ?? 0) > 0 }
            set { waiting = newValue }
        }

        func teardown() {
            shifting?.cancel(); shifting = nil
            if let o = timeObserver { player?.removeTimeObserver(o) }
            if let o = endObserver { NotificationCenter.default.removeObserver(o) }
            player?.pause()
            timeObserver = nil; endObserver = nil; player = nil
        }
        deinit { teardown() }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ v: AVPlayerView, coordinator: Coordinator) { coordinator.teardown() }

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .floating
        v.showsFullScreenToggleButton = true
        load(v, context)
        return v
    }

    func updateNSView(_ v: AVPlayerView, context: Context) {
        let c = context.coordinator, style: AVPlayerViewControlsStyle = bare ? .none : .floating
        if v.controlsStyle != style { v.controlsStyle = style }
        if c.url != url { load(v, context) } else if c.ahead != ahead { load(v, context, playing: c.wantsPlay) }
    }

    private func load(_ v: AVPlayerView, _ context: Context, playing: Bool = true) {
        let c = context.coordinator
        c.teardown()
        c.url = url; c.ahead = ahead
        guard ahead != 0 else { return play(AVPlayerItem(url: url), v, c, playing) }
        // the sound is moved first; the old picture stands until then
        c.wantsPlay = playing
        c.shifting = Task { @MainActor in
            let item = await SoundShift.item(url, ahead: ahead) ?? AVPlayerItem(url: url)
            if !Task.isCancelled { play(item, v, c, c.wantsPlay) }
        }
    }

    private func play(_ item: AVPlayerItem, _ v: AVPlayerView, _ c: Coordinator, _ playing: Bool) {
        c.shifting = nil
        let p = Speakers.player(item)
        p.actionAtItemEnd = .pause; p.isMuted = model.quiet
        c.endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                               object: item, queue: .main) { [weak p] _ in
            p?.seek(to: .zero); p?.play()
        }
        let model = self.model
        c.timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak p] t in
            guard let p else { return }
            MainActor.assumeIsolated { model.videoTick(t.seconds, playing: p.rate > 0) }
        }
        c.player = p
        v.player = p
        model.videoPlayer = p
        // start where the playhead is
        let start = model.videoRange.map { $0.contains(model.time) ? model.time : $0.lowerBound } ?? model.time
        p.seek(to: CMTime(seconds: max(start - model.videoOffset, 0), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if playing { p.play() }
    }
}

// MARK: - Timeline strip

struct TimelineStrip: View {
    @EnvironmentObject var model: AppModel
    private let labelWidth: CGFloat = 150
    private let rowHeight: CGFloat = 20
    private let slideHeight: CGFloat = 42
    private let pieceHeight: CGFloat = 26
    @State private var held: (seen: Double?, heard: Double?) = (3, nil)     // how long the files are that are being dragged over the tracks
    private let edge: CGFloat = 8                  // over the highest and under the lowest track: files let go there get a new one
    @State private var hover = CGPoint.zero

    struct Row: Identifiable {
        let id: String
        let layerID: Layer.ID
        let region: Int?
        let title: String
        let spans: Spans
    }

    /// A track: its number and the indices of its layers.
    struct Lane { let n: Int, items: [Int] }

    /// The tracks, the highest first.
    private var lanes: [Lane] {
        let on = Dictionary(grouping: model.scene.rows.sorted { $0.key < $1.key }, by: \.value)
        return model.scene.trackNumbers.map { Lane(n: $0, items: on[$0]?.map(\.key) ?? []) }
    }
    private func height(_ lane: Lane) -> CGFloat { lane.items.contains { model.scene.layers[safe: $0]?.isSlide ?? false } ? slideHeight : pieceHeight }

    /// The regions of the selected picture, when it is cut into slices.
    private var regions: [Row] {
        guard let i = model.selectedIndex, let lb = model.layout[safe: i], lb.sliced, let l = model.scene.layers[safe: i] else { return [] }
        let b = model.layerBinding(l.id)
        return lb.units.indices.map { r in
            Row(id: "\(l.id)-\(r)", layerID: l.id, region: r, title: regionName(r, rows: b.regionRows, cols: b.regionCols),
                spans: model.spans(layer: l.d, units: 1, region: b.region(r).wrappedValue))
        }
    }

    var body: some View {
        let lanes = self.lanes, regions = self.regions, laneOfZones = ZoneLane.height(model.scene, above: model.zonesAbove.count)
        VStack(spacing: 0) {
            GeometryReader { geo in
                let view = max(geo.size.width - labelWidth - 12, 10)
                let dur = max(model.timelineLength, 0.01)
                let w = view * CGFloat(model.timelineZoom)                 // the whole duration; `view` of it is on screen
                let shift = CGFloat(model.timelineScroll / dur) * w
                VStack(spacing: 0) {
                TimeRuler(width: w, duration: dur, labelWidth: labelWidth, view: view, shift: shift)
                    .overlay(alignment: .topLeading) { cutOff(w, view, shift, dur) }
                    .overlay(alignment: .topLeading) { playhead(w, view, shift, dur) }
                if model.marksExpanded {
                    MarkLanes(width: w, duration: dur, labelWidth: labelWidth, view: view, shift: shift)
                        .padding(.top, 1)
                        .overlay(alignment: .topLeading) { cutOff(w, view, shift, dur) }
                        .overlay(alignment: .bottomLeading) {      // in the lane of the marks, the lowest, and not in the shade itself
                            ZoneFlag(width: w, duration: dur).frame(width: w, height: MarkLanes.laneHeight, alignment: .topLeading).modifier(FlagWindow(width: view, shift: shift)).offset(x: labelWidth)
                        }
                        .overlay(alignment: .topLeading) { playhead(w, view, shift, dur) }
                        .overlay(alignment: .topLeading) { range(w, view, shift, dur) }
                    Divider()
                }
                if laneOfZones > 0 {
                    ZoneLane(width: w, duration: dur, labelWidth: labelWidth, view: view, shift: shift)
                        .overlay(alignment: .topLeading) { cutOff(w, view, shift, dur) }
                        .overlay(alignment: .topLeading) { playhead(w, view, shift, dur) }
                        .overlay(alignment: .topLeading) { range(w, view, shift, dur) }
                    Divider()
                }
                ScrollView(.vertical) {
                    VStack(spacing: 2) {
                        tracks(lanes, width: w, duration: dur, view: view, shift: shift)
                        ForEach(regions) { row in rowView(row, width: w, duration: dur, view: view, shift: shift) }
                    }
                }
                .overlay(alignment: .topLeading) { cutOff(w, view, shift, dur) }
                .overlay(alignment: .topLeading) { range(w, view, shift, dur) }
                .overlay(alignment: .topLeading) {
                    // marks of the open slide: thin lines across the rows (names are in the mark lanes)
                    if !model.hiddenMarkLayers.contains(.app) {
                        ZStack(alignment: .topLeading) {
                            ForEach(model.scene.markers) { m in
                                Rectangle().fill(Color.yellow.opacity(0.7)).frame(width: 1)
                                    .offset(x: CGFloat(min(m.t, dur) / dur) * w)
                            }
                            ForEach(model.scene.quickMarks) { m in
                                Rectangle().fill(QuickMark.color.opacity(0.7)).frame(width: 1)
                                    .offset(x: CGFloat(min(m.t, dur) / dur) * w)
                            }
                        }
                        .modifier(TimeWindow(width: view, shift: shift)).offset(x: labelWidth).allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topLeading) { playhead(w, view, shift, dur) }
                if model.timelineZoom > 1.001 { TimelineScroller(view: view, label: labelWidth) }
                }
                .background(TimelineWheel(model: model, label: labelWidth))
            }
        }
        .frame(height: min(max(lanes.reduce(0) { $0 + height($1) + 2 }, slideHeight) + 2 * edge + CGFloat(regions.count) * (rowHeight + 2) + 2 + TimeRuler.height + 2, 260)
               + (model.marksExpanded ? CGFloat(model.markLayers.count) * (MarkLanes.laneHeight + 1) + 3 : 0)
               + (laneOfZones > 0 ? laneOfZones + 1 : 0) + (model.timelineZoom > 1.001 ? TimelineScroller.height : 0))
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: model.time) { _, _ in model.followPlayhead() }
        .onChange(of: model.timelineLength) { was, now in      // zoomed in, a second stays as wide as it was
            if model.timelineZoom > 1.001, was > 0 { model.timelineZoom = (model.timelineZoom * now / was).clamped(1, AppModel.maxZoom) }
            model.scrollTimeline(to: model.timelineScroll)
        }
    }

    private func playhead(_ w: CGFloat, _ view: CGFloat, _ shift: CGFloat, _ dur: Double) -> some View {
        let x = CGFloat(model.time / dur) * w - shift
        return Rectangle().fill(Color.red).frame(width: 1.5)
            .offset(x: labelWidth + x)
            .opacity(x >= -1 && x <= view + 1 ? 1 : 0)
            .allowsHitTesting(false)
    }

    /// What is not seen outside, and what lies after the active zone.
    @ViewBuilder private func cutOff(_ w: CGFloat, _ view: CGFloat, _ shift: CGFloat, _ dur: Double) -> some View {
        TrimShade(seen: model.seenPart, zone: model.zoneEnd, width: w, duration: dur)
            .modifier(TimeWindow(width: view, shift: shift)).offset(x: labelWidth).allowsHitTesting(false)
    }

    @ViewBuilder private func range(_ w: CGFloat, _ view: CGFloat, _ shift: CGFloat, _ dur: Double) -> some View {
        if let r = model.previewRange {
            RangeBand(range: r, width: w, duration: dur)
                .modifier(TimeWindow(width: view, shift: shift)).offset(x: labelWidth).allowsHitTesting(false)
        }
    }

    /// Pieces side by side on tracks. All tracks are one view, so a dragged piece can change its track.
    private func tracks(_ lanes: [Lane], width w: CGFloat, duration dur: Double, view: CGFloat, shift: CGFloat) -> some View {
        let layers = model.scene.layers, spans = model.scene.pieces
        let highs = lanes.map(height), tops = highs.indices.map { n in highs[..<n].reduce(edge) { $0 + $1 + 2 } }
        let laneOf = Dictionary(lanes.enumerated().flatMap { n, l in l.items.map { ($0, n) } }) { a, _ in a }
        let seen = lanes.filter { $0.n >= 0 }.count
        /// The track at a height, 0 = the lowest of the pictures, the sounds under it from -1 on; over the highest and under the lowest there is room for a new one.
        func track(_ y: CGFloat) -> Int { y < edge ? seen : y > (tops.last ?? 0) + (highs.last ?? 0) + 2 ? min(lanes.last?.n ?? 0, 0) - 1 : lanes[safe: tops.lastIndex { $0 <= y } ?? 0]?.n ?? -1 }
        /// The time at a place, or the mark or edge right beside it.
        func moment(_ x: CGFloat) -> Double {
            let t = (Double(x / w) * dur).clamped(0, dur), near = model.snapPoints(except: Layer.ID(), in: model.scene).min { abs($0 - t) < abs($1 - t) }
            return near.flatMap { abs($0 - t) * Double(w) / dur <= 7 ? $0 : nil } ?? t
        }
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 2) { ForEach(lanes.indices, id: \.self) { n in label(lanes[n], height: highs[n]) } }
                .frame(width: labelWidth, alignment: .leading).padding(.top, edge)
            ZStack(alignment: .topLeading) {
                ForEach(lanes.indices, id: \.self) { n in
                    Rectangle().fill(model.landing?.contains { !$0.fresh && $0.track == lanes[n].n } == true ? Color.accentColor.opacity(0.3) : lanes[n].n < 0 ? Color.green.opacity(0.07) : Color.secondary.opacity(0.08)).frame(width: w, height: highs[n]).offset(y: tops[n])
                }
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        if model.mode == .edit { model.mode = .animate }
                        model.time = (Double(v.location.x / w) * dur).clamped(0, dur)
                    })
                    .onContinuousHover { if case .active(let p) = $0 { hover = p } }
                    .contextMenu {
                        let g = lanes.isEmpty ? nil : model.closable(on: track(hover.y), at: Double(hover.x / w) * dur)
                        Button("Close This Gap") { if let g { model.closeGap(g) } }.disabled(g == nil)
                    }
                ForEach(laneOf.keys.sorted().compactMap { i in layers[safe: i].map { (i: i, l: $0) } }, id: \.l.id) { i, l in
                    let n = laneOf[i] ?? 0, units = model.layout[safe: i].map { $0.sliced ? 1 : $0.units.count } ?? 1
                    PieceBlock(layer: l, span: spans[i] ?? 0...dur, spans: l.isSlide || l.isSound || l.type == "lyrics" ? nil : model.spans(layer: l.d, units: units, region: nil),
                               pps: Double(w) / dur, height: highs[n], trackAt: { up in track(tops[n] + highs[n] / 2 - up) })
                        .offset(y: tops[n])
                }
                ForEach(model.landing ?? [], id: \.sound) { l in
                    // the outline of what is held: on the track, or between two tracks where a new one would be
                    let n = lanes.firstIndex { $0.n == l.track }, bottom = (tops.last ?? edge) + (highs.last ?? 0) + 1
                    let between = l.sound ? n.map { tops[$0] - 1 } ?? bottom : lanes.lastIndex { $0.n >= l.track }.map { tops[$0] + highs[$0] + 1 } ?? edge - 1
                    let high: CGFloat = l.fresh ? 10 : n.map { highs[$0] } ?? 10
                    RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(l.fresh ? 0.55 : 0.25)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                        .frame(width: max(CGFloat((l.span.upperBound - l.span.lowerBound) / dur) * w, 4), height: high)
                        .offset(x: CGFloat(l.span.lowerBound / dur) * w, y: l.fresh ? between - high / 2 : n.map { tops[$0] } ?? 0).allowsHitTesting(false)
                }
            }
            .frame(width: w, height: max((tops.last ?? edge) + (highs.last ?? 0), slideHeight) + edge, alignment: .topLeading)
            .coordinateSpace(name: "timeline")
            .background(Color.accentColor.opacity(model.landing != nil && (lanes.isEmpty || model.dropsMakeSlides) ? 0.12 : 0))
            .imageDrop(hover: { files, at in
                if !files.isEmpty { Task { held = await Task.detached { AppModel.lengths(files) }.value } }
                guard let at else { held = (3, nil); model.landing = nil; return }
                let to = model.dropsMakeSlides || lanes.isEmpty ? [] : model.landings(held, at: moment(at.x), over: track(at.y))
                if to != model.landing { model.landing = to }
            }, at: { files, at in
                model.drop(files, at: moment(at.x), track: lanes.isEmpty ? nil : track(at.y))
            })
            .modifier(TimeWindow(width: view, shift: shift))
            Spacer(minLength: 0)
        }
    }

    private func label(_ lane: Lane, height: CGFloat) -> some View {
        let ls = lane.items.compactMap { model.scene.layers[safe: $0] }, placed = ls.contains(where: model.scene.isPlaced), kind = model.scene.behavior, slides = ls.allSatisfy(\.isSlide), sounds = lane.n < 0
        return HStack(spacing: 4) {
            Image(systemName: placed ? SceneDoc.icon(kind) : ls.count == 1 ? ls[0].icon : ls.isEmpty ? (sounds ? "waveform" : "rectangle.dashed") : slides ? "rectangle.stack" : sounds ? "waveform" : "square.stack.3d.down.right").font(.system(size: 9)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(ls.count == 1 ? ls[0].title : ls.isEmpty ? "Empty" : placed ? "\(SceneDoc.title(kind)) (\(ls.count))" : "\(slides ? "Slides" : sounds ? "Sounds" : "Pieces") (\(ls.count))")
                    .font(.caption).foregroundStyle(ls.isEmpty ? .secondary : .primary).lineLimit(1).truncationMode(.tail)
                if placed, ls.count == 1 { Text(model.scene.hasPanels ? "panel" : "Carousel").font(.system(size: 9)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if model.canRemoveTrack(lane.n) {
                Button { model.removeTrack(lane.n) } label: { Image(systemName: "xmark").font(.system(size: 8)).frame(width: 13).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).help("Remove this empty track").accessibilityLabel("Remove Track")
            }
            TrackButtons(n: lane.n, ids: Set(ls.map(\.id)))
        }
        .frame(width: labelWidth - 8, height: height, alignment: .leading)
        .padding(.leading, 8)
        .contentShape(Rectangle())
        .onTapGesture { model.selected = Set(ls.map(\.id)) }
        .contextMenu { TrackMenu(n: lane.n) }
    }

    private func rowView(_ row: Row, width w: CGFloat, duration dur: Double, view: CGFloat, shift: CGFloat) -> some View {
        let selected = model.selected.contains(row.layerID) && model.selectedRegion == row.region
        func x(_ t: Double) -> CGFloat { CGFloat(t / dur) * w }
        func bar(_ r: ClosedRange<Double>?, _ c: Color) -> some View {
            Group {
                if let r {
                    RoundedRectangle(cornerRadius: 3).fill(c)
                        .frame(width: max(x(r.upperBound) - x(r.lowerBound), 3), height: rowHeight - 6)
                        .offset(x: x(r.lowerBound))
                }
            }
        }
        return HStack(spacing: 0) {
            HStack(spacing: 4) {
                Spacer().frame(width: 12)
                Text(row.title).font(.caption).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .frame(width: labelWidth - 8, alignment: .leading)
            .padding(.leading, 8)
            .contentShape(Rectangle())
            .onTapGesture { pick(row) }

            ZStack(alignment: .leading) {
                Rectangle().fill(Color.secondary.opacity(0.08))
                RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.18))
                    .frame(width: max(x(row.spans.visible.upperBound) - x(row.spans.visible.lowerBound), 2), height: rowHeight - 6)
                    .offset(x: x(row.spans.visible.lowerBound))
                bar(row.spans.idle, Color.green.opacity(0.45))
                bar(row.spans.enter, Color.blue.opacity(0.8))
                bar(row.spans.exit, Color.orange.opacity(0.85))
            }
            .frame(width: w, height: rowHeight)
            .opacity(model.layers([row.layerID]).first?.isGone == true ? 0.35 : 1)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if model.mode == .edit { model.mode = .animate }
                        model.time = (Double(v.location.x / w) * dur).clamped(0, dur)
                    }
            )
            .modifier(TimeWindow(width: view, shift: shift))
            Spacer(minLength: 0)
        }
        .contextMenu { LayerMenu(ids: model.selected.contains(row.layerID) ? model.selected : [row.layerID]) }
        .background(selected ? Color.accentColor.opacity(0.18) : Color.clear)
    }

    private func pick(_ row: Row) {
        model.selection = row.layerID
        model.selectedRegion = row.region
    }
}

/// Under a timeline that is wider than its room: which part of it is seen. Drag it, or click beside it to turn a page.
struct TimelineScroller: View {
    @EnvironmentObject var model: AppModel
    static let height: CGFloat = 13
    let view: CGFloat
    let label: CGFloat
    @State private var from: Double?

    /// (left edge, width) of the part that is seen, on a bar `w` wide.
    static func thumb(_ w: CGFloat, zoom: Double, scroll: Double, duration: Double) -> (x: CGFloat, w: CGFloat) {
        let long = max(w / CGFloat(max(zoom, 1)), 24), room = max(duration - duration / zoom, 0.0001)
        return ((w - long) * CGFloat((scroll / room).clamped(0, 1)), long)
    }

    var body: some View {
        let dur = max(model.timelineLength, 0.01), t = Self.thumb(view, zoom: model.timelineZoom, scroll: model.timelineScroll, duration: dur), part = dur / model.timelineZoom
        ZStack(alignment: .leading) {
            Capsule().fill(Color.secondary.opacity(0.12)).frame(width: view, height: 7)
            Capsule().fill(Color.secondary.opacity(from == nil ? 0.5 : 0.75)).frame(width: t.w, height: 7).offset(x: t.x)
        }
        .frame(width: view, height: Self.height).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                if from == nil {
                    from = model.timelineScroll
                    if v.startLocation.x < t.x || v.startLocation.x > t.x + t.w { from = model.timelineScroll + (v.startLocation.x < t.x ? -part : part); model.scrollTimeline(to: from!); from = model.timelineScroll }
                }
                if abs(v.translation.width) > 1 { model.scrollTimeline(to: from! + Double(v.translation.width / max(view - t.w, 1)) * (dur - part)) }
            }
            .onEnded { _ in from = nil })
        .help("The part of the timeline that is seen. Drag to move along it.")
        .padding(.leading, label).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Time ruler on top of the layer rows: drag it to move the playhead without touching the selection.
/// Shows the open slide's own time (0 = its start); where that is in the project is in the label column.
struct TimeRuler: View {
    @EnvironmentObject var model: AppModel
    static let height: CGFloat = 18
    let width: CGFloat
    let duration: Double
    let labelWidth: CGFloat
    let view: CGFloat
    let shift: CGFloat
    @State private var hoverT: Double = 0
    @State private var dragFrom: Double?

    private var step: Double {
        let pps = Double(width) / duration
        for s in [0.1, 0.5, 1, 2, 5, 10, 15, 30, 60] where s * pps >= 44 { return s }
        return 120
    }

    /// Only the marks on screen are drawn: a zoomed song would have thousands.
    private var ticks: ClosedRange<Int> {
        let pps = Double(width) / duration
        let a = Int(Double(shift) / pps / step), b = Int(min(Double(shift + view) / pps, duration) / step)
        return max(a, 0)...max(a, b, 0)
    }

    var body: some View {
        let start = model.timelineOrigin
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { model.marksExpanded.toggle() } label: {
                    Image(systemName: model.marksExpanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(model.marksExpanded ? "Collapse the mark lanes into triangles on the ruler" : "Show the mark lanes with names")
                Text(model.trail.isEmpty ? "Time" : "Slide time · 0 = \(clock(start))")
                    .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                AddTrackMenu()
                Button { model.split() } label: { Image(systemName: "scissors").font(.system(size: 10)) }
                    .buttonStyle(.plain).disabled(!model.canSplitSelected).opacity(model.canSplitSelected ? 1 : 0.35)
                    .help("Split the selected piece at the playhead (⌘B)")
            }
                .frame(width: labelWidth - 8, alignment: .leading)
                .padding(.leading, 8)
                .help(model.trail.isEmpty ? "Time in the project" : "Times here count from the start of this slide. In the whole project that is \(clock(start)).")
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.secondary.opacity(0.12))
                if let r = model.previewRange {
                    RangeBand(range: r, width: width, duration: duration, height: Self.height, strong: true)
                }
                if !model.marksExpanded {
                    MarkTicks(width: width, duration: duration, height: Self.height)
                }
                TroubleTicks(width: width, duration: duration, height: Self.height).zIndex(1)
                ForEach(ticks, id: \.self) { n in
                    let t = Double(n) * step, x = CGFloat(t / duration) * width
                    Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: 6)
                        .offset(x: x, y: Self.height - 6)
                    Text(clock(t)).font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize().offset(x: x + 2, y: 1)
                }
            }
            .frame(width: width, height: Self.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { hoverT = (Double(p.x / width) * duration).clamped(0, duration) }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let t = (Double(v.location.x / width) * duration).clamped(0, duration)
                    hoverT = t
                    if NSEvent.modifierFlags.contains(.option) {
                        // ⌥-drag marks a preview range
                        let from = dragFrom ?? (Double(v.startLocation.x / width) * duration).clamped(0, duration)
                        dragFrom = from
                        model.setRange(from, t)
                        return
                    }
                    if model.mode == .edit { model.mode = .animate }
                    model.time = t
                }
                .onEnded { _ in dragFrom = nil })
            .contextMenu { RangeMenu(at: hoverT) }
            .modifier(TimeWindow(width: view, shift: shift))
            .help("Drag to move the playhead. ⌥-drag or right-click to set a preview range: Video mode then renders only that part.")
            Spacer(minLength: 0)
        }
        .frame(height: Self.height)
    }
}

/// 75.5 → "1:15.5", 8 → "8s"
func clock(_ t: Double) -> String {
    if t < 60 { return t == t.rounded() ? "\(Int(t))s" : String(format: "%.1fs", t) }
    let m = Int(t) / 60, sec = t - Double(m * 60)
    return sec == sec.rounded() ? String(format: "%d:%02d", m, Int(sec)) : String(format: "%d:%04.1f", m, sec)
}

/// The preview range drawn on a timeline. Without a height it fills the view it lies on.
struct RangeBand: View {
    let range: ClosedRange<Double>
    let width: CGFloat
    let duration: Double
    var height: CGFloat? = nil
    var strong = false

    var body: some View {
        let x0 = CGFloat(range.lowerBound / duration) * width
        let x1 = CGFloat(range.upperBound / duration) * width
        Rectangle().fill(Color.accentColor.opacity(strong ? 0.35 : 0.08))
            .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor).frame(width: 1.5) }
            .overlay(alignment: .trailing) { Rectangle().fill(Color.accentColor).frame(width: 1.5) }
            .frame(width: max(x1 - x0, 2), height: height)
            .offset(x: x0)
            .allowsHitTesting(false)
    }
}
