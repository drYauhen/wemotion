import SwiftUI
import AppKit

// MARK: - Mark layers
//
// Three lanes of marks above the layer rows:
//   song   — sections of the song (music/song.json), read-only
//   wesuno — animation anchors from WeSuno, read-only (none yet: WeSuno doesn't send them so far)
//   app    — the slide's own markers, editable (add, drag, rename, delete)
// Expanded: one lane each, with names. Collapsed: small colored triangles on the time ruler.

enum MarkLayer: String, CaseIterable, Identifiable {
    case song, wesuno, app
    var id: String { rawValue }
    var title: String {
        switch self {
        case .song: return "Song"
        case .wesuno: return "WeSuno"
        case .app: return "Marks"
        }
    }
    var color: Color {
        switch self {
        case .song: return .purple
        case .wesuno: return .teal
        case .app: return .yellow
        }
    }
    var help: String {
        switch self {
        case .song: return "Sections of the song (verse, chorus…), from the lyrics. Read-only."
        case .wesuno: return "Animation anchors set in WeSuno. Read-only: change them in WeSuno."
        case .app: return "Your marks in this project. Drag to move, right-click to rename or delete."
        }
    }
}

struct SongSection: Identifiable, Equatable {
    var id: String { "\(name)#\(occurrence)" }
    let name: String
    let kind: String
    let occurrence: Int
    let start: Double
    let end: Double
}

extension SongSection {
    var color: Color {
        switch kind {
        case "verse": return .blue
        case "pre": return .orange
        case "chorus": return .red
        case "post": return .pink
        case "bridge": return .purple
        default: return .gray
        }
    }
}

extension AppModel {
    /// The music block of the project, if any.
    var musicBlock: [String: JSONValue]? { project.props["music"]?.object }

    /// Sections of the project's song, on the project timeline. Cached by file path and date.
    var songSections: [SongSection] {
        guard let m = musicBlock, let rel = m["song"]?.string else { return [] }
        let base = assetBase ?? root
        let url = rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : base.appendingPathComponent(rel)
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
        let key = "\(url.path)|\(date?.timeIntervalSince1970 ?? 0)"
        let offset = m["offset"]?.double ?? 0
        if SongCache.key != key {
            SongCache.key = key
            SongCache.sections = []
            if let data = try? Data(contentsOf: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let secs = obj["sections"] as? [[String: Any]] {
                SongCache.sections = secs.compactMap { s in
                    guard let a = s["start_s"] as? Double, let b = s["end_s"] as? Double else { return nil }
                    return SongSection(name: s["name"] as? String ?? "?", kind: s["kind"] as? String ?? "other",
                                       occurrence: s["occurrence"] as? Int ?? 1, start: a, end: b)
                }
            }
        }
        return SongCache.sections.map {
            SongSection(name: $0.name, kind: $0.kind, occurrence: $0.occurrence, start: $0.start + offset, end: $0.end + offset)
        }
    }

    /// Where the timeline in front starts on the project timeline.
    var timelineOrigin: Double { level == .slide ? (project.starts[safe: slideIndex] ?? 0) : 0 }

    func moveMarker(slide i: Int, _ id: Marker.ID, to t: Double) {
        guard let k = project.slides[safe: i]?.markers.firstIndex(where: { $0.id == id }) else { return }
        project.slides[i].markers[k].t = t.clamped(0, project.slides[i].duration)
    }
}

private enum SongCache {
    static var key = ""
    static var sections: [SongSection] = []
}

/// Expanded mark lanes, between the ruler and the layer rows.
struct MarkLanes: View {
    @EnvironmentObject var model: AppModel
    static let laneHeight: CGFloat = 18
    let width: CGFloat
    let duration: Double
    let labelWidth: CGFloat

    var body: some View {
        VStack(spacing: 1) {
            ForEach(MarkLayer.allCases) { layer in
                HStack(spacing: 0) {
                    header(layer)
                    lane(layer)
                        .frame(width: width, height: Self.laneHeight, alignment: .topLeading)
                        .background(Color.secondary.opacity(0.06))
                        .clipped()
                    Spacer(minLength: 0)
                }
                .frame(height: Self.laneHeight)
                .opacity(model.hiddenMarkLayers.contains(layer) ? 0.35 : 1)
            }
        }
    }

