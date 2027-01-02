import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Templates: a saved slide with empty places
//
// A layer with `place: {name, size}` is a place: another picture, video or text can be put there and everything around it stays.
// A template is a folder in the library, "Templates/<name>/": scene.yaml with one slide in it, thumb.png and assets/.
// In a saved template the places are empty. A slide made from it is an ordinary slide, with no link back to the template.

struct TemplateInfo: Identifiable {
    var id: URL { url }
    let url: URL
    let thumb: NSImage?
    var about = "", suits = "", styles: [String] = [], style: String?, thumbs: [String: NSImage] = [:], words = false, ready = false, timed = false, group: String?, drawn: String?, colors: [String: String] = [:], colorThumbs: [String: NSImage] = [:]      // motion/templates.py
    /// It is put in by the engine, in a style and on the words or beats of the song.
    var isStaged: Bool { timed }
    var called: String?      // as the engine lists it: one of the person's that is called like a ready one is “Go, mine”
    var name: String { called ?? url.lastPathComponent }
    var sceneURL: URL { url.appendingPathComponent("scene.yaml") }
}

extension Layer {
    var isMedia: Bool { ["image", "video", "svg"].contains(type) }
    var canBePlace: Bool { isMedia || isSlide || ["text", "bubble"].contains(type) }
    var isPlace: Bool { d["place"]?.object != nil }
    /// The place whose file it shows, too: it is filled together with that one and is no place of its own (motion/templates.py).
    var placeWith: String? { d["place"]?.object?["with"]?.string }
    var placeName: String {
        let n = d["place"]?.object?["name"]?.string ?? ""
        return n.isEmpty ? title : n
    }
    var isEmptyPlace: Bool {
        isPlace && (isSlide ? (d["layers"]?.array ?? []).isEmpty && use == nil : isMedia && (d["src"]?.string ?? "").isEmpty)
    }
}

/// How a file is put into a place.
enum PlaceFit {
    private static func n(_ v: Double) -> JSONValue { .number(v.rounded()) }

    /// Settings that belong to the file that was there, not to the place.
    static let ofTheFile = ["src", "crop", "from", "to", "figures", "pieces", "animate"]

    static func clear(_ d: inout Dict) {
        for k in ofTheFile { d[k] = nil }
        if var off = d[AddOn.off]?.object { clear(&off); d[AddOn.off] = off.isEmpty ? nil : .object(off) }
        if var c = d["outline"]?.object, c["points"] != nil || c["mask"]?.string == "points" {   // an outline drawn for that file
            c["points"] = nil; c["mask"] = .string("auto"); d["outline"] = .object(c)
        }
        if var b = d["pose_beats"]?.object { b["frames"] = nil; d["pose_beats"] = .object(b) }
    }

    /// The size of a place: the one it was made with, made larger or smaller like the picture in it since then.
    static func box(_ kept: [Double], shown: [Double]?) -> [Double]? {
        guard kept.count == 2, kept[0] > 0, kept[1] > 0 else { return shown }
        guard let s = shown else { return kept }
        let f = max(s[0] / kept[0], s[1] / kept[1])
        return abs(f - 1) < 0.01 ? kept : kept.map { $0 * f }
    }

    /// `src` in place of what the layer showed. A figure cut out of paper fits inside the place, any other picture fills it
    /// and what sticks out is cropped.
    static func fill(_ d: inout Dict, type: String, src: String, size s: CGSize, box: [Double]) {
        clear(&d)
        d["type"] = .string(type); d["src"] = .string(src); d["scale"] = nil
        let have = Double(s.width / s.height), want = box[0] / box[1]
        if d["outline"] != nil && d["place"]?.object?["fit"]?.string != "cover" || type == "svg" { d["width"] = n(min(box[0], box[1] * have)); return }
        if have > want * 1.005 {
            let part = want / have; d["width"] = n(box[0] / part); d["crop"] = ClipPart.value(CGRect(x: (1 - part) / 2, y: 0, width: part, height: 1))
        } else {
            d["width"] = n(box[0])
            if have < want * 0.995 { let part = have / want; d["crop"] = ClipPart.value(CGRect(x: 0, y: (1 - part) / 2, width: 1, height: part)) }
        }
    }
}

/// A place somewhere inside a slide: the way to it is the index of the layer on every level.
struct Place: Identifiable {
    var id: [Int] { path }
    let path: [Int]
    let layer: Layer
}

