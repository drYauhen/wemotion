import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Slides inside slides. The project is the root slide; a slide holds layers, and a layer can be a slide again.
// Every level is edited with the same tools: open a slide by double-click, go back through the path in the toolbar.
// On the timeline a slide is a piece like any other (Pieces.swift).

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
        let inside = opened(l, of: scene)
        if mode == .video { mode = .animate }
        show(inside, trail: trail + [Opened(doc: scene, id: id)])
        time = (l.slideFrom...inside.duration).contains(local) ? local : max(thumbTime(inside), l.slideFrom)
        waiting = "Opening “\(l.title)”"
        if mode != .edit { mode = .edit }
        schedulePreview(); refreshSlideThumbs()
    }

    /// Goes back up to a level of the path: 0 = the root.
    func closeSlides(to depth: Int) {
        if clipOpen != nil { closeClip() }
        guard depth >= 0, depth < trail.count else { return }
        playing = false
        if mode == .video { mode = .animate }
        let atRoot = time + timelineOrigin
        let o = trail[depth]
        show(o.doc, trail: Array(trail.prefix(depth)))
        time = (atRoot - timelineOrigin).clamped(0, timelineLength)
        selected = [o.id]
        waiting = "Opening “\(pathNames.last ?? sceneName)”"
        if mode == .edit { mode = .animate }
        schedulePreview(); refreshSlideThumbs()
    }

    func openSelectedSlide() { if let id = selection { openThing(id) } }
    /// A double click: a slide opens, a clip shows its whole file, to everything else the playhead jumps.
    func openThing(_ id: Layer.ID) {
        guard let l = layers([id]).first else { return }
        if l.isSlide { openSlide(id) } else if canOpenClip(l) { openClip(id) } else { jump(to: id) }
    }

    // MARK: adding

    private var slideCount: Int { scene.layers.filter(\.isSlide).count }

    /// Puts new slides into the open one, one after another: after the selected slide, else at the playhead. Nothing else moves.
    /// They go under the lyrics, so the words stay on top.
    func insertSlides(_ new: [Layer]) {
        guard !new.isEmpty else { return }
        if scene.hasPanels {
            scene.addPanels(new); selected = [new[0].id]
            if mode == .edit { mode = .animate }
            return
        }
        if scene.behavior == "relay" { scene.addToRelay(new); selected = [new[0].id]; if mode == .edit { mode = .animate }; return }
        let anchor = selectedIndex.flatMap { scene.layers[$0].isSlide ? $0 : nil }
        var new = new, s = scene; let first = anchor.map { (scene.starts[$0] ?? 0) + scene.length(scene.layers[$0]) } ?? time
        var a = first
        for i in new.indices { new[i].setStart(a); a += new[i].slideDuration }
        s.layers.insert(contentsOf: new, at: anchor.map { $0 + 1 } ?? s.topOfSlides)
        scene = s
        selected = [new[0].id]; tellAside(a)
        if !(first..<a).contains(time) { time = first.clamped(0, timelineLength) }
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

    /// Files dropped on the canvas: panels and screens where a behaviour places slides, one on top of the other while a picture is
    /// composed (Edit), else pieces one after another from the playhead.
    @discardableResult
    func dropImages(_ urls: [URL]) -> Bool {
        if mode == .edit { return addImages(urls) }
        if scene.hasPanels || scene.behavior == "carousel" || scene.behavior == "relay" {
            let sounds = urls.filter(SoundFile.isSound), heard = !sounds.isEmpty && addRow(sounds, at: time)
            return addImageSlides(urls) || heard
        }
        return insideCollage ? addImages(urls) : addRow(urls, at: time)
    }

    // MARK: turning layers into a slide and back

    /// Selected layers become one slide in the same place, as long as they are together. The picture stays as it was.
    func makeSlide() {
        let picked = scene.layers.indices.filter { selected.contains(scene.layers[$0].id) }
        guard let last = picked.last else { return }
        let top = picked.last { scene.layers[$0].isPicture } ?? min(scene.topOfSlides, last)     // zones go in with the rest, the slide lies among the layers
        let all = scene.pieces, dur = scene.duration
        let spans = picked.map { i -> ClosedRange<Double> in if let p = all[i] { return p }; let z = scene.layers[i].zoneSpan(dur); return z.start...z.end }
        let a = max(spans.map(\.lowerBound).min()!, 0), b = max(spans.map(\.upperBound).max()!, a + 0.1)
        var inside: [Layer] = []
        for (n, i) in picked.enumerated() {
            var l = scene.layers[i]
            l.dropMarkerPins()   // the markers stay outside
            if scene.onMutedTrack(l.id) { l.mute(true) }
            if l.isZone { l.setZoneSpan(spans[n].lowerBound - a, spans[n].upperBound - a, b - a) }
            else {
                let pin = l.d["pin"]; l.setStart(spans[n].lowerBound - a); l.d["pin"] = pin
                if l.d["start"] == .number(0), !l.isSlide { l.d["start"] = nil }
                if l.d["visit"] != nil { l.d["visit"] = nil; if l.isOpen { l.setDuration(spans[n].upperBound - spans[n].lowerBound) } }
            }
            l.d["track"] = nil
            inside.append(l)
        }
        var s = Layer.slide("Slide \(slideCount + 1)", duration: b - a, layers: inside)
        s.setStart(a)
        let gone = Set(inside.map(\.id)), below = scene.layers[..<top].filter { !gone.contains($0.id) }.count
        scene.rearrange { ls in
            ls.removeAll { gone.contains($0.id) }
            ls.insert(s, at: below)
        }
        selected = [s.id]
    }

    /// A slide can be taken apart when its layers would look the same outside: all of it is there and it has no motion or place of its own.
    func canUnpack(_ l: Layer) -> Bool {
        guard l.isSlide else { return false }
        return l.slideFrom < 0.0005 && scene.content(l).d["size"] == nil
            && ["in", "out", "move", "effects", "position", "scale", "ground_shadow", "transition", "strip", "collage", "edge", "inset", "shape", "aside", "place"].allSatisfy { l.d[$0] == nil }
            && scene.opened(l).behavior.isEmpty && scene.content(l).d["inside_effects"] == nil && !scene.isPanel(l) && scene.ownSong(l) == nil && scene.content(l).d["styles"] == nil
    }

    func unpackSlide(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), canUnpack(scene.layers[i]) else { return }
        let inner = scene.opened(scene.layers[i]), all = inner.pieces, zero = scene.starts[i] ?? 0, whole = zero < 0.0005 && inner.duration > scene.duration - 0.0005
        var out = inner.layers
        for k in out.indices {   // outside nothing lasts longer than the slide did
            if inner.onMutedTrack(out[k].id) || inner.clipsMuted && out[k].type == "video" { out[k].mute(true) }
            out[k].d["track"] = nil
            guard let p = all[k] else { let s = out[k].zoneSpan(inner.duration); out[k].setZoneSpan(zero + s.start, zero + min(s.end, inner.duration), scene.duration); continue }
            out[k].dropMarkerPins()
            let pin = out[k].d["pin"], open = out[k].isOpen, end = min(p.upperBound, inner.duration)
            if zero > 0.0005 || out[k].isSlide { out[k].setStart(zero + p.lowerBound) }
            if open ? !whole && out[k].d["out"]?.object?["at"] == nil : p.upperBound > end + 0.0005 { out[k].setDuration(end - p.lowerBound) }
            out[k].d["pin"] = pin
            if p.lowerBound >= inner.duration - 0.0005, !open { out[k].setDuration(p.upperBound - p.lowerBound); out[k].set(.off, true) }      // it was not seen: kept, but turned off
        }
        let quick = inner.quickMarks.map { m in var m = m; m.t += zero; return m }
        var s = scene; s.rearrange { $0.replaceSubrange(i...i, with: out) }; s.quickMarks += quick; scene = s
        selected = Set(out.map(\.id))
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
        [sceneName] + trail.map { o in o.doc.layers.first { $0.id == o.id }?.title ?? "Slide" } + (openedClip.map { [$0.l.title] } ?? [])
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
                    Text(names[i] + (model.isDirty && model.projectDir == nil ? " — edited" : "")).fontWeight(.semibold).lineLimit(1)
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
        } else { CutMenu(ids: ids); Divider(); Button(ids.count > 1 ? "Turn \(ids.count) Layers into a Slide" : "Turn into a Slide") { model.selected = ids; model.makeSlide() } }
        if ids.count == 1, let l = model.scene.layers.first(where: { ids.contains($0.id) }), l.isPicture, !l.isSlide { Button("Save as Template…") { model.askSaveTemplate(l.id) } }
        if ids.count == 1 { Button("Duplicate") { model.selected = ids; model.duplicateSelected() } }
        Divider()
        SoundMenu(ids: ids)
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

