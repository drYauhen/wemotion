import Foundation
import SwiftUI
import AppKit

/// A value from a scene's JSON/YAML. The scene is kept as a dictionary so that keys
/// the editor doesn't know about yet survive a round trip.
enum JSONValue: Hashable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null

    init(any: Any?) {
        guard let any, !(any is NSNull) else { self = .null; return }
        switch any {
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.map { JSONValue(any: $0) })
        case let o as [String: Any]: self = .object(o.mapValues { JSONValue(any: $0) })
        default: self = .null
        }
    }

    var any: Any {
        switch self {
        case .string(let s): return s
        case .number(let d): return (d == d.rounded() && abs(d) < 1e12) ? Int(d) as Any : d
        case .bool(let b): return b
        case .array(let a): return a.map { $0.any }
        case .object(let o): return o.mapValues { $0.any }
        case .null: return NSNull()
        }
    }

    var double: Double? { if case .number(let d) = self { return d }; return nil }
    var string: String? { if case .string(let s) = self { return s }; return nil }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
}

typealias Dict = [String: JSONValue]

struct Layer: Identifiable, Equatable {
    var id = UUID()
    var d: Dict

    var type: String { d["type"]?.string ?? "?" }

    var title: String {
        switch type {
        case "text", "bubble":
            if let line { return d["name"]?.string?.nonEmpty ?? Script.words[line]?.nonEmpty ?? "Line \(line)" }
            let t = (d["text"]?.string ?? "").split(separator: "\n").joined(separator: " ")
            return t.isEmpty ? type.capitalized : t
        case "image", "svg", "video", "sound":
            if let n = d["name"]?.string, !n.isEmpty { return n }
            if d["src"] == nil, let n = d["place"]?.object?["name"]?.string, !n.isEmpty { return n }
            return URL(fileURLWithPath: d["src"]?.string ?? pageFolder ?? type).lastPathComponent
        case "shape":
            if let n = d["name"]?.string?.nonEmpty { return n }
            let form = d["shape"]?.string ?? "rect"; return d["clear"] == .bool(true) ? "Keep Clear" : d["empty"] == .bool(true) ? "Empty Frame" : form == "rect" ? "Rectangle" : form.capitalized
        case "ribbon": return d["name"]?.string?.nonEmpty ?? "Ribbon"
        case "lyrics": return "Lyrics"
        case "slide": return d["name"]?.string ?? "Slide"
        case "zone": return d["name"]?.string?.nonEmpty ?? "Zone"
        case "flight": return "Flight: " + (d["src"]?.string ?? "hawk") + ", " + (d["path"]?.string ?? "circle")
        default: return type
        }
    }

    var icon: String {
        switch type {
        case "text": return "textformat"
        case "bubble": return "bubble.left"
        case "image": return d["outline"] != nil || d["edge"] != nil ? "scissors" : "photo"
        case "video": return "film"
        case "svg": return "scribble.variable"
        case "shape": return d["clear"] == .bool(true) ? "nosign" : d["empty"] == .bool(true) ? "circle.dashed" : d["shape"]?.string == "ellipse" ? "circle" : "rectangle"
        case "ribbon": return "water.waves"
        case "lyrics": return "music.note.list"
        case "slide": return "rectangle.stack"
        case "zone": return "character.textbox"
        case "flight": return "bird"
        case "sound": return "waveform"
        default: return "questionmark"
        }
    }
}

/// One slide open in the editor: its settings and its layers. The project is the root slide; a slide inside it is
/// a layer of type "slide" that holds the same things (motion/slides.py).
struct SceneDoc: Equatable {
    var props: Dict
    var layers: [Layer]

    init(json: Dict) {
        var p = json
        layers = (p.removeValue(forKey: "layers")?.array ?? []).compactMap { $0.object.map { Layer(d: $0) } }
        props = p
    }

    var json: Dict {
        var o = props
        o["layers"] = .array(layers.map { .object($0.d) })
        return o
    }

    /// The linked sets of effects of the project (EffectSets.swift).
    var effectSets: Dict {
        get { props["effect_sets"]?.object ?? [:] }
        set { props["effect_sets"] = newValue.isEmpty ? nil : .object(newValue) }
    }

