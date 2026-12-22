import SwiftUI
import AppKit
import UniformTypeIdentifiers

// A project is a sequence of slides. Each slide is a small scene of its own (layers, slices,
// animations, duration). In the sequence view the slides sit on one timeline, back to back
// unless a slide has a gap (pause) or a negative gap (overlap). Double-click a slide to edit it.

extension AppModel {
    // MARK: navigation

    /// Opens slide i for editing.
    func enterSlide(_ i: Int) {
        playing = false
        let start = project.starts[safe: i] ?? 0
        let local = time - start
        setSlide(i)
        level = .slide
        time = (0...scene.duration).contains(local) ? local : thumbTime(scene)
        if mode == .edit { modeChanged() } else { mode = .edit }
    }

    /// Back to the whole sequence, keeping the playhead on the slide that was open.
    func showSequence() {
        guard level != .sequence else { return }
        playing = false
        let start = project.starts[safe: slideIndex] ?? 0
        level = .sequence
        time = min(start + time, project.duration)
        if mode == .edit { mode = .animate } else { modeChanged() }
        refreshSlideThumbs()
    }

    /// Picks a slide in the sequence and moves the playhead onto it.
    func pickSlide(_ i: Int) {
        guard project.slides.indices.contains(i) else { return }
        setSlide(i)
        let t = (project.starts[safe: i] ?? 0) + thumbTime(scene)
        if time != t { time = t } else { schedulePreview() }
    }

    var currentSlide: Slide? { project.slides[safe: slideIndex] }

    func slideBinding(_ i: Int) -> Binding<Slide> {
        Binding(get: { [weak self] in self?.project.slides[safe: i] ?? Slide(name: "") },
                set: { [weak self] v in
                    guard let self, self.project.slides.indices.contains(i) else { return }
                    self.project.slides[i] = v
                    if i == self.slideIndex { self.setSlide(i) }
                })
    }

    // MARK: editing the sequence

    private func insertSlides(_ new: [Slide], at index: Int? = nil) {
        guard !new.isEmpty else { return }
        let at = min(index ?? slideIndex + 1, project.slides.count)
        project.slides.insert(contentsOf: new, at: at)
        pickSlide(at + new.count - 1)
    }

    func addBlankSlide() {
        insertSlides([Slide(name: "Slide \(project.slides.count + 1)", duration: 3)])
    }

    func chooseImageSlides() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true
        p.message = "Each image becomes a slide of its own"
        guard p.runModal() == .OK else { return }
        addImageSlides(p.urls)
    }

    /// One slide per image, in file name order, after the selected slide.
    @discardableResult
    func addImageSlides(_ urls: [URL], at index: Int? = nil) -> Bool {
        let images = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !images.isEmpty else { return false }
        let w = project.props["width"]?.double ?? 1920, h = project.props["height"]?.double ?? 1080
        let slides = images.map { u -> Slide in
            Slide(name: u.deletingPathExtension().lastPathComponent, duration: 3, layers: [mediaLayer(u, canvas: w, h)])
        }
        insertSlides(slides, at: index)
        return true
    }

    /// Images dropped on the canvas: layers inside a slide, new slides in the sequence.
    @discardableResult
    func dropImages(_ urls: [URL]) -> Bool {
        level == .sequence ? addImageSlides(urls) : addImages(urls)
    }

    func duplicateSlide(_ i: Int) {
        guard var s = project.slides[safe: i] else { return }
        s.id = UUID(); s.name += " copy"
        s.layers = s.layers.map { var l = $0; l.id = UUID(); return l }
        project.slides.insert(s, at: i + 1)
        pickSlide(i + 1)
    }

    func deleteSlide(_ i: Int) {
        guard project.slides.count > 1, project.slides.indices.contains(i) else { return }
        project.slides.remove(at: i)
        pickSlide(min(i, project.slides.count - 1))
    }

    func moveSlide(_ i: Int, by d: Int) {
        let j = i + d
        guard project.slides.indices.contains(i), project.slides.indices.contains(j) else { return }
        project.slides.swapAt(i, j)
        pickSlide(j)
    }

    func moveSlides(from: IndexSet, to: Int) {
        let id = currentSlide?.id
        project.slides.move(fromOffsets: from, toOffset: to)
        pickSlide(project.slides.firstIndex { $0.id == id } ?? 0)
    }

    // MARK: thumbnails

    /// Redraws the thumbnails of slides that changed since their last thumbnail.
    func refreshSlideThumbs() {
        thumbTask?.cancel()
        thumbTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("wemotion-thumbs-\(ProcessInfo.processInfo.processIdentifier)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for i in project.slides.indices {
                if Task.isCancelled { return }
                guard project.slides.indices.contains(i) else { return }
                let id = project.slides[i].id
                let s = project.scene(i)
                guard slideThumbKeys[id] != s.json else { continue }
                let url = dir.appendingPathComponent("\(id).png")
                await writeStill(s.json, t: thumbTime(s), to: url, width: 320, base: assetBase ?? root,
                                 bg: project.props["preview_bg"]?.string)
                if let data = try? Data(contentsOf: url), let img = NSImage(data: data) {
                    slideThumbs[id] = img; slideThumbKeys[id] = s.json
                }
            }
        }
    }
}