extension SceneDoc {
    /// The places in layer i, itself included, as deep as they go. A slide that is a place is one place, whatever is in it.
    func places(in i: Int) -> [Place] {
        var seen: Set<String> = []
        func walk(_ doc: SceneDoc, _ i: Int, _ path: [Int]) -> [Place] {
            let l = doc.layers[i]
            if l.placeWith != nil { return [] }
            if l.isPlace { return [Place(path: path + [i], layer: l)] }
            guard l.isSlide else { return [] }
            if let u = l.use, !seen.insert(u).inserted { return [] }   // the same slide in one more place
            let inside = doc.opened(l)
            return inside.layers.indices.flatMap { walk(inside, $0, path + [i]) }
        }
        return layers.indices.contains(i) ? walk(self, i, []) : []
    }

    func layer(at path: [Int]) -> Layer? {
        guard let i = path.first, layers.indices.contains(i) else { return nil }
        return path.count == 1 ? layers[i] : opened(layers[i]).layer(at: Array(path.dropFirst()))
    }

    /// Changes the layer at the end of a path; `change` gets the slide it is in and its index there.
    mutating func change(at path: [Int], _ change: (inout SceneDoc, Int) -> Void) {
        guard let i = path.first, layers.indices.contains(i) else { return }
        if path.count == 1 { change(&self, i); return }
        var inside = opened(layers[i])
        inside.change(at: Array(path.dropFirst()), change)
        put(inside, into: layers[i].id)
    }

    /// Every layer at every depth, shared slides included.
    mutating func everyLayer(_ change: (Dict) -> Dict) {
        func walk(_ d: Dict) -> Dict {
            var d = change(d)
            if let ls = d["layers"]?.array { d["layers"] = .array(ls.map { .object(walk($0.object ?? [:])) }) }
            return d
        }
        for i in layers.indices { layers[i].d = walk(layers[i].d) }
        sharedSlides = sharedSlides.mapValues { v in
            var o = v.object ?? [:]
            o["layers"] = .array((o["layers"]?.array ?? []).map { .object(walk($0.object ?? [:])) })
            return .object(o)
        }
    }

    /// The slide alone, ready to be used elsewhere: without its time, its row, its song and its role in the slide around it.
    func alone(_ l: Layer) -> SceneDoc {
        var l = content(l); l.d["use"] = nil
        for k in ["row", "track", "pin", "aside", "pose_spots", "comes_last", "focus", "shape", "music"] { l.d[k] = nil }
        l.setStart(0)
        var s = SceneDoc(props: [:], layers: [l])
        for k in ["width", "height", "fps", "preview_bg", "styles"] { s.props[k] = props[k] }
        let used = uses(in: l.d["layers"]?.array ?? [])
        s.sharedSlides = sharedSlides.filter { used[$0.key] != nil }
        let sets = effectSets; if !sets.isEmpty { s.everyLayer { EffectSets.detached($0, sets) }; s.sharedSlides = s.sharedSlides.mapValues { .object(EffectSets.detached($0.object ?? [:], sets)) } }   // links stay in their project
        return s
    }

    /// Takes everything out of the places. `size` tells how large a picture is on the screen now.
    mutating func emptyPlaces(_ size: (Layer) -> [Double]?) {
        for p in layers.indices.flatMap({ places(in: $0) }) {
            change(at: p.path) { doc, i in
                for k in doc.layers.indices where doc.layers[k].placeWith == doc.layers[i].placeName { PlaceFit.clear(&doc.layers[k].d) }
                var l = doc.layers[i], o = l.d["place"]?.object ?? [:]
                if (o["name"]?.string ?? "").isEmpty { o["name"] = .string(l.title) }
                if l.isSlide {
                    let c = doc.content(l); l.d["use"] = nil
                    l.d["size"] = c.d["size"]; l.d["layers"] = .array([])
                    for k in ["markers", "quick_marks", "panels", "carousel", "relay", "travel", "inside_effects", "music", "collage"] { l.d[k] = nil }   // they moved what was inside
                } else if l.isMedia {
                    if o["size"] == nil, let s = size(l) { o["size"] = .array(s.map { .number($0.rounded()) }) }
                    PlaceFit.clear(&l.d); l.d["scale"] = nil
                }
                l.d["place"] = .object(o); doc.layers[i] = l
            }
        }
    }

