import SwiftUI

// The route of panels (motion/route.py): who is active and when, what the camera shows, what the others do meanwhile.

/// The visits of a page, one after another. A visit begins at its `at`, else when the one before it is over.
struct Route {
    static let page = "page", all = "all"
    var visits: [Dict], stay: Double
    init(_ o: Dict) { visits = (o["route"]?.array ?? []).compactMap(\.object); stay = o["stay"]?.double ?? 4 }

    func length(_ i: Int) -> Double { visits[i]["stay"]?.double ?? stay }
    func start(_ i: Int) -> Double {
        var t = 0.0
        for k in 0...i { t = visits[k]["at"]?.double ?? t; if k < i { t += length(k) } }
        return t
    }
    func index(at t: Double) -> Int? { visits.indices.last { start($0) <= t + 0.001 } }

    /// The panels that are active; `all` stands alone.
    static func active(_ v: Dict) -> [[String]] { v["active"]?.string.map { [[$0]] } ?? (v["active"]?.array ?? []).map(Speaker.way).filter { !$0.isEmpty } }
    static func value(_ ways: [[String]]) -> JSONValue? {
        let v = ways.map { $0.count == 1 ? JSONValue.string($0[0]) : .array($0.map { .string($0) }) }
        return v.isEmpty ? nil : v.count == 1 && ways[0].count == 1 ? v[0] : .array(v)
    }

    /// When an inset that came with visit i may go: it stays while it is active itself, and until it is small again.
    func stays(_ inset: String, _ i: Int, _ change: Double) -> Double? {
        var k = i; let active = { (k: Int) in Self.active(visits[k]).contains([inset]) }
        while k + 1 < visits.count, active(k + 1) { k += 1 }
        return k + 1 < visits.count ? start(k + 1) + (active(k) ? visits[k + 1]["time"]?.double ?? change : 0) : nil
    }

    /// The panels of a visit stand still, all that is in them; what lies over the page goes on (motion/route.py).
    static func stands(_ v: Dict) -> Bool { v["states"]?.object?["active"]?.object?["plays"] == .bool(false) }
    static func stand(_ v: inout Dict, _ on: Bool) {
        var s = v["states"]?.object ?? [:], a = s["active"]?.object ?? [:]; a["plays"] = on ? .bool(false) : nil
        s["active"] = a.isEmpty ? nil : .object(a); v["states"] = s.isEmpty ? nil : .object(s)
    }

    /// What layers call it by: its name, else its panel.
    func name(_ i: Int) -> String? { visits[i]["name"]?.string?.nonEmpty ?? Self.active(visits[i]).last?.last }
    func index(of name: String) -> Int? { visits.indices.first { self.name($0) == name } }
    func title(_ i: Int) -> String { visits[i]["name"]?.string?.nonEmpty ?? Self.active(visits[i]).map { $0.last! }.joined(separator: " + ").nonEmpty ?? "whole page" }

    /// A name that leads to visit i and to no other; it is written down when the panel's own is taken.
    mutating func call(_ i: Int) -> String {
        if let n = name(i), index(of: n) == i { return n }
        let stem = name(i) ?? "Page"; var k = name(i) == nil ? 1 : 2, n = k == 1 ? stem : "\(stem) \(k)"
        while index(of: n) != nil { k += 1; n = "\(stem) \(k)" }
        visits[i]["name"] = .string(n); return n
    }

    static func round(_ v: Double) -> JSONValue { .number((v * 100).rounded() / 100) }
}

extension SceneDoc {
    var route: Route? { props["panels"]?.object.map(Route.init) }

    /// Changes the visits; `f` returns the old number of every one that is left. The layers of a visit stay with it, those of one that
    /// is gone keep the time they had.
    mutating func editRoute(_ f: (inout Route) -> [Int?]) {
        guard let was = route else { return }
        var now = was; let from = f(&now)
        for i in layers.indices {
            guard let n = layers[i].d["visit"]?.string, let k = was.index(of: n) else { continue }
            if let j = from.firstIndex(of: k) { layers[i].d["visit"] = .string(now.call(j)) } else { layers[i].leaveVisit(was.start(k)) }
        }
        var o = props["panels"]?.object ?? [:]; o["route"] = .array(now.visits.map { .object($0) }); props["panels"] = .object(o)
    }

