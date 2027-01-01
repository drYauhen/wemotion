import SwiftUI
import AppKit

// MARK: - Zones: rectangles where lyric lines stand (motion/zones.py)
// A zone is a layer that is not drawn: `type: zone` with a name, a box and a time of its own. It lies in a slide or above several of
// them. In the list of layers zones come after all others and are shown apart: a lane on the timeline, a group in the layer list,
// frames on the canvas. Every panel is a zone by itself: "panel 1", "panel 2"...

/// Zones one often needs.
enum ZoneKind: String, CaseIterable {
    case left = "Left", right = "Right", titles = "Titles", free = "Zone"
    var label: String { [.left: "Left Half", .right: "Right Half", .titles: "Titles at the Bottom", .free: "In the Middle"][self]! }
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

extension Layer {
    var isZone: Bool { type == "zone" }

    /// A usual place for it. Titles are half as large; a size set by hand stays.
    mutating func put(_ k: ZoneKind) {
        if ZoneKind.allCases.contains(where: { $0.size == zoneSize }) { zoneSize = k.size }
        zoneBox = k.box
    }

    /// Fractions of the canvas.
    var zoneBox: CGRect {
        get {
            let b = d["box"]?.array?.compactMap(\.double) ?? []
            return b.count == 4 ? CGRect(x: b[0], y: b[1], width: b[2], height: b[3]) : ZoneKind.free.box
        }
        set {
            let b: [Double] = [newValue.minX, newValue.minY, newValue.width, newValue.height]
            d["box"] = .array(b.map { .number(($0 * 10000).rounded() / 10000) })
        }
    }
    var zoneSize: Double {
        get { d["size"]?.double ?? 1 }
        set { d["size"] = newValue == 1 ? nil : .number((newValue.clamped(0.05, 5) * 1000).rounded() / 1000) }
    }
    /// It takes only the lines that are sent to it, not every line sung while it is on.
    var zoneOnly: Bool {
        get { d["only"] == .bool(true) }
        set { d["only"] = newValue ? .bool(true) : nil }
    }

    /// Its time on a timeline that is `length` long. Without a time of its own it is there from the beginning to the end.
    func zoneSpan(_ length: Double) -> (start: Double, end: Double) {
        let a = max(d["start"]?.double ?? 0, 0)
        return (a, max(d["duration"]?.double.map { a + $0 } ?? length, a + 0.001))
    }
    mutating func setZoneSpan(_ a: Double, _ b: Double, _ length: Double) {
        let r = { (v: Double) in JSONValue.number((v * 1000).rounded() / 1000) }
        d["start"] = a < 0.0005 ? nil : r(a)
        d["duration"] = b > length - 0.0005 ? nil : r(b - a)     // to the end, also when the end moves
    }

    static func zone(_ name: String, _ box: CGRect, size: Double = 1) -> Layer {
        var l = Layer(d: ["type": .string("zone"), "name": .string(name)]); l.zoneBox = box; l.zoneSize = size; return l
    }
}

extension SceneDoc {
    var zones: [Layer] { layers.filter(\.isZone) }

    /// Zones after all other layers, so that the layers and the rows of slides are not divided by them.
    func zonesLast() -> SceneDoc {
        let place = { (l: Layer) in l.isZone ? 2 : l.isSound ? 1 : 0 }
        guard zip(layers, layers.dropFirst()).contains(where: { place($0) > place($1) }) else { return self }
        var out = self; out.layers = layers.filter(\.isPicture) + layers.filter(\.isSound) + zones; return out
    }

    /// Where new slides go: under the lyrics and the zones.
    var topOfSlides: Int { layers.firstIndex { $0.type == "lyrics" || !$0.isPicture } ?? layers.count }

    /// Rows of the zones on their lane, the highest zone first: those that are on at the same time stand one under the other.
    var zoneRows: [Layer.ID: Int] {
        var out: [Layer.ID: Int] = [:], placed: [(Layer.ID, Double, Double)] = []
        for z in zones.reversed() {
            let s = z.zoneSpan(duration)
            out[z.id] = (placed.filter { $0.1 < s.end - 0.001 && s.start < $0.2 - 0.001 }.map { out[$0.0]! }.max() ?? -1) + 1
            placed.append((z.id, s.start, s.end))
        }
        return out
    }

