import SwiftUI
import UniformTypeIdentifiers

// Pieces: whatever lies on the timeline, a picture, a clip, words, a slide. Each has a start and an end (`start`, `duration`), is
// dragged, trimmed at its edges and put on a track (Rows.swift). Only slides must have a duration: anything else without one is
// there until the end. What is in a piece counts from its start (motion/scene.py), so it moves along with it. Nothing else moves
// when a piece is trimmed: a gap stays a gap. Zones have a time, too, but a lane of their own (Zones.swift).

extension Layer {
    /// It has no end of its own: it stays until the slide, or its visit, is over.
    var isOpen: Bool { !isSlide && d["duration"]?.double == nil }

    private static func r(_ v: Double) -> JSONValue { .number((v * 1000).rounded() / 1000) }
    mutating func setDuration(_ v: Double) { d["duration"] = Self.r(max(v, 0.1)); d["full_length"] = nil; setPin("end", nil) }

    /// Its beginning is cut off by `by` seconds (less than 0: it begins earlier). What is left stays at its moment.
    /// `whole`: how long its file is, a clip that runs backwards begins there when it does not say where.
    mutating func cutHead(_ by: Double, whole: Double? = nil) {
        func shift(_ v: JSONValue?) -> JSONValue? { v?.double.map { Self.r($0 - by) } }
        if isSlide || type == "video" || isSound, d["poses"] == nil, d["pose_beats"] == nil {
            if isBackwards {
                let file = whole ?? .infinity, was = min(d["to"]?.double ?? file, file)
                if was.isFinite { let (to, rest) = pace.cut(from: was, by: by); if rest != pace { d["speed"] = rest.json }; d["to"] = to < file - 0.0005 ? Self.r(max(to, (d["from"]?.double ?? 0) + 0.05)) : nil }
            } else {
            let was = d["from"]?.double ?? 0, p = pace, (from, rest) = isSlide ? (was + by, p) : p.cut(from: was, by: by); if rest != p { d["speed"] = rest.json }
            d["from"] = from > 0.0005 ? Self.r(from) : nil
            }
        }
        if by > 0, var a = d["in"]?.object, let w = a["delay"]?.double { a["delay"] = Self.r(max(w - by, 0)); d["in"] = .object(a) }
        if var o = d["out"]?.object, let at = shift(o["at"]) { o["at"] = at.double! < 0 ? .number(0) : at; d["out"] = .object(o) }
        if let m = d["move"]?.object {
            d["move"] = .object(m.mapValues { v in v.array.map { keys in .array(keys.map { k in
                guard var p = k.array, p.count > 1, let t = shift(p[0]) else { return k }
                p[0] = t; return .array(p)
            }) } ?? v })
        }
        if let tracks = d["animate"]?.array {      // the parts of an SVG
            d["animate"] = .array(tracks.map { v in
                guard var o = v.object, let keys = o["keys"]?.array else { return v }
                o["keys"] = .array(keys.map { k in guard var p = k.array, p.count > 1, let t = shift(p[0]) else { return k }; p[0] = t; return .array(p) })
                return .object(o)
            })
        }
        if let es = d["effects"]?.array {
            d["effects"] = .array(es.map { e in
                guard var o = e.object else { return e }
                for k in ["start", "end"] where o[k]?.double != nil { o[k] = shift(o[k]) }
                if let ts = o["at"]?.array { o["at"] = .array(ts.map { shift($0) ?? $0 }) } else if o["at"]?.double != nil { o["at"] = shift(o["at"]) }
                return .object(o)
            })
        }
    }
}

extension SceneDoc {
    /// When every piece is there, by layer index.
    var pieces: [Int: ClosedRange<Double>] {
        let st = starts, end = duration
        var out: [Int: ClosedRange<Double>] = [:]
        for (i, l) in layers.enumerated() where !l.isZone {
            let a = l.isSlide ? st[i] ?? 0 : visitStart(l) + (l.d["start"]?.double ?? 0), b: Double
            if l.isSlide { b = a + length(l) }
            else if let d = l.d["duration"]?.double { b = a + d }
            else if let o = l.d["out"]?.object, let at = o["at"]?.double { b = a + at + (o["duration"]?.double ?? 0.4) }
            else { b = visitSpan(l.d)?.upperBound ?? end }
            out[i] = a...max(b, a + 0.05)
        }
        return out
    }
    func span(_ i: Int) -> ClosedRange<Double> { pieces[i] ?? 0...max(duration, 0.05) }