    private func header(_ layer: MarkLayer) -> some View {
        let hidden = model.hiddenMarkLayers.contains(layer)
        return HStack(spacing: 4) {
            Button {
                if hidden { model.hiddenMarkLayers.remove(layer) } else { model.hiddenMarkLayers.insert(layer) }
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye").font(.system(size: 9))
            }
            .buttonStyle(.plain)
            .help(hidden ? "Show this mark layer" : "Hide this mark layer")
            Circle().fill(layer.color).frame(width: 6, height: 6)
            Text(layer.title).font(.caption2)
            if layer != .app { Image(systemName: "lock.fill").font(.system(size: 7)).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .frame(width: labelWidth - 8, alignment: .leading)
        .padding(.leading, 8)
        .help(layer.help)
    }

    private func x(_ t: Double) -> CGFloat { CGFloat(t / duration) * width }

    @ViewBuilder
    private func lane(_ layer: MarkLayer) -> some View {
        switch layer {
        case .song:
            let o = model.timelineOrigin
            ZStack(alignment: .topLeading) {
                ForEach(model.songSections) { s in
                    let a = s.start - o, b = s.end - o
                    if b > 0 && a < duration {
                        HStack(spacing: 0) {
                            Text(s.name).font(.system(size: 9, weight: .medium)).lineLimit(1)
                                .padding(.horizontal, 3)
                            Spacer(minLength: 0)
                        }
                        .frame(width: max(x(min(b, duration)) - x(max(a, 0)) - 1, 2), height: Self.laneHeight - 4)
                        .background(s.color.opacity(0.3), in: RoundedRectangle(cornerRadius: 3))
                        .overlay(alignment: .leading) { Rectangle().fill(s.color).frame(width: 2) }
                        .clipped()
                        .offset(x: x(max(a, 0)), y: 2)
                        .onTapGesture { model.time = max(a, 0) }
                        .help("\(s.name): \(clock(s.start))–\(clock(s.end)). Click to go there.")
                    }
                }
                if model.songSections.isEmpty {
                    Text("no song").font(.system(size: 9)).foregroundStyle(.tertiary).offset(x: 4, y: 3)
                }
            }
        case .wesuno:
            Text("no anchors yet").font(.system(size: 9)).foregroundStyle(.tertiary).offset(x: 4, y: 3)
        case .app:
            ZStack(alignment: .topLeading) {
                if let s = model.currentSlide, model.level == .slide {
                    ForEach(s.markers) { m in
                        MarkFlag(slide: model.slideIndex, marker: m, width: width, duration: duration)
                    }
                }
            }
        }
    }
}

/// An editable marker in the Marks lane: click to go there, drag to move, right-click for more.
struct MarkFlag: View {
    @EnvironmentObject var model: AppModel
    let slide: Int
    let marker: Marker
    let width: CGFloat
    let duration: Double
    @State private var dragStart: Double?

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "flag.fill").font(.system(size: 7))
            Text(marker.name).font(.system(size: 9, weight: .medium)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(Color.yellow.opacity(0.9), in: RoundedRectangle(cornerRadius: 3))
        .foregroundStyle(.black)
        .offset(x: CGFloat(marker.t / duration) * width, y: 2)
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { v in
                let from = dragStart ?? marker.t
                dragStart = from
                let t = from + Double(v.translation.width / width) * duration
                model.moveMarker(slide: slide, marker.id, to: t)
                model.time = min(max(t, 0), duration)
            }
            .onEnded { _ in dragStart = nil })
        .onTapGesture { model.jumpToMarker(slide: slide, marker) }
        .contextMenu {
            Button("Go to Marker") { model.jumpToMarker(slide: slide, marker) }
            Button("Move to Playhead") { model.moveMarker(slide: slide, marker.id, to: model.time) }
            Button("Rename…") { model.renameMarker(slide: slide, marker.id) }
            Button("Delete", role: .destructive) { model.deleteMarker(slide: slide, marker.id) }
        }
        .help("\(marker.name) · \(clock(marker.t)). Drag to move, click to go there.")
    }
}

/// Collapsed marks: small triangles on the ruler, colored by layer.
struct MarkTicks: View {
    @EnvironmentObject var model: AppModel
    let width: CGFloat
    let duration: Double
    let height: CGFloat

    var body: some View {
        let o = model.timelineOrigin
        ZStack(alignment: .topLeading) {
            if !model.hiddenMarkLayers.contains(.song) {
                ForEach(model.songSections) { s in
                    let t = s.start - o
                    if t >= 0 && t <= duration { tick(t, MarkLayer.song.color, "\(s.name) · \(clock(s.start))") }
                }
            }
            if !model.hiddenMarkLayers.contains(.app), model.level == .slide, let sl = model.currentSlide {
                ForEach(sl.markers) { m in tick(m.t, MarkLayer.app.color, "\(m.name) · \(clock(m.t))") }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func tick(_ t: Double, _ c: Color, _ tip: String) -> some View {
        Triangle().fill(c).frame(width: 8, height: 6)
            .offset(x: CGFloat(t / duration) * width - 4, y: height - 6)
            .help(tip)
            .onTapGesture { model.time = t }
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
