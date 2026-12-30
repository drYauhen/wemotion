import SwiftUI
import AppKit

/// One effect of the library (motion/effects/*.yaml or <library>/Effects): its params, ready kinds and default timing.
/// `draw`: drawn around the figure from its outline (flash, sparks) or, with `moves`, a movement of the figure in its place (bounce, sway, spin, flicker), or of one part of a drawing; the others are filters over the whole layer.
struct EffectInfo: Identifiable {
    struct Param { let key: String; let def: JSONValue; let min: Double?; let max: Double?; let help: String; let choices: [String]
        let label: String; let list: Bool
        var points = false       // it can also be the name of a point of the figure
        var kind = ""            // "colors": several colors in one line
        var when: [String: [String]] = [:]     // matters only while another setting has one of these values; "a|b" = one of the two

        /// Whether it does anything with the settings there are; `usual` gives those that are not set.
        func matters(_ now: Dict, _ all: [Param]) -> Bool {
            when.allSatisfy { keys, values in keys.split(separator: "|").contains { k in (now[String(k)] ?? all.first { $0.key == k }?.def)?.string.map(values.contains) ?? false } }
        }

        /// As the engine tells it.
        init(_ key: String, _ p: Dict) {
            self.init(key: key, def: p["default"] ?? .null, min: p["min"]?.double, max: p["max"]?.double, help: p["doc"]?.string ?? "",
                      choices: p["choices"]?.array?.compactMap(\.string) ?? [], label: p["label"]?.string ?? key, list: false, kind: p["kind"]?.string ?? "",
                      when: (p["when"]?.object ?? [:]).mapValues { $0.array?.compactMap(\.string) ?? [] })
        }
        init(key: String, def: JSONValue, min: Double?, max: Double?, help: String, choices: [String], label: String, list: Bool, points: Bool = false, kind: String = "", when: [String: [String]] = [:]) {
            self.key = key; self.def = def; self.min = min; self.max = max; self.help = help; self.choices = choices; self.label = label; self.list = list; self.points = points; self.kind = kind; self.when = when
        }
    }
    let name: String
    let description: String
    let params: [Param]
    let timing: Dict
    let path: String
    let draw: Bool
    var moves = false
    var fits: [String] = []   // the moments it is best for, the best one first
    var needs: String? = nil
    var answers: [String] = []   // the only moments it does anything at; empty: at all of them
    let looks: [(name: String, values: Dict)]
    var id: String { name }
    /// What it cannot do without and does not find here, or nil.
    func misses(_ has: Set<String>?) -> String? { needs.flatMap { n in has?.contains(n) ?? true ? nil : n == "depth" ? "pictures only" : "needs \(n)" } }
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
            Moments.known = MomentInfo.parse(r["events"]); Moments.roles = r["roles"] as? [String: String] ?? [:]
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
                                  path: e["path"] as? String ?? "", draw: e["draw"] as? Bool ?? false, moves: e["moves"] as? Bool ?? false,
                                  fits: e["fits"] as? [String] ?? [], needs: e["needs"] as? String, answers: e["answers"] as? [String] ?? [], looks: looks)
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
struct EffectRows: View {
    var inside = false
    var of: Layer.ID? = nil   // with `inside`: the slide; nil: what is open
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @ObservedObject private var catalog = EffectCatalog.shared
    @State private var open: Set<Int> = []

