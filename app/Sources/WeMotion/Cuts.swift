import SwiftUI

// What a video editor does with pieces that are there already: cut one in two at the playhead, slip what is in it, close a gap,
// let a piece take over from the one before with a transition (motion/transitions.py). Moving and trimming: Pieces.swift.

extension SceneDoc {
    /// The piece on the same track that ends where this one starts.
    func before(_ id: Layer.ID) -> Layer? {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return nil }
        let sp = pieces, rows = self.rows
        guard let me = sp[i], let row = rows[i] else { return nil }
        return sp.first { j, a in j != i && rows[j] == row && a.lowerBound < me.lowerBound && abs(a.upperBound - me.lowerBound) <= 0.05 && layers[j].type != "lyrics" }.map { layers[$0.key] }
    }

    /// The hole on a track around the moment `t`, or before the piece that starts there: from the end of the piece before it, or from 0.
    func gap(on track: Int, at t: Double) -> ClosedRange<Double>? {
        let sp = rows.filter { $1 == track }.compactMap { pieces[$0.key] }
        guard let b = sp.map(\.lowerBound).filter({ $0 >= t - 0.0005 }).min() else { return nil }
        let a = sp.filter { $0.lowerBound < b - 0.0005 }.map(\.upperBound).max() ?? 0
        return b - a > 0.01 && t >= a - 0.0005 ? a...b : nil
    }

    /// The pieces that move when a gap is closed: all after it on its track, up to the first one that does not go by itself.
    func behind(_ gap: ClosedRange<Double>, on track: Int) -> [Int] {
        let sp = pieces, all = rows.filter { $1 == track }.keys.filter { sp[$0]!.lowerBound > gap.upperBound - 0.0005 }.sorted { sp[$0]!.lowerBound < sp[$1]!.lowerBound }
        return Array(all.prefix { i in let l = layers[i]; return !l.isLocked && l.type != "lyrics" && l.d["pin"] == nil && l.d["visit"] == nil && !isPlaced(l) })
    }

    /// A piece with a transition lies above the one it takes over from. On one track their order is free otherwise.
    func takingOver() -> SceneDoc {
        let late = layers.enumerated().contains { i, l in l.d["transition"] != nil && before(l.id).map { b in layers.firstIndex { $0.id == b.id }! > i } ?? false }
        guard late, !layers.contains(where: isPlaced) else { return self }
        let row = rows, sp = pieces; var out = self
        out.layers = layers.indices.sorted { a, b in
            (row[a] ?? .max, sp[a]?.lowerBound ?? 0, a) < (row[b] ?? .max, sp[b]?.lowerBound ?? 0, b)
        }.map { layers[$0] }
        return out.keepingRows(of: self)
    }
}

extension AppModel {
    // MARK: cutting in two

    /// Where the playhead cuts: on a whole frame, so that a clip goes on without a jump.
    private var cut: Double { let f = max(scene.props["fps"]?.double ?? project.props["fps"]?.double ?? 30, 1); return (time * f).rounded() / f }

    func canSplit(_ id: Layer.ID) -> Bool {
        guard clipOpen == nil, lockedAround == nil, let i = scene.layers.firstIndex(where: { $0.id == id }) else { return false }
        let l = scene.layers[i]; if l.isLocked { return false }
        if l.isZone { return canSplitZone(l) }
        guard !scene.isPlaced(l), l.d["poses"] == nil, l.d["pose_beats"] == nil, l.d["figures"] == nil, let s = scene.pieces[i] else { return false }
        return cut > s.lowerBound + 0.09 && cut < s.upperBound - 0.09
    }
    var canSplitSelected: Bool { selected.contains(where: canSplit) }

