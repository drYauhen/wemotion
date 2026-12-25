import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Slides inside slides. The project is the root slide; a slide holds layers, and a layer can be a slide again.
// Every level is edited with the same tools: open a slide by double-click, go back through the path in the toolbar.
// A slide stands at a time of its own (`start`) or right after the slide before it (`gap`), see motion/slides.py.

extension AppModel {
    // MARK: moving between levels

    /// Opens a slide of the open timeline.
    func openSlide(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].isSlide else { return }
        if let n = scene.layers[i].shown.first {      // what is seen in it lies in a panel
            if let p = scene.layers.first(where: { !$0.isInset && $0.isSlide && $0.title == n }) { openSlide(p.id) }; return
        }
        playing = false
        let l = scene.layers[i]
        let local = time - (scene.starts[i] ?? 0) + l.slideFrom
        let inside = scene.opened(l)
        if mode == .video { mode = .animate }
        show(inside, trail: trail + [Opened(doc: scene, id: id)])
        time = (l.slideFrom...inside.duration).contains(local) ? local : max(thumbTime(inside), l.slideFrom)
        waiting = "Opening “\(l.title)”"
        if mode != .edit { mode = .edit }
        schedulePreview(); refreshSlideThumbs()
    }

    /// Goes back up to a level of the path: 0 = the root.
    func closeSlides(to depth: Int) {
        guard depth >= 0, depth < trail.count else { return }
        playing = false
        if mode == .video { mode = .animate }
        let atRoot = time + timelineOrigin
        let o = trail[depth]
        show(o.doc, trail: Array(trail.prefix(depth)))
        time = (atRoot - timelineOrigin).clamped(0, scene.duration)
        selected = [o.id]
        waiting = "Opening “\(pathNames.last ?? sceneName)”"
        if mode == .edit { mode = .animate }
        schedulePreview(); refreshSlideThumbs()
    }

    func openSelectedSlide() { if let id = selection { openSlide(id) } }

    // MARK: adding

    private var slideCount: Int { scene.layers.filter(\.isSlide).count }

    /// Puts new slides into the open one: after the selected slide, else at the end of the row, else at the playhead.
    /// They go under the lyrics, so the words stay on top.
    func insertSlides(_ new: [Layer]) {
        guard !new.isEmpty else { return }
        if scene.panelsKey != nil {
            scene.addPanels(new); selected = [new[0].id]
            if mode == .edit { mode = .animate }
            return
        }
        if scene.behavior == "relay" { scene.addToRelay(new); selected = [new[0].id]; if mode == .edit { mode = .animate }; return }
        let slides = scene.layers.indices.filter { scene.layers[$0].isSlide }
        let anchor = selectedIndex.flatMap { scene.layers[$0].isSlide ? $0 : nil } ?? slides.last { scene.layers[$0].inRow }
        var at = scene.topOfSlides, new = new
        if let a = anchor {
            at = a + 1
            let end = (scene.starts[a] ?? 0) + scene.layers[a].slideDuration
            for i in new.indices { if i > 0 || scene.layers[a].inRow { new[i].d["gap"] = .number(0) } else { new[i].setStart(end) } }
        } else {
            for i in new.indices { if i > 0 { new[i].d["gap"] = .number(0) } else { new[i].setStart(time) } }
        }
        // the row keeps flowing: a slide after the new ones moves along
        scene.layers.insert(contentsOf: new, at: at)
        selected = [new[0].id]
        if scene.props["duration"] == nil || time < (scene.starts[at] ?? 0) { time = (scene.starts[at] ?? 0).clamped(0, scene.duration) }
        if mode == .edit { mode = .animate }
    }

    func addBlankSlide() {
        var length = 3.0
        // on a song: until the end of the section under the playhead
        let anchored = selectedIndex.map { scene.layers[$0].isSlide } ?? false
        if !anchored, let s = songSections.first(where: { $0.start <= time + songOrigin && time + songOrigin < $0.end - 1 }) {
            length = s.end - time - songOrigin
        }
        insertSlides([.slide("Slide \(slideCount + 1)", duration: length)])
    }

    func chooseImageSlides() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true
        p.message = "Each image becomes a slide of its own"
        guard p.runModal() == .OK else { return }
        addImageSlides(p.urls)
    }

    /// One slide per image, in file name order.
    @discardableResult
    func addImageSlides(_ urls: [URL]) -> Bool {
        let files = urls.filter(ImageDrop.isImage)
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !files.isEmpty else { return false }
        insertSlides(files.map {
            .slide($0.deletingPathExtension().lastPathComponent, duration: 3, layers: [mediaLayer($0, canvas: scene.width, scene.height)])
        })
        return true
    }

    /// Files dropped on the canvas: new slides where there are slides already, layers otherwise.
    @discardableResult
    func dropImages(_ urls: [URL]) -> Bool {
        slideCount > 0 && mode != .edit ? addImageSlides(urls) : addImages(urls)
    }

    // MARK: turning layers into a slide and back

    /// Selected layers become one slide in the same place. The picture stays as it was.
    func makeSlide() {
        let picked = scene.layers.indices.filter { selected.contains(scene.layers[$0].id) }
        guard let last = picked.last else { return }
        let top = picked.last { !scene.layers[$0].isZone } ?? min(scene.topOfSlides, last)     // zones go in with the rest, the slide lies among the layers
        let starts = scene.starts
        var inside: [Layer] = []
        for i in picked {
            var l = scene.layers[i]
            // a slide whose neighbour stays outside keeps its time, not its place in the row
            if l.isSlide, l.inRow, let a = starts[i] {
                let before = scene.layers.indices.last { $0 < i && scene.layers[$0].isSlide }
                if before.map({ !picked.contains($0) }) ?? false { l.setStart(a) }
            }
            if l.isSlide { l.dropMarkerPins() }   // the markers stay outside
            inside.append(l)
        }
        var s = Layer.slide("Slide \(slideCount + 1)", duration: scene.duration, layers: inside)
        s.setStart(0)
        let gone = Set(inside.map(\.id)), below = scene.layers[..<top].filter { !gone.contains($0.id) }.count
        scene.rearrange { ls in
            ls.removeAll { gone.contains($0.id) }
            ls.insert(s, at: below)
        }
        selected = [s.id]
    }

    /// A slide can be taken apart when its layers would look the same outside: it starts with the open timeline
    /// and has no motion or place of its own.
    func canUnpack(_ l: Layer) -> Bool {
        guard l.isSlide, let i = scene.layers.firstIndex(where: { $0.id == l.id }) else { return false }
        return abs((scene.starts[i] ?? 0) - l.slideFrom) < 0.0005 && scene.content(l).d["size"] == nil
            && ["in", "idle", "out", "move", "effects", "position", "scale", "ground_shadow", "transition", "strip", "collage", "edge", "inset", "shape", "in_panels", "in_carousel", "in_relay", "place"].allSatisfy { l.d[$0] == nil }
            && scene.opened(l).behavior.isEmpty && scene.content(l).d["inside_effects"] == nil && !scene.isPanel(l) && scene.ownSong(l) == nil && scene.content(l).d["styles"] == nil
    }

    func unpackSlide(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), canUnpack(scene.layers[i]) else { return }
        let inner = scene.opened(scene.layers[i])
        var out = inner.layers
        for (k, a) in inner.starts { if out[k].inRow { out[k].setStart(a) }; out[k].dropMarkerPins() }
        for k in out.indices where out[k].isZone {   // outside it lasts no longer than the slide did
            let s = out[k].zoneSpan(inner.duration); out[k].setZoneSpan(max(s.start, scene.layers[i].slideFrom), min(s.end, inner.duration), scene.duration)
        }
        scene.rearrange { $0.replaceSubrange(i...i, with: out) }
        selected = Set(out.map(\.id))
    }

    // MARK: moving and trimming on the timeline

    enum SlideDrag { case move, trimStart, trimEnd }

    /// Applies a drag of `dt` seconds to the slide, counted from how the scene was when the drag began.
    func dragSlide(_ id: Layer.ID, _ kind: SlideDrag, by dt: Double, from origin: SceneDoc, snap: Double) {
        guard let i = origin.layers.firstIndex(where: { $0.id == id }), let start = origin.starts[i] else { return }
        let o = origin.layers[i], long = origin.length(o), end = start + long, zero = origin.visitStart(o)
        var l = o
        func r(_ v: Double) -> JSONValue { .number((v * 1000).rounded() / 1000) }
        func place(_ a: Double) {   // a slide of the row keeps its place in it: the pause before it changes
            if let g = o.d["gap"]?.double { l.d["gap"] = r(a - (start - g)) } else { l.setStart(a - zero) }
        }
        let points = snapPoints(except: id, in: origin)
        func near(_ t: Double) -> Double? {
            points.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) <= snap ? $0 : nil }
        }
        // an edge let go on a mark is pinned to it, an edge pulled away from its mark is free again
        func pin(_ side: String, _ t: Double) { l.setPin(side, marks(in: origin).first { $0.fits(side) && abs($0.time - t) < 0.0005 }?.key) }
        switch kind {
        case .move:
            l.d["pin"] = nil
            var a = max(start + dt, zero), stuck = false
            if let p = near(a) { a = p; stuck = true } else if let p = near(a + long) { a = max(p - long, zero) }
            place(a)
            if stuck, !o.inRow, zero == 0 { pin("start", a) }
        case .trimEnd:
            let p = near(end + dt), e = max(p ?? end + dt, start + 0.1)
            l.d["duration"] = r(e - start); l.setPin("end", nil)
            if p != nil { pin("end", e) }
        case .trimStart:
            let p = near(start + dt)
            var a = p ?? start + dt
            a = min(max(a, o.isInset ? zero : start - o.slideFrom, zero), end - 0.1)
            let from = o.isInset ? o.slideFrom : o.slideFrom + a - start      // an inset comes later, what is in it does not begin later
            l.d["from"] = from > 0.0005 ? r(from) : nil
            l.d["duration"] = r(end - a)
            if !o.inRow { place(a); if a == p, zero == 0 { pin("start", a) } }   // in the row the slides after it close up
        }
        l.d["row"] = scene.layers[i].d["row"]
        if scene.layers[i] != l { rowsOrigin = origin; scene.layers[i] = l; rowsOrigin = nil }
    }

    /// Times a dragged edge sticks to: song sections, markers, the playhead, other slides, the ends of the timeline.
    func snapPoints(except id: Layer.ID, in s: SceneDoc) -> [Double] {
        var out = [0, s.duration, time] + marks(in: s).map(\.time)
        for (i, a) in s.starts where s.layers[i].id != id { out += [a, a + s.length(s.layers[i])] }
        return out
    }

    // MARK: thumbnails

    /// Redraws the thumbnails of slides that changed since their last thumbnail.
    func refreshSlideThumbs() {
        thumbTask?.cancel()
        thumbsPending = []
        guard slideCount > 0 else { return }
        thumbsPending = Set(scene.layers.filter { $0.isSlide && slideThumbs[$0.id] == nil }.map(\.id))
        thumbTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("wemotion-thumbs-\(ProcessInfo.processInfo.processIdentifier)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for l in scene.layers where l.isSlide {
                guard !Task.isCancelled, let i = scene.layers.firstIndex(where: { $0.id == l.id }) else { return }
                let s = scene.opened(l)
                let key = engineJSON(s, at: (scene.starts[i] ?? 0) - l.slideFrom)
                guard slideThumbKeys[l.id] != key else { thumbsPending.remove(l.id); continue }
                let url = dir.appendingPathComponent("\(l.id).png")
                await writeStill(key, t: max(thumbTime(s), l.slideFrom), to: url, width: 320, base: assetBase ?? root,
                                 bg: scene.props["preview_bg"]?.string)
                guard !Task.isCancelled else { return }
                if let data = try? Data(contentsOf: url), let img = NSImage(data: data) {
                    slideThumbs[l.id] = img; slideThumbKeys[l.id] = key
                }
                thumbsPending.remove(l.id)
            }
        }
    }

    /// The names on the way from the root to the open slide.
    var pathNames: [String] {
        [sceneName] + trail.map { o in o.doc.layers.first { $0.id == o.id }?.title ?? "Slide" }
    }
}

