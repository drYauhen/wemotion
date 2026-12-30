import SwiftUI

// The whole project as a tree, for the list on the left: every slide with an arrow, what is in it under it, wherever somebody is.
// A layer inside a slide gets a new id each time the slide is opened (SceneDoc.opened). `insides` remembers what was in each slide, so that
// the same layer keeps its id in the tree and on the timeline: a slide that is unfolded stays so when things are moved, renamed or opened.

struct OutlineRow: Identifiable, Equatable {
    let layer: Layer, way: [Int]      // the numbers of the layers that lead to it, from the project down
    let path: [String]                // the names of the slides around it
    let mine: Bool                    // it lies in the open slide
    let holds: Bool, unfolded: Bool   // there is something in it, and it is seen under it
    let note: String?, badge: String?
    var id: Layer.ID { layer.id }
}

struct OutlineMemo { let scene: SceneDoc, trail: [AppModel.Opened], unfolded: Set<Layer.ID>, all: Bool, rows: [OutlineRow] }

extension AppModel {
    /// The rows of the tree, from the top of the list down. `all`: also what is folded. Counted again only after a change, not while it plays.
    func outline(all: Bool = false) -> [OutlineRow] {
        if let m = outlineMemo, m.all == all, m.scene == scene, m.trail == trail, m.unfolded == unfolded { return m.rows }
        let rows = rows(of: trail.first?.doc ?? scene, holder: nil, way: [], path: [], open: true, uses: [], all: all)
        outlineMemo = OutlineMemo(scene: scene, trail: trail, unfolded: unfolded, all: all, rows: rows)
        return rows
    }

    /// `open`: this is the open slide or one around it. `uses`: the linked slides on the way, one of them in itself would never end.
    private func rows(of doc: SceneDoc, holder: Layer?, way: [Int], path: [String], open: Bool, uses: Set<String>, all: Bool) -> [OutlineRow] {
        let k = way.count, pieces = doc.pieces, long = doc.duration, some = Array(doc.layers.enumerated())
        let order = some.filter { $1.isZone }.reversed() + some.filter { $1.isPicture }.reversed() + some.filter { $1.isSound }     // the front one first
        return order.flatMap { i, l -> [OutlineRow] in
            let live = open && trail[safe: k]?.id == l.id ? trail[safe: k + 1]?.doc ?? scene : nil      // the open slide itself is newer than any copy
            var c = l.isSlide ? doc.content(l).d : [:]; let ls = c.removeValue(forKey: "layers")?.array ?? []
            let holds = l.isSlide && l.shown.isEmpty && !(live?.layers.isEmpty ?? ls.isEmpty) && !(l.use.map(uses.contains) ?? false)
            let seen = holds && (all || unfolded.contains(l.id))

            var role = doc.role(l), badge: String?
            if role == nil, holder?.d["collage"] != nil { role = l.roleInCollage }
            var does = l.isSlide ? SceneDoc.title(SceneDoc(props: c, layers: []).behavior.nonEmpty ?? (l.d["collage"] != nil ? "collage" : "")).nonEmpty.map { "inside: " + $0 } : nil
            if live != nil, k == trail.count - 1 { does = openBehaviorSummary }
            if l.isZone { let s = l.zoneSpan(long); role = l.zoneOnly ? "only lines sent to it" : nil; badge = "\(clock(s.start))–\(clock(s.end))" }
            else if l.isSlide { badge = fmt(doc.length(l)) + " s" }
            else if !l.isOpen || (l.d["start"]?.double ?? 0) > 0 { let s = pieces[i] ?? 0...max(long, 0.05); badge = "\(clock(s.lowerBound))–\(clock(s.upperBound))" }

            let row = OutlineRow(layer: l, way: way + [i], path: path, mine: open && k == trail.count, holds: holds, unfolded: seen,
                                 note: [role, does].compactMap { $0 }.joined(separator: " · ").nonEmpty, badge: badge)
            guard seen else { return [row] }
            return [row] + rows(of: live ?? inside(l, of: doc), holder: l, way: way + [i], path: path + [l.title], open: live != nil,
                                uses: l.use.map { uses.union([$0]) } ?? uses, all: all)
        }
    }

    /// What is in a slide, with the ids it had the last time.
    private func inside(_ l: Layer, of doc: SceneDoc) -> SceneDoc {
        let from = doc.content(l), old = insides[l.id]
        if let old, old.from == from, old.doc.props["shared"] == doc.props["shared"] { return old.doc }
        let new = opened(l, of: doc); insides[l.id] = (from, new); return new
    }
    func opened(_ l: Layer, of doc: SceneDoc) -> SceneDoc { let new = doc.opened(l); return insides[l.id].map { new.keepingIDs(of: $0.doc) } ?? new }

