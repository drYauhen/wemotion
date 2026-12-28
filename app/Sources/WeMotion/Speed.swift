import SwiftUI

// The speed of a clip: one number, or a curve through points that are tied to pictures of the clip (`speed`, motion/pace.py). The engine
// draws with the same count, so change both together. The piece stays as long as it is, whatever the speed: only its edges change that, and
// its first picture stays the same. `hold_length: false` lets it become shorter or longer with its speed and show the same instead. Nothing
// else moves then: a piece that would run into the next one ends there, and `full_length` remembers how long it wants to be, so that it is
// whole again when it gets faster. `backwards` runs the same part from its end to its beginning: a clip begins with the picture at `to` then
// and `from` is only how far it can go; points stay with their pictures. The curve is edited in SpeedCurve.swift, over the whole clip in Clip.swift.

struct Pace: Equatable {
    struct Point: Equatable { var at: Double, speed: Double, soft = 1.0, hold = 0.0 }      // `soft`: which part of the way from the point before the change takes; `hold`: s it stands there
    static let least = 0.05, most = 20.0, step = 1.0 / 240, longest = 600.0

    /// None: one speed all the way, `even`.
    var points: [Point] = []
    var even = 1.0
    /// It runs towards the beginning of the file. Not a part of `speed`: `backwards` of the layer says it.
    var back = false

    init(even: Double) { self.even = even }
    init(points: [Point]) { self.points = points.sorted { $0.at < $1.at } }
    init(_ v: JSONValue?) {
        if let k = v?.double { even = max(k, 0) }
        points = (v?.object?["points"]?.array ?? []).compactMap { p in
            guard let a = p.array?.compactMap(\.double), a.count > 1 else { return nil }
            return Point(at: a[0], speed: a[1].clamped(Self.least, Self.most), soft: (a[safe: 2] ?? 1).clamped(0, 1), hold: (a[safe: 3] ?? 0).clamped(0, Self.longest))
        }.sorted { $0.at < $1.at }
    }
    var isCurve: Bool { !points.isEmpty }
    /// It changes nowhere, at most it stops and goes on: only then a clip with a curve is heard.
    var isSteady: Bool { points.allSatisfy { abs($0.speed - points[0].speed) < 1e-9 } }

    /// nil: as fast as it is.
    var json: JSONValue? {
        func r(_ v: Double) -> JSONValue { .number((v * 1000).rounded() / 1000) }
        if !isCurve { return abs(even - 1) < 0.0005 ? nil : r(even) }
        return .object(["points": .array(points.map { .array([r($0.at), r($0.speed)] + ($0.hold > 0.0005 ? [r($0.soft), r($0.hold)] : $0.soft < 0.9995 ? [r($0.soft)] : [])) })])
    }

    /// How fast it runs at the second x of the clip.
    func speed(at x: Double) -> Double {
        guard let f = points.first, let l = points.last else { return even }
        if x <= f.at { return f.speed }; if x >= l.at { return l.speed }
        let k = points.lastIndex { $0.at <= x }!, a = points[k], b = points[k + 1], way = (b.at - a.at) * b.soft
        let q = way > 1e-9 ? ((x - (b.at - way)) / way).clamped(0, 1) : 0
        return a.speed + (b.speed - a.speed) * q * q * (3 - 2 * q)
    }

    /// How long it stands at the second x.
    func hold(at x: Double) -> Double { points.reduce(0) { $0 + (abs($1.at - x) < 1e-6 ? $1.hold : 0) } }

    /// How long the clip runs from its second a to its second b, with the stops from a on; one at b has not begun yet. Backwards b is the smaller one.
    func time(from a: Double, to b: Double) -> Double {
        let way = back ? -1.0 : 1, long = way * (b - a)
        guard long > 0 else { return 0 }
        guard isCurve else { return long / max(even, Self.least) }
        let n = max(Int((long / Self.step).rounded(.up)), 1), d = long / Double(n)
        return (0..<n).reduce(0) { $0 + d / speed(at: a + way * (Double($1) + 0.5) * d) } + points.reduce(0) { $0 + (way * ($1.at - a) > -1e-6 && way * (b - $1.at) > 1e-6 ? $1.hold : 0) }
    }

    /// Which second of the clip is seen `t` seconds after its second a (less than 0: before it).
    func reach(from a: Double, after t: Double) -> Double {
        var x = a, left = abs(t); let way = (t < 0) != back ? -1.0 : 1
        guard isCurve else { return a + way * left * even }
        var stops = points.filter { $0.hold > 0 && way * ($0.at - a) > (t < 0 ? 1e-6 : -1e-6) }; if way > 0 { stops.reverse() }      // the next one is the last
        while left > 1e-9 {
            let next = stops.last.map { max(way * ($0.at - x), 0) } ?? .infinity, go = min(Self.step, next), v = speed(at: x + way * go / 2), need = go / v
            if need >= left { return x + way * left * v }
            x += way * go; left -= need
            if next <= Self.step { let s = stops.removeLast(); x = s.at; if s.hold >= left { return x }; left -= s.hold }
        }
        return x
    }

