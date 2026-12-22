import SwiftUI
import AppKit

// Image slicing: guides cut an image layer into a grid of regions, each animated on its own.
// Scene format (see motion/scene.py):
//   guides:  {h: [0.33, 0.66], v: [0.5]}   fractions of the image height / width
//   regions: [{in: {...}, idle: {...}, out: {...}}, ...]   row by row, top-left first; {} = same as layer

enum GuideAxis: String { case h, v }

extension Binding where Value == Dict {
    /// Guide positions (0..1) on one axis, kept sorted.
    func guides(_ axis: GuideAxis) -> [Double] {
        (wrappedValue["guides"]?.object?[axis.rawValue]?.array ?? []).compactMap { $0.double }.sorted()
    }

    func setGuides(_ axis: GuideAxis, _ values: [Double]) {
        var g = wrappedValue["guides"]?.object ?? [:]
        let clean = values.map { ($0 * 1000).rounded() / 1000 }.map { $0.clamped(0.001, 0.999) }.sorted()
        g[axis.rawValue] = clean.isEmpty ? nil : .array(clean.map { .number($0) })
        wrappedValue["guides"] = g.isEmpty ? nil : .object(g)
        if g.isEmpty { wrappedValue["regions"] = nil }
    }

    /// Adds a guide in the middle of the widest gap on that axis.
    func addGuide(_ axis: GuideAxis) {
        let edges = [0.0] + guides(axis) + [1.0]
        var best = (0.0, 1.0)
        for (a, b) in zip(edges, edges.dropFirst()) where b - a > best.1 - best.0 { best = (a, b) }
        setGuides(axis, guides(axis) + [(best.0 + best.1) / 2])
    }

    func moveGuide(_ axis: GuideAxis, index: Int, to value: Double) {
        var g = guides(axis)
        guard g.indices.contains(index) else { return }
        g[index] = value
        setGuides(axis, g)
    }

    func removeGuide(_ axis: GuideAxis, index: Int) {
        var g = guides(axis)
        guard g.indices.contains(index) else { return }
        g.remove(at: index)
        setGuides(axis, g)
    }

    var regionRows: Int { guides(.h).count + 1 }
    var regionCols: Int { guides(.v).count + 1 }
    var regionCount: Int { guides(.h).isEmpty && guides(.v).isEmpty ? 0 : regionRows * regionCols }

    /// Region i's own settings ({} when it follows the layer).
    func region(_ i: Int) -> Binding<Dict> {
        Binding<Dict>(
            get: { wrappedValue["regions"]?.array?[safe: i]?.object ?? [:] },
            set: { v in
                var a = wrappedValue["regions"]?.array ?? []
                while a.count <= i { a.append(.object([:])) }
                a[i] = .object(v)
                // drop trailing empty entries so the YAML stays short
                while let last = a.last, last.object?.isEmpty == true { a.removeLast() }
                wrappedValue["regions"] = a.isEmpty ? nil : .array(a)
            })
    }
}

/// Human name for region i of a rows × cols grid.
func regionName(_ i: Int, rows: Int, cols: Int) -> String {
    let r = i / cols, c = i % cols
    let rowName: String = {
        if rows == 1 { return "" }
        if r == 0 { return "top" }
        if r == rows - 1 { return "bottom" }
        return rows == 3 ? "middle" : "row \(r + 1)"
    }()
    let colName: String = {
        if cols == 1 { return "" }
        if c == 0 { return "left" }
        if c == cols - 1 { return "right" }
        return cols == 3 ? "center" : "column \(c + 1)"
    }()
    let parts = [rowName, colName].filter { !$0.isEmpty }
    return "Region \(i + 1)" + (parts.isEmpty ? "" : " — " + parts.joined(separator: " "))
}

// MARK: - Inspector

struct SlicesSection: View {
    @Binding var d: Dict

