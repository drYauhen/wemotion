import SwiftUI
import AppKit

// MARK: - Mark layers
//
// Three lanes of marks above the layer rows:
//   song   — sections of the song (music/song.json), read-only
//   wesuno — animation anchors from WeSuno, read-only (none yet: WeSuno doesn't send them so far)
//   app    — the open slide's own markers, editable (add, drag, rename, delete)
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
        case .app: return "Your marks in this project, and the end of the active zone. Drag to move, right-click to rename or delete. Double click or the key M: a quick mark with a number, to talk about that moment."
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
    func moveMarker(_ id: Marker.ID, to t: Double) {
        guard scene.markers.indices.contains(id) else { return }
        scene.markers[id].t = t.clamped(0, timelineLength)
    }
}

extension AppModel {
    /// The lanes that are there: those of the song only when one is heard here, or in a slide.
    var markLayers: [MarkLayer] { musicBlock != nil || scene.layers.contains { scene.ownSong($0) != nil } ? MarkLayer.allCases : [.app] }
}

/// Expanded mark lanes, between the ruler and the layer rows.
struct MarkLanes: View {
    @EnvironmentObject var model: AppModel
    static let laneHeight: CGFloat = 18
    let width: CGFloat       // of the whole duration
    let duration: Double
    let labelWidth: CGFloat
    let view: CGFloat        // of the part on screen
    let shift: CGFloat

    var body: some View {
        VStack(spacing: 1) {
            ForEach(model.markLayers) { layer in
                HStack(spacing: 0) {
                    header(layer)
                    lane(layer)
                        .frame(width: width, height: Self.laneHeight, alignment: .topLeading)
                        .background(Color.secondary.opacity(0.06))
                        .modifier(TimeWindow(width: view, shift: shift))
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

    /// What the song lane says when there are no sections to show.
    private var emptySong: String {
        if let m = model.musicBlock { return "\(SongFile.name(m)), no sections" }
        return model.scene.layers.contains { model.scene.ownSong($0) != nil } ? "each slide has its own song" : "no song"
    }

    @ViewBuilder
    private func lane(_ layer: MarkLayer) -> some View {
        switch layer {
        case .song:
            let o = model.songOrigin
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
                if let m = model.musicBlock, SceneDoc.fades(m), let r = model.songHeard {
                    FadeCorners(d: m, pps: Double(width) / duration).fill(Color.black.opacity(0.45)).frame(width: max(x(r.upperBound) - x(r.lowerBound), 0), height: Self.laneHeight)
                        .offset(x: x(r.lowerBound)).allowsHitTesting(false)
                }
                if model.songSections.isEmpty {
                    Text(emptySong).font(.system(size: 9)).foregroundStyle(.tertiary).offset(x: 4, y: 3)
                }
            }
        case .wesuno:
            Text("no anchors yet").font(.system(size: 9)).foregroundStyle(.tertiary).offset(x: 4, y: 3)
        case .app:
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture(count: 2).onEnded { v in model.addQuickMark(at: Double(v.location.x / width) * duration) })
                    .contextMenu {
                        Button("Quick Mark at Playhead (M)") { model.addQuickMark() }
                        Button("Delete All Quick Marks", role: .destructive) { model.deleteAllQuickMarks() }.disabled(!model.hasQuickMarks)
                    }
                ForEach(model.scene.markers) { m in MarkFlag(marker: m, width: width, duration: duration) }
                ForEach(model.scene.quickMarks) { m in QuickFlag(mark: m, width: width, duration: duration) }
            }
        }
    }
}

/// An editable marker in the Marks lane: click to go there, drag to move, right-click for more.
struct MarkFlag: View {
    @EnvironmentObject var model: AppModel
    let marker: Marker
    let width: CGFloat
    let duration: Double
    var from = 0.0      // the second at the left edge; `duration` of them are shown
    @State private var dragStart: Double?

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "flag.fill").font(.system(size: 7))
            Text(marker.name).font(.system(size: 9, weight: .medium)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(Color.yellow.opacity(0.9), in: RoundedRectangle(cornerRadius: 3))
        .foregroundStyle(.black)
        .offset(x: CGFloat((marker.t - from) / duration) * width, y: 2)
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { v in
                let was = dragStart ?? marker.t
                dragStart = was
                let t = was + Double(v.translation.width / width) * duration
                model.moveMarker(marker.id, to: t)
                model.time = t.clamped(from, from + duration)
            }
            .onEnded { _ in dragStart = nil })
        .onTapGesture { model.time = min(marker.t, from + duration) }
        .contextMenu {
            Button("Go to Marker") { model.time = min(marker.t, from + duration) }
            Button("Move to Playhead") { model.moveMarker(marker.id, to: model.time) }
            Button("Rename…") { model.renameMarker(marker.id) }
            Button("Delete", role: .destructive) { model.deleteMarker(marker.id) }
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
        let o = model.songOrigin
        ZStack(alignment: .topLeading) {
            if !model.hiddenMarkLayers.contains(.song) {
                ForEach(model.songSections) { s in
                    let t = s.start - o
                    if t >= 0 && t <= duration { tick(t, MarkLayer.song.color, "\(s.name) · \(clock(s.start))") }
                }
            }
            tick(model.zoneEnd, ZoneFlag.color, "The active zone ends here · \(clock(model.zoneEnd)). Open the mark lanes to move it")
            if !model.hiddenMarkLayers.contains(.app) {
                ForEach(model.scene.markers) { m in tick(m.t, MarkLayer.app.color, "\(m.name) · \(clock(m.t))") }
                ForEach(model.scene.quickMarks) { m in
                    Triangle().fill(m.color).frame(width: 8, height: 6).modifier(MarkWindow(mark: m))
                        .offset(x: CGFloat(m.t / duration) * width - 4, y: height - 6).onTapGesture { model.time = m.t }
                }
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
