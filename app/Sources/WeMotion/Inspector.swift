import SwiftUI

struct Inspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let _ = Roles.now = Roles.usual.merging(model.roleColors.compactMapValues(\.string)) { $1 }
        Form {
            if let id = model.selection, let l = model.scene.layers.first(where: { $0.id == id }) {
                StateSection(ids: [id])
                LayerInspector(d: model.layerBinding(id))
                    .id(id).disabled(l.isLocked || model.lockedAround != nil)
            } else if model.selected.count > 1 {
                StateSection(ids: model.selected)
                SelectionSection()
            } else {
                StateSection(ids: [])
                SceneInspector().disabled(model.lockedAround != nil)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Scene

struct SceneInspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let p = $model.scene.props
        Section("Canvas") {
            Menu("Size: \(Int(model.scene.width))×\(Int(model.scene.height))") {
                Button("1920×1080 — landscape") { set(1920, 1080) }
                Button("1080×1920 — vertical (Reels, Shorts)") { set(1080, 1920) }
                Button("1080×1080 — square") { set(1080, 1080) }
                Button("3840×2160 — 4K") { set(3840, 2160) }
            }
            NumField(label: "Width", value: p.num("width", 1920))
            NumField(label: "Height", value: p.num("height", 1080))
            NumField(label: "FPS", value: p.num("fps", 30))
            NumField(label: "Active zone, s", value: Binding(get: { model.scene.zoneEnd }, set: { model.setZone($0) }))
                .help(model.trail.isEmpty ? "How long the video is. Only you change it, here or with its flag in the Marks lane; what lies later on the timeline is kept, but it is not in the video"
                      : "Nothing after it is ever seen outside this slide. Only you change it, here or with its flag in the Marks lane")
            if model.scene.lastEnd > 0, abs(model.scene.lastEnd - model.scene.zoneEnd) > 0.0005 { Button("End It with the Last Piece") { model.zoneToLastPiece() } }
            if !model.trail.isEmpty {
                NumField(label: "Seen outside, s", value: Binding(get: { model.scene.duration - model.cutBefore }, set: { model.scene.props["duration"] = .number(min($0 + model.cutBefore, model.scene.zoneEnd)) }))
                    .help("How long this slide is there in its place, never longer than its active zone")
            }
            ColorPicker("Preview background", selection: p.color("preview_bg", "#2B2F3A"), supportsOpacity: false)
        }
        StyleSection()
        AddOnSections()
        Section("File") {
            Text(model.fileURL?.path ?? "not saved").font(.caption).textSelection(.enabled)
            Text("Layers: \(model.scene.layers.count)").foregroundStyle(.secondary)
        }
        Section("Engine") {
            Text(model.root.path).font(.caption).textSelection(.enabled)
            HStack {
                Button("Choose Folder…") { model.chooseEngineRoot() }
                Button("Restart") { model.restartEngine() }
                    .help("Needed after editing motion/*.py, e.g. adding a preset")
            }
        }
    }

    private func set(_ w: Double, _ h: Double) {
        model.scene.props["width"] = .number(w); model.scene.props["height"] = .number(h)
    }
}

// MARK: - Layer

