import SwiftUI
import AppKit

/// One effect of the library (motion/effects/*.yaml or <library>/Effects): its params, ready kinds and default timing.
/// `draw`: drawn around the figure from its outline (flash, sparks) or, with `moves`, a push of the figure itself (bounce); the others are filters over the whole layer.
struct EffectInfo: Identifiable {
    struct Param { let key: String; let def: JSONValue; let min: Double?; let max: Double?; let help: String; let choices: [String]
        let label: String; let list: Bool
        var points = false }   // it can also be the name of a point of the figure
    let name: String
    let description: String
    let params: [Param]
    let timing: Dict
    let path: String
    let draw: Bool
    var moves = false
    let looks: [(name: String, values: Dict)]
    var id: String { name }
    var title: String { name.replacingOccurrences(of: "_", with: " ").capitalized }
}

/// A set of effects with their settings under a name (motion/effects/presets or <library>/Effects/Presets). A layer gets a copy of it.
struct EffectPreset: Identifiable {
    let name: String
    let effects: [Dict]
    let builtin: Bool
    let path: String
    var behavior: Dict = [:]   // settings of a relay or a carousel, for slides
    var id: String { name }

    static func parse(_ any: Any?) -> [EffectPreset] {
        (any as? [[String: Any]] ?? []).map {
            .init(name: $0["name"] as? String ?? "?", effects: (JSONValue(any: $0["effects"]).array ?? []).compactMap(\.object), builtin: $0["builtin"] as? Bool ?? false, path: $0["path"] as? String ?? "", behavior: JSONValue(any: $0["behavior"]).object ?? [:])
        }
    }

    /// The preset as a set of a project.
    var set: JSONValue { .object(behavior.merging(["effects": .array(EffectSets.numbered(effects).map { .object($0) })]) { $1 }) }

    /// The stack with a set in it: plain effects the set has, too, give way to it, the others stay.
    static func link(_ name: String, onto stack: [JSONValue], _ sets: Dict) -> [JSONValue] {
        let names = Set(EffectSets.effects(sets[name]).compactMap { $0["effect"]?.string })
        return stack.filter { !names.contains($0.object?["effect"]?.string ?? "") && $0.object?["set"] != .string(name) } + [.object(["set": .string(name)])]
    }
}

@MainActor
final class EffectCatalog: ObservableObject {
    static let shared = EffectCatalog()
    @Published var effects: [EffectInfo] = []
    @Published var presets: [EffectPreset] = []
    @Published var dir: String?
    private var loading = false

    func load(_ model: AppModel, force: Bool = false) {
        guard force || (effects.isEmpty && !loading) else { return }
        loading = true
        Task { @MainActor in
            defer { loading = false }
            guard let r = try? await model.server.call(["cmd": "effects"]) else { return }
            dir = r["dir"] as? String; presets = EffectPreset.parse(r["presets"])
            effects = (r["effects"] as? [[String: Any]] ?? []).map { e in
                let order = e["order"] as? [String] ?? []
                let ps = (e["params"] as? [String: Any] ?? [:]).map { k, v -> EffectInfo.Param in
                    let o = v as? [String: Any] ?? ["default": v]
                    return .init(key: k, def: JSONValue(any: o["default"]), min: (o["min"] as? NSNumber)?.doubleValue,
                                 max: (o["max"] as? NSNumber)?.doubleValue, help: o["help"] as? String ?? "",
                                 choices: o["choices"] as? [String] ?? [],
                                 label: o["label"] as? String ?? k.replacingOccurrences(of: "_", with: " ").capitalized, list: o["list"] as? Bool ?? false, points: o["points"] as? Bool ?? false)
                }.sorted { (order.firstIndex(of: $0.key) ?? 99) < (order.firstIndex(of: $1.key) ?? 99) }
                let looks = (JSONValue(any: e["looks"]).array ?? []).compactMap(\.object).map { (name: $0["name"]?.string ?? "?", values: $0["values"]?.object ?? [:]) }
                return EffectInfo(name: e["name"] as? String ?? "?", description: e["description"] as? String ?? "",
                                  params: ps, timing: (JSONValue(any: e["timing"]).object ?? [:]),
                                  path: e["path"] as? String ?? "", draw: e["draw"] as? Bool ?? false, moves: e["moves"] as? Bool ?? false, looks: looks)
            }
        }
    }

