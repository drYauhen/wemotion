import Foundation

/// What a track remembers by itself (`tracks` of a project or a slide, by the number of the track): it was made by hand and stays
/// while it is empty, it is muted (the engine knows this one, motion/sound.py), it is locked. A track nothing is said about lives as long as something lies on it.
struct TrackNote: Equatable {
    var n: Int, kept = false, muted = false, locked = false
    var says: Bool { kept || muted || locked }
    init(_ n: Int) { self.n = n }
    init?(_ v: JSONValue) {
        guard let d = v.object, let k = d["n"]?.double else { return nil }
        n = Int(k); kept = d["kept"] == .bool(true); muted = d["sound"] == .bool(false); locked = d["locked"] == .bool(true)
    }
    var json: JSONValue {
        var d: Dict = ["n": .number(Double(n))]
        if kept { d["kept"] = .bool(true) }; if muted { d["sound"] = .bool(false) }; if locked { d["locked"] = .bool(true) }
        return .object(d)
    }
}

// Tracks of the timeline. Everything but the zones is a piece that lies on a track, like in a video editor, and of two pieces that
// overlap in time the one on the higher track is always the one drawn in front, because the order of the layers in the file is the
// order of drawing. A track is remembered in the file (`track`, 0 = the lowest; the engine does not read it) as soon as it differs
// from the plain packing, so that moving one piece never moves another. Sounds cover nothing, they are added up: their tracks lie
// under those of the pictures and count down, -1, -2 ..., and a sound only needs a free place.

