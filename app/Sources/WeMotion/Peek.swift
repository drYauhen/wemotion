import AVFoundation
import SwiftUI

// The small picture above the time bar in Video mode: the frame a click would go to.
// It comes out of a tiny second video beside the film, where every frame is a key frame: about 4 ms a picture, whatever the length.

/// The tiny video of a film: `<name>.small.mp4` in the same folder, made once in about 2 s and thrown away with it.
enum SmallFilm {
    static let side = 320, fps = 8

    static func url(of film: URL) -> URL { film.deletingPathExtension().appendingPathExtension("small.mp4") }

    static func arguments(_ film: URL, to out: URL) -> [String] {
        ["ffmpeg", "-v", "error", "-nostdin", "-y", "-threads", "8", "-i", film.path, "-an", "-vf", "fps=\(fps),scale=\(side):\(side):force_original_aspect_ratio=decrease:force_divisible_by=2",
         "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p", "-g", "1", "-crf", "26", "-threads", "8", out.path]
    }

    /// Under another name until it is whole, so half a one is never read.
    static func make(_ film: URL) async -> URL? {
        let fm = FileManager.default, out = url(of: film); if fm.fileExists(atPath: out.path) { return out }
        let part = film.deletingPathExtension().appendingPathExtension("\(UUID().uuidString.prefix(6)).part.mp4"), p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = arguments(film, to: part); p.environment = EnginePaths.environment; p.qualityOfService = .utility
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(returning: false) }
        }
        if ok, fm.fileExists(atPath: film.path) { try? fm.moveItem(at: part, to: out) }
        try? fm.removeItem(at: part)
        return fm.fileExists(atPath: out.path) ? out : nil
    }
}

/// What the pointer asks for and what is shown. Apart from the model: only `PeekView` is drawn when it changes.
@MainActor final class Peek: ObservableObject {
    struct Place: Equatable { var time: Double; var at: CGPoint }      // seconds of the timeline; the pointer and the upper edge of the bar, in the window
    @Published private(set) var place: Place?
    @Published private(set) var image: CGImage?
    private let work: Work?
    init(work: Work? = nil) { self.work = work }
    private var film: URL?, small: AVAssetImageGenerator?, end = 0.0, busy = false, next: Double?

    /// Another film is shown, or none. The tiny one is made when it is not there yet.
    func watch(_ film: URL?) async {
        guard film != self.film || film != nil && small == nil else { return }
        self.film = film; small = nil; image = nil
        guard let film else { return }
        let id = work?.begin(.small), made = await SmallFilm.make(film); work?.end(id)
        guard let u = made else { return }
        let a = AVURLAsset(url: u); guard let d = try? await a.load(.duration).seconds, self.film == film else { return }
        let g = AVAssetImageGenerator(asset: a), half = CMTime(value: 1, timescale: CMTimeScale(2 * SmallFilm.fps))
        g.requestedTimeToleranceBefore = half; g.requestedTimeToleranceAfter = half; end = max(d - 1 / Double(SmallFilm.fps), 0)
        _ = try? await g.image(at: .zero); guard self.film == film else { return }      // the first one takes 0.1 s, so it is not left to the pointer
        small = g
        if let p = place { ask(p.time - offset) }
    }

    private var offset = 0.0
    /// The pointer is over the bar; `offset`: where the film starts on the timeline.
    func show(_ p: Place, offset: Double) { self.offset = offset; if place != p { place = p; ask(p.time - offset) } }
    func hide() { place = nil; next = nil }

    /// One picture at a time; while it comes, only the last place asked for is kept.
    private func ask(_ t: Double) {
        guard let g = small else { return }
        if busy { next = t; return }
        busy = true
        Task {
            let c = try? await g.image(at: CMTime(seconds: min(max(t, 0), end), preferredTimescale: 600)).image
            busy = false; if let c, g === small { image = c }
            if let n = next { next = nil; ask(n) }
        }
    }
}

extension AppModel {
    /// `x` of a time bar, which is as long as the video; `bar` is its frame in the window.
    func peek(x: CGFloat, bar: CGRect, inset: CGFloat = 0) {
        let w = bar.width - 2 * inset, s = videoSpan, t = s.lowerBound + Double(((x - inset) / max(w, 1)).clamped(0, 1)) * (s.upperBound - s.lowerBound)
        guard mode == .video, film != nil else { return peek.hide() }
        peek.show(.init(time: t, at: CGPoint(x: bar.minX + x, y: bar.minY)), offset: videoOffset)
    }
}

/// Lies over the whole window, so no bar can cut it off. Clicks go through.
struct PeekView: View {
    @ObservedObject var peek: Peek
    static let side: CGFloat = 200

    /// Its middle: over the pointer, but whole inside the window.
    static func middle(_ at: CGPoint, size: CGSize, in room: CGSize) -> CGPoint {
        CGPoint(x: at.x.clamped(size.width / 2 + 6, max(room.width - size.width / 2 - 6, size.width / 2 + 6)), y: max(at.y - size.height / 2 - 8, size.height / 2))
    }

    var body: some View {
        GeometryReader { geo in
            if let p = peek.place, let i = peek.image {
                let k = Self.side / CGFloat(max(i.width, i.height, 1)), s = CGSize(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k), o = geo.frame(in: .global).origin
                Image(decorative: i, scale: 1).resizable().frame(width: s.width, height: s.height)
                    .overlay(alignment: .bottom) { Text(clock(p.time)).font(.caption).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.65), in: Capsule()).padding(4) }
                    .clipShape(RoundedRectangle(cornerRadius: 5)).overlay { RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.5), lineWidth: 1) }
                    .position(Self.middle(CGPoint(x: p.at.x - o.x, y: p.at.y - o.y), size: s, in: geo.size))
            }
        }
        .allowsHitTesting(false)
    }
}

/// On a bar: the pointer over it shows the picture.
struct Peeks: ViewModifier {
    @EnvironmentObject var model: AppModel
    var inset: CGFloat = 0
    var lift: CGFloat = 0      // what lies right above the bar and is not to be covered
    @State private var bar = CGRect.zero
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bar = $0 }
            .onContinuousHover { h in
                if case .active(let p) = h { model.peek(x: p.x, bar: CGRect(x: bar.minX, y: bar.minY - lift, width: bar.width, height: bar.height + lift), inset: inset) } else { model.peek.hide() }
            }
            .onDisappear { model.peek.hide() }
    }
}
