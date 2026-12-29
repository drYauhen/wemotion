import SwiftUI

// A thing that stands on a word or on a beat of the song: `pin: {start: {word: Fine, line: "I said I'm fine", n: 1}, end: {…, edge: line}}`.
// They are marks like sections and markers (Pins.swift), only so many that they have a window of their own to choose from. The engine finds
// them in the same way (motion/words.py). The line is a part of the mark: when it is gone from the lyrics, the thing stays where it was
// and says so, it never jumps to another word by itself.

/// The words and beats of one song, on its own seconds, as its files have them.
final class SongWords {
    struct Word { let text: String, plain: String, start: Double, end: Double }
    struct Line: Identifiable { let id: Int, text: String, plain: String, section: String, words: [Word], backing: Bool
        var start: Double { words.first?.start ?? 0 }
        var end: Double { words.map(\.end).max() ?? 0 }
    }
    let lines: [Line], beats: [Double]
    private let places: [String: [(line: Int, word: Int)]]
    static let long = 3.0      // an aligner stretches the last word over the whole solo

    init(song: [String: Any]?, beats: [Double]) {
        self.beats = beats
        let all = (song?["lines"] as? [[String: Any]] ?? []).sorted { ($0["start_s"] as? Double ?? 0) < ($1["start_s"] as? Double ?? 0) }
        lines = all.map { l -> Line in
            let text = l["text"] as? String ?? ""
            let words = (l["words"] as? [[String: Any]] ?? []).compactMap { w -> Word? in
                guard let t = w["text"] as? String, let a = w["start_s"] as? Double, let b = w["end_s"] as? Double else { return nil }
                return Word(text: t, plain: Self.plain(t), start: a, end: min(b, a + Self.long))
            }
            return Line(id: 0, text: text, plain: Self.plain(text), section: l["section"] as? String ?? "", words: words, backing: l["kind"] as? String == "backing")
        }.enumerated().map { i, l in Line(id: i, text: l.text, plain: l.plain, section: l.section, words: l.words, backing: l.backing) }
        var at: [String: [(line: Int, word: Int)]] = [:]
        for l in lines { for (k, w) in l.words.enumerated() where !w.plain.isEmpty { at[w.plain, default: []].append((l.id, k)) } }
        places = at
    }

    /// Only letters and digits, small: "Go-go," is "gogo".
    static func plain(_ s: String) -> String { String(String.UnicodeScalarView(s.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil })) }

    private func hits(_ word: String, _ line: String?) -> [(line: Int, word: Int)] {
        let l = line.map(Self.plain)
        return (places[Self.plain(word)] ?? []).filter { l == nil || lines[$0.line].plain == l }
    }
    func find(_ k: Dict) -> (line: Line, word: Word)? {
        guard let w = k["word"]?.string else { return nil }
        let n = Int(k["n"]?.double ?? 1), all = hits(w, k["line"]?.string)
        guard n >= 1, n <= all.count else { return nil }
        return (lines[all[n - 1].line], lines[all[n - 1].line].words[all[n - 1].word])
    }
    /// When it is, in seconds of the song.
    func time(_ k: Dict) -> Double? {
        if let b = k["beat"]?.double { let i = Int(b) - 1; return beats.indices.contains(i) ? beats[i] : nil }
        guard let (l, w) = find(k) else { return nil }
        switch k["edge"]?.string { case "end": return w.end; case "line": return l.end; default: return w.start }
    }
    /// The mark for a word, the same for the same word.
    func key(_ line: Line, _ word: Int) -> Dict {
        let w = line.words[word], n = hits(w.text, line.text).firstIndex { $0.line == line.id && $0.word == word } ?? 0
        return ["word": .string(w.text.trimmingCharacters(in: .punctuationCharacters)), "line": .string(line.text), "n": .number(Double(n + 1))]
    }
}

/// A song as the open slide hears it: `offset` is where its beginning lies on the timeline it runs on.
struct HeardSong {
    var sections: [SongSection] = [], words: SongWords?, offset = 0.0
}

extension TimeMark {
    /// Is it a mark on a word or a beat.
    static func isSung(_ k: Dict?) -> Bool { k?["word"] != nil || k?["beat"] != nil }
    /// The word or the beat itself, without which end of it.
    static func thing(_ k: Dict) -> Dict { var k = key(k); k["edge"] = nil; return k }

    static func title(sung k: Dict) -> String {
        if let b = k["beat"]?.double { return "beat \(Int(b))" }
        let w = "“\(k["word"]?.string ?? "?")”"
        switch k["edge"]?.string { case "end": return "the end of \(w)"; case "line": return "the end of the line with \(w)"; default: return w }
    }
}