    /// Cuts the selected pieces at the playhead. The picture stays as it was: the first part has no way out, the second no way in.
    func split() {
        let ids = selected.filter(canSplit); guard !ids.isEmpty else { return }
        let t = cut, rows = scene.tracks; var s = scene, new: Set<Layer.ID> = [], want: [Layer.ID: Double] = [:]
        func without(_ when: String, _ l: inout Layer) {      // the flash of its coming does not come twice
            guard let es = l.d["effects"]?.array else { return }
            let left = es.filter { e in (e.object?["when"]?.string ?? EffectCatalog.shared.info(e.object?["effect"]?.string ?? "")?.timing["when"]?.string) != when }
            l.d["effects"] = left.isEmpty ? nil : .array(left)
        }
        for id in ids {
            let i = s.layers.firstIndex { $0.id == id }!
            if s.layers[i].isZone { if let z = s.splitZone(id, at: t) { new.insert(z) }; continue }
            let span = s.span(i), zero = s.visitStart(s.layers[i]); var a = s.layers[i], b = a
            b.id = UUID(); if !["text", "bubble"].contains(b.type) || b.d["name"] != nil { b.d["name"] = .string(Self.next(a.d["name"]?.string ?? a.title, s.layers.map(\.title))) }      // words are called by what they say
            let ends = b.d["pin"]?.object?["end"]
            if !b.isInset { cutHead(&b, t - span.lowerBound, start: span.lowerBound) }
            b.d["pin"] = nil; b.setStart(t - zero); if !a.isOpen { b.setDuration(span.upperBound - t) }
            if let ends { b.d["pin"] = .object(["end": ends]) }
            for k in ["in", "transition", "fade_in"] { b.d[k] = nil }; without("in", &b)
            a.setDuration(t - span.lowerBound); a.d["out"] = nil; a.d["fade_out"] = nil; without("out", &a)
            // the song of a slide goes on over the cut, too; linked copies share theirs
            if a.isSlide, a.use == nil { for (k, end) in [("fade_out", true), ("fade_in", false)] { if var m = (end ? a : b).d["music"]?.object { m[k] = nil; if end { a.d["music"] = .object(m) } else { b.d["music"] = .object(m) } } } }
            if a.isSlide, a.use == nil { let t0 = t - span.lowerBound + a.slideFrom; a.d.quickMarks.removeAll { $0.t >= t0 }; b.d.quickMarks.removeAll { $0.t < t0 } }
            s.layers[i] = a; s.layers.insert(b, at: i + 1); new.insert(b.id)
            if let r = rows[id] { want[id] = Double(r); want[b.id] = Double(r) }
        }
        put(s, from: scene, tracks: want); selected = new
    }

    /// "Walk" -> "Walk 2", "Walk 2" -> "Walk 3", a name that is free.
    static func next(_ name: String, _ taken: [String]) -> String {
        let p = name.split(separator: " "), n = p.count > 1 ? Int(p.last!) : nil, base = n == nil ? name : p.dropLast().joined(separator: " ")
        var k = (n ?? 1) + 1; while taken.contains("\(base) \(k)") { k += 1 }
        return "\(base) \(k)"
    }

    // MARK: another part of a clip in the same piece

    func canSlip(_ l: Layer) -> Bool {
        !l.isLocked && !l.goesByProject && !scene.isPlaced(l) && (l.isSlide ? !l.isInset : l.isSound || l.type == "video" && l.d["poses"] == nil && l.d["pose_beats"] == nil)
    }

    /// The piece stays, what is in it is pulled by `dt` seconds. A clip cannot be pulled past its ends.
    func slip(_ l: inout Layer, by dt: Double, long: Double) {
        if l.isBackwards {
            guard let whole = fileLength(l) else { return }
            let first = min(l.d["to"]?.double ?? whole, whole), from = l.d["from"]?.double, used = from.map { first - $0 }, p = l.pace
            let last = used ?? p.reach(from: 0, after: -long)      // from here on it still ends with the first picture of the clip
            let b = max(min(p.reach(from: first, after: -dt), whole), first > last ? min(last, whole) : first)
            l.d["to"] = b < whole - 0.0005 ? .number((b * 1000).rounded() / 1000) : nil
            if let used { let a = b - used; l.d["from"] = a > 0.0005 ? .number((a * 1000).rounded() / 1000) : .number(0) }
            return
        }
        let from = l.d["from"]?.double ?? 0, pace = l.isSlide ? Pace(even: 1) : l.pace; var a = max(pace.reach(from: from, after: -dt), 0)
        if !l.isSlide {
            guard let whole = fileLength(l) else { return }
            let to = l.d["to"]?.double, used = to.map { min($0, whole) - from } ?? 0
            let last = to == nil ? pace.reach(from: whole, after: -long) : whole - used      // from here on it still ends with the clip
            a = min(a, max(last, from < last ? 0 : min(from, whole)))
            if to != nil { l.d["to"] = .number(((a + used) * 1000).rounded() / 1000) }
        }
        else if !scene.isTimed(l) { a = min(a, max(scene.zoneEnd(of: l) - long, 0)) }      // nor a slide past its active zone
        l.d["from"] = a > 0.0005 ? .number((a * 1000).rounded() / 1000) : nil
    }

