import AVFoundation
import CryptoKit
import SwiftUI

// Video mode is a player: nothing is calculated while somebody looks at the video, and it stays until a new one is asked for.
// `Film` is a preview video that was made, `Films` keeps the last one of every project on the disk, `WatchView` shows it alone in the window.

/// A preview video and what it was made of.
struct Film {
    var url: URL
    var scene: Dict?                    // nil: something in it has changed that the scene does not say (the clip of a page)
    var range: ClosedRange<Double>?     // the part of the timeline; its first second is second 0 of the video
    var percent: Int
}

/// The last video of a whole project outlives the app: ~/Library/Caches/WeMotion/previews/<project>/. All of it can be thrown away.
enum Films {
    static let keep = 12        // projects
    static var folder: URL = {
        if NSClassFromString("XCTestCase") != nil { return FileManager.default.temporaryDirectory.appendingPathComponent("films-\(UUID().uuidString)") }      // a test never touches the ones of the person
        if let d = ProcessInfo.processInfo.environment["WEMOTION_CACHE"] { return URL(fileURLWithPath: d).appendingPathComponent("previews") }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("WeMotion/previews")
    }()

    static func place(_ project: URL) -> URL {
        folder.appendingPathComponent(SHA256.hash(data: Data(project.standardizedFileURL.path.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined())
    }

    /// Moves the video there. When that fails it stays where it is, and only this session has it.
    static func save(_ f: Film, of project: URL) -> Film {
        guard let scene = f.scene else { return f }
        let fm = FileManager.default, d = place(project); var out = f; out.url = d.appendingPathComponent(UUID().uuidString.prefix(8) + ".mp4")      // a new name: the player loads only another file
        var about: [String: Any] = ["scene": JSONValue.object(scene).any, "percent": f.percent, "file": out.url.lastPathComponent]
        if let r = f.range { about["range"] = [r.lowerBound, r.upperBound] }
        do {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try fm.moveItem(at: f.url, to: out.url)
            try JSONSerialization.data(withJSONObject: about).write(to: d.appendingPathComponent("film.json"), options: .atomic)
        } catch { return fm.fileExists(atPath: out.url.path) ? out : f }
        for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "mp4" && u.lastPathComponent != out.url.lastPathComponent { try? fm.removeItem(at: u) }
        prune(); return out
    }

    /// Takes a video of this session away, with the folder that was made for it alone (`ensureVideo`). Nothing else is ever touched.
    static func drop(_ u: URL) {
        let d = u.deletingLastPathComponent()
        if d.deletingLastPathComponent().lastPathComponent == session.lastPathComponent { try? FileManager.default.removeItem(at: d) }
    }
    static let session = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-video-\(ProcessInfo.processInfo.processIdentifier)")

    static func load(_ project: URL) -> Film? {
        let d = place(project)
        guard let data = try? Data(contentsOf: d.appendingPathComponent("film.json")), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = o["file"] as? String, let scene = JSONValue(any: o["scene"]).object, let percent = o["percent"] as? Int else { return nil }
        let u = d.appendingPathComponent(name); guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        let r = o["range"] as? [Double]
        return Film(url: u, scene: scene, range: r.flatMap { $0.count == 2 && $0[0] <= $0[1] ? $0[0]...$0[1] : nil }, percent: percent)
    }

    private static func prune() {
        let fm = FileManager.default
        func made(_ u: URL) -> Date { (try? fm.attributesOfItem(atPath: u.appendingPathComponent("film.json").path)[.modificationDate] as? Date) ?? .distantPast }
        let all = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { made($0) > made($1) }
        for u in all.dropFirst(keep) { try? fm.removeItem(at: u) }
    }
}

/// The moment that is shown, apart from the rest of the model, so that it can move without drawing the window anew.
final class Playhead: ObservableObject { @Published var time = 0.0 }
/// The frame in the preview window, apart for the same reason.
final class CanvasPicture: ObservableObject { @Published var image: NSImage? }

/// What follows the playhead at once, also in Video mode.
struct Timed<V: View>: View {
    @ObservedObject var playhead: Playhead
    @ViewBuilder let content: (Double) -> V
    var body: some View { content(playhead.time) }
}

extension AppModel {
    /// The rest of the window follows when the playhead has come to rest; behind the video alone nobody sees it.
    func settle() {
        settling?.cancel(); guard !watching else { return }
        settling = Task { try? await Task.sleep(nanoseconds: 300_000_000); if !Task.isCancelled { objectWillChange.send() } }
    }

    /// Every slide has a video of its own, the project too (no way at all).
    private var filmPlace: [Layer.ID] { trail.map(\.id) }
    var film: Film? { get { films[filmPlace] } set { films[filmPlace] = newValue } }
    var videoURL: URL? { film?.url }
    /// The size it was made at.
    var videoRenderedPercent: Int { film?.percent ?? 0 }
    var videoRange: ClosedRange<Double>? { film?.range }
    /// Where it starts on the timeline (its t = 0).
    var videoOffset: Double { film?.range?.lowerBound ?? 0 }

    /// The seconds that the video shows, from its first frame to its last: what a time bar in Video mode is as long as. The timeline is longer, it keeps room after the last thing.
    var videoSpan: ClosedRange<Double> {
        if let r = videoRange ?? (film == nil ? previewRange : nil) { return r }
        return 0...max(film?.scene?["duration"]?.double ?? zoneEnd, 0.01)
    }

    /// What the time bar under the picture is as long as: the video, in every mode. The timeline is longer; while the playhead stands in what is kept aside there, the bar stands at its end.
    var barSpan: ClosedRange<Double> { mode == .video ? videoSpan : 0...max(zoneEnd, 0.01) }

    /// There is one of this part of the timeline, though the scene may have changed since: enough to watch and to set marks.
    var canWatch: Bool { film != nil && videoRange == previewRange }

    /// Other projects have other videos.
    func forgetFilms() {
        for f in films.values { Films.drop(f.url) }
        films = [:]; watching = false
    }

    /// Goes to the playhead. While the player is on its way the next place only waits, so a drag shows pictures and not only its end.
    func seekVideo() {
        guard let p = videoPlayer else { return }
        if seeking === p { seekAgain = true; return }
        seeking = p; seekAgain = false
        p.seek(to: CMTime(seconds: max(time - videoOffset, 0), preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak p] _ in
            DispatchQueue.main.async {
                guard let self, self.seeking === p else { return }
                self.seeking = nil
                if self.seekAgain { self.seekVideo() }
            }
        }
    }

    /// So many frames on or back; what plays stands still then.
    func step(frames n: Int) {
        if mode == .video { videoPlayer?.pause() }
        if playing { if mode == .video { playing = false } else { togglePlay() } }
        let fps = max(scene.fps, 1), from = mode == .video ? videoOffset : 0, end = mode == .video ? videoSpan.upperBound : timelineLength
        let last = max(((end - from) * fps).rounded(.up) - 1, 0)
        time = from + (((time - from) * fps).rounded() + Double(n)).clamped(0, last) / fps
    }

    /// The keys of a player: ← → a frame, with ⇧ a second; in Video mode also the space bar, and Esc out of the view of the video alone.
    func playerKey(_ code: UInt16, shift: Bool, again: Bool) -> Bool {
        guard screen == .editor, clipOpen == nil, mode != .edit else { return false }
        switch code {
        case 123, 124: step(frames: (code == 123 ? -1 : 1) * (shift ? Int(scene.fps.rounded()) : 1)); return true
        case 49 where mode == .video && !shift: if !again { togglePlay() }; return true
        case 53 where watching: watch(false); return true
        default: return false
        }
    }

    /// The video alone in the window, and back. It goes on if it was playing.
    func watch(_ on: Bool) {
        guard watching != on, !on || mode == .video else { return }
        videoAsked = playing; watching = on
    }
}

/// Play and single frames.
struct FrameButtons: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { model.step(frames: -1) } label: { Image(systemName: "backward.frame.fill").frame(width: 16) }.help("One frame back (←, with ⇧ a second)")
        Button { model.step(frames: 1) } label: { Image(systemName: "forward.frame.fill").frame(width: 16) }.help("One frame on (→, with ⇧ a second)")
    }
}

