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

/// Of a slide and of what is open. A style reaches what has a role; the program guesses the roles, the person corrects them.
struct StyleSection: View {
    var layer: Layer.ID?
    @EnvironmentObject var model: AppModel
    @State private var news: StyleNews?
    @State private var asking = false

    var body: some View {
        let things = model.roleThings(in: layer), without = things.filter { $0.role == nil && $0.guess != nil }.count, now = model.style(of: layer)
        if !things.isEmpty {
            Section("Style") {
                if without < things.count, things.contains(where: { $0.role != nil }) {
                    Picker("Looks like", selection: Binding(get: { now ?? "" }, set: { go($0) })) {
                        if now == nil { Text("as it is").tag("") }
                        ForEach(model.catalog.styles) { Text($0.name).tag($0.name) }
                        if let now, !model.catalog.styles.contains(where: { $0.name == now }) { Text(now).tag(now) }
                    }
                    .help("Everything that has a role gets its colors, edges and fonts from it. Places and motion stay")
                    if let a = model.catalog.styles.first(where: { $0.name == now })?.about, !a.isEmpty { Text(a).font(.caption).foregroundStyle(.secondary) }
                    else if now == nil { Text("The first style paints over colors, edges and fonts you chose. What you change after it stays.").font(.caption).foregroundStyle(.secondary) }
                    if let news, news.style == now, !news.kept.isEmpty {
                        Text("Left as you changed it: " + news.kept.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        Button("Change These Too") { go(news.style, over: true) }
                    }
                    if without > 0 { Text("\(without) of \(things.count) things have no role yet, a style leaves them alone.").font(.caption).foregroundStyle(.secondary) }
                    Button("Roles…") { asking = true }.help("What each thing is for in the picture: background, floor, figure, word...")
                } else {
                    Button("Prepare for Another Style…") { asking = true }
                    Text("The program guesses what each thing is for, you correct it. Then all of it can change its style at once.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .onChange(of: layer) { news = nil }
            .sheet(isPresented: $asking) { RolesSheet(things: things).environmentObject(model) }
        }
    }

    private func go(_ name: String, over: Bool = false) { guard !name.isEmpty else { return }; Task { news = await model.restyle(layer, to: name, over: over) } }
}

/// One thing in a slide: its way from the open timeline, what it is, what it most likely is.
struct RoleThing: Identifiable, Equatable {
    var id: [Int] { path }
    let path: [Int], name: String, type: String, role: String?, guess: String?
}

extension AppModel {
    /// What it most likely is for in the picture; nil: a style has nothing to do with it.
    func guessRole(_ l: Layer) -> String? { guessRole(l, scene.width, scene.height) }

    func guessRole(_ l: Layer, _ w: Double, _ h: Double) -> String? {
        let d = l.d, size = d["size"]?.array?.compactMap(\.double) ?? [], y = d["position"]?.array?[safe: 1]?.double ?? h / 2, edge = d["edge"]?.object
        switch l.type {
        case "text", "lyrics": return "word"
        case "ribbon": return d["ribbon"]?.object?["below"]?.string == "the last color" ? "floor" : "ribbon"
        case "shape":
            if d["clear"] == .bool(true) { return nil }
            if d["empty"] == .bool(true) { return "frame" }
            guard size.count == 2, size[0] >= w * 0.95 else { return "ornament" }
            return size[1] >= h * 0.95 ? "background" : y - size[1] / 2 > h * 0.55 && y + size[1] / 2 > h * 0.95 ? "floor" : "ornament"
        case "image", "video", "svg":
            if l.type == "svg" || d["outline"] != nil { return "figure" }
            if l.type == "image", edge == nil, let s = d["src"]?.string, Self.isCutOut(resolveAsset(s)) { return "figure" }
            return edge == nil && (d["width"]?.double ?? 0) >= w * 0.98 ? "background" : "frame"
        case "slide": return edge == nil ? nil : "frame"
        default: return nil
        }
    }

    /// A picture that is transparent at its corners. Asked with every redraw of the inspector, so a file is opened once, and again only when it was changed.
    static func isCutOut(_ u: URL) -> Bool {
        let made = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date
        if let k = cutOuts[u.path], k.made == made { return k.yes }
        let yes = looksCutOut(u); cutOuts[u.path] = (made, yes); return yes
    }
    private static var cutOuts: [String: (made: Date?, yes: Bool)] = [:]

    private static func looksCutOut(_ u: URL) -> Bool {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], p[kCGImagePropertyHasAlpha] as? Bool == true,
              let im = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 24] as CFDictionary) else { return false }
        let r = NSBitmapImageRep(cgImage: im), x = r.pixelsWide - 1, y = r.pixelsHigh - 1
        return [(0, 0), (x, 0), (0, y), (x, y)].filter { (r.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 1) < 0.5 }.count >= 2
    }

    /// Everything in a slide, or in what is open, that a style can reach, the front one first. A linked slide is there once.
    func roleThings(in id: Layer.ID?) -> [RoleThing] {
        var out: [RoleThing] = [], seen: Set<String> = []
        func walk(_ s: SceneDoc, _ way: [Int]) {
            for (i, l) in s.layers.enumerated().reversed() where l.d["locked"] != .bool(true) {
                let role = l.d["role"]?.string, guess = guessRole(l, s.width, s.height)
                if role != nil || guess != nil { out.append(RoleThing(path: way + [i], name: l.title, type: l.type, role: role, guess: guess)) }
                if l.isSlide, l.use.map({ seen.insert($0).inserted }) ?? true { walk(s.opened(l), way + [i]) }
            }
        }
        if let id {
            guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].isSlide, scene.layers[i].d["locked"] != .bool(true) else { return [] }
            if let u = scene.layers[i].use { seen.insert(u) }
            walk(scene.opened(scene.layers[i]), [i])
        } else { walk(scene, []) }
        return out
    }

