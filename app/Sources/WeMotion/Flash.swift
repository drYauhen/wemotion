import SwiftUI

// Flash: a way to appear, to leave and to change the pose (motion/flash.py). One light for all three, in `flash` of the layer.

enum Flash {
    static let order = ["color", "width", "strength", "bright", "cool", "trail"]
    static let labels = ["width": "Halo width, px", "strength": "Halo strength", "bright": "Over-bright at first", "cool": "Cools down in, s", "trail": "Halo lives on, s"]
    static let help = ["width": "How far the light of the outline reaches",
                       "strength": "0: no halo at all",
                       "bright": "How much brighter than the picture the figure comes in. 0: as it is.",
                       "cool": "From the flash until the figure looks exactly as in the picture",
                       "trail": "How long the halo is still seen after the figure is gone"]

    /// The layer appears, leaves or changes its poses with a flash (a region of a picture counts, too).
    static func used(_ d: Dict) -> Bool {
        let parts = [d] + (d["regions"]?.array ?? []).compactMap(\.object)
        return d["pose_change"]?.string == "flash" || parts.contains { p in ["in", "out"].contains { p[$0]?.object?["preset"]?.string == "flash" } }
    }
}

/// `d.flash`. `base`: what is used where nothing is set (the relay around it); `own`: such a layer may have a light of its own.
struct FlashSection: View {
    var title = "Flash"
    @Binding var d: Dict
    var own = false
    var base: Dict = [:]
    var trail = "Halo lives on, s"
    @EnvironmentObject var model: AppModel

    private func usual(_ k: String) -> JSONValue? { base[k] ?? model.catalog.flash[k]?.object?["default"] }
    private func value(_ k: String) -> JSONValue? { d["flash"]?.object?[k] ?? usual(k) }
    private func set(_ k: String, _ v: JSONValue?) {
        var o = d["flash"]?.object ?? [:]
        o[k] = v == usual(k) ? nil : v
        d["flash"] = o.isEmpty && !own ? nil : .object(o)
    }

    /// The ready kind these settings are, or "" when they were changed by hand.
    private var look: String {
        model.catalog.flashLooks.first { l in Flash.order.allSatisfy { k in value(k) == (l.values[k] ?? usual(k)) } }?.name ?? ""
    }

    var body: some View {
        Section(title) {
            if own {
                Toggle("A light of its own", isOn: Binding(get: { d["flash"] != nil }, set: { d["flash"] = $0 ? .object([:]) : nil }))
                    .help("Off: as set for the whole relay")
            }
            if !own || d["flash"] != nil {
                let look = look
                Picker("Kind", selection: Binding(get: { look }, set: { n in
                    guard let l = model.catalog.flashLooks.first(where: { $0.name == n }) else { return }
                    d["flash"] = l.values.isEmpty && !own ? nil : .object(l.values)
                })) {
                    if look.isEmpty { Text("my own").tag("") }
                    ForEach(model.catalog.flashLooks, id: \.name) { Text($0.name).tag($0.name) }
                }
                .help("A ready set of the values below. Change any of them afterwards.")
                colors
                ForEach(Flash.order.dropFirst(), id: \.self) { k in
                    let p = model.catalog.flash[k]?.object ?? [:]
                    SliderField(label: k == "trail" ? trail : Flash.labels[k] ?? k,
                                value: Binding(get: { value(k)?.double ?? 0 }, set: { set(k, .number(($0 * 100).rounded() / 100)) }),
                                range: (p["min"]?.double ?? 0)...max(p["max"]?.double ?? 1, (p["min"]?.double ?? 0) + 0.01), help: Flash.help[k] ?? "")
                }
            }
        }
    }

    private var list: [String] { value("color")?.array?.compactMap(\.string) ?? [value("color")?.string ?? "#FFFFFF"] }
    private func store(_ c: [String]) { set("color", c.count == 1 ? .string(c[0]) : .array(c.map { .string($0) })) }

    private var colors: some View {
        let c = list
        return LabeledContent(c.count > 1 ? "Colors, in turn" : "Color") {
            HStack(spacing: 6) {
                ForEach(c.indices, id: \.self) { i in
                    ColorPicker("", selection: Binding(get: { Color(hex: list[safe: i] ?? "#FFFFFF") },
                                                       set: { v in var l = list; if l.indices.contains(i) { l[i] = v.hex; store(l) } }), supportsOpacity: false)
                        .labelsHidden()
                        .contextMenu { if c.count > 1 { Button("Remove This Color") { var l = list; l.remove(at: i); store(l) } } }
                }
                if c.count > 1 { Button { store(Array(list.dropLast())) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("Remove the last color") }
                if c.count < 6 { Button { store(list + [list.last ?? "#FFFFFF"]) } label: { Image(systemName: "plus.circle") }.buttonStyle(.plain).help("One more color: poses, letters or turns take them one after another") }
            }
        }
    }
}