// MARK: - Breadcrumbs

struct Breadcrumbs: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Button { model.showLibrary() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                    Text("All Projects")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Close this project and go back to all projects (⇧⌘L). It saves itself.")
            if model.level == .slide, let s = model.currentSlide {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                Button("All Slides") { model.showSequence() }
                    .buttonStyle(.borderless)
                    .help("Back to all slides of the project (⌘0)")
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                Text(s.name).fontWeight(.semibold).lineLimit(1)
            }
        }
    }
}

// MARK: - Slide list (sidebar in the sequence view)

struct SlideList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: Binding<Slide.ID?>(
                get: { model.currentSlide?.id },
                set: { id in if let i = model.project.slides.firstIndex(where: { $0.id == id }) { model.pickSlide(i) } })
            ) {
                Section("Slides — double-click to edit") {
                    ForEach(Array(model.project.slides.enumerated()), id: \.element.id) { i, s in
                        HStack(spacing: 8) {
                            SlideThumb(id: s.id).frame(width: 64, height: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).lineLimit(1)
                                Text("\(fmt(model.project.starts[safe: i] ?? 0)) s · \(fmt(s.duration)) s")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .tag(s.id)
                    }
                    .onInsert(of: ImageDrop.types) { index, providers in
                        ImageDrop.load(providers) { model.addImageSlides($0, at: index) }
                    }
                    .onMove { model.moveSlides(from: $0, to: $1) }
                }
            }
            .contextMenu(forSelectionType: Slide.ID.self) { ids in
                if let id = ids.first, let i = model.project.slides.firstIndex(where: { $0.id == id }) {
                    SlideMenu(index: i)
                }
            } primaryAction: { ids in
                if let id = ids.first, let i = model.project.slides.firstIndex(where: { $0.id == id }) { model.enterSlide(i) }
            }
            .onDeleteCommand { model.deleteSlide(model.slideIndex) }

            Divider()
            HStack(spacing: 4) {
                AddSlideMenu()
                Button { model.deleteSlide(model.slideIndex) } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless).disabled(model.project.slides.count < 2)
                Spacer()
                Text("Drop images: one slide each").font(.caption).foregroundStyle(.secondary)
            }
            .padding(8)
        }
    }
}

struct AddSlideMenu: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Menu {
            Button("Blank Slide") { model.addBlankSlide() }
            Button("Slides from Images…") { model.chooseImageSlides() }
        } label: { Image(systemName: "plus") }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Add slides after the selected one")
    }
}

struct SlideMenu: View {
    @EnvironmentObject var model: AppModel
    let index: Int

    var body: some View {
        Button("Edit Slide") { model.enterSlide(index) }
        Button("Duplicate") { model.duplicateSlide(index) }
        Divider()
        Button("Move Earlier") { model.moveSlide(index, by: -1) }.disabled(index == 0)
        Button("Move Later") { model.moveSlide(index, by: 1) }.disabled(index >= model.project.slides.count - 1)
        Divider()
        Button("Delete", role: .destructive) { model.deleteSlide(index) }.disabled(model.project.slides.count < 2)
    }
}

struct SlideThumb: View {
    @EnvironmentObject var model: AppModel
    let id: Slide.ID