    /// A new zone from `t` to the end, or to the next zone after it. Near the end it takes the whole time.
    @discardableResult
    mutating func addZone(_ kind: ZoneKind, at t: Double = 0) -> Layer.ID {
        let taken = Set(allZoneNames); var name = kind.rawValue, n = 2
        while taken.contains(name) { name = "\(kind.rawValue) \(n)"; n += 1 }
        var z = Layer.zone(name, kind.box, size: kind.size)
        let a = t > duration - 0.3 ? 0 : t
        z.setZoneSpan(a, zones.map { $0.zoneSpan(duration).start }.filter { $0 > a + 0.3 }.min() ?? duration, duration)
        layers.append(z)
        return z.id
    }

    /// Cuts a zone in two at `t`: both keep its name and place. nil: `t` is not inside it.
    mutating func splitZone(_ id: Layer.ID, at t: Double) -> Layer.ID? {
        guard let i = layers.firstIndex(where: { $0.id == id }), layers[i].isZone else { return nil }
        let s = layers[i].zoneSpan(duration)
        guard t > s.start + 0.05, t < s.end - 0.05 else { return nil }
        var b = layers[i]; b.id = UUID()
        layers[i].setZoneSpan(s.start, t, duration); b.setZoneSpan(t, s.end, duration)
        layers.insert(b, at: i + 1)
        return b.id
    }

    /// Names of the zones here and in all slides in it, panels first.
    var allZoneNames: [String] {
        var out = layers.filter(isPanel).indices.map { "panel \($0 + 1)" }
        if out.count > 1 { out.append(LinePlace.free) }
        for z in zones where !out.contains(z.title) { out.append(z.title) }
        for l in layers where l.isSlide { for n in opened(l).allZoneNames where !out.contains(n) { out.append(n) } }
        return out
    }

    /// How many zones have this name, at any depth.
    func zoneCount(_ name: String) -> Int {
        zones.filter { $0.title == name }.count + layers.filter(\.isSlide).reduce(0) { $0 + opened($1).zoneCount(name) }
    }

    /// Lines and sections that chose a zone by its name follow the new name.
    mutating func sendLines(from old: String, to new: String) {
        func walk(_ d: Dict) -> Dict {
            var d = d
            if d["type"]?.string == "lyrics" {
                for g in ["sections", "lines"] {
                    guard var all = d[g]?.object else { continue }
                    for (k, v) in all { if var o = v.object, o["zone"]?.string == old { o["zone"] = .string(new); all[k] = .object(o) } }
                    d[g] = .object(all)
                }
            }
            if let ls = d["layers"]?.array { d["layers"] = .array(ls.map { $0.object.map { .object(walk($0)) } ?? $0 }) }
            return d
        }
        for i in layers.indices where layers[i].type == "lyrics" || layers[i].isSlide {
            let new = walk(layers[i].d); if new != layers[i].d { layers[i].d = new }
        }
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

extension AppModel {
    /// Typing in the inspector ends, so that Delete means the zone.
    func pickZone(_ id: Layer.ID) {
        if let w = NSApp?.keyWindow, w.firstResponder is NSText { w.makeFirstResponder(nil) }
        if selection != id { selection = id }
    }

    func addZone(_ kind: ZoneKind) {
        playing = false
        var s = scene; let id = s.addZone(kind, at: time); scene = s; selection = id
        showZones = true
        if mode == .video { mode = .animate }
    }

    func splitZone(_ id: Layer.ID) {
        var s = scene
        if let new = s.splitZone(id, at: time) { scene = s; selection = new }
    }
    func canSplitZone(_ l: Layer) -> Bool { var s = scene; return s.splitZone(l.id, at: time) != nil }

    /// Lines that were sent to the zone go with the new name, unless another zone still has the old one.
    func renameZone(_ id: Layer.ID, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].title != name else { return }
        let old = scene.layers[i].title, only = project.zoneCount(old) == 1
        var s = scene; s.layers[i].d["name"] = .string(name)
        if only { s.sendLines(from: old, to: name) }
        scene = s
        if only { editAround { $0.sendLines(from: old, to: name) } }
    }

    /// A zone dragged on its lane, counted from how the scene was when the drag began.
    func dragZone(_ id: Layer.ID, _ kind: PieceDrag, by dt: Double, from origin: SceneDoc, snap: Double) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), var l = origin.layers.first(where: { $0.id == id }) else { return }
        let end = origin.duration, s = l.zoneSpan(end), long = s.end - s.start
        let points = snapPoints(except: id, in: origin) + origin.zones.filter { $0.id != id }.flatMap { z in let o = z.zoneSpan(end); return [o.start, o.end] }
        func near(_ t: Double) -> Double? { points.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) <= snap ? $0 : nil } }
        switch kind {
        case .move, .slip:
            var a = s.start + dt
            if let p = near(a) { a = p } else if let p = near(a + long) { a = p - long }
            a = a.clamped(0, max(end - long, 0)); l.setZoneSpan(a, a + long, end)
        case .trimStart:
            let a = s.start + dt; l.setZoneSpan((near(a) ?? a).clamped(0, s.end - 0.1), s.end, end)
        case .trimEnd:
            let b = s.end + dt; l.setZoneSpan(s.start, (near(b) ?? b).clamped(s.start + 0.1, max(end, s.start + 0.1)), end)
        }
        if scene.layers[i] != l { scene.layers[i] = l }
    }
}

