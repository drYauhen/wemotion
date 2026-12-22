import SwiftUI

// MARK: - Collage motion (motion/collage.py): one setting on a slide moves all its layers, whatever the design is

struct CollageCatalog {
    var enter: [PresetInfo] = [], middle: [PresetInfo] = [], out: [PresetInfo] = []
    subscript(_ key: String) -> [PresetInfo] { key == "in" ? enter : key == "middle" ? middle : out }
}

enum CollageMotion {
    static let parts = [("in", "Comes in"), ("middle", "In the middle"), ("out", "Leaves")]
    static let titles = ["one_by_one": "One by one", "jump_and_fill": "Jump, then fill", "fly_together": "Fly together",
                         "burst_and_back": "Burst and back", "burst": "Burst"]
    static let labels = ["pace": "Lands", "missing": "Comes later, %", "time": "Flight, s", "away": "Whole again after, s"]
    static let paces = ["auto": "faster and faster", "beat": "on every beat", "half": "twice a beat", "quarter": "four times a beat"]

    /// Chooses a motion for one part of the slide; "" takes it away and leaves nothing behind.
    static func set(_ d: inout Dict, _ part: String, _ name: String) {
        var c = d["collage"]?.object ?? [:]
        c[part] = name.isEmpty ? nil : .object(["preset": .string(name)])
        d["collage"] = c.isEmpty ? nil : .object(c)
    }

    static func name(_ d: Dict, _ part: String) -> String { d["collage"]?.object?[part]?.object?["preset"]?.string ?? "" }
}

/// Inspector of a slide: how the collage in it comes together, bursts and leaves.
struct CollageSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Collage Motion") {
            ForEach(CollageMotion.parts, id: \.0) { part, title in
                let list = model.catalog.collage[part], name = CollageMotion.name(d, part)
                Picker(title, selection: Binding(get: { name }, set: { CollageMotion.set(&d, part, $0) })) {
                    Text("—").tag("")
                    if !name.isEmpty, !list.contains(where: { $0.name == name }) { Text("missing: \(name)").tag(name) }
                    ForEach(list) { Text(CollageMotion.titles[$0.name] ?? $0.name).tag($0.name) }
                }
                if let info = list.first(where: { $0.name == name }) {
                    Text(info.doc).font(.caption).foregroundStyle(.secondary)
                    CollageParams(part: part, info: info, motion: $d.obj("collage").obj(part))
                }
            }
            if d["collage"] != nil {
                NumField(label: "Seed", value: $d.num("seed", 1)).help("Another number throws the elements differently")
            } else {
                Text("Moves all the layers of this slide, whatever the design is. The background stays.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct CollageParams: View {
    let part: String
    let info: PresetInfo
    @Binding var motion: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        if part != "in" {
            let length = model.selectedIndex.map { model.scene.layers[$0].slideDuration } ?? 3
            Toggle("At a time of its own", isOn: Binding(
                get: { motion["at"] != nil },
                set: { motion["at"] = $0 ? .number(((part == "out" ? max(length - 1, 0) : length / 2) * 100).rounded() / 100) : nil }))
                .help("Off: on a beat, " + (part == "out" ? "just before the end of the slide" : "in the middle of the slide"))
            if motion["at"] != nil { NumField(label: "Seconds from the slide's start", value: $motion.num("at", 0)) }
        }
        let params = $motion.obj("params")
        ForEach(info.params, id: \.key) { p in
            if p.key == "pace" {
                Picker(CollageMotion.labels[p.key]!, selection: params.str(p.key, p.value.string ?? "auto")) {
                    ForEach(info.choices[p.key] ?? [], id: \.self) { Text(CollageMotion.paces[$0] ?? $0).tag($0) }
                }
                .help("On the beats of the song; without a song, a beat is half a second")
            } else if p.key == "missing" {
                NumField(label: CollageMotion.labels[p.key]!, value: Binding(
                    get: { ((params.wrappedValue[p.key]?.double ?? p.value.double ?? 0.35) * 100).rounded() },
                    set: { params.wrappedValue[p.key] = .number(min(max($0, 5), 90) / 100) }))
            } else {
                NumField(label: CollageMotion.labels[p.key] ?? p.key, value: params.num(p.key, p.value.double ?? 0))
            }
        }
    }
}

extension AppModel {
    /// The open slide moves as a collage.
    var insideCollage: Bool {
        guard let o = trail.last else { return false }
        return o.doc.layers.first { $0.id == o.id }?.d["collage"] != nil
    }
}

/// Inspector of a layer inside a collage: its part in the motion.
struct ElementSection: View {
    @Binding var d: Dict

    var body: some View {
        Section("In the Collage") {
            Picker("Comes", selection: Binding(get: { d["in_collage"]?.string ?? "" }, set: { d["in_collage"] = $0.isEmpty ? nil : .string($0) })) {
                Text("with the others").tag(""); Text("last").tag("last"); Text("does not move").tag("still")
            }
            .help("Last: after all the others, with what lies on it. Does not move: it is there from the start, like the background.")
        }
    }
}