    var body: some View {
        ZStack {
            Color(hex: model.project.props["preview_bg"]?.string ?? "#2B2F3A")
            if let img = model.slideThumbs[id] {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - Global timeline: slide blocks placed in time

struct SlideTimeline: View {
    @EnvironmentObject var model: AppModel
    @State private var dropping = false
    private let lane: CGFloat = 56

    var body: some View {
        GeometryReader { geo in
            let dur = max(model.project.duration, 0.5)
            let pps = max(40, (geo.size.width - 24) / dur)      // points per second
            let width = dur * pps + 24
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    ruler(dur: dur, pps: pps)
                    ForEach(Array(model.project.slides.enumerated()), id: \.element.id) { i, s in
                        block(i, s, pps: pps)
                    }
                    ForEach(Array(model.project.slides.enumerated()), id: \.element.id) { i, s in
                        ForEach(s.markers) { m in
                            MarkerPin(slide: i, marker: m, lineHeight: 6 + lane * 2)
                                .offset(x: 12 + CGFloat(((model.project.starts[safe: i] ?? 0) + m.t) * pps), y: 1)
                        }
                    }
                    Rectangle().fill(Color.red).frame(width: 1.5, height: 20 + lane * 2)
                        .offset(x: 12 + model.time * pps)
                        .allowsHitTesting(false)
                }
                .frame(width: width, height: 20 + lane * 2 + 4, alignment: .topLeading)
            }
        }
        .frame(height: 20 + lane * 2 + 10)
        .background(dropping ? Color.accentColor.opacity(0.12) : Color.clear)
        .imageDrop(isTargeted: $dropping) { model.addImageSlides($0) }
    }

    private func ruler(dur: Double, pps: Double) -> some View {
        let step = pps >= 60 ? 1.0 : (pps >= 15 ? 5.0 : 10.0)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.secondary.opacity(0.08)).frame(height: 18)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let t = ((v.location.x - 12) / pps).clamped(0, model.project.duration)
                    if NSEvent.modifierFlags.contains(.option) {
                        model.setRange(((v.startLocation.x - 12) / pps).clamped(0, model.project.duration), t)
                    } else {
                        model.time = t
                    }
                })
                .contextMenu { RangeMenu(at: model.time) }
            if let r = model.previewRange {
                RangeBand(range: r, width: CGFloat(dur * pps), duration: dur, height: 18 + 56 * 2, strong: false)
                    .offset(x: 12)
            }
            ForEach(Array(stride(from: 0.0, through: dur, by: step)), id: \.self) { t in
                Text("\(Int(t))s").font(.system(size: 9)).foregroundStyle(.secondary)
                    .offset(x: 12 + t * pps + 2, y: 3)
                Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 1, height: 6)
                    .offset(x: 12 + t * pps, y: 12)
            }
        }
        .help("Drag here to move the playhead")
    }

    private func block(_ i: Int, _ s: Slide, pps: Double) -> some View {
        let start = model.project.starts[safe: i] ?? 0
        let selected = i == model.slideIndex
        let x: CGFloat = 12 + CGFloat(start * pps)
        let y: CGFloat = 20 + CGFloat(i % 2) * lane
        let w: CGFloat = max(CGFloat(s.duration * pps) - 2, 8)
        let fill = Color.accentColor.opacity(selected ? 0.35 : 0.15)
        let edge = selected ? Color.accentColor : Color.secondary.opacity(0.3)
        let tip = "\(s.name): \(fmt(start))–\(fmt(start + s.duration)) s. Double-click to edit."
        return HStack(spacing: 6) {
            SlideThumb(id: s.id).frame(width: 64, height: lane - 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.caption).fontWeight(.medium).lineLimit(1)
                Text("\(fmt(s.duration)) s" + (s.gap != 0 ? " · gap \(fmt(s.gap))" : ""))
                    .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(width: w, height: lane - 4, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(edge, lineWidth: selected ? 2 : 1))
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.enterSlide(i) }
        .onTapGesture { model.pickSlide(i) }
        .contextMenu { SlideMenu(index: i) }
        .help(tip)
        .offset(x: x, y: y)
    }
}

// MARK: - Inspector in the sequence view