/// A zone of a slide around the open one, in the time of the open slide.
struct ZoneAbove: Equatable {
    let id: Layer.ID, name: String
    let depth: Int, path: [String]      // the slide it lies in: 0 = the project, and the names on the way there
    var owner: String { depth == 0 ? "Project" : path.last ?? "Slide" }
    let only: Bool
    let start: Double, end: Double
}

/// Who takes the lines at every moment, in the time of the open slide. The same rules as `find` in motion/zones.py: the zone that the
/// lines of the section are sent to, when it is on; else the highest one that takes all lines. Single lines with a zone of their own
/// are not counted.
struct ZonePlan: Equatable {
    struct Room: Equatable { let id: Layer.ID, name: String, start: Double, end: Double, all: Bool }
    struct Want: Equatable { let start: Double, end: Double, zone: String? }       // a section of the song and where its lines are sent
    struct Pale: Equatable { let start: Double, end: Double, to: String? }         // the lines go there; nil = no zone at all
    var rooms: [Room] = []      // the highest last
    var wants: [Want] = []
    var usual: String?          // for lines when the song has no sections

    func winner(_ t: Double) -> Room? {
        let far = { (w: Want) in max(w.start - t, t - w.end, 0) }
        let want = wants.min { far($0) < far($1) }.map(\.zone) ?? usual
        if want == LinePlace.usual { return nil }
        let now = rooms.filter { $0.start <= t && t < $0.end }
        return now.last { $0.name == want } ?? now.last { $0.all }
    }

    /// The parts of a zone's time when lines go somewhere else.
    func pale(_ id: Layer.ID) -> [Pale] {
        guard let r = rooms.first(where: { $0.id == id }) else { return [] }
        let cuts = Set(rooms.flatMap { [$0.start, $0.end] } + wants.flatMap { [$0.start, $0.end] } + zip(wants, wants.dropFirst()).map { ($0.end + $1.start) / 2 })
            .filter { $0 > r.start && $0 < r.end }.sorted()
        var out: [Pale] = []
        for (a, b) in zip([r.start] + cuts, cuts + [r.end]) where b - a > 0.001 {
            let w = winner((a + b) / 2)
            if w?.id == id { continue }
            if let l = out.last, l.to == w?.name, a - l.end < 0.002 { out[out.count - 1] = Pale(start: l.start, end: b, to: l.to) }
            else { out.append(Pale(start: a, end: b, to: w?.name)) }
        }
        return out
    }
    /// Does it take any lines between a and b?
    func takes(_ id: Layer.ID, _ a: Double, _ b: Double) -> Bool {
        guard let r = rooms.first(where: { $0.id == id }) else { return false }
        let x = max(a, r.start), y = min(b, r.end)
        return y > x && pale(id).reduce(0) { $0 + max(min($1.end, y) - max($1.start, x), 0) } < y - x - 0.002
    }
}

extension AppModel {
    /// The level of the lyrics whose lines come to the open slide, counted up from it: the nearest one that has a Lyrics layer.
    private var lyricsLevel: Int? { upwards.firstIndex { $0.doc.layers.contains { $0.type == "lyrics" } } }

    /// Zones around the open slide that take lines sung here: a list for every level that has any, the project first. Like in the engine,
    /// lyrics know the zones of their own level and below, so zones above the nearest Lyrics layer change nothing here.
    var zonesAbove: [[ZoneAbove]] {
        guard !trail.isEmpty else { return [] }
        let up = upwards, reach = lyricsLevel ?? up.count - 1, long = scene.duration
        guard reach > 0 else { return [] }
        let plan = zonePlan
        return up[1...reach].reversed().compactMap { level in
            let path = Array(pathNames.prefix(level.depth + 1))
            let got = level.doc.zones.compactMap { z -> ZoneAbove? in
                let s = z.zoneSpan(level.doc.duration), a = max(s.start - level.origin, 0), b = min(s.end - level.origin, long)
                guard !z.has(.off), b - a > 0.001, !z.zoneOnly || plan.takes(z.id, a, b) else { return nil }
                return ZoneAbove(id: z.id, name: z.title, depth: level.depth, path: path, only: z.zoneOnly, start: a, end: b)
            }
            return got.isEmpty ? nil : got
        }
    }