    /// The end of the last piece that has one.
    var lastEnd: Double { let st = starts; return layers.indices.compactMap { i in let l = layers[i]; return l.isZone || l.isOpen ? nil : l.isSlide ? (st[i] ?? 0) + length(l) : visitStart(l) + (l.d["start"]?.double ?? 0) + l.d["duration"]!.double! }.max() ?? 0 }

    /// Slides that stood "right after the one before" (`gap`) get the time they stand at: in the editor everything has its own start.
    func withoutGaps() -> SceneDoc {
        guard layers.contains(where: { $0.isSlide && $0.d["gap"] != nil }) else { return self }
        let st = starts; var out = self
        for i in layers.indices where layers[i].isSlide && layers[i].d["gap"] != nil { let end = layers[i].d["pin"]; out.layers[i].setStart((st[i] ?? 0) - visitStart(layers[i])); out.layers[i].d["pin"] = end }
        return out
    }
}

extension AppModel {
    // MARK: new pieces

    /// How long a new piece is that has no length of its own, and a picture that comes in a row with others.
    static let newLength = 5.0, rowLength = 3.0

    /// The behaviour around it says when a thing is seen, so it is there all the time.
    private var allTheTime: Bool { insideCollage || scene.behavior == "relay" }

    /// The length of the file a piece shows or plays.
    func fileLength(_ l: Layer) -> Double? { l.pageFolder != nil ? pageAsset(l)?.duration : l.d["src"]?.string.flatMap { l.isSound ? SoundFile.length(resolveAsset($0)) : l.type == "video" ? VideoFile.info(resolveAsset($0))?.duration : nil } }
    func naturalLength(_ l: Layer) -> Double? {
        guard let s = fileLength(l), s > 0.1 else { return nil }
        let a = l.d["from"]?.double ?? 0, b = max(min(l.d["to"]?.double ?? s, s), a + 0.1), p = l.pace; return p.back ? p.time(from: b, to: a) : p.time(from: a, to: b)
    }

    /// A new piece at time `t`: a clip as long as it is, anything else some seconds, or until the end when less is left. The active zone stays as it is.
    func standing(_ l: Layer, at t: Double) -> Layer {
        guard !allTheTime || l.isSound, !l.isZone, l.type != "lyrics", l.d["duration"] == nil else { return l }
        let first = trail.isEmpty && scene.props["duration"] == nil && scene.isBare, dur = first ? .infinity : scene.duration, long = naturalLength(l) ?? Self.newLength; var l = l; let a = t.clamped(0, timelineLength)
        if a > 0.0005 { l.setStart(a) }
        if ["video", "sound"].contains(l.type) || dur - a < 0.3 || !first && a + long < dur - 0.0005 { l.setDuration(long) }
        return l
    }

    /// Where a row of new pieces comes to lie: exactly at the moment and on the track where it was let go. When it does not fit in
    /// there as a whole, it gets a new track (`fresh`) over that one, at the same moment. Nothing that is there moves, and no other place is looked for.
    struct Landing: Equatable { var sound: Bool, track: Int, fresh: Bool, span: ClosedRange<Double> }

    /// `track`: where the files were let go, nil: only a moment was given. Sounds that are let go over pictures go on the first sound track, pictures
    /// over sounds, on a new track over the clips.
    func landing(sound: Bool, long: Double, at t: Double, over track: Int?) -> Landing {
        let span = t...(t + max(long, 0.05)), sp = scene.pieces, rows = scene.rows, notes = scene.trackNotes, all = scene.trackNumbers.filter { sound == ($0 < 0) }
        let there = rows.filter { i, n in sound == (n < 0) && SceneDoc.overlap(sp[i]!, span) }.map(\.value)
        func fits(_ n: Int) -> Bool { !there.contains(n) && !notes.contains { $0.n == n && $0.locked } }
        func put(_ n: Int, _ fresh: Bool) -> Landing { Landing(sound: sound, track: n, fresh: fresh, span: span) }
        guard !all.isEmpty else { return put(sound ? -1 : 0, true) }
        if sound {
            if let track { let n = min(track, -1); return all.contains(n) ? put(n, !fits(n)) : put(n, true) }
            return all.first(where: fits).map { put($0, false) } ?? put(all.min()! - 1, true)
        }
        if let track, track >= 0 { return all.contains(track) ? (fits(track) ? put(track, false) : put(track + 1, true)) : put(track, true) }
        if track == nil {       // in front of all that is seen then, on a track that is there if one is free
            let words = rows.filter { scene.layers[$0.key].type == "lyrics" }.values.min() ?? .max, top = there.filter { $0 < words }.max() ?? -1       // under the lyrics
            return all.sorted().first { $0 > top && $0 < words && fits($0) }.map { put($0, false) } ?? put(top + 1, true)
        }
        if !scene.trackNumbers.contains(where: { $0 < 0 }) { return put(0, true) }      // under all of them
        return put((scene.topClips ?? all.max()!) + 1, true)
    }

