import SwiftUI

// The list of layers: one row, and what the search above it finds: layers here, layers inside the slides, and sung lines.

/// A line of the song on the open timeline.
struct SungLine: Identifiable, Equatable { let id: String, text: String, start: Double }

extension SceneDoc {
    /// All the words are in its name, its text or the line it says.
    func answers(_ l: Layer, _ words: String) -> Bool {
        let all = [l.title, l.d["name"]?.string, l.d["text"]?.string, l.line.flatMap { Script.words[$0] }, l.type].compactMap { $0 }.joined(separator: " ")
        return words.split(separator: " ").allSatisfy { all.localizedCaseInsensitiveContains($0) }
    }

    struct Found: Identifiable, Equatable { let way: [Int], title: String, icon: String, path: [String]; var id: [Int] { way } }

    /// The layers that answer inside the slides of this one, at any depth.
    func inside(_ words: String, way: [Int] = [], path: [String] = []) -> [Found] {
        layers.enumerated().flatMap { i, l -> [Found] in
            var out: [Found] = !way.isEmpty && answers(l, words) ? [Found(way: way + [i], title: l.title, icon: l.icon, path: path)] : []
            if l.isSlide, l.shown.isEmpty, way.count < 8 { out += opened(l).inside(words, way: way + [i], path: path + [l.title]) }
            return out
        }
    }
}

extension AppModel {
    /// The lines of the song that are sung while the open slide is there.
    var sungLines: [SungLine] {
        guard let m = musicBlock, let rel = m["song"]?.string else { return [] }
        let url = rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : (assetBase ?? root).appendingPathComponent(rel)
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil, key = "\(url.path)|\(date?.timeIntervalSince1970 ?? 0)"
        if LineCache.lines[key] == nil {
            let o = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            LineCache.lines[key] = (o["lines"] as? [[String: Any]] ?? []).compactMap { l in
                guard let t = l["start_s"] as? Double, let text = l["text"] as? String else { return nil }
                return SungLine(id: l["id"] as? String ?? "\(t)", text: text, start: t)
            }
        }
        let by = (m["offset"]?.double ?? 0) - songOrigin
        return LineCache.lines[key]!.map { SungLine(id: $0.id, text: $0.text, start: $0.start + by) }.filter { $0.start >= -0.05 && $0.start <= scene.duration }
    }

    /// Opens the slides on the way to a layer that was found, selects it and goes to its start.
    func go(to way: [Int]) {
        guard let last = way.last else { return }
        for i in way.dropLast() { guard let l = scene.layers[safe: i], l.isSlide else { return }; openSlide(l.id) }
        guard let l = scene.layers[safe: last] else { return }
        selected = [l.id]; jump(to: l.id)
    }
}

private enum LineCache { static var lines: [String: [SungLine]] = [:] }

struct LayerRow: View {
    @EnvironmentObject var model: AppModel
    let layer: Layer
    var note: String?
    var badge: String?
    var tint: Color?

    var body: some View {
        let off = layer.has(.off), on = model.isOn(layer)
        HStack(spacing: 6) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(layer.title)
                    if let note = [off ? "off" : nil, note, badge].compactMap({ $0 }).joined(separator: " · ").nonEmpty { Text(note).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                }
            } icon: { Image(systemName: layer.icon).foregroundStyle(tint ?? .accentColor) }
                .lineLimit(1).opacity(off ? 0.35 : on ? 1 : 0.55)
            Spacer(minLength: 0)
            StateButtons(ids: [layer.id])
        }
        .help(layer.title + (on ? "" : ", not on screen at this moment") + (layer.isSlide ? ". Double-click opens it." : ". Double-click goes to its start."))
    }
}

/// What the search finds besides the layers of the open slide.
struct FoundRows: View {
    @EnvironmentObject var model: AppModel
    let words: String

    var body: some View {
        let deep = model.scene.inside(words), parts = words.split(separator: " ")
        let sung = model.sungLines.filter { l in parts.allSatisfy { l.text.localizedCaseInsensitiveContains($0) } }
        if !deep.isEmpty {
            Section("Inside the slides") {
                ForEach(deep.prefix(60)) { f in
                    Button { model.go(to: f.way) } label: {
                        Label { VStack(alignment: .leading, spacing: 1) { Text(f.title); Text(f.path.joined(separator: " › ")).font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: f.icon) }
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Open the slide and select it")
                }
            }
        }
        if !sung.isEmpty {
            Section("Sung lines") {
                ForEach(sung.prefix(60)) { l in
                    Button { model.playing = false; model.time = max(l.start, 0) } label: {
                        HStack { Text(l.text).lineLimit(2); Spacer(minLength: 4); Text(clock(l.start)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Go to this line")
                }
            }
        }
    }
}
