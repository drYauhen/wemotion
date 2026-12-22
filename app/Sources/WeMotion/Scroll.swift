import SwiftUI

// MARK: - Scrolling lyric lines (motion/scroll.py): a giant row that moves through the frame instead of plates

/// How a section or a line is shown: the `scroll:` value in the scene.
enum LineStyle {
    static let modes = [("auto", "scroll: auto"), ("jump", "scroll: jump to each word"),
                        ("follow", "scroll: follow the voice"), ("steady", "scroll: steady speed")]
    static let short = ["jump": "jumps", "follow": "follows", "steady": "steady"]

    /// "off" = plates. YAML reads `off` as false and `on` as true.
    static func tag(_ v: JSONValue?) -> String {
        if let s = v?.string { return modes.contains { $0.0 == s } ? s : (["", "off", "plates"].contains(s) ? "off" : "auto") }
        return v == .bool(true) ? "auto" : "off"
    }

    static func section(_ d: Dict, _ kind: String) -> String { tag(d["sections"]?.object?[kind]?.object?["scroll"]) }

    static func setSection(_ d: inout Dict, _ kind: String, _ mode: String) {
        set(&d, "sections", kind, mode == "off" ? nil : .string(mode))
    }

    /// The line's own setting, or nil when it goes with its section.
    static func line(_ d: Dict, _ id: String) -> String? { d["lines"]?.object?[id]?.object?["scroll"].map { tag($0) } }

    static func setLine(_ d: inout Dict, _ id: String, _ mode: String?) { set(&d, "lines", id, mode.map { .string($0) }) }

    private static func set(_ d: inout Dict, _ group: String, _ key: String, _ v: JSONValue?) {
        var all = d[group]?.object ?? [:]
        var one = all[key]?.object ?? [:]
        one["scroll"] = v
        all[key] = one.isEmpty ? nil : .object(one)
        d[group] = all.isEmpty ? nil : .object(all)
    }
}

/// Lyrics inspector: plates or a scrolling row, for each kind of section.
struct ScrollSection: View {
    @Binding var d: Dict

    static let kinds = LyricsSection.kinds + [("outro", "Outro")]

    var body: some View {
        Section("Plates or scrolling line") {
            ForEach(Self.kinds, id: \.0) { kind, label in
                Picker(label, selection: Binding(get: { LineStyle.section(d, kind) },
                                                 set: { LineStyle.setSection(&d, kind, $0) })) {
                    Text("plates").tag("off")
                    ForEach(LineStyle.modes, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            if Self.kinds.contains(where: { LineStyle.section(d, $0.0) != "off" }) || d["lines"] != nil {
                NumField(label: "Letter size, % of height", value: Binding(
                    get: { ((d["scroll_size"]?.double ?? 0.574) * 1000).rounded() / 10 },
                    set: { d["scroll_size"] = .number(min(max($0, 5), 100) / 100) }))
                NumField(label: "Height on screen, %", value: Binding(
                    get: { ((d["scroll_y"]?.double ?? 0.52) * 1000).rounded() / 10 },
                    set: { d["scroll_y"] = .number(min(max($0, 0), 100) / 100) }))
            }
            Text("Auto picks for every line: fast or long lines jump from word to word, slow short ones follow the voice or move at a steady speed. Single lines can be changed in Words & Roles.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The small menu in front of a line in Words & Roles.
struct LineStyleMenu: View {
    let line: CastLine
    let own: String?
    let set: (String?) -> Void

    private var label: String { line.scroll == nil ? "plates" : LineStyle.short[line.mode ?? ""] ?? "scroll" }

    var body: some View {
        Menu {
            Picker("", selection: Binding(get: { own ?? "section" }, set: { set($0 == "section" ? nil : $0) })) {
                Text("like its section").tag("section")
                Text("plates").tag("off")
                ForEach(LineStyle.modes, id: \.0) { m, name in
                    Text(m == "auto" ? name + (line.suggest.map { " (\(LineStyle.short[$0] ?? $0))" } ?? "") : name).tag(m)
                }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 3) {
                if line.scroll != nil && line.rushed { Image(systemName: "hare.fill").foregroundStyle(.orange) }
                Text(label).font(.caption2.weight(own == nil ? .regular : .semibold))
            }
        }
        .menuStyle(.borderlessButton).fixedSize().frame(width: 84, alignment: .leading)
        .help(line.scroll != nil && line.rushed ? "The words go by too fast to read at this size. Plates suit this line better."
                                                : "How this line is shown: plates or a scrolling row")
    }
}