    mutating func setVisit(_ i: Int, _ f: (inout Dict) -> Void) { editRoute { f(&$0.visits[i]); return $0.visits.indices.map { $0 } } }

    mutating func setVisitStart(_ i: Int, _ t: Double) {
        editRoute { r in
            if i == 0 || r.visits[i]["at"] != nil { r.visits[i]["at"] = Route.round(max(t, 0)) } else { r.visits[i - 1]["stay"] = Route.round(max(t - r.start(i - 1), 0)) }
            return r.visits.indices.map { $0 }
        }
    }

    /// The visits after it move along.
    mutating func setVisitStay(_ i: Int, _ s: Double) {
        editRoute { r in r.visits[i]["stay"] = Route.round(max(s, 0)); if i + 1 < r.visits.count { r.visits[i + 1]["at"] = nil }; return r.visits.indices.map { $0 } }
    }

    /// A visit from t on; the ones that are there keep their times.
    mutating func addVisit(at t: Double, _ active: [[String]]) {
        editRoute { r in
            var v: Dict = [:]; v["active"] = Route.value(active); let k = r.visits.indices.first { r.start($0) > t + 0.001 } ?? r.visits.count
            if k < r.visits.count { v["stay"] = Route.round(r.start(k) - t) }
            if k == 0 { v["at"] = Route.round(t) } else { r.visits[k - 1]["stay"] = Route.round(t - r.start(k - 1)) }
            r.visits.insert(v, at: k); return r.visits.indices.map { $0 == k ? nil : $0 < k ? $0 : $0 - 1 }
        }
    }

    /// The ones that are left keep their times.
    mutating func removeVisit(_ i: Int) {
        editRoute { r in
            if i + 1 < r.visits.count { let next = r.start(i + 1); if i == 0 { r.visits[1]["at"] = Route.round(next) } else { r.visits[i - 1]["stay"] = Route.round(next - r.start(i - 1)) } }
            r.visits.remove(at: i); return r.visits.indices.map { $0 < i ? $0 : $0 + 1 }
        }
    }

    /// Ties a layer over the panels to a visit, or frees it; it stays where it is in time.
    mutating func tie(_ layer: Int, to k: Int?) {
        guard var r = route else { return }
        if let n = layers[layer].d["visit"]?.string, let old = r.index(of: n) { layers[layer].leaveVisit(r.start(old)) } else { layers[layer].d["visit"] = nil }
        guard let k, r.visits.indices.contains(k) else { return }
        let n = r.call(k); layers[layer].shift(-r.start(k)); layers[layer].d["visit"] = .string(n)
        var o = props["panels"]?.object ?? [:]; o["route"] = .array(r.visits.map { .object($0) }); props["panels"] = .object(o)
    }

    /// The visit a layer belongs to, on the time of this slide: from its beginning until its layers go.
    func visitSpan(_ d: Dict) -> ClosedRange<Double>? {
        guard let n = d["visit"]?.string, let r = route, let k = r.index(of: n) else { return nil }
        let a = r.start(k), stay = props["panels"]?.object?["bubbles"]?.string == "stay" || k + 1 == r.visits.count
        return a...max(a, stay ? duration : r.start(k + 1))
    }

    /// When the time 0 of a layer is.
    func zero(_ l: Layer) -> Double { visitSpan(l.d)?.lowerBound ?? 0 }
}