    /// A piece that begins at the second a gets its beginning cut off by `t` (less than 0: some of it back): where it begins now, and its
    /// curve. In the middle of a stop only the rest of the stop is left, so what is seen after the cut stays as it was.
    func cut(from a: Double, by t: Double) -> (Double, Pace) {
        let x = reach(from: a, after: t); var p = self
        guard let k = points.firstIndex(where: { $0.hold > 0 && abs($0.at - x) < 1e-6 }), t < 0 ? abs(x - a) > 1e-6 : t > 0 else { return (x, p) }
        p.points[k].hold = (t < 0 ? -t - time(from: x, to: a) + points[k].hold : time(from: a, to: x) + points[k].hold - t).clamped(0, points[k].hold); return (x, p)
    }
}

extension Layer {
    var pace: Pace { var p = Pace(d["speed"]); p.back = isBackwards; return p }
    var isBackwards: Bool { (type == "video" || isSound) && d["backwards"] == .bool(true) }
    var holdsLength: Bool { d["hold_length"] != .bool(false) }
}

/// The part of a clip a piece plays in one go, in seconds of the file; b is unlimited when the file cannot be read.
struct ClipRun {
    let a: Double, b: Double, end: String
    var again: Bool { end == "loop" || end == "bounce" }
    /// Where it begins to run and where it is over.
    func first(_ p: Pace) -> Double { p.back && b.isFinite ? b : a }
    func last(_ p: Pace) -> Double { p.back ? a : b }

    /// The second of the clip that is seen t seconds after the piece begins.
    func place(_ t: Double, _ p: Pace) -> Double {
        guard b.isFinite else { return p.reach(from: a, after: t) }
        let first = first(p), once = p.time(from: first, to: last(p)), lap = once > 0 ? (t / once + 1e-9).rounded(.down) : 0
        guard lap > 0 else { return p.reach(from: first, after: max(t, 0)).clamped(a, b) }
        guard again else { return last(p) }
        let rest = max(t - lap * once, 0)
        return p.reach(from: first, after: end == "bounce" && Int(lap) % 2 == 1 ? once - rest : rest).clamped(a, b)
    }

    /// How long a piece of `long` seconds must be at another speed to show the same.
    func length(_ long: Double, _ old: Pace, _ new: Pace) -> Double {
        var new = new; new.back = old.back
        let first = first(old), last = last(old), once = b.isFinite ? old.time(from: first, to: last) : .infinity
        if long < once + 0.0005 {
            let x = b.isFinite ? old.reach(from: first, after: long).clamped(a, b) : old.reach(from: first, after: long); return new.time(from: first, to: x) + min(max(long - old.time(from: first, to: x), 0), x != last ? new.hold(at: x) : 0)      // it may end in the middle of a stop
        }
        let one = new.time(from: first, to: last); guard again else { return one + long - once }      // the last picture stands as long as it did
        let laps = (long / once + 1e-6).rounded(.down), x = place(long, old)
        if long - laps * once < 0.0005 { return laps * one }
        return laps * one + (end == "bounce" && Int(laps) % 2 == 1 ? new.time(from: x, to: last) : new.time(from: first, to: x))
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
    /// A shape goes as it is seen: of a clip that runs backwards, and for one, it is turned around.
    static func parts(_ p: Pace, of r: ClosedRange<Double>) -> Pace {
        guard p.isCurve else { return Pace(even: p.even) }
        let q = Pace(points: p.points.map { var q = $0; q.at = (q.at - r.lowerBound) / max(r.upperBound - r.lowerBound, 0.01); return q }); return p.back ? turned(q) : q
    }
    static func fitted(_ p: Pace, to r: ClosedRange<Double>, back: Bool = false) -> Pace {
        let p = back ? turned(p) : p; return p.isCurve ? Pace(points: p.points.map { var q = $0; q.at = r.lowerBound + q.at * (r.upperBound - r.lowerBound); return q }) : p
    }
    /// The same shape from its end to its beginning. A change that takes only a part of the way lies on the other side of it then, so it gets a point more.
    static func turned(_ p: Pace) -> Pace {
        var out: [Pace.Point] = []
        for (i, q) in p.points.enumerated().reversed() {
            out.append(.init(at: 1 - q.at, speed: q.speed, hold: q.hold))
            if i > 0, q.soft < 0.9995, abs(p.points[i - 1].speed - q.speed) > 0.0005 { let long = q.at - p.points[i - 1].at; out.append(.init(at: 1 - q.at + max(long * q.soft, min(0.002, long / 2)), speed: p.points[i - 1].speed)) }
        }
        return p.isCurve ? Pace(points: out) : p
    }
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
        if let d = dance(l, start: span.lowerBound), d.end == "loop", long >= d.once - 0.0005 { return 0...d.beats * d.beat }
        let p = l.pace, one = r.b.isFinite ? p.time(from: r.first(p), to: r.last(p)) : .infinity
        if p.back, r.b.isFinite { return max(min(long >= one - 0.0005 ? r.a : p.reach(from: r.b, after: long), r.b - 0.01), 0)...r.b }
        return r.a...max(long >= one - 0.0005 ? r.b : l.pace.reach(from: r.a, after: long), r.a + 0.01)
    }