    /// Takes in the slide of a template: shared slides and styles whose names are taken here get new names or stay as they are here.
    mutating func adopt(_ t: SceneDoc) -> Layer? {
        var t = t, names: [String: String] = [:]
        for n in t.sharedSlides.keys.sorted() {
            var new = n, k = 2
            while sharedSlides[new] != nil || names.values.contains(new) { new = "\(n) \(k)"; k += 1 }
            names[n] = new
        }
        t.everyLayer { d in var d = d; if let u = d["use"]?.string { d["use"] = .string(names[u] ?? u) }; return d }
        for (n, v) in t.sharedSlides { sharedSlides[names[n] ?? n] = v }
        if let st = t.props["styles"]?.object { props["styles"] = .object(st.merging(props["styles"]?.object ?? [:]) { $1 }) }
        guard var l = t.layers.first(where: \.isSlide) else { return nil }
        let w = props["width"]?.double ?? 1920, h = props["height"]?.double ?? 1080
        if l.d["size"] == nil, t.width != w || t.height != h {   // made for another screen: whole, as large as it fits
            l.d["size"] = .array([.number(t.width), .number(t.height)])
            l.d["scale"] = .number((min(w / t.width, h / t.height) * 1000).rounded() / 1000)
            l.d["position"] = nil
        } else if t.width != w || t.height != h { l.d["position"] = nil }
        return l
    }
}

// MARK: - Model

extension AppModel {
    private var fm: FileManager { .default }
    var templatesDir: URL { libraryDir.appendingPathComponent("Templates") }
    var readyTemplatesDir: URL { root.appendingPathComponent("motion/templates") }      // they come with the program

