import SwiftUI
import AppKit

/// One effect of the library (motion/effects/*.yaml or <library>/Effects): its params, ready kinds and default timing.
/// `draw`: drawn around the figure from its outline (flash, sparks); the others are filters over the whole layer.
struct EffectInfo: Identifiable {
    struct Param { let key: String; let def: JSONValue; let min: Double?; let max: Double?; let help: String; let choices: [String]
        let label: String; let list: Bool }
    let name: String
    let description: String
    let params: [Param]
    let timing: Dict
    let path: String
    let draw: Bool
    let looks: [(name: String, values: Dict)]
    var id: String { name }
    var title: String { name.replacingOccurrences(of: "_", with: " ").capitalized }
}

@MainActor
final class EffectCatalog: ObservableObject {
    static let shared = EffectCatalog()
    @Published var effects: [EffectInfo] = []
    @Published var dir: String?
    private var loading = false

    func load(_ model: AppModel, force: Bool = false) {
        guard force || (effects.isEmpty && !loading) else { return }
        loading = true
        Task { @MainActor in
            defer { loading = false }
            guard let r = try? await model.server.call(["cmd": "effects"]) else { return }
            dir = r["dir"] as? String
            effects = (r["effects"] as? [[String: Any]] ?? []).map { e in
                let order = e["order"] as? [String] ?? []
                let ps = (e["params"] as? [String: Any] ?? [:]).map { k, v -> EffectInfo.Param in
                    let o = v as? [String: Any] ?? ["default": v]
                    return .init(key: k, def: JSONValue(any: o["default"]), min: (o["min"] as? NSNumber)?.doubleValue,
                                 max: (o["max"] as? NSNumber)?.doubleValue, help: o["help"] as? String ?? "",
                                 choices: o["choices"] as? [String] ?? [],
                                 label: o["label"] as? String ?? k.replacingOccurrences(of: "_", with: " ").capitalized, list: o["list"] as? Bool ?? false)
                }.sorted { (order.firstIndex(of: $0.key) ?? 99) < (order.firstIndex(of: $1.key) ?? 99) }
                let looks = (JSONValue(any: e["looks"]).array ?? []).compactMap(\.object).map { (name: $0["name"]?.string ?? "?", values: $0["values"]?.object ?? [:]) }
                return EffectInfo(name: e["name"] as? String ?? "?", description: e["description"] as? String ?? "",
                                  params: ps, timing: (JSONValue(any: e["timing"]).object ?? [:]),
                                  path: e["path"] as? String ?? "", draw: e["draw"] as? Bool ?? false, looks: looks)
            }
        }
    }

    func info(_ name: String) -> EffectInfo? { effects.first { $0.name == name } }
}

/// The effects of a layer, one under another: each one is a block of its own settings with the moment it answers to.
/// `inside`: the list of a slide or the project that goes to every layer in it (`inside_effects`).
struct EffectsSection: View {
    var inside = false
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @ObservedObject private var catalog = EffectCatalog.shared
    @State private var open: Set<Int> = []

    private var key: String { inside ? "inside_effects" : "effects" }
    private var stack: [JSONValue] { d[key]?.array ?? [] }
    /// What the open slide gives to everything in it, this layer included.
    private var given: [String] {
        guard !inside, !["lyrics", "flight"].contains(d["type"]?.string ?? "") else { return [] }
        return (model.scene.props["inside_effects"]?.array ?? []).compactMap { $0.object }.filter { $0["off"] != .bool(true) }.compactMap { $0["effect"]?.string }
    }

    private func entry(_ i: Int) -> Binding<Dict> {
        Binding(get: { stack[safe: i]?.object ?? [:] },
                set: { v in var a = stack; if a.indices.contains(i) { a[i] = .object(v); d[key] = .array(a) } })
    }

