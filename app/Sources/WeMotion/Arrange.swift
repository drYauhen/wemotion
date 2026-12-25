import SwiftUI

// MARK: - Behaviours that place the slides inside a slide (motion/arrange.py)
// `panels` and `carousel` are part of a slide's content, like its layers.

extension SceneDoc {
    var behavior: String { props["living_frame"] != nil ? "living_frame" : props["panels"] != nil ? "panels" : props["carousel"] != nil ? "carousel" : props["relay"] != nil ? "relay" : "" }

    static func title(_ behavior: String) -> String { ["panels": "Panels", "living_frame": "Living Frame", "carousel": "Carousel", "relay": "Relay", "collage": "Collage"][behavior] ?? "" }
    static func icon(_ behavior: String) -> String { ["panels": "rectangle.split.3x1", "living_frame": "text.bubble", "carousel": "arrow.left.and.right.square", "relay": "sparkles"][behavior] ?? "square.on.square" }

    /// What places slides side by side here: `panels`, or `living_frame`, a page with a route and a camera. They share their settings.
    var panelsKey: String? { ["living_frame", "panels"].first { props[$0] != nil } }
    private var panelSettings: Dict { panelsKey.flatMap { props[$0]?.object } ?? [:] }

    /// The slides the behaviour places: panels, or screens of the carousel.
    func isPlaced(_ l: Layer) -> Bool { isPanel(l) || (behavior == "carousel" && l.isSlide && l.d["in_carousel"] == nil && !l.isInset) }

    /// "Carousel, 4 screens"; nil without a behaviour.
    var behaviorSummary: String? {
        guard !behavior.isEmpty else { return nil }
        if behavior == "relay" { return "Relay" }
        let n = layers.filter(isPlaced).count, one = panelsKey != nil ? "panel" : "screen"
        return "\(Self.title(behavior)), \(n) \(n == 1 ? one : one + "s")"
    }

    /// What a layer is to the behaviour around it, in a word or two; nil when there is nothing to tell.
    func role(_ l: Layer) -> String? {
        if l.isInset { return "inset" + (l.shown.isEmpty ? "" : " of " + l.shown.joined(separator: " > ")) }
        switch behavior {
        case "panels", "living_frame": return isPanel(l) ? "panel" : l.d["in_panels"]?.string == "behind" ? "behind the frames" : l.isSlide ? "over the panels" : nil
        case "carousel": return !l.isSlide ? nil : isPlaced(l) ? "screen" : "over the row"
        case "relay": return l.d["in_relay"]?.string == "still" ? "just there" : nil
        default: return nil
        }
    }

    func isPanel(_ l: Layer) -> Bool { panelsKey != nil && l.isSlide && l.d["in_panels"] == nil && !l.isInset }

    /// Chooses how the slides in this one are placed, and gives them times that fit: panels are there all at once,
    /// screens of a carousel follow each other.
    mutating func arrange(_ kind: String) {
        let length = duration
        props["panels"] = kind == "panels" ? .object([:]) : nil
        props["living_frame"] = kind == "living_frame" ? .object(["edge": .object(["kind": .string("comic")]), "route": .array([])]) : nil
        props["carousel"] = kind == "carousel" ? .object([:]) : nil
        props["relay"] = kind == "relay" ? .object([:]) : nil
        if kind == "relay" {   // everything is there all the time, the relay says when it is seen
            for i in layers.indices where layers[i].isSlide { stand(&layers[i], length) }
        } else if panelsKey != nil {
            for i in layers.indices where isPanel(layers[i]) { stand(&layers[i], length) }
        } else if kind == "carousel" {
            let mine = layers.indices.filter { layers[$0].isSlide && layers[$0].d["in_carousel"] == nil && !layers[$0].isInset }
            let spans = mine.compactMap { i in starts[i].map { ($0, $0 + layers[i].slideDuration) } }.sorted { $0.0 < $1.0 }
            guard zip(spans, spans.dropFirst()).contains(where: { $1.0 < $0.1 - 0.01 }) else { return }
            for (k, i) in mine.enumerated() {
                layers[i].setStart(0); layers[i].setPin("end", nil)
                if k > 0 { layers[i].d["start"] = nil; layers[i].d["gap"] = .number(0) }
                layers[i].d["duration"] = .number((length / Double(mine.count) * 1000).rounded() / 1000)
            }
        }
    }

    private func stand(_ l: inout Layer, _ length: Double) {
        l.setStart(0); l.setPin("end", nil); l.d["duration"] = .number((length * 1000).rounded() / 1000)
    }