    /// Before another slide is opened: what is open now keeps its ids, too.
    func rememberOpen() {
        for (k, o) in trail.enumerated() { if let l = o.doc.layers.first(where: { $0.id == o.id }) { insides[o.id] = (o.doc.content(l), trail[safe: k + 1]?.doc ?? scene) } }
    }

    // MARK: what is done in the tree

    /// Expand All, and once everything is unfolded, Collapse All.
    func foldOrUnfoldAll() { if allUnfolded { foldAll() } else { unfoldAll() } }
    var allUnfolded: Bool { outline().allSatisfy { !$0.holds || $0.unfolded } }
    func fold(_ id: Layer.ID) { if unfolded.remove(id) == nil { unfolded.insert(id) } }
    func unfoldAll() { unfolded = Set(outline(all: true).filter(\.holds).map(\.id)) }
    /// All but the way to the open slide.
    func foldAll() { unfolded = Set(trail.map(\.id)) }

    /// Clicked in the list: a layer of the open slide is selected, to any other one the timeline goes. The open slide itself shows its settings.
    func pick(_ ids: Set<Layer.ID>, looking: Bool = false) {
        let mine = ids.intersection(scene.layers.map(\.id))
        if mine.isEmpty, ids.count == 1, looking || ids.first != trail.last?.id, let r = outline(all: looking).first(where: { $0.id == ids.first }) { go(to: r.way) }
        else { selected = mine }
    }

    /// Goes to the slide a layer lies in, up, down or sideways, selects the layer and moves to its start.
    func go(to way: [Int]) {
        guard let last = way.last, (try? agentShow(Array(way.dropLast()), time: nil, select: last)) != nil else { return }
        jump(to: scene.layers[last].id)
    }

    /// Dragged in the list: another order in the open slide. Nothing goes from slide to slide here.
    func moveRows(_ from: IndexSet, to: Int) {
        let rows = outline(), own = rows.indices.filter { rows[$0].mine }, around = trail.count
        guard let f = from.first, let first = own.first, let last = own.last else { return }
        let end = rows[(last + 1)...].firstIndex { $0.way.count <= around + 1 } ?? rows.count       // what is unfolded under the last one is passed, too
        let zones = rows[f].layer.isZone, kind = own.filter { zones ? rows[$0].layer.isZone : rows[$0].layer.isPicture }
        guard (first...end).contains(to), from.allSatisfy(kind.contains) else { return }
        var ls = kind.map { rows[$0].layer }
        ls.move(fromOffsets: IndexSet(from.compactMap(kind.firstIndex)), toOffset: kind.filter { $0 < to }.count)
        scene.layers = zones ? scene.layers.filter { !$0.isZone } + ls.reversed() : ls.reversed() + scene.layers.filter { !$0.isPicture }
    }
}

// MARK: - One row

/// The small arrow after a name. It is always there when something can be unfolded; it can be hit beside it, too.
struct FoldArrow: View {
    let open: Bool, act: () -> Void

    var body: some View {
        Button(action: act) {
            Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                .foregroundStyle(.secondary).frame(width: 18, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().help(open ? "Fold it" : "Show what is in it").accessibilityLabel(open ? "Fold" : "Unfold")
    }
}

struct OutlineLine: View {
    let model: AppModel      // not observed: only the rows of the open slide follow the playhead
    let row: OutlineRow
    var looking = false

    var body: some View {
        let arrow = row.holds && !looking ? FoldArrow(open: row.unfolded) { model.fold(row.id) } : nil
        Group {
            if row.mine { LayerRow(layer: row.layer, note: row.note, badge: row.badge, tint: tint, arrow: arrow) }
            else { FarRow(layer: row.layer, note: looking ? (["Project"] + row.path).joined(separator: " › ") : [row.note, row.badge].compactMap { $0 }.joined(separator: " · "), tint: tint, arrow: arrow) }
        }
        .padding(.leading, looking ? 0 : CGFloat(row.way.count - 1) * 12)
    }
    private var tint: Color? { row.layer.isZone ? .pink : row.layer.isSound ? .green : nil }
}

/// A layer that lies in another slide than the open one: it is only shown, a click goes there.
struct FarRow: View {
    let layer: Layer, note: String, tint: Color?, arrow: FoldArrow?

    var body: some View {
        let off = layer.has(.off)
        HStack(spacing: 6) {
            LayerLabel(layer: layer, note: [off ? "off" : nil, note.nonEmpty].compactMap { $0 }.joined(separator: " · "), tint: tint, arrow: arrow) { }.opacity(off ? 0.35 : 0.8)
            Spacer(minLength: 0)
            Group {
                if layer.has(.hidden) { Image(systemName: "eye.slash") }
                if layer.isLocked { Image(systemName: "lock.fill") }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle()).help(layer.title + ". Click to go there.")
    }
}