// MARK: - The path in the toolbar

struct Breadcrumbs: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Button { model.showLibrary() } label: {
                Image(systemName: "square.grid.2x2").frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("All Projects: close this one and go back to the list (⇧⌘L). It saves itself.").accessibilityLabel("All Projects")
            let names = model.pathNames
            ForEach(names.indices, id: \.self) { i in
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                if i == names.count - 1 {
                    Text(names[i]).fontWeight(.semibold).lineLimit(1)
                } else {
                    Button(names[i]) { model.closeSlides(to: i) }
                        .buttonStyle(.borderless).lineLimit(1)
                        .help(i == names.count - 2 ? "Back to the slide around this one (⌘↑)" : "Go back to \(names[i])")
                }
            }
        }
    }
}

// MARK: - Menus

/// What can be done with the selected layers; used by the layer list and the timeline.
struct LayerMenu: View {
    @EnvironmentObject var model: AppModel
    let ids: Set<Layer.ID>

    var body: some View {
        if ids.count == 1, let l = model.scene.layers.first(where: { ids.contains($0.id) }), l.isSlide {
            Button("Open Slide") { model.openSlide(l.id) }
            Button("Take Slide Apart") { model.unpackSlide(l.id) }.disabled(!model.canUnpack(l))
            Button("Make Linked Copy") { model.linkedCopy(l.id) }
            Button("Save as Template…") { model.askSaveTemplate(l.id) }
            if l.use != nil { Button("Detach from the Others") { model.detach(l.id) }.disabled(model.places(of: l) == 1) }
            Button("Fit to the Figure") { model.fitSlide(l.id) }.disabled(model.places(of: l) > 1)
            Divider()
        }
        if ids.count == 1, let l = model.scene.layers.first(where: { ids.contains($0.id) }), l.isZone {
            Button("Split at Playhead") { model.splitZone(l.id) }.disabled(!model.canSplitZone(l))
            Toggle("Only Lines Sent to It", isOn: Binding(get: { l.zoneOnly }, set: { v in if let i = model.scene.layers.firstIndex(where: { $0.id == l.id }) { model.scene.layers[i].zoneOnly = v } }))
        } else { Button(ids.count > 1 ? "Turn \(ids.count) Layers into a Slide" : "Turn into a Slide") { model.selected = ids; model.makeSlide() } }
        if ids.count == 1 { Button("Duplicate") { model.selected = ids; model.duplicateSelected() } }
        Divider()
        StateMenu(ids: ids)
        Button("Delete", role: .destructive) { model.selected = ids; model.deleteSelected() }.disabled(model.all(ids, .locked))
    }
}

