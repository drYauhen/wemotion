import SwiftUI

// MARK: - The colors of a project by their roles (motion/palette.py)

enum Roles {
    static let all = ["main", "bright", "warm", "dark", "cool", "light"]
    static let usual = ["main": "#EE6B2D", "bright": "#F3A92B", "warm": "#E8567F", "dark": "#5B2333", "cool": "#2C8C8A", "light": "#FFF6E2"]
    /// What the roles mean where the person is now, set by the inspector.
    nonisolated(unsafe) static var now = usual

    static func hex(_ c: String) -> String { all.contains(c) ? now[c] ?? usual[c]! : c }

    /// A small square of a color for menus, where a drawn view is not shown.
    static func square(_ c: String) -> NSImage {
        let im = NSImage(size: .init(width: 14, height: 14), flipped: false) { r in NSColor(Color(hex: c)).setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).fill(); return true }
        im.isTemplate = false; return im
    }
}

/// The six roles as buttons of a menu.
struct RoleButtons: View {
    let now: String
    let put: (String) -> Void

    var body: some View {
        ForEach(Roles.all, id: \.self) { r in Button { put(r) } label: { Label { Text(r == now ? "\(r) ✓" : r) } icon: { Image(nsImage: Roles.square(r)) } .labelStyle(.titleAndIcon) } }
    }
}

/// A color: one of its own, or a role of the project, which changes with the project.
struct NamedColor: View {
    let label: String
    @Binding var c: String
    init(_ label: String, _ c: Binding<String>) { self.label = label; _c = c }

    private var isRole: Bool { Roles.all.contains(c) }

    /// Only the color, for rows of them; the roles are in the menu of whoever shows it.
    @ViewBuilder var bare: some View {
        if isRole {
            Menu { RoleButtons(now: c) { c = $0 }; Divider(); Button("A Color of Its Own") { c = Roles.hex(c) } } label: {
                Text(c.prefix(1).uppercased()).font(.caption2.bold())
            }
            .menuStyle(.button).buttonStyle(RoleSwatch(c: c)).menuIndicator(.hidden).frame(width: 38, height: 20)
            .help("The color “\(c)” of the project. It changes with Colors of the project")
        } else {
            ColorPicker(label, selection: Binding(get: { Color(hex: c) }, set: { c = String($0.hex.prefix(7)) }), supportsOpacity: false).labelsHidden()
        }
    }

    var body: some View {
        LabeledContent(label) {
            if isRole { Text(c).foregroundStyle(.secondary) }
            bare
            if !isRole {
                Menu { RoleButtons(now: c) { c = $0 } } label: { Image(systemName: "paintpalette") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Take a color of the project: it changes when the project changes it")
            }
        }
    }
}

private struct RoleSwatch: ButtonStyle {
    let c: String
    func makeBody(configuration: Configuration) -> some View {
        let v = NSColor(Color(hex: c)).usingColorSpace(.sRGB), light = v.map { $0.redComponent * 0.3 + $0.greenComponent * 0.59 + $0.blueComponent * 0.11 > 0.6 } ?? true
        configuration.label.foregroundStyle(light ? .black.opacity(0.6) : .white.opacity(0.85)).frame(width: 38, height: 20)
            .background(Color(hex: c), in: RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.5))).contentShape(Rectangle())
    }
}

/// The six colors of the project, or of a slide that has its own.
struct RoleColorsFields: View {
    @Binding var props: Dict
    var only: Set<String> = []      // of a drawing: those it uses
    @EnvironmentObject var model: AppModel