    var body: some View {
        Section {
            ForEach(Array(d.wrappedGuides(.h).enumerated()), id: \.offset) { i, _ in
                GuideRow(label: "Horizontal \(i + 1)", axis: .h, index: i, d: $d)
            }
            ForEach(Array(d.wrappedGuides(.v).enumerated()), id: \.offset) { i, _ in
                GuideRow(label: "Vertical \(i + 1)", axis: .v, index: i, d: $d)
            }
            HStack {
                Button("Add Horizontal") { $d.addGuide(.h) }
                Button("Add Vertical") { $d.addGuide(.v) }
            }
            if $d.regionCount > 0 {
                Text("\($d.regionCount) regions. Click a region on the canvas (or its row in the timeline) to give it its own animation.")
                    .font(.caption).foregroundStyle(.secondary)
                RegionButtons(d: $d)
            } else {
                Text("Guides cut the image into regions that animate separately — e.g. the top flies in from the right, the bottom from the left. Drag guides in the preview.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Slices")
        }
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    func wrappedGuides(_ axis: GuideAxis) -> [Double] {
        (self["guides"]?.object?[axis.rawValue]?.array ?? []).compactMap { $0.double }.sorted()
    }
}

struct GuideRow: View {
    let label: String
    let axis: GuideAxis
    let index: Int
    @Binding var d: Dict

    var body: some View {
        let value = Binding<Double>(get: { $d.guides(axis)[safe: index] ?? 0.5 },
                                    set: { $d.moveGuide(axis, index: index, to: $0) })
        HStack {
            Text(label).frame(width: 90, alignment: .leading)
            Slider(value: value, in: 0.01...0.99)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
            Button { $d.removeGuide(axis, index: index) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
        }
    }
}

struct RegionButtons: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let cols = $d.regionCols
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(0..<$d.regionRows, id: \.self) { r in
                GridRow {
                    ForEach(0..<cols, id: \.self) { c in
                        let i = r * cols + c
                        let own = !$d.region(i).wrappedValue.isEmpty
                        Button { model.selectedRegion = i } label: {
                            Text("\(i + 1)\(own ? " •" : "")").frame(maxWidth: .infinity)
                        }
                        .help(regionName(i, rows: $d.regionRows, cols: cols) + (own ? " — own animation" : " — same as layer"))
                    }
                }
            }
        }
    }
}

// MARK: - Preview overlay

/// Draws the selected image layer's bounds, guides (draggable) and region numbers over the preview.
struct SliceOverlay: View {
    @EnvironmentObject var model: AppModel
    let k: CGFloat   // preview points per scene pixel

    var body: some View {
        if let id = model.selection, let layer = model.scene.layers.first(where: { $0.id == id }),
           layer.type == "image", layer.d["pieces"] == nil, FigureSheet.windows(layer.d).isEmpty, let frame = model.imageFrame(layer) {
            let d = model.layerBinding(id)
            let r = CGRect(x: frame.minX * k, y: frame.minY * k, width: frame.width * k, height: frame.height * k)
            let hs = d.guides(.h), vs = d.guides(.v)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .stroke(Color.accentColor.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
                ForEach(Array(hs.enumerated()), id: \.offset) { i, g in
                    GuideHandle(axis: .h, rect: r) { y in
                        d.moveGuide(.h, index: i, to: Double((y - r.minY) / r.height))
                    } remove: { d.removeGuide(.h, index: i) }
                    .offset(x: r.minX, y: r.minY + r.height * g - 6)
                }
                ForEach(Array(vs.enumerated()), id: \.offset) { i, g in
                    GuideHandle(axis: .v, rect: r) { x in
                        d.moveGuide(.v, index: i, to: Double((x - r.minX) / r.width))
                    } remove: { d.removeGuide(.v, index: i) }
                    .offset(x: r.minX + r.width * g - 6, y: r.minY)
                }
                if !hs.isEmpty || !vs.isEmpty {
                    let ys = [0.0] + hs + [1.0], xs = [0.0] + vs + [1.0]
                    ForEach(0..<(ys.count - 1) * (xs.count - 1), id: \.self) { i in
                        let row = i / (xs.count - 1), col = i % (xs.count - 1)
                        Text("\(i + 1)")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.accentColor, in: Capsule())
                            .offset(x: r.minX + r.width * xs[col] + 4, y: r.minY + r.height * ys[row] + 4)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct GuideHandle: View {
    let axis: GuideAxis
    let rect: CGRect
    let move: (CGFloat) -> Void
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
            Rectangle().fill(Color.accentColor).frame(width: axis == .v ? 2 : nil, height: axis == .h ? 2 : nil)
                .shadow(color: .black.opacity(0.5), radius: 1)
        }
        .frame(width: axis == .v ? 12 : rect.width, height: axis == .h ? 12 : rect.height)
        .onHover { h in
            hover = h
            if h { (axis == .h ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                .onChanged { v in move(axis == .h ? v.location.y : v.location.x) }
        )
        .contextMenu { Button("Remove Guide", role: .destructive, action: remove) }
        .help("Drag to move the guide; right-click to remove it")
    }
}
