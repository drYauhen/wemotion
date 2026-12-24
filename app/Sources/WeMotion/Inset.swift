import SwiftUI

// Insets (motion/inset.py): a slide seen through a window of its own that lies over the page. It shows a panel, or the layers it has itself.

extension Layer {
    var isInset: Bool { isSlide && d["inset"]?.object != nil }
    /// The names that lead to the panel it shows; empty: its own layers.
    var shown: [String] { isInset ? Speaker.way(d["inset"]?.object?["of"]) : [] }
}

extension SceneDoc {
    /// When the visit begins that a slide belongs to.
    func visitStart(_ l: Layer) -> Double { l.d["visit"]?.string.flatMap { n in route.flatMap { r in r.index(of: n).map(r.start) } } ?? 0 }

    /// How long a slide is there. An inset of a visit that says nothing stays until the visit is over.
    func length(_ l: Layer) -> Double {
        guard l.isInset, l.d["duration"] == nil, let v = visitSpan(l.d) else { return l.slideDuration }
        let r = route!, end = r.stays(l.title, r.index(of: l.d["visit"]!.string!)!, props["living_frame"]?.object?["camera"]?.object?["time"]?.double ?? 0.9)
        return max(min(end ?? duration, duration) - v.lowerBound - (l.d["start"]?.double ?? 0), 0.1)
    }

    /// The panels an inset can show, those in rows of panels, too.
    var showable: [[String]] {
        layers.filter { $0.isSlide && !$0.isInset }.flatMap { l -> [[String]] in let i = opened(l); return i.props["panels"] != nil ? i.showable.map { [l.title] + $0 } : [[l.title]] }
    }

    /// A circle at t with a panel in it that is not active then; it goes with the visit.
    mutating func addInset(at t: Double) {
        let k = route?.index(at: t), busy = k.map { Route.active(route!.visits[$0]).compactMap(\.last) } ?? [], n = layers.filter(\.isInset).count, side = (min(width, height) * 0.3).rounded()
        var l = Layer.slide(n == 0 ? "Inset" : "Inset \(n + 1)", duration: 3), o: Dict = ["size": .array([.number(side), .number(side)])]
        if let w = showable.first(where: { !busy.contains($0.last!) }) ?? showable.first { o["of"] = Route.value([w]) }
        l.d["inset"] = .object(o); l.d["position"] = .array([.number((width / 2).rounded()), .number((height / 3).rounded())])
        l.d["in"] = .object(["preset": .string("pop"), "duration": .number(0.35)]); l.setStart(t); layers.append(l)
        if k != nil { tie(layers.count - 1, to: k); layers[layers.count - 1].d["duration"] = nil }
    }
}

/// The form of a frame (motion/form.py).
struct FormPicker: View {
    let label: String
    var none: String?
    @Binding var form: String
    @EnvironmentObject var model: AppModel
    @ObservedObject private var library = ShapeCatalog.shared

    static let forms = [("circle", "a circle"), ("box", "a box"), ("cloud", "a cloud"), ("burst", "a burst")]

    var body: some View {
        Picker(label, selection: $form) {
            if let none { Text(none).tag("") }
            ForEach(Self.forms, id: \.0) { Text($0.1).tag($0.0) }
            let more = Set(library.shapes.map(\.name) + [form].filter { !$0.isEmpty }).subtracting(Self.forms.map(\.0)).sorted()
            if !more.isEmpty { Divider(); ForEach(more, id: \.self) { Text($0).tag($0) } }
        }
        .help("The figures below the line are those of your library, the same as in the way in “Shapes”")
        .onAppear { library.load(model) }
    }
}

