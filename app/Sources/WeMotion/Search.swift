import SwiftUI

// The list of layers (the tree is in Outline.swift): one row, and how the search above it finds layers and sung lines.

/// A line of the song on the open timeline.
struct SungLine: Identifiable, Equatable { let id: String, text: String, start: Double }

extension SceneDoc {
    /// All the words are in its name, its text or the line it says.
    func answers(_ l: Layer, _ words: String) -> Bool {
        let all = [l.title, l.d["name"]?.string, l.d["text"]?.string, l.line.flatMap { Script.words[$0] }, l.type].compactMap { $0 }.joined(separator: " ")
        return words.split(separator: " ").allSatisfy { all.localizedCaseInsensitiveContains($0) }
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
}

private enum LineCache { static var lines: [String: [SungLine]] = [:] }

struct LayerRow: View {
    @EnvironmentObject var model: AppModel
    let layer: Layer
    var note: String?
    var badge: String?
    var tint: Color?
    var arrow: FoldArrow?
    @State private var on = true        // on the screen now; the row is drawn anew only when this changes, not for every frame

    var body: some View {
        let off = layer.has(.off)
        LayerLabel(layer: layer, note: [off ? "off" : nil, note, badge].compactMap({ $0 }).joined(separator: " · "), tint: tint, faded: off ? 0.35 : on ? 1 : 0.55, arrow: arrow) { StateButtons(ids: [layer.id], size: 10) }
        .help(layer.title + (on ? "" : ", not on screen at this moment") + (layer.isSlide ? ". Double-click opens it." : ". Double-click goes to its start."))
        .background(Timed(playhead: model.playhead) { t in Color.clear.onChange(of: model.isOn(layer, at: t), initial: true) { _, v in on = v } })
    }
}

/// The name has a line of its own, so it can be read in a narrow list; the buttons stand in the line under it.
struct LayerLabel<Buttons: View>: View {
    let layer: Layer, note: String, tint: Color?
    var faded = 1.0
    var arrow: FoldArrow?
    @ViewBuilder let buttons: Buttons

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text(layer.title).opacity(faded)
                    if let n = layer.use { Image(systemName: "link").font(.caption2).foregroundStyle(.secondary).padding(.leading, 4).help("Linked: “\(n)” is the same in all its places").accessibilityLabel("Linked") }
                    arrow
                    Spacer(minLength: 0)
                }
                HStack(spacing: 4) {
                    Text(note).font(.caption).monospacedDigit().foregroundStyle(.secondary).opacity(faded)
                    Spacer(minLength: 0)
                    buttons.fixedSize()
                }
            }
        } icon: { Image(systemName: layer.icon).foregroundStyle(tint ?? .accentColor).opacity(faded) }
            .lineLimit(1)
    }
}

/// The sung lines that the search finds.
struct SungRows: View {
    @EnvironmentObject var model: AppModel
    let words: String

    var body: some View {
        let parts = words.split(separator: " ")
        let sung = model.sungLines.filter { l in parts.allSatisfy { l.text.localizedCaseInsensitiveContains($0) } }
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