struct SlideThumb: View {
    @EnvironmentObject var model: AppModel
    let id: Layer.ID

    var body: some View {
        ZStack {
            Color(hex: model.scene.props["preview_bg"]?.string ?? "#2B2F3A")
            if let img = model.slideThumbs[id] {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            } else if model.thumbsPending.contains(id) {
                ProgressView().controlSize(.mini).environment(\.colorScheme, .dark)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

// MARK: - A slide on the timeline

struct SlideBlock: View {
    @EnvironmentObject var model: AppModel
    let layer: Layer
    let start: Double
    let pps: Double          // points per second
    let height: CGFloat
    @State private var origin: SceneDoc?
    @State private var kind = AppModel.SlideDrag.move
    @State private var hoverEdge = false

    var body: some View {
        let selected = model.selected.contains(layer.id)
        let places = model.places(of: layer), inside = model.behavior(of: layer)
        let long = model.scene.length(layer), w = max(CGFloat(long * pps) - 1, 4), song = model.scene.ownSong(layer).map(SongFile.name)
        HStack(spacing: 6) {
            let seen = layer.shown.first.flatMap { n in model.scene.layers.first { $0.isSlide && !$0.isInset && $0.title == n }?.id }      // an inset looks like the panel in it
            if w > 70 { SlideThumb(id: seen ?? layer.id).frame(width: 58, height: height - 8) }
            if w > 24 {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        if layer.isLocked { Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.orange) }
                        if layer.has(.off) { Image(systemName: "power").font(.system(size: 8, weight: .bold)).foregroundStyle(.red).help("Turned off: not in the video") }
                        if layer.has(.hidden) { Image(systemName: "eye.slash").font(.system(size: 8)).help("Hidden here, still in the video") }
                        if places > 1 { Image(systemName: "link").font(.system(size: 8)).help("The same slide stands in \(places) places: a change inside is seen in all of them") }
                        if let song { Image(systemName: "music.note").font(.system(size: 8)).help("It has a song of its own: \(song)") }
                        Text(layer.title).font(.caption).fontWeight(.medium).lineLimit(1)
                    }
                    Text("\(fmt(long)) s" + (inside.isEmpty ? "" : " · " + SceneDoc.title(inside)) + (song.map { $0 == layer.title ? "" : " · " + $0 } ?? "")).font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, w > 24 ? 4 : 0)
        .opacity(layer.has(.off) ? 0.4 : layer.has(.hidden) ? 0.6 : 1)
        .frame(width: w, height: height, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(selected ? 0.4 : 0.2)))
        .overlay(alignment: .topLeading) {   // marks inside the slide
            ForEach(model.scene.opened(layer).markers) { m in
                Rectangle().fill(Color.yellow).frame(width: 2, height: 8)
                    .offset(x: CGFloat((m.t - layer.slideFrom) * pps)).help(m.name)
            }
        }
        .overlay(alignment: .topLeading) {   // its transition: the new slide grows over the old one
            let t = model.transitionLength(layer)
            if t > 0 {
                Path { p in let x = min(CGFloat(t * pps), w); p.move(to: .zero); p.addLine(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: 0, y: height)); p.closeSubpath() }
                    .fill(Color.orange.opacity(0.55)).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomLeading) { if layer.pin("start") != nil { pinBadge("start") } }
        .overlay(alignment: .bottomTrailing) { if layer.pin("end") != nil && w > 24 { pinBadge("end") } }
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: selected ? 2 : 1))
        .clipped()
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            var edge = false
            if case .active(let p) = phase, !layer.isLocked { edge = isEdge(p.x, w) }
            if edge != hoverEdge { hoverEdge = edge; if edge { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
        }
        .onTapGesture(count: 2) { model.openSlide(layer.id) }
        .simultaneousGesture(TapGesture().onEnded {
            if NSEvent.modifierFlags.contains(.command) {
                if model.selected.contains(layer.id) { model.selected.remove(layer.id) } else { model.selected.insert(layer.id) }
            } else if NSEvent.modifierFlags.contains(.shift) { model.selected.insert(layer.id) } else { model.selected = [layer.id] }
        })
        // the timeline's own space: the block moves under the pointer while it is dragged
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("timeline"))
            .onChanged { v in
                if layer.isLocked || model.lockedAround != nil { if model.selected != [layer.id] { model.selected = [layer.id] }; return }
                if origin == nil {
                    origin = model.scene; model.selected = [layer.id]
                    let x = v.startLocation.x - CGFloat(start * pps)
                    kind = !isEdge(x, w) ? .move : x < w / 2 ? .trimStart : .trimEnd
                }
                if let o = origin { model.dragSlide(layer.id, kind, by: Double(v.translation.width) / pps, from: o, snap: 7 / pps) }
            }
            .onEnded { _ in origin = nil })
        .contextMenu { LayerMenu(ids: model.selected.contains(layer.id) ? model.selected : [layer.id]) }
        .help("\(layer.title): \(clock(start))–\(clock(start + model.scene.length(layer))). Double-click to open, drag to move, drag an edge to trim.")
        .offset(x: CGFloat(start * pps))
    }

    private func pinBadge(_ side: String) -> some View {
        let key = TimeMark.key(layer.pin(side) ?? [:])
        let mark = model.marks(in: model.scene).first { $0.key == key }
        return Image(systemName: mark == nil ? "pin.slash" : "pin.fill").font(.system(size: 8))
            .foregroundStyle(mark == nil ? Color.red : Color.accentColor).padding(2)
            .help(mark.map { "Its \(side) is pinned to \($0.title) and moves with it. Drag the edge away to free it." } ?? "The mark it was pinned to is gone")
    }

    private func isEdge(_ x: CGFloat, _ w: CGFloat) -> Bool {
        let grip = min(7, w / 4)
        return x < grip || x > w - grip
    }
}