extension Layer {
    /// Moves when it comes; when it goes counts from there. What would begin before 0 waits less before it comes in.
    mutating func shift(_ by: Double) {
        let t = (d["start"]?.double ?? 0) + by
        d["start"] = t > 0.0005 ? Route.round(t) : nil
        guard t < -0.0005 else { return }
        if var a = d["in"]?.object, let w = a["delay"]?.double { a["delay"] = Route.round(max(w + t, 0)); d["in"] = .object(a) }
        if var o = d["out"]?.object, let at = o["at"]?.double { o["at"] = Route.round(max(at + t, 0)); d["out"] = .object(o) }
    }
    mutating func leaveVisit(_ zero: Double) { d["visit"] = nil; shift(zero) }
}

/// The part of Panels that makes them live: the route, what the panels that are not active do, and the camera.
struct RouteFields: View {
    @Binding var o: Dict            // the settings of the behaviour
    let doc: SceneDoc               // the slide with the panels
    let now: Double                 // the playhead, in the slide's own time
    let change: ((inout SceneDoc) -> Void) -> Void
    @EnvironmentObject var model: AppModel

    /// The panels, and those in a row of panels.
    static func targets(_ doc: SceneDoc) -> [String] {
        doc.layers.filter(doc.isPanel).flatMap { l -> [String] in let i = doc.opened(l); return [l.title] + (i.props["panels"] != nil ? targets(i) : []) }
    }

    /// All of "How it lives" set at once; each setting can be changed after that.
    static let sets: [(String, String, (inout Dict) -> Void)] = [
        ("Comic", "Only the active panel lives, the camera goes to it", { o in
            o["states"] = nil; o["clip_end"] = nil; o["bubbles"] = nil; o["begin"] = nil; var c = o["camera"]?.object ?? [:]; c["follow"] = nil; o["camera"] = .object(c) }),
        ("Living Collage", "All of them play and are bright, the whole page is seen", { o in
            o["states"] = .object(["inactive": .object(["plays": .bool(true), "bright": .number(1)])]); o["clip_end"] = .string("loop"); o["bubbles"] = nil; o["begin"] = nil
            var c = o["camera"]?.object ?? [:]; c["follow"] = .bool(false); o["camera"] = .object(c) }),
    ]

    @ViewBuilder static var neighbors: some View { Text("get smaller").tag("shrink"); Text("leave").tag("leave"); Text("lie under it").tag("under") }
    static let aboutNeighbors = "Get smaller: the dividers move, all frames stay whole. Leave: they keep their size and move out, the edge of the page cuts them. Under: nothing moves"

    var body: some View {
        let route = Route(o), names = Self.targets(doc), insets = doc.layers.filter(\.isInset).map(\.title), c = $o.obj("camera"), idle = state("inactive"), active = state("active")
        if route.visits.isEmpty { Text("Without a route all the panels play. With one only the active panel does, and the camera goes to it: a comic, or a living collage.").font(.caption).foregroundStyle(.secondary) }
        ForEach(route.visits.indices, id: \.self) { i in visit(i, route, names, insets) }
        Button("Add a Visit at the Playhead") {
            let last = route.index(at: now).flatMap { Route.active(route.visits[$0]).last?.last }, k = last.flatMap { names.firstIndex(of: $0) }
            change { $0.addVisit(at: now, k.map { names[safe: $0 + 1].map { [[$0]] } ?? [] } ?? names.first.map { [[$0]] } ?? []) }
        }
        .help("From this moment on another panel is active. The same panel can be visited again")
        Button("Add an Inset at the Playhead") { change { $0.addInset(at: now) } }
            .help("A window over the page that shows another panel, or a slide of its own: a face in a circle, a thought, a magnifying glass")
        if !route.visits.isEmpty { alive(idle, active, c) }
    }

