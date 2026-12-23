import SwiftUI

// Speech bubbles (motion/bubble.py) and the camera over a page of panels (motion/arrange.py).

/// Things a tail can point at: a layer of this slide, or one in a slide of it.
struct Speaker: Identifiable, Hashable {
    let way: [String]; let points: [String]
    var id: String { way.joined(separator: " > ") }

    static func all(in doc: SceneDoc, deep: Int = 2) -> [Speaker] {
        doc.layers.reversed().flatMap { l -> [Speaker] in
            guard ["image", "video", "svg", "slide", "shape"].contains(l.type), let n = l.d["name"]?.string?.nonEmpty ?? (l.type == "shape" || l.isSlide ? nil : l.title) else { return [] }
            let inside = l.isSlide && deep > 0 ? all(in: doc.opened(l), deep: deep - 1).map { Speaker(way: [n] + $0.way, points: $0.points) } : []
            return [Speaker(way: [n], points: FigurePoints.names(l.d))] + inside
        }
    }

    /// Who says a line, as far as the names tell: a point or a layer called like the character, else the only mouth there is, when it is
    /// not somebody else's by its name.
    static func guess(_ who: String, _ all: [Speaker], cast: [String] = []) -> (Speaker, String)? {
        let has = { (s: Speaker, n: String) in (s.way.last ?? "").components(separatedBy: CharacterSet.alphanumerics.inverted).contains { $0.lowercased() == n.lowercased() } }
        let same = { (a: String) in !who.isEmpty && a.lowercased() == who.lowercased() }
        let near = all.filter { $0.way.count == 1 }
        for s in near + all { if let p = s.points.first(where: same) { return (s, p) } }
        let mouth = { (s: Speaker) in s.points.first { $0.hasPrefix("mouth") } }
        for s in near + all where same(s.way.last ?? "") { return (s, mouth(s) ?? "top") }
        let called = (near + all).filter { s in !who.isEmpty && has(s, who) && !cast.contains { $0 != who && has(s, $0) } }
        if let s = called.first(where: { mouth($0) != nil }) { return (s, mouth(s)!) }
        let mouths = near.flatMap { s in s.points.filter { $0.hasPrefix("mouth") }.map { (s, $0) } }
        return mouths.count == 1 && !cast.contains(where: { $0 != who && has(mouths[0].0, $0) }) ? mouths[0] : nil
    }

    var value: JSONValue { way.count == 1 ? .string(way[0]) : .array(way.map { .string($0) }) }
    static func way(_ v: JSONValue?) -> [String] { v?.string.map { [$0] } ?? v?.array?.compactMap(\.string) ?? [] }
}

extension AppModel {
    /// What a text needs to be a bubble: dark letters of a size that is read, and it stays one piece.
    static func bubble(_ d: inout Dict, kind: String = "speech") {
        d["bubble"] = .object(["kind": .string(kind)])
        d["color"] = nil; d["gradient"] = nil; d["font"] = nil; d["split"] = nil; d["tracking"] = nil; d["line_height"] = nil
        if d["size"]?.double ?? 0 > 90 { d["size"] = .number(48) }
    }

    /// A new bubble at the playhead, with a line of the script or with words of its own.
    func addBubble(_ line: String? = nil) {
        let who = line.flatMap { Script.line(scene.props, $0)?["who"]?.string } ?? "", caption = line != nil && who.isEmpty
        var d: Dict = ["type": .string("text"), "position": .array([.number((scene.width / 2).rounded()), .number((scene.height / 4).rounded())]),
                       "in": .object(["preset": .string("pop"), "delay": .number((time * 100).rounded() / 100), "duration": .number(0.3)])]
        Self.bubble(&d, kind: caption ? "caption" : "speech")
        d["size"] = .number((min(scene.width, scene.height) * 0.046).rounded())
        if let line { d["line"] = .string(line) } else { d["text"] = .string("Say something") }
        var b = d["bubble"]?.object ?? [:]
        if !caption, let (s, p) = Speaker.guess(who, Speaker.all(in: scene), cast: Array(Script.cast(scene.props).keys)) { b["to"] = s.value; b["point"] = .string(p) }
        if caption { b["color"] = .string("#F2C230") }
        d["bubble"] = .object(b)
        let l = Layer(d: d); add(l); findSpot(l.id)
    }