extension Layer {
    var isTied: Bool { TimeMark.isSung(pin("start")) || TimeMark.isSung(pin("end")) }

    /// Puts it on another word or beat. When it left with the old one, it leaves with the new one in the same way.
    mutating func tie(to k: Dict) {
        let was = pin("start"), end = pin("end")
        var new = TimeMark.key(k); if let p = was?["plus"], TimeMark.isSung(was) { new["plus"] = p }
        setPin("start", new)
        guard var e = end, TimeMark.isSung(e) else { return }
        if let b = k["beat"]?.double {
            if let a = was?["beat"]?.double, let c = e["beat"]?.double { e["beat"] = .number(b + c - a); setPin("end", e) } else { setPin("end", nil) }
        } else if let edge = e["edge"], let was, TimeMark.thing(was) == TimeMark.thing(e) {
            var n = TimeMark.key(k); n["edge"] = edge; n["plus"] = e["plus"]; setPin("end", n)
        } else { setPin("end", nil) }
    }
}

extension AppModel {
    var heard: HeardSong { musicBlock.map(heard(of:)) ?? HeardSong() }
    func heard(of m: Dict) -> HeardSong { HeardSong(sections: sections(of: m), words: words(of: m), offset: m["offset"]?.double ?? 0) }

    /// The mark of a pin, if it is still there.
    func mark(_ pin: Dict) -> TimeMark? {
        let k = TimeMark.key(pin)
        guard TimeMark.isSung(k) else { return marks(in: scene).first { $0.key == k } }
        let h = heard; return h.words?.time(k).map { TimeMark(key: k, title: TimeMark.title(sung: k), time: $0 + h.offset - songOrigin) }
    }

    /// Where a tied piece can go when it is dragged: to other words or beats; its end to the ends of the words in its line, or to other beats.
    func ties(of l: Layer, _ kind: PieceDrag) -> [TimeMark] {
        let h = heard, side = kind == .trimEnd ? "end" : "start"
        guard kind != .slip, let w = h.words, let own = [l.pin(side), l.pin("start"), l.pin("end")].compactMap({ $0 }).first(where: { TimeMark.isSung($0) }) else { return [] }
        func made(_ k: Dict, _ t: Double) -> TimeMark { TimeMark(key: k, title: TimeMark.title(sung: k), time: t + h.offset - songOrigin) }
        if own["beat"] != nil { return w.beats.enumerated().map { made(["beat": .number(Double($0.offset + 1))], $0.element) } }
        if side == "end" {
            guard let line = w.find(own)?.line else { return [] }
            return line.words.indices.flatMap { i -> [TimeMark] in
                var k = w.key(line, i); k["edge"] = .string("end"); return [made(k, line.words[i].end)]
            }
        }
        return w.lines.flatMap { l in l.words.indices.filter { !l.words[$0].plain.isEmpty }.map { made(w.key(l, $0), l.words[$0].start) } }
    }

    /// Says it when a drag took a piece off its word.
    func tellFreed(_ id: Layer.ID, since old: SceneDoc) {
        guard let was = old.layers.first(where: { $0.id == id }), let now = scene.layers.first(where: { $0.id == id }) else { return }
        for side in ["start", "end"] {
            if let k = was.pin(side), TimeMark.isSung(k), now.pin(side) == nil {
                news = "“\(now.title)” is not tied to \(TimeMark.title(sung: TimeMark.key(k))) any more. ⌘Z ties it again"; return
            }
        }
    }

    /// The word, or the beat, that is nearest to a moment of the open timeline.
    func nearestSung(_ t: Double, beat: Bool) -> Dict? {
        let h = heard, at = t - h.offset + songOrigin
        guard let w = h.words else { return nil }
        if beat { return w.beats.indices.min { abs(w.beats[$0] - at) < abs(w.beats[$1] - at) }.map { ["beat": .number(Double($0 + 1))] } }
        let all = w.lines.flatMap { l in l.words.indices.filter { !l.words[$0].plain.isEmpty }.map { (l, $0) } }
        return all.min { abs($0.0.words[$0.1].start - at) < abs($1.0.words[$1.1].start - at) }.map { w.key($0.0, $0.1) }
    }
}

// MARK: - Inspector