extension SceneDoc {
    static func overlap(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> Bool {
        x.lowerBound < y.upperBound - 0.001 && y.lowerBound < x.upperBound - 0.001
    }

    /// As they are written in the file.
    fileprivate var writtenNotes: [TrackNote] {
        get { (props["tracks"]?.array ?? []).compactMap(TrackNote.init) }
        set { let l = newValue.filter(\.says).sorted { $0.n > $1.n }; props["tracks"] = l.isEmpty ? nil : .array(l.map(\.json)) }
    }
    /// What the tracks remember, by their numbers in `rows`.
    var trackNotes: [TrackNote] { laidOut.notes }
    func note(_ track: Int?) -> TrackNote? { track.flatMap { n in trackNotes.first { $0.n == n } } }
    /// All tracks, the highest first, with the empty ones that were made by hand.
    var trackNumbers: [Int] { let l = laidOut; return Set(l.rows.values).union(l.notes.filter(\.kept).map(\.n)).sorted(by: >) }
    /// Is the piece on a track that is muted.
    func onMutedTrack(_ id: Layer.ID) -> Bool {
        guard props["tracks"] != nil, let i = layers.firstIndex(where: { $0.id == id }) else { return false }
        let l = laidOut; return l.notes.contains { $0.muted && $0.n == l.rows[i] }
    }

    /// Tracks by layer index: the wanted track where the pieces behind it leave it free, else the first one above them. `kept`: tracks
    /// that are there without a piece; `now` says where they are after the counting.
    private func stacked(_ sp: [Int: ClosedRange<Double>], _ wanted: [Int: Double], kept: [Int] = []) -> (rows: [Int: Int], now: [Int: Int]) {
        var at: [(i: Int, on: Double, span: ClosedRange<Double>)] = []
        for i in sp.keys.sorted() {
            let floor = at.filter { Self.overlap($0.span, sp[i]!) }.map(\.on).max() ?? -.infinity
            let above = floor.isFinite ? floor + 1 : 0
            at.append((i, wanted[i].map { $0 > floor ? $0 : above } ?? above, sp[i]!))
        }
        let used = Dictionary(uniqueKeysWithValues: Set(at.map(\.on) + kept.map(Double.init)).sorted().enumerated().map { ($1, $0) })
        return (Dictionary(uniqueKeysWithValues: at.map { ($0.i, used[$0.on]!) }), Dictionary(uniqueKeysWithValues: Set(kept).map { ($0, used[Double($0)]!) }))
    }

    /// The track of every piece, 0 = the lowest.
    var rows: [Int: Int] { laidOut.rows }

    private var laidOut: (rows: [Int: Int], notes: [TrackNote]) {
        let sp = pieces, seen = sp.filter { layers[$0.key].isPicture }, heard = sp.filter { layers[$0.key].isSound }
        let notes = writtenNotes, track = { (sp: [Int: ClosedRange<Double>]) in sp.keys.reduce(into: [Int: Double]()) { $0[$1] = layers[$1].d["track"]?.double } }
        let up = stacked(seen, track(seen), kept: notes.map(\.n).filter { $0 >= 0 }), low = laid(heard, heard.keys.sorted(), track(heard), kept: notes.map(\.n).filter { $0 < 0 })
        return (up.rows.merging(low.rows) { a, _ in a }, notes.compactMap { t in (up.now[t.n] ?? low.now[t.n]).map { var t = t; t.n = $0; return t } })
    }

    /// Tracks of the sounds: each one in its turn gets the wanted one, or the nearest that is free at its time.
    /// Nothing comes on a locked track; what lies on it is locked itself.
    private func laid(_ sp: [Int: ClosedRange<Double>], _ order: [Int], _ wanted: [Int: Double], kept: [Int] = [], locked: Set<Int> = []) -> (rows: [Int: Int], now: [Int: Int]) {
        var at: [Int: Int] = [:]
        for i in order {
            let w = min(Int(wanted[i] ?? -1), -1)
            at[i] = (0...).lazy.flatMap { [w - $0, w + $0] }.first { t in t < 0 && !(locked.contains(t) && !layers[i].isLocked) && !at.contains { $1 == t && Self.overlap(sp[$0]!, sp[i]!) } }!
        }
        let used = Dictionary(uniqueKeysWithValues: Set(Array(at.values) + kept).sorted(by: >).enumerated().map { ($1, -1 - $0) })
        return (at.mapValues { used[$0]! }, Dictionary(uniqueKeysWithValues: Set(kept).map { ($0, used[$0]!) }))
    }

    /// The pieces stay on the tracks they had in `old`. Only a piece that moved in time and now runs into another one gets a
    /// different track: the nearest free one, or a new one between. `wanted`: tracks somebody chose just now.
    func keepingRows(of old: SceneDoc, wanted: [Layer.ID: Double] = [:]) -> SceneDoc {
        guard layers.contains(where: { !$0.isZone }) || props["tracks"] != nil else { return self }
        let written = writtenNotes, notes = written == old.writtenNotes ? old.trackNotes : written, shut = Set(notes.filter(\.locked).map(\.n))
        // beside a locked track, never on it
        func open(_ w: Double, _ by: Double = 0.5) -> Double { shut.contains(where: { Double($0) == w }) ? w + by : w }
        let oldRows = old.rows, was = old.pieces, both = pieces, now = both.filter { layers[$0.key].isPicture }, heard = both.filter { layers[$0.key].isSound }
        let before = Dictionary(old.layers.indices.map { (old.layers[$0].id, $0) }) { a, _ in a }
        var out = self, at: [Int: Double] = [:], moved: [Int] = []
        for i in out.layers.indices { out.layers[i].d["track"] = nil; out.layers[i].d["row"] = nil }
        out.props["tracks"] = nil; let plain = out.rows, all = now.keys.sorted(), same = { (i: Int) in before[self.layers[i].id].flatMap { was[$0] }.map { abs($0.lowerBound - both[i]!.lowerBound) < 0.0005 && abs($0.upperBound - both[i]!.upperBound) < 0.0005 } ?? false }
        let rest = heard.keys.sorted().filter { wanted[layers[$0].id] == nil && same($0) }, late = heard.keys.sorted().filter { !rest.contains($0) }
        let low = laid(heard, rest + late, heard.keys.reduce(into: [:]) { $0[$1] = wanted[layers[$1].id] ?? before[layers[$1].id].flatMap { oldRows[$0] }.map(Double.init) }, kept: notes.map(\.n).filter { $0 < 0 }, locked: shut)
        if !notes.isEmpty || low.rows.contains(where: { plain[$0] != $1 }) { for (i, t) in low.rows { out.layers[i].d["track"] = .number(Double(t)) } }
        for i in all {
            if let w = wanted[layers[i].id] { at[i] = w; continue }
            if let r = before[layers[i].id].flatMap({ oldRows[$0] }), same(i) { at[i] = Double(r) }
            else { moved.append(i) }
        }
        for i in moved {
            let near = at.keys.filter { Self.overlap(now[$0]!, now[i]!) }
            let lo = near.filter { $0 < i }.map { at[$0]! }.max() ?? -.infinity
            let hi = near.filter { $0 > i }.map { at[$0]! }.min() ?? .infinity
            let want = before[layers[i].id].flatMap { oldRows[$0] }.map(Double.init)
            if let w = want, lo < w, w < hi { at[i] = w; continue }
            let w = want ?? (lo.isFinite ? lo + 1 : 0)
            let free = Set(at.values).filter { lo < $0 && $0 < hi && open($0) == $0 }
            at[i] = free.min { abs($0 - w) < abs($1 - w) }
                ?? (lo.isFinite && hi.isFinite ? (lo + hi) / 2 : lo.isFinite ? open(lo + 1, -0.5) : hi.isFinite ? open(hi - 1) : open(0))
        }
        let up = stacked(now, at, kept: notes.map(\.n).filter { $0 >= 0 })
        if !notes.isEmpty || all.contains(where: { up.rows[$0] != plain[$0] }) { for i in all { out.layers[i].d["track"] = .number(Double(up.rows[i]!)) } }
        // a track made by hand stays, another one goes with its last piece; one with a piece that was unlocked is not locked any more
        let lies = Dictionary(grouping: Array(up.rows) + Array(low.rows), by: \.value).mapValues { $0.map { layers[$0.key] } }
        out.writtenNotes = notes.compactMap { t in
            guard let n = up.now[t.n] ?? low.now[t.n], t.kept || lies[n] != nil else { return nil }
            var t = t; t.n = n; if lies[n]?.contains(where: { !$0.isLocked }) == true { t.locked = false }
            return t
        }
        if !notes.isEmpty, out.props["tracks"] == nil { return out.keepingRows(of: out) }      // nothing left to remember: as if it had never been
        return out
    }

    /// Puts pieces on a track. Where it is taken at their time they get a new one beside it: above it on the way `up`, else below.
    /// The list follows, for its order is the order of drawing; panels and screens keep their order among themselves.
    /// Returns the tracks of all pieces for `keepingRows`. `tracks`: those before.
    mutating func lift(_ ids: Set<Layer.ID>, to track: Int, up: Bool, tracks: [Layer.ID: Int]) -> [Layer.ID: Double] {
        if ids.allSatisfy({ id in layers.contains { $0.id == id && $0.isSound } }) { return Dictionary(uniqueKeysWithValues: ids.map { ($0, Double(track)) }) }
        let sp = pieces.filter { layers[$0.key].isPicture }, mine = sp.filter { ids.contains(layers[$0.key].id) }.map(\.value)
        let taken = writtenNotes.contains { $0.n == track && $0.locked } || sp.contains { i, a in !ids.contains(layers[i].id) && tracks[layers[i].id] == track && mine.contains { Self.overlap($0, a) } }
        var wanted = tracks.filter { $1 >= 0 }.mapValues(Double.init)
        for id in ids { wanted[id] = Double(track) + (taken ? (up ? 0.5 : -0.5) : 0) }
        let placed = layers.filter(isPlaced), on = { (l: Layer) in !l.isPicture ? Double.infinity : wanted[l.id] ?? 0 }
        layers = layers.enumerated().sorted { (on($0.element), $0.offset) < (on($1.element), $1.offset) }.map(\.element)
        var next = placed.makeIterator()
        for i in layers.indices where isPlaced(layers[i]) { layers[i] = next.next()! }
        return wanted
    }

    /// An empty track over the track `n`; the others make room. Under the sounds: `n` one less than the lowest. Returns the tracks of all pieces for `keepingRows`.
    mutating func addTrack(over n: Int, sound: Bool) -> [Layer.ID: Double] {
        let new = sound ? n : n + 1; var t = TrackNote(new); t.kept = true
        let before = tracks; countTracks(); let on = makeRoom(at: new, tracks: before)
        writtenNotes += [t]
        return on.mapValues(Double.init)
    }
    /// Writes the notes with the numbers that `rows` has.
    mutating func countTracks() { writtenNotes = trackNotes }
    /// The number `n` becomes free for a new track: those from it on go one up, sounds one down. Returns `tracks` after that.
    mutating func makeRoom(at n: Int, tracks: [Layer.ID: Int]) -> [Layer.ID: Int] {
        let moved = { (t: Int) in n < 0 ? (t <= n ? t - 1 : t) : (t >= n ? t + 1 : t) }
        writtenNotes = writtenNotes.map { var t = $0; t.n = moved(t.n); return t }
        return tracks.mapValues(moved)
    }
    /// The highest track with a picture, a clip or a slide on it: a new one over it is still under the titles.
    var topClips: Int? { rows.filter { ["image", "video", "svg", "slide"].contains(layers[$0.key].type) }.values.max() }
    mutating func remember(_ track: Int, _ change: (inout TrackNote) -> Void) {
        var l = trackNotes; if !l.contains(where: { $0.n == track }) { l.append(TrackNote(track)) }
        change(&l[l.firstIndex { $0.n == track }!]); writtenNotes = l
    }

    /// Tracks by the id of the piece.
    var tracks: [Layer.ID: Int] { Dictionary(uniqueKeysWithValues: rows.map { (layers[$0].id, $1) }) }
}
