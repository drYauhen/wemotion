import SwiftUI

// MARK: - The look of a thing: which edge it has (motion/edges) and the shadow it throws
// The list of edges and their settings come from the engine: a new edge is here by itself.

struct EdgeInfo: Identifiable {
    var id: String { name }
    let name, title, doc: String
    let params: [EffectInfo.Param]

    init?(_ o: Dict) {
        guard let n = o["name"]?.string else { return nil }
        name = n; title = o["title"]?.string ?? n; doc = o["doc"]?.string ?? ""
        params = (o["params"]?.array ?? []).compactMap(\.object).map { .init($0["key"]?.string ?? "?", $0) }
    }

    /// `edge` of a layer changed to this kind: what both kinds have (the rim, the paper) stays.
    func put(on old: JSONValue?) -> JSONValue {
        var o = old?.object ?? [:]; for k in ["extends", "view", "views", "roles", "shadow"] { o[k] = nil }; o["kind"] = .string(name)
        let known = Set(params.map(\.key)), ps = (o["params"]?.object ?? [:]).filter { known.contains($0.key) }
        o["params"] = ps.isEmpty ? nil : .object(ps)
        return .object(o)
    }
}

/// A frame of the library: an edge with several views (motion/frames.py). A project names it, it has no copy.
struct FrameInfo: Identifiable, Equatable {
    var id: String { name }
    let name, about, kind: String
    let archived: Bool
    let params: Dict, roles: Dict
    let views: [(name: String, about: String)]
    static func == (a: Self, b: Self) -> Bool { a.name == b.name && a.archived == b.archived }

    static func parse(_ v: JSONValue?) -> [FrameInfo] {
        (v?.array ?? []).compactMap(\.object).map { o in
            .init(name: o["name"]?.string ?? "?", about: o["about"]?.string ?? "", kind: o["kind"]?.string ?? "", archived: o["archived"] == .bool(true), params: o["params"]?.object ?? [:],
                  roles: o["roles"]?.object ?? [:], views: (o["views"]?.array ?? []).compactMap(\.object).map { ($0["name"]?.string ?? "?", $0["about"]?.string ?? "") })
        }
    }
    /// Those in a list: the archived ones only when asked for, or when it is the one in use.
    static func shown(_ all: [FrameInfo], archived: Bool, used: String?) -> [FrameInfo] { all.filter { archived || !$0.archived || $0.name == used } }

    /// `edge` of a project, which may be just the name of a frame.
    static func edge(_ v: JSONValue?) -> Dict { v?.string.map { ["extends": .string($0)] } ?? v?.object ?? [:] }
    var title: String { archived ? "\(name) (Archive)" : name }

    /// The view meant for a state by the frame itself.
    func advice(_ state: String) -> String? { (roles[state] ?? (["active", "rest", "moving"].contains(state) ? nil : roles["inactive"]))?.string }
}

extension AppModel {
    func saveFrame(_ name: String, _ edge: Dict) async -> Bool { await frames(["cmd": "save_frame", "name": name, "edge": JSONValue.object(edge).any]) }
    func archiveFrame(_ name: String, _ on: Bool) async { _ = await frames(["cmd": "archive_frame", "name": name, "on": on]) }
    private func frames(_ ask: [String: Any]) async -> Bool {
        do { catalog.frames = FrameInfo.parse(JSONValue(any: try await server.call(ask)["frames"])); return true } catch { alert("Couldn't change the library of frames", error.localizedDescription); return false }
    }
}

/// The choice of an edge and its settings, in `d.edge`: of a layer, of all panels, of the pieces of a picture.
struct EdgeFields: View {
    var label = "Edge"
    var none: String? = "none"      // nil: there is always one, it is taken away as a whole
    var bare = false                // it can be told to have none, where it would get one: a panel, a page
    var states = false              // it stands on a page: its views go with the states of the panels
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @AppStorage("showArchivedFrames") private var archived = false

    private var edge: Binding<Dict> { Binding(get: { FrameInfo.edge(d["edge"]) }, set: { d["edge"] = .object($0) }) }

