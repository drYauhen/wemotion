import SwiftUI

// One slide in several places. The project keeps the content once, in `shared: {name: {layers, markers, size, ...}}`, and every
// place names it with `use` (motion/slides.py). Opening any of the places edits the shared content; when a place starts and
// ends, where it stands, its size, motion and transition are its own.

extension SceneDoc {
    /// What the places of a shared slide have in common.
    static let contentKeys = ["layers", "markers", "quick_marks", "size", "panels", "carousel", "relay", "travel", "inside_effects", "clip_sound", "tracks", "active_until", "music", "styles", "colors", AddOn.insideOff]

    var sharedSlides: Dict {
        get { props["shared"]?.object ?? [:] }
        set { props["shared"] = newValue.isEmpty ? nil : .object(newValue) }
    }

    /// The slide layer with its shared content filled in.
    func content(_ l: Layer) -> Layer {
        guard let name = l.use else { return l }
        let made = sharedSlides[name]?.object ?? [:]
        var l = l
        for k in Self.contentKeys { l.d[k] = made[k] }
        return l
    }

    /// Writes content into a slide layer, or into the shared slide it stands for.
    mutating func setContent(_ c: Dict, of i: Int) {
        if let name = layers[i].use {
            var made = sharedSlides[name]?.object ?? [:]
            for k in Self.contentKeys { made[k] = c[k] }
            sharedSlides[name] = .object(made)
        } else {
            for k in Self.contentKeys { layers[i].d[k] = c[k] }
        }
    }

    /// Something in it, at any depth, goes by the time of the project.
    var goesByProject: Bool {
        func has(_ v: JSONValue) -> Bool { v.object.map { $0["clock"]?.string == "project" || ($0["layers"]?.array ?? []).contains(where: has) } ?? false }
        return layers.contains { has(.object($0.d)) } || uses(in: layers.map { .object($0.d) }).keys.contains { sharedSlides[$0].map(has) ?? false }
    }

    /// Names of the shared slides seen from a list of layers, at any depth, and how often each stands there.
    func uses(in list: [JSONValue]) -> [String: Int] {
        var out: [String: Int] = [:]
        func walk(_ v: JSONValue) {
            guard let d = v.object else { return }
            if let n = d["use"]?.string {
                out[n, default: 0] += 1
                if out[n] == 1 { (sharedSlides[n]?.object?["layers"]?.array ?? []).forEach(walk) }
            } else { (d["layers"]?.array ?? []).forEach(walk) }
        }
        list.forEach(walk)
        return out
    }
}

extension Layer {
    /// The shared slide this place shows.
    var use: String? { isSlide ? d["use"]?.string : nil }
}

extension AppModel {
    /// In how many places the content of this slide stands in the whole project.
    func places(of l: Layer) -> Int {
        guard let n = l.use else { return 1 }
        return project.uses(in: project.layers.map { .object($0.d) })[n] ?? 1
    }

    /// Another place for the same slide, right after it. A change inside one is seen in both.
    func linkedCopy(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].isSlide else { return }
        var s = scene
        if s.layers[i].use == nil {
            let title = s.layers[i].title, taken = s.sharedSlides
            var name = title, n = 2
            while taken[name] != nil { name = "\(title) \(n)"; n += 1 }
            let c = s.layers[i].d
            for k in SceneDoc.contentKeys { s.layers[i].d[k] = nil }
            s.layers[i].d["use"] = .string(name)
            s.setContent(c, of: i)
        }
        var l = s.layers[i]; l.id = UUID(); l.d["pin"] = nil
        l.d["track"] = nil
        if l.d["visit"] == nil { l.setStart((s.starts[i] ?? 0) + l.slideDuration) }
        s.layers.insert(l, at: i + 1)
        scene = s; selected = [l.id]
    }

    /// The place gets content of its own; the other places stay linked.
    func detach(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].use != nil else { return }
        var l = scene.content(scene.layers[i]); l.d["use"] = nil
        scene.layers[i] = l
    }

    /// Shared slides that can stand on the open timeline: not the open slide itself, nor one that holds it.
    var insertableShared: [String] {
        let around = Set(trail.compactMap { o in o.doc.layers.first { $0.id == o.id }?.use })
        let used = project.uses(in: project.layers.map { .object($0.d) })
        return scene.sharedSlides.keys.filter { n in
            used[n] != nil && !around.contains(n)
                && around.isDisjoint(with: scene.uses(in: scene.sharedSlides[n]?.object?["layers"]?.array ?? []).keys)
        }.sorted()
    }

    /// One more place for a shared slide, at the playhead.
    func insertShared(_ name: String) {
        var length = 3.0
        func find(_ list: [JSONValue]) {   // as long as one of its other places
            for d in list.compactMap(\.object) {
                if d["use"]?.string == name { length = d["duration"]?.double ?? length; return }
                find(d["layers"]?.array ?? [])
            }
        }
        find(project.layers.map { .object($0.d) } + project.sharedSlides.values.flatMap { $0.object?["layers"]?.array ?? [] })
        var l = Layer(d: ["type": .string("slide"), "name": .string(name), "use": .string(name), "duration": .number(length)])
        l.setStart(time)
        scene.layers.insert(l, at: scene.topOfSlides)
        selected = [l.id]
    }

    // MARK: a small slide

    /// Cuts the slide's canvas down to what it draws, so that it is a small figure to put anywhere. The picture stays as it was.
    func fitSlide(_ id: Layer.ID) {
        guard let l = scene.layers.first(where: { $0.id == id }), l.isSlide, places(of: l) == 1 else { return }
        fittingSlide = true
        let before = scene.content(l)
        var plain = before; plain.d["use"] = nil
        let req: [String: Any] = ["cmd": "fit_slide", "layer": JSONValue.object(plain.d).any,
                                  "scene": JSONValue.object(activeJSON).any, "base": assetBase?.path ?? root.path]
        Task {
            defer { fittingSlide = false }
            do {
                let r = try await server.call(req)
                guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.content(scene.layers[i]) == before else { return }
                applyFit(i, layers: JSONValue(any: r["layers"]), size: JSONValue(any: r["size"]),
                         shift: (r["offset"] as? [Any] ?? []).compactMap { JSONValue(any: $0).double })
            } catch { alert("Couldn't fit the slide", error.localizedDescription) }
        }
    }

    /// `shift`: from the center of the old canvas to the center of the new one.
    func applyFit(_ i: Int, layers: JSONValue, size: JSONValue, shift: [Double]) {
        guard shift.count == 2, layers.array != nil else { return }
        var s = scene
        var c = s.content(s.layers[i]).d
        c["layers"] = layers; c["size"] = size
        s.setContent(c, of: i)
        let k = s.layers[i].d["scale"]?.double ?? 1
        let p = s.layers[i].d["position"]?.array?.compactMap(\.double) ?? [s.width / 2, s.height / 2]
        s.layers[i].d["position"] = .array([.number(p[0] + shift[0] * k), .number(p[1] + shift[1] * k)])
        scene = s
    }
}

