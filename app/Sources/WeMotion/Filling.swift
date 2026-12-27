import SwiftUI

// MARK: - What a frame of scattered figures is filled with (motion/filler.py): figures of the library, their colors, their part of all

/// One kind of figure. In the file all of them are one line: "blossom #F48FB1 #FFF6EC 70%, circle 30%".
struct Filling: Equatable {
    var name: String, colors: [String] = [], part: Double? = nil

    static func parse(_ text: String) -> [Filling] {
        text.split(separator: ",").compactMap { one in
            var f = Filling(name: ""), words: [Substring] = []
            for w in one.split(whereSeparator: \.isWhitespace) {
                if w.first == "#", [4, 7].contains(w.count), w.dropFirst().allSatisfy(\.isHexDigit) { f.colors.append(String(w)) }
                else if w.last == "%", let n = Double(w.dropLast()) { f.part = n } else { words.append(w) }
            }
            f.name = words.joined(separator: " "); return f.name.isEmpty ? nil : f
        }
    }

    static func text(_ all: [Filling]) -> String {
        all.map { f in ([f.name] + f.colors + (f.part.map { ["\(($0 * 10).rounded() / 10)".replacingOccurrences(of: ".0", with: "") + "%"] } ?? [])).joined(separator: " ") }.joined(separator: ", ")
    }

    /// The part of each as the engine takes it: what is left goes to those that say nothing.
    static func parts(_ all: [Filling]) -> [Double] {
        let left = all.filter { $0.part == nil }.count, rest = max(100 - all.compactMap(\.part).reduce(0, +), 0) / Double(max(left, 1))
        return all.map { $0.part ?? (rest > 0 ? rest : 1) }
    }

    /// A click takes a figure in or out; one always stays.
    static func toggle(_ all: [Filling], _ name: String) -> [Filling] {
        if all.contains(where: { $0.name == name }) { return all.count > 1 ? all.filter { $0.name != name }.map { var f = $0; f.part = nil; return f } : all }
        return (all + [Filling(name: name)]).map { var f = $0; f.part = nil; return f }
    }

    /// The part of one is changed, the others share the rest as before, so that it is always 100 %.
    static func share(_ all: [Filling], _ i: Int, _ v: Double) -> [Filling] {
        guard all.count > 1 else { return all }
        let now = parts(all), others = now.enumerated().filter { $0.offset != i }.map(\.element).reduce(0, +), v = min(max(v.rounded(), 1), 99)
        return all.enumerated().map { n, f in var f = f; f.part = n == i ? v : others > 0 ? now[n] / others * (100 - v) : (100 - v) / Double(all.count - 1); return f }
    }
}

struct FillingFields: View {
    var label = "Figures"
    var usual = "blossom"
    @Binding var text: String
    @EnvironmentObject var model: AppModel
    @ObservedObject private var catalog = ShapeCatalog.shared

    private var all: [Filling] { let f = Filling.parse(text); return f.isEmpty ? Filling.parse(usual) : f }
    private func put(_ f: [Filling]) { text = Filling.text(f) }