    /// Files as pieces one after another from `t`, on a track (nil: a free one). Sounds have tracks of their own.
    @discardableResult
    func addRow(_ urls: [URL], at t: Double, track: Int? = nil) -> Bool {
        var a = t, b = t, new: [Layer] = []
        for u in urls where ImageDrop.takes(u) {
            var l = mediaLayer(u, canvas: scene.width, scene.height); let long = naturalLength(l) ?? Self.rowLength
            if l.isSound { l.setStart(b); l.setDuration(long); b += long }
            else { l.setStart(a); l.setDuration(long); a += long }
            new.append(l)
        }
        guard !new.isEmpty else { return false }
        let seen = new.filter(\.isPicture), heard = new.filter(\.isSound)
        var s = scene, on = scene.tracks; s.countTracks()
        s.layers.insert(contentsOf: seen, at: s.topOfSlides); s.layers += heard
        func place(_ ls: [Layer], _ end: Double) {
            guard let f = ls.first else { return }
            let to = landing(sound: f.isSound, long: end - t, at: t, over: track)
            if to.fresh { on = s.makeRoom(at: to.track, tracks: on) }
            for l in ls { on[l.id] = to.track }
        }
        place(heard, b); place(seen, a)
        var want = on.mapValues(Double.init)
        if let f = seen.first { want.merge(s.lift(Set(seen.map(\.id)), to: on[f.id]!, up: true, tracks: on)) { _, n in n } }
        put(s, from: scene, tracks: want); selected = Set(new.map(\.id))
        if mode == .edit, !seen.isEmpty { mode = .animate }
        tellAside(max(a, b))
        return true
    }

    /// Files dropped on the timeline.
    func drop(_ urls: [URL], at t: Double, track: Int?) {
        if scene.hasPanels || scene.behavior == "carousel" || allTheTime {
            let sounds = urls.filter(SoundFile.isSound), rest = urls.filter(ImageDrop.isImage)
            if !sounds.isEmpty { addRow(sounds, at: t, track: track) }
            if !rest.isEmpty { dropImages(rest) }
        } else { addRow(urls, at: t, track: track) }
    }

    // MARK: moving and trimming

    enum PieceDrag { case move, trimStart, trimEnd, slip }