    /// What the panels, their clips and the camera do on the way.
    @ViewBuilder private func alive(_ idle: Binding<Dict>, _ active: Binding<Dict>, _ c: Binding<Dict>) -> some View {
        PartTitle("How it lives")
        Menu("Ready Sets") { ForEach(Self.sets, id: \.0) { s in Button("\(s.0): \(s.1)") { var d = o; s.2(&d); o = d } } }
        Toggle("Clips stand still while not active", isOn: Binding(get: { idle.wrappedValue["plays"] != .bool(true) }, set: { idle.wrappedValue["plays"] = $0 ? nil : .bool(true) }))
            .help("Everything in a panel stands still until it is active, and goes on from there")
        SliderField(label: "Brightness while not active", value: idle.num("bright", 0.55), range: 0...1, help: "1: as it is")
        OpenFields(states: $o.obj("states"), page: true)
        Picker("A clip that is over", selection: $o.str("clip_end", "hold")) { Text("holds its last frame").tag("hold"); Text("starts again").tag("loop"); Text("plays back and forth").tag("bounce") }
            .help("Unless the clip says something else itself")
        Picker("A panel that is active again", selection: $o.str("begin", "continue")) { Text("goes on where it stopped").tag("continue"); Text("starts again").tag("start") }
        Picker("Bubbles of a panel that is left", selection: $o.str("bubbles", "close")) { Text("go back into the mouth").tag("close"); Text("stay").tag("stay") }
        Picker("Camera", selection: Binding(get: { c.wrappedValue["follow"] != .bool(false) }, set: { c.wrappedValue["follow"] = $0 ? nil : .bool(false) })) {
            Text("goes to what is active").tag(true); Text("shows the whole page").tag(false)
        }
        Toggle("Frame stays on the screen", isOn: Binding(get: { active.wrappedValue["frame"] != .string("own") }, set: { active.wrappedValue["frame"] = $0 ? nil : .string("own") }))
            .help("The sides of the active panel that would be cut off move in. Its picture stays where it is")
        PartTitle("Neighbors and moves")
        Picker("Neighbors of an open frame", selection: $o.str("neighbors", "shrink")) { Self.neighbors }
            .help(Self.aboutNeighbors)
        NumField(label: "Pictures get at most, × their pixels", value: $o.num("enlarge", 2)).help("How far a frame opens and how close the camera comes depends on what is in the frame: a small clip would get blurred, a large picture may fill the screen. 0: no limit")
        NumField(label: "A move takes, s", value: c.num("time", 0.9))
        SliderField(label: "Room around a panel", value: c.num("room", 0.03), range: 0...0.5, help: "How much of its neighbours is seen")
    }

    private func state(_ k: String) -> Binding<Dict> {
        let all = $o.obj("states")
        return Binding(get: { all.wrappedValue[k]?.object ?? [:] }, set: { v in var s = all.wrappedValue; s[k] = v.isEmpty ? nil : .object(v); if s.isEmpty { o["states"] = nil } else { all.wrappedValue = s } })
    }