    /// New slides in a relay: there all the time, like the others; the relay says when each is seen.
    mutating func addToRelay(_ new: [Layer]) {
        let length = duration; var new = new
        for i in new.indices { stand(&new[i], length) }
        layers.insert(contentsOf: new, at: layers.lastIndex(where: \.isSlide).map { $0 + 1 } ?? topOfSlides)
    }

    /// New slides as panels after the last one. An empty one gets a canvas of the panel's size.
    mutating func addPanels(_ new: [Layer]) {
        let length = duration, last = layers.lastIndex(where: isPanel), first = layers.filter(isPanel).count
        let at = last.map { $0 + 1 } ?? topOfSlides
        var new = new
        for i in new.indices {
            stand(&new[i], length)
            if new[i].d["layers"]?.array?.isEmpty ?? true, new[i].use == nil {
                new[i].d["size"] = .array(panelSize(first + i, of: first + new.count).map { .number($0) })
            }
        }
        layers.insert(contentsOf: new, at: at)
    }

    /// Size of panel k of n, as motion/arrange.py counts it.
    func panelSize(_ k: Int, of n: Int) -> [Double] {
        let o = panelSettings, gap = o["gap"]?.double ?? (panelsKey == "living_frame" ? 22 : 26), margin = o["margin"]?.double ?? 26
        let down = o["direction"]?.string == "down", shares = (0..<n).map { share($0) }
        let room = max((down ? height : width) - 2 * margin - gap * Double(n - 1), 8 * Double(n))
        let long = (room * shares[k] / shares.reduce(0, +)).rounded(), across = max((down ? width : height) - 2 * margin, 8).rounded()
        return down ? [across, long] : [long, across]
    }

    /// How the divider after panel k leans, degrees: one number for all, or a list.
    func lean(_ k: Int) -> Double { let v = panelSettings["slant"]; return v?.double ?? v?.array?[safe: k]?.double ?? 0 }

    mutating func setLean(_ k: Int, _ v: Double) {
        var o = panelSettings, all = (0..<max(layers.filter(isPanel).count - 1, k + 1)).map { lean($0) }
        all[k] = v.clamped(-40, 40); o["slant"] = all.allSatisfy { $0 == 0 } ? nil : .array(all.map { .number($0) }); props[panelsKey ?? "panels"] = .object(o)
    }

    func share(_ k: Int) -> Double { max(panelSettings["widths"]?.array?[safe: k]?.double ?? 1, 0.05) }

    mutating func setShare(_ k: Int, _ v: Double) {
        var o = panelSettings
        var all = (0..<max(layers.filter(isPanel).count, k + 1)).map { share($0) }
        all[k] = max(v, 0.05)
        o["widths"] = all.allSatisfy { $0 == 1 } ? nil : .array(all.map { .number($0) })
        props[panelsKey ?? "panels"] = .object(o)
    }
}

extension AppModel {
    /// The name of what is open: the project or a slide.
    var openName: String { openLayer.map { "“\($0.title)”" } ?? "the Project" }

    /// The behaviour of a slide on the open timeline. Collage belongs to the place (`collage` on the layer), the others to the content.
    func behavior(of l: Layer) -> String { scene.opened(l).behavior.nonEmpty ?? (l.d["collage"] != nil ? "collage" : "") }

    /// The behaviour of what is open.
    var openBehavior: String { scene.behavior.nonEmpty ?? (insideCollage ? "collage" : "") }
    var openBehaviorSummary: String? { scene.behaviorSummary ?? (insideCollage ? "Collage" : nil) }

    /// What a layer of the open slide is to the behaviour around it.
    func role(_ l: Layer) -> String? {
        if let r = scene.role(l) { return r }
        guard insideCollage, let c = l.d["in_collage"]?.string else { return nil }
        return c == "last" ? "comes last" : "does not move"
    }

    /// One behaviour at a time: choosing one takes the other away. `layer`: a slide on the open timeline; nil: what is open.
    func setBehavior(_ kind: String, of layer: Layer.ID?) {
        let d = layer.map(layerBinding) ?? openLayerBinding
        if kind == "collage" {
            guard layer != nil || openLayer != nil else { return }   // the project has no moment when everything comes together
            if d.wrappedValue["collage"] == nil { CollageMotion.set(&d.wrappedValue, "in", "one_by_one") }
        } else if d.wrappedValue["collage"] != nil { d.wrappedValue["collage"] = nil }
        let place = kind == "collage" ? "" : kind
        if let layer {
            guard let l = scene.layers.first(where: { $0.id == layer }), scene.opened(l).behavior != place else { return }
            inside(layer) { $0.arrange(place) }
        } else if scene.behavior != place { scene.arrange(place) }
    }