extension AddOn {
    private static func ties(_ s: Subject, beat: Bool) {
        guard let i = s.model.scene.layers.firstIndex(where: { $0.id == s.layer?.id }), let k = s.model.nearestSung(s.model.scene.span(i).lowerBound, beat: beat) else { return }
        var l = Layer(d: s.d), leaves = k; l.d["pin"] = nil; l.setPin("start", k)
        if l.isOpen, !beat { leaves["edge"] = .string("line"); l.setPin("end", leaves) }      // else it would stay until the end of the project
        s.place.wrappedValue = l.d
    }

    static let tie = AddOn(id: "tie", group: .motion, title: "On a Word or a Beat", help: "", keys: ["pin"], mine: { v in v.object?.values.contains { TimeMark.isSung($0.object) } ?? false },
        fits: { $0.isPlaced || $0.isOne(of: "sound") },
        unused: { s in
            if s.d["visit"] != nil { return "Not used here: it comes and goes with a visit of the route." }
            if s.isPanel || s.isScreen || s.isInRelay { return "Not used here: the behavior of the slide says when it comes." }
            let w = s.model.heard.words
            return w == nil || w!.beats.isEmpty && w!.lines.isEmpty ? (s.layer?.isTied == true ? nil : "No song is heard here.") : nil
        },
        choices: { s in
            let w = s.model.heard.words
            return (w?.lines.isEmpty == false ? [Choice(title: "On a Word of the Song", help: "It comes exactly when the word is sung, and moves with the song") { ties($0, beat: false) }] : [])
                + (w?.beats.isEmpty == false ? [Choice(title: "On a Beat", help: "It comes exactly on a beat of the song, and moves with it") { ties($0, beat: true) }] : [])
        },
        rows: { AnyView(TieFields(d: $0.place, id: $0.layer?.id)) })
}

/// On which word or beat a thing comes, and when it goes.
struct TieFields: View {
    @Binding var d: Dict
    let id: Layer.ID?
    @EnvironmentObject var model: AppModel
    @State private var choosing = false

    private var start: Dict? { Layer(d: d).pin("start").flatMap { TimeMark.isSung($0) ? $0 : nil } }
    private var end: Dict? { Layer(d: d).pin("end") }