/// The scene is not the one of the video any more. It goes on being shown, a new one is made only by this button.
struct OldFilm: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.videoRendering, model.videoURL != nil {
            Timed(playhead: model.videoProgress) { ProgressView(value: $0) }.frame(width: 90).help("A new video is being made. The one before can be watched until then.")
        } else if model.videoURL != nil, !model.videoIsCurrent {
            Button { model.ensureVideo(asked: true) } label: { Label { Text("Old, Make Anew") } icon: { Warning() } }
                .help("The scene has changed since this video was made. It can be watched and marked as it is; this makes a new one.")
        }
    }
}

/// The sign of a warning: round and bright orange. Red is for errors alone.
struct Warning: View {
    var body: some View { Image(systemName: "exclamationmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .orange).font(.system(size: 17, weight: .bold)).frame(height: 13) }      // larger than the words, but the row stays as high as it is
}

/// Only the video, over the whole window of the app: nothing lies on the picture. Under it one bar for the time, and right above that a thin strip for the marks.
struct WatchView: View {
    @EnvironmentObject var model: AppModel
    static let side: CGFloat = 76, below: CGFloat = 52 + WatchBar.marks, above: CGFloat = 14

    /// As large as fits between the buttons, but not larger than the video is.
    static func size(in room: CGSize, of video: CGSize) -> CGSize {
        let k = max(min((room.width - 2 * side) / video.width, (room.height - above - below) / video.height, 1), 0.05)
        return CGSize(width: video.width * k, height: video.height * k)
    }

    /// The bar is as wide as the video, but under a narrow one (9:16) it keeps this part of the window: there the marks need the room, and the eyes still stay in the middle.
    static let least: CGFloat = 0.55
    static func bar(in room: CGSize, under video: CGSize) -> CGFloat { max(video.width, min(room.width * least, room.width - 2 * side)) }

    var body: some View {
        GeometryReader { geo in
            let s = Self.size(in: geo.size, of: CGSize(width: max(model.scene.width, 1), height: max(model.scene.height, 1)))
            ZStack {
                Color.black.contentShape(Rectangle())
                HStack(spacing: 0) {
                    VStack(spacing: 14) {
                        Button { model.togglePlay() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 30, height: 30) }.help("Play or stop (space)")
                        FrameButtons()
                        Button { model.quiet.toggle() } label: { Image(systemName: model.quiet ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20) }.help("Sound on or off")
                    }
                    .frame(width: Self.side)
                    VStack(spacing: 8) {
                        ZStack {
                            if let u = model.videoURL { LoopingPlayer(url: u, model: model, ahead: model.soundAhead) }
                            else if model.videoRendering { Timed(playhead: model.videoProgress) { ProgressView(value: $0) }.frame(width: 220) }
                        }
                        .frame(width: s.width, height: s.height)
                        WatchBar(width: Self.bar(in: geo.size, under: s))
                    }
                    VStack(spacing: 14) {
                        Button { model.watch(false) } label: { Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 30, height: 30) }.help("Back to the project (Esc)")
                        Button { model.addQuickMark() } label: { Image(systemName: "flag.fill").frame(width: 20) }.help("Quick mark here (M)")
                        OldFilm().labelStyle(.iconOnly).controlSize(.small).frame(width: Self.side - 16)
                        Spacer()
                        Timed(playhead: model.playhead) { Text(clock($0)) }.font(.caption).monospacedDigit().foregroundStyle(.gray).padding(.bottom, 8)
                    }
                    .frame(width: Self.side, height: s.height + 34 + WatchBar.marks)
                }
            }
            .buttonStyle(.plain).foregroundStyle(.white)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Click or drag to go there. The marks have a strip of their own above it, so that a drag along the bar never takes one of them with it.
struct WatchBar: View {
    @EnvironmentObject var model: AppModel
    let width: CGFloat
    static let height: CGFloat = 20, strip: CGFloat = 16, marks: CGFloat = strip + 2

    var body: some View {
        let span = model.videoSpan, from = span.lowerBound, dur = max(span.upperBound - from, 0.01)
        let flags = model.scene.markers.filter { span.contains($0.t) }, quick = model.scene.quickMarks.filter { span.contains($0.t) }
        VStack(spacing: Self.marks - Self.strip) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.1))
                ForEach(flags) { m in MarkFlag(marker: m, width: width, duration: dur, from: from) }
                ForEach(quick) { m in QuickFlag(mark: m, width: width, duration: dur, from: from) }
            }
            .frame(width: width, height: Self.strip, alignment: .topLeading)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.16))
                Timed(playhead: model.playhead) { t in
                    let x = CGFloat(((t - from) / dur).clamped(0, 1)) * width
                    RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.34)).frame(width: x)
                        .overlay(alignment: .trailing) { Rectangle().fill(.white).frame(width: 2).offset(x: 1) }
                }
                Group {      // where exactly a mark is: only to be seen
                    ForEach(flags) { m in line((m.t - from) / dur, .yellow) }
                    ForEach(quick) { m in line((m.t - from) / dur, m.color) }
                }
                .allowsHitTesting(false)
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in model.time = from + Double(v.location.x / max(width, 1)).clamped(0, 1) * dur; model.peek.hide() })
            }
            .frame(width: width, height: Self.height).modifier(Peeks(lift: Self.marks))
        }
    }

    private func line(_ x: Double, _ c: Color) -> some View { Rectangle().fill(c.opacity(0.8)).frame(width: 1).offset(x: CGFloat(x) * width) }
}

