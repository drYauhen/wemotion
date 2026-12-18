import SwiftUI
import AppKit

/// One effect of the library (motion/effects/*.yaml or <library>/Effects): its params and default timing.
struct EffectInfo: Identifiable {
    struct Param { let key: String; let def: JSONValue; let min: Double?; let max: Double?; let help: String; let choices: [String] }
    let name: String
    let description: String
    let params: [Param]
    let timing: Dict
    let path: String
    var id: String { name }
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
                let ps = (e["params"] as? [String: Any] ?? [:]).map { k, v -> EffectInfo.Param in
                    let o = v as? [String: Any] ?? ["default": v]
                    return .init(key: k, def: JSONValue(any: o["default"]), min: (o["min"] as? NSNumber)?.doubleValue,
                                 max: (o["max"] as? NSNumber)?.doubleValue, help: o["help"] as? String ?? "",
                                 choices: o["choices"] as? [String] ?? [])
                }.sorted { $0.key < $1.key }
                return EffectInfo(name: e["name"] as? String ?? "?", description: e["description"] as? String ?? "",
                                  params: ps, timing: (JSONValue(any: e["timing"]).object ?? [:]),
                                  path: e["path"] as? String ?? "")
            }
        }
    }

    func info(_ name: String) -> EffectInfo? { effects.first { $0.name == name } }
}

/// The layer's effect stack: shader passes over the layer (grain, light leak, wave, glitch, beat punch),
/// each always on, on the beat, or at given times, optionally only in some sections.
struct EffectsSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @ObservedObject private var catalog = EffectCatalog.shared
    @State private var open: Set<Int> = []

    private var stack: [JSONValue] { d["effects"]?.array ?? [] }

    private func entry(_ i: Int) -> Binding<Dict> {
        Binding(get: { stack[safe: i]?.object ?? [:] },
                set: { v in var a = stack; if a.indices.contains(i) { a[i] = .object(v); d["effects"] = .array(a) } })
    }

    var body: some View {
        Section {
            ForEach(Array(stack.indices), id: \.self) { i in
                EffectRow(e: entry(i), info: catalog.info(stack[i].object?["effect"]?.string ?? ""),
                          expanded: Binding(get: { open.contains(i) }, set: { if $0 { open.insert(i) } else { open.remove(i) } }),
                          up: i > 0 ? { move(i, -1) } : nil, down: i < stack.count - 1 ? { move(i, 1) } : nil,
                          remove: { remove(i) })
            }
            Menu("Add Effect") {
                ForEach(catalog.effects) { fx in
                    Button { add(fx) } label: { Text(fx.name.replacingOccurrences(of: "_", with: " ").capitalized) + Text("  " + fx.description).foregroundColor(.secondary) }
                }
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
            Text("Effects")
        } footer: {
            if !stack.isEmpty { Text("Applied top to bottom over this layer. Beat timing follows the song's beats.").font(.caption) }
        }
        .onAppear { catalog.load(model) }
    }

    private func add(_ fx: EffectInfo) {
        var a = stack
        a.append(.object(["effect": .string(fx.name)]))
        d["effects"] = .array(a)
        open.insert(a.count - 1)
    }

    private func remove(_ i: Int) {
        var a = stack; a.remove(at: i)
        d["effects"] = a.isEmpty ? nil : .array(a)
        open = []
    }

    private func move(_ i: Int, _ by: Int) {
        var a = stack; a.swapAt(i, i + by); d["effects"] = .array(a); open = []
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
            slider("Amount", key: "amount", def: def("amount")?.double ?? 1, range: 0...1)
            Picker("When", selection: when) {
                Text("Always").tag("always"); Text("On the beat").tag("beat"); Text("At times").tag("at")
            }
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
                    let t = ((model.playheadSlide?.local ?? model.time) * 100).rounded() / 100
                    var a = (e["at"]?.array ?? []).compactMap { $0.double }
                    a.append(t)
                    e["at"] = .array(a.sorted().map { .number($0) })
                }
            }
            if when.wrappedValue != "always" {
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
                Text(name.replacingOccurrences(of: "_", with: " ").capitalized)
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
        default: s = "always"
        }
        if let secs = e["sections"]?.array, !secs.isEmpty { s += " · " + secs.compactMap { $0.string }.joined(separator: ", ") }
        return s
    }

    private func toggleSection(_ k: String) {
        var a = e["sections"]?.array ?? []
        if let i = a.firstIndex(of: .string(k)) { a.remove(at: i) } else { a.append(.string(k)) }
        e["sections"] = a.isEmpty ? nil : .array(a)
    }

    @ViewBuilder private func param(_ p: EffectInfo.Param) -> some View {
        let label = p.key.replacingOccurrences(of: "_", with: " ").capitalized
        if !p.choices.isEmpty {
            Picker(label, selection: Binding(get: { Int(e[p.key]?.double ?? p.def.double ?? 0) },
                                             set: { e[p.key] = .number(Double($0)) })) {
                ForEach(Array(p.choices.enumerated()), id: \.offset) { i, c in Text(c.capitalized).tag(i) }
            }
            .help(p.help)
        } else if let hex = p.def.string, hex.hasPrefix("#") {
            ColorPicker(label, selection: $e.color(p.key, hex), supportsOpacity: false).help(p.help)
        } else if let n = p.def.double, let lo = p.min, let hi = p.max {
            slider(label, key: p.key, def: n, range: lo...hi).help(p.help)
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
