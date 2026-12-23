import SwiftUI

struct Inspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            if let id = model.selection, model.scene.layers.contains(where: { $0.id == id }) {
                LayerInspector(d: model.layerBinding(id))
                    .id(id)
            } else if model.selected.count > 1 {
                SelectionSection()
            } else {
                SceneInspector()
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
            NumField(label: model.trail.isEmpty ? "Duration, s" : "Slide duration, s",
                     value: Binding(get: { model.scene.duration }, set: { model.scene.props["duration"] = .number($0) }))
            if model.trail.isEmpty, model.scene.layers.contains(where: \.isSlide) {
                Toggle("Ends with its last slide", isOn: Binding(
                    get: { model.scene.props["duration"] == nil },
                    set: { model.scene.props["duration"] = $0 ? nil : .number(model.scene.duration) }))
            }
            ColorPicker("Preview background", selection: p.color("preview_bg", "#2B2F3A"), supportsOpacity: false)
        }
        SongInspector()
        BehaviorSection()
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
    private var sheet: Bool { !FigureSheet.windows(d).isEmpty }   // poses from one picture

    var body: some View {
        if type == "image", !sheet, let r = model.selectedRegion, r < $d.regionCount {
            RegionInspector(index: r, d: $d)
        } else {
            layerBody
        }
    }

    @ViewBuilder private var layerBody: some View {
        switch type {
        case "text": TextSection(d: $d)
        case "image": ImageSection(d: $d)
        case "video": VideoSection(d: $d)
        case "svg": SvgSection(d: $d)
        case "shape": ShapeSection(d: $d)
        case "lyrics": LyricsSection(d: $d)
        case "slide": SlideSection(d: $d)
        case "flight": FlightSection(d: $d)
        default: Text("Unknown layer type: \(type)")
        }
        if type == "flight" { EffectsSection(d: $d) } else if type != "lyrics" { otherSections }
    }

    private var relayFlash: Dict {
        let usual: Dict = ["trail": .number(2.4)]
        return usual.merging(model.scene.props["relay"]?.object?["flash"]?.object ?? [:]) { $1 }
    }

    @ViewBuilder private var otherSections: some View {
        if type == "slide", let i = model.selectedIndex { PlacesSection(index: i) }
        let panel = model.scene.props["panels"] != nil && type == "slide" && d["in_panels"] == nil
        let screen = model.scene.behavior == "carousel" && type == "slide" && d["in_carousel"] == nil
        if model.scene.props["panels"] != nil { InPanelsSection(id: model.selection, d: $d) }
        if model.scene.behavior == "carousel", type == "slide" { InCarouselSection(d: $d) }
        if model.scene.behavior == "relay" { InRelaySection(d: $d) }
        if model.insideCollage { ElementSection(d: $d) }
        if type == "slide", let i = model.selectedIndex { SongInspector(layer: model.scene.layers[i]); BehaviorSection(layer: model.scene.layers[i]) }
        if type == "slide" { FrameSection(none: panel && model.scene.props["panels"]?.object?["frame"] != nil ? "as the others" : "none", d: $d) }
        if type == "image" { FiguresSection(d: $d) }
        if type == "image" || type == "video" { CutoutSection(d: $d) }
        if type == "image", !sheet { PiecesSection(d: $d) }
        if type == "image", !sheet, d["pieces"] == nil { SlicesSection(d: $d) }
        if type == "image" || type == "video" { PaperMotionSection(d: $d) }
        if type == "slide", !panel, !screen { StripSection(d: $d) }
        if type == "slide", !screen { AnimEditor(title: "Transition from the slide before", key: "transition", kind: .transition, d: $d) }
        EffectsSection(d: $d)
        if !["image", "svg", "video", "slide"].contains(type) { FillSection(d: $d) }
        if type == "text" { StrokeShadowSection(d: $d) }
        if !panel { Section("Position") {
            let c = [(model.scene.width / 2).rounded(), (model.scene.height / 2).rounded()]
            NumField(label: "Center X", value: $d.item("position", 0, c))
            NumField(label: "Center Y", value: $d.item("position", 1, c))
            if type == "slide" { NumField(label: "Scale", value: $d.num("scale", 1)) }
            else { NumField(label: "Layer start, s", value: $d.num("start", 0)) }
            Button("Center") { d["position"] = .array(c.map { .number($0) }) }
        } }
        let sliced = type == "image" && !sheet && d["pieces"] == nil && $d.regionCount > 0
        let lit = model.scene.behavior == "relay" && d["in_relay"]?.string != "still"
        if lit {
            Section("In, Idle, Out") { Text("Not used here: the relay brings the layer in and takes it away.").font(.caption).foregroundStyle(.secondary) }
        } else {
        AnimEditor(title: sliced ? "In — all regions" : "In", key: "in", kind: .enter, d: $d)
        AnimEditor(title: sliced ? "Idle — all regions" : "Idle", key: "idle", kind: .idle, d: $d)
        AnimEditor(title: sliced ? "Out — all regions" : "Out", key: "out", kind: .out, d: $d)
        }
        if lit || Flash.used(d) { FlashSection(d: $d, own: lit, base: lit ? relayFlash : [:]) }
        if Layer(d: d).canBePlace { TemplateSection(d: $d) }
    }
}