    func save(_ name: String, _ stack: [JSONValue], behavior: Dict = [:], _ model: AppModel) async {
        do { presets = EffectPreset.parse(try await model.server.call(["cmd": "save_effect_preset", "name": name, "effects": stack.map(\.any), "behavior": JSONValue.object(behavior).any])["presets"]) }
        catch { model.alert("Couldn't save the preset", error.localizedDescription) }
    }

    func remove(_ p: EffectPreset, _ model: AppModel) {
        do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p.path), resultingItemURL: nil); load(model, force: true) }
        catch { model.alert("Couldn't remove the preset", error.localizedDescription) }
    }

    func info(_ name: String) -> EffectInfo? { effects.first { $0.name == name } }
}

/// The effects of a layer, one under another: each one is a block of its own settings with the moment it answers to.
/// `inside`: the list of a slide or the project that goes to every layer in it (`inside_effects`).
struct EffectsSection: View {
    var inside = false
    var of: Layer.ID? = nil   // with `inside`: the slide; nil: what is open
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @ObservedObject private var catalog = EffectCatalog.shared
    @State private var open: Set<Int> = []

    private var key: String { inside ? "inside_effects" : "effects" }
    private var stack: [JSONValue] { d[key]?.array ?? [] }
    /// What the open slide gives to everything in it, this layer included.
    private var given: [Dict] {
        guard !inside, !["lyrics", "flight"].contains(d["type"]?.string ?? "") else { return [] }
        return EffectSets.unfolded(model.scene.props["inside_effects"]?.array ?? [], sets).compactMap { $0.object }.filter { $0["off"] != .bool(true) }
    }
    private var has: Set<String>? {
        if inside, of == nil { return model.insideMoments }
        guard let i = inside ? model.scene.layers.firstIndex(where: { $0.id == of }) : model.selectedIndex else { return nil }
        let l = model.layout[safe: i]
        return inside ? l?.insideMoments : l?.moments
    }

    private var list: EffectList { EffectList(model: model, inside: inside, of: of, d: $d) }
    private var sets: Dict { list.sets }
    private var all: [Dict] { list.all }
    private var kind: String? { list.kind }

    private func change(_ n: String, _ f: (inout [Dict]) -> Void) { open = []; list.change(n, f) }

    private func makeSet() {
        guard let n = model.askText("Make a Linked Set", info: "The effects here become a set of this project. Put it on other layers from Presets: a change is then seen in all of them.", value: "") else { return }
        open = []; list.makeSet(n)
    }

    private var box: LayerBox? { inside ? nil : model.selectedIndex.flatMap { model.layout[safe: $0] } }
    /// The named points effects can use here: the layer's own, or those of everything inside.
    private var points: [String] {
        guard inside else { return FigurePoints.names(d) }
        let layers = of == nil ? model.scene.layers.map(\.d) : (d["layers"]?.array ?? []).compactMap(\.object)
        return Set(layers.flatMap(FigurePoints.names)).sorted()
    }
    private var words: Bool { !inside && d["type"] == .string("lyrics") }

    private func entry(_ i: Int) -> Binding<Dict> {
        Binding(get: { stack[safe: i]?.object ?? [:] },
                set: { v in var a = stack; if a.indices.contains(i) { a[i] = .object(v); d[key] = .array(a) } })
    }

