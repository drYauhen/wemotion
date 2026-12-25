import SwiftUI

// An open slide shows all that is in it, however short it was trimmed outside: the timeline goes on to the end of the last piece, and
// what is not seen outside lies in the dark. The slide itself stays as long as it is, `scene.duration` is its end on this timeline.

extension AppModel {
    /// Seconds trimmed off the beginning of the open slide.
    var cutBefore: Double { trail.last.flatMap { o in o.doc.layers.first { $0.id == o.id }?.slideFrom } ?? 0 }
    /// The part of the open timeline that is seen outside.
    var seenPart: ClosedRange<Double> { let a = max(cutBefore, 0); return a...max(scene.duration, a) }
    var isTrimmed: Bool { !trail.isEmpty && (cutBefore > 0.0005 || activeDuration > scene.duration + 0.0005) }

    /// How long the open timeline is. While a piece is dragged it stays as it was: a longer one would move the piece away under the pointer.
    var activeDuration: Double { trail.isEmpty ? scene.duration : heldLength ?? max(scene.duration, scene.lastEnd) }

    /// The open slide drawn to the end of its last piece. What lasts as long as the slide goes on, but goes out where it would go out.
    /// A behaviour counts with the length of its slide, so there only the frames behind the end are drawn from this.
    var wholeJSON: Dict {
        let end = scene.duration, whole = max(end, scene.lastEnd)
        guard !trail.isEmpty, whole > end + 0.0005 else { return activeJSON }
        var s = scene; s.props["duration"] = .number(whole)
        for i in s.layers.indices where s.layers[i].isOpen && !s.layers[i].isZone && s.layers[i].d["out"]?.object.map({ $0["at"] == nil }) == true {
            s.layers[i].setDuration(end - scene.span(i).lowerBound)
        }
        return engineJSON(s)
    }
}

struct TrimShade: View {
    let seen: ClosedRange<Double>, width: CGFloat, duration: Double

    var body: some View {
        let a = CGFloat(seen.lowerBound / duration) * width, b = min(CGFloat(seen.upperBound / duration) * width, width)
        HStack(spacing: 0) {
            if a > 0.5 { Rectangle().fill(.black.opacity(0.45)).frame(width: a).overlay(alignment: .trailing) { edge } }
            Spacer(minLength: 0)
            if width - b > 0.5 { Rectangle().fill(.black.opacity(0.45)).frame(width: width - b).overlay(alignment: .leading) { edge } }
        }
        .frame(width: width)
    }
    private var edge: some View { Rectangle().fill(Color.accentColor).frame(width: 1.5) }
}
