import AVFoundation
import SwiftUI

// A small picture of every quick mark, as the person saw it when it was set: `marks/3 at 12.400 s.jpg` in the folder of the project, with the
// number on it. An agent shows them in the chat when the marks are talked through (motion/here.py), without drawing anything.
// A picture goes with its mark, and comes back with it (⌘Z). Marks without one (set by an agent, or far from the playhead) are drawn when they are asked for.

enum MarkPicture {
    static let folder = "marks", side: CGFloat = 640

    /// The second belongs to the name: a mark that was moved has another picture. The engine makes the same name.
    static func name(_ m: QuickMark) -> String { "\(m.n) at \(String(format: "%.3f", (m.t * 1000).rounded() / 1000)) s.jpg" }
    /// Only these are ever taken away, whatever else lies there.
    static func isOne(_ name: String) -> Bool { name.range(of: #"^\d+ at \d+\.\d{3} s\.jpg$"#, options: .regularExpression) != nil }

    /// Small, on the background of the project, with the number in the corner.
    static func data(_ image: CGImage, number: Int, back: CGColor) -> Data? {
        let k = min(side / CGFloat(max(image.width, image.height, 1)), 1), w = max(Int(CGFloat(image.width) * k), 1), h = max(Int(CGFloat(image.height) * k), 1)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(back); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }; NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let tall = CGFloat(max(w, h)) * 0.09, text = NSAttributedString(string: "\(number)", attributes: [.font: NSFont.systemFont(ofSize: tall * 0.72, weight: .bold), .foregroundColor: NSColor.white]), s = text.size()
        let r = CGRect(x: 0, y: CGFloat(h) - tall, width: max(s.width + tall * 0.5, tall), height: tall)
        NSColor.systemBlue.setFill(); NSBezierPath(rect: r).fill(); text.draw(at: CGPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    /// All marks, at any depth.
    var everyQuickMark: [QuickMark] {
        quickMarks + (self["layers"]?.array ?? []).flatMap { $0.object?.everyQuickMark ?? [] } + (self["shared"]?.object ?? [:]).values.flatMap { $0.object?.everyQuickMark ?? [] }
    }
}

extension AppModel {
    private var markBack: CGColor { NSColor(Color(hex: project.props["preview_bg"]?.string ?? "#2B2F3A")).cgColor }

    /// The frame in front of the person belongs to the mark that was just set.
    func keepWhatIsSeen(for m: QuickMark) {
        guard mode != .video, projectDir != nil, let i = previewImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        markPictures[MarkPicture.name(m)] = MarkPicture.data(i, number: m.n, back: markBack)
    }

    /// Files as the marks are: pictures without a mark go, those that are known come back, and in Video mode the missing ones of this timeline are taken out of the video.
    func syncMarkPictures() {
        guard let dir = projectDir else { return }
        let names = Set(project.json.everyQuickMark.map(MarkPicture.name)); guard names != markNames else { return }
        markNames = names; let fm = FileManager.default, d = dir.appendingPathComponent(MarkPicture.folder)
        let there = Set(((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).filter(MarkPicture.isOne))
        for f in there.subtracting(names) {
            let u = d.appendingPathComponent(f); if markPictures[f] == nil { markPictures[f] = try? Data(contentsOf: u) }      // for ⌘Z
            try? fm.removeItem(at: u)
        }
        for f in names.subtracting(there) { if let p = markPictures[f] { writeMarkPicture(p, f, in: d) } }
        if names.isEmpty, let rest = try? fm.contentsOfDirectory(atPath: d.path), rest.isEmpty { try? fm.removeItem(at: d) }
        markTask?.cancel(); markTask = Task { try? await Task.sleep(nanoseconds: 300_000_000); if !Task.isCancelled { await takeMarkPictures(in: d) } }      // not at every step of a drag
    }

    private func writeMarkPicture(_ p: Data, _ name: String, in d: URL) {
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); try? p.write(to: d.appendingPathComponent(name), options: .atomic)
    }

    private func takeMarkPictures(in d: URL) async {
        guard mode == .video, let f = film else { return }
        let span = videoSpan, from = videoOffset, back = markBack
        let missing = scene.quickMarks.filter { $0.by == nil && span.contains($0.t) && !FileManager.default.fileExists(atPath: d.appendingPathComponent(MarkPicture.name($0)).path) }
        guard !missing.isEmpty else { return }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: f.url)); g.maximumSize = CGSize(width: MarkPicture.side, height: MarkPicture.side)
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        let last = max(span.upperBound - from - 1 / max(scene.fps, 1), 0)
        for m in missing {
            guard let i = try? await g.image(at: CMTime(seconds: min(m.t - from, last), preferredTimescale: 60000)).image, !Task.isCancelled else { continue }
            let name = MarkPicture.name(m); guard markNames?.contains(name) == true, let p = MarkPicture.data(i, number: m.n, back: back) else { continue }
            markPictures[name] = p; writeMarkPicture(p, name, in: d)
        }
    }
}