    var body: some View {
        Section {
            ForEach(given.filter { n in !stack.contains { $0.object?["effect"]?.string == n } }, id: \.self) { n in
                HStack {
                    Toggle("", isOn: Binding(get: { true }, set: { _ in put(["effect": .string(n), "off": .bool(true)]) })).labelsHidden().controlSize(.mini)
                    Text(catalog.info(n)?.title ?? n)
                    Spacer()
                    Button("Its Own Settings") { let e = (model.scene.props["inside_effects"]?.array ?? []).first { $0.object?["effect"]?.string == n }?.object ?? ["effect": .string(n)]; put(e); open.insert(stack.count - 1) }
                        .controlSize(.small)
                }
                .help("Set for everything inside \(model.openName). Off: not on this layer.")
            }
            ForEach(Array(stack.indices), id: \.self) { i in
                EffectRow(e: entry(i), info: catalog.info(stack[i].object?["effect"]?.string ?? ""),
                          expanded: Binding(get: { open.contains(i) }, set: { if $0 { open.insert(i) } else { open.remove(i) } }),
                          up: i > 0 ? { move(i, -1) } : nil, down: i < stack.count - 1 ? { move(i, 1) } : nil,
                          remove: { remove(i) })
            }
            Menu("Add Effect") {
                Section("Around the figure") { choices(true) }
                Section(inside ? "Over each layer" : "Over the whole layer") { choices(false) }
                Divider()
                Button("Reload Library") { catalog.load(model, force: true) }
                if let dir = catalog.dir {
                    Button("Open My Effects Folder") {
                        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
                    }
                }
            }
        } header: {
            Text(inside ? "Effects on Everything Inside" : "Effects")
        } footer: {
            if inside { Text("Each layer inside gets them, a background that fills the frame does not. A layer can switch one off or have its own.").font(.caption) }
            else if !stack.isEmpty { Text("They add up, top to bottom. Beat timing follows the song's beats.").font(.caption) }
        }
        .onAppear { catalog.load(model) }
    }

    private func choices(_ drawn: Bool) -> some View {
        ForEach(catalog.effects.filter { $0.draw == drawn }) { fx in
            Button { add(fx) } label: { Text(fx.title) + Text("  " + fx.description).foregroundColor(.secondary) }
        }
    }

    private func put(_ e: Dict) { d[key] = .array(stack + [.object(e)]) }
    private func add(_ fx: EffectInfo) { put(["effect": .string(fx.name)]); open.insert(stack.count - 1) }

    private func remove(_ i: Int) {
        var a = stack; a.remove(at: i)
        d[key] = a.isEmpty ? nil : .array(a)
        open = []
    }

    private func move(_ i: Int, _ by: Int) {
        var a = stack; a.swapAt(i, i + by); d[key] = .array(a); open = []
    }
}

struct EffectRow: View {
    @Binding var e: Dict
    let info: EffectInfo?
    @Binding var expanded: Bool
    let up: (() -> Void)?
    let down: (() -> Void)?
    let remove: () -> Void
    @EnvironmentObject var model: AppModel

    static let kinds = [("intro", "Intro"), ("verse", "Verse"), ("pre", "Pre-chorus"), ("chorus", "Chorus"),
                        ("bridge", "Bridge"), ("outro", "Outro")]

