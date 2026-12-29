import SwiftUI

// MARK: - A frame of colored bands (motion/bands.py): its colors in one line, "#5B2333 #EB5681 none #F2A92B", from the picture outwards

enum Bands {
    static let none = "none", most = 12

    static func parse(_ text: String) -> [String] {
        text.split { $0.isWhitespace || $0 == "," }.map(String.init).filter { $0 == none || $0.first == "#" && [4, 7].contains($0.count) && $0.dropFirst().allSatisfy(\.isHexDigit) }
    }
    static func text(_ all: [String]) -> String { all.joined(separator: " ") }

    /// One band more at the outer side: a color that is not next to itself.
    static func more(_ all: [String], _ usual: [String]) -> [String] {
        let from = usual.filter { $0 != none }; guard all.count < most, !from.isEmpty else { return all }
        return all + [from.first { !all.contains($0) } ?? from.first { $0 != all.last && $0 != all.first } ?? from[0]]
    }

    /// They draw themselves around the thing and throw no shadow unless told so. Around torn pieces and a figure found in a clip they are an edge like the others.
    static func live(_ d: Dict) -> Bool {
        let o = d["outline"]?.object
        return FrameInfo.edge(d["edge"])["kind"] == .string("bands") && d["pieces"] == nil && !(d["type"] == .string("video") && o != nil && (o?["mask"]?.string ?? "auto") == "auto")
    }
}

/// A row of colors. A click changes one, its menu makes it empty, moves it or takes it away.
struct BandColorsField: View {
    let p: EffectInfo.Param
    @Binding var params: Dict
    let usual: String                // empty: without a choice they come from somewhere else, as in the transition
    static let sunset = "#2C8C8A #FFF6E2 #F3A92B #EE6B2D #E8567F #5B2333"

    private func put(_ all: [String]) { params[p.key] = .string(Bands.text(all)) }

    var body: some View {
        let own = params[p.key]?.string, all = Bands.parse(own ?? usual), start = Bands.parse(usual.isEmpty ? Self.sunset : usual)
        LabeledContent(p.label) {
            if all.isEmpty { Text("as the frame has them").foregroundStyle(.secondary); Button("Choose…") { put(start) } }
            else {
                Button { if all.count > 1 { put(all.dropLast()) } } label: { Image(systemName: "minus") }.buttonStyle(.borderless).disabled(all.count < 2).help("Take the outer band away")
                Button { put(Bands.more(all, start)) } label: { Image(systemName: "plus") }.buttonStyle(.borderless).disabled(all.count >= Bands.most).help("Another band outside")
                Menu {
                    Button("The Other Way Round") { put(all.reversed()) }
                    Button("Next Color First") { put(Array(all.dropFirst() + all.prefix(1))) }
                    Button(usual.isEmpty ? "As the Frame Has Them" : "Usual Colors") { params[p.key] = nil }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
        .help(p.help)
        if !all.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], alignment: .leading, spacing: 4) {
                ForEach(Array(all.enumerated()), id: \.offset) { i, c in swatch(all, i, c, start) }
            }
        }
    }

    @ViewBuilder private func swatch(_ all: [String], _ i: Int, _ c: String, _ start: [String]) -> some View {
        let change = { (v: String) in var a = all; a[i] = v; put(a) }
        Group {
            if c == Bands.none {
                Button { change(start.first { $0 != Bands.none } ?? "#FFFFFF") } label: { RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary, style: .init(lineWidth: 1, dash: [3])).frame(width: 38, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("An empty band, the ground is seen through it. Click for a color")
            } else {
                ColorPicker("Band \(i + 1)", selection: Binding(get: { Color(hex: c) }, set: { change(String($0.hex.prefix(7))) }), supportsOpacity: false).labelsHidden()
            }
        }
        .contextMenu {
            if c != Bands.none { Button("Empty Band") { change(Bands.none) } }
            Button("Move Inwards") { var a = all; a.swapAt(i, i - 1); put(a) }.disabled(i == 0)
            Button("Move Outwards") { var a = all; a.swapAt(i, i + 1); put(a) }.disabled(i == all.count - 1)
            Button("Remove This Band") { var a = all; a.remove(at: i); put(a) }.disabled(all.count < 2)
        }
    }
}