// MARK: - Inspector

struct SlideSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    private func pinned(_ side: String) -> Bool { Layer(d: d).pin(side) != nil }
    private func nearest(_ side: String, _ t: Double, after: Double = -1) -> Dict? {
        model.marks(in: model.scene).filter { $0.fits(side) && $0.time >= 0 && $0.time > after + 0.1 && $0.time <= model.scene.duration + 0.001 }
            .min { abs($0.time - t) < abs($1.time - t) }?.key
    }

    var body: some View {
        let i = model.selectedIndex ?? 0
        let start = model.scene.starts[i] ?? 0
        if d["visit"] != nil { ofAVisit } else { onItsOwn(i, start) }
    }

    /// It comes and goes with a visit of the route.
    private var ofAVisit: some View {
        Section("Slide") {
            TextField("Name", text: $d.str("name", "Slide"))
            NumField(label: "Comes after, s", value: $d.num("start", 0)).help("Counted from the beginning of its visit")
            if d["inset"] != nil {
                Toggle("Stays until the visit is over", isOn: Binding(get: { d["duration"] == nil }, set: { on in d["duration"] = on ? nil : .number((model.scene.length(Layer(d: d)) * 100).rounded() / 100) }))
            }
            if d["duration"] != nil || d["inset"] == nil { NumField(label: "Duration, s", value: $d.num("duration", 3)) }
            if Layer(d: d).shown.isEmpty { Button("Open Slide") { model.openSelectedSlide() } }
        }
    }

    private func onItsOwn(_ i: Int, _ start: Double) -> some View {
        Section("Slide") {
            TextField("Name", text: $d.str("name", "Slide"))
            Picker("Stands", selection: Binding(get: { pinned("start") ? 2 : d["gap"] != nil ? 1 : 0 }, set: { how in
                var l = Layer(d: d)
                l.setStart(start)
                if how == 1 { l.d["start"] = nil; l.d["gap"] = .number(0) }
                if how == 2 { l.setPin("start", nearest("start", start)) }
                d = l.d
            })) {
                Text("at its own time").tag(0); Text("right after the slide before it").tag(1)
                if pinned("start") || nearest("start", start) != nil { Text("on a mark").tag(2) }
            }
            if pinned("start") {
                PinFields(side: "start", d: $d)
                LabeledContent("Starts at", value: clock(start))
            } else if d["gap"] != nil {
                NumField(label: "Pause before, s", value: $d.num("gap", 0))
                LabeledContent("Starts at", value: clock(start))
            } else {
                NumField(label: "Starts at, s", value: $d.num("start", 0))
            }
            let end = start + Layer(d: d).slideDuration
            Picker("Ends", selection: Binding(get: { pinned("end") }, set: { on in
                var l = Layer(d: d); l.setPin("end", on ? nearest("end", end, after: start) : nil); d = l.d
            })) {
                Text("after its duration").tag(false)
                if pinned("end") || nearest("end", end, after: start) != nil { Text("on a mark").tag(true) }
            }
            if pinned("end") {
                PinFields(side: "end", d: $d)
                LabeledContent("Duration", value: "\(fmt(end - start)) s")
            } else {
                NumField(label: "Duration, s", value: $d.num("duration", 3))
            }
            NumField(label: "Skip its first, s", value: $d.num("from", 0))
            if let l = model.scene.layers[safe: i] { SlideContentRows(layer: l) }
            HStack {
                Button("Open Slide") { model.openSelectedSlide() }
                if let l = model.scene.layers[safe: i], model.canUnpack(l) { Button("Take Apart") { model.unpackSlide(l.id) } }
            }
        }
    }
}