    var zonePlan: ZonePlan {
        let up = upwards, level = lyricsLevel ?? up.count - 1
        let singer = up[level...].first { $0.doc.song != nil }, secs = singer.flatMap { s in s.doc.song.map(sections(of:)) } ?? []
        if let m = zoneMemo, m.scene == scene, m.trail == trail, m.sections == secs { return m.plan }
        let ly = up[level].doc.layers.first { $0.type == "lyrics" }?.d ?? [:], usual = LinePlace.zone(ly, "sections", "default")
        var plan = ZonePlan(usual: usual), n: [String: Int] = [:]
        plan.wants = secs.map { s in
            n[s.name, default: 0] += 1
            let keys = ["\(s.name) #\(n[s.name]!)", s.name, s.kind], o = singer?.origin ?? 0
            return .init(start: s.start - o, end: s.end - o, zone: keys.lazy.compactMap { LinePlace.zone(ly, "sections", $0) }.first ?? usual)
        }
        plan.rooms = zoneRooms(up[level].doc, depth: trail.count - level, clock: -up[level].origin, from: -.infinity, to: .infinity)
        zoneMemo = (scene, trail, secs, plan)
        return plan
    }

    /// The zones of a slide and of all slides in it, the highest last; see `rooms` in motion/zones.py. depth: where it is on the way to
    /// the open slide, nil = not on it.
    private func zoneRooms(_ doc: SceneDoc, depth: Int?, clock: Double, from: Double, to: Double) -> [ZonePlan.Room] {
        var out: [ZonePlan.Room] = []
        let starts = doc.starts
        func add(_ id: Layer.ID, _ name: String, _ a: Double, _ b: Double, _ all: Bool) {
            let a = max(a, from), b = min(b, to)
            if b > a { out.append(.init(id: id, name: name, start: a, end: b, all: all)) }
        }
        for (i, l) in doc.layers.enumerated() where l.isSlide && !l.has(.off) && l.d["strip"] == nil && l.shown.isEmpty {
            let a = clock + (starts[i] ?? 0), b = a + doc.length(l)
            guard min(b, to) > max(a, from) else { continue }
            let on = depth.flatMap { $0 < trail.count && trail[$0].id == l.id ? $0 + 1 : nil }
            let inner = on.map { $0 == trail.count ? scene : trail[$0].doc } ?? doc.opened(l)
            let got = zoneRooms(inner, depth: on, clock: a - l.slideFrom, from: max(a, from), to: min(b, to))
            out += doc.isPanel(l) ? got.filter { $0.name != LinePlace.free } : got
        }
        let panels = doc.layers.filter(doc.isPanel)
        if panels.count > 1, doc.layers.contains(where: { walks($0, doc) }) { add(UUID(), LinePlace.free, from, to, false) }
        for (n, p) in panels.enumerated() { add(p.id, "panel \(n + 1)", from, to, false) }
        for z in doc.zones where !z.has(.off) { let s = z.zoneSpan(doc.duration); add(z.id, z.title, clock + s.start, clock + s.end, !z.zoneOnly) }
        return out
    }

    /// A figure that passes over the panels, not a background with a slow camera.
    private func walks(_ l: Layer, _ doc: SceneDoc) -> Bool {
        guard !l.has(.off), !doc.isPanel(l), !["lyrics", "zone"].contains(l.type), l.d["strip"] == nil,
              ["over", "behind"].contains(l.d["aside"]?.string ?? "") || l.d["move"]?.object != nil else { return false }
        let wide = l.isSlide ? (l.d["size"]?.array?.first?.double ?? doc.width) * (l.d["scale"]?.double ?? 1) : Double(imageFrame(l)?.width ?? 0)
        return wide < 0.7 * doc.width
    }

    /// Goes up to the slide where the zone lies and selects it there.
    func goToZone(_ z: ZoneAbove) {
        closeSlides(to: z.depth)
        guard scene.layers.contains(where: { $0.id == z.id }) else { return }
        selection = z.id; showZones = true
    }
}

private func zoneColor(_ z: Layer) -> Color { z.zoneOnly ? .indigo : .pink }

// MARK: on the timeline

