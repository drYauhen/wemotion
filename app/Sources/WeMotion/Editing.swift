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
        playing = false
        switch mode {
        case .edit, .animate: schedulePreview()
        case .video: ensureVideo()
        }
    }

    // MARK: selection on the canvas

    /// Picks the frontmost layer under a point (scene pixels); for a sliced image also the region.
    func hit(_ p: CGPoint) -> (Layer.ID, Int?)? {
        for i in scene.layers.indices.reversed() where i < layout.count {
            let lb = layout[i], l = scene.layers[i]
            if l.isLocked || l.isGone { continue }
            // a slide is on the canvas only in its own time
            if l.isSlide, let a = scene.starts[i], !(a..<(a + scene.length(l))).contains(time) { continue }
            guard lb.box.contains(p) else { continue }
            if lb.sliced, let r = lb.units.firstIndex(where: { $0.contains(p) }) { return (scene.layers[i].id, r) }
            if !lb.sliced { return (scene.layers[i].id, nil) }
        }
        return nil
    }

    func select(at p: CGPoint) {
        guard let (id, region) = hit(p) else { selection = nil; return }
        selection = id
        selectedRegion = region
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
        case "text":
            d["size"] = .number(max(4, ((o["size"]?.double ?? 160) * f).rounded()))
        case "shape":
            let sz = o["size"]?.array?.compactMap { $0.double } ?? [400, 40]
            d["size"] = .array(sz.map { .number(max(1, ($0 * f).rounded())) })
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
        let visit = scene.visitSpan(d), zero = visit?.lowerBound ?? 0, start = zero + (d["start"]?.double ?? 0)      // the times of a visit's layer count from the visit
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
            let t0 = o["at"]?.double.map { $0 + zero } ?? scene.duration
            let t1 = t0 + Double(n - 1) * (ownOut ? 0 : (o["stagger"]?.double ?? 0)) + (o["duration"]?.double ?? naturalDuration(o) ?? 0.4)
            exit = t0...max(t1, t0)
        }
        if anim("idle").0 != nil {
            let a = enter?.upperBound ?? start, b = exit?.lowerBound ?? scene.duration
            if b > a { idle = a...b }
        }
        let vEnd = min(exit?.upperBound ?? visit?.upperBound ?? scene.duration, scene.duration)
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
            if let r = range { extra += ["--range", String(format: "%.3f-%.3f", r.lowerBound, r.upperBound)] }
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
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                LoopingPlayer(url: u, model: model)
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

    final class Coordinator {
        var url: URL?
        var player: AVPlayer?
        var timeObserver: Any?
        var endObserver: NSObjectProtocol?

        func teardown() {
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
        if context.coordinator.url != url { load(v, context) }
    }

    private func load(_ v: AVPlayerView, _ context: Context) {
        let c = context.coordinator
        c.teardown()
        let p = AVPlayer(url: url)
        p.actionAtItemEnd = .pause
        c.endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                               object: p.currentItem, queue: .main) { [weak p] _ in
            p?.seek(to: .zero); p?.play()
        }
        let model = self.model
        c.timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak p] t in
            guard let p else { return }
            MainActor.assumeIsolated { model.videoTick(t.seconds, playing: p.rate > 0) }
        }
        c.player = p; c.url = url
        v.player = p
        model.videoPlayer = p
        // start where the playhead is
        let start = model.videoRange.map { $0.contains(model.time) ? model.time : $0.lowerBound } ?? model.time
        p.seek(to: CMTime(seconds: max(start - model.videoOffset, 0), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        p.play()
    }
}

// MARK: - Timeline strip

struct TimelineStrip: View {
    @EnvironmentObject var model: AppModel
    private let labelWidth: CGFloat = 150
    private let rowHeight: CGFloat = 20
    private let slideHeight: CGFloat = 42

    struct Row: Identifiable {
        let id: String
        let layerID: Layer.ID
        let region: Int?
        let title: String
        let spans: Spans
        let indent: Bool
        var lanes: [[Int]] = []   // rows of slides, the front one first: layer indices
    }