    @ViewBuilder private func visit(_ i: Int, _ route: Route, _ names: [String], _ insets: [String]) -> some View {
        let v = Binding<Dict>(get: { route.visits[i] }, set: { n in change { $0.setVisit(i) { $0 = n } } }), ways = Route.active(route.visits[i]), all = ways == [[Route.all]]
        DisclosureGroup {
            TextField("Name", text: Binding(get: { v.wrappedValue["name"]?.string ?? "" }, set: { v.wrappedValue["name"] = $0.isEmpty ? nil : .string($0) }), prompt: Text(route.title(i)))
            NumField(label: "Stays, s", value: Binding(get: { i + 1 < route.visits.count ? route.start(i + 1) - route.start(i) : route.length(i) }, set: { s in change { $0.setVisitStay(i, s) } }))
                .help("The visits after it, and their bubbles, move along")
            NumField(label: "Gets there in, s", value: v.num("time", o["camera"]?.object?["time"]?.double ?? 0.9))
            Picker("Camera shows", selection: Binding(get: { v.wrappedValue["camera"].map { Speaker.way($0).joined(separator: " + ") } ?? "" }, set: { v.wrappedValue["camera"] = $0.isEmpty ? nil : .string($0) })) {
                Text("what is active").tag(""); Text("whole page").tag(Route.page); ForEach(names + insets, id: \.self) { Text($0).tag($0) }
                if let s = v.wrappedValue["camera"].map({ Speaker.way($0).joined(separator: " + ") }), s != Route.page, !(names + insets).contains(s) { Text(s).tag(s) }
            }
            if !ways.isEmpty {
                Toggle("Stands still", isOn: Binding(get: { Route.stands(v.wrappedValue) }, set: { on in var d = v.wrappedValue; Route.stand(&d, on); v.wrappedValue = d }))
                    .help("A freeze frame: the panel stops where it is, time to read bubbles. Visit the same panel again after it, and it goes on")
                Picker("Neighbors", selection: Binding(get: { v.wrappedValue["neighbors"]?.string ?? "" }, set: { v.wrappedValue["neighbors"] = $0.isEmpty ? nil : .string($0) })) { Text("as for all").tag(""); Self.neighbors }.help(Self.aboutNeighbors)
                if let f = model.catalog.frames.first(where: { $0.name == FrameInfo.edge(o["edge"])["extends"]?.string }), !f.views.isEmpty {
                    EdgeFields.view("Frame while active", f, "", Binding(get: { v.wrappedValue["states"]?.object?["active"]?.object?["view"]?.string }, set: { n in
                        var s = v.wrappedValue["states"]?.object ?? [:], a = s["active"]?.object ?? [:]; a["view"] = n.map { .string($0) }
                        s["active"] = a.isEmpty ? nil : .object(a); v.wrappedValue["states"] = s.isEmpty ? nil : .object(s)
                    }))
                }
                let b = v.wrappedValue["begin"], kind = b == nil ? "" : b?.string == "start" || b?.string == "continue" ? b!.string! : "at"
                Picker("Its picture", selection: Binding(get: { kind }, set: { v.wrappedValue["begin"] = $0.isEmpty ? nil : $0 == "at" ? .number(0) : .string($0) })) {
                    Text("as for all").tag(""); Text("goes on where it stopped").tag("continue"); Text("starts again").tag("start"); Text("goes on from").tag("at")
                }
                if kind == "at" {
                    TextField("Second or marker", text: Binding(get: { b?.string ?? b?.double.map { $0.formatted(.number.grouping(.never)) } ?? "" }, set: { v.wrappedValue["begin"] = Double($0).map { .number($0) } ?? .string($0) }))
                        .help("Of the panel's own time, or the name of a marker in it. This is how another clip plays when you come back")
                }
            }
            if ways.count == 1, !all {
                SliderField(label: "How close", value: v.num("close", o["camera"]?.object?["close"]?.double ?? 0.4), range: 0...1, help: "0: the whole panel is seen. 1: it fills the frame")
                NumField(label: "Looks at, % from the left", value: focus(v, 0)); NumField(label: "Looks at, % from the top", value: focus(v, 1))
            }
            Button("Remove the Visit") { change { $0.removeVisit(i) } }
        } label: {
            HStack {
                Menu(route.title(i)) {
                    let pick = { (n: String, panel: Bool) in
                        Toggle(n, isOn: Binding(get: { all && panel || ways.contains { $0.last == n } }, set: { on in
                            var w = all ? names.map { [$0] } : ways; w.removeAll { $0.last == n }; if on { w.append([n]) }; v.wrappedValue["active"] = Route.value(w)
                        }))
                    }
                    ForEach(names, id: \.self) { pick($0, true) }
                    if !insets.isEmpty { Section("Insets, they grow over the page") { ForEach(insets, id: \.self) { pick($0, false) } } }
                    Divider(); Button("All of Them") { v.wrappedValue["active"] = .string(Route.all) }; Button("Nobody, the Whole Page") { v.wrappedValue["active"] = nil }
                }
                .help("Who is active. It can be several at once, open frames share the page then")
                TextField("", value: Binding(get: { route.start(i) }, set: { t in change { $0.setVisitStart(i, t) } }), format: .number.precision(.fractionLength(0...2)))
                    .multilineTextAlignment(.trailing).frame(width: 60); Text("s").foregroundStyle(.secondary)
            }
        }
    }