    /// Changes what is inside a slide layer as if it was open.
    func inside(_ id: Layer.ID, _ change: (inout SceneDoc) -> Void) {
        guard let l = scene.layers.first(where: { $0.id == id }) else { return }
        var s = scene, doc = s.opened(l)
        change(&doc); s.put(doc, into: id); scene = s
    }
}

/// How a slide, the open slide or the project places what is inside.
struct BehaviorFields: View {
    var layer: Layer?   // nil: what is open now
    let props: Binding<Dict>
    @EnvironmentObject var model: AppModel

    /// The project has no Collage: its slides follow each other, there is no moment when all of them come together.
    static func kinds(project: Bool) -> [(String, String)] {
        [("collage", "All the layers come together and burst as one"), ("panels", "The slides stand side by side, all at once"),
         ("living_frame", "Panels that live: a route says who is active, the camera follows. A comic, or a living collage"),
         ("carousel", "Whole screens in a row that scrolls from one to the next"), ("relay", "One after another appears in its place and goes again")]
            .filter { !project || $0.0 != "collage" }
    }

    /// The layer of the slide it is about; nil for the project.
    private var holder: Layer? { layer ?? model.openLayer }
    private var doc: SceneDoc { layer.map { model.scene.opened($0) } ?? model.scene }
    private func change(_ f: (inout SceneDoc) -> Void) {
        if let layer { model.inside(layer.id, f) } else { f(&model.scene) }
    }
    private var list: EffectList { EffectList(model: model, inside: true, of: layer?.id, d: props) }

    var body: some View {
        let doc = doc, kind = doc.behavior.nonEmpty ?? (holder?.d["collage"] != nil ? "collage" : ""), kinds = Self.kinds(project: layer == nil && holder == nil)
        Picker("What is inside", selection: Binding(get: { kind }, set: { k in if k != kind { model.setBehavior(k, of: layer?.id) } })) {
            ForEach(kinds, id: \.0) { Text(SceneDoc.title($0.0)).tag($0.0) }
        }
        .help(kinds.map { SceneDoc.title($0.0) + ": " + $0.1 + "." }.joined(separator: "\n"))
        if kind == "collage" {
            CollageFields(d: layer.map { model.layerBinding($0.id) } ?? model.openLayerBinding, length: holder?.slideDuration ?? 3)
        } else if !kind.isEmpty {
            if holder?.d["collage"] != nil {   // made before there was one list
                Text("This slide also moves as a Collage, and it is still drawn that way. A slide has one behavior now: choose Collage to keep only that, or").font(.caption).foregroundStyle(.secondary)
                Button("Remove the Collage Motion") { model.setBehavior(kind, of: layer?.id) }
            }
            if let i = list.linked(kind) {
                let r = doc.props["inside_effects"]?.array?[safe: i]?.object ?? [:]
                LabeledContent("Settings from the set", value: r["set"]?.string ?? "")
                Toggle("Only here", isOn: Binding(get: { r["own"]?.object?[kind] != nil }, set: { on in list.own(kind, i, on ? .object([:]) : nil) }))
                    .help("On: what you change stays in this place. Off: as in the set, and a change is a change in all its places.")
            }
            let o = list.settings(kind)
            if kind == "panels" || kind == "living_frame" {
                panels(o, doc, living: kind == "living_frame")
                EdgeFields(label: kind == "living_frame" ? "Frames" : "Edge of the panels", none: kind == "living_frame" ? "the ink line of a comic" : "none", bare: kind == "living_frame", states: kind == "living_frame", d: Binding(get: { self.doc.props[kind]?.object ?? [:] }, set: { v in change { $0.props[kind] = .object(v) } }))
            } else if kind == "relay" { relay(o) } else { carousel(o) }
        }
    }

    private struct Divider: Identifiable { let k: Int; var id: String { "divider \(k)" } }