/// The mark one side of a slide is pinned to.
struct PinFields: View {
    let side: String
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let pin = Layer(d: d).pin(side) ?? [:], key = TimeMark.key(pin)
        let marks = model.marks(in: model.scene).filter { ($0.time >= 0 && $0.time <= model.scene.duration + 0.001 && $0.fits(side)) || $0.key == key }
        Picker("Mark", selection: Binding(get: { key }, set: { set($0, plus: pin["plus"]?.double ?? 0) })) {
            if !marks.contains(where: { $0.key == key }) { Text("missing: \((pin["section"] ?? pin["marker"])?.string ?? "?")").tag(key) }
            ForEach(marks) { m in Text("\(m.title) · \(clock(m.time))").tag(m.key) }
        }
        NumField(label: "Later (+) or earlier (−), s", value: Binding(get: { pin["plus"]?.double ?? 0 }, set: { set(key, plus: $0) }))
    }

    private func set(_ key: Dict, plus: Double) {
        var l = Layer(d: d), k = key
        if plus != 0 { k["plus"] = .number(plus) }
        l.setPin(side, k); d = l.d
    }
}

/// Several layers are selected.
struct SelectionSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("\(model.selected.count) layers selected") {
            HStack {
                Button(model.all(model.selected, .off) ? "Turn On" : "Turn Off") { model.toggle(.off, model.selected) }
                    .help("Not on the picture and not in the video, kept here with all settings")
                Button(model.all(model.selected, .hidden) ? "Show" : "Hide") { model.toggle(.hidden, model.selected) }.help("Only while you work, the video still has them")
                Button(model.all(model.selected, .locked) ? "Unlock" : "Lock") { model.toggle(.locked, model.selected) }
            }
            Button("Turn into a Slide") { model.makeSlide() }
            Text("They move into a new slide in the same place. The picture stays as it is.").font(.caption).foregroundStyle(.secondary)
            Button("Delete", role: .destructive) { model.deleteSelected() }
        }
    }
}