    var body: some View {
        let own = $props.obj("colors")
        if !model.catalog.colorSets.isEmpty {
            Menu("Ready Sets") {
                ForEach(model.catalog.colorSets, id: \.name) { s in Button(s.name.capitalized) { props["colors"] = .object(only.isEmpty ? s.colors : s.colors.filter { only.contains($0.key) }) } }
            }
        }
        ForEach(Roles.all.filter { only.isEmpty || only.contains($0) }, id: \.self) { r in
            ColorPicker(r.capitalized, selection: Binding(get: { Color(hex: own.wrappedValue[r]?.string ?? Roles.hex(r)) }, set: { own.wrappedValue[r] = .string(String($0.hex.prefix(7))) }), supportsOpacity: false)
        }
        Text(only.isEmpty ? "Ribbons, stripes, bands, paper things and any other color can take one of them by its name. It changes everywhere with it." : "Only this thing. Without them it has the colors of the slide.").font(.caption).foregroundStyle(.secondary)
    }
}

// MARK: - A ribbon across the frame, and stripes in a shape (motion/ribbon.py)

struct RibbonSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        // a line through points begins with a few to drag
        let r = Binding(get: { d["ribbon"]?.object ?? [:] }, set: { v in
            var v = v
            if v["line"]?.string == RibbonLine.through, RibbonLine.points(v).count < 2 { v["points"] = RibbonLine.json(RibbonLine.first(model.scene.width, model.scene.height)) }
            d["ribbon"] = .object(v)
        })
        Section("Ribbon") {
            let all = model.catalog.ribbon.filter { $0.matters(r.wrappedValue, model.catalog.ribbon) }
            ForEach(all.filter { BandPieces.stays.contains($0.key) }, id: \.key) { p in SettingField(p: p, params: r, def: p.def) }
            PartTitle("Line and movement")
            Menu("Ready Looks") { ForEach(BandPieces.Ribbon.allCases, id: \.self) { k in Button(k.rawValue) { d = BandPieces.ribbon(k, model.scene.width, model.scene.height, from: d) } } }
                .help("Sets everything below and where the ribbon lies. Its colors and its width stay")
            ForEach(all.filter { !BandPieces.stays.contains($0.key) }, id: \.key) { p in
                SettingField(p: p, params: r, def: p.def)
                if p.key == "line", r.wrappedValue["line"]?.string == RibbonLine.through {
                    Text("Drag the points in Edit mode. Click a small dot to add a point, right-click a point to remove it. The ribbon ends where they end: put the outer ones outside of the frame.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct StripesFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = $d.obj("stripes"), all = model.catalog.stripes
        ForEach(all.filter { $0.matters(s.wrappedValue, all) }, id: \.key) { p in SettingField(p: p, params: s, def: p.def) }
        if Bands.parse(s.wrappedValue["colors"]?.string ?? "").contains(Bands.none) {
            Toggle("Color in the empty ones", isOn: $d.has("color") { .string("main") }).help("Off: what lies below is seen through them")
            if d["color"] != nil { NamedColor("Color", $d.str("color", "main")) }
        }
    }
}

/// The points of a ribbon: px of the canvas while the ribbon has no place of its own, else they move with it.
enum RibbonLine {
    static let through = "through points"

    static func points(_ ribbon: Dict) -> [CGPoint] {
        (ribbon["points"]?.array ?? []).compactMap { p in p.array.flatMap { a in a[safe: 0]?.double.flatMap { x in a[safe: 1]?.double.map { CGPoint(x: x, y: $0) } } } }
    }
    static func json(_ p: [CGPoint]) -> JSONValue { .array(p.map { .array([.number(Double($0.x).rounded()), .number(Double($0.y).rounded())]) }) }

    static func first(_ w: Double, _ h: Double) -> [CGPoint] { [(-0.1, 0.6), (0.3, 0.42), (0.7, 0.58), (1.1, 0.4)].map { CGPoint(x: w * $0.0, y: h * $0.1) } }

    /// How far the ribbon stands from where its points say.
    static func shift(_ d: Dict, _ w: Double, _ h: Double) -> CGSize {
        let p = d["position"]?.array?.compactMap(\.double) ?? []; return p.count == 2 ? CGSize(width: p[0] - w / 2, height: p[1] - h / 2) : .zero
    }
}

/// The points over the preview: drag one, click a dot between two to add one.
struct RibbonOverlay: View {
    @EnvironmentObject var model: AppModel
    let k: CGFloat

    var body: some View {
        if let id = model.selection, let l = model.scene.layers.first(where: { $0.id == id }), l.type == "ribbon", !l.isLocked, model.lockedAround == nil, let r = l.d["ribbon"]?.object, r["line"]?.string == RibbonLine.through {
            let pts = RibbonLine.points(r), by = RibbonLine.shift(l.d, model.scene.width, model.scene.height), at = { (p: CGPoint) in CGPoint(x: (p.x + by.width) * k, y: (p.y + by.height) * k) }
            ZStack(alignment: .topLeading) {
                Path { $0.addLines(pts.map(at)) }.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])).allowsHitTesting(false)
                ForEach(pts.indices.dropLast(), id: \.self) { n in
                    let a = at(pts[n]), b = at(pts[n + 1])
                    if hypot(a.x - b.x, a.y - b.y) > 26 {
                        Circle().fill(Color.accentColor.opacity(0.7)).frame(width: 6, height: 6).frame(width: 14, height: 14).contentShape(Circle())
                            .offset(x: (a.x + b.x) / 2 - 7, y: (a.y + b.y) / 2 - 7)
                            .onTapGesture { var p = pts; p.insert(CGPoint(x: (pts[n].x + pts[n + 1].x) / 2, y: (pts[n].y + pts[n + 1].y) / 2), at: n + 1); store(p, id) }
                            .help("Add a point here")
                    }
                }
                ForEach(pts.indices, id: \.self) { n in
                    // what lies out of the frame waits at its border, to be taken from there
                    let q = at(pts[n]), a = CGPoint(x: min(max(q.x, 9), model.scene.width * k - 9), y: min(max(q.y, 9), model.scene.height * k - 9)), out = hypot(a.x - q.x, a.y - q.y) > 9
                    Circle().fill(out ? Color.accentColor : .white).overlay(Circle().stroke(Color.accentColor, lineWidth: 2)).frame(width: 10, height: 10).frame(width: 18, height: 18).contentShape(Circle())
                        .offset(x: a.x - 9, y: a.y - 9)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { v in var p = pts; p[n] = CGPoint(x: v.location.x / k - by.width, y: v.location.y / k - by.height); store(p, id) })
                        .contextMenu { Button("Remove Point", role: .destructive) { if pts.count > 2 { var p = pts; p.remove(at: n); store(p, id) } } }
                        .help(out ? "It lies outside of the frame" : "")
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)      // a layer larger than the canvas must not stretch it
        }
    }

    private func store(_ p: [CGPoint], _ id: Layer.ID) {
        guard let i = model.scene.layers.firstIndex(where: { $0.id == id }) else { return }
        var r = model.scene.layers[i].d["ribbon"]?.object ?? [:]; r["points"] = RibbonLine.json(p); model.scene.layers[i].d["ribbon"] = .object(r)
    }
}

