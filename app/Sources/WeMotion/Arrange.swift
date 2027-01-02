import SwiftUI

// MARK: - Behaviours that place the slides inside a slide (motion/arrange.py)
// `panels` and `carousel` are part of a slide's content, like its layers.

extension SceneDoc {
    var behavior: String { props["panels"] != nil ? "panels" : props["carousel"] != nil ? "carousel" : props["relay"] != nil ? "relay" : props["travel"] != nil ? "travel" : "" }

    static func title(_ behavior: String) -> String { ["panels": "Panels", "carousel": "Carousel", "relay": "Relay", "travel": "Travel", "collage": "Collage"][behavior] ?? "" }
    static func icon(_ behavior: String) -> String { ["panels": "rectangle.split.3x1", "carousel": "arrow.left.and.right.square", "relay": "sparkles", "travel": "figure.walk"][behavior] ?? "square.on.square" }

    /// The slides stand side by side here.
    var hasPanels: Bool { props["panels"] != nil }
    private var panelSettings: Dict { props["panels"]?.object ?? [:] }
    /// A route leads from panel to panel: only the active one plays, a camera follows.
    var hasRoute: Bool { !(route?.visits.isEmpty ?? true) }

    /// The slides the behaviour places: panels, or screens of the carousel.
    func isPlaced(_ l: Layer) -> Bool { isPanel(l) || (behavior == "carousel" && l.isSlide && l.d["aside"] == nil && !l.isInset) }

    /// "Carousel, 4 screens"; nil without a behaviour.
    var behaviorSummary: String? {
        guard !behavior.isEmpty else { return nil }
        if behavior == "relay" { return "Relay" }
        if behavior == "travel" { let n = layers.filter(passes).count; return "Travel, \(n) pass\(n == 1 ? "es" : "") by" }
        let n = layers.filter(isPlaced).count, one = hasPanels ? "panel" : "screen", what = "\(n) \(n == 1 ? one : one + "s")"
        return "\(Self.title(behavior)), \(what)" + (hasRoute ? ", a route" : "")
    }

    /// What a layer is to the behaviour around it, in a word or two; nil when there is nothing to tell.
    func role(_ l: Layer) -> String? {
        if l.isInset { return "inset" + (l.shown.isEmpty ? "" : " of " + l.shown.joined(separator: " > ")) }
        switch behavior {
        case "panels": return isPanel(l) ? "panel" : l.d["aside"]?.string == "behind" ? "behind the frames" : l.isSlide ? "over the panels" : nil
        case "carousel": return !l.isSlide ? nil : isPlaced(l) ? "screen" : "over the row"
        case "relay": return l.d["aside"] != nil ? "just there" : nil
        case "travel": return passes(l) ? "\((l.d["passes"]?.object?["distance"]?.double ?? 1).formatted(.number.precision(.fractionLength(0...1)))) away" : nil
        default: return nil
        }
    }

    /// In a slide with Travel: it goes by, it is not one of those who walk.
    func passes(_ l: Layer) -> Bool { behavior == "travel" && l.d["passes"]?.object != nil && l.d["aside"] == nil }

    /// A first guess how far things are, when nothing says it yet: what lies lowest is the sky and stays, the others come nearer one by one. Clips and words are the people.
    private mutating func guessDistances() {
        guard !layers.contains(where: { $0.d["passes"] != nil }) else { return }
        let mine = layers.indices.dropFirst().filter { ["image", "svg", "shape", "slide", "ribbon"].contains(layers[$0].type) && layers[$0].d["aside"] == nil && !layers[$0].isInset }
        for (k, i) in mine.enumerated() {
            let far = mine.count == 1 ? 3 : 16 * pow(1.2 / 16, Double(k) / Double(mine.count - 1))
            layers[i].d["passes"] = .object(["distance": .number((far * 10).rounded() / 10)])
        }
    }

    func isPanel(_ l: Layer) -> Bool { hasPanels && l.isSlide && l.d["aside"] == nil && !l.isInset }