    func templates() -> [TemplateInfo] {
        ((try? fm.contentsOfDirectory(at: templatesDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { fm.fileExists(atPath: $0.appendingPathComponent("scene.yaml").path) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { TemplateInfo(url: $0, thumb: (try? Data(contentsOf: $0.appendingPathComponent("thumb.png"))).flatMap { NSImage(data: $0) }) }
    }

    /// The same with what the engine knows about them, and the ready ones that come with the program.
    func allTemplates() async -> [TemplateInfo] {
        let own = templates()
        guard let r = try? await server.call(["cmd": "templates"]), let list = JSONValue(any: r["templates"]).array else { return own }
        func picture(_ v: JSONValue?) -> NSImage? { v?.string.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap { NSImage(data: $0) } }
        let staged = list.compactMap(\.object).filter { $0["ready"] == .bool(true) || $0["timed"] == .bool(true) || !($0["styles"]?.array ?? []).isEmpty }.map { o in
            TemplateInfo(url: URL(fileURLWithPath: o["folder"]?.string ?? ""), thumb: picture(o["thumb"]), about: o["about"]?.string ?? "", suits: o["suits"]?.string ?? "",
                         styles: (o["styles"]?.array ?? []).compactMap(\.string), style: o["style"]?.string, thumbs: (o["thumbs"]?.object ?? [:]).compactMapValues(picture), words: o["words"] == .bool(true), ready: o["ready"] == .bool(true), timed: o["timed"] == .bool(true), group: o["group"]?.string, drawn: o["drawn"]?.string,
                         colors: (o["colors"]?.object ?? [:]).compactMapValues(\.string), colorThumbs: (o["color_thumbs"]?.object ?? [:]).compactMapValues(picture), called: o["name"]?.string)
        }
        return staged + own.filter { t in !staged.contains { $0.url.standardizedFileURL.path == t.url.standardizedFileURL.path } }
    }

    /// The lines of the lead voice as the open timeline hears them.
    var linesHere: [(line: SongWords.Line, at: Double)] {
        let h = heard; return (h.words?.lines ?? []).filter { !$0.backing && !$0.words.isEmpty }.map { ($0, $0.start + h.offset - songOrigin) }.filter { $0.1 >= -0.05 && $0.1 < timelineLength }
    }

    /// A template with roles: the engine makes the slide, in this style, on the words of a line or from the playhead by beats.
    func insertStaged(_ t: TemplateInfo, style: String?, line: (line: SongWords.Line, at: Double)?, colors: String? = nil) async {
        do {
            let was = scene, whole = agentScene
            var given: [String: Any] = ["start": line?.at ?? time]; if let style { given["style"] = style }; if let colors { given["colors"] = colors }; if let line { given["line"] = line.line.text }
            let r = try await server.call(["cmd": "use_template", "scene": whole.spec, "way": whole.way, "base": assetBase?.path ?? root.path, "name": t.name, "given": given])
            guard was == scene, let d = JSONValue(any: r["layer"]).object else { return }
            var s = scene; let l = Layer(d: d)
            if trail.isEmpty, s.layers.isEmpty, s.song == nil { s.props["duration"] = nil }
            if let st = JSONValue(any: r["styles"]).object, !st.isEmpty { s.props["styles"] = .object(st.merging(s.props["styles"]?.object ?? [:]) { $1 }) }
            if s.hasPanels || s.behavior == "relay" { scene = s; insertSlides([l]); return }
            s.layers.insert(l, at: s.layers.lastIndex(where: \.isSlide).map { $0 + 1 } ?? s.topOfSlides); scene = s
            selected = [l.id]; let a = l.d["start"]?.double ?? 0, b = a + (l.d["duration"]?.double ?? 0); tellAside(b)
            if !(a..<b).contains(time) { time = min(a + 0.01, timelineLength) }
            if mode == .edit { mode = .animate }
        } catch { alert("Couldn't use “\(t.name)”", error.localizedDescription) }
    }

    func freeTemplateURL(_ name: String) -> URL {
        let clean = name.replacingOccurrences(of: "/", with: "-")
        var url = templatesDir.appendingPathComponent(clean), n = 2
        while fm.fileExists(atPath: url.path) || fm.fileExists(atPath: readyTemplatesDir.appendingPathComponent(url.lastPathComponent).path) { url = templatesDir.appendingPathComponent("\(clean) \(n)"); n += 1 }
        return url
    }

    /// Pixel size of a picture, a clip or a vector file.
    func fileSize(_ u: URL) -> CGSize? {
        if VideoFile.isVideo(u) { return VideoFile.info(u)?.size }
        if SvgInfo.isSvg(u) { return SvgInfo(url: u).size }
        guard let r = NSImageRep(contentsOf: u), r.pixelsWide > 0 else { return nil }
        return CGSize(width: r.pixelsWide, height: r.pixelsHigh)
    }

    /// How large a picture or a clip is shown, in scene pixels.
    func shownSize(_ l: Layer) -> [Double]? {
        guard let px = pageAsset(l)?.size ?? l.d["src"]?.string.flatMap({ fileSize(resolveAsset($0)) }), px.width > 0 else { return nil }
        let w = l.d["width"]?.double ?? Double(px.width) * (l.d["scale"]?.double ?? 1), h = w * Double(px.height / px.width)
        let part = ClipPart.rect(l.d["crop"]) ?? ClipPart.rect(FigureSheet.windows(l.d).first) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        return [w * Double(part.width), h * Double(part.height)]
    }

    func askSaveTemplate(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[i].isPicture else { return }
        let n = scene.places(in: i).count
        guard let name = askText("Save as Template", info: !scene.layers[i].isSlide ? "It is put in as a slide with this one layer, just as it is set now. The layer here stays as it is." : n == 0 ? "No layer in this slide is marked as a place, so it is saved as it is. To make a place, select a layer and turn on Template → A place to fill."
            : "\(n) \(n == 1 ? "place" : "places") will be empty in the template. The slide here stays as it is.", value: scene.layers[i].title) else { return }
        Task { await saveTemplate(id, name: name) }
    }

    @discardableResult
    func saveTemplate(_ id: Layer.ID, name: String) async -> URL? {
        guard let n = scene.layers.firstIndex(where: { $0.id == id }), scene.layers[n].isPicture else { return nil }
        var l = scene.layers[n]
        if !l.isSlide {      // one layer, a floor or a wheel, is saved in a slide of its own
            let long = scene.pieces[n].map { $0.upperBound - $0.lowerBound } ?? scene.duration
            for k in ["start", "duration", "pin", "track", "visit", "transition"] { l.d[k] = nil }
            l = Layer.slide(l.title, duration: long, layers: [l])
        }
        var full = scene.alone(l); if !styles.isEmpty { full.props["styles"] = .object(styles) }
        let base = assetBase ?? root, dir = freeTemplateURL(name)
        var s = full
        s.emptyPlaces(shownSize)
        do {
            let assets = dir.appendingPathComponent("assets")
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            var taken: [String: String] = [:]   // file -> its name in the template
            var failed: Error?
            s.everyLayer { d in
                if let p = Layer(d: d).pageFolder {      // the page goes with it
                    let u = self.resolveAsset(p), to = assets.appendingPathComponent(u.lastPathComponent); var d = d
                    do { if !self.fm.fileExists(atPath: to.path) { try self.fm.copyItem(at: u, to: to) } } catch { failed = error }
                    var o = d["page"]?.object ?? [:]; o["folder"] = .string("assets/" + to.lastPathComponent); d["page"] = .object(o); return d
                }
                guard let src = d["src"]?.string, !src.isEmpty, ["image", "svg", "video"].contains(d["type"]?.string ?? "") else { return d }
                let u = self.resolveAsset(src), p = u.path
                if src.hasPrefix("/"), VideoFile.isVideo(u) { return d }   // clips outside the project are big: used where they are
                var d = d
                if taken[p] == nil, self.fm.fileExists(atPath: p) {
                    var to = u.lastPathComponent, n = 2
                    while taken.values.contains(to) { to = "\(u.deletingPathExtension().lastPathComponent)-\(n).\(u.pathExtension)"; n += 1 }
                    do { try self.fm.copyItem(at: u, to: assets.appendingPathComponent(to)); taken[p] = to } catch { failed = error }
                }
                if let to = taken[p] { d["src"] = .string("assets/" + to) }
                return d
            }
            if let failed { throw failed }
            _ = try await server.call(["cmd": "save_yaml", "scene": JSONValue.object(s.json).any, "path": dir.appendingPathComponent("scene.yaml").path])
            // the picture shows it filled, as it was when it was saved
            let first = full.layers[0]
            await writeStill(full.json, t: max(thumbTime(full.opened(first)) - first.slideFrom, 0), to: dir.appendingPathComponent("thumb.png"),
                             width: 640, base: base, bg: full.props["preview_bg"]?.string)
            return dir
        } catch {
            try? fm.trashItem(at: dir, resultingItemURL: nil)
            alert("Couldn't save the template", error.localizedDescription)
            return nil
        }
    }

    /// Copies a file into the project; the same file is not copied twice.
    private func bring(_ u: URL) throws -> String {
        if let dir = projectDir {
            let there = dir.appendingPathComponent("assets").appendingPathComponent(u.lastPathComponent)
            if fm.fileExists(atPath: there.path), fm.contentsEqual(atPath: there.path, andPath: u.path) { return "assets/" + u.lastPathComponent }
        }
        return try copyAsset(u)
    }

    /// A new slide made from a template, where a blank slide would come.
    func insertTemplate(_ t: TemplateInfo, style: String? = nil) async {
        do {
            let r = try await server.call(["cmd": "load", "path": t.sceneURL.path])
            var doc = SceneDoc(json: JSONValue(any: r["scene"]).object ?? [:]), failed: Error?
            doc.everyLayer { d in
                if let p = Layer(d: d).pageFolder, !p.hasPrefix("/") {
                    var d = d, o = d["page"]?.object ?? [:]
                    do { o["folder"] = .string(try self.bring(t.url.appendingPathComponent(p))); d["page"] = .object(o) } catch { failed = error }
                    return d
                }
                guard let src = d["src"]?.string, !src.hasPrefix("/"), ["image", "svg", "video"].contains(d["type"]?.string ?? "") else { return d }
                var d = d
                do { d["src"] = .string(try self.bring(t.url.appendingPathComponent(src))) } catch { failed = error }
                return d
            }
            if let failed { throw failed }
            var s = scene
            guard var l = s.adopt(doc) else { return }
            l.d["name"] = .string(t.name)
            if trail.isEmpty, s.layers.isEmpty { s.props["duration"] = nil }   // an empty project becomes as long as the slide
            scene = s
            insertSlides([l])
            if let style, scene.layers.contains(where: { $0.id == l.id }) { await restyle(l.id, to: style, over: true) }
        } catch { alert("Couldn't use “\(t.name)”", error.localizedDescription) }
    }

    // MARK: filling

    /// Puts a file into the place at the end of `path` (from the open timeline).
    func fillPlace(_ path: [Int], with u: URL) {
        guard let size = fileSize(u), size.width > 0, size.height > 0 else { return alert("Couldn't read \(u.lastPathComponent)", "It is not a picture or a video.") }
        let video = VideoFile.isVideo(u), type = video ? "video" : SvgInfo.isSvg(u) ? "svg" : "image"
        let src = video ? u.path : ((try? bring(u)) ?? u.path)
        if type != "svg", let l = scene.layer(at: path), l.d["place"]?.object?["fit"]?.string == "figure" { Task { await fillFigure(path, src: src) }; return }
        scene.change(at: path) { doc, i in
            let l = doc.layers[i]
            if l.isSlide {
                var inside = doc.opened(l)
                var d: Dict = ["position": .array([.number((inside.width / 2).rounded()), .number((inside.height / 2).rounded())])]
                PlaceFit.fill(&d, type: type, src: src, size: size, box: [inside.width, inside.height])
                inside.layers = [Layer(d: d)]
                for k in ["markers", "quick_marks", "panels", "carousel", "relay", "travel", "inside_effects"] { inside.props[k] = nil }
                doc.put(inside, into: l.id)
                doc.layers[i].d["collage"] = nil   // one picture is no collage
            } else {
                let kept = l.d["place"]?.object?["size"]?.array?.compactMap(\.double) ?? []
                let box = PlaceFit.box(kept, shown: self.shownSize(l)) ?? [doc.width * 0.4, doc.height * 0.4]
                PlaceFit.fill(&doc.layers[i].d, type: type, src: src, size: size, box: box)
                let grown = kept.count == 2 && kept[0] > 0 ? box[0] / kept[0] : 1
                for k in doc.layers.indices where k != i && doc.layers[k].placeWith == l.placeName {      // the same file once more, in front of something
                    guard let b = doc.layers[k].d["place"]?.object?["size"]?.array?.compactMap(\.double), b.count == 2 else { continue }
                    PlaceFit.fill(&doc.layers[k].d, type: type, src: src, size: size, box: b.map { $0 * grown })
                }
                var o = l.d["place"]?.object ?? [:]; o["size"] = .array(box.map { .number($0.rounded()) }); doc.layers[i].d["place"] = .object(o)
            }
        }
    }

    /// The engine finds the figure in the file and makes it as large as the place; words go over the cut when its head is cut off.
    func fillFigure(_ path: [Int], src: String) async {
        let was = scene, alone = path.count < 2
        guard let i = path.first, was.layers.indices.contains(i) else { return }
        let slide = alone ? ["type": .string("slide"), "layers": .array(was.layers.map { .object($0.d) })] as Dict : was.layers[i].d
        do {
            let size = was.layer(at: Array(path.dropLast()))?.d["size"]?.array?.compactMap(\.double)
            let r = try await server.call(["cmd": "fill_place", "slide": JSONValue.object(slide).any, "way": alone ? path : Array(path.dropFirst()), "src": src, "base": assetBase?.path ?? root.path, "canvas": size ?? [was.width, was.height]])
            guard let d = JSONValue(any: r["slide"]).object else { return }
            // others may have been filled meanwhile: only what this one changed is taken over
            let new = SceneDoc(props: [:], layers: alone ? (d["layers"]?.array ?? []).map { Layer(d: $0.object ?? [:]) } : [Layer(d: d)])
            func merge(_ old: [Layer], _ here: [Layer], _ made: [Layer]) -> [Layer] {
                here.enumerated().map { k, l in
                    guard old.count == here.count, made.count == here.count else { return l }
                    var l = l; let a = old[k].d, b = made[k].d
                    for key in Set(a.keys).union(b.keys) where key != "layers" && a[key] != b[key] { l.d[key] = b[key] }
                    if let x = a["layers"]?.array, let y = l.d["layers"]?.array, let z = b["layers"]?.array {
                        let f = { (v: [JSONValue]) in v.map { Layer(d: $0.object ?? [:]) } }; l.d["layers"] = .array(merge(f(x), f(y), f(z)).map { .object($0.d) })
                    }
                    return l
                }
            }
            if alone { scene.layers = merge(was.layers, scene.layers, new.layers) }
            else if scene.layers.indices.contains(i), scene.layers[i].id == was.layers[i].id { scene.layers[i] = merge([was.layers[i]], [scene.layers[i]], new.layers)[0] }
        } catch { alert("Couldn't use the file", error.localizedDescription) }
    }

    func choosePlaceFile(_ path: [Int]) {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image, .movie]
        if p.runModal() == .OK, let u = p.url { fillPlace(path, with: u) }
    }

    /// Several files at once: into the empty places, in their order.
    func fillEmpty(_ i: Int, with files: [URL]) {
        let free = scene.places(in: i).filter(\.layer.isEmptyPlace)
        for (p, u) in zip(free, files) { fillPlace(p.path, with: u) }
        if files.count > free.count { alert("\(files.count - free.count) more \(files.count - free.count == 1 ? "file" : "files") than empty places", "The rest was not used.") }
    }
}

// MARK: - Inspector

/// Of a slide: what stands in its places.
struct PlacesSection: View {
    let index: Int
    @EnvironmentObject var model: AppModel

    var body: some View {
        let all = model.scene.places(in: index).filter { $0.path.count > 1 }
        if !all.isEmpty {
            Section("Places") {
                ForEach(all) { PlaceRow(place: $0) }
                if all.filter(\.layer.isEmptyPlace).count > 1 {
                    Button("Fill the Empty Ones…") {
                        let p = NSOpenPanel(); p.allowedContentTypes = [.image, .movie]; p.allowsMultipleSelection = true
                        if p.runModal() == .OK {
                            model.fillEmpty(index, with: p.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
                        }
                    }.help("Several pictures or videos at once, in the order of their names")
                }
            }
        }
    }
}

struct PlaceRow: View {
    let place: Place
    @EnvironmentObject var model: AppModel
    @State private var over = false

    var body: some View {
        let l = place.layer
        if ["text", "bubble"].contains(l.type) {
            TextField(l.placeName, text: Binding(get: { l.d["text"]?.string ?? "" }, set: { v in
                model.scene.change(at: place.path) { doc, i in doc.layers[i].d["text"] = .string(v) }
            }), axis: .vertical)
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.placeName)
                    Text(l.isEmptyPlace ? "empty, drop a file here" : file(l)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(l.isEmptyPlace ? "Choose…" : "Replace…") { model.choosePlaceFile(place.path) }
            }
            .padding(.vertical, 2).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(over ? Color.accentColor.opacity(0.2) : .clear))
            .imageDrop(isTargeted: $over) { files in if let u = files.first { model.fillPlace(place.path, with: u) } }
        }
    }

    private func file(_ l: Layer) -> String {
        let inside = l.isSlide ? (l.d["layers"]?.array ?? []).compactMap { $0.object } : [l.d]
        if inside.count == 1, let s = inside[0]["src"]?.string { return URL(fileURLWithPath: s).lastPathComponent }
        return l.use ?? "\(inside.count) layers"
    }
}

/// Of any layer that can be a place.
struct TemplateFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        TextField("Name", text: $d.obj("place").str("name", ""), prompt: Text(Layer(d: d).title))
            .help("In a template made from the slide around it this layer is empty, and another picture, video or text is put there")
        if let i = model.selectedIndex, !["text", "bubble"].contains(d["type"]?.string) { PlaceRow(place: Place(path: [i], layer: Layer(d: d))) }
        if d["type"]?.string == "slide", let id = model.selection { Button("Save as Template…") { model.askSaveTemplate(id) } }
    }
}