// MARK: - Ready looks: the same ribbon or shape with other settings

enum BandPieces {
    enum Ribbon: String, CaseIterable { case wave = "Wave", straight = "Straight", floor = "Floor" }
    enum Shape: String, CaseIterable { case wheel = "Wheel", stripes = "Stripes over the Screen", figures = "Figures along an Empty Frame", over = "Figures over the Screen", clear = "Place to Keep Clear of Figures" }

    /// What a ready look of a ribbon leaves as it is.
    static let stays = ["colors", "width"]

    /// A ribbon as a wave, a straight one or a floor. Its colors and its width stay.
    static func ribbon(_ kind: Ribbon, _ w: Double, _ h: Double, from d: Dict = [:]) -> Dict {
        var d = d, r = d["ribbon"]?.object ?? [:]; let wide = r["width"]?.double ?? (min(w, h) * 0.2).rounded(), old = d["name"]?.string
        r = r.filter { stays.contains($0.key) }
        switch kind {
        case .wave: r.merge(["line": .string("wave"), "runs": .string("left"), "comes": .string("from the side"), "goes": .string("from the side"), "height": .number((wide * 0.2).rounded()), "length": .number((w * 0.7).rounded())]) { $1 }
        case .straight: r.merge(["comes": .string("from the side"), "goes": .string("from the side")]) { $1 }
        case .floor: r.merge(["below": .string("the last color"), "comes": .string("from below"), "swing": .number(0.3)]) { $1 }
        }
        r["width"] = .number(wide); let floor = kind == .floor
        d["type"] = .string("ribbon"); d["ribbon"] = .object(r); d["position"] = .array([.number((w / 2).rounded()), .number((floor ? h * 0.87 : h / 2).rounded())])
        if old == nil || old == "Ribbon" || old == "Floor" { d["name"] = .string(floor ? "Floor" : "Ribbon") }
        d["role"] = .string(floor ? "floor" : "ribbon"); return d
    }