/// The lane of the zones, under the marks. It is there as soon as the open slide or one around it has a zone. Zones of the slides around
/// are thin strips over the zones of the open one, only to look at: the project at the top, the nearest slide at the bottom.
struct ZoneLane: View {
    @EnvironmentObject var model: AppModel
    static let rowHeight: CGFloat = 18
    static let stripHeight: CGFloat = 5
    /// 0: there is nothing to show.
    static func height(_ s: SceneDoc, above: Int) -> CGFloat {
        let rows = (s.zoneRows.values.max() ?? -1) + 1
        return rows + above == 0 ? 0 : max(CGFloat(rows) * (rowHeight + 1) + strips(above), rowHeight + 1)
    }
    private static func strips(_ n: Int) -> CGFloat { n == 0 ? 0 : CGFloat(n) * (stripHeight + 1) + 1 }
    let width: CGFloat       // of the whole duration
    let duration: Double
    let labelWidth: CGFloat
    let view: CGFloat        // of the part on screen
    let shift: CGFloat
    @State private var pointed: ZoneAbove?      // the strip under the pointer

    var body: some View {
        let above = model.zonesAbove, plan = model.zonePlan, rows = model.scene.zoneRows, h = Self.height(model.scene, above: above.count), pps = Double(width) / duration
        HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 4) {
                Button { model.showZones.toggle() } label: { Image(systemName: model.showZones ? "eye" : "eye.slash").font(.system(size: 9)) }
                    .buttonStyle(.plain)
                    .help(model.showZones ? "Hide the frames of the zones on the canvas. Lines still go to them." : "Show the zones on the canvas, to move and resize them")
                Circle().fill(Color.pink).frame(width: 6, height: 6)
                if let z = pointed, above.contains(where: { $0.contains(z) }) {
                    Text("\(Image(systemName: "arrow.up")) \(z.owner): \(z.name)").font(.caption2).lineLimit(1).truncationMode(.middle)
                } else { Text("Zones").font(.caption2) }
                Spacer(minLength: 0)
                if !model.scene.zones.isEmpty { StateButtons(ids: Set(model.scene.zones.map(\.id)), size: 9, eye: false) }
            }
            .frame(width: labelWidth - 8, height: Self.rowHeight, alignment: .leading)
            .padding(.leading, 8)
            .help("Where lyric lines stand. A zone is not seen in the clip. Drag it to move, an edge to trim, right-click to split."
                  + (above.isEmpty ? "" : " Thin strips are zones of the slides around this one: where they are not pale, they take the lines."))
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { p in
                    model.time = (Double(p.x / width) * duration).clamped(0, duration)
                    if model.selection.map({ id in rows[id] != nil }) ?? false { model.selection = nil }
                }
                ForEach(model.scene.zones) { z in
                    ZoneBlock(zone: z, pps: pps, height: Self.rowHeight - 2, pale: z.zoneOnly ? [] : plan.pale(z.id))
                        .offset(y: Self.strips(above.count) + CGFloat(rows[z.id] ?? 0) * (Self.rowHeight + 1) + 1)
                }
                ForEach(above.indices, id: \.self) { k in
                    ForEach(above[k], id: \.id) { z in
                        let pale = plan.pale(z.id)
                        Rectangle().fill(z.only ? Color.indigo : .pink)
                            .overlay(alignment: .topLeading) { PaleParts(parts: pale, start: z.start, end: z.end, pps: pps) }
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color(nsColor: .controlBackgroundColor), lineWidth: 0.5))
                            .frame(width: max(CGFloat((z.end - z.start) * pps) - 1, 2), height: Self.stripHeight)
                            .contentShape(Rectangle())
                            .onTapGesture { p in model.time = (z.start + Double(p.x) / pps).clamped(0, duration) }
                            .simultaneousGesture(TapGesture(count: 2).onEnded { pointed = nil; model.goToZone(z) })
                            .onHover { on in if on { pointed = z } else if pointed == z { pointed = nil } }
                            .help("Zone “\(z.name)” in \(z.path.joined(separator: " › ")). \(PaleParts.said(pale, z.start, z.end) ?? "It takes the lines sung here.") Double-click goes to it.")
                            .offset(x: CGFloat(z.start * pps), y: CGFloat(k) * (Self.stripHeight + 1) + 1)
                    }
                }
            }
            .frame(width: width, height: h, alignment: .topLeading)
            .background(Color.pink.opacity(0.06))
            .coordinateSpace(name: "zones")
            .modifier(TimeWindow(width: view, shift: shift))
            Spacer(minLength: 0)
        }
        .frame(height: h, alignment: .top)
    }
}