    /// The latest end the piece may have: the next one on its track.
    private func room(_ i: Int, in s: SceneDoc) -> Double {
        let sp = s.pieces, rows = s.rows, me = sp[i]!
        return sp.filter { $0.key != i && rows[$0.key] == rows[i] && $0.value.lowerBound > me.lowerBound + 0.0005 }.map(\.value.lowerBound).min() ?? .infinity
    }

    /// A clip or a sound gets another speed. While the mouse is held everything is counted from how it was when it was pressed.
    /// `keep`: the second of the clip the playhead stays on; without it the playhead stays where it is in time.
    func setSpeed(_ id: Layer.ID, _ new: Pace, keep: Double? = nil) {
        guard let k = scene.layers.firstIndex(where: { $0.id == id }), !scene.layers[k].isLocked, lockedAround == nil else { return }
        var base = scene
        if mouseDown() { if speedOrigin?.id == id { base = speedOrigin!.scene } else { speedOrigin = (id, scene) } } else { speedOrigin = nil }
        guard let i = base.layers.firstIndex(where: { $0.id == id }), let span = base.pieces[i] else { return }
        let old = base.layers[i]; var s = base, l = old, new = new; new.back = old.isBackwards
        l.d["speed"] = new.json
        if followsSpeed(i, in: base) {
            let want = clipRun(old).length(old.d["full_length"]?.double ?? span.upperBound - span.lowerBound, old.pace, new), fits = room(i, in: base) - span.lowerBound
            l.setDuration(min(want, fits)); if want > fits + 0.0005 { l.d["full_length"] = .number((want * 1000).rounded() / 1000) }
        } else { l.d["full_length"] = nil }
        s.layers[i] = l; put(s, from: base, tracks: [:])
        if let keep { show(second: keep, of: id) }
    }

    /// The playhead goes to where a second of the clip is seen first, if it is seen at all.
    func show(second x: Double, of id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }) else { return }
        if clipOpen == id { clipTime = x.clamped(0, fileLength(scene.layers[i]) ?? x); return }
        let l = scene.layers[i], span = scene.span(i), a = clipRun(l).first(l.pace)
        if let d = dance(l, start: span.lowerBound) { time = d.when(x, in: span); return }
        time = (span.lowerBound + l.pace.time(from: a, to: x)).clamped(span.lowerBound, max(span.upperBound - 0.01, span.lowerBound))
    }
    /// The second of the clip under the playhead, nil when the piece is not there.
    func secondNow(_ i: Int) -> Double? {
        if scene.layers[i].id == clipOpen { return clipTime }
        let span = scene.span(i), l = scene.layers[i]
        return time >= span.lowerBound - 0.0005 && time <= span.upperBound + 0.0005 ? dance(l, start: span.lowerBound)?.place(time) ?? clipRun(l).place(time - span.lowerBound, l.pace) : nil
    }

    /// The same part of the clip runs from its end to its beginning, or forwards again: the piece stays where it is and as long as it is.
    /// What is seen when it is pulled longer then is what comes next in its own direction.
    func setBackwards(_ ids: Set<Layer.ID>, _ on: Bool) {
        var s = scene
        for i in s.layers.indices where ids.contains(s.layers[i].id) && canRunBackwards(s.layers[i]) && s.layers[i].isBackwards != on {
            let l = s.layers[i], part = shownPart(i, in: scene), r = clipRun(l), whole = fileLength(l), ms = { (v: Double) in JSONValue.number((v * 1000).rounded() / 1000) }
            s.layers[i].d["backwards"] = on ? .bool(true) : nil
            guard r.b.isFinite, (l.d["pose_beats"]?.object?["frames"]?.array ?? []).isEmpty else { continue }      // chosen poses only change their order
            let all = part.lowerBound < r.a + 0.002 && part.upperBound > r.b - 0.002      // it plays all it may, perhaps again and again
            let a = all ? r.a : on ? 0 : part.lowerBound, b = all || on ? part.upperBound : .infinity
            s.layers[i].d["from"] = a > 0.0005 ? ms(a) : nil; s.layers[i].d["to"] = b < (whole ?? .infinity) - 0.0005 ? ms(b) : nil
        }
        scene = s
    }
    func canRunBackwards(_ l: Layer) -> Bool { (l.type == "video" || l.isSound) && !l.isLocked && lockedAround == nil }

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
            setSpeed(id, SpeedShapes.fitted(p, to: curvePart(i), back: scene.layers[i].isBackwards))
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
            BackwardsToggle(ids: [id], on: l.isBackwards)
            if !l.isOpen { HoldLengthToggle(id: id, on: l.holdsLength) }
        }
    }
}

struct BackwardsToggle: View {
    let ids: Set<Layer.ID>, on: Bool
    @EnvironmentObject var model: AppModel
    var body: some View {
        Toggle("Play Backwards", isOn: Binding(get: { on }, set: { model.setBackwards(ids, $0) }))
            .help("The same part from its end to its beginning, its sound too. To turn only a part of a clip around, split it first (⌘B).")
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