    var body: some View {
        let l = Layer(d: d), words = model.heard.words
        if let k = start {
            let there = model.mark(k)
            if let b = k["beat"]?.double {
                LabeledContent("Beat") {
                    HStack(spacing: 6) {
                        Text("\(Int(b))").monospacedDigit()
                        Stepper("Beat", value: Binding(get: { Int(b) }, set: { put(["beat": .number(Double($0))]) }), in: 1...max(words?.beats.count ?? 1, 1)).labelsHidden()
                    }
                }
                Button("Take the Beat at the Playhead") { if let k = model.nearestSung(model.time, beat: true) { put(k) } }.disabled(words?.beats.isEmpty != false)
            } else {
                LabeledContent("Word") {
                    Button { choosing = true } label: { Text(k["word"]?.string ?? "Choose…").fontWeight(.semibold).lineLimit(1) }
                        .help("Choose another word of the song")
                        .popover(isPresented: $choosing, arrowEdge: .leading) { WordPicker(chosen: k) { put($0); choosing = false }.environmentObject(model) }
                }
                if let line = k["line"]?.string { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            if let there {
                LabeledContent("Comes at", value: clock(max(there.time + (k["plus"]?.double ?? 0), 0)))
                if there.time < 0 { Text("It is sung before this timeline begins.").font(.caption).foregroundStyle(.orange) }
            } else { gone(k) }
            NumField(label: "Later (+) or earlier (−), s", value: Binding(get: { k["plus"]?.double ?? 0 }, set: { v in var l = l, k = k; k["plus"] = v == 0 ? nil : .number(v); l.setPin("start", k); d = l.d }))
        } else {
            LabeledContent("Comes", value: "at its own time")
            if let e = end, let k = model.heard.words?.find(e).map({ _ in TimeMark.thing(e) }) { Button("Come on “\(k["word"]?.string ?? "")” Again") { var l = l; l.setPin("start", k); d = l.d } }
        }
        Picker("Leaves", selection: Binding(get: { leaving }, set: { leave($0) })) {
            if let k = start ?? end, k["word"] != nil {
                Text("at the end of the word").tag("end"); Text("at the end of the line").tag("line")
            }
            if start?["beat"] != nil { ForEach([1, 2, 4, 8], id: \.self) { n in Text(n == 1 ? "on the next beat" : "after \(n) beats").tag("\(n)") } }
            Text("after a set time").tag("time")
            if !l.isSlide { Text(model.trail.isEmpty ? "with the project" : "with this slide").tag("open") }
            if leaving == "other", let e = end { Text(TimeMark.isSung(e) ? "at \(TimeMark.title(sung: TimeMark.key(e)))" : "on a mark").tag("other") }
        }
        if let e = end, TimeMark.isSung(e), model.mark(e) == nil, start == nil || model.mark(start!) != nil { gone(e) }
        if leaving == "time" { NumField(label: "After, s", value: Binding(get: { d["duration"]?.double ?? 3 }, set: { var l = l; l.setDuration($0); d = l.d })) }
    }

    private func gone(_ k: Dict) -> some View {
        Label("\(TimeMark.title(sung: k).capitalizedFirst) is not in the song any more. It stays where it was. Choose another, or delete this section to set its time by hand.", systemImage: "exclamationmark.triangle.fill")
            .font(.caption).foregroundStyle(.red)
    }

    private var leaving: String {
        guard let e = end else { return Layer(d: d).isOpen ? "open" : "time" }
        if let a = start?["beat"]?.double, let b = e["beat"]?.double, [1, 2, 4, 8].contains(b - a), e["plus"] == nil { return "\(Int(b - a))" }
        if let edge = e["edge"]?.string, e["word"] != nil, start == nil || TimeMark.thing(start!) == TimeMark.thing(e) { return edge }
        return "other"
    }

    private func leave(_ how: String) {
        var l = Layer(d: d)
        switch how {
        case "end", "line": var k = TimeMark.thing(start ?? end ?? [:]); k["edge"] = .string(how); l.setPin("end", k)
        case "time": let i = model.scene.layers.firstIndex { $0.id == id }; l.setDuration(i.map { let s = model.scene.span($0); return s.upperBound - s.lowerBound } ?? 3)
        case "open": l.setPin("end", nil); l.d["duration"] = nil
        case "other": return
        default: if let n = Double(how), let b = start?["beat"]?.double { l.setPin("end", ["beat": .number(b + n)]) }
        }
        d = l.d
    }

    /// Puts it on another word, and the playhead where it can be seen.
    private func put(_ k: Dict) {
        var l = Layer(d: d); l.tie(to: k); d = l.d
        if let i = model.scene.layers.firstIndex(where: { $0.id == id }) { let s = model.scene.span(i); model.time = s.lowerBound + min((s.upperBound - s.lowerBound) / 2, 0.5) }
    }
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

/// The lyrics that are heard on the open timeline, every word is a button.
struct WordPicker: View {
    let chosen: Dict?
    let pick: (Dict) -> Void
    @EnvironmentObject var model: AppModel
    @State private var search = ""

    /// The lines heard here; all of them when none is.
    static func lines(_ m: AppModel, _ search: String = "") -> [SongWords.Line] {
        let h = m.heard, by = h.offset - m.songOrigin, all = (h.words?.lines ?? []).filter { !$0.words.isEmpty }, q = SongWords.plain(search)
        let here = all.filter { $0.end + by > 0 && $0.start + by < m.timelineLength }
        return (here.isEmpty ? all : here).filter { q.isEmpty || $0.plain.contains(q) }
    }

    var body: some View {
        let h = model.heard, by = h.offset - model.songOrigin, lines = Self.lines(model, search)
        let now = chosen.flatMap { h.words?.time(TimeMark.thing($0)) }, line = chosen.flatMap { h.words?.find($0)?.line.id } ?? lines.last { $0.start + by <= model.time }?.id
        VStack(alignment: .leading, spacing: 0) {
            TextField("Search in the lyrics", text: $search).textFieldStyle(.roundedBorder).padding(12)
            Divider()
            ScrollViewReader { r in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(lines) { l in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(clock(max(l.start + by, 0))).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                                FlowRow(spacing: 4) {
                                    ForEach(l.words.indices, id: \.self) { i in word(l, i, l.words[i].start == now, h.words) }
                                }
                            }
                            .id(l.id)
                        }
                        if lines.isEmpty { Text("No line like that").foregroundStyle(.secondary).padding(8) }
                    }
                    .padding(10)
                }
                .onAppear { if let line { r.scrollTo(line, anchor: .center) } }
            }
        }
        .frame(width: 420, height: 440)
    }

    private func word(_ l: SongWords.Line, _ i: Int, _ on: Bool, _ w: SongWords?) -> some View {
        Button { if let w { pick(w.key(l, i)) } } label: {
            Text(l.words[i].text).padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.accentColor : Color.secondary.opacity(0.15))).foregroundStyle(on ? Color.white : .primary)
        }
        .buttonStyle(.plain).disabled(l.words[i].plain.isEmpty)
    }
}