struct LayerInspector: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var type: String { d["type"]?.string ?? "" }

    var body: some View {
        if type == "image", FigureSheet.windows(d).isEmpty, let r = model.selectedRegion, r < $d.regionCount {
            RegionInspector(index: r, d: $d)
        } else {
            own
            AddOnSections(layer: model.selection)
        }
    }

    /// What it cannot be without. Everything else is added (AddOns.swift).
    @ViewBuilder private var own: some View {
        switch type {
        case "text": TextSection(d: $d); FillSection(d: $d)
        case "bubble": TextSection(d: $d); Section("Bubble") { BubbleFields(d: $d) }
        case "image": ImageSection(d: $d)
        case "video": if d["page"] != nil { PageSection(d: $d, pages: model.pages) }; VideoSection(d: $d); ClipSoundSection(d: $d)
        case "sound": SoundSection(d: $d)
        case "svg": SvgSection(d: $d)
        case "shape": ShapeSection(d: $d); FillSection(canBeEmpty: true, d: $d)
        case "ribbon": RibbonSection(d: $d)
        case "lyrics": LyricsSection(d: $d)
        case "slide": SlideSection(d: $d)
        case "flight": FlightSection(d: $d)
        case "zone": ZoneSection(d: $d)
        default: Text("Unknown layer type: \(type)")
        }
        if type == "slide", let i = model.selectedIndex { StyleSection(layer: model.selection); PlacesSection(index: i) }
        else if type != "zone", let i = model.selectedIndex { Section("Time") { TimeRows(d: $d, index: i) } }
        if !["flight", "lyrics", "zone", "sound"].contains(type) {
            if !(model.scene.layers.first { $0.id == model.selection }.map(model.scene.isPanel) ?? false) { PositionSection(d: $d) }
            // its part in the behavior of the slide around it
            if model.scene.hasPanels, d["inset"] == nil { InPanelsSection(id: model.selection, d: $d) }
            if model.scene.behavior == "carousel", type == "slide", d["inset"] == nil { InCarouselSection(d: $d) }
            if model.scene.behavior == "relay" { InRelaySection(d: $d) }
            if model.insideCollage { ElementSection(d: $d) }
        }
    }
}

struct PositionSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let c = [(model.scene.width / 2).rounded(), (model.scene.height / 2).rounded()]
        Section("Position") {
            NumField(label: "Center X", value: $d.item("position", 0, c))
            NumField(label: "Center Y", value: $d.item("position", 1, c))
            if d["inset"] == nil, d["type"]?.string == "slide" { NumField(label: "Scale", value: $d.num("scale", 1)) }
            Button("Center") { d["position"] = .array(c.map { .number($0) }) }
        }
    }
}

/// One region of a sliced image: its own In / Out.
struct RegionInspector: View {
    let index: Int
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        let name = regionName(index, rows: $d.regionRows, cols: $d.regionCols)
        Section {
            HStack {
                Text(name).font(.headline)
                Spacer()
                Button("Whole Layer") { model.selectedRegion = nil }
            }
            Picker("Region", selection: Binding(get: { index }, set: { model.selectedRegion = $0 })) {
                ForEach(0..<$d.regionCount, id: \.self) { i in
                    Text(regionName(i, rows: $d.regionRows, cols: $d.regionCols)).tag(i)
                }
            }
            Text("“Same as layer” uses the layer’s animation. Click another region on the canvas or in the timeline to switch.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text("Region") }
        let r = $d.region(index)
        Section("In") { AnimFields(key: "in", kind: .enter, d: r, inheritable: true) }
        Section("Out") { AnimFields(key: "out", kind: .out, d: r, inheritable: true) }
    }
}

struct TextSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    private var bubble: Bool { d["type"]?.string == "bubble" }

    var body: some View {
        Section(bubble ? "Words" : "Text") {
            if d["line"] != nil { ScriptLineFields(d: $d) }
            else { TextEditor(text: $d.str("text", "")).font(.body).frame(minHeight: 50, maxHeight: 90) }
            HStack {
                TextField("Font", text: $d.str("font", bubble ? BubbleFields.font(model.catalog.fonts) : "Inter-ExtraBold"))
                Menu {
                    let inter = model.catalog.fonts.filter { $0.hasPrefix("Inter") }
                    if !inter.isEmpty {
                        Section("Inter") { ForEach(inter, id: \.self) { f in Button(f) { d["font"] = .string(f) } } }
                    }
                    Section("All fonts") {
                        ForEach(model.catalog.fonts, id: \.self) { f in Button(f) { d["font"] = .string(f) } }
                    }
                } label: { Image(systemName: "textformat") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if let f = d["font"]?.string, !model.catalog.fonts.isEmpty, !model.catalog.fonts.contains(f), !f.contains("/") {
                Text("Font “\(f)” not found").font(.caption).foregroundStyle(.red)
            }
            NumField(label: "Size", value: $d.num("size", bubble ? 48 : 160))
            if !bubble { Picker("Animate by", selection: $d.str("split", "chars")) {
                Text("characters").tag("chars"); Text("words").tag("words"); Text("lines").tag("lines")
            } }
            Picker("Alignment", selection: $d.str("align", "center")) {
                Text("left").tag("left"); Text("center").tag("center"); Text("right").tag("right")
            }
            if !bubble { NumField(label: "Tracking", value: $d.num("tracking", 0)) }
            NumField(label: "Line height", value: $d.num("line_height", bubble ? 1.12 : 1.15))
        }
    }
}

struct ImageSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Image") {
            HStack {
                Text(d["src"]?.string ?? "—").lineLimit(2).truncationMode(.middle).font(.caption)
                Spacer()
                Button("Replace…") {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.image]
                    if p.runModal() == .OK, let u = p.url { 
                        if d["place"] != nil, let i = model.selectedIndex { model.fillPlace([i], with: u) }
                        else { d["src"] = .string(model.relativePath(u)); d["figures"] = nil; d["crop"] = nil; AddOn.forget("figures", &d) }
                    }
                }
            }
            NumField(label: FigureSheet.windows(d).isEmpty && d["crop"] == nil ? "Width, px" : "Whole picture width, px", value: $d.num("width", 500))
        }
    }
}

