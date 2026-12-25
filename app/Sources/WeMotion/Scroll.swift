import SwiftUI

// MARK: - How a lyric line is shown: plates in a row, plates around a figure (motion/around.py) or a giant scrolling row (motion/scroll.py)

/// How a section or a line is shown: its `around:` or `scroll:` in the scene. The nearest of the two wins, so only one is kept.
enum LineStyle {
    static let modes = [("auto", "scroll: auto"), ("jump", "scroll: jump to each word"),
                        ("follow", "scroll: follow the voice"), ("steady", "scroll: steady speed")]
    static let short = ["jump": "jumps", "follow": "follows", "steady": "steady"]

    /// "off" = plates. YAML reads `off` as false and `on` as true.
    static func tag(_ v: JSONValue?) -> String {
        if let s = v?.string { return modes.contains { $0.0 == s } ? s : (["", "off", "plates"].contains(s) ? "off" : "auto") }
        return v == .bool(true) ? "auto" : "off"
    }

    static func section(_ d: Dict, _ kind: String) -> String { of(d["sections"]?.object?[kind]?.object) ?? "off" }

    /// around, off (plates) or a way of scrolling; nil = nothing is set here.
    private static func of(_ one: Dict?) -> String? {
        if one?["around"] == .bool(true) { return "around" }
        return one?["scroll"].map { tag($0) } ?? (one?["around"] == nil ? nil : "off")
    }

    static func setSection(_ d: inout Dict, _ kind: String, _ mode: String) {
        set(&d, "sections", kind, mode == "off" ? nil : .string(mode))
    }

    /// The line's own setting, or nil when it goes with its section.
    static func line(_ d: Dict, _ id: String) -> String? { of(d["lines"]?.object?[id]?.object) }

    /// The line is shown in another way than its section.
    static func differs(_ d: Dict, _ id: String, _ kind: String?) -> Bool { line(d, id).map { $0 != kind.map { section(d, $0) } ?? "off" } ?? false }

    static func setLine(_ d: inout Dict, _ id: String, _ mode: String?) { set(&d, "lines", id, mode.map { .string($0) }) }

    /// The first word on the right of the figure, nil = found by itself. The line's figure, nil = the layer's.
    static func setBreak(_ d: inout Dict, _ id: String, _ word: String?) { put(&d, "lines", id, "break", word.map { .string($0) }) }

    static func put(_ d: inout Dict, _ group: String, _ key: String, _ name: String, _ v: JSONValue?) {
        var all = d[group]?.object ?? [:]
        var one = all[key]?.object ?? [:]
        one[name] = v
        all[key] = one.isEmpty ? nil : .object(one)
        d[group] = all.isEmpty ? nil : .object(all)
    }

    private static func set(_ d: inout Dict, _ group: String, _ key: String, _ v: JSONValue?) {
        var all = d[group]?.object ?? [:]
        var one = all[key]?.object ?? [:]
        one["around"] = v == .string("around") ? .bool(true) : nil
        one["scroll"] = v == .string("around") ? nil : v
        all[key] = one.isEmpty ? nil : .object(one)
        d[group] = all.isEmpty ? nil : .object(all)
    }
}

/// Lyrics inspector: plates or a scrolling row, for each kind of section.
struct ScrollSection: View {
    @Binding var d: Dict

    static let kinds = LyricsSection.kinds + [("outro", "Outro")]

    var body: some View {
        Section("How lines are shown") {
            ForEach(Self.kinds, id: \.0) { kind, label in
                Picker(label, selection: Binding(get: { LineStyle.section(d, kind) },
                                                 set: { LineStyle.setSection(&d, kind, $0) })) {
                    Text("plates").tag("off")
                    Text("around a figure").tag("around")
                    ForEach(LineStyle.modes, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            if LineStyle.usesAround(d) { FigureRows(d: $d) }
            if LineStyle.usesScroll(d) {
                NumField(label: "Letter size, % of height", value: Binding(
                    get: { ((d["scroll_size"]?.double ?? 0.574) * 1000).rounded() / 10 },
                    set: { d["scroll_size"] = .number(min(max($0, 5), 100) / 100) }))
                NumField(label: "Height on screen, %", value: Binding(
                    get: { ((d["scroll_y"]?.double ?? 0.52) * 1000).rounded() / 10 },
                    set: { d["scroll_y"] = .number(min(max($0, 0), 100) / 100) }))
            }
            Text("Around a figure: the line is divided by a figure in the middle, its beginning on the left, its end on the right. Scroll: auto picks for every line: fast or long lines jump from word to word, slow short ones follow the voice or move at a steady speed. Single lines, and the place where a line is divided, can be changed in Words & Roles.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The small menu in front of a line in Words & Roles.
struct LineStyleMenu: View {
    let line: CastLine
    let own: String?
    var differs = false
    let set: (String?) -> Void

    private var label: String { line.around ? "around" : line.scroll == nil ? "plates" : LineStyle.short[line.mode ?? ""] ?? "scroll" }

    var body: some View {
        Menu {
            Picker("", selection: Binding(get: { own ?? "section" }, set: { set($0 == "section" ? nil : $0) })) {
                Text("like its section").tag("section")
                Text("plates").tag("off")
                Text("around a figure").tag("around")
                ForEach(LineStyle.modes, id: \.0) { m, name in
                    Text(m == "auto" ? name + (line.suggest.map { " (\(LineStyle.short[$0] ?? $0))" } ?? "") : name).tag(m)
                }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 3) {
                if line.scroll != nil && line.rushed { Image(systemName: "hare.fill").foregroundStyle(.orange) }
                Text(label).font(.caption.weight(differs ? .semibold : .regular))
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).opacity(0.7)
            }
            .linePill(differs)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(line.scroll != nil && line.rushed ? "The words go by too fast to read at this size. Plates suit this line better."
                                                : "How this line is shown: plates, around a figure or a scrolling row." + (differs ? " Colored: not like its section." : ""))
    }
}

extension View {
    /// A small button in front of a line, colored when the line goes its own way.
    func linePill(_ own: Bool) -> some View {
        padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(own ? Color.white : Color.primary)
            .background(own ? Color.accentColor : Color.secondary.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(own ? Color.clear : Color.secondary.opacity(0.4)))
            .contentShape(Capsule())
    }
}