    var body: some View {
        let chosen = all, parts = Filling.parts(chosen)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label); Spacer()
                Button("Add…") { catalog.pick(model) { names in put(names.reduce(chosen) { now, n in now.contains { $0.name == n } ? now : Filling.toggle(now, n) }) } }
                    .help("Your own SVG or PNG. A drawing keeps its colors; an SVG stays sharp at any size")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 4)], spacing: 4) {
                ForEach(catalog.shapes) { s in
                    FigureTile(shape: s, on: chosen.contains { $0.name == s.name }) { put(Filling.toggle(chosen, s.name)) }
                        .contextMenu { Button("Only This One") { put([Filling(name: s.name)]) }; OwnFigureButtons(shape: s) }
                }
            }
        }
        .onAppear { catalog.load(model) }
        ForEach(Array(chosen.enumerated()), id: \.element.name) { i, f in
            let info = catalog.shapes.first { $0.name == f.name }
            HStack(spacing: 6) {
                if let info { FigureOutline(outlines: info.outlines).fill(.primary.opacity(0.75), style: FillStyle(eoFill: true)).frame(width: 18, height: 18) }
                Text(info == nil && !catalog.shapes.isEmpty ? "“\(f.name)” is not in the library" : f.name.capitalized).lineLimit(1)
                    .foregroundStyle(info == nil && !catalog.shapes.isEmpty ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                Spacer()
                if info?.takesColor ?? false { colors(chosen, i) }
            }
            if chosen.count > 1 {
                SliderField(label: "Part of all, %", value: Binding(get: { parts[safe: i] ?? 0 }, set: { put(Filling.share(chosen, i, $0)) }), range: 1...99, help: "How many of the figures are of this kind. The others share the rest")
            }
        }
    }

    /// Its colors, dealt to the figures in turn. None: the colors of the program, or of the drawing.
    @ViewBuilder private func colors(_ chosen: [Filling], _ i: Int) -> some View {
        ForEach(Array(chosen[i].colors.enumerated()), id: \.offset) { n, c in
            ColorPicker("Color \(n + 1)", selection: Binding(get: { Color(hex: c) }, set: { v in var a = chosen; a[i].colors[n] = String(v.hex.prefix(7)); put(a) }), supportsOpacity: false).labelsHidden()
                .contextMenu { Button("Remove This Color") { var a = chosen; a[i].colors.remove(at: n); put(a) } }
        }
        if chosen[i].colors.isEmpty { Text("usual colors").font(.caption).foregroundStyle(.secondary) }
        else { Button { var a = chosen; a[i].colors.removeLast(); put(a) } label: { Image(systemName: "minus") }.buttonStyle(.borderless).help("Take the last color away") }
        if chosen[i].colors.count < 5 {
            Button { var a = chosen; a[i].colors.append(["#F48FB1", "#FFF6EC", "#F6B93B", "#5EB1BF", "#E2725B"][a[i].colors.count]); put(a) } label: { Image(systemName: "plus") }.buttonStyle(.borderless).help("Another color for some of them")
        }
    }
}

/// The transition in which the figures of a frame cover the screen.
struct OvergrowParams: View {
    let info: PresetInfo
    @Binding var params: Dict

    static let names = ["end": "When the screen is full", "covered": "Full at, part of the time", "travel": "Spread over the screen, 0–1", "spin": "Turn while they grow, °", "flash": "Flash, 0–1",
                        "count": "How many", "size": "Size, px", "turn": "Lean, up to °", "halo": "Shadow between, 0–1", "seed": "Seed"]
    private static let own = ["count", "size", "turn", "halo", "seed"]      // only for figures that are not those of a frame

    private func field(_ key: String) -> some View {
        ForEach(info.params.filter { $0.key == key }, id: \.key) { p in
            if p.key == "end" { Picker(Self.names["end"]!, selection: $params.str("end", "burst")) { Text("burst apart").tag("burst"); Text("vanish at once").tag("vanish") } }
            else { NumField(label: Self.names[p.key] ?? p.key, value: $params.num(p.key, p.value.double ?? 0)) }
        }
    }

    var body: some View {
        let mine = !(params["fill"]?.string ?? "").isEmpty
        field("end")
        if params["end"]?.string != "vanish" { field("covered"); field("flash") }
        field("travel"); field("spin")
        Picker("Which figures", selection: Binding(get: { mine }, set: { params["fill"] = $0 ? .string("blossom") : nil })) {
            Text("of the frame before it").tag(false); Text("others").tag(true)
        }
        .help("Of the frame: those that lie around the thing before it, or in an empty frame that ends here. When there is no such frame, flowers are thrown over the screen")
        if mine { FillingFields(text: $params.str("fill", "blossom")); ForEach(Self.own, id: \.self) { field($0) } }
    }
}