    var body: some View {
        let used = edge.wrappedValue["extends"]?.string, frame = model.catalog.frames.first { $0.name == used }, frames = FrameInfo.shown(model.catalog.frames, archived: archived, used: used)
        let kind = edge.wrappedValue["kind"]?.string ?? frame?.kind ?? "", list = model.catalog.edges, info = list.first { $0.name == kind }, now = used.map { "frame " + $0 } ?? kind
        Picker(label, selection: Binding(get: { now }, set: { k in
            if k == "none" { d["edge"] = .object(["kind": .string("none")]) } else if k.hasPrefix("frame ") { d["edge"] = .object(["extends": .string(String(k.dropFirst(6)))]) }
            else { d["edge"] = list.first { $0.name == k }?.put(on: .object(edge.wrappedValue)) }
        })) {
            if let none { Text(none).tag("") }
            if bare || now == "none" { Text("no edge at all").tag("none") }
            if used == nil ? !["", "none"].contains(kind) && info == nil : frame == nil { Text("missing: \(used ?? kind)").tag(now) }
            ForEach(list) { Text($0.title).tag($0.name) }
            if !frames.isEmpty { Section("Frames of the library") { ForEach(frames) { Text($0.title).tag("frame " + $0.name) } } }
        }
        .help(frame?.about ?? info?.doc ?? "What it is made of where it ends. Any edge goes around any shape.")
        if let info {
            if let frame { views(frame) }
            let params = edge.obj("params")
            let usual = frame?.params ?? [:]
            ForEach(info.params.filter { $0.matters(usual.merging(params.wrappedValue) { $1 }, info.params) }, id: \.key) { p in SettingField(p: p, params: params, def: usual[p.key] ?? p.def) }
            NumField(label: "Seed", value: edge.num("seed", 1)).help("Another number makes it a little differently")
        }
        Menu("Library of Frames") {
            if info != nil {
                Button("Save as a Frame…") {
                    guard let n = model.askName("Save as a Frame", "Save", frame.map { $0.name + " 2" } ?? "") else { return }
                    if model.catalog.frames.contains(where: { $0.name == n }) { return model.alert("There is a frame “\(n)” already", "Choose another name. Projects that use the old one stay as they are.") }
                    let e = edge.wrappedValue; Task { if await model.saveFrame(n, e) { d["edge"] = .object(["extends": .string(n)]) } }
                }
            }
            if let frame { Button(frame.archived ? "Take “\(frame.name)” out of the Archive" : "Archive “\(frame.name)”") { Task { await model.archiveFrame(frame.name, !frame.archived) } } }
            Toggle("Show Archived", isOn: $archived)
        }
        .help("Projects use a frame by its name: when it changes, it changes in all of them. An archived one is only left out of the lists")
    }

    /// Which view when. Without a choice the frame says it itself.
    @ViewBuilder private func views(_ f: FrameInfo) -> some View {
        if !f.about.isEmpty { Text(f.about).font(.caption).foregroundStyle(.secondary) }
        if !f.views.isEmpty {
            if states {
                let own = edge.obj("roles")
                ForEach([("active", "While active"), ("inactive", "While another one is active"), ("rest", "While nobody is active"), ("moving", "On the way")], id: \.0) { s in
                    Self.view(s.1, f, f.advice(s.0) ?? "", Binding(get: { own.wrappedValue[s.0]?.string }, set: { v in
                        var r = own.wrappedValue; r[s.0] = v.map { .string($0) }; if r.isEmpty { edge.wrappedValue["roles"] = nil } else { own.wrappedValue = r }
                    }))
                }
            } else { Self.view("View", f, "", Binding(get: { edge.wrappedValue["view"]?.string }, set: { edge.wrappedValue["view"] = $0.map { .string($0) } })) }
        }
    }

    static func view(_ label: String, _ f: FrameInfo, _ usual: String, _ v: Binding<String?>) -> some View {
        Picker(label, selection: Binding(get: { v.wrappedValue ?? "" }, set: { v.wrappedValue = $0.isEmpty ? nil : $0 })) {
            Text(usual.isEmpty ? "as it is" : "as meant: \(usual)").tag("")
            ForEach(f.views, id: \.name) { x in Text(x.name).tag(x.name) }
            if let n = v.wrappedValue, !f.views.contains(where: { $0.name == n }) { Text("missing: \(n)").tag(n) }
        }
        .help(f.views.map { "\($0.name): \($0.about)" }.joined(separator: "\n"))
    }
}

