import Foundation

// A piece can stand on marks instead of numbers: `pin: {start: {section: Chorus, n: 2}, end: {marker: Drop, plus: -0.3}}`.
// The engine works the times out by itself (motion/slides.py, `settle`); the editor does the same after every edit and keeps
// the last known `start` and `duration` in the file, so everything else here can go on using plain numbers.

/// A moment a slide can be pinned to: the start or end of a song section, or a marker of the open slide.
struct TimeMark: Identifiable, Equatable {
    let key: Dict            // what is written into the pin, without `plus`
    let title: String
    let time: Double         // on the timeline of the open slide
    var id: Dict { key }

    /// Sections end where the next begin; for the start of a slide the beginning is the one to offer, for its end the end.
    func fits(_ side: String) -> Bool { key["section"] == nil && key["word"] == nil || (key["edge"] != nil) == (side == "end") }

    /// The same mark always gives the same key.
    static func key(_ pin: Dict) -> Dict {
        if let m = pin["marker"] { return ["marker": m] }
        if let b = pin["beat"] { return ["beat": b] }
        if let w = pin["word"] {
            var k: Dict = ["word": w, "n": .number(pin["n"]?.double ?? 1)]; k["line"] = pin["line"]
            if let e = pin["edge"]?.string, e != "start" { k["edge"] = .string(e) }
            return k
        }
        var k: Dict = ["section": pin["section"] ?? .string("?"), "n": .number(pin["n"]?.double ?? 1)]
        if pin["edge"]?.string == "end" { k["edge"] = .string("end") }
        return k
    }

    static func all(sections: [SongSection], origin: Double, markers: [Marker]) -> [TimeMark] {
        var out: [TimeMark] = [], seen: [String: Int] = [:]
        for s in sections {
            let n = (seen[s.name] ?? 0) + 1; seen[s.name] = n
            let name = sections.filter { $0.name == s.name }.count > 1 ? "\(s.name) \(n)" : s.name
            let key: Dict = ["section": .string(s.name), "n": .number(Double(n))]
            // a section ends where the next one begins, not in the hair's breadth before it
            let end = sections.first { $0.start >= s.end && $0.start < s.end + 0.25 }?.start ?? s.end
            out.append(TimeMark(key: key, title: name, time: s.start - origin))
            out.append(TimeMark(key: key.merging(["edge": .string("end")]) { $1 }, title: "End of \(name)", time: end - origin))
        }
        var names = Set<String>()
        for m in markers where names.insert(m.name).inserted { out.append(TimeMark(key: ["marker": .string(m.name)], title: m.name, time: m.t)) }
        return out.sorted { $0.time < $1.time }
    }
}

extension Layer {
    func pin(_ side: String) -> Dict? { d["pin"]?.object?[side]?.object }

    mutating func setPin(_ side: String, _ key: Dict?) {
        var p = d["pin"]?.object ?? [:]
        p[side] = key.map { .object($0) }
        d["pin"] = p.isEmpty ? nil : .object(p)
    }

    mutating func dropMarkerPins() {
        for side in ["start", "end"] where pin(side)?["marker"] != nil { setPin(side, nil) }
    }
}

extension SceneDoc {
    /// The slides with their pins worked out, at every depth. `origin`: where time 0 of this slide is on the timeline of the
    /// song it hears; `own` reads a slide's own song.
    /// `at`: where time 0 of this slide is on the timeline of the project.
    func settled(song: HeardSong, origin: Double, at: Double = 0, own: (Dict) -> HeardSong = { _ in HeardSong() }) -> SceneDoc {
        guard layers.contains(where: { Self.hasPins($0.d) }) else { return self }
        let marks = TimeMark.all(sections: song.sections, origin: origin, markers: markers)
        func time(_ pin: Dict?) -> Double? {
            if let pin, TimeMark.isSung(pin) { return song.words?.time(TimeMark.key(pin)).map { $0 + song.offset - origin + (pin["plus"]?.double ?? 0) } }
            guard let pin, let m = marks.first(where: { $0.key == TimeMark.key(pin) }) else { return nil }
            return m.time + (pin["plus"]?.double ?? 0)
        }
        func r(_ v: Double) -> JSONValue { .number((v * 1000).rounded() / 1000) }
        var out = self
        for i in out.layers.indices where !out.layers[i].isZone && Self.hasPins(out.layers[i].d) {
            if let a = time(out.layers[i].pin("start")) { out.layers[i].d["start"] = r(max(a, 0)) }
            let start = out.span(i).lowerBound
            if let b = time(out.layers[i].pin("end")) { out.layers[i].d["duration"] = r(max(b - start, 0.1)) }
            if out.layers[i].goesByProject { out.layers[i].d["from"] = r(at + start) }
            if !out.layers[i].isSlide || out.layers[i].use != nil { continue }   // shared content has a different time in every place: the engine works it out
            let inside = out.opened(out.layers[i])
            let by = start - out.layers[i].slideFrom
            let s = inside.song.map { inside.settled(song: own($0), origin: 0, at: at + by, own: own) }
                ?? inside.settled(song: song, origin: origin + by, at: at + by, own: own)
            if s != inside { out.layers[i].d["layers"] = .array(s.layers.map { .object($0.d) }) }
        }
        return out
    }

    private static func hasPins(_ d: Dict) -> Bool {
        d["pin"] != nil || d["clock"] != nil || (d["layers"]?.array ?? []).contains { $0.object.map(hasPins) ?? false }
    }

    /// Slides pinned to a marker follow its new name, or are left without the pin.
    mutating func repin(marker: String, to name: String?) {
        for i in layers.indices { for side in ["start", "end"] {
            guard var p = layers[i].pin(side), p["marker"]?.string == marker else { continue }
            p["marker"] = name.map { .string($0) }
            layers[i].setPin(side, name == nil ? nil : p)
        } }
    }
}

extension AppModel {
    /// Marks on the open timeline a slide can be pinned to.
    func marks(in s: SceneDoc) -> [TimeMark] { TimeMark.all(sections: songSections, origin: songOrigin, markers: s.markers) }

    func settled(_ s: SceneDoc) -> SceneDoc { s.zonesLast().settled(song: heard, origin: songOrigin, at: timelineOrigin, own: heard(of:)) }

    /// Seconds the slide's transition takes, 0 without one.
    func transitionLength(_ l: Layer) -> Double {
        guard let t = l.d["transition"]?.object, let name = t["preset"]?.string else { return 0 }
        return t["duration"]?.double ?? catalog.transitions.first { $0.name == name }?.duration ?? 0.6
    }
}
