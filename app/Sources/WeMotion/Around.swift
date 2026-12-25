import SwiftUI

// MARK: - Lyric lines around a figure (motion/around.py): the figure divides the line, its beginning left, its end right

extension LineStyle {
    static func usesAround(_ d: Dict) -> Bool { any(d) { $0["around"] == .bool(true) } }
    static func usesScroll(_ d: Dict) -> Bool { any(d) { tag($0["scroll"]) != "off" } }

    private static func any(_ d: Dict, _ test: (Dict) -> Bool) -> Bool {
        ["sections", "lines"].contains { g in (d[g]?.object ?? [:]).values.contains { $0.object.map(test) ?? false } }
    }
}

extension SceneDoc {
    /// Layers that can stand between the halves of a line.
    var figureLayers: [Layer] { layers.filter { ["image", "video", "svg", "shape", "slide"].contains($0.type) } }

    /// The name lyric lines find the layer by. A layer without one of its own, or with one that is taken, gets one.
    mutating func figureName(_ id: Layer.ID) -> String? {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return nil }
        let taken = Set(layers.indices.filter { $0 != i }.compactMap { layers[$0].d["name"]?.string })
        if let n = layers[i].d["name"]?.string, !n.isEmpty, !taken.contains(n) { return n }
        let title = layers[i].title, base = ["image", "svg", "video"].contains(layers[i].type) ? (title as NSString).deletingPathExtension : title
        var name = base, n = 2
        while taken.contains(name) { name = "\(base) \(n)"; n += 1 }
        layers[i].d["name"] = .string(name)
        return name
    }

    /// The layer that looks most like a figure: a cutout or a set of poses, not a background.
    var likelyFigure: Layer.ID? { layers.last { $0.d["outline"]?.object != nil || $0.d["figures"]?.array?.isEmpty == false }?.id }
}

extension AppModel {
    /// The first line around a figure takes the one figure that offers itself; later it is chosen in the inspector.
    func chooseFigure(_ d: inout Dict) {
        guard d["divider"] == nil, let id = scene.likelyFigure else { return }
        setFigure(&d, id)
    }

    func setFigure(_ d: inout Dict, _ id: Layer.ID?) {
        guard let id else { d["divider"] = .string(""); return }   // "" = chosen: nobody, the room stays free
        var s = scene
        guard let name = s.figureName(id) else { return }
        if s != scene { scene = s }
        d["divider"] = .string(name)
    }
}

/// Lyrics inspector: who stands between the halves, and how much room is left.
struct FigureRows: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let name = d["divider"]?.string ?? ""
        let here = model.scene.figureLayers.first { $0.d["name"]?.string == name && !name.isEmpty }
        Picker("Figure in the middle", selection: Binding<Layer.ID?>(get: { here?.id }, set: { id in
            var c = d; model.setFigure(&c, id); d["divider"] = c["divider"]
        })) {
            Text(name.isEmpty || here != nil ? "already in the picture" : "“\(name)” is gone").tag(Layer.ID?.none)
            ForEach(model.scene.figureLayers) { l in Text(l.title).tag(Optional(l.id)) }
        }
        .help("A layer of this slide. It is on screen only together with the lines it divides, with its own In and Out. A slide keeps its place on the timeline. “Already in the picture”: the middle just stays free.")
        Toggle("Room as wide as the figure", isOn: Binding(get: { d["space"] == nil }, set: { d["space"] = $0 ? nil : .number(0.26) }))
            .disabled(here == nil && d["space"] == nil)
        if d["space"] != nil || here == nil {
            NumField(label: "Free in the middle, % of width", value: Binding(
                get: { ((d["space"]?.double ?? 0.26) * 1000).rounded() / 10 },
                set: { d["space"] = .number(min(max($0, 0), 60) / 100) }))
        }
    }
}

/// Who stands in the middle of this one line (`lines: {L6: {divider: Name}}`), in Words & Roles.
struct LineFigureMenu: View {
    @EnvironmentObject var model: AppModel
    let line: CastLine
    let d: Dict
    let edit: ((inout Dict) -> Void) -> Void

    /// nil: as the layer says. Empty: nobody, the middle stays free.
    static func own(_ d: Dict, _ id: String) -> String? { d["lines"]?.object?[id]?.object?["divider"]?.string }

    var body: some View {
        let own = Self.own(d, line.id), usual = d["divider"]?.string?.nonEmpty, now = own ?? line.divider ?? ""
        let gone = !now.isEmpty && !model.scene.figureLayers.contains { $0.d["name"]?.string == now }
        Menu {
            item("Like the other lines (\(usual ?? "nobody"))", own == nil) { edit { LineStyle.put(&$0, "lines", line.id, "divider", nil) } }
            item("Nobody, the middle stays free", own == "") { edit { LineStyle.put(&$0, "lines", line.id, "divider", .string("")) } }
            Divider()
            ForEach(model.scene.figureLayers) { l in
                item(l.title, own?.nonEmpty != nil && l.d["name"]?.string == own) {
                    var c = d; model.setFigure(&c, l.id)      // gives it a name when it has none
                    let name = c["divider"]; edit { LineStyle.put(&$0, "lines", line.id, "divider", name) }
                }
            }
        } label: {
            Image(systemName: gone ? "exclamationmark.triangle" : "figure.stand").font(.caption).linePill(own != nil)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(gone ? "“\(now)” is not in this slide any more" : "In the middle of this line: \(now.isEmpty ? "nobody" : now)" + (own != nil ? ", only here" : ""))
        .accessibilityLabel("Figure of this line")
    }

    @ViewBuilder private func item(_ t: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { if on { Label(t, systemImage: "checkmark") } else { Text(t) } }
    }
}

/// Between two words of a line around a figure: here the figure divides it, or could.
struct BreakMark: View {
    let on: Bool
    let byHand: Bool
    let pick: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: pick) {
            Group {
                if on { Image(systemName: "figure.stand").font(.callout).foregroundStyle(byHand ? Color.accentColor : .secondary) }
                else { RoundedRectangle(cornerRadius: 1).fill(over ? Color.accentColor : Color.secondary.opacity(0.25)).frame(width: 2, height: 14) }
            }
            .frame(width: on ? 18 : 6, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .help(on ? (byHand ? "The figure stands here, set by hand. Click to find the place automatically again."
                           : "The figure stands here (found automatically). Click to keep it here.")
                 : "Click to divide the line here")
    }
}