// MARK: - Inspector

struct SlideSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let l = model.selectedIndex.flatMap { model.scene.layers[safe: $0] }
        Section("Slide") {
            TextField("Name", text: $d.str("name", "Slide"))
            TimeRows(d: $d, index: model.selectedIndex ?? 0)
            if d["inset"] == nil, l.map({ !model.scene.isPlaced($0) && $0.d["visit"] == nil }) ?? true {
                Picker("Its time", selection: Binding(get: { Layer(d: d).goesByProject }, set: { d["clock"] = $0 ? .string("project") : nil })) {
                    Text("Begins here").tag(false); Text("Goes with the project").tag(true)
                }.help("Begins here: it starts from a second you choose. Goes with the project: one street in several shots goes on over the cuts, also when a shot is moved")
            }
            if d["inset"] == nil, !Layer(d: d).goesByProject { NumField(label: "Skip its first, s", value: $d.num("from", 0)) }
            if let l, d["visit"] == nil { SlideContentRows(layer: l) }
            HStack {
                if Layer(d: d).shown.isEmpty { Button("Open Slide") { model.openSelectedSlide() } }
                if let l, model.canUnpack(l) { Button("Take Apart") { model.unpackSlide(l.id) } }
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
        let b = marks.first(where: { $0 > t + 0.001 }) ?? (t < scene.zoneEnd ? scene.zoneEnd : contentEnd)
        setRange(a, b)
    }

    func setRangeStart(_ t: Double) { setRange(t, previewRange?.upperBound ?? (t < scene.zoneEnd - 0.1 ? scene.zoneEnd : contentEnd)) }
    func setRangeEnd(_ t: Double) { setRange(previewRange?.lowerBound ?? 0, t) }

    func setRange(_ a: Double, _ b: Double) {
        let lo = min(a, b).clamped(0, contentEnd), hi = max(a, b).clamped(0, contentEnd)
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
        let z = z.clamped(1, Self.maxZoom), dur = max(timelineLength, 0.01)
        let old = dur / timelineZoom
        let pin = at ?? ((timelineScroll...(timelineScroll + old)).contains(time) ? time : timelineScroll + old / 2)
        let k = (pin - timelineScroll) / old
        timelineZoom = z
        scrollTimeline(to: pin - k * dur / z)
    }

    func scrollTimeline(to t: Double) {
        let dur = max(timelineLength, 0.01)
        timelineScroll = t.clamped(0, max(dur - dur / timelineZoom, 0))
    }

    /// Turns the page when the playhead runs out of the visible part.
    func followPlayhead() {
        let view = timelineLength / timelineZoom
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
            let w = max(Double(bounds.width - label - 12), 10), view = model.timelineLength / model.timelineZoom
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