    /// Applies a drag of `dt` seconds, and to the track `track`, counted from how the scene was when the drag began.
    func dragPiece(_ id: Layer.ID, _ kind: PieceDrag, by dt: Double, track: Int? = nil, from origin: SceneDoc, snap: Double) {
        guard let i = origin.layers.firstIndex(where: { $0.id == id }), let span = origin.pieces[i] else { return }
        let o = origin.layers[i], start = span.lowerBound, end = span.upperBound, long = end - start, zero = origin.visitStart(o)
        if o.type == "lyrics", kind == .move { return }      // the song says when words come
        var doc = origin, l = o
        let ties = ties(of: o, kind), points = snapPoints(except: id, in: origin) + (kind == .move ? [] : ties.map(\.time))
        func near(_ t: Double) -> Double? { points.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) <= snap ? $0 : nil } }
        // an edge let go on a mark is pinned to it, an edge pulled away from its mark is free again; only what is tied to a word or a beat finds others
        func pin(_ side: String, _ t: Double) { l.setPin(side, (ties + marks(in: origin)).first { $0.fits(side) && abs($0.time - t) < 0.0005 }?.key) }
        switch kind {
        case .move:
            var a = max(start + dt, zero), stuck = false
            if TimeMark.isSung(o.pin("start")), abs(dt) >= 0.0005, let m = ties.min(by: { abs($0.time - a) < abs($1.time - a) }), abs(m.time - a) <= snap, m.time >= 0 {      // from word to word
                l.d["pin"] = o.d["pin"]; l.tie(to: m.key); break
            }
            if abs(dt) < 0.0005 { a = start } else if let p = near(a) { a = p; stuck = true } else if let p = near(a + long) { a = max(p - long, zero) }
            if abs(a - start) > 0.0005 {
                l.d["pin"] = nil; l.setStart(a - zero)
                if l.isOpen, l.d["out"]?.object?["at"] == nil { l.setDuration(long) }
                if stuck, zero == 0 { pin("start", a) }
            }
        case .slip: slip(&l, by: dt, long: long)
        case .trimEnd:
            let p = near(end + dt), e = max(p ?? end + dt, start + 0.1)
            if abs(e - end) > 0.0005 {
                l.setDuration(e - start)
                if var x = l.d["out"]?.object, x["at"] != nil { x["at"] = nil; l.d["out"] = .object(x) }      // it leaves at its new end
                if p != nil, zero == 0 { pin("end", e) }
            }
        case .trimStart:
            let p = near(start + dt)
            var a = p ?? start + dt
            a = min(max(a, o.isSlide && !o.isInset ? start - o.slideFrom : zero, zero), end - 0.1)
            guard abs(a - start) > 0.0005 else { break }
            let whole = l.d["pin"]?.object?["end"]
            if !o.isInset { cutHead(&l, a - start, start: start) }      // an inset comes later, what is in it does not begin later
            l.setStart(a - zero)
            if !o.isOpen { l.setDuration(end - a); if let whole { l.d["pin"] = .object(["end": whole]) } }
            if a == p, zero == 0 { pin("start", a) }
        }
        doc.layers[i] = l
        var want: [Layer.ID: Double] = [:]
        if kind == .move, let track = track.map({ o.isSound ? min($0, -1) : max($0, -1) }), !origin.isPlaced(o), let was = origin.tracks[id], was != track { want = doc.lift([id], to: track, up: track > was, tracks: origin.tracks) }
        put(doc, from: origin, tracks: want)
    }

    /// Changes the scene, with the tracks as they were in `origin` and those that were chosen now.
    func put(_ doc: SceneDoc, from origin: SceneDoc, tracks: [Layer.ID: Double]) {
        rowsOrigin = origin; rowsWanted = tracks; scene = doc; rowsOrigin = nil; rowsWanted = [:]
    }

    /// Times a dragged edge sticks to: song sections, markers, the playhead, other pieces, the ends of the timeline.
    func snapPoints(except id: Layer.ID, in s: SceneDoc) -> [Double] {
        var out: [Double] = [0, cutBefore, s.duration, s.zoneEnd, time] + marks(in: s).map(\.time)
        for (i, a) in s.pieces where s.layers[i].id != id { out += [a.lowerBound, a.upperBound] }
        return out
    }
}

// MARK: - A piece on the timeline

struct PieceBlock: View {
    @EnvironmentObject var model: AppModel
    let layer: Layer
    let span: ClosedRange<Double>
    let spans: Spans?        // how it comes and goes; not shown for slides
    let pps: Double          // points per second
    let height: CGFloat
    let trackAt: (CGFloat) -> Int     // the track this many points above the middle of the piece
    @State private var origin: SceneDoc?
    @State private var from: CGFloat = 0
    @State private var pick: ((CGFloat) -> Int)?
    @State private var kind = AppModel.PieceDrag.move
    @State private var hoverEdge = false

    private var tint: Color {
        switch layer.type {
        case "slide": return .accentColor
        case "video": return .purple
        case "image", "svg": return .teal
        case "text", "bubble": return .orange
        case "lyrics": return .pink
        case "sound": return .green
        default: return .gray
        }
    }