    var body: some View {
        Section {
            ForEach(given.filter { g in !all.contains { $0["effect"] == g["effect"] } }, id: \.self) { g in
                let n = g["effect"]?.string ?? "?"
                HStack {
                    Toggle("", isOn: Binding(get: { true }, set: { _ in put(["effect": .string(n), "off": .bool(true)]) })).labelsHidden().controlSize(.mini)
                    Text(catalog.info(n)?.title ?? n)
                    Spacer()
                    if let why = Moments.missing(g, usual: catalog.info(n)?.timing["when"]?.string ?? "always", has) { Text(why).font(.caption).foregroundStyle(.orange) }
                    Button("Its Own Settings") { put(g); open.insert(stack.count - 1) }
                        .controlSize(.small)
                }
                .help("Set for everything inside \(model.openName). Off: not on this layer.")
            }
            if words, let own = box?.implied, !all.contains(where: { $0["effect"] == own["effect"] }) {
                HStack {
                    Toggle("", isOn: Binding(get: { true }, set: { _ in put(["effect": own["effect"] ?? .null, "off": .bool(true)]) })).labelsHidden().controlSize(.mini)
                    Text("Bounce")
                    Spacer()
                    Text("words bob by themselves").font(.caption).foregroundStyle(.secondary)
                    Button("Its Own Settings") { put(own); open.insert(stack.count - 1) }.controlSize(.small)
                }
                .help("Words bob a little on every beat. Off: they stand still. Its own settings: how, when and which words.")
            }
            ForEach(Array(stack.indices), id: \.self) { i in
                if let n = stack[i].object?["set"]?.string {
                    EffectSetRow(name: n, places: places[n] ?? 1, known: sets[n] != nil, detach: { open = []; list.takeOff(i, keep: true) },
                                 save: { save(EffectSets.effects(of: stack[i].object ?? [:], sets).map { .object($0) }, name: n, kind.flatMap { k in EffectSets.behavior(k, of: stack[i].object ?? [:], sets).map { [k: .object($0)] } } ?? [:]) },
                                 remove: { open = []; list.takeOff(i, keep: false) }) { choose { fx in change(n) { $0.append(["effect": .string(fx.name)]) } } }
                    let rows = EffectSets.effects(of: stack[i].object ?? [:], sets)
                    ForEach(Array(rows.indices), id: \.self) { j in
                        let at = 1000 * (i + 1) + j, here = list.onlyHere(i, j)
                        EffectRow(e: list.entry(i, j), info: catalog.info(rows[j]["effect"]?.string ?? ""), has: has, inside: inside, roles: words ? box?.roles ?? [] : nil, points: points, only: here,
                                  expanded: Binding(get: { open.contains(at) }, set: { if $0 { open.insert(at) } else { open.remove(at) } }),
                                  up: j > 0 && !here.wrappedValue ? { change(n) { $0.swapAt(j, j - 1) } } : nil,
                                  down: j < rows.count - 1 && !here.wrappedValue ? { change(n) { $0.swapAt(j, j + 1) } } : nil,
                                  remove: here.wrappedValue ? nil : { change(n) { $0.remove(at: j) } })
                            .padding(.leading, 14)
                    }
                } else {
                EffectRow(e: entry(i), info: catalog.info(stack[i].object?["effect"]?.string ?? ""), has: has, inside: inside, roles: words ? box?.roles ?? [] : nil, points: points,
                          expanded: Binding(get: { open.contains(i) }, set: { if $0 { open.insert(i) } else { open.remove(i) } }),
                          up: i > 0 ? { move(i, -1) } : nil, down: i < stack.count - 1 ? { move(i, 1) } : nil,
                          remove: { remove(i) })
                }
            }
            Menu("Add Effect") {
                choose(add)
                Divider()
                Button("Reload Library") { catalog.load(model, force: true) }
                if let dir = catalog.dir {
                    Button("Open My Effects Folder") {
                        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
                    }
                }
            }
            Menu("Presets") {
                if !sets.isEmpty {
                    Section("In this project") {
                        ForEach(sets.keys.sorted(), id: \.self) { n in
                            Button { open = []; list.link(n) } label: { label(n, EffectSets.effects(sets[n]), places[n].map { $0 == 1 ? "1 place" : "\($0) places" } ?? "not used") }
                                .disabled(stack.contains { $0.object?["set"] == .string(n) })
                        }
                    }
                }
                if !catalog.presets.isEmpty {
                    Section("From the library") { ForEach(catalog.presets) { p in Button { open = []; list.bring(p) } label: { label(p.name, p.effects) } } }
                }
                Divider()
                Button("Make a Linked Set of These Effects…") { makeSet() }.disabled(!stack.contains { $0.object?["set"] == nil })
                Button("Save These Effects to the Library…") { save(all.map { .object($0) }, name: "", kind.map { [$0: .object(list.behaviorNow($0))] } ?? [:]) }.disabled(stack.isEmpty)
                if sets.keys.contains(where: { places[$0] == nil }) { Button("Remove Unused Sets from the Project") { list.write(stack, sets: sets.filter { places[$0.key] != nil }) } }
                let mine = catalog.presets.filter { !$0.builtin }
                if !mine.isEmpty { Menu("Move from the Library to Trash") { ForEach(mine) { p in Button(p.name) { catalog.remove(p, model) } } } }
            }
            .help("Effects with their settings under a name. Inside a project a set is linked: change it in one place, it changes in all. From the library a project gets a copy, so other projects stay as they are.")
        } header: {
            Text(inside ? "Effects on Everything Inside" : "Effects")
        } footer: {
            if inside { Text("Each layer inside gets them, a background that fills the frame does not. A layer can switch one off or have its own.").font(.caption) }
            else if !stack.isEmpty { Text("They add up, top to bottom. Beat timing follows the song's beats.").font(.caption) }
        }
        .onAppear { catalog.load(model) }
    }