    /// Puts a bubble where there is room for it.
    func findSpot(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), !findingSpot else { return }
        let way = trail.compactMap { o in o.doc.layers.firstIndex { $0.id == o.id } } + [i]
        findingSpot = true
        Task {
            defer { findingSpot = false }
            do {
                let r = try await server.call(["cmd": "bubble_spot", "scene": JSONValue.object(project.json).any, "way": way, "base": assetBase?.path ?? root.path])
                if let p = JSONValue(any: r["position"]).array, p.count == 2, scene.layers.contains(where: { $0.id == id }) { layerBinding(id).wrappedValue["position"] = .array(p) }
            } catch { alert("No place was found", error.localizedDescription) }
        }
    }

    /// The mouths in a picture or a clip, as points.
    func findMouths(_ layer: Dict) async -> Dict {
        do {
            let r = try await server.call(["cmd": "mouths", "layer": JSONValue.object(layer).any, "base": assetBase?.path ?? root.path])
            let p = JSONValue(any: r["points"]).object ?? [:]
            if p.isEmpty { alert("No mouth was found", "Faces that are small, turned away or drawn are not seen. Put the point by hand: Points, Place Points…") }
            return p
        } catch { alert("No mouth was found", error.localizedDescription); return [:] }
    }
}

struct BubbleFields: View {
    /// The letters a bubble has by itself (FONTS in motion/bubble.py).
    static func font(_ fonts: [String]) -> String { ["Comic Neue Bold", "Comic Sans MS Bold", "ChalkboardSE"].first(where: fonts.contains) ?? "Inter-ExtraBold" }

    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var looking = false

    static let kinds = [("speech", "says"), ("thought", "thinks"), ("shout", "shouts"), ("whisper", "whispers"), ("caption", "caption, no tail")]

    var body: some View {
        let b = $d.obj("bubble"), all = Speaker.all(in: model.scene), to = Speaker.way(b.wrappedValue["to"]), who = all.first { $0.way == to || to.count == 1 && $0.way.last == to[0] }
        Picker("Kind", selection: b.str("kind", "speech")) { ForEach(Self.kinds, id: \.0) { Text($0.1).tag($0.0) } }
        if b.wrappedValue["kind"]?.string != "caption" {
            Picker("Points at", selection: Binding(get: { who?.id ?? to.joined(separator: " > ") }, set: { choose($0, all) })) {
                Text("nobody").tag("")
                if who == nil, !to.isEmpty { Text("“\(to.joined(separator: " > "))”, not here").tag(to.joined(separator: " > ")) }
                ForEach(all) { Text($0.id).tag($0.id) }
            }
            if let who {
                Picker("At its", selection: b.str("point", who.points.contains("mouth") ? "mouth" : "top")) {
                    ForEach(who.points + FigurePoints.sides, id: \.self) { Text($0).tag($0) }
                }
                if who.way.count == 1, let l = layer(who), ["image", "video"].contains(l.type), !who.points.contains(where: { $0.hasPrefix("mouth") }) {
                    Button(looking ? "Looking…" : "Find the Mouth") { find(l) }.disabled(looking)
                }
            }
        }
        Button(model.findingSpot ? "Looking…" : "Find a Free Place") { if let id = model.selection { model.findSpot(id) } }.disabled(model.findingSpot)
            .help("Near the one who speaks, not on faces and not on other bubbles")
        NumField(label: "Longest row, px (0: by itself)", value: b.num("width", 0))
        NumField(label: "Room around the words, px", value: b.num("padding", 26))
        ColorPicker("Color of the words", selection: $d.color("color", "#1B1714"), supportsOpacity: false)
        ColorPicker("Color of the bubble", selection: b.color("color", "#FFFDF6"), supportsOpacity: false)
        NumField(label: "Line, px", value: b.num("line", 5))
        ColorPicker("Color of the line", selection: b.color("line_color", "#1B1714"), supportsOpacity: false)
        if who != nil { SliderField(label: "The tail reaches", value: b.num("reach", 0.8), range: 0.1...1, help: "1: all the way to the point") }
    }

    private func layer(_ s: Speaker) -> Layer? { model.scene.layers.first { $0.title == s.way[0] || $0.d["name"]?.string == s.way[0] } }

    private func choose(_ id: String, _ all: [Speaker]) {
        var b = d["bubble"]?.object ?? [:]
        guard let s = all.first(where: { $0.id == id }) else { b["to"] = nil; b["point"] = nil; d["bubble"] = .object(b); return }
        b["to"] = s.value; b["point"] = .string(s.points.first { $0.hasPrefix("mouth") } ?? "top"); d["bubble"] = .object(b)
    }