    var body: some View {
        let selected = model.selected.contains(layer.id), start = span.lowerBound
        let long = span.upperBound - start, w = max(CGFloat(long * pps) - 1, 4)
        inside(long, w)
            .padding(.horizontal, w > 24 ? 4 : 0)
            .opacity(layer.has(.off) ? 0.4 : layer.has(.hidden) ? 0.6 : 1)
            .frame(width: w, height: height, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(tint.opacity(selected ? 0.45 : 0.25)))
            .overlay(alignment: .topLeading) { if layer.isSlide { ofASlide(w) } }
            .overlay(alignment: .topLeading) { takingOver(w) }
            .overlay(alignment: .trailing) { if let t = model.tail(layer, long) { Hatch().frame(width: max(w - CGFloat(t * pps), 0)) } }
            .overlay { if layer.isSound || layer.type == "video" && !layer.isMuted { fades(w) } }
            .overlay(alignment: .bottomLeading) { if let s = spans { bands(s, w) } }
            .overlay(alignment: .bottomLeading) { if layer.pin("start") != nil { pinBadge("start") } }
            .overlay(alignment: .bottomTrailing) { if layer.pin("end") != nil && w > 24 { pinBadge("end") } }
            .overlay { if kind == .slip, origin != nil { Text("from \(clock((layer.isBackwards ? layer.d["to"]?.double ?? model.fileLength(layer) : layer.d["from"]?.double) ?? 0))").font(.system(size: 9)).monospacedDigit().padding(.horizontal, 5).padding(.vertical, 2).background(.regularMaterial, in: Capsule()).fixedSize() } }
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: selected ? 2 : 1))
            .clipped()
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                var edge = false
                if case .active(let p) = phase, !layer.isLocked { edge = isEdge(p.x, w) }
                if edge != hoverEdge { hoverEdge = edge; if edge { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            }
            .onTapGesture(count: 2) { model.openThing(layer.id) }
            .simultaneousGesture(TapGesture().onEnded {
                model.speedPoint = nil      // ⌫ is for the piece now, not for a point of its curve
                if NSEvent.modifierFlags.contains(.command) {
                    if model.selected.contains(layer.id) { model.selected.remove(layer.id) } else { model.selected.insert(layer.id) }
                } else if NSEvent.modifierFlags.contains(.shift) { model.selected.insert(layer.id) } else { model.selected = [layer.id] }
            })
            // the timeline's own space: the block moves under the pointer while it is dragged
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("timeline"))
                .onChanged { v in
                    if layer.isLocked || model.lockedAround != nil { if model.selected != [layer.id] { model.selected = [layer.id] }; return }
                    if origin == nil {
                        origin = model.scene; model.heldLength = model.timelineLength; model.selected = [layer.id]
                        let x = v.startLocation.x - CGFloat(start * pps)
                        kind = NSEvent.modifierFlags.contains(.option) && model.canSlip(layer) ? .slip : !isEdge(x, w) ? .move : x < w / 2 ? .trimStart : .trimEnd
                        // up and down is counted on the screen: the timeline can become higher under the pointer
                        from = NSEvent.mouseLocation.y; pick = trackAt
                        if kind == .slip {      // it is seen while it is pulled
                            if model.mode == .edit { model.mode = .animate }
                            if !(start..<span.upperBound).contains(model.time) { model.time = start }
                        }
                    }
                    if let o = origin { model.dragPiece(layer.id, kind, by: Double(v.translation.width) / pps, track: pick?(NSEvent.mouseLocation.y - from), from: o, snap: 7 / pps) }
                }
                .onEnded { _ in if let o = origin { model.tellFreed(layer.id, since: o) }; origin = nil; pick = nil; model.heldLength = nil })
            .contextMenu { LayerMenu(ids: model.selected.contains(layer.id) ? model.selected : [layer.id]) }
            .help("\(layer.title): \(clock(start))–\(clock(span.upperBound)). " + (layer.type == "lyrics" ? "The song says when words come. Drag an edge to trim." : "Drag to move, also to another track, drag an edge to trim." + (model.canSlip(layer) ? " ⌥-drag pulls what is in it, the piece stays." : "")) + (layer.isSlide ? " Double-click to open." : ""))
            .offset(x: CGFloat(start * pps))
    }

    private func inside(_ long: Double, _ w: CGFloat) -> some View {
        let places = model.places(of: layer), kind = model.behavior(of: layer), song = model.scene.ownSong(layer).map(SongFile.name)
        return HStack(spacing: layer.isSlide ? 6 : 4) {
            if layer.isSlide {
                let seen = layer.shown.first.flatMap { n in model.scene.layers.first { $0.isSlide && !$0.isInset && $0.title == n }?.id }      // an inset looks like the panel in it
                if w > 70 { SlideThumb(id: seen ?? layer.id).frame(width: 58, height: height - 8) }
            } else if w > 18 { Image(systemName: layer.icon).font(.system(size: 9)).foregroundStyle(.secondary) }
            if w > 24 {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        if layer.isLocked { Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.orange) }
                        if layer.has(.off) { Image(systemName: "power").font(.system(size: 8, weight: .bold)).foregroundStyle(.red).help("Turned off: not in the video") }
                        if layer.has(.hidden) { Image(systemName: "eye.slash").font(.system(size: 8)).help("Hidden here, still in the video") }
                        if layer.type != "video", layer.isMuted || model.canSound(layer) && model.scene.onMutedTrack(layer.id) { Image(systemName: "speaker.slash.fill").font(.system(size: 8)).foregroundStyle(.orange).help("Muted") }
                        if layer.type == "video", !layer.isMuted { let shut = model.scene.clipsMuted || model.scene.onMutedTrack(layer.id); Image(systemName: shut ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 8)).foregroundStyle(.secondary).help(shut ? "It has its sound, but its track or all clips are muted here" : "The clip is heard") }
                        if places > 1 { Image(systemName: "link").font(.system(size: 8)).help("The same slide stands in \(places) places: a change inside is seen in all of them") }
                        if let song { Image(systemName: "music.note").font(.system(size: 8)).help("It has a song of its own: \(song)") }
                        Text(layer.title).font(.caption).fontWeight(.medium).lineLimit(1)
                        if layer.isBackwards { Image(systemName: "backward.fill").font(.system(size: 8)).foregroundStyle(.secondary).help("It plays backwards") }
                        if layer.type == "video" || layer.isSound, layer.d["speed"] != nil {
                            let p = layer.pace
                            if p.isCurve { Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 8)).foregroundStyle(.secondary).help("Its speed is a curve") }
                            else if p.even != 1 { Text(ExactField.write(p.even) + "×").font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit().help("Its speed") }
                        }
                    }
                    if layer.isSlide {
                        Text("\(fmt(long)) s" + (kind.isEmpty ? "" : " · " + SceneDoc.title(kind)) + (song.map { $0 == layer.title ? "" : " · " + $0 } ?? "")).font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// Marks inside the slide.
    private func ofASlide(_ w: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.scene.opened(layer).markers) { m in
                Rectangle().fill(Color.yellow).frame(width: 2, height: 8)
                    .offset(x: CGFloat((m.t - layer.slideFrom) * pps)).help(m.name)
            }
            ForEach(model.scene.opened(layer).quickMarks) { m in
                Rectangle().fill(QuickMark.color).frame(width: 2, height: 8)
                    .offset(x: CGFloat((m.t - layer.slideFrom) * pps)).help("Quick mark \(m.n)")
            }
        }
    }

    /// Its transition: the new piece grows over the one before.
    @ViewBuilder private func takingOver(_ w: CGFloat) -> some View {
        let t = model.transitionLength(layer)
        if t > 0, layer.isSlide || model.scene.before(layer.id) != nil {
            Path { p in let x = min(CGFloat(t * pps), w); p.move(to: .zero); p.addLine(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: 0, y: height)); p.closeSubpath() }
                .fill(Color.orange.opacity(0.55)).allowsHitTesting(false)
        }
    }

    /// How the sound swells and dies away: what is over the line is not heard.
    private func fades(_ w: CGFloat) -> some View {
        FadeCorners(d: layer.d, pps: pps).fill(Color.black.opacity(0.25)).frame(width: w, height: height).allowsHitTesting(false)
    }

    /// How it comes, idles and goes, as a thin line at the bottom.
    private func bands(_ s: Spans, _ w: CGFloat) -> some View {
        func band(_ r: ClosedRange<Double>?, _ c: Color) -> some View {
            Group { if let r { Rectangle().fill(c).frame(width: max(CGFloat((r.upperBound - r.lowerBound) * pps), 2), height: 3).offset(x: CGFloat((r.lowerBound - span.lowerBound) * pps)) } }
        }
        return ZStack(alignment: .leading) { band(s.idle, .green.opacity(0.6)); band(s.enter, .blue); band(s.exit, .orange) }
            .frame(width: w, height: 3, alignment: .leading).allowsHitTesting(false)
    }

    private func pinBadge(_ side: String) -> some View {
        let pin = layer.pin(side) ?? [:], mark = model.mark(pin), sung = TimeMark.isSung(pin)
        return Image(systemName: mark == nil ? "pin.slash" : sung ? "music.note" : "pin.fill").font(.system(size: 8, weight: sung ? .bold : .regular))
            .foregroundStyle(mark == nil ? Color.red : Color.accentColor).padding(2)
            .help(mark.map { "Its \(side) is pinned to \($0.title) and moves with it. Drag the edge away to free it." } ?? "\(sung ? "\(TimeMark.title(sung: TimeMark.key(pin))) is not in the song any more" : "The mark it was pinned to is gone"). It stays where it was")
    }

    private func isEdge(_ x: CGFloat, _ w: CGFloat) -> Bool {
        let grip = min(7, w / 4)
        return x < grip || x > w - grip
    }
}