/// The parts of a zone that get no lines, laid over its color.
struct PaleParts: View {
    let parts: [ZonePlan.Pale]
    let start: Double, end: Double, pps: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Self.seen(parts, start, end), id: \.start) { p in
                Color(nsColor: .controlBackgroundColor).opacity(0.75)
                    .frame(width: CGFloat((p.end - p.start) * pps)).offset(x: CGFloat((p.start - start) * pps))
            }
        }
        .allowsHitTesting(false)
    }

    static func seen(_ parts: [ZonePlan.Pale], _ a: Double, _ b: Double) -> [ZonePlan.Pale] {
        parts.compactMap { max($0.start, a) < min($0.end, b) ? .init(start: max($0.start, a), end: min($0.end, b), to: $0.to) : nil }
    }
    /// nil: it takes all lines.
    static func said(_ parts: [ZonePlan.Pale], _ a: Double, _ b: Double) -> String? {
        let p = seen(parts, a, b); if p.isEmpty { return nil }
        var names: [String] = []; for n in p.map({ $0.to.map { "“\($0)”" } ?? "no zone" }) where !names.contains(n) { names.append(n) }
        return "Where it is pale, lines go to \(names.joined(separator: ", "))."
    }
}

struct ZoneBlock: View {
    @EnvironmentObject var model: AppModel
    let zone: Layer
    let pps: Double          // points per second
    let height: CGFloat
    var pale: [ZonePlan.Pale] = []      // where its lines go to another zone
    @State private var origin: SceneDoc?
    @State private var kind = AppModel.PieceDrag.move
    @State private var hoverEdge = false

    var body: some View {
        let s = zone.zoneSpan(model.scene.duration), w = max(CGFloat((s.end - s.start) * pps) - 1, 4), selected = model.selected.contains(zone.id), color = zoneColor(zone)
        HStack(spacing: 3) {
            if zone.zoneOnly, w > 30 { Image(systemName: "arrow.turn.down.right").font(.system(size: 7)) }
            if zone.isLocked, w > 30 { Image(systemName: "lock.fill").font(.system(size: 7)).foregroundStyle(.orange) }
            if zone.isGone, w > 30 { Image(systemName: zone.has(.off) ? "power" : "eye.slash").font(.system(size: 7)) }
            Text(zone.title).font(.system(size: 9, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, w > 20 ? 5 : 0)
        .frame(width: w, height: height, alignment: .leading)
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                color.opacity(selected ? 0.55 : 0.28)
                PaleParts(parts: pale, start: s.start, end: s.end, pps: pps)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(color, lineWidth: selected ? 2 : 1))
        .opacity(zone.has(.off) ? 0.4 : 1)
        .clipped().contentShape(Rectangle())
        .onContinuousHover { phase in
            var edge = false
            if case .active(let p) = phase, !zone.isLocked { edge = isEdge(p.x, w) }
            if edge != hoverEdge { hoverEdge = edge; if edge { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
        }
        .onDisappear { if hoverEdge { NSCursor.pop() } }
        .simultaneousGesture(TapGesture().onEnded {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                if model.selected.contains(zone.id) { model.selected.remove(zone.id) } else { model.selected.insert(zone.id) }
            } else { model.pickZone(zone.id) }
        })
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("zones"))
            .onChanged { v in
                if zone.isLocked || model.lockedAround != nil { model.pickZone(zone.id); return }
                if origin == nil {
                    origin = model.scene; model.pickZone(zone.id)
                    let x = v.startLocation.x - CGFloat(s.start * pps)
                    kind = !isEdge(x, w) ? .move : x < w / 2 ? .trimStart : .trimEnd
                }
                if let o = origin { model.dragZone(zone.id, kind, by: Double(v.translation.width) / pps, from: o, snap: 7 / pps) }
            }
            .onEnded { _ in origin = nil })
        .contextMenu { LayerMenu(ids: model.selected.contains(zone.id) ? model.selected : [zone.id]) }
        .help("\(zone.title): \(clock(s.start))–\(clock(s.end)). " + (zone.zoneOnly ? "Takes only the lines sent to it." : PaleParts.said(pale, s.start, s.end) ?? "Takes all lines sung in this time.") + " Drag to move, drag an edge to trim.")
        .offset(x: CGFloat(s.start * pps))
    }

    private func isEdge(_ x: CGFloat, _ w: CGFloat) -> Bool { let grip = min(7, w / 4); return x < grip || x > w - grip }
}

// MARK: in the inspector

