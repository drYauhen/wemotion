import SwiftUI

// Linked sets of effects. The project keeps a set once, in `effect_sets: {name: {effects, relay, carousel}}`, and every list of effects
// names it with {set: name, own: {effect: what is different here}} (unfold in motion/effects.py). A set is changed from any of its places
// and changes in all of them, "Only here" keeps a change to one place. The library gives a project copies, never links.

enum EffectSets {
    static let behaviors = ["relay", "carousel"]   // whose settings a set may hold

    /// The name of an effect inside its set: "sparks", the second one "sparks 2".
    static func key(_ e: Dict) -> String { (e["effect"]?.string ?? "?") + (e["id"]?.double.map { " \(Int($0))" } ?? "") }

    static func merged(_ base: Dict, _ own: Dict) -> Dict { base.merging(own) { $1 }.filter { $0.value != .null } }

    /// What has to be written over `base` to get `e`. null: the set says it, this place does not.
    static func difference(_ e: Dict, from base: Dict) -> Dict {
        var out: Dict = [:]
        for k in Set(e.keys).union(base.keys) where e[k] != base[k] { out[k] = e[k] ?? .null }
        return out
    }

    /// Effects as a set keeps them: the second one of the same kind gets a number that stays when others go.
    static func numbered(_ list: [Dict]) -> [Dict] {
        var used: [String: Set<Int>] = [:]
        for e in list { if let id = e["id"]?.double { used[e["effect"]?.string ?? "?", default: []].insert(Int(id)) } }
        var plain: Set<String> = []
        return list.map { e in
            let n = e["effect"]?.string ?? "?"
            guard e["id"] == nil, !plain.insert(n).inserted else { return e }
            var e = e, id = 2; while used[n, default: []].contains(id) { id += 1 }
            used[n, default: []].insert(id); e["id"] = .number(Double(id)); return e
        }
    }

    static func effects(_ set: JSONValue?) -> [Dict] { (set?.object?["effects"]?.array ?? []).compactMap(\.object) }
    static func behavior(_ set: JSONValue?) -> Dict { (set?.object ?? [:]).filter { behaviors.contains($0.key) } }

    /// The effects of one place of a set, as they are there.
    static func effects(of ref: Dict, _ sets: Dict) -> [Dict] {
        let own = ref["own"]?.object ?? [:]
        return effects(sets[ref["set"]?.string ?? ""]).map { var e = merged($0, own[key($0)]?.object ?? [:]); e["id"] = nil; return e }
    }

    /// A list with the effects of its sets in place of their names: nothing in it is linked any more.
    static func unfolded(_ stack: [JSONValue], _ sets: Dict) -> [JSONValue] {
        stack.flatMap { v -> [JSONValue] in
            guard let r = v.object, r["set"] != nil else { return [v] }
            return effects(of: r, sets).map { .object($0) }
        }
    }

    /// A slide or a project with the sets in its own lists unfolded, the settings of its behavior included.
    static func detached(_ d: Dict, _ sets: Dict) -> Dict {
        var d = d
        for r in (d["inside_effects"]?.array ?? []).compactMap(\.object) { for k in behaviors where d[k] != nil { if let b = behavior(k, of: r, sets) { d[k] = .object(b) } } }
        for k in ["effects", "inside_effects"] { if let a = d[k]?.array { d[k] = .array(unfolded(a, sets)) } }
        for k in [AddOn.off, AddOn.insideOff] { if let o = d[k]?.object { d[k] = .object(detached(o, sets)) } }
        return d
    }

    /// The settings of a behavior one place of a set gives; nil: this set has none.
    static func behavior(_ kind: String, of ref: Dict, _ sets: Dict) -> Dict? {
        guard let b = sets[ref["set"]?.string ?? ""]?.object?[kind]?.object else { return nil }
        return merged(b, ref["own"]?.object?[kind]?.object ?? [:])
    }