/// One region of a sliced image: its own In / Idle / Out.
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
        AnimEditor(title: "In", key: "in", kind: .enter, d: r, inheritable: true)
        AnimEditor(title: "Idle", key: "idle", kind: .idle, d: r, inheritable: true)
        AnimEditor(title: "Out", key: "out", kind: .out, d: r, inheritable: true)
    }
}

struct TextSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Text") {
            TextEditor(text: $d.str("text", ""))
                .font(.body).frame(minHeight: 50, maxHeight: 90)
            HStack {
                TextField("Font", text: $d.str("font", "Inter-ExtraBold"))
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
            NumField(label: "Size", value: $d.num("size", 160))
            Picker("Animate by", selection: $d.str("split", "chars")) {
                Text("characters").tag("chars"); Text("words").tag("words"); Text("lines").tag("lines")
            }
            Picker("Alignment", selection: $d.str("align", "center")) {
                Text("left").tag("left"); Text("center").tag("center"); Text("right").tag("right")
            }
            NumField(label: "Tracking", value: $d.num("tracking", 0))
            NumField(label: "Line height", value: $d.num("line_height", 1.15))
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
                        else { d["src"] = .string(model.relativePath(u)); d["figures"] = nil; d["crop"] = nil }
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

    private func beat(_ kind: String) -> Binding<Bool> {
        Binding(get: { sectionValue(kind, "beat").map { $0 == .bool(true) } ?? (kind != "bridge") },
                set: { setSection(kind, "beat", .bool($0)) })
    }

    var body: some View {
        Section("Lyrics") {
            Text("Words, timing and sections come from the song (music in the project). Change the seed for another take of the random tilts and delays.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Look") {
                HStack {
                    Text(d["look"]?.string ?? "Paper Pop").lineLimit(1)
                    Button("Browse…") { LooksBrowser.open() }
                }
            }
            LabeledContent("Words") {
                Button("Words & Roles…") { CastBrowser.open() }
                    .help("Which role each word plays (hero, name, backing…), and why")
            }
            NumField(label: "Seed", value: $d.num("seed", 1))
            NumField(label: "Verse tilt, °", value: Binding(
                get: { sectionValue("verse", "angle")?.double ?? 7 },
                set: { setSection("verse", "angle", .number($0)) }))
        }
        ScrollSection(d: $d)
        Section("Exits by section") {
            ForEach(Self.kinds, id: \.0) { kind, label in
                Picker(label, selection: exit(kind)) {
                    ForEach(Self.exits, id: \.0) { Text($0.1).tag($0.0) }
                }
                Toggle("\(label): bob on the beat", isOn: beat(kind))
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

    var body: some View {
        Section("Shape") {
            Picker("Form", selection: $d.str("shape", "rect")) {
                Text("rectangle").tag("rect"); Text("ellipse").tag("ellipse")
            }
            NumField(label: "Width", value: $d.item("size", 0, [400, 40]))
            NumField(label: "Height", value: $d.item("size", 1, [400, 40]))
            NumField(label: "Corner radius", value: $d.num("radius", 0))
        }
    }
}

struct FillSection: View {
    @Binding var d: Dict

    var body: some View {
        Section("Fill") {
            Picker("Type", selection: Binding(
                get: { d["gradient"] != nil },
                set: { g in
                    if g {
                        let c = d["color"]?.string ?? "#FFFFFF"
                        d["gradient"] = .array([.string(c), .string("#FF8A1F")])
                    } else { d["gradient"] = nil }
                })) {
                Text("color").tag(false); Text("gradient").tag(true)
            }
            .pickerStyle(.segmented)
            if d["gradient"] != nil {
                ColorPicker("Top", selection: $d.gradientColor("gradient", 0), supportsOpacity: false)
                ColorPicker("Bottom", selection: $d.gradientColor("gradient", 1), supportsOpacity: false)
            } else {
                ColorPicker("Color", selection: $d.color("color", "#FFFFFF"), supportsOpacity: false)
            }
        }
    }
}

struct StrokeShadowSection: View {
    @Binding var d: Dict

    var body: some View {
        Section("Stroke") {
            Toggle("Stroke", isOn: $d.has("stroke") { .object(["width": .number(8), "color": .string("#1B1B2F")]) })
            if d["stroke"] != nil {
                NumField(label: "Width", value: $d.obj("stroke").num("width", 8))
                ColorPicker("Stroke color", selection: $d.obj("stroke").color("color", "#000000"), supportsOpacity: false)
            }
        }
        Section("Shadow") {
            Toggle("Shadow", isOn: $d.has("shadow") {
                .object(["offset": .array([.number(8), .number(10)]), "blur": .number(6), "opacity": .number(0.5), "color": .string("#000000")])
            })
            if d["shadow"] != nil {
                let s = $d.obj("shadow")
                NumField(label: "Offset X", value: s.item("offset", 0, [6, 8]))
                NumField(label: "Offset Y", value: s.item("offset", 1, [6, 8]))
                NumField(label: "Blur", value: s.num("blur", 0))
                NumField(label: "Opacity 0…1", value: s.num("opacity", 0.6))
                ColorPicker("Shadow color", selection: s.color("color", "#000000"), supportsOpacity: false)
            }
        }
    }
}

// MARK: - Animation

struct AnimEditor: View {
    enum Kind { case enter, idle, out, transition }
    let title: String
    let key: String
    let kind: Kind
    @Binding var d: Dict
    /// For image regions: "" means "same as layer", and a separate None switches the animation off.
    var inheritable = false
    @EnvironmentObject var model: AppModel

    private static let off = "__none__"
    private var presets: [PresetInfo] { kind == .transition ? model.catalog.transitions : kind == .idle ? model.catalog.idle : model.catalog.enter }
    private var current: String {
        guard let a = d[key] else { return "" }
        return a.object?["preset"]?.string ?? (inheritable ? Self.off : "")
    }
    /// A slide leaves at its own end, so its exit needs no time.
    private var isSlide: Bool { d["type"]?.string == "slide" }
    private var info: PresetInfo? { presets.first { $0.name == current } }

    var body: some View {
        Section(title) {
            Picker("Preset", selection: Binding(get: { current }, set: setPreset)) {
                if inheritable {
                    Text("Same as layer").tag("")
                    Text("None").tag(Self.off)
                } else {
                    Text("None").tag("")
                }
                ForEach(presets) { p in Text(p.name).tag(p.name) }
            }
            if let info {
                if !info.doc.isEmpty { Text(info.doc).font(.caption).foregroundStyle(.secondary) }
                let a = $d.obj(key)
                if kind == .out && !isSlide {
                    NumField(label: "Starts at, s", value: a.num("at", max(model.scene.duration - 0.5, 0)))
                }
                if current == "flash" {
                    Text("How it shines and how long it lasts: Flash, below.").font(.caption).foregroundStyle(.secondary)
                    if !inheritable { NumField(label: "Stagger, s", value: a.num("stagger", kind == .out ? 0 : 0.05)) }
                } else if kind != .idle {
                    NumField(label: "Duration, s", value: a.num("duration", info.duration ?? (kind == .out ? 0.4 : 0.6)))
                    if !inheritable && kind != .transition {
                        NumField(label: "Stagger, s", value: a.num("stagger", kind == .out ? 0 : 0.05))
                    }
                    Picker("Easing", selection: a.str("easing", kind == .out ? info.outEasing : info.easing)) {
                        ForEach(model.catalog.easings, id: \.self) { Text($0).tag($0) }
                    }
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
                ForEach(current == "flash" ? [] : info.params, id: \.key) { p in   // a flash has a section of its own
                    ParamField(key: p.key, def: p.value, params: a.obj("params"), choices: info.choices[p.key] ?? [])
                }
            }
        }
    }

    private func setPreset(_ name: String) {
        if name.isEmpty { d[key] = nil; return }
        if name == Self.off { d[key] = .object([:]); return }
        var a = d[key]?.object ?? [:]
        a["preset"] = .string(name)
        // drop parameters the new preset doesn't have
        let known = Set(presets.first { $0.name == name }?.params.map { $0.key } ?? [])
        if var ps = a["params"]?.object {
            ps = ps.filter { known.contains($0.key) }
            a["params"] = ps.isEmpty ? nil : .object(ps)
        }
        if kind != .idle { a["easing"] = nil }
        if kind == .out && !isSlide && a["at"] == nil { a["at"] = .number(max((model.scene.duration - 0.5) * 100, 0).rounded() / 100) }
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
