import SwiftUI

// How far a timeline goes. Three ends, the later one never before the earlier:
//   scene.duration   what is seen outside: the end of the video, or where the open slide is trimmed to in its place
//   scene.zoneEnd    the active zone, what can get outside at all. In the project it is the same as the duration. Only a person moves it
//                    (the flag in the Marks lane): nothing that is put, moved or stretched changes it (slides.aside in motion/slides.py)
//   timelineLength   a bit more than the last thing on it, always, so that there is room to put something. It is nowhere in the file
// An open slide shows all that is in it: what is trimmed off is dark, what lies after the zone is hatched.

extension SceneDoc {
    var zoneEnd: Double { props["active_until"]?.double ?? duration }
    /// The end of everything in it that has one.
    var wholeEnd: Double { max(duration, lastEnd) }
    /// Nothing was put in it yet.
    var isBare: Bool { layers.allSatisfy(\.isZone) && song == nil }

    /// Where the active zone of a slide in this one ends, in the slide's own time.
    func zoneEnd(of l: Layer) -> Double { opened(l).zoneEnd }
    /// Something else than a person says how long the slide is there: the page it lies on, a visit, a mark.
    func isTimed(_ l: Layer) -> Bool { isPlaced(l) || behavior == "relay" || l.isInset || l.d["visit"] != nil || l.pin("end") != nil || l.goesByProject }

    /// The zones of the slides stay as they were in `old`, whatever happened to the slides here: one that got shorter remembers its zone,
    /// one that was pulled out stops at the end of it.
    func keepingZones(of old: SceneDoc) -> (doc: SceneDoc, stopped: Layer?) {
        guard layers.contains(where: \.isSlide) else { return (self, nil) }
        let before = Dictionary(old.layers.filter(\.isSlide).map { ($0.id, $0) }) { a, _ in a }; var out = self, stopped: Layer?
        for i in layers.indices where layers[i].isSlide {
            guard let was = before[layers[i].id], was != layers[i] || sharedSlides != old.sharedSlides else { continue }
            var made = content(layers[i]); let set = made.d["active_until"]?.double, zone = set ?? old.zoneEnd(of: was), l = layers[i]
            if !isTimed(l), l.slideFrom + l.slideDuration > zone + 0.0005, l.slideFrom + l.slideDuration > was.slideFrom + was.slideDuration + 0.0005 {
                out.layers[i].d["duration"] = .number((max(zone - l.slideFrom, 0.1) * 1000).rounded() / 1000); stopped = out.layers[i]
            }
            if set == nil, !isTimed(l), out.opened(out.layers[i]).wholeEnd < zone - 0.0005 { made.d["active_until"] = .number((zone * 1000).rounded() / 1000); out.setContent(made.d, of: i) }
        }
        return (out, stopped)
    }

    /// Every place of a shared slide becomes as short as its zone, where nothing else says how long it is.
    mutating func shorten(copiesOf name: String, to zone: Double) {
        func walk(_ d: Dict) -> Dict {
            guard let ls = d["layers"]?.array else { return d }
            var d = d; let placed = ["panels", "carousel", "relay"].contains { d[$0] != nil }
            d["layers"] = .array(ls.map { v in
                guard var o = v.object else { return v }
                let l = Layer(d: o)
                if !placed, l.use == name, !l.isInset, !l.goesByProject, o["visit"] == nil, l.pin("end") == nil, l.slideFrom + l.slideDuration > zone + 0.0005 { o["duration"] = .number((max(zone - l.slideFrom, 0.1) * 1000).rounded() / 1000) }
                return .object(walk(o))
            })
            return d
        }
        let me = walk(json); for i in layers.indices { layers[i].d = me["layers"]!.array![i].object! }
        sharedSlides = sharedSlides.mapValues { $0.object.map { .object(walk($0)) } ?? $0 }
    }
}