struct ZoneSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var name = ""
    @State private var id: Layer.ID?
    @FocusState private var naming: Bool

    private var zone: Layer { Layer(d: d) }
    private func change(_ f: (inout Layer) -> Void) { var l = zone; f(&l); d = l.d }
    private func side(_ label: String, _ get: @escaping (CGRect) -> CGFloat, _ set: @escaping (inout CGRect, Double) -> Void) -> some View {
        NumField(label: label, value: Binding(get: { (Double(get(zone.zoneBox)) * 1000).rounded() / 10 }, set: { v in change { l in var b = l.zoneBox; set(&b, v / 100); l.zoneBox = b } }))
    }

    var body: some View {
        let length = model.scene.duration, s = zone.zoneSpan(length)
        Section("Zone") {
            TextField("Name", text: $name).focused($naming)
                .onSubmit { rename() }
                .onChange(of: naming) { _, on in if !on { rename() } }
                .onAppear { name = zone.title; id = model.selection }
                .onChange(of: d["name"]) { _, _ in name = zone.title }
            Picker("Takes", selection: Binding(get: { zone.zoneOnly }, set: { v in change { $0.zoneOnly = v } })) {
                Text("all lines while it is on").tag(false)
                Text("only lines sent to it").tag(true)
            }
            .help("Lines are sent to a zone by name: Lyrics inspector → Where lines stand, or the small rectangle before a line in Words & Roles.")
            NumField(label: "Text size, %", value: Binding(get: { (zone.zoneSize * 100).rounded() }, set: { v in change { $0.zoneSize = v / 100 } }))
        }
        Section("Time") {
            NumField(label: "Starts at, s", value: Binding(get: { s.start }, set: { v in change { $0.setZoneSpan(v.clamped(0, max(s.end - 0.1, 0)), s.end, length) } }))
            NumField(label: "Ends at, s", value: Binding(get: { s.end }, set: { v in change { $0.setZoneSpan(s.start, max(v, s.start + 0.1), length) } }))
            HStack {
                if let id = model.selection, let l = model.scene.layers.first(where: { $0.id == id }) {
                    Button("Split at Playhead") { model.splitZone(id) }.disabled(!model.canSplitZone(l))
                }
                Button("Whole Time") { change { $0.setZoneSpan(0, length, length) } }.disabled(d["start"] == nil && d["duration"] == nil)
            }
        }
        Section("Place, % of the picture") {
            Menu("Put It") { ForEach(ZoneKind.allCases, id: \.self) { k in Button(k.label) { change { l in l.put(k) } } } }
            side("Left", { $0.minX }) { $0.origin.x = $1 }
            side("Top", { $0.minY }) { $0.origin.y = $1 }
            side("Width", { $0.width }) { $0.size.width = max($1, 0.01) }
            side("Height", { $0.height }) { $0.size.height = max($1, 0.01) }
            Text("Lines break to its width and get smaller when they do not fit. Of several zones on at once the highest one takes the lines.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func rename() {
        if let id { model.renameZone(id, name) }
        if model.selection == id { name = zone.title }
    }
}

// MARK: on the canvas

/// The frames of the zones that are on now, and of a selected one at any time.
struct ZoneOverlay: View {
    @EnvironmentObject var model: AppModel
    let k: CGFloat

    var body: some View {
        let s = model.scene
        Timed(playhead: model.playhead) { now in
        let t = min(now, s.duration - 0.001)
        ZStack(alignment: .topLeading) {
            if !model.playing {
                ForEach(s.zones.filter { z in let a = z.zoneSpan(s.duration); return !z.isGone && (model.selected.contains(z.id) || model.showZones && a.start <= t && t < a.end) }) { z in
                    ZoneFrame(zone: z, size: CGSize(width: s.width * k, height: s.height * k), k: k)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct ZoneFrame: View {
    let zone: Layer
    let size: CGSize
    let k: CGFloat
    @EnvironmentObject var model: AppModel
    @State private var start: CGRect?
    @State private var wasSelected: Bool?    // when the mouse went down
    @State private var under = false         // ⌥: the click is for the layers under it

    var body: some View {
        let b = zone.zoneBox, color = zoneColor(zone), selected = model.selected.contains(zone.id)
        let r = CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(color.opacity(selected ? 0.2 : 0.1))
                .overlay(Rectangle().strokeBorder(color, style: StrokeStyle(lineWidth: selected ? 3 : 2, dash: selected ? [] : [7, 4])))
                .overlay(alignment: .topLeading) {
                    Text(zone.title + (zone.zoneSize == 1 ? "" : " · \(Int((zone.zoneSize * 100).rounded())) %")).font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .lineLimit(1).fixedSize().padding(.horizontal, 6).padding(.vertical, 2).background(color)
                }
                .frame(width: r.width, height: r.height).contentShape(Rectangle())
                .allowsHitTesting(!zone.isLocked)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        if wasSelected == nil, !under, model.mode == .edit, model.optionDown() { under = true }
                        if under { return }
                        if wasSelected == nil { wasSelected = selected; model.pickZone(zone.id) }
                        guard hypot(v.translation.width, v.translation.height) > 2 || start != nil else { return }
                        drag(b) { $0.moved(v.translation.width / size.width, v.translation.height / size.height) }
                    }
                    .onEnded { v in     // a click selects the zone, one more goes to what lies under it
                        if under { under = false; model.selectUnder(at: CGPoint(x: v.startLocation.x / k, y: v.startLocation.y / k)); return }
                        if start == nil, wasSelected == true, model.mode == .edit { model.select(at: CGPoint(x: v.location.x / k, y: v.location.y / k)) }
                        start = nil; wasSelected = nil
                    })
                .contextMenu { LayerMenu(ids: [zone.id]) }
                .offset(x: r.minX, y: r.minY)
                .help((zone.zoneOnly ? "Lines sent to this zone stand here." : "Lines stand here.") + " Drag to move, the corner to resize. The eye of the Zones lane hides the frames.")
            if !zone.isLocked { RoundedRectangle(cornerRadius: 2).fill(.white).overlay(RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 2))
                .frame(width: 12, height: 12).frame(width: 20, height: 20).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        model.pickZone(zone.id)
                        drag(b) { $0.grown(v.translation.width / size.width, v.translation.height / size.height) }
                    }
                    .onEnded { _ in start = nil })
                .offset(x: r.maxX - 16, y: r.maxY - 16)
                .help("Drag to resize") }
        }
    }

    private func drag(_ now: CGRect, _ f: (CGRect) -> CGRect) {
        if start == nil { start = now }
        guard let i = model.scene.layers.firstIndex(where: { $0.id == zone.id }) else { return }
        var z = model.scene.layers[i]; z.zoneBox = f(start!)
        if z != model.scene.layers[i] { model.scene.layers[i] = z }
    }
}

// MARK: - What sections and lines say themselves

/// `zone` and `size` of a section (by kind, name or "Chorus #2") or of a line, in the lyrics layer.
enum LinePlace {
    static let usual = "/usual"      // zone: false
    static let free = "free panel"   // the panel that a figure walking over the panels has left last

    /// nil: nothing is set, the zones on screen decide.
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
            if let zone, zone != LinePlace.usual, !names.contains(zone) { Text("there is no zone “\(zone)”").tag(zone) }
            ForEach(names, id: \.self) { Text($0 == LinePlace.free ? "free panel, where the figure left" : $0).tag($0) }
        }
        .help("Free panel: lines take turns with a figure that walks over the panels, each stands in the panel the figure left last.")
    }
}

