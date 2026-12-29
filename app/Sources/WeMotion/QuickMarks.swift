import SwiftUI
import AppKit

// Quick marks: a flag with a number and no name, set while the song goes on (the key M, or a double click in the lane of marks), to talk
// about that moment later. An agent finds them by their numbers and gets what is on the picture there (motion/here.py).
//
// They lie in the slide that is open, `quick_marks: [{n: 3, t: 12.4}]`, and are numbered through the whole project: when 2 is deleted, 3 stays 3.
// The picture does not depend on them, so they never go to the engine: a mark interrupts nothing.

struct QuickMark: Identifiable, Equatable {
    var n: Int
    var t: Double
    var id: Int { n }
    static let color = Color.blue
    var label: String { "?\(n)" }
}

extension Dictionary where Key == String, Value == JSONValue {
    var quickMarks: [QuickMark] {
        get { (self["quick_marks"]?.array ?? []).compactMap { v in v.object.flatMap { o in o["t"]?.double.map { QuickMark(n: Int(o["n"]?.double ?? 0), t: $0) } } } }
        set { self["quick_marks"] = newValue.isEmpty ? nil : .array(newValue.map { .object(["n": .number(Double($0.n)), "t": .number(($0.t * 1000).rounded() / 1000)]) }) }
    }
    /// Without the quick marks, at any depth.
    var withoutQuickMarks: Dict {
        var d = self; d["quick_marks"] = nil
        if let ls = d["layers"]?.array { d["layers"] = .array(ls.map { $0.object.map { .object($0.withoutQuickMarks) } ?? $0 }) }
        if let made = d["shared"]?.object { d["shared"] = .object(made.mapValues { $0.object.map { .object($0.withoutQuickMarks) } ?? $0 }) }
        return d
    }
    /// The numbers in use, at any depth.
    var quickNumbers: [Int] {
        quickMarks.map(\.n) + (self["layers"]?.array ?? []).flatMap { $0.object?.quickNumbers ?? [] } + (self["shared"]?.object ?? [:]).values.flatMap { $0.object?.quickNumbers ?? [] }
    }
}

extension SceneDoc {
    var quickMarks: [QuickMark] { get { props.quickMarks } set { props.quickMarks = newValue } }
    var withoutQuickMarks: SceneDoc {
        var s = self; s.props = props.withoutQuickMarks
        for i in s.layers.indices { s.layers[i].d = s.layers[i].d.withoutQuickMarks }
        return s
    }
}

extension AppModel {
    var hasQuickMarks: Bool { !project.json.quickNumbers.isEmpty }

    /// Sets the next one. What plays goes on.
    func addQuickMark(at t: Double? = nil) {
        guard screen == .editor, docOpen, clipOpen == nil else { return }
        let n = (project.json.quickNumbers.max() ?? 0) + 1
        changeQuickMarks { $0.append(QuickMark(n: n, t: (t ?? time).clamped(0, timelineLength))) }
        hiddenMarkLayers.remove(.app)
    }
    func moveQuickMark(_ n: Int, to t: Double) {
        changeQuickMarks { ms in if let i = ms.firstIndex(where: { $0.n == n }) { ms[i].t = t.clamped(0, timelineLength) } }
    }
    func deleteQuickMark(_ n: Int) { changeQuickMarks { $0.removeAll { $0.n == n } } }

    /// Of the whole project, also those in other slides. The next one is number 1 again.
    func deleteAllQuickMarks() {
        guard hasQuickMarks else { return }
        history.close(); let before = editState
        replaceOpen(scene.withoutQuickMarks, trail: trail.map { Opened(doc: $0.doc.withoutQuickMarks, id: $0.id) })
        _ = foldedUp(); record(before); history.close()
    }

    /// They can be set in a locked slide, too: a mark changes nothing in it.
    private func changeQuickMarks(_ change: (inout [QuickMark]) -> Void) {
        var ms = scene.quickMarks; change(&ms); guard ms != scene.quickMarks else { return }
        let before = editState; var s = scene; s.quickMarks = ms
        replaceOpen(s, trail: trail); _ = foldedUp(); record(before)
    }
}

/// A quick mark in the lane of marks: click to go there, drag to move.
struct QuickFlag: View {
    @EnvironmentObject var model: AppModel
    let mark: QuickMark
    let width: CGFloat
    let duration: Double
    @State private var dragStart: Double?

    var body: some View {
        Text(mark.label).font(.system(size: 9, weight: .bold)).monospacedDigit().fixedSize()
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(QuickMark.color, in: UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 5, topTrailingRadius: 5))
            .foregroundStyle(.white)
            .offset(x: CGFloat(mark.t / duration) * width, y: 2)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let from = dragStart ?? mark.t; dragStart = from
                    let t = from + Double(v.translation.width / width) * duration
                    model.moveQuickMark(mark.n, to: t); model.time = min(max(t, 0), duration)
                }
                .onEnded { _ in dragStart = nil })
            .onTapGesture { model.time = min(mark.t, duration) }
            .contextMenu {
                Button("Go to Quick Mark \(mark.n)") { model.time = min(mark.t, duration) }
                Button("Move to Playhead") { model.moveQuickMark(mark.n, to: model.time) }
                Button("Delete", role: .destructive) { model.deleteQuickMark(mark.n) }
                Divider()
                Button("Delete All Quick Marks", role: .destructive) { model.deleteAllQuickMarks() }
            }
            .help("Quick mark \(mark.n) · \(clock(mark.t)). An agent finds it by its number. Drag to move, click to go there")
    }
}