    private var name: String { e["effect"]?.string ?? "?" }
    private func def(_ k: String) -> JSONValue? { info?.timing[k] }
    private var strong: Bool { e["strong"].map { $0 == .bool(true) } ?? (def("strong") == .bool(true)) }
    private var when: Binding<String> { $e.str("when", def("when")?.string ?? "always") }
    private var on: Binding<Bool> {
        Binding(get: { e["off"] != .bool(true) }, set: { e["off"] = $0 ? nil : .bool(true) })
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if let info { Text(info.description).font(.caption).foregroundStyle(.secondary) }
            else { Text("Not in the effects library.").font(.caption).foregroundStyle(.red) }
            if info?.draw != true { slider("Amount", key: "amount", def: def("amount")?.double ?? 1, range: 0...1) }
            Picker("When", selection: when) {
                Text("It comes, goes or changes its pose").tag("change"); Text("It comes").tag("in"); Text("It goes").tag("out"); Text("A new pose").tag("pose")
                Divider()
                Text("On the beat").tag("beat"); Text("At times").tag("at"); Text("Always").tag("always")
            }
            .help("It comes: where it lands or stops, if something moves it in")
            if when.wrappedValue == "beat" {
                Toggle("Count bars (strong beats), not beats", isOn: Binding(
                    get: { strong }, set: { e["strong"] = .bool($0) }))
                NumField(label: strong ? "Every N bars" : "Every N beats", value: $e.num("every", def("every")?.double ?? 1))
                NumField(label: "Shift, beats", value: $e.num("offset", def("offset")?.double ?? 0))
            }
            if when.wrappedValue == "at" {
                LabeledContent("Times, s") {
                    TextField("12.5, 40", text: Binding(
                        get: { (e["at"]?.array ?? []).compactMap { $0.double }.map { String(format: "%g", $0) }.joined(separator: ", ") },
                        set: { s in
                            let v = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                            e["at"] = v.isEmpty ? nil : .array(v.sorted().map { .number($0) })
                        }))
                    .multilineTextAlignment(.trailing)
                }
                Button("Add Playhead Time") {
                    let t = ((model.time) * 100).rounded() / 100
                    var a = (e["at"]?.array ?? []).compactMap { $0.double }
                    a.append(t)
                    e["at"] = .array(a.sorted().map { .number($0) })
                }
            }
            if when.wrappedValue != "always", info?.draw != true {
                NumField(label: "Duration, s", value: $e.num("duration", def("duration")?.double ?? 0.5))
            }
            LabeledContent("Sections") {
                HStack(spacing: 4) {
                    ForEach(Self.kinds, id: \.0) { k, label in
                        let sel = (e["sections"]?.array ?? []).contains(.string(k))
                        Button(label) { toggleSection(k) }
                            .buttonStyle(.bordered).controlSize(.mini)
                            .tint(sel ? .accentColor : .gray)
                    }
                }
            }
            .help("Only in these sections. None selected = the whole song.")
            if let info, !info.looks.isEmpty {
                let look = look(info)
                Picker("Kind", selection: Binding(get: { look }, set: { n in
                    guard let l = info.looks.first(where: { $0.name == n }) else { return }
                    var v = e; for p in info.params { v[p.key] = l.values[p.key] }
                    e = v
                })) {
                    if look.isEmpty { Text("my own").tag("") }
                    ForEach(info.looks, id: \.name) { Text($0.name).tag($0.name) }
                }
                .help("A ready set of the values below. Change any of them afterwards.")
            }
            ForEach(info?.params ?? [], id: \.key) { p in param(p) }
            HStack {
                Button { up?() } label: { Image(systemName: "arrow.up") }.disabled(up == nil)
                Button { down?() } label: { Image(systemName: "arrow.down") }.disabled(down == nil)
                Spacer()
                Button("Reset") { e = ["effect": .string(name)] }
                Button(role: .destructive) { remove() } label: { Image(systemName: "trash") }
            }
            .buttonStyle(.borderless)
        } label: {
            HStack {
                Toggle("", isOn: on).labelsHidden().controlSize(.mini)
                Text(info?.title ?? name)
                Spacer()
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var summary: String {
        var s: String
        switch when.wrappedValue {
        case "beat":
            let n = Int(e["every"]?.double ?? def("every")?.double ?? 1)
            s = (n == 1 ? "every " : "every \(n) ") + (strong ? "bar" : "beat") + (n == 1 ? "" : "s")
        case "at": s = "\((e["at"]?.array ?? []).count) times"
        case "change": s = "comes, goes, new pose"
        case "in": s = "when it comes"
        case "out": s = "when it goes"
        case "pose": s = "new pose"
        default: s = "always"
        }
        if let secs = e["sections"]?.array, !secs.isEmpty { s += " · " + secs.compactMap { $0.string }.joined(separator: ", ") }
        return s
    }

    /// The ready kind these settings are, or "" when they were changed by hand.
    private func look(_ info: EffectInfo) -> String {
        info.looks.first { l in info.params.allSatisfy { p in (e[p.key] ?? p.def) == (l.values[p.key] ?? p.def) } }?.name ?? ""
    }

    private func toggleSection(_ k: String) {
        var a = e["sections"]?.array ?? []
        if let i = a.firstIndex(of: .string(k)) { a.remove(at: i) } else { a.append(.string(k)) }
        e["sections"] = a.isEmpty ? nil : .array(a)
    }

    @ViewBuilder private func param(_ p: EffectInfo.Param) -> some View {
        let label = p.label
        if p.list {
            ColorList(value: Binding(get: { e[p.key] ?? p.def }, set: { e[p.key] = $0 == p.def ? nil : $0 })).help(p.help)
        } else if !p.choices.isEmpty {
            Picker(label, selection: Binding(get: { Int(e[p.key]?.double ?? p.def.double ?? 0) },
                                             set: { e[p.key] = .number(Double($0)) })) {
                ForEach(Array(p.choices.enumerated()), id: \.offset) { i, c in Text(c.capitalized).tag(i) }
            }
            .help(p.help)
        } else if let hex = p.def.string, hex.hasPrefix("#") {
            ColorPicker(label, selection: $e.color(p.key, hex), supportsOpacity: false).help(p.help)
        } else if let n = p.def.double, let lo = p.min, let hi = p.max {
            if info?.draw == true {
                SliderField(label: label, value: Binding(get: { e[p.key]?.double ?? n },
                                                         set: { let v = hi - lo > 100 ? $0.rounded() : ($0 * 100).rounded() / 100; e[p.key] = v == n ? nil : .number(v) }),
                            range: lo...hi, help: p.help)
            } else { slider(label, key: p.key, def: n, range: lo...hi).help(p.help) }
        } else if let n = p.def.double {
            NumField(label: label, value: $e.num(p.key, n)).help(p.help)
        }
    }

    private func slider(_ label: String, key: String, def: Double, range: ClosedRange<Double>) -> some View {
        let v = $e.num(key, def)
        return LabeledContent(label) {
            HStack {
                Slider(value: v, in: range).frame(minWidth: 90)
                TextField("", value: v, format: .number.precision(.fractionLength(0...3)))
                    .multilineTextAlignment(.trailing).frame(width: 52)
            }
        }
    }
}

/// One color or several of them.
struct ColorList: View {
    @Binding var value: JSONValue

    private var list: [String] { value.array?.compactMap(\.string) ?? [value.string ?? "#FFFFFF"] }
    private func store(_ c: [String]) { value = c.count == 1 ? .string(c[0]) : .array(c.map { .string($0) }) }

    var body: some View {
        let c = list
        return LabeledContent(c.count > 1 ? "Colors" : "Color") {
            HStack(spacing: 6) {
                ForEach(c.indices, id: \.self) { i in
                    ColorPicker("", selection: Binding(get: { Color(hex: list[safe: i] ?? "#FFFFFF") },
                                                       set: { v in var l = list; if l.indices.contains(i) { l[i] = v.hex; store(l) } }), supportsOpacity: false)
                        .labelsHidden()
                        .contextMenu { if c.count > 1 { Button("Remove This Color") { var l = list; l.remove(at: i); store(l) } } }
                }
                if c.count > 1 { Button { store(Array(list.dropLast())) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("Remove the last color") }
                if c.count < 6 { Button { store(list + [list.last ?? "#FFFFFF"]) } label: { Image(systemName: "plus.circle") }.buttonStyle(.plain).help("One more color") }
            }
        }
    }
}