    private var key: String { inside ? "inside_effects" : "effects" }
    private var stack: [JSONValue] { d[key]?.array ?? [] }
    /// What the open slide gives to everything in it, this layer included.
    static func given(_ d: Dict, _ model: AppModel) -> [Dict] {
        guard !["lyrics", "flight"].contains(d["type"]?.string ?? "") else { return [] }
        return EffectSets.unfolded(model.scene.props["inside_effects"]?.array ?? [], model.scene.effectSets).compactMap { $0.object }.filter { $0["off"] != .bool(true) }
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

    /// Each effect and each preset, for + Add.
    static func offers(_ list: EffectList, _ has: Set<String>?) -> [AddOn.Choice] {
        let catalog = EffectCatalog.shared, (fit, other) = Moments.sorted(catalog.effects, has)
        func names(_ e: [Dict]) -> String { e.map { let n = $0["effect"]?.string ?? "?"; return catalog.info(n)?.title ?? n }.joined(separator: ", ") }
        return (fit + other).map { fx in
            .init(title: fx.title, help: (fx.misses(has).map { $0 + " · " } ?? "") + fx.description) { _ in list.write(list.stack + [.object(Moments.fresh(fx, has))]) }
        } + list.sets.keys.sorted().filter { n in !list.stack.contains { $0.object?["set"] == .string(n) } }.map { n in
            .init(title: n, help: "Set of this project: " + names(EffectSets.effects(list.sets[n]))) { _ in list.link(n) }
        } + catalog.presets.filter { list.sets[$0.name] == nil }.map { p in .init(title: p.name, help: "Preset: " + names(p.effects)) { _ in list.bring(p) } }
    }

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
    /// What an effect can be kept to: the roles of words, or what the layers are in a behavior.
    private var roles: [String]? {
        let r = !inside ? box?.roles : of == nil ? model.insideRoles : model.scene.layers.firstIndex { $0.id == of }.flatMap { model.layout[safe: $0]?.insideRoles }
        return words ? r ?? [] : r.flatMap { $0.isEmpty ? nil : $0 }
    }
    private var words: Bool { !inside && d["type"] == .string("lyrics") }

    /// What an effect can move by itself: the elements of a drawing.
    private var parts: [String] { !inside && d["type"] == .string("svg") ? model.svgInfo(d["src"]?.string ?? "").targets : [] }

    private func entry(_ i: Int) -> Binding<Dict> {
        Binding(get: { stack[safe: i]?.object ?? [:] },
                set: { v in var a = stack; if a.indices.contains(i) { a[i] = .object(v); d[key] = .array(a) } })
    }

    var body: some View {
        ForEach((inside ? [] : Self.given(d, model)).filter { g in !all.contains { $0["effect"] == g["effect"] && $0["part"] == nil } }, id: \.self) { g in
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
                             remove: { open = []; list.takeOff(i, keep: false) }) { choose { fx in change(n) { $0.append(Moments.fresh(fx, has)) } } }
                let rows = EffectSets.effects(of: stack[i].object ?? [:], sets)
                ForEach(Array(rows.indices), id: \.self) { j in
                    let at = 1000 * (i + 1) + j, here = list.onlyHere(i, j)
                    EffectRow(e: list.entry(i, j), info: catalog.info(rows[j]["effect"]?.string ?? ""), has: has, inside: inside, roles: roles, words: words, points: points, parts: parts, only: here,
                              expanded: Binding(get: { open.contains(at) }, set: { if $0 { open.insert(at) } else { open.remove(at) } }),
                              up: j > 0 && !here.wrappedValue ? { change(n) { $0.swapAt(j, j - 1) } } : nil,
                              down: j < rows.count - 1 && !here.wrappedValue ? { change(n) { $0.swapAt(j, j + 1) } } : nil,
                              remove: here.wrappedValue ? nil : { change(n) { $0.remove(at: j) } })
                        .padding(.leading, 14)
                }
            } else {
            EffectRow(e: entry(i), info: catalog.info(stack[i].object?["effect"]?.string ?? ""), has: has, inside: inside, roles: roles, words: words, points: points, parts: parts,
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
        if inside { Text("Each layer inside gets them, a background that fills the frame does not. A layer can switch one off or have its own.").font(.caption).foregroundStyle(.secondary) }
        else if !stack.isEmpty { Text("They add up, top to bottom. Beat timing follows the song's beats.").font(.caption).foregroundStyle(.secondary) }
    }

    private var places: [String: Int] { EffectSets.places(model.project.json) }

    private func label(_ name: String, _ effects: [Dict], _ more: String? = nil) -> Text {
        let list = effects.map { e in let n = e["effect"]?.string ?? "?"; return catalog.info(n)?.title ?? n }.joined(separator: ", ")
        return Text(name) + Text("  " + list + (more.map { " · " + $0 } ?? "")).foregroundColor(.secondary)
    }

    @ViewBuilder private func choose(_ add: @escaping (EffectInfo) -> Void) -> some View {
        let (fit, other) = Moments.sorted(catalog.effects, has)
        Section("Around the figure") { choices(add, fit.filter { $0.draw && !$0.moves }) }
        Section("Moves it in its place") { choices(add, fit.filter(\.moves)) }
        Section(inside ? "Over each layer" : "Over the whole layer") { choices(add, fit.filter { !$0.draw }) }
        if !other.isEmpty { Section("Nothing for them here yet") { choices(add, other) } }
    }

    /// The best ones for what happens here come first.
    private func choices(_ add: @escaping (EffectInfo) -> Void, _ list: [EffectInfo]) -> some View {
        ForEach(list) { fx in
            Button { add(fx) } label: { Text(fx.title) + Text("  " + (fx.misses(has).map { $0 + " · " } ?? "") + fx.description).foregroundColor(.secondary) }
        }
    }

    private func save(_ s: [JSONValue], name: String, _ behavior: Dict) {
        guard let n = model.askText("Save to the Library", info: "The effects with all their settings, for any project. A name you have already used: it is replaced, projects that have it stay as they are.", value: name) else { return }
        Task { await catalog.save(n, s, behavior: behavior, model) }
    }

    private func put(_ e: Dict) { d[key] = .array(stack + [.object(e)]) }
    private func add(_ fx: EffectInfo) { put(Moments.fresh(fx, has)); open.insert(stack.count - 1) }

    private func remove(_ i: Int) {
        var a = stack; a.remove(at: i)
        d[key] = a.isEmpty ? nil : .array(a)
        open = []
    }

    private func move(_ i: Int, _ by: Int) {
        var a = stack; a.swapAt(i, i + by); d[key] = .array(a); open = []
    }
}

/// Something an effect can answer to. The engine has the list (motion/events.py), with the names it goes by in the app.
struct MomentInfo: Equatable {
    let name: String, label: String, words: String, why: String   // words: on the words of a song; why: what to say where there is none
    let lasts: Bool                                               // it goes on for a while, and an effect as long as it does

    static func parse(_ any: Any?) -> [MomentInfo] {
        (any as? [[String: Any]] ?? []).map {
            let label = $0["label"] as? String ?? "?"
            return .init(name: $0["name"] as? String ?? "?", label: label, words: $0["words"] as? String ?? label, why: $0["why"] as? String ?? "", lasts: $0["lasts"] as? Bool ?? false)
        }
    }
}

/// The moments effects answer to, and which of them there are for a layer (the engine says so: Layer.has in motion/scene.py).
enum Moments {
    @MainActor static var known: [MomentInfo] = []       // comes with the effects of the library
    @MainActor static var roles: [String: String] = [:]
    static let changes = ["in", "out", "pose"]           // "change" is any of these
    private static let names = ["beat": "On the beat", "at": "At times", "always": "Always"]
    private static func areWords(_ has: Set<String>?) -> Bool { has?.contains("line") ?? false }

    @MainActor static func info(_ when: String) -> MomentInfo? { known.first { $0.name == when } }
    @MainActor static func lasts(_ when: String) -> Bool { info(when)?.lasts ?? false }
    @MainActor static func role(_ r: String) -> String { roles[r] ?? r.capitalized }

    @MainActor static func name(_ when: String, _ has: Set<String>?) -> String {
        if when == "change" {
            if areWords(has) { return "A word is sung or goes" }
            let parts = changes.filter { has?.contains($0) ?? true }.compactMap { ["in": "comes", "out": "goes", "pose": "changes its pose"][$0] }
            return "It " + (parts.count < 2 ? parts.first ?? "comes, goes or changes its pose" : parts.dropLast().joined(separator: ", ") + " or " + parts.last!)
        }
        return info(when).map { areWords(has) ? $0.words : $0.label } ?? names[when] ?? when
    }

    /// What to choose from. The chosen one stays in the list even when there is no such moment. nil: not known yet, all of them.
    @MainActor static func list(_ has: Set<String>?, chosen: String) -> [String] {
        let some = known.map(\.name).filter { has?.contains($0) ?? changes.contains($0) }, some3 = some.filter(changes.contains)
        let many = areWords(has) ? some.count > 1 : some3.count > 1      // one thing is not said twice
        var l = many ? ["change"] + some : chosen == "change" && !some3.isEmpty ? ["change"] + some.filter { !changes.contains($0) } : some
        if has?.contains("beat") ?? true { l.append("beat") }
        l += ["at", "always"]
        if !l.contains(chosen) { l.insert(chosen, at: 0) }
        return l
    }

    /// Whether there is such a moment. nil: not known yet.
    static func there(_ when: String, _ has: Set<String>?) -> Bool {
        guard let has, when != "always", when != "at" else { return true }
        return when == "change" ? !has.isDisjoint(with: changes) : has.contains(when)
    }

    /// Why an effect draws nothing, or nil.
    @MainActor static func missing(_ e: Dict, usual: String, _ has: Set<String>?, inside: Bool = false) -> String? {
        guard let has, e["off"] != .bool(true) else { return nil }
        let when = e["when"]?.string ?? usual
        if let s = e["sections"]?.array, !s.isEmpty, !has.contains("section") { return has.contains("beat") ? "the song has no sections" : "no song here" }
        if when == "at" { return (e["at"]?.array ?? []).isEmpty ? "no times yet" : nil }
        if there(when, has) { return nil }
        switch when {
        case "out": return inside ? "nothing goes away here" : info(when)?.why
        case "change": return "nothing changes here"
        case "beat": return "no song here"
        default: return info(when)?.why
        }
    }

    /// The effects that fit what happens to a layer, the best ones first, and the others.
    static func sorted(_ all: [EffectInfo], _ has: Set<String>?) -> (fit: [EffectInfo], other: [EffectInfo]) {
        guard has != nil else { return (all, []) }
        func place(_ e: EffectInfo) -> Int? { e.misses(has) == nil ? e.fits.firstIndex { there($0, has) } : nil }
        let fit = all.enumerated().compactMap { i, e in place(e).map { (p: $0, i: i, e: e) } }.sorted { ($0.p, $0.i) < ($1.p, $1.i) }.map(\.e)
        return (fit, all.filter { e in !fit.contains { $0.name == e.name } })
    }

    /// A new effect: when its usual moment is not here, the best one of those that are.
    static func fresh(_ fx: EffectInfo, _ has: Set<String>?) -> Dict {
        var e: Dict = ["effect": .string(fx.name)]
        if !there(fx.timing["when"]?.string ?? "always", has), let w = fx.fits.first(where: { there($0, has) }) { e["when"] = .string(w) }
        return e
    }
}

struct EffectRow: View {
    @Binding var e: Dict
    let info: EffectInfo?
    var has: Set<String>? = nil   // the moments there are
    var inside = false
    var roles: [String]? = nil    // the roles there are: of words, or in a behavior
    var words = false
    var points: [String] = []     // the named points of the figure
    var parts: [String] = []      // the elements of a drawing, one of them can move alone
    var only: Binding<Bool>? = nil   // in a linked set: changes stay in this place
    @Binding var expanded: Bool
    let up: (() -> Void)?
    let down: (() -> Void)?
    let remove: (() -> Void)?
    @EnvironmentObject var model: AppModel

    static let kinds = [("intro", "Intro"), ("verse", "Verse"), ("pre", "Pre-chorus"), ("chorus", "Chorus"),
                        ("bridge", "Bridge"), ("outro", "Outro")]

    private var name: String { e["effect"]?.string ?? "?" }
    private var part: String? { e["part"]?.string }
    private func def(_ k: String) -> JSONValue? { info?.timing[k] }
    private var strong: Bool { e["strong"].map { $0 == .bool(true) } ?? (def("strong") == .bool(true)) }
    private var when: Binding<String> { $e.str("when", def("when")?.string ?? "always") }
    private var on: Binding<Bool> {
        Binding(get: { e["off"] != .bool(true) }, set: { e["off"] = $0 ? nil : .bool(true) })
    }

    /// The playhead in the times of the effect: they count from the start of its layer.
    private var playhead: Double {
        let zero = inside ? 0 : model.selectedIndex.map { model.scene.span($0).lowerBound } ?? 0
        return ((model.time - zero) * 100).rounded() / 100
    }

    /// When a lasting effect begins or ends; empty: with the layer.
    private func moment(_ label: String, _ key: String, _ word: String) -> some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("", text: Binding(get: { e[key]?.double.map { String(format: "%g", $0) } ?? "" },
                                            set: { s in let v = Double(s.replacingOccurrences(of: ",", with: ".")); if let v { e[key] = .number(v) } else if s.trimmingCharacters(in: .whitespaces).isEmpty { e[key] = nil } }),
                          prompt: Text(word))
                    .multilineTextAlignment(.trailing).frame(width: 80)
                Button { e[key] = .number(playhead) } label: { Image(systemName: "arrow.down.to.line") }.buttonStyle(.borderless).help("Here, at the playhead")
            }
        }
        .help("Seconds from the start of the layer. Empty: as long as the layer is there.")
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
            if info?.moves == true, !parts.isEmpty || part != nil {
                Picker("Moves", selection: Binding(get: { part ?? "" }, set: { e["part"] = $0.isEmpty ? nil : .string($0) })) {
                    Text("the whole drawing").tag("")
                    ForEach(parts + (part.map { parts.contains($0) ? [] : [$0] } ?? []), id: \.self) { Text($0).tag($0) }
                }
                .help("One part of the drawing, by its name in the file, or all of a kind: .dot, circle. What goes over the edge of the drawing is cut off.")
            }
            Picker("When", selection: when) {
                let can = info?.answers ?? [], l = Moments.list(info?.moves == true ? has?.subtracting(["land"]) : has, chosen: when.wrappedValue).filter { can.isEmpty || can.contains($0) || $0 == when.wrappedValue }, long = l.filter(Moments.lasts)
                ForEach(l.filter { !long.contains($0) }, id: \.self) { Text(Moments.name($0, has)).tag($0) }
                if !long.isEmpty { Section("As long as it lasts") { ForEach(long, id: \.self) { Text(Moments.name($0, has)).tag($0) } } }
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
                    let t = playhead
                    var a = (e["at"]?.array ?? []).compactMap { $0.double }
                    a.append(t)
                    e["at"] = .array(a.sorted().map { .number($0) })
                }
            }
            if when.wrappedValue == "always", info?.draw != true || info?.moves == true {
                moment("From, s", "start", "its start"); moment("Until, s", "end", "its end")
                if info?.draw != true || info?.answers.isEmpty == false {      // a push or a whole turn has no half
                    NumField(label: "Comes over, s", value: $e.num("fade_in", 0)).help("It grows softly for so many seconds. 0: it is there at once.")
                    NumField(label: "Goes over, s", value: $e.num("fade_out", 0)).help("It goes away softly in its last seconds: a grey picture gets its colors back. 0: at once.")
                }
            }
            if when.wrappedValue != "always", !Moments.lasts(when.wrappedValue), info?.draw != true {
                NumField(label: "Duration, s", value: $e.num("duration", def("duration")?.double ?? 0.5))
            }
            if let roles, !words || info?.draw == true {
                LabeledContent(words ? "Words" : "Which") {
                    HStack(spacing: 4) {
                        ForEach(roles + chosen("roles").filter { !roles.contains($0) }, id: \.self) { r in
                            Button(Moments.role(r)) { toggle("roles", r) }.buttonStyle(.bordered).controlSize(.mini).tint(chosen("roles").contains(r) ? .accentColor : .gray)
                        }
                    }
                }
                .help(words ? "Only words of these roles (Words & Roles). None selected = every word." : "Only while it is this. None selected = all the time.")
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
            if info?.params.isEmpty == false { PartTitle(info?.moves == true ? "How it moves" : "How it looks", line: true) }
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
                Button("Reset") { let p = e["part"]; e = ["effect": .string(name)]; e["part"] = p }
                if let remove { Button(role: .destructive) { remove() } label: { Image(systemName: "trash") } }
            }
            .buttonStyle(.borderless)
        } label: {
            HStack {
                Toggle("", isOn: on).labelsHidden().controlSize(.mini)
                Text((info?.title ?? name) + (part.map { " · " + $0 } ?? ""))
                if only?.wrappedValue == true { Text("only here").font(.caption).foregroundStyle(Color.accentColor) }
                Spacer()
                if let missing { Label(missing, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange) }
                else { Text(summary).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var missing: String? { info?.misses(has) ?? Moments.missing(e, usual: def("when")?.string ?? "always", has, inside: inside) }

    private var summary: String {
        var s: String
        switch when.wrappedValue {
        case "beat":
            let n = Int(e["every"]?.double ?? def("every")?.double ?? 1)
            s = (n == 1 ? "every " : "every \(n) ") + (strong ? "bar" : "beat") + (n == 1 ? "" : "s")
        case "at": s = "\((e["at"]?.array ?? []).count) times"
        case "always": s = "always"
        default:
            s = Moments.name(when.wrappedValue, has).replacingOccurrences(of: "It ", with: "").replacingOccurrences(of: "A new", with: "new").replacingOccurrences(of: "A ", with: "a ").replacingOccurrences(of: "While", with: "while")
        }
        if let secs = e["sections"]?.array, !secs.isEmpty { s += " · " + secs.compactMap { $0.string }.joined(separator: ", ") }
        if roles != nil, !chosen("roles").isEmpty { s += " · " + chosen("roles").map { words ? $0 : Moments.role($0) }.joined(separator: ", ") }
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
            NamedColor(label, $e.str(p.key, hex)).help(p.help)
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