    /// In how many places every set stands.
    static func places(_ project: Dict) -> [String: Int] {
        var out: [String: Int] = [:]
        func walk(_ d: Dict) {
            for k in ["effects", "inside_effects"] { for e in d[k]?.array ?? [] { if let n = e.object?["set"]?.string { out[n, default: 0] += 1 } } }
            for k in [AddOn.off, AddOn.insideOff] { if let o = d[k]?.object { walk(o) } }
            for l in d["layers"]?.array ?? [] { if let o = l.object { walk(o) } }
        }
        walk(project); for s in (project["shared"]?.object ?? [:]).values { walk(s.object ?? [:]) }
        return out
    }

    static func free(_ name: String, _ sets: Dict) -> String {
        var n = name, k = 2; while sets[n] != nil { n = "\(name) \(k)"; k += 1 }; return n
    }
}

/// What can be done to a list of effects: of a layer, or (`inside`) of a slide or the project for everything in it, then `d` holds what is in it.
@MainActor
struct EffectList {
    let model: AppModel
    var inside = false
    var of: Layer.ID? = nil
    @Binding var d: Dict

    var key: String { inside ? "inside_effects" : "effects" }
    var stack: [JSONValue] { d[key]?.array ?? [] }
    var sets: Dict { model.scene.effectSets }
    /// All the effects there are, those of linked sets included.
    var all: [Dict] { EffectSets.unfolded(stack, sets).compactMap(\.object) }
    /// The behavior of the slide whose settings a set may hold.
    var kind: String? { inside ? EffectSets.behaviors.first { d[$0] != nil } : nil }

    /// Writes the list, and the sets of the project where they change, in one go.
    func write(_ a: [JSONValue], sets s: Dict? = nil, behavior: Dict = [:]) {
        if inside {
            var v = d; v[key] = a.isEmpty ? nil : .array(a); if let s { v["effect_sets"] = s.isEmpty ? nil : .object(s) }
            for (k, b) in behavior where v[k] != nil { v[k] = b }
            d = v
        } else {
            if let s { model.scene.effectSets = s }
            d[key] = a.isEmpty ? nil : .array(a)
        }
    }

    /// Effect j of the set that stands at i, as it is here. A change goes into the set, or stays here when it has something of its own.
    func entry(_ i: Int, _ j: Int) -> Binding<Dict> {
        Binding(get: { EffectSets.effects(of: stack[safe: i]?.object ?? [:], sets)[safe: j] ?? [:] }, set: { v in
            guard var r = stack[safe: i]?.object, let n = r["set"]?.string, var s = sets[n]?.object, let base = EffectSets.effects(.object(s))[safe: j] else { return }
            var v = v, a = stack; v["id"] = base["id"]; let k = EffectSets.key(base)
            if var own = r["own"]?.object, own[k] != nil {
                own[k] = .object(EffectSets.difference(v, from: base)); r["own"] = .object(own); a[i] = .object(r); write(a)
            } else {
                var l = EffectSets.effects(.object(s)); l[j] = v; s["effects"] = .array(l.map { .object($0) })
                write(a, sets: sets.merging([n: .object(s)]) { $1 })
            }
        })
    }

    func onlyHere(_ i: Int, _ j: Int) -> Binding<Bool> {
        let r = stack[safe: i]?.object ?? [:], k = EffectSets.effects(sets[r["set"]?.string ?? ""])[safe: j].map(EffectSets.key) ?? ""
        return Binding(get: { r["own"]?.object?[k] != nil }, set: { on in
            var r = r, own = r["own"]?.object ?? [:], a = stack
            own[k] = on ? .object([:]) : nil; r["own"] = own.isEmpty ? nil : .object(own); a[i] = .object(r); write(a)
        })
    }

    func change(_ n: String, _ f: (inout [Dict]) -> Void) {
        guard var s = sets[n]?.object else { return }
        var l = EffectSets.effects(.object(s)); f(&l); s["effects"] = .array(EffectSets.numbered(l).map { .object($0) })
        write(stack, sets: sets.merging([n: .object(s)]) { $1 })
    }