extension AppModel {
    /// Seconds trimmed off the beginning of the open slide.
    var cutBefore: Double { trail.last.flatMap { o in o.doc.layers.first { $0.id == o.id }?.slideFrom } ?? 0 }
    /// The part of the open timeline that is seen outside.
    var seenPart: ClosedRange<Double> { let a = max(cutBefore, 0); return a...max(min(scene.duration, zoneEnd), a) }
    /// The end of the active zone; while its flag is dragged, where the flag is.
    var zoneEnd: Double { heldZone ?? scene.zoneEnd }
    /// Where the last thing is over, or the zone.
    var contentEnd: Double { max(scene.wholeEnd, scene.zoneEnd) }

    /// How long the open timeline is: always some room after the last thing. While something is dragged it stays as it was: a longer one would move the thing away under the pointer.
    var timelineLength: Double { heldLength ?? contentEnd + max(contentEnd * 0.15, 2) }

    /// The end of the active zone moves, by hand only. Outside a slide becomes shorter with it when it was longer, never longer.
    func setZone(_ t: Double) {
        let fps = max(scene.fps, 1), t = (max(t, trail.isEmpty ? 1 / fps : cutBefore + 0.1) * 1000).rounded() / 1000; var s = scene
        guard abs(t - s.zoneEnd) > 0.0005 else { return }
        if trail.isEmpty { s.props["duration"] = .number(t) }
        else {
            s.props["active_until"] = .number(t)
            if s.duration > t, let o = trail.last, let l = o.doc.layers.first(where: { $0.id == o.id }), !o.doc.isTimed(l) { s.props["duration"] = .number(t) }
        }
        scene = s
    }
    /// The zone ends with the last thing that has an end.
    func zoneToLastPiece() { if scene.lastEnd > 0 { setZone(scene.lastEnd) } }

    /// The project had no zone yet: the first things that are put in it, or its song, say how long it is. After that only a person does.
    func zoned(_ s: SceneDoc, since old: SceneDoc) -> SceneDoc {
        guard trail.isEmpty, s.props["duration"]?.double == nil, !s.isBare else { return s }
        var s = s, end = old.duration
        if old.isBare {
            let song = s.song.flatMap { m in m["audio"]?.string.flatMap { SoundFile.length(resolveAsset($0)) }.map { $0 + (m["offset"]?.double ?? 0) } }
            end = song.flatMap { $0 > 0.1 ? $0 : nil } ?? (s.lastEnd > 0 ? s.lastEnd : Self.newLength)
        }
        s.props["duration"] = .number((end * 1000).rounded() / 1000); return s
    }

    /// Says so when something was put where it does not get into the video.
    func tellAside(_ end: Double) {
        guard end > scene.zoneEnd + 0.05 else { return }
        news = trail.isEmpty ? "What lies after the end of the active zone is kept, but it is not in the video" : "What lies after the end of the active zone is kept, but it is not seen outside"
    }

    /// The open slide, or the project, drawn on to `end`. What lasts as long as it goes on, but goes out where it would go out.
    /// A behaviour counts with the length of its slide, so there only the frames behind the end are drawn from this.
    private func json(to end: Double) -> Dict {
        let seen = scene.duration
        guard end > seen + 0.0005 else { return activeJSON }
        var s = scene; s.props["duration"] = .number(end)
        if end > scene.zoneEnd + 0.0005 { s.props["active_until"] = nil }
        for i in s.layers.indices where s.layers[i].isOpen && !s.layers[i].isZone && s.layers[i].d["out"]?.object.map({ $0["at"] == nil }) == true {
            s.layers[i].setDuration(seen - scene.span(i).lowerBound)
        }
        return engineJSON(s)
    }
    /// With all that is trimmed off or kept aside.
    var wholeJSON: Dict { json(to: contentEnd) }
    /// What the preview video plays: the active zone, or more when the preview range goes on after it.
    var playedJSON: Dict {
        let far = previewRange.map { $0.upperBound > scene.zoneEnd + 0.0005 } ?? false
        if far { return wholeJSON }
        var d = openBehavior.isEmpty ? json(to: scene.zoneEnd) : activeJSON
        let there = scene.pieces, aside = Set(there.filter { $1.lowerBound >= scene.zoneEnd - 0.0005 }.keys)
        if !aside.isEmpty, let ls = d["layers"]?.array { d["layers"] = .array(ls.enumerated().filter { !aside.contains($0.offset) }.map(\.element)) }
        // an open slide plays longer than it is seen outside, the fades of the song stay where they are heard there
        if !trail.isEmpty, var m = d["music"]?.object, SceneDoc.fades(m), let p = songPiece { m["_lies"] = .array([.number(p.lowerBound), .number(p.upperBound)]); d["music"] = .object(m) }
        return d
    }
    /// Where playing from `t` ends: at the end of the zone, and what is after it plays to its last thing.
    func playEnd(from t: Double) -> Double { t <= scene.zoneEnd ? scene.zoneEnd : max(contentEnd, scene.zoneEnd) }
}

