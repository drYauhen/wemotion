import Foundation

// Rows of slides on the timeline. Neighbouring slides of the layer list share rows, like clips on tracks, and of two slides
// that overlap in time the upper row is always the one drawn in front. A row is remembered in the file (`row`, 0 = the lowest;
// the engine does not read it) as soon as it differs from the plain packing, so that moving one slide never moves another.

extension SceneDoc {
    /// Layer indices of slides that lie next to each other in the list, from the back to the front.
    var slideGroups: [[Int]] {
        var out: [[Int]] = [], last = -2
        for i in layers.indices where layers[i].isSlide {
            if i == last + 1 { out[out.count - 1].append(i) } else { out.append([i]) }
            last = i
        }
        return out
    }

    private func overlap(_ a: Int, _ b: Int, _ st: [Int: Double]) -> Bool {
        let x = st[a] ?? 0, y = st[b] ?? 0
        return x < y + layers[b].slideDuration - 0.001 && y < x + layers[a].slideDuration - 0.001
    }

    /// Rows by layer index: the wanted row where the slides behind it leave it free, else the first one above them.
    private func stacked(_ group: [Int], _ wanted: [Int: Double]) -> [Int: Int] {
        let st = starts
        var at: [Int: Double] = [:]
        for i in group {
            let floor = group.filter { at[$0] != nil && overlap($0, i, st) }.map { at[$0]! }.max() ?? -.infinity
            let above = floor.isFinite ? floor + 1 : 0
            at[i] = wanted[i].map { $0 > floor ? $0 : above } ?? above
        }
        let used = Set(at.values).sorted()
        return at.mapValues { used.firstIndex(of: $0)! }
    }

    /// The row of every slide in its group.
    var rows: [Int: Int] {
        slideGroups.reduce(into: [:]) { out, g in
            out.merge(stacked(g, g.reduce(into: [:]) { $0[$1] = layers[$1].d["row"]?.double })) { $1 }
        }
    }

    /// The slides stay in the rows they had in `old`. Only a slide that moved in time and now runs into another one gets a
    /// different row: the nearest free one, or a new row between.
    func keepingRows(of old: SceneDoc) -> SceneDoc {
        guard layers.contains(where: \.isSlide) else { return self }
        let oldRows = old.rows, oldStarts = old.starts, st = starts
        let before = Dictionary(old.layers.indices.map { (old.layers[$0].id, $0) }) { a, _ in a }
        var out = self
        for i in out.layers.indices { out.layers[i].d["row"] = nil }
        let plain = out.rows
        for g in slideGroups {
            var at: [Int: Double] = [:], moved: [Int] = []
            for i in g {
                if let k = before[layers[i].id], let r = oldRows[k], abs((oldStarts[k] ?? 0) - (st[i] ?? 0)) < 0.0005,
                   abs(old.layers[k].slideDuration - layers[i].slideDuration) < 0.0005 { at[i] = Double(r) } else { moved.append(i) }
            }
            for i in moved {
                let near = at.keys.filter { overlap($0, i, st) }
                let lo = near.filter { $0 < i }.map { at[$0]! }.max() ?? -.infinity
                let hi = near.filter { $0 > i }.map { at[$0]! }.min() ?? .infinity
                let want = before[layers[i].id].flatMap { oldRows[$0] }.map(Double.init)
                if let w = want, lo < w, w < hi { at[i] = w; continue }
                let w = want ?? (lo.isFinite ? lo + 1 : 0)
                let free = Set(at.values).filter { lo < $0 && $0 < hi }
                at[i] = free.min { abs($0 - w) < abs($1 - w) }
                    ?? (lo.isFinite && hi.isFinite ? (lo + hi) / 2 : lo.isFinite ? lo + 1 : hi.isFinite ? hi - 1 : 0)
            }
            let rows = stacked(g, at)
            if g.contains(where: { rows[$0] != plain[$0] }) { for i in g { out.layers[i].d["row"] = .number(Double(rows[i]!)) } }
        }
        return out
    }
}