struct InsetFields: View {
    let id: Layer.ID?
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let o = $d.obj("inset"), of = Speaker.way(o.wrappedValue["of"]), all = model.scene.showable, way = all.first { $0 == of || of.count == 1 && $0.last == of[0] } ?? of
        let own = of.isEmpty || o.wrappedValue["clock"]?.string == "own"
        Picker("Shows", selection: Binding(get: { way }, set: { o.wrappedValue["of"] = Route.value([$0].filter { !$0.isEmpty }) })) {
            Text("its own layers").tag([String]())
            if !way.isEmpty, !all.contains(way) { Text("“\(way.joined(separator: " > "))”, not here").tag(way) }
            ForEach(all, id: \.self) { Text($0.joined(separator: " > ")).tag($0) }
        }
        .help("One panel can be seen in several places at once")
        FormPicker(label: "Form", form: o.str("shape", "circle"))
        NumField(label: "Width, px", value: o.item("size", 0, [320, 320])); NumField(label: "Height, px", value: o.item("size", 1, [320, 320]))
        NumField(label: "Closer, ×", value: Binding(get: { max(d["scale"]?.double ?? 1, 1) }, set: { d["scale"] = $0 <= 1 ? nil : .number($0) })).help("More than 1: a magnifying glass")
        focus("Seen part: left to right, %", 0); focus("Seen part: top to bottom, %", 1)
        if let id { VisitPicker(id: id) }
        if model.inLivingFrame { grows }
        if !of.isEmpty {
            Picker("Its time", selection: o.str("clock", "scene")) { Text("that of the panel").tag("scene"); Text("its own").tag("own") }
                .help("That of the panel: both show the same moment, and the panel goes on while the inset is there. Its own: the panel stands still, the inset plays by itself")
        }
        if own {
            Toggle("Plays", isOn: Binding(get: { o.wrappedValue["plays"] != .bool(false) }, set: { o.wrappedValue["plays"] = $0 ? nil : .bool(false) })).help("Off: one still moment")
            TextField("Begins at, s or a marker", text: Binding(get: { let b = o.wrappedValue["begin"]; return b?.string.map { $0 == "start" ? "" : $0 } ?? b?.double.map { $0.formatted(.number.grouping(.never)) } ?? "" },
                                                              set: { o.wrappedValue["begin"] = $0.isEmpty ? nil : Double($0).map { .number($0) } ?? .string($0) }), prompt: Text("its beginning"))
        }
        Picker("A clip that is over", selection: o.str("clip_end", "")) { Text("as on the page").tag(""); Text("holds its last frame").tag("hold"); Text("starts again").tag("loop"); Text("plays back and forth").tag("bounce") }
        tail(o)
    }

    /// What it does in a visit where it is active itself.
    private var grows: some View {
        let a = $d.obj("states").obj("active"), open = a.wrappedValue["open"]?.double
        return Picker("When a visit makes it active", selection: Binding(get: { open == 0 ? "no" : a.wrappedValue["opens_to"]?.string ?? "picture" }, set: { v in
            var s = a.wrappedValue; s["open"] = v == "no" ? .number(0) : nil; s["opens_to"] = v == "page" ? .string(v) : nil
            var all = d["states"]?.object ?? [:]; all["active"] = s.isEmpty ? nil : .object(s); d["states"] = all.isEmpty ? nil : .object(all)
        })) { Text("grows until its picture is seen").tag("picture"); Text("grows over the page").tag("page"); Text("stays as it is").tag("no") }
            .help("Choose it in the menu of a visit in the route. It gets a straight frame as it grows, and goes back when the visit is over")
    }

    /// Small clouds that lead to the one who thinks it.
    @ViewBuilder private func tail(_ o: Binding<Dict>) -> some View {
        let all = Speaker.all(in: model.scene).filter { $0.way.first != Layer(d: d).title }, t = o.obj("tail"), to = Speaker.way(t.wrappedValue["to"]), who = all.first { $0.way == to || to.count == 1 && $0.way.last == to[0] }
        Picker("Somebody thinks it", selection: Binding(get: { who?.id ?? to.joined(separator: " > ") }, set: { n in
            guard let s = all.first(where: { $0.id == n }) else { o.wrappedValue["tail"] = nil; return }
            t.wrappedValue["to"] = s.value; t.wrappedValue["point"] = .string(s.points.first { $0.hasPrefix("mouth") } ?? "top")
        })) {
            Text("nobody").tag("")
            if who == nil, !to.isEmpty { Text("“\(to.joined(separator: " > "))”, not here").tag(to.joined(separator: " > ")) }
            ForEach(all) { Text($0.id).tag($0.id) }
        }
        .help("Small clouds lead from the inset to them")
        if let who { Picker("At their", selection: t.str("point", "top")) { ForEach(who.points + FigurePoints.sides, id: \.self) { Text($0).tag($0) } } }
    }

    private func focus(_ label: String, _ i: Int) -> some View {
        let f = $d.item("focus", i, [0.5, 0.5]); return NumField(label: label, value: Binding(get: { (f.wrappedValue * 100).rounded() }, set: { f.wrappedValue = $0.clamped(0, 100) / 100 }))
    }
}
