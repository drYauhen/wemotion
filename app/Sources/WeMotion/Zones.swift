import SwiftUI
import AppKit

// MARK: - Zones: rectangles of a slide where lyric lines stand (motion/zones.py)
// `zones` and `text_zone` are part of a slide's content, like its layers. Every panel is a zone by itself: "panel 1", "panel 2"...

struct Zone: Identifiable, Equatable {
    var id: String { name }
    let name: String
    var box: CGRect?        // fractions of the canvas; nil = a panel, which has its own place
    var size: Double        // of the plates, 1 = as usual
}

/// Zones one often needs.
enum ZoneKind: String, CaseIterable {
    case left = "Left", right = "Right", titles = "Titles", free = "Zone"
    var label: String { [.left: "Left Half", .right: "Right Half", .titles: "Titles at the Bottom", .free: "Rectangle"][self]! }
    var box: CGRect {
        switch self {
        case .left: return CGRect(x: 0.02, y: 0.05, width: 0.46, height: 0.9)
        case .right: return CGRect(x: 0.52, y: 0.05, width: 0.46, height: 0.9)
        case .titles: return CGRect(x: 0.1, y: 0.84, width: 0.8, height: 0.13)
        case .free: return CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        }
    }
    var size: Double { self == .titles ? 0.5 : 1 }
}

extension SceneDoc {
    var zones: [Zone] {
        let own = props["zones"]?.object ?? [:]
        let size = { (n: String) in own[n]?.object?["size"]?.double ?? 1 }
        let panels = layers.filter(isPanel).indices.map { Zone(name: "panel \($0 + 1)", box: nil, size: size("panel \($0 + 1)")) }
        return panels + own.keys.sorted().compactMap { n in
            guard let b = own[n]?.object?["box"]?.array?.compactMap(\.double), b.count == 4 else { return nil }
            return Zone(name: n, box: CGRect(x: b[0], y: b[1], width: b[2], height: b[3]), size: size(n))
        }
    }

    /// The zone all lines go to while this slide is on screen.
    var textZone: String? {
        get { props["text_zone"]?.string?.nonEmpty }
        set { props["text_zone"] = newValue.map { .string($0) } }
    }

    mutating func setZone(_ z: Zone) {
        var all = props["zones"]?.object ?? [:], o = all[z.name]?.object ?? [:]
        let r = { (v: Double) in JSONValue.number((v * 10000).rounded() / 10000) }
        o["box"] = z.box.map { .array([r($0.minX), r($0.minY), r($0.width), r($0.height)]) }
        o["size"] = z.size == 1 ? nil : r(z.size)
        all[z.name] = o.isEmpty ? nil : .object(o)
        props["zones"] = all.isEmpty ? nil : .object(all)
    }

    /// The first zone of a slide gets the lines at once.
    mutating func addZone(_ kind: ZoneKind) {
        let taken = Set(zones.map(\.name)); var name = kind.rawValue, n = 2
        while taken.contains(name) { name = "\(kind.rawValue) \(n)"; n += 1 }
        setZone(Zone(name: name, box: kind.box, size: kind.size))
        if textZone == nil { textZone = name }
    }

    mutating func renameZone(_ from: String, _ to: String) {
        guard !to.isEmpty, !zones.contains(where: { $0.name == to }), let z = zones.first(where: { $0.name == from }), z.box != nil else { return }
        let text = textZone == from
        removeZone(from); setZone(Zone(name: to, box: z.box, size: z.size))
        if text { textZone = to }
    }

    mutating func removeZone(_ name: String) {
        var all = props["zones"]?.object ?? [:]; all[name] = nil
        props["zones"] = all.isEmpty ? nil : .object(all)
        if textZone == name { textZone = nil }
    }

    /// Names of the zones on this slide and on all slides in it.
    var allZoneNames: [String] {
        var out = zones.map(\.name)
        for l in layers where l.isSlide { for n in opened(l).allZoneNames where !out.contains(n) { out.append(n) } }
        return out
    }

