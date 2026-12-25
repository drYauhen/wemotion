import SwiftUI

// The speed of a clip: one number, or a curve through points that are tied to pictures of the clip (`speed`, motion/pace.py). The engine
// draws with the same count, so change both together. The piece stays as long as it is, whatever the speed: only its edges change that, and
// its first picture stays the same. `hold_length: false` lets it become shorter or longer with its speed and show the same instead. Nothing
// else moves then: a piece that would run into the next one ends there, and `full_length` remembers how long it wants to be, so that it is
// whole again when it gets faster. The curve is edited in SpeedCurve.swift, over the whole clip in Clip.swift.

struct Pace: Equatable {
    struct Point: Equatable { var at: Double, speed: Double, soft = 1.0 }      // `soft`: which part of the way from the point before the change takes
    static let least = 0.05, most = 20.0, step = 1.0 / 240

    /// None: one speed all the way, `even`.
    var points: [Point] = []
    var even = 1.0

    init(even: Double) { self.even = even }
    init(points: [Point]) { self.points = points.sorted { $0.at < $1.at } }
    init(_ v: JSONValue?) {
        if let k = v?.double { even = max(k, 0) }
        points = (v?.object?["points"]?.array ?? []).compactMap { p in
            guard let a = p.array?.compactMap(\.double), a.count > 1 else { return nil }
            return Point(at: a[0], speed: a[1].clamped(Self.least, Self.most), soft: (a[safe: 2] ?? 1).clamped(0, 1))
        }.sorted { $0.at < $1.at }
    }
    var isCurve: Bool { !points.isEmpty }

    /// nil: as fast as it is.
    var json: JSONValue? {
        func r(_ v: Double) -> JSONValue { .number((v * 1000).rounded() / 1000) }
        if !isCurve { return abs(even - 1) < 0.0005 ? nil : r(even) }
        return .object(["points": .array(points.map { .array([r($0.at), r($0.speed)] + ($0.soft < 0.9995 ? [r($0.soft)] : [])) })])
    }

    /// How fast it runs at the second x of the clip.
    func speed(at x: Double) -> Double {
        guard let f = points.first, let l = points.last else { return even }
        if x <= f.at { return f.speed }; if x >= l.at { return l.speed }
        let k = points.lastIndex { $0.at <= x }!, a = points[k], b = points[k + 1], way = (b.at - a.at) * b.soft
        let q = way > 1e-9 ? ((x - (b.at - way)) / way).clamped(0, 1) : 0
        return a.speed + (b.speed - a.speed) * q * q * (3 - 2 * q)
    }

    /// How long the clip runs from its second a to its second b.
    func time(from a: Double, to b: Double) -> Double {
        guard b > a else { return 0 }
        guard isCurve else { return (b - a) / max(even, Self.least) }
        let n = max(Int(((b - a) / Self.step).rounded(.up)), 1), d = (b - a) / Double(n)
        return (0..<n).reduce(0) { $0 + d / speed(at: a + (Double($1) + 0.5) * d) }
    }

    /// Which second of the clip is seen `t` seconds after its second a (less than 0: before it).
    func reach(from a: Double, after t: Double) -> Double {
        guard isCurve else { return a + t * even }
        var x = a, left = abs(t); let way = t < 0 ? -1.0 : 1
        while left > 1e-9 {
            let v = speed(at: x + way * Self.step / 2), need = Self.step / v
            if need >= left { return x + way * left * v }
            x += way * Self.step; left -= need
        }
        return x
    }
}

extension Layer {
    var pace: Pace { Pace(d["speed"]) }
    var holdsLength: Bool { d["hold_length"] != .bool(false) }
}

/// The part of a clip a piece plays in one go, in seconds of the file; b is unlimited when the file cannot be read.
struct ClipRun {
    let a: Double, b: Double, end: String
    var again: Bool { end == "loop" || end == "bounce" }

    /// The second of the clip that is seen t seconds after the piece begins.
    func place(_ t: Double, _ p: Pace) -> Double {
        guard b.isFinite else { return p.reach(from: a, after: t) }
        let once = p.time(from: a, to: b), lap = once > 0 ? (t / once + 1e-9).rounded(.down) : 0
        guard lap > 0 else { return min(p.reach(from: a, after: max(t, 0)), b) }
        guard again else { return b }
        let rest = max(t - lap * once, 0)
        return p.reach(from: a, after: end == "bounce" && Int(lap) % 2 == 1 ? once - rest : rest).clamped(a, b)
    }