/// Lyrics inspector: zone and size for all sections of a kind or for a single one.
struct PlaceSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @State private var key = "verse"

    var body: some View {
        let single = LinePlace.names(model.songSections)
        let kinds = [("default", "Lines")] + ScrollSection.kinds
        let said = (kinds.map { ($0.0, "All: " + $0.1) } + single.map { ($0, $0) }).compactMap { k, title -> String? in
            let z = LinePlace.zone(d, "sections", k).map { $0 == LinePlace.usual ? "no zone" : $0 }, s = LinePlace.size(d, "sections", k).map { "\(Int(($0 * 100).rounded())) %" }
            let all = [z, s].compactMap { $0 }; return all.isEmpty ? nil : title + " → " + all.joined(separator: ", ")
        }
        Section("Where lines stand") {
            Picker("Section", selection: $key) {
                ForEach(kinds, id: \.0) { Text("All: " + $0.1).tag($0.0) }
                if !single.isEmpty { Divider(); ForEach(single, id: \.self) { Text($0).tag($0) } }
            }
            ZonePicker(label: "Zone", names: model.scene.allZoneNames, unset: "the one on screen",
                       zone: Binding(get: { LinePlace.zone(d, "sections", key) }, set: { LinePlace.setZone(&d, "sections", key, $0) }))
            NumField(label: "Size, %", value: Binding(get: { ((LinePlace.size(d, "sections", key) ?? 1) * 100).rounded() },
                                                      set: { LinePlace.setSize(&d, "sections", key, $0 == 100 && !single.contains(key) ? nil : $0 / 100) }))
                .help("Of the plates, 100 = as usual. It adds to the size of the zone.")
            if !said.isEmpty { Text(said.joined(separator: "\n")).font(.caption) }
            Text("Zones are added with + under the layer list and lie on a lane of the timeline. Lines go to the zone that is on; one chosen here wins, as long as it is on screen. Single lines: Words & Roles. Scrolling lines, lines around a figure and backing vocals do not use zones yet.")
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