    /// Chooses how the slides in this one are placed, and gives them times that fit: panels are there all at once,
    /// screens of a carousel follow each other.
    mutating func arrange(_ kind: String) {
        let length = duration
        props["panels"] = kind == "panels" ? .object([:]) : nil
        props["carousel"] = kind == "carousel" ? .object([:]) : nil
        props["relay"] = kind == "relay" ? .object([:]) : nil
        props["travel"] = kind == "travel" ? .object([:]) : nil
        if kind == "travel" { guessDistances() }
        if kind == "relay" {   // everything is there all the time, the relay says when it is seen
            for i in layers.indices where layers[i].isSlide { stand(&layers[i], length) }
        } else if hasPanels {
            for i in layers.indices where isPanel(layers[i]) { stand(&layers[i], length) }
        } else if kind == "carousel" {
            let mine = layers.indices.filter { layers[$0].isSlide && layers[$0].d["aside"] == nil && !layers[$0].isInset }
            let spans = mine.compactMap { i in starts[i].map { ($0, $0 + layers[i].slideDuration) } }.sorted { $0.0 < $1.0 }
            guard zip(spans, spans.dropFirst()).contains(where: { $1.0 < $0.1 - 0.01 }) else { return }
            for (k, i) in mine.enumerated() {
                let each = (length / Double(mine.count) * 1000).rounded() / 1000
                layers[i].setStart(each * Double(k)); layers[i].setDuration(each)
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
        let o = panelSettings, gap = o["gap"]?.double ?? 26, margin = o["margin"]?.double ?? 26
        let down = o["direction"]?.string == "down", shares = (0..<n).map { share($0) }
        let room = max((down ? height : width) - 2 * margin - gap * Double(n - 1), 8 * Double(n))
        let long = (room * shares[k] / shares.reduce(0, +)).rounded(), across = max((down ? width : height) - 2 * margin, 8).rounded()
        return down ? [across, long] : [long, across]
    }

    /// How the divider after panel k leans, degrees: one number for all, or a list.
    func lean(_ k: Int) -> Double { let v = panelSettings["slant"]; return v?.double ?? v?.array?[safe: k]?.double ?? 0 }

    mutating func setLean(_ k: Int, _ v: Double) {
        var o = panelSettings, all = (0..<max(layers.filter(isPanel).count - 1, k + 1)).map { lean($0) }
        all[k] = v.clamped(-40, 40); o["slant"] = all.allSatisfy { $0 == 0 } ? nil : .array(all.map { .number($0) }); props["panels"] = .object(o)
    }

    func share(_ k: Int) -> Double { max(panelSettings["widths"]?.array?[safe: k]?.double ?? 1, 0.05) }

    mutating func setShare(_ k: Int, _ v: Double) {
        var o = panelSettings
        var all = (0..<max(layers.filter(isPanel).count, k + 1)).map { share($0) }
        all[k] = max(v, 0.05)
        o["widths"] = all.allSatisfy { $0 == 1 } ? nil : .array(all.map { .number($0) })
        props["panels"] = .object(o)
    }
}

extension Layer {
    var roleInCollage: String? { d["aside"] != nil ? "just there" : d["comes_last"] == .bool(true) ? "comes last" : nil }
}

extension AppModel {
    /// The name of what is open: the project or a slide.
    var openName: String { openLayer.map { "“\($0.title)”" } ?? "the Project" }

    /// The behaviour of a slide on the open timeline. Collage belongs to the place (`collage` on the layer), the others to the content.
    func behavior(of l: Layer) -> String { scene.opened(l).behavior.nonEmpty ?? (l.d["collage"] != nil ? "collage" : "") }

    /// The behaviour of what is open.
    var openBehavior: String { scene.behavior.nonEmpty ?? (insideCollage ? "collage" : "") }
    var openBehaviorSummary: String? { scene.behaviorSummary ?? (insideCollage ? "Collage" : nil) }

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
        [("collage", "All the layers come together and burst as one"), ("panels", "The slides stand side by side, all at once. With a route they live: one is active after another, the camera follows. A comic, or a living collage"),
         ("carousel", "Whole screens in a row that scrolls from one to the next"), ("relay", "One after another appears in its place and goes again"),
         ("travel", "The world passes by as if the camera went with the people: what is far goes slowly, what is near goes fast, and it comes again")]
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
            if kind == "panels" {
                panels(o, doc)
                EdgeFields(label: "Frames of the panels", none: isRow ? "as the page has" : "none", bare: isRow, states: layer == nil ? model.onRoute : doc.hasRoute, d: Binding(get: { self.doc.props[kind]?.object ?? [:] }, set: { v in change { $0.props[kind] = .object(v) } }))
                PartTitle("Route")
                RouteFields(o: o, doc: doc, now: layer.map { l in model.time - (model.scene.layers.firstIndex { $0.id == l.id }.flatMap { model.scene.starts[$0] } ?? 0) + l.slideFrom } ?? model.time, change: change)
            } else if kind == "relay" { relay(o) } else if kind == "travel" { travel(o) } else { carousel(o) }
        }
    }