    /// Where the canvas of a slide lies on this one: its corner and how large it is drawn. nil: a panel or a screen has no fixed place.
    func canvasPlace(_ l: Layer) -> (origin: CGPoint, scale: Double)? {
        guard l.isSlide, !isPlaced(l), l.d["strip"] == nil else { return nil }
        let o = opened(l), k = l.d["scale"]?.double ?? 1, p = l.d["position"]?.array?.compactMap(\.double) ?? []
        let c = p.count == 2 ? p : [width / 2, height / 2]
        return (CGPoint(x: c[0] - o.width * k / 2, y: c[1] - o.height * k / 2), k)
    }
}

extension CGRect {
    /// A zone moved or resized with the mouse stays on the canvas.
    func moved(_ dx: Double, _ dy: Double) -> CGRect {
        CGRect(x: (minX + dx).clamped(0, max(1 - width, 0)), y: (minY + dy).clamped(0, max(1 - height, 0)), width: width, height: height)
    }
    func grown(_ dx: Double, _ dy: Double) -> CGRect {
        CGRect(x: minX, y: minY, width: (width + dx).clamped(0.04, max(1 - minX, 0.04)), height: (height + dy).clamped(0.04, max(1 - minY, 0.04)))
    }
}

/// "Text Zones" in the inspector of a slide, of the open slide and of the project.
struct ZonesSection: View {
    var layer: Layer?   // nil: what is open now
    @EnvironmentObject var model: AppModel

    private var doc: SceneDoc { layer.map { model.scene.opened($0) } ?? model.scene }
    private func change(_ f: (inout SceneDoc) -> Void) {
        if let layer { model.inside(layer.id, f) } else { f(&model.scene) }
    }