/// One setting of an edge or of a transition, drawn as what it is.
struct SettingField: View {
    let p: EffectInfo.Param
    @Binding var params: Dict
    let def: JSONValue

    var body: some View {
        if !p.choices.isEmpty {
            Picker(p.label, selection: $params.str(p.key, def.string ?? p.choices[0])) { ForEach(p.choices, id: \.self) { Text($0).tag($0) } }.help(p.help)
        } else if p.key == "fill" {
            FillingFields(label: p.label, usual: def.string ?? "blossom", text: $params.str(p.key, def.string ?? "blossom"))
        } else if p.kind == "colors" {
            BandColorsField(p: p, params: $params, usual: def.string ?? "")
        } else if let c = def.string {
            ColorPicker(p.label, selection: $params.color(p.key, c), supportsOpacity: false).help(p.help)
        } else {
            SliderField(label: p.label, value: $params.num(p.key, def.double ?? 0), range: (p.min ?? 0)...(p.max ?? 100), help: p.help)
        }
    }
}

/// The edge of a layer. Only a panel on a page has states. Around a figure that is found in a clip there is one choice more: what happens when the figure comes nearer.
struct LayerEdgeFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    private var followsFigure: Bool {
        guard d["type"]?.string == "video", let o = d["outline"]?.object else { return false }
        return (o["mask"]?.string ?? "auto") == "auto"
    }

    private func set(_ key: String, _ v: JSONValue?) { var e = FrameInfo.edge(d["edge"]); e[key] = v; d["edge"] = .object(e) }

    var body: some View {
        EdgeFields(none: nil, bare: true, states: d["type"]?.string == "slide" && model.inLivingFrame, d: $d)
        if followsFigure {
            let hold = FrameInfo.edge(d["edge"])["hold"], held = hold != nil && hold != .bool(false)
            Picker("When the figure moves", selection: Binding(get: { held }, set: { v in set("hold", v ? .bool(true) : nil) })) {
                Text("cut anew in every frame").tag(false); Text("cut stays while it fits").tag(true)
            }
            .help("Cut anew: the edge follows every movement. Stays: the figure moves inside the paper, and a new cut is made only when it would leave it. The white rim says how much room it has: narrow = close to the figure and changes often, wide = rough, easy and rare.")
            if held {
                SliderField(label: "One cut stays at least, s", value: Binding(get: { hold?.double ?? 0.125 }, set: { set("hold", .number($0)) }), range: 0.04...2,
                            help: "However fast the figure is, the cut is not changed more often than this. It is always large enough for all that the figure does meanwhile")
            }
            Picker("When the figure grows", selection: Binding(get: { FrameInfo.edge(d["edge"])["grow"] == .bool(true) }, set: { v in set("grow", v ? .bool(true) : nil) })) {
                Text("edge stays the same").tag(false); Text("edge grows with it").tag(true)
            }
            .help("Stays the same: every frame is cut out anew, with a rim of one width. Grows with it: as if the camera came nearer to one paper cutout, the rim and the snips get larger with the figure. The settings above are for the first frame shown.")
        }
    }
}

/// The shadow a thing throws on what lies below it. What is cut out or has an edge throws one unless told otherwise, a slide never does by itself.
struct ShadowFields: View {
    @Binding var d: Dict

    static func usual(_ d: Dict) -> Bool { d["type"]?.string != "slide" && !Bands.live(d) && ["outline", "edge", "pieces"].contains { d[$0] != nil && d[$0]?.object?["kind"] != .string("none") } }

    var body: some View {
        let o = $d.obj("ground_shadow")
        Picker("On the ground", selection: o.str("after", "keep")) {
            Text("stays, thin").tag("keep"); Text("fades out after landing").tag("fade")
        }
        .help("Soft and far away while the thing is in the air, thin when it lies on the picture. The paper_fall animation sets the height.")
        SliderField(label: "Darkness", value: o.num("rest", 0.4), range: 0...1)
        SliderField(label: "In the air", value: o.num("air", 0.46), range: 0...1)
        SliderField(label: "Distance", value: o.num("distance", 1), range: 0...3)
        SliderField(label: "Softness", value: o.num("softness", 1), range: 0.2...3)
    }
}