    /// The set at i goes; with `keep` its effects stay as plain ones. The settings of the behavior stay either way.
    func takeOff(_ i: Int, keep: Bool) {
        guard let r = stack[safe: i]?.object else { return }
        var a = stack; a.replaceSubrange(i...i, with: keep ? EffectSets.unfolded([a[i]], sets) : [])
        var b: Dict = [:]; if let kind, let v = EffectSets.behavior(kind, of: r, sets) { b[kind] = .object(v) }
        write(a, behavior: b)
    }

    func link(_ n: String, adding set: JSONValue? = nil) {
        var s = sets; if let set { s[n] = set }
        var b: Dict = [:]
        if inside, let k = EffectSets.behavior(s[n]).keys.first {   // a slide without a behavior gets the one the set is for
            let now = of.map { id in model.scene.layers.first { $0.id == id }.map(model.behavior) ?? "" } ?? model.openBehavior
            if now.isEmpty { model.setBehavior(k, of: of) }
            b[k] = .object([:])
        }
        write(EffectPreset.link(n, onto: stack, s), sets: s, behavior: b)
    }

    /// A preset of the library becomes a set of the project; the same one is not brought twice.
    func bring(_ p: EffectPreset) {
        if sets[p.name] == p.set { link(p.name) } else { link(EffectSets.free(p.name, sets), adding: p.set) }
    }

    /// The effects here become a set of the project, with the settings of the behavior.
    func makeSet(_ n: String) {
        let name = EffectSets.free(n, sets); var s: Dict = ["effects": .array(EffectSets.numbered(all).map { .object($0) })], b: Dict = [:]
        if let kind { s[kind] = .object(behaviorNow(kind)); b[kind] = .object([:]) }
        write([.object(["set": .string(name)])], sets: sets.merging([name: .object(s)]) { $1 }, behavior: b)
    }

    func behaviorNow(_ k: String) -> Dict {
        stack.compactMap(\.object).compactMap { EffectSets.behavior(k, of: $0, sets) }.last ?? d[k]?.object ?? [:]
    }

    // the settings of a behavior that come from a set

    /// The place of the set that gives this behavior its settings.
    func linked(_ kind: String) -> Int? { stack.lastIndex { EffectSets.behavior(kind, of: $0.object ?? [:], sets) != nil } }

    func own(_ kind: String, _ i: Int, _ v: JSONValue?) {
        var a = stack; guard var r = a[safe: i]?.object else { return }
        var own = r["own"]?.object ?? [:]; own[kind] = v; r["own"] = own.isEmpty ? nil : .object(own); a[i] = .object(r); write(a)
    }

    func settings(_ kind: String) -> Binding<Dict> {
        Binding(get: { linked(kind).flatMap { EffectSets.behavior(kind, of: stack[$0].object ?? [:], sets) } ?? d[kind]?.object ?? [:] }, set: { v in
            guard let i = linked(kind), let r = stack[i].object, let n = r["set"]?.string, var s = sets[n]?.object else { d[kind] = .object(v); return }
            if r["own"]?.object?[kind] != nil { own(kind, i, .object(EffectSets.difference(v, from: s[kind]?.object ?? [:]))) }
            else { s[kind] = .object(v); write(stack, sets: sets.merging([n: .object(s)]) { $1 }) }
        })
    }
}

/// The head of a set in a list of effects: its name, where else it stands, and what can be done with it.
struct EffectSetRow<Adding: View>: View {
    let name: String
    let places: Int
    let known: Bool
    let detach: () -> Void
    let save: () -> Void
    let remove: () -> Void
    @ViewBuilder let adding: () -> Adding

    var body: some View {
        HStack {
            Image(systemName: "link").foregroundStyle(.secondary)
            Text(name).fontWeight(.semibold).lineLimit(1)
            Spacer()
            Text(!known ? "not in the project" : places == 1 ? "only here" : "\(places) places").font(.caption).foregroundStyle(known ? Color.secondary : .orange)
            Menu {
                Menu("Add an Effect to the Set") { adding() }
                Button("Save to the Library…", action: save)
                Button("Detach", action: detach)
                Divider()
                Button("Take Off", role: .destructive, action: remove)
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .help("A linked set: a change here is a change in all its places. “Only here” inside an effect keeps a change to this place. Detach: plain effects of its own.")
    }
}