// MARK: - Markers

extension AppModel {
    /// Adds a named marker at the playhead of the open slide.
    func addMarker() {
        videoPlayer?.pause()
        playing = false
        let ms = scene.markers
        guard let name = askText("Add Marker", info: "\(pathNames.last ?? "") · \(fmt(time)) s", value: "Marker \(ms.count + 1)") else { return }
        scene.markers = ms + [Marker(id: ms.count, t: time, name: name)]
    }

    func renameMarker(_ id: Marker.ID) {
        guard let m = scene.markers[safe: id], let name = askText("Rename Marker", info: "", value: m.name) else { return }
        let only = scene.markers.filter { $0.name == m.name }.count == 1
        var s = scene
        s.markers[id].name = name
        if only { s.repin(marker: m.name, to: name) }
        scene = s
    }

    func deleteMarker(_ id: Marker.ID) {
        guard scene.markers.indices.contains(id) else { return }
        var s = scene
        let gone = s.markers.remove(at: id).name
        if !s.markers.contains(where: { $0.name == gone }) { s.repin(marker: gone, to: nil) }   // the slides stay where they stand
        scene = s
    }

    func askText(_ title: String, info: String, value: String) -> String? {
        let a = NSAlert()
        a.messageText = title; a.informativeText = info
        let f = NSTextField(string: value)
        f.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = f
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

// MARK: - Preview range

extension AppModel {
    /// Sets the preview range to the part between the markers around time t (or the ends of the timeline).
    func rangeBetweenMarkers(at t: Double) {
        let marks = scene.markers.map(\.t).sorted()
        let a = marks.last(where: { $0 <= t + 0.001 }) ?? 0
        let b = marks.first(where: { $0 > t + 0.001 }) ?? activeDuration
        setRange(a, b)
    }

    func setRangeStart(_ t: Double) { setRange(t, previewRange?.upperBound ?? activeDuration) }
    func setRangeEnd(_ t: Double) { setRange(previewRange?.lowerBound ?? 0, t) }

    func setRange(_ a: Double, _ b: Double) {
        let lo = min(a, b).clamped(0, activeDuration), hi = max(a, b).clamped(0, activeDuration)
        guard hi - lo >= 0.1 else { return }
        previewRange = lo...hi
        if !(previewRange?.contains(time) ?? true) { time = lo }
    }
}

/// Right-click menu of the time ruler.
struct RangeMenu: View {
    @EnvironmentObject var model: AppModel
    let at: Double

    var body: some View {
        Button("Preview Between Markers") { model.rangeBetweenMarkers(at: at) }
        Button("Preview From Here") { model.setRangeStart(at) }
        Button("Preview Up To Here") { model.setRangeEnd(at) }
        if model.previewRange != nil {
            Divider()
            Button("Clear Preview Range") { model.previewRange = nil }
        }
    }
}

// MARK: - Timeline zoom

/// Shows a part of a wide timeline: the content is as wide as the whole duration.
struct TimeWindow: ViewModifier {
    let width: CGFloat
    let shift: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: -shift).frame(width: width, alignment: .leading).clipped().contentShape(Rectangle())
    }
}

