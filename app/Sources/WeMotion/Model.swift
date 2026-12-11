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
        case "image":
            return URL(fileURLWithPath: d["src"]?.string ?? "image").lastPathComponent
        case "shape":
            return d["shape"]?.string == "ellipse" ? "Ellipse" : "Rectangle"
        default: return type
        }
    }

    var icon: String {
        switch type {
        case "text": return "textformat"
        case "image": return "photo"
        case "shape": return d["shape"]?.string == "ellipse" ? "circle" : "rectangle"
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
}

struct Catalog {
    var enter: [PresetInfo] = []
    var idle: [PresetInfo] = []
    var easings: [String] = []
    var formats: [String] = ["mov", "webm", "png", "preview"]
    var fonts: [String] = []

    init() {}

    init(json: Dict) {
        func presets(_ k: String) -> [PresetInfo] {
            (json[k]?.array ?? []).compactMap { $0.object }.map { o in
                PresetInfo(name: o["name"]?.string ?? "?", easing: o["easing"]?.string ?? "outCubic",
                           doc: o["doc"]?.string ?? "",
                           params: (o["params"]?.object ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
            }
        }
        enter = presets("enter"); idle = presets("idle")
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