    var body: some View {
        let doc = doc, zones = doc.zones, text = doc.textZone
        Section("Text Zones") {
            if !zones.isEmpty {
                Picker("Lyrics go to", selection: Binding(get: { text ?? "" }, set: { v in change { $0.textZone = v.nonEmpty } })) {
                    Text("no zone, as usual").tag("")
                    if let text, !zones.contains(where: { $0.name == text }) { Text("missing: \(text)").tag(text) }
                    ForEach(zones) { Text($0.name).tag($0.name) }
                }
                .help("All lines that are sung while this slide is on screen. A section or a line can choose another zone: Lyrics inspector, Words & Roles.")
                ForEach(zones) { z in
                    HStack {
                        NumField(label: "\(z.name): size, %", value: Binding(get: { (z.size * 100).rounded() }, set: { v in
                            change { $0.setZone(Zone(name: z.name, box: z.box, size: v.clamped(5, 300) / 100)) }
                        }))
                        if z.box != nil {
                            Menu {
                                Button("Rename…") {
                                    if let n = model.askText("Name of the Zone", info: "Lines that chose this zone by its name have to choose it again.", value: z.name)?.trimmingCharacters(in: .whitespaces) {
                                        change { $0.renameZone(z.name, n) }
                                    }
                                }
                                Button("Remove", role: .destructive) { change { $0.removeZone(z.name) } }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                }
            }
            Menu("Add Zone") {
                ForEach(ZoneKind.allCases, id: \.self) { k in
                    Button(k.label) { change { $0.addZone(k) }; if model.mode != .edit { model.mode = .edit } }
                }
            }
            Text(zones.isEmpty ? "A part of the picture where the lyrics stand while this slide is on, so they leave the rest free."
                 : "In Edit, drag a zone on the canvas to move it, its corner to resize it. Lines break to its width and get smaller when they do not fit.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The zones of the open slide, or of the selected one, on the canvas.
struct ZoneOverlay: View {
    @EnvironmentObject var model: AppModel
    let k: CGFloat

    var body: some View {
        if model.selected.isEmpty { zones(nil, model.scene, .zero, k) }
        else if let i = model.selectedIndex, let p = model.scene.canvasPlace(model.scene.layers[i]) {
            zones(model.scene.layers[i].id, model.scene.opened(model.scene.layers[i]), CGPoint(x: p.origin.x * k, y: p.origin.y * k), k * p.scale)
        }
    }

    private func zones(_ id: Layer.ID?, _ doc: SceneDoc, _ at: CGPoint, _ k: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(doc.zones.filter { $0.box != nil }) { z in
                ZoneBox(zone: z, on: doc.textZone == z.name, origin: at, size: CGSize(width: doc.width * k, height: doc.height * k), k: self.k) { new in
                    if let id { model.inside(id) { $0.setZone(new) } } else { model.scene.setZone(new) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ZoneBox: View {
    let zone: Zone
    let on: Bool            // lines go here
    let origin: CGPoint
    let size: CGSize
    let k: CGFloat
    let set: (Zone) -> Void
    @EnvironmentObject var model: AppModel
    @State private var start: CGRect?

    var body: some View {
        let b = zone.box ?? .zero, color = on ? Color.pink : Color.gray
        let r = CGRect(x: origin.x + b.minX * size.width, y: origin.y + b.minY * size.height, width: b.width * size.width, height: b.height * size.height)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(color.opacity(0.10))
                .overlay(Rectangle().strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [7, 4])))
                .overlay(alignment: .topLeading) {
                    Text(zone.name + (zone.size == 1 ? "" : " · \(Int((zone.size * 100).rounded())) %")).font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .lineLimit(1).fixedSize().padding(.horizontal, 6).padding(.vertical, 2).background(color)
                }
                .frame(width: r.width, height: r.height).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        guard hypot(v.translation.width, v.translation.height) > 2 || start != nil else { return }
                        drag(b) { $0.moved(v.translation.width / size.width, v.translation.height / size.height) }
                    }
                    .onEnded { v in     // a click goes to what lies under the zone
                        if start == nil { model.select(at: CGPoint(x: v.location.x / k, y: v.location.y / k)) }
                        start = nil
                    })
                .offset(x: r.minX, y: r.minY)
                .help(on ? "Lyrics go here. Drag to move." : "A zone. Lines go here when they choose it. Drag to move.")
            RoundedRectangle(cornerRadius: 2).fill(.white).overlay(RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 2))
                .frame(width: 12, height: 12).frame(width: 20, height: 20).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { v in drag(b) { $0.grown(v.translation.width / size.width, v.translation.height / size.height) } }
                    .onEnded { _ in start = nil })
                .offset(x: r.maxX - 13, y: r.maxY - 13)
                .help("Drag to resize")
        }
    }

    private func drag(_ now: CGRect, _ f: (CGRect) -> CGRect) {
        if start == nil { start = now }
        var z = zone; z.box = f(start!); if z != zone { set(z) }
    }
}

// MARK: - What sections and lines say themselves

/// `zone` and `size` of a section (by kind, name or "Chorus #2") or of a line, in the lyrics layer.
enum LinePlace {
    static let usual = "/usual"      // zone: false

    /// nil: nothing is set, the slide decides.
    static func zone(_ d: Dict, _ group: String, _ key: String) -> String? {
        let v = d[group]?.object?[key]?.object?["zone"]
        return v == .bool(false) ? usual : v?.string?.nonEmpty
    }
    static func setZone(_ d: inout Dict, _ group: String, _ key: String, _ v: String?) {
        LineStyle.put(&d, group, key, "zone", v.map { $0 == usual ? .bool(false) : .string($0) })
    }
    static func size(_ d: Dict, _ group: String, _ key: String) -> Double? { d[group]?.object?[key]?.object?["size"]?.double }
    static func setSize(_ d: inout Dict, _ group: String, _ key: String, _ v: Double?) {
        LineStyle.put(&d, group, key, "size", v.map { .number(($0.clamped(0.05, 3) * 1000).rounded() / 1000) })
    }

    /// The single sections of a song that settings can be made for: "Verse 1", "Chorus #2". One that is alone of its kind is left out.
    static func names(_ sections: [SongSection]) -> [String] {
        var n: [String: Int] = [:]
        return sections.compactMap { s in
            n[s.name, default: 0] += 1
            if sections.filter({ $0.kind == s.kind }).count < 2 { return nil }
            return sections.filter { $0.name == s.name }.count > 1 ? "\(s.name) #\(n[s.name]!)" : s.name
        }
    }
}

struct ZonePicker: View {
    let label: String
    let names: [String]
    let unset: String
    @Binding var zone: String?

    var body: some View {
        Picker(label, selection: Binding(get: { zone ?? "" }, set: { zone = $0.nonEmpty })) {
            Text(unset).tag("")
            Text("no zone, as usual").tag(LinePlace.usual)
            if let zone, zone != LinePlace.usual, !names.contains(zone) { Text("“\(zone)” is on no slide").tag(zone) }
            ForEach(names, id: \.self) { Text($0).tag($0) }
        }
    }
}

/// Lyrics inspector: zone and size for all sections of a kind or for a single one.
struct PlaceSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var key = "verse"

    var body: some View {
        let single = LinePlace.names(model.songSections)
        let said = (ScrollSection.kinds.map { ($0.0, "All: " + $0.1) } + single.map { ($0, $0) }).compactMap { k, title -> String? in
            let z = LinePlace.zone(d, "sections", k).map { $0 == LinePlace.usual ? "no zone" : $0 }, s = LinePlace.size(d, "sections", k).map { "\(Int(($0 * 100).rounded())) %" }
            let all = [z, s].compactMap { $0 }; return all.isEmpty ? nil : title + " → " + all.joined(separator: ", ")
        }
        Section("Where lines stand") {
            Picker("Section", selection: $key) {
                ForEach(ScrollSection.kinds, id: \.0) { Text("All: " + $0.1).tag($0.0) }
                if !single.isEmpty { Divider(); ForEach(single, id: \.self) { Text($0).tag($0) } }
            }
            ZonePicker(label: "Zone", names: model.scene.allZoneNames, unset: "where the slide says",
                       zone: Binding(get: { LinePlace.zone(d, "sections", key) }, set: { LinePlace.setZone(&d, "sections", key, $0) }))
            NumField(label: "Size, %", value: Binding(get: { ((LinePlace.size(d, "sections", key) ?? 1) * 100).rounded() },
                                                      set: { LinePlace.setSize(&d, "sections", key, $0 == 100 && !single.contains(key) ? nil : $0 / 100) }))
                .help("Of the plates, 100 = as usual. It adds to the size of the zone.")
            if !said.isEmpty { Text(said.joined(separator: "\n")).font(.caption) }
            Text("Zones are drawn on slides: select a slide, or nothing for what is open, and Add Zone. A zone chosen here wins over the slide; when it is not on screen, the slide decides. Single lines: Words & Roles. Scrolling lines, lines around a figure and backing vocals do not use zones yet.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The small menu of a line in Words & Roles: its own zone and size.
struct LinePlaceMenu: View {
    let id: String
    let d: Dict
    let names: [String]
    let edit: ((inout Dict) -> Void) -> Void

    var body: some View {
        let zone = LinePlace.zone(d, "lines", id), size = LinePlace.size(d, "lines", id), own = zone != nil || size != nil
        Menu {
            ZonePicker(label: "Zone", names: names, unset: "like its section",
                       zone: Binding(get: { zone }, set: { v in edit { LinePlace.setZone(&$0, "lines", id, v) } }))
            Picker("Size", selection: Binding(get: { size ?? 0 }, set: { v in edit { LinePlace.setSize(&$0, "lines", id, v == 0 ? nil : v) } })) {
                Text("like its section").tag(0.0)
                ForEach(Array(Set([1.5, 1.3, 1.15, 1, 0.85, 0.7, 0.5] + (size.map { [$0] } ?? []))).sorted(by: >), id: \.self) { Text("\(Int(($0 * 100).rounded())) %").tag($0) }
            }
        } label: { Image(systemName: own ? "rectangle.inset.filled" : "rectangle.dashed").foregroundStyle(own ? Color.accentColor : .secondary) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 22)
        .help(own ? "Its own place: " + [zone.map { $0 == LinePlace.usual ? "no zone" : $0 }, size.map { "\(Int(($0 * 100).rounded())) %" }].compactMap { $0 }.joined(separator: ", ")
                  : "Where this line stands and how large it is")
    }
}