/// The lyrics layer: words come from the project's song; here you steer how they move.
struct LyricsSection: View {
    @Binding var d: Dict

    static let kinds = [("verse", "Verse"), ("pre", "Pre-chorus"), ("chorus", "Chorus"), ("bridge", "Bridge")]
    static let defaultExit = ["verse": "knock", "pre": "fall", "chorus": "knock", "bridge": "float"]
    static let exits = [("knock", "knocked off"), ("fall", "fall down"), ("float", "float up"), ("fade_out", "fade")]

    private func sectionValue(_ kind: String, _ key: String) -> JSONValue? {
        d["sections"]?.object?[kind]?.object?[key]
    }

    private func setSection(_ kind: String, _ key: String, _ v: JSONValue?) {
        var secs = d["sections"]?.object ?? [:]
        var s = secs[kind]?.object ?? [:]
        s[key] = v
        secs[kind] = s.isEmpty ? nil : .object(s)
        d["sections"] = secs.isEmpty ? nil : .object(secs)
    }

    private func exit(_ kind: String) -> Binding<String> {
        Binding(get: { sectionValue(kind, "exit")?.string ?? Self.defaultExit[kind] ?? "knock" },
                set: { setSection(kind, "exit", .string($0)) })
    }

    var body: some View {
        Section("Lyrics") {
            Text("Words, timing and sections come from the song (music in the project). Change the seed for another take of the random tilts and delays.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Words") {
                Button("Words & Roles…") { CastBrowser.open() }
                    .help("Which role each word plays (hero, name, backing…), and why")
            }
            NumField(label: "Seed", value: $d.num("seed", 1))
            NumField(label: "Verse tilt, °", value: Binding(
                get: { sectionValue("verse", "angle")?.double ?? 7 },
                set: { setSection("verse", "angle", .number($0)) }))
            LabeledContent("Look") {
                HStack {
                    Text(d["look"]?.string ?? "Paper Pop").lineLimit(1)
                    Button("Browse…") { LooksBrowser.open() }
                }
            }
        }
        ScrollSection(d: $d)
        PlaceSection(d: $d)
        Section("Exits by section") {
            ForEach(Self.kinds, id: \.0) { kind, label in
                Picker(label, selection: exit(kind)) {
                    ForEach(Self.exits, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
        }
    }
}

/// Something that flies through the parts of the song without words (motion/flight.py).
struct FlightSection: View {
    @Binding var d: Dict

    var body: some View {
        Section("Flight") {
            Picker("Path", selection: $d.str("path", "circle")) {
                Text("circle").tag("circle"); Text("hover").tag("hover"); Text("cross").tag("cross")
            }
            NumField(label: "How many", value: $d.num("count", 1))
            NumField(label: "Size, px", value: $d.num("size", 420))
            NumField(label: "Radius, px", value: $d.num("radius", 420))
            if (d["path"]?.string ?? "circle") == "circle" {
                NumField(label: "Seconds per circle", value: $d.num("period", 9))
                NumField(label: "Tilt (1 = from below)", value: $d.num("tilt", 0.5))
            }
            NumField(label: "Center X", value: $d.item("position", 0, [960, 540]))
            NumField(label: "Center Y", value: $d.item("position", 1, [960, 540]))
            NumField(label: "Seed", value: $d.num("seed", 1))
            Text("Appears by itself where nobody sings.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ShapeSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @ObservedObject private var library = ShapeCatalog.shared

    var body: some View {
        Section("Shape") {
            Menu("Make It…") { ForEach(BandPieces.Shape.allCases, id: \.self) { k in Button(k.rawValue) { d = BandPieces.shape(k, model.scene.width, model.scene.height, from: d) } } }
                .help("Something ready of this shape. It sets the form, the fill, the edge and the place at once, everything can be changed afterwards")
            Picker("Form", selection: $d.str("shape", "rect")) {
                Text("rectangle").tag("rect"); Text("ellipse").tag("ellipse"); Text("cloud").tag("cloud"); Text("burst").tag("burst")
                let form = d["shape"]?.string ?? "rect", more = Set(library.shapes.map(\.name) + [form]).subtracting(["rect", "ellipse", "cloud", "burst", "circle"]).sorted()
                Divider(); ForEach(more, id: \.self) { Text($0).tag($0) }
                if form == "circle" { Text("circle").tag("circle") }
            }
            .help("Below the line are the figures of your library")
            .onAppear { library.load(model) }
            NumField(label: "Width", value: $d.item("size", 0, [400, 40]))
            NumField(label: "Height", value: $d.item("size", 1, [400, 40]))
            if (d["shape"]?.string ?? "rect") == "rect" { NumField(label: "Corner radius", value: $d.num("radius", 0)) }
        }
    }
}

struct FillSection: View {
    var canBeEmpty = false      // a shape can be nothing but its edge
    @Binding var d: Dict

    var body: some View {
        Section("Fill") {
            Picker("Type", selection: Binding(
                get: { canBeEmpty && d["clear"] == .bool(true) ? 3 : canBeEmpty && d["empty"] == .bool(true) ? 2 : canBeEmpty && d["stripes"] != nil ? 4 : d["gradient"] != nil ? 1 : 0 },
                set: { g in
                    d["empty"] = g == 2 ? .bool(true) : nil
                    d["clear"] = g == 3 ? .bool(true) : nil
                    if g == 4 { d["stripes"] = d["stripes"] ?? .object([:]); return }
                    if g > 1 { return }
                    d["stripes"] = nil
                    if g == 1 {
                        let c = d["color"]?.string ?? "#FFFFFF"
                        d["gradient"] = .array([.string(c), .string("#FF8A1F")])
                    } else { d["gradient"] = nil }
                })) {
                Text("color").tag(0); Text("gradient").tag(1); if canBeEmpty { Text("stripes").tag(4); Text("empty").tag(2); Text("keep clear").tag(3) }
            }
            if canBeEmpty && d["clear"] == .bool(true) { Text("Not seen. Scattered figures stay out of it, over a face for example, until they grow over the screen.").font(.caption).foregroundStyle(.secondary) }
            else if canBeEmpty && d["empty"] == .bool(true) { Text("Only its edge is seen, whatever lies below shows through.").font(.caption).foregroundStyle(.secondary) }
            else if canBeEmpty && d["stripes"] != nil { StripesFields(d: $d) }
            else if d["gradient"] != nil {
                let n = max(d["gradient"]?.array?.count ?? 2, 2)
                ForEach(0..<n, id: \.self) { i in NamedColor(i == 0 ? "Top" : i == n - 1 ? "Bottom" : "Color \(i + 1)", $d.gradientText("gradient", i)) }
                if !canBeEmpty { Toggle("As flat bands", isOn: Binding(get: { d["gradient_bands"] == .bool(true) }, set: { d["gradient_bands"] = $0 ? .bool(true) : nil })).help("The colors lie one under another over the height of the letters, without passing into each other") }
            } else {
                NamedColor("Color", $d.str("color", "#FFFFFF"))
            }
        }
    }
}

struct StrokeFields: View {
    @Binding var d: Dict

    var body: some View {
        NumField(label: "Width", value: $d.obj("stroke").num("width", 8))
        NamedColor("Color", $d.obj("stroke").str("color", "#000000"))
    }
}

struct LetterShadowFields: View {
    @Binding var d: Dict

    var body: some View {
        let s = $d.obj("shadow")
        NumField(label: "Offset X", value: s.item("offset", 0, [6, 8]))
        NumField(label: "Offset Y", value: s.item("offset", 1, [6, 8]))
        NumField(label: "Blur", value: s.num("blur", 0))
        NumField(label: "Opacity 0…1", value: s.num("opacity", 0.6))
        NamedColor("Color", s.str("color", "#000000"))
    }
}

// MARK: - Animation

/// The rule of the inspector: a ready look, kind or preset sets everything below it, down to the next title. What it does not set stands above it or under a title of its own.
/// A menu that reaches further than that is called "Make It…".
struct PartTitle: View {
    let title: String, line: Bool      // the rows of a form have lines already, those of an effect have none
    init(_ title: String, line: Bool = false) { self.title = title; self.line = line }
    var body: some View { VStack(alignment: .leading, spacing: 6) { if line { Divider() }; Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }.padding(.top, line ? 4 : 14).accessibilityAddTraits(.isHeader) }
}

struct AnimFields: View {
    enum Kind { case enter, out, transition }
    let key: String
    let kind: Kind
    @Binding var d: Dict
    /// For image regions: "" means "same as layer", and a separate None switches the animation off.
    var inheritable = false
    @EnvironmentObject var model: AppModel

    private static let off = "__none__"
    private static func presets(_ kind: Kind, _ model: AppModel) -> [PresetInfo] { kind == .transition ? model.catalog.transitions : model.catalog.enter }
    private var presets: [PresetInfo] { Self.presets(kind, model) }
    private var current: String {
        guard let a = d[key] else { return "" }
        return a.object?["preset"]?.string ?? (inheritable ? Self.off : "")
    }
    /// A slide leaves at its own end, so its exit needs no time.
    private var isSlide: Bool { d["type"]?.string == "slide" }
    private var info: PresetInfo? { presets.first { $0.name == current } }

    var body: some View {
        Picker("Preset", selection: Binding(get: { current }, set: setPreset)) {
            if inheritable {
                Text("Same as layer").tag("")
                Text("None").tag(Self.off)
            } else if current.isEmpty { Text(d[key]?.object?["style"]?.string ?? "—").tag("") }
            ForEach(presets) { p in Text(p.name).tag(p.name) }
        }
        if let info {
            if !info.doc.isEmpty { Text(info.doc).font(.caption).foregroundStyle(.secondary) }
            let a = $d.obj(key)
            if current == "shapes" { ShapesParams(info: info, params: a.obj("params")) }
            else if current == "overgrow" { OvergrowParams(info: info, params: a.obj("params")) }
            else if !info.settings.isEmpty {
                let params = a.obj("params")
                ForEach(info.settings.filter { $0.matters(params.wrappedValue, info.settings) }, id: \.key) { p in SettingField(p: p, params: params, def: p.def) }
            } else {
                ForEach(info.params, id: \.key) { p in
                    ParamField(key: p.key, def: p.value, params: a.obj("params"), choices: info.choices[p.key] ?? [])
                }
            }
            if current != "appear" {
                Picker("Easing", selection: a.str("easing", kind == .out ? info.outEasing : info.easing)) {
                    ForEach(model.catalog.easings, id: \.self) { Text($0).tag($0) }
                }
            }
            PartTitle("When")
            if kind == .out && !isSlide {
                Toggle("Leaves at its end", isOn: Binding(get: { a.wrappedValue["at"] == nil }, set: { on in
                    let long = model.selectedIndex.map { let s = model.scene.span($0); return s.upperBound - s.lowerBound } ?? 1
                    a.wrappedValue["at"] = on ? nil : .number((max(long - max(info.duration ?? 0, 0.5), 0) * 100).rounded() / 100)
                }))
                .help("Off: at a moment of its own, counted from its start")
                if a.wrappedValue["at"] != nil { NumField(label: "Leaves after, s", value: a.num("at", 0)) }
            }
            if current == "appear" {   // a moment, not a motion: no duration, no easing
                if !inheritable { NumField(label: "Stagger, s", value: a.num("stagger", kind == .out ? 0 : 0.05)) }
            } else {
                NumField(label: "Duration, s", value: a.num("duration", info.duration ?? (kind == .out ? 0.4 : 0.6)))
                if !inheritable && kind != .transition {
                    NumField(label: "Stagger, s", value: a.num("stagger", kind == .out ? 0 : 0.05))
                }
            }
            if kind == .transition {
                Toggle("Hold the last frame of the one before", isOn: Binding(get: { a.wrappedValue["before"]?.string == "hold" }, set: { a.wrappedValue["before"] = $0 ? .string("hold") : nil }))
                    .help("Off: it plays on into what was trimmed off. On: it stands still at the cut, nothing after it is seen or heard")
            }
            if kind == .enter {
                NumField(label: "Delay, s", value: a.num("delay", 0))
            }
            if kind == .enter && !inheritable {
                Picker("Order", selection: a.str("order", "forward")) {
                    Text("forward").tag("forward"); Text("reverse").tag("reverse")
                    Text("from center").tag("center"); Text("random").tag("random")
                }
            }
        }
    }

    private func setPreset(_ name: String) {
        if name.isEmpty { d[key] = nil } else if name == Self.off { d[key] = .object([:]) } else { Self.set(name, key, kind, &d, model) }
    }

    static func set(_ name: String, _ key: String, _ kind: Kind, s: Subject) { set(name, key, kind, &s.place.wrappedValue, s.model) }

    /// Another preset keeps the settings both have.
    static func set(_ name: String, _ key: String, _ kind: Kind, _ d: inout Dict, _ model: AppModel) {
        let info = presets(kind, model).first { $0.name == name }
        var a = d[key]?.object ?? [:]
        a["preset"] = .string(name)
        // drop parameters the new preset doesn't have
        let known = Set(info?.params.map { $0.key } ?? [])
        if var ps = a["params"]?.object {
            ps = ps.filter { known.contains($0.key) }
            a["params"] = ps.isEmpty ? nil : .object(ps)
        }
        a["easing"] = nil
        d[key] = .object(a)
    }
}

struct ParamField: View {
    let key: String
    let def: JSONValue
    @Binding var params: Dict
    var choices: [String] = []

    static let names = ["height": "Drop height", "fall": "Fall portion", "squash": "Squash",
                        "amp": "Amplitude", "speed": "Speed", "phase": "Phase offset", "distance": "Distance",
                        "tilt": "Tilt", "angle": "Angle", "from_scale": "Start scale", "scale": "Scale",
                        "radius": "Blur", "from": "From", "bounce": "Bounce", "swing": "Swing, °",
                        "power": "Power", "spin": "Spin, °", "gravity": "Gravity", "wave": "Outer pieces later",
                        "spread": "Spread", "turn": "Turn, °", "lift": "Lift", "soft": "Softness", "rough": "Rough edge", "rim": "Paper rim",
                        "paper": "Paper", "color": "Color", "x": "Center X", "y": "Center Y"]

    var label: String { Self.names[key] ?? key }

    var body: some View {
        if !choices.isEmpty {
            Picker(label, selection: $params.str(key, def.string ?? choices[0])) {
                ForEach(choices, id: \.self) { c in
                    Text(["up": "top", "down": "bottom"][c] ?? c.replacingOccurrences(of: "_", with: " ")).tag(c)
                }
            }
        } else if key == "from" {
            Picker(label, selection: $params.str(key, def.string ?? "left")) {
                Text("left").tag("left"); Text("right").tag("right"); Text("top").tag("up"); Text("bottom").tag("down")
            }
        } else if def.string?.hasPrefix("#") == true {
            ColorPicker(label, selection: $params.color(key, def.string ?? "#FFFFFF"))
        } else if let n = def.double {
            NumField(label: label, value: $params.num(key, n))
        } else {
            LabeledContent(label) { TextField("", text: $params.str(key, def.string ?? "")) }
        }
    }
}

struct NumField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        LabeledContent(label) {
            TextField("", value: $value, format: .number.precision(.fractionLength(0...3)))
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
        }
    }
}