    var width: Double { props["width"]?.double ?? 1920 }
    var height: Double { props["height"]?.double ?? 1080 }
    var fps: Double { props["fps"]?.double ?? 30 }
    /// Without a set duration the slide ends with the last piece in it that has an end.
    var duration: Double {
        if let d = props["duration"]?.double { return d }
        let st = starts
        return layers.indices.compactMap { i in
            let l = layers[i]
            return l.isSlide ? (st[i] ?? 0) + l.slideDuration : l.isZone ? nil : l.d["duration"]?.double.map { visitStart(l) + (l.d["start"]?.double ?? 0) + $0 }
        }.max() ?? 3
    }

    /// Start of every slide among the layers: {layer index: time}. Mirrors `place` in motion/slides.py.
    var starts: [Int: Double] {
        var t = 0.0, out: [Int: Double] = [:]
        for (i, l) in layers.enumerated() where l.isSlide {
            out[i] = l.d["gap"]?.double.map { max(0, t + $0) } ?? (l.d["start"]?.double ?? 0) + visitStart(l)
            t = out[i]! + l.slideDuration
        }
        return out
    }

    /// Named marks at moments of this slide. They are not drawn in the clip.
    var markers: [Marker] {
        get {
            (props["markers"]?.array ?? []).enumerated().compactMap { i, v in
                v.object.flatMap { o in o["t"]?.double.map { Marker(id: i, t: $0, name: o["name"]?.string ?? "") } }
            }
        }
        set {
            props["markers"] = newValue.isEmpty ? nil : .array(newValue.map {
                .object(["t": .number(($0.t * 100).rounded() / 100), "name": .string($0.name)])
            })
        }
    }

    static func blank(width: Double = 1920, height: Double = 1080) -> SceneDoc {
        SceneDoc(json: ["width": .number(width), "height": .number(height), "fps": .number(30), "duration": .number(4), "preview_bg": .string("#2B2F3A")])
    }
    /// A new project: how long it is, is said by the first things that are put in it (AppModel.zoned).
    static func new(width: Double = 1920, height: Double = 1080) -> SceneDoc { var s = blank(width: width, height: height); s.props["duration"] = nil; return s }

    // MARK: slides inside

    /// Settings that are the same for every slide of a project.
    static let shared = ["width", "height", "fps", "preview_bg", "shared", "effect_sets", "script"]
    /// Settings that belong to the place where a slide stands, not to what is in it.
    static let ofThePlace = ["use", "strip", "row", "track", "type", "start", "gap", "from", "scale", "position", "in", "idle", "out", "move", "effects", "ground_shadow",
                             "pin", "transition", "sound", "collage", "in_collage", "seed", "edge", "focus", "states", "visit", "inset", "shape", "in_panels", "in_carousel", "in_relay", "place", "off", "hidden", "locked", AddOn.off]

    /// The slide layer `l` of this scene, opened.
    func opened(_ l: Layer) -> SceneDoc {
        var o = content(l).d
        let size = o["size"]?.array?.compactMap(\.double) ?? []
        for k in Self.ofThePlace + ["size"] { o[k] = nil }
        for k in Self.shared { o[k] = props[k] }
        if size.count == 2 { o["width"] = .number(size[0]); o["height"] = .number(size[1]) }
        o["duration"] = .number(l.slideFrom + l.slideDuration)
        var s = SceneDoc(json: o)
        if s.props["active_until"] == nil { s.props["active_until"] = .number(s.wholeEnd) }
        return s
    }