    private var rows: [Row] {
        var out: [Row] = []
        let layers = model.scene.layers, groups = model.scene.slideGroups, at = model.scene.rows
        for i in layers.indices.reversed() {
            let l = layers[i]
            if l.isZone { continue }   // they have a lane of their own
            if l.isSlide {   // neighbours in the list share rows (Rows.swift)
                guard let g = groups.firstIndex(where: { $0.last == i }) else { continue }
                let lanes = Dictionary(grouping: groups[g]) { at[$0] ?? 0 }.sorted { $0.key > $1.key }.map(\.value)
                out.append(Row(id: "slides-\(g)", layerID: l.id, region: nil, title: "", spans: Spans(visible: 0...0), indent: false, lanes: lanes))
                continue
            }
            let lb = i < model.layout.count ? model.layout[i] : nil
            let units = lb?.units.count ?? 1
            out.append(Row(id: "\(l.id)", layerID: l.id, region: nil, title: l.title,
                           spans: model.spans(layer: l.d, units: lb?.sliced == true ? 1 : units, region: nil), indent: false))
            if lb?.sliced == true {
                let b = model.layerBinding(l.id)
                for r in 0..<units {
                    out.append(Row(id: "\(l.id)-\(r)", layerID: l.id, region: r,
                                   title: regionName(r, rows: b.regionRows, cols: b.regionCols),
                                   spans: model.spans(layer: l.d, units: 1, region: b.region(r).wrappedValue), indent: true))
                }
            }
        }
        return out
    }