// MARK: - Inspector rows of a slide

struct SlideContentRows: View {
    let layer: Layer
    @EnvironmentObject var model: AppModel

    var body: some View {
        let c = model.scene.content(layer), n = model.places(of: layer)
        let size = c.d["size"]?.array?.compactMap(\.double) ?? []
        LabeledContent("Layers inside", value: "\(c.d["layers"]?.array?.count ?? 0)")
        LabeledContent("Its canvas", value: size.count == 2 ? "\(Int(size[0]))×\(Int(size[1]))" : "full screen")
        Button(size.count == 2 ? "Fit to the Figure Again" : "Fit to the Figure") { model.fitSlide(layer.id) }
            .disabled(n > 1 || model.fittingSlide)
            .help(n > 1 ? "Fit it before making linked copies, or detach this one" :
                    "Cuts the slide's canvas down to what is drawn in it: a small transparent picture that can stand anywhere at any scale")
        if layer.use != nil {
            LabeledContent("Linked", value: n == 1 ? "no other place" : "\(n) places")
                .help("A change inside this slide is seen in all its places")
            Button("Detach from the Others") { model.detach(layer.id) }.disabled(n == 1)
        }
    }
}

/// The slide repeated in an endless running row (StripSprite in motion/slides.py). It belongs to the place, not to the content.
struct StripFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    static func start(_ s: Subject) {
        s.place.wrappedValue["strip"] = .object(["direction": .string("left"), "speed": .number(150), "gap": .number(40)])
        // a full-screen slide would be one figure per screen: cut it to the figure first
        if let l = s.layer, s.model.scene.content(l).d["size"] == nil { s.model.fitSlide(l.id) }
    }

    var body: some View {
        let o = $d.obj("strip"), rows = o.wrappedValue["rows"]?.double ?? 1
        Picker("Runs", selection: o.str("direction", "left")) {
            ForEach(["left", "right", "up", "down"], id: \.self) { Text($0).tag($0) }
        }
        NumField(label: "Speed, px a second", value: o.num("speed", 150))
        NumField(label: "Gap between figures, px", value: o.num("gap", 40))
        NumField(label: "Each one ahead by, s", value: o.num("offset", 0))
            .help("0: all move as one. More: every figure is a little ahead of the one before it, a wave runs through the row.")
        NumField(label: "Rows", value: o.num("rows", 1))
        if rows > 1 {
            NumField(label: "Gap between rows, px", value: o.num("row_gap", 20))
            Toggle("Every other row runs back", isOn: flag(o, "counter"))
            Toggle("Every other row half a step aside", isOn: flag(o, "stagger"))
        }
        if model.fittingSlide { ProgressView("Finding the figure…").controlSize(.small) }
    }

    private func flag(_ o: Binding<Dict>, _ k: String) -> Binding<Bool> {
        Binding(get: { if case .bool(let v)? = o.wrappedValue[k] { return v }; return true }, set: { o.wrappedValue[k] = .bool($0) })
    }
}