/// What is not seen outside lies in the dark, what lies after the active zone is faded and hatched.
struct TrimShade: View {
    let seen: ClosedRange<Double>, zone: Double, width: CGFloat, duration: Double

    var body: some View {
        let x = { (t: Double) in min(CGFloat(t / duration) * width, width) }, a = x(seen.lowerBound), b = x(seen.upperBound), z = x(zone)
        ZStack(alignment: .leading) {
            if a > 0.5 { Rectangle().fill(.black.opacity(0.45)).frame(width: a).overlay(alignment: .trailing) { edge } }
            if z - b > 0.5 { Rectangle().fill(.black.opacity(0.45)).frame(width: z - b).overlay(alignment: .leading) { edge }.offset(x: b) }
            if width - z > 0.5 { Hatch().opacity(0.55).frame(width: width - z).overlay(alignment: .leading) { Rectangle().fill(ZoneFlag.color).frame(width: 1.5) }.offset(x: z) }
        }
        .frame(width: width, alignment: .leading)
    }
    private var edge: some View { Rectangle().fill(Color.accentColor).frame(width: 1.5) }
}

/// Like TimeWindow, but what lies beside the flag can still be clicked.
struct FlagWindow: ViewModifier {
    let width: CGFloat, shift: CGFloat
    func body(content: Content) -> some View { content.offset(x: -shift).frame(width: width, alignment: .leading).clipped() }
}

/// The end of the active zone in the Marks lane. It is always there: drag it, a double click puts it at the end of the last piece.
struct ZoneFlag: View {
    @EnvironmentObject var model: AppModel
    static let color = Color.mint
    let width: CGFloat, duration: Double

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "arrow.left.to.line").font(.system(size: 8, weight: .bold))
            Text("Active zone").font(.system(size: 9, weight: .medium)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(Self.color, in: RoundedRectangle(cornerRadius: 3)).foregroundStyle(.black)
        .contentShape(Rectangle())
        .offset(x: CGFloat(model.zoneEnd / duration) * width, y: 2)
        .onTapGesture(count: 2) { model.zoneToLastPiece() }
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { v in
                if model.lockedAround != nil { return }
                if model.heldLength == nil { model.heldLength = model.timelineLength }
                let t = model.scene.zoneEnd + Double(v.translation.width / width) * duration, snap = 7 / Double(width) * duration
                let near = (model.snapPoints(except: Layer.ID(), in: model.scene) + [model.scene.duration.rounded(), t.rounded()]).filter { $0 > 0 }.min { abs($0 - t) < abs($1 - t) }
                model.heldZone = (near.flatMap { abs($0 - t) <= snap ? $0 : nil } ?? t).clamped(max(model.cutBefore + 0.1, 1 / max(model.scene.fps, 1)), duration)
            }
            .onEnded { _ in
                let t = model.heldZone; model.heldZone = nil; model.heldLength = nil
                if let t { model.setZone(t) }
            })
        .contextMenu {
            Button("Move to Playhead") { model.setZone(model.time) }
            Button("Move to the End of the Last Piece") { model.zoneToLastPiece() }.disabled(model.scene.lastEnd <= 0)
            Button("Go There") { model.time = model.scene.zoneEnd }
        }
        .help("The active zone ends at \(clock(model.zoneEnd)): " + (model.trail.isEmpty ? "the video is that long. " : "nothing after it is ever seen outside this slide. ") + "Only you move it. Drag it, or double-click to put it at the end of the last piece.")
    }
}