// MARK: - Choosing a template

struct TemplatePicker: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var list: [TemplateInfo] = []
    @State private var chosen: URL?
    @State private var style = ""
    @State private var colors = ""    // "": those of the template
    @State private var line = -1      // -1: by beats, from the playhead

    private var now: TemplateInfo? { list.first { $0.url == chosen } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Slide from a Template").font(.title2.bold())
            if list.isEmpty {
                Text("No templates yet. Right-click a slide or a layer and choose Save as Template…")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(TemplateInfo.grouped(list), id: \.title) { g in
                            if g.title != "Yours" || list.contains(where: \.ready) { Text(g.title).font(.headline) }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) { ForEach(g.list) { t in card(t) } }
                        }
                    }.padding(2)
                }.frame(minHeight: 300)
            }
            if let t = now, !t.colors.isEmpty { ColorSetRow(t: t, chosen: $colors) }
            if let t = now, !t.styles.isEmpty || !t.about.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if !t.about.isEmpty { Text(t.about) }
                    if !t.suits.isEmpty { Text(t.suits).foregroundStyle(.secondary) }
                    HStack(spacing: 20) {
                        if let d = t.drawn { Text("Style: \(d)").help("The only one it is drawn in so far") }
                        if !t.styles.isEmpty { Picker("Style", selection: $style) { if !t.isStaged { Text("as saved").tag("") }; ForEach(t.styles, id: \.self) { Text($0).tag($0) } }.fixedSize() }
                        if t.words, !model.linesHere.isEmpty {
                            Picker("Made for", selection: $line) {
                                Text("the beats, from the playhead").tag(-1)
                                ForEach(model.linesHere, id: \.line.id) { l in Text("\(clock(l.at))  \(l.line.text)").tag(l.line.id) }
                            }.help("With a line of the song everything comes on its words and stays tied to them")
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.open(model.templatesDir) }.disabled(list.isEmpty)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Insert") { if let t = list.first(where: { $0.url == chosen }) { insert(t) } }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(chosen == nil)
            }
        }
        .padding(24).frame(width: 720)
        .task { await reload() }
        .onChange(of: chosen) { colors = ""; pick() }
    }

    private func reload() async { list = await model.allTemplates(); if now == nil { chosen = list.first?.url }; pick() }
    private func pick() {
        if let t = now { if !t.isStaged { style = "" } else if !t.styles.contains(style) { style = t.style ?? t.styles.first ?? "" } }
        line = model.linesHere.first { $0.line.end - $0.line.start + $0.at > model.time + 0.2 }?.line.id ?? -1
    }

    private func insert(_ t: TemplateInfo) {
        let l = model.linesHere.first { $0.line.id == line }, s = t.styles.contains(style) ? style : t.style
        let colors = t.url == chosen ? colors : ""; dismiss(); Task { if t.isStaged { await model.insertStaged(t, style: s, line: t.words ? l : nil, colors: t.colors.isEmpty || colors.isEmpty ? nil : colors) } else { await model.insertTemplate(t, style: style.isEmpty || !t.styles.contains(style) ? nil : style) } }
    }

    private func card(_ t: TemplateInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.secondary.opacity(0.12)
                if let i = (chosen == t.url ? t.colorThumbs[colors] ?? t.thumbs[style] : t.style.flatMap { t.thumbs[$0] }) ?? t.thumb { Image(nsImage: i).resizable().scaledToFit() }
            }
            .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen == t.url ? Color.accentColor : .clear, lineWidth: 3))
            Text(t.name).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { insert(t) }
        .simultaneousGesture(TapGesture().onEnded { chosen = t.url })
        .contextMenu {
            if !t.ready { own(t) }
        }
    }

    @ViewBuilder private func own(_ t: TemplateInfo) -> some View {
        Button("Rename…") {
            guard let n = model.askText("Rename Template", info: "", value: t.name), n != t.name else { return }
            model.renameTemplate(t, to: n); Task { await reload() }
        }
        Button("Move to Trash", role: .destructive) { model.trashTemplate(t); Task { await reload() } }
    }
}

