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
        case "text":
            let t = (d["text"]?.string ?? "").split(separator: "\n").joined(separator: " ")
            return t.isEmpty ? "Text" : t
        case "image", "svg", "video":
            return URL(fileURLWithPath: d["src"]?.string ?? type).lastPathComponent
        case "shape":
            return d["shape"]?.string == "ellipse" ? "Ellipse" : "Rectangle"
        case "lyrics": return "Lyrics"
        case "flight": return "Flight: " + (d["src"]?.string ?? "hawk") + ", " + (d["path"]?.string ?? "circle")
        default: return type
        }
    }

    var icon: String {
        switch type {
        case "text": return "textformat"
        case "image": return d["cutout"] != nil ? "scissors" : "photo"
        case "video": return "film"
        case "svg": return "scribble.variable"
        case "shape": return d["shape"]?.string == "ellipse" ? "circle" : "rectangle"
        case "lyrics": return "music.note.list"
        case "flight": return "bird"
        default: return "questionmark"
        }
    }
}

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

    var width: Double { props["width"]?.double ?? 1920 }
    var height: Double { props["height"]?.double ?? 1080 }
    var fps: Double { props["fps"]?.double ?? 30 }
    var duration: Double { props["duration"]?.double ?? 3 }

    static func blank() -> SceneDoc {
        SceneDoc(json: ["width": .number(1920), "height": .number(1080), "fps": .number(30),
                        "duration": .number(3), "preview_bg": .string("#2B2F3A")])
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
}

struct Catalog {
    var enter: [PresetInfo] = []
    var idle: [PresetInfo] = []
    var easings: [String] = []
    var formats: [String] = ["mov", "webm", "png", "preview"]
    var fonts: [String] = []
    var svgBehaviors: [PresetInfo] = []

    init() {}

