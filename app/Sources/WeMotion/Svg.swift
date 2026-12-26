import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// What the editor needs to know about an SVG file: its size and the elements a track can target.
struct SvgInfo {
    var size = CGSize(width: 800, height: 600)
    var ids: [String] = []
    var classes: [String] = []
    var tags: [String] = []

    /// "#id", ".class" and tag selectors, ids first.
    var targets: [String] { ids.map { "#" + $0 } + classes.map { "." + $0 } + tags }

    static func isSvg(_ u: URL) -> Bool { u.pathExtension.lowercased() == "svg" }

    init(url: URL) {
        guard let parser = XMLParser(contentsOf: url) else { return }
        let d = Delegate()
        parser.delegate = d
        parser.parse()
        size = d.size ?? size
        ids = d.ids; classes = d.classes
        tags = ["circle", "ellipse", "rect", "path", "polygon", "line", "text", "g"].filter { d.tagSet.contains($0) }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var size: CGSize?
        var ids: [String] = [], classes: [String] = []
        var tagSet = Set<String>()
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
            Text("Vector: any width stays sharp. In, Idle and Out move the whole SVG; Elements, under + Add, move parts inside it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The `animate` list: each entry is a behaviour (bounce, spin...) or a keyframe track on the elements a selector matches.
struct SvgTrackFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    private var tracks: [JSONValue] { d["animate"]?.array ?? [] }

    var body: some View {
        let info = model.svgInfo(d["src"]?.string ?? "")
        if tracks.isEmpty {
            Text("No element animation yet. Add a track and pick an element by its id or class.")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(tracks.indices, id: \.self) { i in
            SvgTrackRow(index: i, track: track(i), targets: info.targets) { remove(i) }
        }
        Menu("Add Track") {
            ForEach(model.catalog.svgBehaviors) { b in
                Button(b.name) { add(b.name, target: info.targets.first ?? "*") }
            }
        }
    }

    private func track(_ i: Int) -> Binding<Dict> {
        Binding(get: { tracks[safe: i]?.object ?? [:] },
                set: { v in
                    var a = tracks
                    guard a.indices.contains(i) else { return }
                    a[i] = .object(v); d["animate"] = .array(a)
                })
    }

    private func add(_ behavior: String, target: String) {
        d["animate"] = .array(tracks + [.object(["target": .string(target), "behavior": .string(behavior)])])
    }

    private func remove(_ i: Int) {
        var a = tracks; a.remove(at: i); d["animate"] = .array(a)
    }
}

struct SvgTrackRow: View {
    let index: Int
    @Binding var track: Dict
    let targets: [String]
    let onDelete: () -> Void
    @EnvironmentObject var model: AppModel

    private var behavior: String? { track["behavior"]?.string }
    private var info: PresetInfo? { model.catalog.svgBehaviors.first { $0.name == behavior } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Element", text: $track.str("target", "*"))
                    .textFieldStyle(.roundedBorder)
                Menu {
                    ForEach(targets, id: \.self) { t in Button(t) { track["target"] = .string(t) } }
                } label: { Image(systemName: "scope") }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(targets.isEmpty)
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
            }
            if behavior != nil {
                Picker("Behaviour", selection: Binding(get: { behavior ?? "" }, set: setBehavior)) {
                    ForEach(model.catalog.svgBehaviors) { Text($0.name).tag($0.name) }
                }
                if let info, !info.doc.isEmpty { Text(info.doc).font(.caption).foregroundStyle(.secondary) }
                Picker("Origin", selection: $track.str("origin", "center")) {
                    ForEach(["center", "bottom", "top", "left", "right"], id: \.self) { Text($0).tag($0) }
                }
                NumField(label: "Delay, s", value: $track.num("delay", 0))
                NumField(label: "Stagger, s", value: $track.num("stagger", 0))
                ForEach(info?.params ?? [], id: \.key) { p in
                    ParamField(key: p.key, def: p.value, params: $track.obj("params"))
                }
            } else {
                // keyframe tracks are edited in the scene file for now
                let n = track["keys"]?.array?.count ?? 0
                Text("Keyframes on “\(track["prop"]?.string ?? "?")”: \(n) keys"
                     + (track["loop"] != nil ? ", looping" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func setBehavior(_ name: String) {
        track["behavior"] = .string(name)
        let known = Set(model.catalog.svgBehaviors.first { $0.name == name }?.params.map { $0.key } ?? [])
        if var ps = track["params"]?.object {
            ps = ps.filter { known.contains($0.key) }
            track["params"] = ps.isEmpty ? nil : .object(ps)
        }
    }
}