extension TemplateInfo {
    /// The person's own ones, then the families, then what else comes with the program.
    static func grouped(_ all: [TemplateInfo]) -> [(title: String, list: [TemplateInfo])] {
        let ready = all.filter(\.ready), names = Set(ready.compactMap(\.group)).sorted()
        return ([("Yours", all.filter { !$0.ready })] + names.map { n in (n, ready.filter { $0.group == n }) } + [(names.isEmpty ? "Come with WeMotion" : "More that comes with WeMotion", ready.filter { $0.group == nil })]).filter { !$0.1.isEmpty }
    }
}

/// The colors a template is put in with: its own, those of the project, or a ready set. The card shows each of them.
struct ColorSetRow: View {
    let t: TemplateInfo
    @Binding var chosen: String
    @EnvironmentObject var model: AppModel

    var body: some View {
        let sets = model.catalog.colorSets.map { ($0.name, $0.colors.compactMapValues(\.string)) }, own = sets.first { $0.1 == t.colors }?.0
        VStack(alignment: .leading, spacing: 6) {
            Text("Colors").font(.headline)
            FlowSets(all: [("", own?.capitalized ?? "Its Own", t.colors)] + sets.filter { $0.0 != own }.map { ($0.0, $0.0.capitalized, $0.1) } + [("project", "Of the Project", Roles.usual.merging(model.roleColors.compactMapValues(\.string)) { $1 })], chosen: $chosen)
        }
    }