    @ViewBuilder private func panels(_ o: Binding<Dict>, _ doc: SceneDoc, living: Bool) -> some View {
        LabeledContent("Panels", value: "\(doc.layers.filter(doc.isPanel).count)")
        Button("Add Panel") {
            change { s in s.addPanels([.slide("Panel \(s.layers.filter(s.isPanel).count + 1)", duration: s.duration)]) }
        }.help("One more slide beside the others. Open it to put a collage, a video or a picture in.")
        way(o)
        NumField(label: "Between them, px", value: o.num("gap", living ? 22 : 26))
        NumField(label: "Around them, px", value: o.num("margin", 26))
        let n = doc.layers.filter(doc.isPanel).count - 1
        ForEach((0..<max(n, 0)).map { Divider(k: $0) }) { one in      // names of their own: the visits below are numbered, too
            let k = one.k
            NumField(label: n == 1 ? "The divider leans, °" : "Divider \(k + 1) leans, °", value: Binding(get: { self.doc.lean(k) }, set: { v in change { $0.setLean(k, v) } }))
                .help("0: straight. More than 0: to the right, like /. Less: to the left. It keeps its angle when it moves. Up to 40")
        }
        if living {
            Toggle("Paper", isOn: Binding(get: { o.wrappedValue["color"] != .null }, set: { o.wrappedValue["color"] = $0 ? nil : .null })).help("Off: what lies under the page is seen between the frames, also while the page moves in a carousel")
            if o.wrappedValue["color"] != .null { ColorPicker("Color of the paper", selection: o.color("color", "#F3EAD6"), supportsOpacity: false) }
        } else {
        Toggle("Color between them", isOn: o.has("color") { .string("#FFFFFF") })
        if o.wrappedValue["color"] != nil { ColorPicker("Color", selection: o.color("color", "#FFFFFF"), supportsOpacity: false) }
        }
        Toggle("Shadow", isOn: living ? Binding(get: { o.wrappedValue["shadow"] == .bool(true) }, set: { o.wrappedValue["shadow"] = $0 ? .bool(true) : nil }) : on(o, "shadow"))
        if living { RouteFields(o: o, doc: doc, now: layer.map { l in model.time - (model.scene.layers.firstIndex { $0.id == l.id }.flatMap { model.scene.starts[$0] } ?? 0) + l.slideFrom } ?? model.time, change: change) }
    }