struct SlideInspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let i = model.slideIndex
        if model.project.slides.indices.contains(i) {
            let s = model.slideBinding(i)
            Section("Slide \(i + 1) of \(model.project.slides.count)") {
                TextField("Name", text: s.name)
                NumField(label: "Duration, s", value: s.duration)
                NumField(label: "Gap before, s", value: s.gap)
                Text("Gap is a pause after the previous slide; a negative gap overlaps it.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Starts at", value: "\(fmt(model.project.starts[safe: i] ?? 0)) s")
                LabeledContent("Layers", value: "\(s.wrappedValue.layers.count)")
                Button("Edit Slide") { model.enterSlide(i) }
            }
        }
        Section("Project") {
            LabeledContent("Total length", value: "\(fmt(model.project.duration)) s")
            LabeledContent("Canvas", value: "\(Int(model.scene.width))×\(Int(model.scene.height)), \(Int(model.scene.fps)) fps")
            Text("Render exports all slides as one clip.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Markers

extension AppModel {
    /// Which slide the playhead is in, and the time inside that slide.
    var playheadSlide: (index: Int, local: Double)? {
        level == .sequence ? project.slide(at: time) : (slideIndex, time)
    }

    /// Adds a named marker at the playhead. It is stored in the slide, so it moves with the slide.
    func addMarker() {
        guard let (i, local) = playheadSlide, project.slides.indices.contains(i) else { return }
        videoPlayer?.pause()
        playing = false
        let count = project.slides.reduce(0) { $0 + $1.markers.count }
        guard let name = askText("Add Marker", info: "\(project.slides[i].name) · \(fmt(local)) s",
                                 value: "Marker \(count + 1)") else { return }
        project.slides[i].markers.append(Marker(t: local, name: name))
    }

    func renameMarker(slide i: Int, _ id: Marker.ID) {
        guard let k = project.slides[safe: i]?.markers.firstIndex(where: { $0.id == id }),
              let name = askText("Rename Marker", info: "", value: project.slides[i].markers[k].name) else { return }
        project.slides[i].markers[k].name = name
    }

    func deleteMarker(slide i: Int, _ id: Marker.ID) {
        guard project.slides.indices.contains(i) else { return }
        project.slides[i].markers.removeAll { $0.id == id }
    }

    func jumpToMarker(slide i: Int, _ m: Marker) {
        if level == .sequence { time = (project.starts[safe: i] ?? 0) + m.t }
        else if i == slideIndex { time = min(m.t, scene.duration) }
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

/// A marker on a timeline: a flag with its name and a thin line down through the rows.
struct MarkerPin: View {
    @EnvironmentObject var model: AppModel
    let slide: Int
    let marker: Marker
    let lineHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Image(systemName: "flag.fill").font(.system(size: 8))
                Text(marker.name).font(.system(size: 9, weight: .medium)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(Color.yellow.opacity(0.9), in: RoundedRectangle(cornerRadius: 3))
            .foregroundStyle(.black)
            .onTapGesture(count: 2) { model.jumpToMarker(slide: slide, marker) }
            .onTapGesture { model.jumpToMarker(slide: slide, marker) }
            .contextMenu {
                Button("Go to Marker") { model.jumpToMarker(slide: slide, marker) }
                Button("Rename…") { model.renameMarker(slide: slide, marker.id) }
                Button("Delete", role: .destructive) { model.deleteMarker(slide: slide, marker.id) }
            }
            .help("\(marker.name) — \(model.project.slides[safe: slide]?.name ?? "") · \(fmt(marker.t)) s. Click to go there.")
            Rectangle().fill(Color.yellow.opacity(0.9)).frame(width: 1, height: lineHeight)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Preview range

extension AppModel {
    /// Marker times on the timeline in front (slide time inside a slide, project time in the sequence).
    var markerTimes: [Double] {
        if level == .slide { return (project.slides[safe: slideIndex]?.markers ?? []).map(\.t).sorted() }
        return project.slides.enumerated().flatMap { i, s in
            s.markers.map { (project.starts[safe: i] ?? 0) + $0.t }
        }.sorted()
    }

    /// Sets the preview range to the part between the markers around time t (or the ends of the timeline).
    func rangeBetweenMarkers(at t: Double) {
        let marks = markerTimes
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