// MARK: - Inspector

/// When a piece is there: its start and its end, as numbers, on marks, or until the end.
struct TimeRows: View {
    @Binding var d: Dict
    let index: Int
    @EnvironmentObject var model: AppModel

    private func pinned(_ side: String) -> Bool { Layer(d: d).pin(side) != nil }
    private func nearest(_ side: String, _ t: Double, after: Double = -1) -> Dict? {
        model.marks(in: model.scene).filter { $0.fits(side) && $0.time >= 0 && $0.time > after + 0.1 && $0.time <= model.scene.duration + 0.001 }
            .min { abs($0.time - t) < abs($1.time - t) }?.key
    }

    var body: some View {
        let l = Layer(d: d), span = model.scene.span(index), start = span.lowerBound, end = span.upperBound
        if d["visit"] != nil {      // it comes and goes with a visit of the route
            NumField(label: "Comes after, s", value: $d.num("start", 0)).help("Counted from the beginning of its visit")
            if !l.isSlide || l.isInset {
                Toggle("Stays until the visit is over", isOn: Binding(get: { d["duration"] == nil }, set: { on in var l = l; if on { l.d["duration"] = nil } else { l.setDuration(end - start) }; d = l.d }))
            }
            if d["duration"] != nil || l.isSlide && !l.isInset { NumField(label: "Duration, s", value: $d.num("duration", 3)) }
        } else if l.isTied {      // the section On a Word or a Beat has the rest
            LabeledContent("Starts at", value: clock(start)); LabeledContent("Duration", value: "\(fmt(end - start)) s")
        } else {
            if pinned("start") || nearest("start", start) != nil {
                Picker("Begins", selection: Binding(get: { pinned("start") }, set: { on in
                    var l = l; l.setStart(start); if on { l.setPin("start", nearest("start", start)) }; d = l.d
                })) { Text("at its own time").tag(false); Text("on a mark").tag(true) }
            }
            if pinned("start") { PinFields(side: "start", d: $d); LabeledContent("Starts at", value: clock(start)) }
            else { NumField(label: "Starts at, s", value: $d.num("start", 0)) }
            Picker("Ends", selection: Binding(get: { pinned("end") ? 1 : l.isOpen ? 2 : 0 }, set: { how in
                var l = l; l.setPin("end", nil)
                switch how { case 0: l.setDuration(end - start); case 1: l.setPin("end", nearest("end", end, after: start)); default: l.d["duration"] = nil }
                d = l.d
            })) {
                Text("after its duration").tag(0)
                if pinned("end") || nearest("end", end, after: start) != nil { Text("on a mark").tag(1) }
                if !l.isSlide { Text(model.trail.isEmpty ? "with the project" : "with this slide").tag(2) }
            }
            if pinned("end") { PinFields(side: "end", d: $d); LabeledContent("Duration", value: "\(fmt(end - start)) s") }
            else if !l.isOpen { NumField(label: "Duration, s", value: Binding(get: { d["duration"]?.double ?? 3 }, set: { var l = l; l.setDuration($0); d = l.d })) }
        }
    }
}