    init(json: Dict) {
        func presets(_ k: String) -> [PresetInfo] {
            (json[k]?.array ?? []).compactMap { $0.object }.map { o in
                PresetInfo(name: o["name"]?.string ?? "?", easing: o["easing"]?.string ?? "outCubic",
                           doc: o["doc"]?.string ?? "",
                           params: (o["params"]?.object ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
                           duration: o["duration"]?.double, outEasing: o["out_easing"]?.string ?? "inCubic",
                           choices: (o["schema"]?.object ?? [:]).compactMapValues { $0.object?["choices"]?.array?.compactMap { $0.string } })
            }
        }
        enter = presets("enter"); idle = presets("idle"); svgBehaviors = presets("svg_behaviors")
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
    /// Color i of a gradient (a list of hex strings).
    func gradientColor(_ k: String, _ i: Int) -> Binding<Color> {
        Binding<Color>(
            get: { Color(hex: wrappedValue[k]?.array?[safe: i]?.string ?? "#FFFFFF") },
            set: { c in
                var a = wrappedValue[k]?.array ?? [.string("#FFFFFF"), .string("#FFFFFF")]
                while a.count <= i { a.append(.string("#FFFFFF")) }
                a[i] = .string(c.hex)
                wrappedValue[k] = .array(a)
            })
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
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

// MARK: - Project: a sequence of slides

/// A named note at a moment inside a slide (seconds from the slide's start), so it moves with the slide.
struct Marker: Identifiable, Equatable {
    var id = UUID()
    var t: Double
    var name: String
}

/// One slide of a project: its own little scene (layers, duration), placed on the project timeline.
struct Slide: Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Pause before this slide after the previous one ends; negative overlaps the previous slide.
    var gap: Double = 0
    var duration: Double = 3
    var layers: [Layer] = []
    var markers: [Marker] = []
    var extra: Dict = [:]   // keys the editor doesn't know, kept as-is

    init(name: String, gap: Double = 0, duration: Double = 3, layers: [Layer] = []) {
        self.name = name; self.gap = gap; self.duration = duration; self.layers = layers
    }

    init(json o: Dict, index: Int) {
        var d = o
        name = d.removeValue(forKey: "name")?.string ?? "Slide \(index + 1)"
        gap = d.removeValue(forKey: "gap")?.double ?? 0
        duration = d.removeValue(forKey: "duration")?.double ?? 3
        layers = (d.removeValue(forKey: "layers")?.array ?? []).compactMap { $0.object.map { Layer(d: $0) } }
        markers = (d.removeValue(forKey: "markers")?.array ?? []).compactMap { v in
            v.object.flatMap { o in o["t"]?.double.map { Marker(t: $0, name: o["name"]?.string ?? "") } }
        }
        extra = d
    }

    var json: Dict {
        var o = extra
        o["name"] = .string(name)
        if gap != 0 { o["gap"] = .number(gap) }
        o["duration"] = .number(duration)
        if !markers.isEmpty {
            o["markers"] = .array(markers.sorted { $0.t < $1.t }.map {
                .object(["t": .number(($0.t * 100).rounded() / 100), "name": .string($0.name)])
            })
        }
        o["layers"] = .array(layers.map { .object($0.d) })
        return o
    }
}

/// The whole project file. Old single-scene files load as one slide.
struct ProjectDoc: Equatable {
    var props: Dict          // width, height, fps, preview_bg, styles, ...
    var slides: [Slide]

    static let slideKeys: Set<String> = ["layers", "duration", "slides"]

    init(json: Dict) {
        var p = json
        if let arr = p.removeValue(forKey: "slides")?.array {
            slides = arr.enumerated().compactMap { i, v in v.object.map { Slide(json: $0, index: i) } }
        } else {
            let layers = (p.removeValue(forKey: "layers")?.array ?? []).compactMap { $0.object.map { Layer(d: $0) } }
            slides = [Slide(name: "Slide 1", duration: p.removeValue(forKey: "duration")?.double ?? 3, layers: layers)]
        }
        p.removeValue(forKey: "duration"); p.removeValue(forKey: "layers")
        if slides.isEmpty { slides = [Slide(name: "Slide 1")] }
        props = p
    }

    static func blank(width: Double = 1920, height: Double = 1080) -> ProjectDoc {
        ProjectDoc(json: ["width": .number(width), "height": .number(height), "fps": .number(30),
                          "preview_bg": .string("#2B2F3A"), "duration": .number(4)])
    }

    /// Full project for the engine and for saving.
    var json: Dict {
        var o = props
        o["slides"] = .array(slides.map { .object($0.json) })
        return o
    }

    /// Single-scene form (for loose scene files that had no slides).
    var flatJSON: Dict? {
        guard slides.count == 1, slides[0].gap == 0, slides[0].extra.isEmpty, slides[0].markers.isEmpty,
              slides[0].name == "Slide 1" else { return nil }
        var o = props
        o["duration"] = .number(slides[0].duration)
        o["layers"] = .array(slides[0].layers.map { .object($0.d) })
        return o
    }

    /// Slide i as an editable scene (keeps layer identities).
    func scene(_ i: Int) -> SceneDoc {
        let s = slides[i.clamped(0, slides.count - 1)]
        var p = props
        p["duration"] = .number(s.duration)
        return SceneDoc(props: p, layers: s.layers)
    }

    /// Writes an edited slide scene back.
    mutating func apply(_ s: SceneDoc, to i: Int) {
        guard slides.indices.contains(i) else { return }
        var p = s.props
        slides[i].duration = p.removeValue(forKey: "duration")?.double ?? slides[i].duration
        slides[i].layers = s.layers
        props = p
    }

    /// Start time of every slide on the project timeline (mirrors motion/scene.py).
    var starts: [Double] {
        var t = 0.0, out: [Double] = []
        for s in slides { let a = max(0, t + s.gap); out.append(a); t = a + s.duration }
        return out
    }

    var duration: Double { zip(starts, slides).map { $0 + $1.duration }.max() ?? 0 }

    /// The slide on screen at project time t (when slides overlap, the one that started last) and the time inside it.
    func slide(at t: Double) -> (index: Int, local: Double)? {
        let st = starts
        var best: Int?
        for i in slides.indices where st[i] <= t + 1e-6 && t < st[i] + slides[i].duration + 1e-6 {
            if best == nil || st[i] >= st[best!] { best = i }
        }
        if best == nil, let last = slides.indices.last, t >= st[last] { best = last }
        return best.map { ($0, min(max(t - st[$0], 0), slides[$0].duration)) }
    }
}
