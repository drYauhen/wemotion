import Foundation

// Tracks of the timeline. Everything but the zones is a piece that lies on a track, like in a video editor, and of two pieces that
// overlap in time the one on the higher track is always the one drawn in front, because the order of the layers in the file is the
// order of drawing. A track is remembered in the file (`track`, 0 = the lowest; the engine does not read it) as soon as it differs
// from the plain packing, so that moving one piece never moves another.

extension SceneDoc {
    private static func overlap(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> Bool {
        x.lowerBound < y.upperBound - 0.001 && y.lowerBound < x.upperBound - 0.001
    }

    /// Tracks by layer index: the wanted track where the pieces behind it leave it free, else the first one above them.
    private func stacked(_ sp: [Int: ClosedRange<Double>], _ wanted: [Int: Double]) -> [Int: Int] {
        var at: [(i: Int, on: Double, span: ClosedRange<Double>)] = []
        for i in sp.keys.sorted() {
            let floor = at.filter { Self.overlap($0.span, sp[i]!) }.map(\.on).max() ?? -.infinity
            let above = floor.isFinite ? floor + 1 : 0
            at.append((i, wanted[i].map { $0 > floor ? $0 : above } ?? above, sp[i]!))
        }
        let used = Dictionary(uniqueKeysWithValues: Set(at.map(\.on)).sorted().enumerated().map { ($1, $0) })
        return Dictionary(uniqueKeysWithValues: at.map { ($0.i, used[$0.on]!) })
    }

    /// The track of every piece, 0 = the lowest.
    var rows: [Int: Int] {
        let sp = pieces; return stacked(sp, sp.keys.reduce(into: [:]) { $0[$1] = layers[$1].d["track"]?.double })
    }

    /// The pieces stay on the tracks they had in `old`. Only a piece that moved in time and now runs into another one gets a
    /// different track: the nearest free one, or a new one between. `wanted`: tracks somebody chose just now.
    func keepingRows(of old: SceneDoc, wanted: [Layer.ID: Double] = [:]) -> SceneDoc {
        guard layers.contains(where: { !$0.isZone }) else { return self }
        let oldRows = old.rows, was = old.pieces, now = pieces
        let before = Dictionary(old.layers.indices.map { (old.layers[$0].id, $0) }) { a, _ in a }
        var out = self, at: [Int: Double] = [:], moved: [Int] = []
        for i in out.layers.indices { out.layers[i].d["track"] = nil; out.layers[i].d["row"] = nil }
        let plain = out.rows, all = now.keys.sorted()
        for i in all {
            if let w = wanted[layers[i].id] { at[i] = w; continue }
            if let k = before[layers[i].id], let r = oldRows[k], let a = was[k], abs(a.lowerBound - now[i]!.lowerBound) < 0.0005, abs(a.upperBound - now[i]!.upperBound) < 0.0005 { at[i] = Double(r) }
            else { moved.append(i) }
        }
        for i in moved {
            let near = at.keys.filter { Self.overlap(now[$0]!, now[i]!) }
            let lo = near.filter { $0 < i }.map { at[$0]! }.max() ?? -.infinity
            let hi = near.filter { $0 > i }.map { at[$0]! }.min() ?? .infinity
            let want = before[layers[i].id].flatMap { oldRows[$0] }.map(Double.init)
            if let w = want, lo < w, w < hi { at[i] = w; continue }
            let w = want ?? (lo.isFinite ? lo + 1 : 0)
            let free = Set(at.values).filter { lo < $0 && $0 < hi }
            at[i] = free.min { abs($0 - w) < abs($1 - w) }
                ?? (lo.isFinite && hi.isFinite ? (lo + hi) / 2 : lo.isFinite ? lo + 1 : hi.isFinite ? hi - 1 : 0)
        }
        let rows = stacked(now, at)
        if all.contains(where: { rows[$0] != plain[$0] }) { for i in all { out.layers[i].d["track"] = .number(Double(rows[i]!)) } }
        return out
    }

    /// Puts pieces on a track. Where it is taken at their time they get a new one beside it: above it on the way `up`, else below.
    /// The list follows, for its order is the order of drawing; panels and screens keep their order among themselves.
    /// Returns the tracks of all pieces for `keepingRows`. `tracks`: those before.
    mutating func lift(_ ids: Set<Layer.ID>, to track: Int, up: Bool, tracks: [Layer.ID: Int]) -> [Layer.ID: Double] {
        let sp = pieces, mine = sp.filter { ids.contains(layers[$0.key].id) }.map(\.value)
        let taken = sp.contains { i, a in !ids.contains(layers[i].id) && tracks[layers[i].id] == track && mine.contains { Self.overlap($0, a) } }
        var wanted = tracks.mapValues(Double.init)
        for id in ids { wanted[id] = Double(track) + (taken ? (up ? 0.5 : -0.5) : 0) }
        let placed = layers.filter(isPlaced), on = { (l: Layer) in l.isZone ? Double.infinity : wanted[l.id] ?? 0 }
        layers = layers.enumerated().sorted { (on($0.element), $0.offset) < (on($1.element), $1.offset) }.map(\.element)
        var next = placed.makeIterator()
        for i in layers.indices where isPlaced(layers[i]) { layers[i] = next.next()! }
        return wanted
    }

    /// Tracks by the id of the piece.
    var tracks: [Layer.ID: Int] { Dictionary(uniqueKeysWithValues: rows.map { (layers[$0].id, $1) }) }
}