    /// One step of undo.
    func setRoles(_ roles: [[Int]: String?]) {
        var s = scene
        for (path, r) in roles { s.change(at: path) { doc, i in doc.layers[i].d["role"] = r.map { .string($0) } } }
        scene = s
    }
}

/// What each thing in a slide is for, guessed where nobody has said it.
struct RolesSheet: View {
    let things: [RoleThing]
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [[Int]: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What Is What").font(.title2.bold())
            Text("A style says how each of these looks. What is left alone never changes with it.").foregroundStyle(.secondary)
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(things) { t in
                        GridRow {
                            HStack(spacing: 6) {
                                Text(t.name).lineLimit(1).truncationMode(.middle)
                                Text(t.type).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.leading, CGFloat(t.path.count - (things.map(\.path.count).min() ?? 1)) * 14).frame(maxWidth: .infinity, alignment: .leading)
                            Picker("", selection: Binding(get: { now(t) }, set: { chosen[t.path] = $0 })) {
                                ForEach(model.catalog.layerRoles, id: \.name) { Text($0.name).tag($0.name) }
                                if let r = t.role, !model.catalog.layerRoles.contains(where: { $0.name == r }) { Text(r).tag(r) }
                                Divider(); Text("leave it alone").tag("")
                            }
                            .labelsHidden().frame(width: 150)
                            Text(t.role == nil && chosen[t.path] == nil ? "guessed" : "").font(.caption).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
                        }
                    }
                }.padding(.vertical, 4)
            }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Button("Done") { done() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(width: 560, height: min(620, 190 + CGFloat(things.count) * 32))
    }

    private func now(_ t: RoleThing) -> String { chosen[t.path] ?? t.role ?? t.guess ?? "" }
    private func done() {
        let new = Dictionary(uniqueKeysWithValues: things.filter { now($0) != ($0.role ?? "") }.map { ($0.path, now($0).isEmpty ? nil : now($0)) } as [([Int], String?)])
        if !new.isEmpty { model.setRoles(new) }
        dismiss()
    }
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
}