    @ViewBuilder private func carousel(_ o: Binding<Dict>) -> some View {
        way(o)
        NumField(label: "A change takes, s", value: o.num("time", 3.4)).help("Out of the screen, along the row and into the next one")
        Picker("Screens play", selection: o.str("begin", "front")) {
            Text("from the front").tag("front"); Text("once seen").tag("seen")
        }
        .help("From the front: a screen stands still until it has come forward. Once seen: it plays at the side already.")
        Toggle("Fills the frame between changes", isOn: on(o, "fill")).help("Off: the neighbours are always seen at the sides")
        percent("Current screen, %", o, "front", 0.66)
        percent("Its neighbours, %", o, "side", 0.46)
        percent("Brightness of the neighbours, %", o, "shade", 0.38)
        NumField(label: "Between them, px", value: o.num("gap", 70))
        Toggle("The last one stands before the first", isOn: on(o, "ring"))
        Text("In, Out and Transition of the screens are not used here: the row brings them.").font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private func relay(_ o: Binding<Dict>) -> some View {
        Picker("Runs", selection: o.str("direction", "right")) {
            Text("left to right").tag("right"); Text("right to left").tag("left"); Text("top to bottom").tag("down"); Text("bottom to top").tag("up")
            Text("in the order of the layers").tag("layers")
        }
        Picker("The next one", selection: o.str("every", "beat")) {
            Text("twice a beat").tag("half"); Text("every beat").tag("beat"); Text("every second beat").tag("two"); Text("once a bar").tag("bar")
        }
        .help("On the beats of the song; without a song, a beat is half a second")
        SliderField(label: "Each one stays, steps", value: o.num("stay", 1.1), range: 0.2...5,
                    help: "1: it goes when the next one comes. More: several stand at the same time.")
        Picker("After the last one", selection: o.str("end", "again")) {
            Text("start again").tag("again"); Text("all at once, then again").tag("together"); Text("all at once, and they stay").tag("stay")
        }
        Text("Poses of a picture spread over the frame by themselves, poses of a video stand where the figure was in the clip. A background that fills the frame takes no part. How they light up when they come and go: the effects below.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func way(_ o: Binding<Dict>) -> some View {
        Picker("Direction", selection: o.str("direction", "across")) { Text("across").tag("across"); Text("down").tag("down") }
    }
    private func on(_ o: Binding<Dict>, _ k: String) -> Binding<Bool> {
        Binding(get: { o.wrappedValue[k] != .bool(false) }, set: { o.wrappedValue[k] = $0 ? nil : .bool(false) })
    }
    private func percent(_ label: String, _ o: Binding<Dict>, _ k: String, _ def: Double) -> some View {
        NumField(label: label, value: Binding(get: { ((o.wrappedValue[k]?.double ?? def) * 100).rounded() },
                                              set: { o.wrappedValue[k] = .number($0.clamped(0, 100) / 100) }))
    }
}

/// A layer inside a slide with panels: a panel, or something that lies over them or passes behind their frames.
struct InPanelsSection: View {
    let id: Layer.ID?
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let slide = d["type"]?.string == "slide"
        Section("Role in the Panels of \(model.openName)") {
            Picker("This is", selection: Binding(get: { d["in_panels"]?.string ?? "" }, set: { set($0) })) {
                Text(slide ? "a panel" : "a layer of its own").tag("")
                if slide { Text("over the panels").tag("over") }
                Text("behind the frames").tag("behind")
            }
            .help("Behind the frames: seen only through the panels, so it walks from one into the next under the dividers")
            ParentButton()
            if slide, d["in_panels"] == nil {
                let mine = model.scene.layers.filter(model.scene.isPanel)
                if let k = mine.firstIndex(where: { $0.id == id }) {
                    NumField(label: "Its share of the room", value: Binding(get: { model.scene.share(k) }, set: { model.scene.setShare(k, $0) }))
                        .help("1: as wide as the others. 2: twice as wide.")
                }
                NumField(label: "Closer, ×", value: Binding(get: { max(d["scale"]?.double ?? 1, 1) }, set: { d["scale"] = $0 <= 1 ? nil : .number($0) }))
                focus("Seen part: left to right, %", 0)
                focus("Seen part: top to bottom, %", 1)
                FormPicker(label: "Form of its frame", none: "as the lines around it", form: $d.str("shape", ""))
                if model.inLivingFrame { OpenFields(states: Binding(get: { d["states"]?.object ?? [:] }, set: { d["states"] = $0.isEmpty ? nil : .object($0) })) }
            }
        }
    }

    /// A slide that stops being a panel keeps its size: it gets a place of its own in the middle.
    private func set(_ v: String) {
        d["in_panels"] = v.isEmpty ? nil : .string(v)
        if !v.isEmpty { d["focus"] = nil }
    }
    private func focus(_ label: String, _ i: Int) -> some View {
        let f = $d.item("focus", i, [0.5, 0.5])
        return NumField(label: label, value: Binding(get: { (f.wrappedValue * 100).rounded() }, set: { f.wrappedValue = $0.clamped(0, 100) / 100 }))
    }
}

/// From a part of a behaviour to the behaviour itself: it is set on what is open, not on its parts.
struct ParentButton: View {
    var kind: String? = nil
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button("\(SceneDoc.title(kind ?? model.scene.behavior)) Settings…") { model.selected = [] }
            .help("They are set once for all, on \(model.openName): the top line of the layer list")
    }
}

/// A slide inside a slide with a carousel.
struct InCarouselSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Role in the Carousel of \(model.openName)") {
            Picker("This is", selection: Binding(get: { d["in_carousel"]?.string ?? "" }, set: { d["in_carousel"] = $0.isEmpty ? nil : .string($0) })) {
                Text("a screen of the row").tag(""); Text("over the row").tag("over")
            }
            ParentButton()
        }
    }
}

/// A layer inside a slide with a relay.
struct InRelaySection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let sheet = !FigureSheet.windows(d).isEmpty, clip = !(d["pose_beats"]?.object?["frames"]?.array ?? []).isEmpty && d["type"]?.string == "video"
        Section("Role in the Relay of \(model.openName)") {
            Picker("This", selection: Binding(get: { d["in_relay"]?.string ?? (sheet ? "spread" : clip ? "place" : "") }, set: { d["in_relay"] = $0.isEmpty ? nil : .string($0) })) {
                if sheet || clip {
                    Text("comes pose by pose, spread over the frame").tag("spread")
                    Text(sheet ? "comes pose by pose, as in the picture" : "comes pose by pose, as in the clip").tag("place")
                } else { Text("comes in its turn").tag("") }
                Text("is just there").tag("still")
            }
            if d["type"]?.string == "video", !clip {
                Text("A video comes pose by pose once it has poses: + Add → Stop Motion → on the beat.").font(.caption).foregroundStyle(.secondary)
            }
            ParentButton()
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