extension AppModel {
    static let maxZoom = 60.0

    /// Zooms the timeline and keeps the time `at` where it is on screen (default: the playhead).
    func zoomTimeline(_ z: Double, at: Double? = nil) {
        let z = z.clamped(1, Self.maxZoom), dur = max(scene.duration, 0.01)
        let old = dur / timelineZoom
        let pin = at ?? ((timelineScroll...(timelineScroll + old)).contains(time) ? time : timelineScroll + old / 2)
        let k = (pin - timelineScroll) / old
        timelineZoom = z
        scrollTimeline(to: pin - k * dur / z)
    }

    func scrollTimeline(to t: Double) {
        let dur = max(scene.duration, 0.01)
        timelineScroll = t.clamped(0, max(dur - dur / timelineZoom, 0))
    }

    /// Turns the page when the playhead runs out of the visible part.
    func followPlayhead() {
        let view = scene.duration / timelineZoom
        if timelineZoom > 1, time > timelineScroll + view || time < timelineScroll { scrollTimeline(to: time - view * 0.1) }
    }
}

/// Two-finger scroll moves along the timeline, a pinch or ⌘-scroll zooms it.
struct TimelineWheel: NSViewRepresentable {
    let model: AppModel
    let label: CGFloat

    final class Catcher: NSView {
        var model: AppModel?
        var label: CGFloat = 0
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] e in
                guard let self, let model = self.model, e.window === self.window else { return e }
                let p = self.convert(e.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return e }
                return MainActor.assumeIsolated { self.handle(e, p, model) }
            }
        }

        @MainActor private func handle(_ e: NSEvent, _ p: NSPoint, _ model: AppModel) -> NSEvent? {
            let w = max(Double(bounds.width - label - 12), 10), view = model.scene.duration / model.timelineZoom
            let at = model.timelineScroll + (Double(p.x - label) / w).clamped(0, 1) * view
            if e.type == .magnify { model.zoomTimeline(model.timelineZoom * (1 + e.magnification), at: at); return nil }
            if e.modifierFlags.contains(.command) { model.zoomTimeline(model.timelineZoom * exp(e.scrollingDeltaY * 0.01), at: at); return nil }
            guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), model.timelineZoom > 1 else { return e }
            model.scrollTimeline(to: model.timelineScroll - e.scrollingDeltaX / w * view)
            return nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }

    func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.model = model; v.label = label; return v }
    func updateNSView(_ v: Catcher, context: Context) { v.model = model; v.label = label }
}