    /// The slide is itself a panel of a page: what it does not say comes from there.
    private var isRow: Bool { if let layer { return model.scene.isPanel(layer) }; return model.trail.last.map { t in model.openLayer.map(t.doc.isPanel) ?? false } ?? false }

    /// How a page looks, all at once; each setting can be changed after that. The route stays.
    static let looks: [(String, String, (inout Dict) -> Void)] = [
        ("Plain", "Only the slides and their shadows", { o in for k in ["gap", "margin", "color", "edge", "shadow"] { o[k] = nil } }),
        ("Comic Page", "Paper, and ink lines around the panels", { o in
            o["gap"] = .number(22); o["margin"] = nil; o["color"] = .string("#F3EAD6"); o["edge"] = .object(["kind": .string("comic")]); o["shadow"] = .bool(false) }),
    ]

    private struct Divider: Identifiable { let k: Int; var id: String { "divider \(k)" } }

    @ViewBuilder private func panels(_ o: Binding<Dict>, _ doc: SceneDoc) -> some View {
        LabeledContent("Panels", value: "\(doc.layers.filter(doc.isPanel).count)")
        Button("Add Panel") {
            change { s in s.addPanels([.slide("Panel \(s.layers.filter(s.isPanel).count + 1)", duration: s.duration)]) }
        }.help("One more slide beside the others. Open it to put a collage, a video or a picture in.")
        way(o)
        let n = doc.layers.filter(doc.isPanel).count - 1
        ForEach((0..<max(n, 0)).map { Divider(k: $0) }) { one in      // names of their own: the visits below are numbered, too
            let k = one.k
            NumField(label: n == 1 ? "The divider leans, °" : "Divider \(k + 1) leans, °", value: Binding(get: { self.doc.lean(k) }, set: { v in change { $0.setLean(k, v) } }))
                .help("0: straight. More than 0: to the right, like /. Less: to the left. It keeps its angle when it moves. Up to 40")
        }
        PartTitle("How the page looks")
        Menu("Ready Looks") { ForEach(Self.looks, id: \.0) { l in Button("\(l.0): \(l.1)") { var d = o.wrappedValue; l.2(&d); o.wrappedValue = d } } }
        NumField(label: "Between them, px", value: o.num("gap", 26))
        NumField(label: "Around them, px", value: o.num("margin", 26))
        Toggle("Paper between them", isOn: o.has("color") { .string("#FFFFFF") }).help("Off: what lies under them is seen between the frames")
        if o.wrappedValue["color"] != nil { NamedColor("Color of the paper", o.str("color", "#FFFFFF")) }
        Toggle("Shadow", isOn: on(o, "shadow"))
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

    /// The second of the playhead in the slide's own time.
    private var now: Double { layer.map { l in model.time - (model.scene.layers.firstIndex { $0.id == l.id }.flatMap { model.scene.starts[$0] } ?? 0) + l.slideFrom } ?? model.time }

    @ViewBuilder private func travel(_ o: Binding<Dict>) -> some View {
        SliderField(label: "Speed, px a second", value: o.num("speed", 300), range: 0...1200,
                    help: "How fast the ground beside the people passes. Turn it until their feet do not slide. 0: everybody stands")
        Picker("They go", selection: o.str("direction", "right")) { Text("to the right").tag("right"); Text("to the left").tag("left"); Text("up").tag("up"); Text("down").tag("down") }
        SliderField(label: "Liveliness, ×", value: o.num("life", 1), range: 0...4,
                    help: "How fast things move by themselves: a wheel, a bus, trees in the wind. They go on while the people stand. 1: as they were made")
        PartTitle("They stop and go again")
        let steps = o.wrappedValue["pace"]?.array ?? []
        ForEach(steps.indices, id: \.self) { i in
            let s = Binding<Dict>(get: { o.wrappedValue["pace"]?.array?[safe: i]?.object ?? [:] }, set: { v in
                var all = o.wrappedValue["pace"]?.array ?? []; guard i < all.count else { return }; all[i] = .object(v); o.wrappedValue["pace"] = .array(all) })
            HStack {
                Text("From"); TextField("", value: s.num("at", 0), format: .number.precision(.fractionLength(0...2))).multilineTextAlignment(.trailing).frame(width: 52); Text("s")
                Slider(value: Binding(get: { s.wrappedValue["go"]?.double ?? 1 }, set: { s.wrappedValue["go"] = .number(($0 * 20).rounded() / 20) }), in: 0...2).frame(minWidth: 60)
                let go = s.wrappedValue["go"]?.double ?? 1
                Text(go == 0 ? "stand" : "\(Int((go * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                Button { var all = o.wrappedValue["pace"]?.array ?? []; guard i < all.count else { return }; all.remove(at: i); o.wrappedValue["pace"] = all.isEmpty ? nil : .array(all) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Take this moment away")
            }
            .help("Everything starts, stops and changes its pace together. 100% is the speed above")
        }
        let here = (now * 100).rounded() / 100, stands = Self.pace(steps, at: here) == 0
        Button(stands ? "They Go Again at the Playhead" : "They Stop at the Playhead") {
            let new: JSONValue = .object(["at": .number(here), "go": .number(stands ? 1 : 0)])
            o.wrappedValue["pace"] = .array((steps.filter { $0.object?["at"]?.double != here } + [new]).sorted { ($0.object?["at"]?.double ?? 0) < ($1.object?["at"]?.double ?? 0) })
        }
        if !steps.isEmpty { NumField(label: "To stop or start takes, s", value: o.num("soft", 0.6)) }
        Text("How far each thing is, is a setting of the thing. What has no distance goes along with the camera: the people, the sun, words.").font(.caption).foregroundStyle(.secondary)
    }

    /// How fast they go at a second of the slide, without the soft start: the last moment before it says so.
    static func pace(_ steps: [JSONValue], at t: Double) -> Double {
        steps.compactMap { s in s.object.flatMap { o in o["at"]?.double.map { ($0, o["go"]?.double ?? 1) } } }.filter { $0.0 <= t }.max { $0.0 < $1.0 }?.1 ?? 1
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

/// Does a layer take part in the behaviour around it: one setting for all behaviours, each says it in its own words.
struct AsidePicker: View {
    @Binding var d: Dict
    let part: String?              // nil: it never takes part, like a text in panels
    let over: String
    var behind: String? = nil      // only panels have something that covers it

    var body: some View {
        let now = d["aside"]?.string ?? ""
        Picker("This is", selection: Binding(get: { part == nil && now == "over" || behind == nil && now == "behind" ? (part == nil ? "" : "over") : now }, set: { v in
            d["aside"] = v.isEmpty ? nil : .string(v)
            if !v.isEmpty { d["focus"] = nil }      // a slide that is no panel any more keeps its size
        })) {
            Text(part ?? "a layer of its own").tag("")
            if part != nil { Text(over).tag("over") }
            if let behind { Text(behind).tag("behind") }
        }
        .help(behind == nil ? "What takes no part is there from the start, in its place in the list" : "Behind the frames: seen only through the panels, so it walks from one into the next under the dividers")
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
            AsidePicker(d: $d, part: slide ? "a panel" : nil, over: "over the panels", behind: "behind the frames")
            ParentButton()
            if slide, d["aside"] == nil {
                let mine = model.scene.layers.filter(model.scene.isPanel)
                if let k = mine.firstIndex(where: { $0.id == id }) {
                    NumField(label: "Its share of the room", value: Binding(get: { model.scene.share(k) }, set: { model.scene.setShare(k, $0) }))
                        .help("1: as wide as the others. 2: twice as wide.")
                }
                NumField(label: "Closer, ×", value: Binding(get: { max(d["scale"]?.double ?? 1, 1) }, set: { d["scale"] = $0 <= 1 ? nil : .number($0) }))
                focus("Seen part: left to right, %", 0)
                focus("Seen part: top to bottom, %", 1)
                FormPicker(label: "Form of its frame", none: "as the lines around it", form: Binding(get: { d["shape"]?.string ?? "" }, set: { d["shape"] = $0.isEmpty ? nil : .string($0) }))
                if model.onRoute { OpenFields(states: Binding(get: { d["states"]?.object ?? [:] }, set: { d["states"] = $0.isEmpty ? nil : .object($0) })) }
            }
        }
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
            AsidePicker(d: $d, part: "a screen of the row", over: "over the row")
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
            AsidePicker(d: $d, part: sheet || clip ? "in the relay, pose by pose" : "in the relay, in its turn", over: "just there")
            if d["aside"] == nil, sheet || clip {
                Picker("Its poses", selection: $d.str("pose_spots", sheet ? "spread" : "place")) {
                    Text("spread over the frame").tag("spread"); Text(sheet ? "as in the picture" : "as in the clip").tag("place")
                }
            }
            if d["type"]?.string == "video", !clip {
                Text("A video comes pose by pose once it has poses: + Add → Stop Motion → on the beat.").font(.caption).foregroundStyle(.secondary)
            }
            ParentButton()
        }
    }
}

/// A layer inside a slide with Travel.
struct InTravelSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let on = d["passes"]?.object != nil, o = $d.obj("passes"), again = o.wrappedValue["again"]
        Section("Role in the Travel of \(model.openName)") {
            Picker("This is", selection: Binding(get: { on }, set: { d["passes"] = $0 ? .object(["distance": .number(3)]) : nil })) {
                Text("in its place, it goes along with the camera").tag(false); Text("passing by").tag(true)
            }
            if on {
                NumField(label: "How far, ×", value: o.num("distance", 1)).help("1: beside the people, like the ground they walk on. 3: three times as far and three times slower. 15: a tower at the horizon. Less than 1: in front of the people. Things with the same distance are one row")
                Picker("It comes", selection: Binding(get: { again == .bool(false) ? "once" : again?.string ?? (again?.double != nil ? "every" : "") }, set: { v in
                    o.wrappedValue["again"] = v.isEmpty ? nil : v == "once" ? .bool(false) : v == "every" ? .number(2400) : .string(v) })) {
                    Text("again and again").tag(""); Text("once").tag("once"); Text("again after so many px").tag("every"); Text("without an end, mirrored").tag("mirrored"); Text("without an end, as it is").tag("joined")
                }
                .help("Again and again: with its whole row, when all of it is out of sight. Something as wide as the frame has no end by itself")
                if again?.double != nil { NumField(label: "Again after, px", value: Binding(get: { again?.double ?? 2400 }, set: { o.wrappedValue["again"] = .number(max($0, 4)) })) }
                NumField(label: "Goes by itself, px a second", value: o.num("drives", 0)).help("A bus, a cloud, a boat. More than 0: the way the people go. Less: towards them")
                if again?.string == nil, again != .bool(false) {
                    SliderField(label: "Differs when it comes again", value: o.num("vary", 0), range: 0...1, help: "Smaller, and a little further on: so nobody sees that it is the same one. Not for a thing made of several layers")
                }
            }
            ParentButton()
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