    private var places: [String: Int] { EffectSets.places(model.project.json) }

    private func label(_ name: String, _ effects: [Dict], _ more: String? = nil) -> Text {
        let list = effects.map { e in let n = e["effect"]?.string ?? "?"; return catalog.info(n)?.title ?? n }.joined(separator: ", ")
        return Text(name) + Text("  " + list + (more.map { " · " + $0 } ?? "")).foregroundColor(.secondary)
    }

    @ViewBuilder private func choose(_ add: @escaping (EffectInfo) -> Void) -> some View {
        Section("Around the figure") { choices(add) { $0.draw && !$0.moves } }
        Section("Moves the figure and brings it back") { choices(add, \.moves) }
        Section(inside ? "Over each layer" : "Over the whole layer") { choices(add) { !$0.draw } }
    }

    private func choices(_ add: @escaping (EffectInfo) -> Void, _ kind: (EffectInfo) -> Bool) -> some View {
        ForEach(catalog.effects.filter(kind)) { fx in
            Button { add(fx) } label: { Text(fx.title) + Text("  " + fx.description).foregroundColor(.secondary) }
        }
    }

    private func save(_ s: [JSONValue], name: String, _ behavior: Dict) {
        guard let n = model.askText("Save to the Library", info: "The effects with all their settings, for any project. A name you have already used: it is replaced, projects that have it stay as they are.", value: name) else { return }
        Task { await catalog.save(n, s, behavior: behavior, model) }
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

/// The moments effects answer to, and which of them there are for a layer (the engine says so: Layer.has in motion/scene.py).
enum Moments {
    static let own = ["in", "out", "pose", "line", "line_out"]
    private static let ofWords = ["in": "A word is sung", "out": "A word goes", "line": "A line begins", "line_out": "A line goes", "change": "A word is sung or goes"]
    private static func areWords(_ has: Set<String>?) -> Bool { has?.contains("line") ?? false }
    private static let names = ["in": "It comes", "out": "It goes", "pose": "A new pose", "land": "It lands after a jump", "beat": "On the beat", "at": "At times", "always": "Always"]

    static func name(_ when: String, _ has: Set<String>?) -> String {
        if areWords(has), let n = ofWords[when] { return n }
        guard when == "change" else { return names[when] ?? ofWords[when] ?? when }
        let parts = own.filter { has?.contains($0) ?? true }.compactMap { ["in": "comes", "out": "goes", "pose": "changes its pose"][$0] }
        return "It " + (parts.count < 2 ? parts.first ?? "comes, goes or changes its pose" : parts.dropLast().joined(separator: ", ") + " or " + parts.last!)
    }

    /// What to choose from. The chosen one stays in the list even when there is no such moment. nil: not known yet, all of them.
    static func list(_ has: Set<String>?, chosen: String) -> [String] {
        let some = own.filter { has?.contains($0) ?? !$0.hasPrefix("line") }
        var l = some.count > 1 ? ["change"] + some : chosen == "change" && !some.isEmpty ? ["change"] : some   // one thing is not said twice
        if has?.contains("land") ?? false { l.append("land") }
        if has?.contains("beat") ?? true { l.append("beat") }
        l += ["at", "always"]
        if !l.contains(chosen) { l.insert(chosen, at: 0) }
        return l
    }

    /// Why an effect draws nothing, or nil.
    static func missing(_ e: Dict, usual: String, _ has: Set<String>?, inside: Bool = false) -> String? {
        guard let has, e["off"] != .bool(true) else { return nil }
        let when = e["when"]?.string ?? usual
        if let s = e["sections"]?.array, !s.isEmpty, !has.contains("section") { return has.contains("beat") ? "the song has no sections" : "no song here" }
        switch when {
        case "pose": return has.contains("pose") ? nil : "no poses here"
        case "in": return has.contains("in") ? nil : "nothing comes here"
        case "out": return has.contains("out") ? nil : inside ? "nothing goes away here" : "it stays to the end"
        case "land": return has.contains("land") ? nil : "no jump here, add a Bounce"
        case "line", "line_out": return has.contains(when) ? nil : "no lines of a song here"
        case "change": return has.isDisjoint(with: own) ? "nothing changes here" : nil
        case "beat": return has.contains("beat") ? nil : "no song here"
        case "at": return (e["at"]?.array ?? []).isEmpty ? "no times yet" : nil
        default: return nil
        }
    }
}

struct EffectRow: View {
    @Binding var e: Dict
    let info: EffectInfo?
    var has: Set<String>? = nil   // the moments there are
    var inside = false
    var roles: [String]? = nil    // lyrics: the roles there are
    var points: [String] = []     // the named points of the figure
    var only: Binding<Bool>? = nil   // in a linked set: changes stay in this place
    @Binding var expanded: Bool
    let up: (() -> Void)?
    let down: (() -> Void)?
    let remove: (() -> Void)?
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
            if let only {
                Toggle("Only here", isOn: only)
                    .help("On: what you change stays in this place, everything else still comes from the set. Off: as in the set, and a change is a change in all its places.")
            }
            if info?.draw != true { slider("Amount", key: "amount", def: def("amount")?.double ?? 1, range: 0...1) }
            Picker("When", selection: when) {
                ForEach(Moments.list(info?.moves == true ? has?.subtracting(["land"]) : has, chosen: when.wrappedValue), id: \.self) { Text(Moments.name($0, has)).tag($0) }
            }
            .help("Only what happens here is in the list. It comes: where it lands or stops, if something moves it in.")
            if let missing {
                Text("Draws nothing now: \(missing). Its settings are kept, it works again when there is such a moment.").font(.caption).foregroundStyle(.orange)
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
                    let t = ((model.time) * 100).rounded() / 100
                    var a = (e["at"]?.array ?? []).compactMap { $0.double }
                    a.append(t)
                    e["at"] = .array(a.sorted().map { .number($0) })
                }
            }
            if when.wrappedValue != "always", info?.draw != true {
                NumField(label: "Duration, s", value: $e.num("duration", def("duration")?.double ?? 0.5))
            }
            if let roles, info?.draw == true {
                LabeledContent("Words") {
                    HStack(spacing: 4) {
                        ForEach(roles + chosen("roles").filter { !roles.contains($0) }, id: \.self) { r in
                            Button(r.capitalized) { toggle("roles", r) }.buttonStyle(.bordered).controlSize(.mini).tint(chosen("roles").contains(r) ? .accentColor : .gray)
                        }
                    }
                }
                .help("Only words of these roles (Words & Roles). None selected = every word.")
            }
            LabeledContent("Sections") {
                HStack(spacing: 4) {
                    ForEach(Self.kinds, id: \.0) { k, label in
                        let sel = (e["sections"]?.array ?? []).contains(.string(k))
                        Button(label) { toggle("sections", k) }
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
                if let remove { Button(role: .destructive) { remove() } label: { Image(systemName: "trash") } }
            }
            .buttonStyle(.borderless)
        } label: {
            HStack {
                Toggle("", isOn: on).labelsHidden().controlSize(.mini)
                Text(info?.title ?? name)
                if only?.wrappedValue == true { Text("only here").font(.caption).foregroundStyle(Color.accentColor) }
                Spacer()
                if let missing { Label(missing, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange) }
                else { Text(summary).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var missing: String? { Moments.missing(e, usual: def("when")?.string ?? "always", has, inside: inside) }

    private var summary: String {
        var s: String
        switch when.wrappedValue {
        case "beat":
            let n = Int(e["every"]?.double ?? def("every")?.double ?? 1)
            s = (n == 1 ? "every " : "every \(n) ") + (strong ? "bar" : "beat") + (n == 1 ? "" : "s")
        case "at": s = "\((e["at"]?.array ?? []).count) times"
        case "change", "in", "out", "pose", "land", "line", "line_out":
            s = Moments.name(when.wrappedValue, has).replacingOccurrences(of: "It ", with: "").replacingOccurrences(of: "A new", with: "new").replacingOccurrences(of: "A ", with: "a ")
        default: s = "always"
        }
        if let secs = e["sections"]?.array, !secs.isEmpty { s += " · " + secs.compactMap { $0.string }.joined(separator: ", ") }
        if roles != nil, !chosen("roles").isEmpty { s += " · " + chosen("roles").joined(separator: ", ") }
        return s
    }

    /// The ready kind these settings are, or "" when they were changed by hand.
    private func look(_ info: EffectInfo) -> String {
        info.looks.first { l in info.params.allSatisfy { p in (e[p.key] ?? p.def) == (l.values[p.key] ?? p.def) } }?.name ?? ""
    }

    private func chosen(_ key: String) -> [String] { (e[key]?.array ?? []).compactMap(\.string) }

    private func toggle(_ key: String, _ k: String) {
        var a = e[key]?.array ?? []
        if let i = a.firstIndex(of: .string(k)) { a.remove(at: i) } else { a.append(.string(k)) }
        e[key] = a.isEmpty ? nil : .array(a)
    }

    @ViewBuilder private func param(_ p: EffectInfo.Param) -> some View {
        let label = p.label
        if p.list {
            ColorList(value: Binding(get: { e[p.key] ?? p.def }, set: { e[p.key] = $0 == p.def ? nil : $0 })).help(p.help)
        } else if p.points {
            let usual = String(Int(p.def.double ?? 0)), now = e[p.key]?.string ?? e[p.key]?.double.map { String(Int($0)) } ?? usual, known = points + FigurePoints.sides
            Picker(label, selection: Binding(get: { now }, set: { v in e[p.key] = v == usual ? nil : Int(v).map { .number(Double($0)) } ?? .string(v) })) {
                ForEach(Array(p.choices.enumerated()), id: \.offset) { i, c in Text(c.capitalized).tag(String(i)) }
                if !points.isEmpty { Section("Points") { ForEach(points, id: \.self) { Text($0).tag($0) } } }
                Section("Sides") { ForEach(FigurePoints.sides, id: \.self) { Text($0.capitalized).tag($0) } }
                if Int(now) == nil, !known.contains(now) { Text(now + " (no such point here)").tag(now) }
            }
            .help(p.help + ". Your own points: Place Points… of the layer.")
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