    /// How long a piece of `long` seconds must be at another speed to show the same.
    func length(_ long: Double, _ old: Pace, _ new: Pace) -> Double {
        let once = b.isFinite ? old.time(from: a, to: b) : .infinity
        if long < once + 0.0005 { return new.time(from: a, to: min(old.reach(from: a, after: long), b)) }
        let one = new.time(from: a, to: b); guard again else { return one + long - once }      // the last picture stands as long as it did
        let laps = (long / once + 1e-6).rounded(.down), x = place(long, old)
        if long - laps * once < 0.0005 { return laps * one }
        return laps * one + (end == "bounce" && Int(laps) % 2 == 1 ? new.time(from: x, to: b) : new.time(from: a, to: x))
    }
}

/// Curves in the library: the moments of their points are parts of what a piece shows, 0..1, so they fit clips of any length.
enum SpeedShapes {
    typealias Shape = (name: String, pace: Pace)
    static let own: [Shape] = [
        ("Fast, Slow, Fast", [(0.3, 3, 1), (0.45, 1, 1), (0.6, 1, 1), (0.75, 3, 1)]), ("Slow, Fast, Slow", [(0.2, 1, 1), (0.4, 4, 1), (0.6, 4, 1), (0.8, 1, 1)]),
        ("Speeding Up", [(0, 1, 1), (1, 4, 1)]), ("Slowing Down", [(0, 4, 1), (1, 1, 1)]), ("Sudden", [(0, 1, 1), (0.5, 4, 0)]),
    ].map { n, ps in (n, Pace(points: ps.map { .init(at: $0.0, speed: $0.1, soft: $0.2) })) }

    static func file(_ library: URL) -> URL { library.appendingPathComponent("speed_curves.json") }
    static func saved(_ library: URL) -> [Shape] {
        guard let d = try? Data(contentsOf: file(library)), let o = JSONValue(any: try? JSONSerialization.jsonObject(with: d)).object else { return [] }
        return o.sorted { $0.key < $1.key }.map { ($0.key, Pace($0.value)) }.filter(\.1.isCurve)
    }
    static func save(_ all: [Shape], _ library: URL) throws {
        let o = Dictionary(all.map { ($0.name, ($0.pace.json ?? .null).any) }) { _, b in b }
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: file(library), options: .atomic)
    }
    static func parts(_ p: Pace, of r: ClosedRange<Double>) -> Pace { p.isCurve ? Pace(points: p.points.map { var q = $0; q.at = (q.at - r.lowerBound) / max(r.upperBound - r.lowerBound, 0.01); return q }) : p }
    static func fitted(_ p: Pace, to r: ClosedRange<Double>) -> Pace { p.isCurve ? Pace(points: p.points.map { var q = $0; q.at = r.lowerBound + q.at * (r.upperBound - r.lowerBound); return q }) : p }
}

extension AppModel {
    func clipRun(_ l: Layer) -> ClipRun {
        let whole = fileLength(l), a = max(l.d["from"]?.double ?? 0, 0), b = min(l.d["to"]?.double ?? .infinity, whole ?? .infinity)
        return ClipRun(a: a, b: b > a ? b : whole.map { max($0, a + 0.05) } ?? .infinity, end: l.d["end"]?.string ?? (l.isSound ? "hide" : "loop"))
    }

    /// Does a new speed change how long the piece is? Only when it was told to, has an end of its own and nothing else says when it ends.
    func followsSpeed(_ i: Int, in s: SceneDoc) -> Bool {
        let l = s.layers[i]
        return !l.holdsLength && !l.isOpen && !s.isPlaced(l) && l.d["visit"] == nil && l.pin("end") == nil && (l.d["pose_beats"]?.object?["frames"]?.array ?? []).isEmpty
    }

    /// The part of the clip the piece shows, or would show if there was room for it.
    func shownPart(_ i: Int, in s: SceneDoc) -> ClosedRange<Double> {
        let l = s.layers[i], r = clipRun(l), span = s.span(i), long = l.d["full_length"]?.double ?? span.upperBound - span.lowerBound
        let one = r.b.isFinite ? l.pace.time(from: r.a, to: r.b) : .infinity
        return r.a...max(long >= one - 0.0005 ? r.b : l.pace.reach(from: r.a, after: long), r.a + 0.01)
    }

    /// The latest end the piece may have: the next one on its track, or the end of the video when that is fixed.
    private func room(_ i: Int, in s: SceneDoc) -> Double {
        let sp = s.pieces, rows = s.rows, me = sp[i]!
        let next = sp.filter { $0.key != i && rows[$0.key] == rows[i] && $0.value.lowerBound > me.lowerBound + 0.0005 }.map(\.value.lowerBound).min() ?? .infinity
        let open = trail.isEmpty && (s.props["duration"]?.double == nil || grows)
        return min(next, open ? .infinity : max(s.duration, me.upperBound))
    }