    // MARK: closing a gap

    /// The gap before a piece, when it can be closed.
    func gapBefore(_ id: Layer.ID) -> (gap: ClosedRange<Double>, track: Int)? {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), let row = scene.rows[i], let s = scene.pieces[i] else { return nil }
        return closable(on: row, at: s.lowerBound)
    }
    func closable(on track: Int, at t: Double) -> (gap: ClosedRange<Double>, track: Int)? {
        guard lockedAround == nil, let g = scene.gap(on: track, at: t), !scene.behind(g, on: track).isEmpty else { return nil }
        return (g, track)
    }

    /// Everything after the gap on its track comes nearer by its length; the other tracks stay as they are.
    func closeGap(_ g: (gap: ClosedRange<Double>, track: Int)) {
        let by = g.gap.upperBound - g.gap.lowerBound, tracks = scene.tracks; var s = scene
        let ids = Set(scene.behind(g.gap, on: g.track).map { scene.layers[$0].id })
        for i in s.layers.indices where ids.contains(s.layers[i].id) { s.layers[i].setStart(scene.span(i).lowerBound - by) }
        let want = s.lift(ids, to: g.track, up: true, tracks: tracks)
        put(s, from: scene, tracks: want)
    }

    // MARK: a transition

    func canTakeOver(_ l: Layer) -> Bool {
        !["lyrics", "zone", "sound"].contains(l.type) && !scene.isPlaced(l) && scene.behavior != "relay" && l.d["visit"] == nil && l.d["aside"]?.string != "behind" && scene.before(l.id) != nil
    }

    /// How the piece takes over from the one before it; nil: a plain cut. It comes with the transition then, not in a way of its own.
    func setTransition(_ id: Layer.ID, _ name: String?) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), !scene.layers[i].isLocked else { return }
        var s = scene
        if let name {
            AnimFields.set(name, "transition", .transition, &s.layers[i].d, self)
            if !s.layers[i].isSlide { s.layers[i].d["in"] = nil }
            if let b = s.before(id), !b.isSlide, !b.isLocked, let k = s.layers.firstIndex(where: { $0.id == b.id }) { s.layers[k].d["out"] = nil }
        } else { s.layers[i].d["transition"] = nil }
        scene = s
    }
}

/// What the menu of a piece offers beside the usual.
struct CutMenu: View {
    @EnvironmentObject var model: AppModel
    let ids: Set<Layer.ID>

    var body: some View {
        Button("Split at Playhead") { model.selected = ids; model.split() }.disabled(!ids.contains(where: model.canSplit))
        if ids.count == 1, let l = model.scene.layers.first(where: { ids.contains($0.id) }), !l.isZone {
            Button("Close the Gap Before It") { if let g = model.gapBefore(l.id) { model.closeGap(g) } }.disabled(model.gapBefore(l.id) == nil)
            let now = l.d["transition"]?.object?["preset"]?.string
            if l.type == "video" { Button("Open the Whole Clip") { model.openClip(l.id) }.disabled(!model.canOpenClip(l)); Button("Speed Curve…") { model.openSpeed(l.id) } }
            if !l.isSound { Menu("Transition from the One Before") {
                Toggle("None", isOn: Binding(get: { now == nil }, set: { _ in model.setTransition(l.id, nil) }))
                Divider()
                ForEach(model.catalog.transitions) { p in Toggle(p.name, isOn: Binding(get: { now == p.name }, set: { _ in model.setTransition(l.id, p.name) })) }
            }
            .disabled(l.isLocked || now == nil && !model.canTakeOver(l)) }
        }
        let turn = model.scene.layers.filter { ids.contains($0.id) && model.canRunBackwards($0) }
        if !turn.isEmpty { BackwardsToggle(ids: ids, on: turn.allSatisfy(\.isBackwards)) }
        if let c = model.copiedSpeed, model.scene.layers.contains(where: { ids.contains($0.id) && $0.type == "video" }) { Button("Paste the Speed Curve") { model.giveSpeed(c, to: ids) } }
    }
}