/// A bar of buttons that never asks the window for more room than there is: their names go when it gets narrow.
/// (A row that wants more pushes the columns of the window about, and AppKit ends the app when that does not come to rest.)
struct Snug<Row: View>: View {
    @ViewBuilder let row: Row
    var body: some View {
        ViewThatFits(in: .horizontal) { row; row.labelStyle(.iconOnly) }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
    }
}

/// Takes the toolbar of its window away and brings it back, and with it the ground of the title bar and the title, which would lie over the video as a light strip.
/// (`toolbar(.hidden, for: .windowToolbar)` throws in a window without one.)
struct ToolbarHider: NSViewRepresentable {
    let hidden: Bool

    /// How the title bar was, to give it back.
    final class Before { var bar: (clear: Bool, title: NSWindow.TitleVisibility, line: NSTitlebarSeparatorStyle)? }
    func makeCoordinator() -> Before { Before() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        let hidden = hidden, before = context.coordinator
        DispatchQueue.main.async { if let w = v.window { Self.set(w, hidden: hidden, before) } }
    }
    static func set(_ w: NSWindow, hidden: Bool, _ before: Before) {
        if let t = w.toolbar, t.isVisible == hidden { t.isVisible = !hidden }
        if hidden {
            if before.bar == nil { before.bar = (w.titlebarAppearsTransparent, w.titleVisibility, w.titlebarSeparatorStyle) }
            if !w.titlebarAppearsTransparent { w.titlebarAppearsTransparent = true }      // again after every change: SwiftUI sets its own
            if w.titleVisibility != .hidden { w.titleVisibility = .hidden }
            if w.titlebarSeparatorStyle != .none { w.titlebarSeparatorStyle = .none }
        } else if let b = before.bar {
            before.bar = nil; w.titlebarAppearsTransparent = b.clear; w.titleVisibility = b.title; w.titlebarSeparatorStyle = b.line
        }
    }
    static func dismantleNSView(_ v: NSView, coordinator: Before) { if let w = v.window { set(w, hidden: false, coordinator) } }
}
