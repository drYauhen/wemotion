import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// What the editor needs to know about an SVG file: its size and the elements a track can target.
struct SvgInfo {
    var size = CGSize(width: 800, height: 600)
    var ids: [String] = []
    var classes: [String] = []
    var tags: [String] = []
    var roles: Set<String> = []      // colors of the project it asks for by name (motion/palette.py)

    /// "#id", ".class" and tag selectors, ids first.
    var targets: [String] { ids.map { "#" + $0 } + classes.map { "." + $0 } + tags }

    static func isSvg(_ u: URL) -> Bool { u.pathExtension.lowercased() == "svg" }

    init(url: URL) {
        guard let parser = XMLParser(contentsOf: url) else { return }
        let d = Delegate()
        parser.delegate = d
        parser.parse()
        size = d.size ?? size
        ids = d.ids; classes = d.classes; roles = d.roles
        tags = ["circle", "ellipse", "rect", "path", "polygon", "line", "text", "g"].filter { d.tagSet.contains($0) }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var size: CGSize?
        var ids: [String] = [], classes: [String] = []
        var tagSet = Set<String>(), roles = Set<String>()
        var inDefs = 0

        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes a: [String: String] = [:]) {
            if name == "svg" && size == nil {
                let vb = (a["viewBox"] ?? "").split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
                let w = Self.num(a["width"]) ?? (vb.count == 4 ? vb[2] : nil)
                let h = Self.num(a["height"]) ?? (vb.count == 4 ? vb[3] : nil)
                size = CGSize(width: w ?? 800, height: h ?? 600)
                return
            }
            if name == "defs" { inDefs += 1 }
            if inDefs > 0 { return }   // gradients and symbols are not something to move
            tagSet.insert(name)
            for k in ["data-color", "data-stroke"] { roles.formUnion((a[k] ?? "").split(separator: " ").map(String.init).filter(Roles.all.contains)) }
            if let id = a["id"], !ids.contains(id) { ids.append(id) }
            for c in (a["class"] ?? "").split(separator: " ").map(String.init) where !classes.contains(c) { classes.append(c) }
        }

        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "defs" { inDefs -= 1 }
        }

        static func num(_ s: String?) -> Double? {
            guard let s, !s.contains("%") else { return nil }
            return Double(s.prefix { "0123456789.-".contains($0) })
        }
    }
}

extension AppModel {
    func chooseSvg() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.svg]; p.allowsMultipleSelection = true
        p.directoryURL = root.appendingPathComponent("assets")
        guard p.runModal() == .OK else { return }
        addImages(p.urls)
    }

    /// A layer for a dropped or chosen file: raster images become image layers, SVG files svg layers.
    /// Fits inside 80% of a w×h canvas, never upscaled.
    func mediaLayer(_ u: URL, canvas w: Double, _ h: Double) -> Layer {
        if SoundFile.isSound(u) { return Layer(d: ["type": .string("sound"), "name": .string(u.deletingPathExtension().lastPathComponent), "src": .string(u.path)]) }      // referenced, like songs
        if PageAsset.isPage(u) { return pageLayer(u, canvas: w, h) }
        if VideoFile.isVideo(u) {   // referenced, not copied: clips are big
            let info = VideoFile.info(u), s = info?.size ?? CGSize(width: 1080, height: 1920)
            let k = min(1, w * 0.8 / s.width, h * 0.8 / s.height)
            var l = Layer(d: ["type": .string("video"), "src": .string(u.path), "width": .number((s.width * k).rounded()),
                              "position": .array([.number((w / 2).rounded()), .number((h / 2).rounded())])])
            if clipsWithSound, SoundFile.length(u) != nil { l.mute(false) }
            return l
        }
        let svg = SvgInfo.isSvg(u)
        let px: Double, py: Double
        if svg {
            let s = SvgInfo(url: u).size; px = s.width; py = s.height
        } else {
            let rep = NSImageRep(contentsOf: u)
            px = Double(rep?.pixelsWide ?? 800); py = Double(rep?.pixelsHigh ?? 800)
        }
        let k = svg ? min(w * 0.8 / px, h * 0.8 / py) : min(1, w * 0.8 / px, h * 0.8 / py)
        let src = projectDir != nil ? ((try? copyAsset(u)) ?? u.path) : relativePath(u)
        let d: Dict = ["type": .string(svg ? "svg" : "image"), "src": .string(src), "width": .number((px * k).rounded()),
                       "position": .array([.number((w / 2).rounded()), .number((h / 2).rounded())]),
                       "in": .object(["preset": .string("pop"), "duration": .number(0.5)])]
        return Layer(d: d)
    }

    /// Parsed once per file version (the inspector asks on every redraw).
    func svgInfo(_ src: String) -> SvgInfo {
        let url = resolveAsset(src)
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
        let key = url.path + "|" + String(stamp?.timeIntervalSince1970 ?? 0)
        if let hit = Self.svgCache[key] { return hit }
        let info = SvgInfo(url: url)
        Self.svgCache[key] = info
        return info
    }

    private static var svgCache: [String: SvgInfo] = [:]
}

// MARK: - Inspector

struct SvgSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("SVG") {
            HStack {
                Text(d["src"]?.string ?? "—").lineLimit(2).truncationMode(.middle).font(.caption)
                Spacer()
                Button("Replace…") {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.svg]
                    if p.runModal() == .OK, let u = p.url {
                        d["src"] = .string(model.projectDir != nil ? ((try? model.copyAsset(u)) ?? u.path) : model.relativePath(u))
                    }
                }
            }
            NumField(label: "Width, px", value: $d.num("width", 800))
            Text("Vector: any width stays sharp. What moves in its place, a Bounce, a Sway, a Spin or a Flicker, can move the whole drawing or one of its parts: “Moves” in the effect.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The `animate` list: values of elements that change by keys. They are written in the scene file.
struct SvgTrackFields: View {
    @Binding var d: Dict

    var body: some View {
        let tracks = d["animate"]?.array ?? []
        ForEach(tracks.indices, id: \.self) { i in
            let t = tracks[i].object ?? [:], n = t["keys"]?.array?.count ?? 0
            HStack {
                Text("\(t["target"]?.string ?? "?"): \(t["prop"]?.string ?? "?"), \(n) keys" + (t["loop"] != nil ? ", again and again" : ""))
                Spacer()
                Button(role: .destructive) { var a = tracks; a.remove(at: i); d["animate"] = a.isEmpty ? nil : .array(a) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
            }
        }
        Text("Keys are changed in the scene file.").font(.caption).foregroundStyle(.secondary)
    }
}
