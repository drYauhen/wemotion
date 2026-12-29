import SwiftUI

// Roles and styles (motion/restyle.py). A role is a label on a layer, what it is for in the picture: background, floor, figure, word...
// A style says how each role looks. Changing it writes the settings into the layers, nothing stays linked: what was changed by hand since
// the last style stays as it is, unless the person wants all of it anew.

struct StyleInfo: Identifiable, Equatable {
    var id: String { name }
    let name: String, about: String
    static let plain = "Plain"
    static func parse(_ v: JSONValue?) -> [StyleInfo] { (v?.array ?? []).compactMap(\.object).map { StyleInfo(name: $0["name"]?.string ?? "?", about: $0["about"]?.string ?? "") } }
}

extension SceneDoc {
    /// How many things in it have a role, at every depth.
    func roles(in l: Layer? = nil, _ seen: Set<String> = []) -> Int {
        guard let l else { return layers.reduce(0) { $0 + roles(in: $1, seen) } }
        var n = l.d["role"]?.string == nil ? 0 : 1, seen = seen
        guard l.isSlide else { return n }
        if let u = l.use { guard seen.insert(u).inserted else { return 0 } }
        let inside = opened(l); for x in inside.layers { n += inside.roles(in: x, seen) }
        return n
    }
}

struct StyleNews: Equatable { let style: String, kept: [String] }      // what stayed because it was changed by hand

extension AppModel {
    /// The style that was given last to a slide, or to what is open.
    func style(of id: Layer.ID?) -> String? {
        id.map { i in scene.layers.first { $0.id == i }?.d["style"]?.string } ?? (trail.isEmpty ? scene.props["style"]?.string : openLayerBinding.wrappedValue["style"]?.string)
    }

    /// A slide of the open timeline, or all that is open, in another style: one step of undo.
    @discardableResult
    func restyle(_ id: Layer.ID?, to name: String, over: Bool = false) async -> StyleNews? {
        let was = scene, index = id.flatMap { i in was.layers.firstIndex { $0.id == i } }
        if id != nil, index == nil { return nil }
        do {
            var req: [String: Any] = ["cmd": "restyle", "scene": JSONValue.object(was.json).any, "style": name, "over": over]
            if let index { req["index"] = index }
            let r = try await server.call(req)
            guard was == scene, let made = JSONValue(any: r["scene"]).object else { return nil }      // changed in the meantime: the newer one counts
            var doc = SceneDoc(json: made).keepingIDs(of: was)
            if index == nil, !trail.isEmpty { doc.props["style"] = was.props["style"] }
            scene = doc
            if index == nil, !trail.isEmpty { openLayerBinding.wrappedValue["style"] = .string(name) }
            return StyleNews(style: name, kept: (r["kept"] as? [[Any]] ?? []).compactMap { $0.first as? String })
        } catch { alert("Couldn't change the style", error.localizedDescription); return nil }
    }
}

/// Of a slide or of what is open, when something in it has a role.
struct StyleSection: View {
    var layer: Layer.ID?
    @EnvironmentObject var model: AppModel
    @State private var news: StyleNews?

    var body: some View {
        let l = layer.flatMap { id in model.scene.layers.first { $0.id == id } }, now = model.style(of: layer)
        if (l == nil ? model.scene.roles() : model.scene.roles(in: l)) > 0 {
            Section("Style") {
                Picker("Looks like", selection: Binding(get: { now ?? "" }, set: { go($0) })) {
                    if now == nil { Text("as it is").tag("") }
                    ForEach(model.catalog.styles) { Text($0.name).tag($0.name) }
                    if let now, !model.catalog.styles.contains(where: { $0.name == now }) { Text(now).tag(now) }
                }
                .help("Everything that has a role gets its colors, edges and fonts from it. Places and motion stay")
                if let a = model.catalog.styles.first(where: { $0.name == now })?.about, !a.isEmpty { Text(a).font(.caption).foregroundStyle(.secondary) }
                if let news, news.style == now, !news.kept.isEmpty {
                    Text("Left as you changed it: " + news.kept.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    Button("Change These Too") { go(news.style, over: true) }
                }
            }
            .onChange(of: layer) { news = nil }
        }
    }

    private func go(_ name: String, over: Bool = false) { guard !name.isEmpty else { return }; Task { news = await model.restyle(layer, to: name, over: over) } }
}

/// Of one layer.
struct RoleFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let now = d["role"]?.string ?? ""
        Picker("It is", selection: $d.str("role", "")) {
            ForEach(model.catalog.layerRoles, id: \.name) { Text($0.name).tag($0.name) }
            if !model.catalog.layerRoles.contains(where: { $0.name == now }) { Text(now).tag(now) }
        }
        if let a = model.catalog.layerRoles.first(where: { $0.name == now })?.about { Text(a + ". The style of the slide says how it looks.").font(.caption).foregroundStyle(.secondary) }
    }

    /// What it most likely is.
    static func guess(_ l: Layer?) -> String {
        switch l?.type {
        case "text", "lyrics": return "word"
        case "ribbon": return l?.d["ribbon"]?.object?["below"]?.string == "the last color" ? "floor" : "ribbon"
        case "shape": return "ornament"
        case "slide": return "frame"
        default: return l?.d["outline"] != nil ? "figure" : "frame"
        }
    }
}