    private func find(_ l: Layer) {
        looking = true
        Task {
            let p = await model.findMouths(l.d); looking = false
            guard !p.isEmpty, model.scene.layers.contains(where: { $0.id == l.id }) else { return }
            model.layerBinding(l.id).obj("points").wrappedValue.merge(p) { a, _ in a }
            d["bubble"] = .object((d["bubble"]?.object ?? [:]).merging(["point": .string("mouth")]) { $1 })
        }
    }
}

/// The camera over a page of panels: a list of panels it goes to, and when.
struct CameraFields: View {
    @Binding var o: Dict            // the settings of a Comic
    let doc: SceneDoc               // the slide with the panels
    let now: Double                 // the playhead, in the slide's own time
    static let page = "page"

    /// The panels, and those in a row of panels.
    static func targets(_ doc: SceneDoc) -> [String] {
        doc.layers.filter(doc.isPanel).flatMap { l -> [String] in let i = doc.opened(l); return [l.title] + (i.panelsKey != nil ? targets(i) : []) }
    }
    private var stops: [Dict] { (o["camera"]?.object?["stops"]?.array ?? []).compactMap(\.object) }
    private func put(_ s: [Dict]) { $o.obj("camera").wrappedValue["stops"] = .array(s.map { .object($0) }) }
    private func stop(_ i: Int) -> Binding<Dict> {
        Binding(get: { stops[safe: i] ?? [:] }, set: { v in var s = stops; guard s.indices.contains(i) else { return }; s[i] = v; put(s) })
    }

    var body: some View {
        let c = $o.obj("camera"), names = Self.targets(doc)
        Toggle("Camera over the page", isOn: $o.has("camera") { .object(["stops": .array([])]) }).help("It goes from panel to panel, like eyes that read")
        if o["camera"] != nil {
            ForEach(stops.indices, id: \.self) { i in
                let s = stop(i), way = Speaker.way(s.wrappedValue["to"]), to = way.joined(separator: " > "), known = way.last.map { $0 == Self.page || names.contains($0) } ?? false
                DisclosureGroup {
                    NumField(label: "Gets there in, s", value: s.num("time", c.wrappedValue["time"]?.double ?? 0.9))
                    if to != Self.page {
                        SliderField(label: "How close", value: s.num("close", c.wrappedValue["close"]?.double ?? 0.4), range: 0...1, help: "0: the whole panel is seen. 1: it fills the frame")
                        NumField(label: "Looks at, % from the left", value: focus(s, 0)); NumField(label: "Looks at, % from the top", value: focus(s, 1))
                    }
                    Button("Remove the Stop") { var all = stops; all.remove(at: i); put(all) }
                } label: {
                    HStack {
                        Picker("", selection: Binding(get: { known ? way.last! : s.wrappedValue["to"]?.string ?? "" }, set: { s.wrappedValue["to"] = .string($0) })) {
                            Text("whole page").tag(Self.page); ForEach(names, id: \.self) { Text($0).tag($0) }
                            if !known { Text("“\(to)”, not here").tag(s.wrappedValue["to"]?.string ?? "") }
                        }
                        .labelsHidden()
                        TextField("", value: s.num("at", 0), format: .number.precision(.fractionLength(0...2))).multilineTextAlignment(.trailing).frame(width: 60); Text("s").foregroundStyle(.secondary)
                    }
                }
            }
            Button("Add a Stop at the Playhead") {
                let last = stops.last.map { Speaker.way($0["to"]).last ?? "" }, next = last.flatMap { names.firstIndex(of: $0) }.map { names[safe: $0 + 1] ?? Self.page } ?? names.first ?? Self.page
                put((stops + [["to": .string(next), "at": .number((now * 100).rounded() / 100)]]).sorted { ($0["at"]?.double ?? 0) < ($1["at"]?.double ?? 0) })
            }
            .help("It begins with the whole page and leaves for the panel at this moment")
            SliderField(label: "Room around a panel", value: c.num("room", 0.03), range: 0...0.5, help: "How much of its neighbours is seen")
            Toggle("Frame stays on the screen", isOn: Binding(get: { c.wrappedValue["frame"] != .bool(false) }, set: { c.wrappedValue["frame"] = $0 ? nil : .bool(false) })).help("The sides of the panel that would be cut off move in. Its picture stays where it is")
            SliderField(label: "Dim the other panels", value: c.num("dim", 0.45), range: 0...1, help: "While the camera is on one of them")
        }
    }

    private func focus(_ s: Binding<Dict>, _ k: Int) -> Binding<Double> {
        let f = s.item("focus", k, [0.5, 0.3]); return Binding(get: { (f.wrappedValue * 100).rounded() }, set: { f.wrappedValue = $0.clamped(0, 100) / 100 })
    }
}