    /// Writes an opened slide back into its layer.
    mutating func put(_ s: SceneDoc, into id: Layer.ID) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        let sized = content(layers[i]).d["size"] != nil   // a canvas of its own does not change the one around it
        for k in Self.shared where !(sized && (k == "width" || k == "height")) { props[k] = s.props[k] }
        let d = max(s.duration - layers[i].slideFrom, 0.1)
        if abs(d - layers[i].slideDuration) > 0.0005 { layers[i].setPin("end", nil) }   // a new length wins over the mark
        if layers[i].d["duration"] != nil || abs(d - layers[i].slideDuration) > 0.0005 { layers[i].d["duration"] = .number(d) }      // an inset can go with its visit
        var c = s.props.filter { Self.contentKeys.contains($0.key) }
        c["layers"] = .array(s.layers.map { .object($0.d) })
        // the end of the zone is written only when it is not where everything in the slide ends anyway
        if content(layers[i]).d["active_until"] == nil, abs(s.zoneEnd - s.wholeEnd) <= 0.0005 { c["active_until"] = nil }
        c["size"] = sized ? .array([.number(s.width), .number(s.height)]) : nil
        setContent(c, of: i)
    }

    /// Changes the list of layers but leaves every remaining slide where it stands in time.
    mutating func rearrange(_ change: (inout [Layer]) -> Void) {
        let old = Dictionary(uniqueKeysWithValues: starts.map { (layers[$0].id, $1) })
        change(&layers)
        for i in layers.indices where layers[i].isSlide {
            if let a = old[layers[i].id], let b = starts[i], abs(a - b) > 0.0005 { layers[i].setStart(a - visitStart(layers[i])) }
        }
    }
}

// MARK: - Preset catalog (comes from Python: python -m motion --catalog)

struct PresetInfo: Identifiable {
    var id: String { name }
    let name: String
    let easing: String
    let doc: String
    let params: [(key: String, value: JSONValue)]
    var duration: Double? = nil          // its natural length, when it is not the usual one
    var outEasing = "inCubic"
    var choices: [String: [String]] = [:]   // parameters that are a list to pick from
    var settings: [EffectInfo.Param] = []   // all of them in their order, when each has a name of its own
}

struct Catalog {
    var enter: [PresetInfo] = []
    var transitions: [PresetInfo] = []
    var idle: [PresetInfo] = []
    var collage = CollageCatalog()
    var edges: [EdgeInfo] = []
    var frames: [FrameInfo] = []
    var ribbon: [EffectInfo.Param] = [], stripes: [EffectInfo.Param] = []      // motion/ribbon.py
    var colorSets: [(name: String, colors: Dict)] = []
    var styles: [StyleInfo] = [], layerRoles: [(name: String, about: String)] = []      // motion/restyle.py
    var easings: [String] = []
    var formats: [String] = ["mov", "webm", "png", "preview"]
    var fonts: [String] = []
    var svgBehaviors: [PresetInfo] = []

    init() {}

