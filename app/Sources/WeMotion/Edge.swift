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
        params = (o["params"]?.array ?? []).compactMap(\.object).map { p in
            let key = p["key"]?.string ?? "?"
            return .init(key: key, def: p["default"] ?? .null, min: p["min"]?.double, max: p["max"]?.double, help: p["doc"]?.string ?? "",
                         choices: p["choices"]?.array?.compactMap(\.string) ?? [], label: p["label"]?.string ?? key, list: false, points: false)
        }
    }

    /// `edge` of a layer changed to this kind: what both kinds have (the rim, the paper) stays.
    func put(on old: JSONValue?) -> JSONValue {
        var o = old?.object ?? [:]; o["kind"] = .string(name)
        let known = Set(params.map(\.key)), ps = (o["params"]?.object ?? [:]).filter { known.contains($0.key) }
        o["params"] = ps.isEmpty ? nil : .object(ps)
        return .object(o)
    }
}

/// The choice of an edge and its settings, in `d.edge`: of a layer, of all panels, of the pieces of a picture.
struct EdgeFields: View {
    var label = "Edge"
    var none: String? = "none"      // nil: there is always one, it is taken away as a whole
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let kind = d["edge"]?.object?["kind"]?.string ?? "", list = model.catalog.edges, info = list.first { $0.name == kind }
        Picker(label, selection: Binding(get: { kind }, set: { k in d["edge"] = list.first { $0.name == k }?.put(on: d["edge"]) })) {
            if let none { Text(none).tag("") }
            if !kind.isEmpty, info == nil { Text("missing: \(kind)").tag(kind) }
            ForEach(list) { Text($0.title).tag($0.name) }
        }
        .help(info?.doc ?? "What it is made of where it ends. Any edge goes around any shape.")
        if let info {
            let params = $d.obj("edge").obj("params")
            ForEach(info.params, id: \.key) { p in field(p, params) }
            NumField(label: "Seed", value: $d.obj("edge").num("seed", 1)).help("Another number makes it a little differently")
        }
    }

    @ViewBuilder private func field(_ p: EffectInfo.Param, _ params: Binding<Dict>) -> some View {
        if !p.choices.isEmpty {
            Picker(p.label, selection: params.str(p.key, p.def.string ?? p.choices[0])) { ForEach(p.choices, id: \.self) { Text($0).tag($0) } }.help(p.help)
        } else if let c = p.def.string {
            ColorPicker(p.label, selection: params.color(p.key, c), supportsOpacity: false).help(p.help)
        } else {
            SliderField(label: p.label, value: params.num(p.key, p.def.double ?? 0), range: (p.min ?? 0)...(p.max ?? 100), help: p.help)
        }
    }
}

/// The edge of a layer. Around a figure that is found in a clip there is one choice more: what happens when the figure comes nearer.
struct LayerEdgeFields: View {
    @Binding var d: Dict

    private var followsFigure: Bool {
        guard d["type"]?.string == "video", let o = d["outline"]?.object else { return false }
        return (o["mask"]?.string ?? "auto") == "auto"
    }

    var body: some View {
        EdgeFields(none: nil, d: $d)
        if followsFigure {
            let grows = d["edge"]?.object?["grow"] == .bool(true)
            Picker("When the figure grows", selection: Binding(get: { grows }, set: { v in $d.obj("edge").wrappedValue["grow"] = v ? .bool(true) : nil })) {
                Text("edge stays the same").tag(false); Text("edge grows with it").tag(true)
            }
            .help("Stays the same: every frame is cut out anew, with a rim of one width. Grows with it: as if the camera came nearer to one paper cutout, the rim and the snips get larger with the figure. The settings above are for the first frame shown.")
        }
    }
}

/// The shadow a thing throws on what lies below it. What is cut out or has an edge throws one unless told otherwise, a slide never does by itself.
struct ShadowFields: View {
    @Binding var d: Dict

    static func usual(_ d: Dict) -> Bool { d["type"]?.string != "slide" && ["outline", "edge", "pieces"].contains { d[$0] != nil } }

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
