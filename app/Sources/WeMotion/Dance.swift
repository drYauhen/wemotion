import Foundation

/// A clip that is a dance (`beats` in asset.json of a page): it goes round for as long as its piece lasts, a beat of it on every beat of the song, in any tempo.
/// The engine draws it (motion/video.py, Dance); here the same is counted for the playhead and for cutting.
struct Dance {
    let beats: Double, beat: Double, first: Double, speed: Double, end: String, start: Double
    /// The beats of the song on the open timeline, empty: it has its own tempo.
    let song: [Double]
    let period: Double, step: Double

    /// Nil when it is no dance, or goes in a way of its own: a curve, backwards, only a part of it, there and back.
    init?(_ l: Layer, start: Double, beats: Double?, long: Double, song: [Double]) {
        let p = l.pace, end = l.d["end"]?.string ?? "loop"
        guard let beats, beats > 0, l.type == "video", p.isSteady, !l.isBackwards, l.d["to"] == nil, end != "bounce", l.d["poses"] == nil, l.d["pose_beats"] == nil else { return nil }
        self.beats = beats; beat = long / beats; first = max(l.d["from"]?.double ?? 0, 0) / beat; speed = p.speed(at: 0); self.end = end; self.start = start
        self.song = song.count > 1 ? song : []; period = song.count > 1 ? (song.last! - song[0]) / Double(song.count - 1) : beat
        step = pow(2, log2(period / beat).rounded())
    }

    /// Beats that have gone by at a moment of the open timeline, in beats of the dance.
    private func count(_ t: Double) -> Double {
        guard !song.isEmpty else { return (t - start) / beat }
        var a = 0, b = song.count; while a < b { let m = (a + b) / 2; if song[m] <= t { a = m + 1 } else { b = m } }
        let i = a - 1; return (i < 0 ? (t - song[0]) / period : Double(i) + (t - song[i]) / (i + 1 < song.count ? max(song[i + 1] - song[i], 1e-6) : period)) * step
    }

    /// The second of the clip that is seen at a moment of the open timeline.
    func place(_ t: Double) -> Double {
        let x = count(t) * speed + (first - count(start) * speed + 0.5).rounded(.down)
        if end != "loop" { return min(max(x, 0), beats) * beat }
        let r = x.truncatingRemainder(dividingBy: beats); return (r < 0 ? r + beats : r) * beat
    }

    /// How long it takes to dance it once.
    var once: Double { (beats - first) * (song.isEmpty ? beat : period / step) / max(speed, 0.01) }

    /// When a second of the clip is seen first between two moments.
    func when(_ x: Double, in span: ClosedRange<Double>) -> Double {
        let long = beats * beat, to = min(span.upperBound, span.lowerBound + long * 3 / max(speed, 0.1)); var best = (span.lowerBound, Double.infinity)
        for t in stride(from: span.lowerBound, to: to, by: 1.0 / 60) { let d = abs(place(t) - x), off = min(d, long - d); if off < best.1 - 1e-6 { best = (t, off) }; if best.1 < 0.02, off > best.1 { break } }
        return best.0
    }
}

extension AppModel {
    /// The dance of a piece that begins at `start`, nil when it is an ordinary clip.
    func dance(_ l: Layer, start: Double) -> Dance? {
        guard l.type == "video", let a = pageAsset(l), a.beats != nil else { return nil }
        let h = heard, by = h.offset - songOrigin; return Dance(l, start: start, beats: a.beats, long: a.duration, song: (h.words?.beats ?? []).map { $0 + by })
    }

    /// Cuts the beginning of a piece off; a dance goes on where it was in it.
    func cutHead(_ l: inout Layer, _ by: Double, start: Double) {
        let was = dance(l, start: start)
        l.cutHead(by, whole: l.isBackwards ? fileLength(l) : nil)
        if let was { let x = was.place(start + by); l.d["from"] = x > 0.0005 ? .number((x * 10000).rounded() / 10000) : nil }
    }
}