    init(json: Dict) {
        func presets(_ k: String, in from: Dict? = nil) -> [PresetInfo] {
            ((from ?? json)[k]?.array ?? []).compactMap { $0.object }.map { o in
                let schema = o["schema"]?.object ?? [:], named = schema.values.allSatisfy { $0.object?["label"] != nil }
                return PresetInfo(name: o["name"]?.string ?? "?", easing: o["easing"]?.string ?? "outCubic",
                           doc: o["doc"]?.string ?? "",
                           params: (o["params"]?.object ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
                           duration: o["duration"]?.double, outEasing: o["out_easing"]?.string ?? "inCubic",
                           choices: (o["schema"]?.object ?? [:]).compactMapValues { $0.object?["choices"]?.array?.compactMap { $0.string } },
                           settings: named ? (o["order"]?.array ?? []).compactMap(\.string).compactMap { k in schema[k]?.object.map { .init(k, $0) } } : [])
            }
        }
        enter = presets("enter"); transitions = presets("transitions"); idle = presets("idle"); svgBehaviors = presets("svg_behaviors")
        edges = (json["edges"]?.array ?? []).compactMap { $0.object.flatMap(EdgeInfo.init) }
        frames = FrameInfo.parse(json["frames"])
        let fields = { (k: String) in (json["fields"]?.object?[k]?.array ?? []).compactMap(\.object).map { EffectInfo.Param($0["key"]?.string ?? "?", $0) } }
        ribbon = fields("ribbon"); stripes = fields("stripes")
        colorSets = (json["color_sets"]?.array ?? []).compactMap(\.object).map { ($0["name"]?.string ?? "?", $0["colors"]?.object ?? [:]) }
        styles = StyleInfo.parse(json["all_styles"]); layerRoles = (json["roles"]?.array ?? []).compactMap(\.object).map { ($0["name"]?.string ?? "?", $0["doc"]?.string ?? "") }
        let c = json["collage"]?.object ?? [:]
        collage = CollageCatalog(enter: presets("in", in: c), middle: presets("middle", in: c), out: presets("out", in: c))
        easings = (json["easings"]?.array ?? []).compactMap { $0.string }
        fonts = (json["fonts"]?.array ?? []).compactMap { $0.string }
        if let f = json["formats"]?.array { formats = f.compactMap { $0.string } }
    }
}

// MARK: - SwiftUI bindings to dictionary fields

extension Binding where Value == Dict {
    func num(_ k: String, _ def: Double) -> Binding<Double> {
        Binding<Double>(get: { wrappedValue[k]?.double ?? def }, set: { wrappedValue[k] = .number($0) })
    }
    func str(_ k: String, _ def: String) -> Binding<String> {
        Binding<String>(get: { wrappedValue[k]?.string ?? def }, set: { wrappedValue[k] = .string($0) })
    }
    func obj(_ k: String) -> Binding<Dict> {
        Binding<Dict>(get: { wrappedValue[k]?.object ?? [:] }, set: { wrappedValue[k] = .object($0) })
    }
    /// Toggles an optional block (stroke, shadow...): turning it on stores make().
    func has(_ k: String, make: @escaping () -> JSONValue) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue[k] != nil && wrappedValue[k] != .null },
                      set: { wrappedValue[k] = $0 ? make() : nil })
    }
    /// Element i of a number array (position, size, offset).
    func item(_ k: String, _ i: Int, _ def: [Double]) -> Binding<Double> {
        Binding<Double>(
            get: { wrappedValue[k]?.array?[safe: i]?.double ?? def[i] },
            set: { v in
                var a = wrappedValue[k]?.array?.compactMap { $0.double } ?? def
                while a.count < def.count { a.append(def[a.count]) }
                a[i] = v
                wrappedValue[k] = .array(a.map { .number($0) })
            })
    }
    func color(_ k: String, _ def: String) -> Binding<Color> {
        Binding<Color>(get: { Color(hex: wrappedValue[k]?.string ?? def) },
                       set: { wrappedValue[k] = .string($0.hex) })
    }
    /// Color i of a gradient, in words: "#FFAA00" or a role of the project.
    func gradientText(_ k: String, _ i: Int) -> Binding<String> {
        Binding<String>(
            get: { wrappedValue[k]?.array?[safe: i]?.string ?? "#FFFFFF" },
            set: { c in
                var a = wrappedValue[k]?.array ?? [.string("#FFFFFF"), .string("#FFFFFF")]
                while a.count <= i { a.append(.string("#FFFFFF")) }
                a[i] = .string(c)
                wrappedValue[k] = .array(a)
            })
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension Color {
    init(hex: String) {
        var s = Roles.hex(hex.trimmingCharacters(in: .whitespaces))      // it can be a role of the project
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((v >> 24) & 255); g = Double((v >> 16) & 255); b = Double((v >> 8) & 255); a = Double(v & 255)
        } else {
            r = Double((v >> 16) & 255); g = Double((v >> 8) & 255); b = Double(v & 255); a = 255
        }
        self.init(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a / 255)
    }

    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        func h(_ x: CGFloat) -> Int { Int((x * 255).rounded()).clamped(0, 255) }
        return String(format: "#%02X%02X%02X", h(c.redComponent), h(c.greenComponent), h(c.blueComponent))
    }
}

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}

extension SceneDoc {
    init(props: Dict, layers: [Layer]) { self.init(json: props); self.layers = layers }
}

// MARK: - Slides and markers

struct Marker: Identifiable, Equatable {
    var id: Int      // its place in the slide's list
    var t: Double
    var name: String
}

extension Layer {
    var isSlide: Bool { type == "slide" }
    var slideDuration: Double { d["duration"]?.double ?? 3 }
    /// The slide's own time when it comes on screen (more than 0 = its beginning is trimmed off).
    var slideFrom: Double { d["from"]?.double ?? 0 }

    mutating func setStart(_ t: Double) {
        d["gap"] = nil; setPin("start", nil)
        d["start"] = .number((max(t, 0) * 1000).rounded() / 1000)
    }

    static func slide(_ name: String, duration: Double, layers: [Layer] = []) -> Layer {
        Layer(d: ["type": .string("slide"), "name": .string(name), "duration": .number((duration * 1000).rounded() / 1000),
                  "layers": .array(layers.map { .object($0.d) })])
    }
}