    var body: some View {
        let rows = self.rows, laneOfZones = ZoneLane.height(model.scene, above: model.zonesAbove.count)
        VStack(spacing: 0) {
            GeometryReader { geo in
                let view = max(geo.size.width - labelWidth - 12, 10)
                let dur = max(model.scene.duration, 0.01)
                let w = view * CGFloat(model.timelineZoom)                 // the whole duration; `view` of it is on screen
                let shift = CGFloat(model.timelineScroll / dur) * w
                VStack(spacing: 0) {
                TimeRuler(width: w, duration: dur, labelWidth: labelWidth, view: view, shift: shift)
                    .overlay(alignment: .topLeading) { playhead(w, view, shift, dur) }
                if model.marksExpanded {
                    MarkLanes(width: w, duration: dur, labelWidth: labelWidth, view: view, shift: shift)
                        .padding(.top, 1)
                        .overlay(alignment: .topLeading) { playhead(w, view, shift, dur) }
                        .overlay(alignment: .topLeading) { range(w, view, shift, dur) }
                    Divider()
                }
                if laneOfZones > 0 {
                    ZoneLane(width: w, duration: dur, labelWidth: labelWidth, view: view, shift: shift)
                        .overlay(alignment: .topLeading) { playhead(w, view, shift, dur) }
                        .overlay(alignment: .topLeading) { range(w, view, shift, dur) }
                    Divider()
                }
                ScrollView(.vertical) {
                    VStack(spacing: 2) {
                        ForEach(rows) { row in
                            if row.lanes.isEmpty { rowView(row, width: w, duration: dur, view: view, shift: shift) }
                            else { slideRows(row, width: w, duration: dur, view: view, shift: shift) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .overlay(alignment: .topLeading) { range(w, view, shift, dur) }
                .overlay(alignment: .topLeading) {
                    // marks of the open slide: thin lines across the rows (names are in the mark lanes)
                    if !model.hiddenMarkLayers.contains(.app) {
                        ZStack(alignment: .topLeading) {
                            ForEach(model.scene.markers) { m in
                                Rectangle().fill(Color.yellow.opacity(0.7)).frame(width: 1)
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
        .frame(height: min(rows.reduce(0) { $0 + ($1.lanes.isEmpty ? rowHeight + 2 : (slideHeight + 2) * CGFloat($1.lanes.count)) } + 10 + TimeRuler.height + 2, 230)
               + (model.marksExpanded ? CGFloat(MarkLayer.allCases.count) * (MarkLanes.laneHeight + 1) + 3 : 0)
               + (laneOfZones > 0 ? laneOfZones + 1 : 0) + (model.timelineZoom > 1.001 ? TimelineScroller.height : 0))
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: model.time) { _, _ in model.followPlayhead() }
        .onChange(of: model.scene.duration) { _, _ in model.scrollTimeline(to: model.timelineScroll) }
    }

    private func playhead(_ w: CGFloat, _ view: CGFloat, _ shift: CGFloat, _ dur: Double) -> some View {
        let x = CGFloat(model.time / dur) * w - shift
        return Rectangle().fill(Color.red).frame(width: 1.5)
            .offset(x: labelWidth + x)
            .opacity(x >= -1 && x <= view + 1 ? 1 : 0)
            .allowsHitTesting(false)
    }

    @ViewBuilder private func range(_ w: CGFloat, _ view: CGFloat, _ shift: CGFloat, _ dur: Double) -> some View {
        if let r = model.previewRange {
            RangeBand(range: r, width: w, duration: dur)
                .modifier(TimeWindow(width: view, shift: shift)).offset(x: labelWidth).allowsHitTesting(false)
        }
    }

    /// Slides side by side in rows, like clips on tracks. All rows are one view, so a dragged slide can change its row.
    private func slideRows(_ row: Row, width w: CGFloat, duration dur: Double, view: CGFloat, shift: CGFloat) -> some View {
        let layers = model.scene.layers, starts = model.scene.starts, step = slideHeight + 2
        let laneOf = Dictionary(row.lanes.enumerated().flatMap { n, l in l.map { ($0, n) } }) { a, _ in a }
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 2) {
                ForEach(row.lanes.indices, id: \.self) { n in
                    let lane = row.lanes[n]
                    HStack(spacing: 4) {
                        let placed = lane.contains { i in layers[safe: i].map(model.scene.isPlaced) ?? false }, kind = model.scene.behavior
                        Image(systemName: placed ? SceneDoc.icon(kind) : "rectangle.stack").font(.system(size: 9)).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(lane.count == 1 ? layers[safe: lane[0]]?.title ?? "" : placed ? "\(SceneDoc.title(kind)) (\(lane.count))" : "Slides (\(lane.count))")
                                .font(.caption).lineLimit(1).truncationMode(.tail)
                            if placed, lane.count == 1 { Text(model.scene.panelsKey != nil ? "panel" : "Carousel").font(.system(size: 9)).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 0)
                        StateButtons(ids: Set(lane.compactMap { layers[safe: $0]?.id }), size: 9)
                    }
                    .frame(width: labelWidth - 8, height: slideHeight, alignment: .leading)
                    .padding(.leading, 8)
                    .contentShape(Rectangle())
                    .onTapGesture { model.selected = Set(lane.compactMap { model.scene.layers[safe: $0]?.id }) }
                }
            }
            ZStack(alignment: .topLeading) {
                ForEach(row.lanes.indices, id: \.self) { n in
                    Rectangle().fill(Color.secondary.opacity(0.08)).frame(width: w, height: slideHeight).offset(y: CGFloat(n) * step)
                }
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        if model.mode == .edit { model.mode = .animate }
                        model.time = (Double(v.location.x / w) * dur).clamped(0, dur)
                    })
                ForEach(laneOf.keys.sorted().compactMap { i in layers[safe: i].map { (i: i, l: $0) } }, id: \.l.id) { i, l in
                    SlideBlock(layer: l, start: starts[i] ?? 0, pps: Double(w) / dur, height: slideHeight)
                        .offset(y: CGFloat(laneOf[i] ?? 0) * step)
                }
            }
            .frame(width: w, height: CGFloat(row.lanes.count) * step - 2, alignment: .topLeading)
            .coordinateSpace(name: "timeline")
            .modifier(TimeWindow(width: view, shift: shift))
            Spacer(minLength: 0)
        }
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
                if row.indent { Spacer().frame(width: 12) }
                Text(row.title).font(.caption).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if !row.indent { StateButtons(ids: [row.layerID], size: 9) }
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
        if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift), row.region == nil {
            if model.selected.contains(row.layerID), model.selected.count > 1 { model.selected.remove(row.layerID) }
            else { model.selected.insert(row.layerID) }
            return
        }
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
        let dur = max(model.scene.duration, 0.01), t = Self.thumb(view, zoom: model.timelineZoom, scroll: model.timelineScroll, duration: dur), part = dur / model.timelineZoom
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