    private struct FlowSets: View {
        let all: [(id: String, name: String, colors: [String: String])]
        @Binding var chosen: String
        var body: some View {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), alignment: .leading, spacing: 8) {
                ForEach(all, id: \.id) { s in
                    Button { chosen = s.id } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 0) { ForEach(Roles.all, id: \.self) { r in Rectangle().fill(Color(hex: s.colors[r] ?? Roles.usual[r] ?? "#888888")) } }.frame(height: 16).clipShape(RoundedRectangle(cornerRadius: 4))
                            Text(s.name).font(.caption).lineLimit(1)
                        }
                        .padding(5).contentShape(Rectangle())
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(chosen == s.id ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: chosen == s.id ? 2 : 1))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

extension AppModel {
    /// The project as it is, and the way of numbers to the open slide.
    var agentScene: (spec: Any, way: [Int]) { (JSONValue.object(project.json).any, trail.compactMap { o in o.doc.layers.firstIndex { $0.id == o.id } }) }
    // A ready one is a part of the program: nothing in the app renames it or throws it away.
    func renameTemplate(_ t: TemplateInfo, to name: String) {
        guard !t.ready else { return }
        do { try FileManager.default.moveItem(at: t.url, to: freeTemplateURL(name)) } catch { alert("Couldn't rename", error.localizedDescription) }
    }
    func trashTemplate(_ t: TemplateInfo) {
        guard !t.ready else { return }
        do { try FileManager.default.trashItem(at: t.url, resultingItemURL: nil) } catch { alert("Couldn't move to Trash", error.localizedDescription) }
    }
}