    /// A clip or a sound gets another speed. While the mouse is held everything is counted from how it was when it was pressed.
    /// `keep`: the second of the clip the playhead stays on; without it the playhead stays where it is in time.
    func setSpeed(_ id: Layer.ID, _ new: Pace, keep: Double? = nil) {
        guard let k = scene.layers.firstIndex(where: { $0.id == id }), !scene.layers[k].isLocked, lockedAround == nil else { return }
        var base = scene
        if mouseDown() { if speedOrigin?.id == id { base = speedOrigin!.scene } else { speedOrigin = (id, scene) } } else { speedOrigin = nil }
        guard let i = base.layers.firstIndex(where: { $0.id == id }), let span = base.pieces[i] else { return }
        let old = base.layers[i]; var s = base, l = old
        l.d["speed"] = new.json
        if followsSpeed(i, in: base) {
            let want = clipRun(old).length(old.d["full_length"]?.double ?? span.upperBound - span.lowerBound, old.pace, new), fits = room(i, in: base) - span.lowerBound
            l.setDuration(min(want, fits)); if want > fits + 0.0005 { l.d["full_length"] = .number((want * 1000).rounded() / 1000) }
        } else { l.d["full_length"] = nil }
        s.layers[i] = l; put(grown(s), from: base, tracks: [:])
        if let keep { show(second: keep, of: id) }
    }

    /// The playhead goes to where a second of the clip is seen first, if it is seen at all.
    func show(second x: Double, of id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }) else { return }
        if clipOpen == id { clipTime = x.clamped(0, fileLength(scene.layers[i]) ?? x); return }
        let l = scene.layers[i], span = scene.span(i), a = clipRun(l).a
        time = (span.lowerBound + l.pace.time(from: a, to: max(x, a))).clamped(span.lowerBound, max(span.upperBound - 0.01, span.lowerBound))
    }
    /// The second of the clip under the playhead, nil when the piece is not there.
    func secondNow(_ i: Int) -> Double? {
        if scene.layers[i].id == clipOpen { return clipTime }
        let span = scene.span(i), l = scene.layers[i]
        return time >= span.lowerBound - 0.0005 && time <= span.upperBound + 0.0005 ? clipRun(l).place(time - span.lowerBound, l.pace) : nil
    }

    func holdLength(_ id: Layer.ID, _ on: Bool) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }) else { return }
        var l = scene.layers[i]; l.d["hold_length"] = on ? nil : .bool(false); if on { l.d["full_length"] = nil }; scene.layers[i] = l
    }

    // MARK: curves for other clips

    func copySpeed(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }) else { return }
        copiedSpeed = SpeedShapes.parts(scene.layers[i].pace, of: curvePart(i))
    }
    /// A curve in parts of what is shown comes on clips, on each over all it shows, on an open one over the whole file. A sound takes only a plain speed.
    func giveSpeed(_ p: Pace, to ids: Set<Layer.ID>) {
        for id in scene.layers.map(\.id) where ids.contains(id) {
            guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].type == "video" || scene.layers[i].isSound && !p.isCurve else { continue }
            setSpeed(id, SpeedShapes.fitted(p, to: curvePart(i)))
        }
        speedPoint = nil
    }
    func openSpeed(_ id: Layer.ID) { selected = [id]; if clipOpen == nil { speedOpen = true } }
}

/// The speed in the inspector of a clip or a sound: one number, or the curve under the timeline.
struct SpeedRows: View {
    @Binding var d: Dict
    var range = 0.1...3.0
    @EnvironmentObject var model: AppModel

    var body: some View {
        let l = Layer(d: d), p = l.pace
        if let id = model.selection {
            if p.isCurve {
                LabeledContent("Speed") { HStack { Text("a curve, \(p.points.count) \(p.points.count == 1 ? "point" : "points")").foregroundStyle(.secondary); Button("Edit…") { model.openSpeed(id) } } }
            } else {
                SliderField(label: "Speed", value: Binding(get: { p.even }, set: { model.setSpeed(id, Pace(even: ($0 * 100).rounded() / 100)) }), range: range, help: l.isSound ? "Faster or slower, the pitch stays" : "")
                if l.type == "video" { LabeledContent("") { Button("Speed Curve…") { model.openSpeed(id) }.help("A speed that changes, through points you set") } }
            }
            if !l.isOpen { HoldLengthToggle(id: id, on: l.holdsLength) }
        }
    }
}

struct HoldLengthToggle: View {
    let id: Layer.ID, on: Bool
    @EnvironmentObject var model: AppModel
    var body: some View {
        Toggle("Length Follows the Speed", isOn: Binding(get: { !on }, set: { model.holdLength(id, !$0) }))
            .help("Off: the piece stays as long as it is and shows more or less of the clip. On: a faster piece becomes shorter, a slower one longer, and it shows the same.")
    }
}