    /// A filled circle whose bands reach over the screen and turn, or a rectangle over the screen with stripes. When it comes and goes stays.
    static func shape(_ kind: Shape, _ w: Double, _ h: Double, from d: Dict = [:]) -> Dict {
        var d = d
        for k in ["shape", "size", "radius", "color", "gradient", "stripes", "empty", "clear", "edge"] { d[k] = nil }
        if d["in"]?.object?["preset"]?.string == "wipe" { d["in"] = nil }      // what a new shape has; it would cut the bands
        d["type"] = .string("shape"); d["position"] = .array([.number((w / 2).rounded()), .number((h / 2).rounded())])
        switch kind {
        case .wheel:
            let side = (min(w, h) * 0.6).rounded(), far = (hypot(w, h) - side) / 2
            d.merge(["shape": .string("ellipse"), "size": .array([.number(side), .number(side)]), "color": .string("light"), "role": .string("ornament"),
                     "edge": .object(["kind": .string("bands"), "params": .object(["colors": .string("bright main warm main light main bright warm"), "width": .number(min(900, far.rounded())), "stands": .string("turning"), "moves": .string("evenly"),
                                                                                    "pieces": .number(9), "gap": .number(0.14)])])]) { $1 }
        case .stripes:
            d.merge(["size": .array([.number(w), .number(h)]), "color": .string("main"), "role": .string("background"),
                     "stripes": .object(["colors": .string("bright main"), "width": .number((min(w, h) * 0.1).rounded()), "runs": .string("forward")])]) { $1 }
        case .figures, .over:      // over a clip they are a frame, a few of them are thrown over the screen, and they can grow into the next slide
            let all = kind == .over, side = (min(w, h) * 0.75).rounded()
            d.merge(["shape": .string(all ? "rect" : "ellipse"), "empty": .bool(true), "size": .array([.number(all ? w : side), .number(all ? h : side)]), "role": .string("frame"),
                     "edge": .object(["kind": .string("scatter"), "params": .object(["fill": .string("blossom"), "size": .number((min(w, h) * 0.15).rounded()), "appear": .number(1)]
                         .merging(all ? ["where": .string("all over"), "count": .number(12)] : [:]) { $1 })])]) { $1 }
        case .clear:      // no scattered figure lies on it
            let side = min(w, h); d["role"] = nil
            d.merge(["shape": .string("ellipse"), "clear": .bool(true), "size": .array([.number((side * 0.36).rounded()), .number((side * 0.46).rounded())])]) { $1 }
        }
        return d
    }
}

extension AppModel {
    func addRibbon(_ kind: BandPieces.Ribbon = .wave) { add(Layer(d: BandPieces.ribbon(kind, scene.width, scene.height))) }
}