    private func focus(_ s: Binding<Dict>, _ k: Int) -> Binding<Double> {
        let f = s.item("focus", k, [0.5, 0.3]); return Binding(get: { (f.wrappedValue * 100).rounded() }, set: { f.wrappedValue = $0.clamped(0, 100) / 100 })
    }
}

extension AppModel {
    /// The open slide has panels with a route, or is a row of such a page.
    var onRoute: Bool {
        for level in upwards { if level.doc.hasRoute { return true }; if !level.doc.hasPanels { return false } }
        return false
    }
}

/// The frame of a panel in its states: how far it opens, and which part of its picture is seen before that (motion/window.py).
/// For all panels of a page, or for one of them: then what is not set comes from the page.
struct OpenFields: View {
    @Binding var states: Dict
    var page = false

    var body: some View {
        let a = one("active"), i = one("inactive"), open = a.wrappedValue["open"]?.double
        Picker(page ? "The active frame" : "When it is active", selection: Binding(get: { open == nil ? "" : open == 0 ? "no" : a.wrappedValue["opens_to"]?.string ?? "picture" }, set: { v in
            a.wrappedValue["opens_to"] = v == "page" || v == "picture" && !page ? .string(v) : nil; a.wrappedValue["open"] = v.isEmpty ? nil : .number(v == "no" ? 0 : open.map { $0 == 0 ? 1 : $0 } ?? 1)
        })) {
            Text(page ? "stays as large as it is" : "as set for the page").tag(""); if !page || open == 0 { Text("stays as large as it is").tag("no") }
            Text("opens until its picture is seen").tag("picture"); Text("opens over the page").tag("page")
        }
        .help("Its neighbors get smaller while it is open, leave, or lie under it: a setting of the page")
        if let open, open > 0 { SliderField(label: "How far it opens", value: a.num("open", 1), range: 0.05...1, help: "1: as far as its picture lets it") }
        NumField(label: "Closer while not active, ×", value: Binding(get: { i.wrappedValue["zoom"]?.double ?? 1 }, set: { i.wrappedValue["zoom"] = $0 <= 1 && page ? nil : .number($0.clamped(1, 8)) }))
            .help("Only a part of the picture is seen until the panel is active: feet first, then the whole dance")
        if !page {
            if i.wrappedValue["zoom"] != nil || i.wrappedValue["focus"] != nil { look(i, "Then seen: left to right, %", 0); look(i, "Then seen: top to bottom, %", 1) }
            if i.wrappedValue["bright"] != nil { SliderField(label: "Brightness while not active", value: i.num("bright", 0.55), range: 0...1) }
            Toggle("Its own brightness", isOn: i.has("bright") { .number(0.55) }).help("How bright this panel is while another one is active. Off: as set for the page")
        }
    }

    private func one(_ k: String) -> Binding<Dict> {
        Binding(get: { states[k]?.object ?? [:] }, set: { states[k] = $0.isEmpty ? nil : .object($0) })
    }
    private func look(_ s: Binding<Dict>, _ label: String, _ k: Int) -> some View {
        let f = s.item("focus", k, [0.5, 0.5]); return NumField(label: label, value: Binding(get: { (f.wrappedValue * 100).rounded() }, set: { f.wrappedValue = $0.clamped(0, 100) / 100 }))
    }
}

/// Which visit a layer over the panels belongs to.
struct VisitPicker: View {
    let id: Layer.ID
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let r = model.scene.route, !r.visits.isEmpty, let i = model.scene.layers.firstIndex(where: { $0.id == id }), !model.scene.isPanel(model.scene.layers[i]) {
            let n = model.scene.layers[i].d["visit"]?.string
            Picker("Belongs to the visit", selection: Binding(get: { n.flatMap(r.index) ?? -1 }, set: { k in model.scene.tie(i, to: k < 0 ? nil : k) })) {
                Text("none").tag(-1); ForEach(r.visits.indices, id: \.self) { Text("\($0 + 1). \(r.title($0))").tag($0) }
            }
            .help("It moves along when the visit moves, and goes when the visit is over")
        }
    }
}
