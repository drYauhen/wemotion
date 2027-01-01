import SwiftUI
import AppKit

// Quick marks: a flag with a number and no name, set while the song goes on (the key M, or a double click in the lane of marks), to talk
// about that moment later. It can get a comment. An agent sets its own, orange and always with a comment, where it is not sure (`by`). An agent finds them by their numbers and gets what is on the picture there (motion/here.py).
//
// They lie in the slide that is open, `quick_marks: [{n: 3, t: 12.4}]`, and are numbered through the whole project: when 2 is deleted, 3 stays 3.
// The picture does not depend on them, so they never go to the engine: a mark interrupts nothing.

struct QuickMark: Identifiable, Equatable {
    var n: Int
    var t: Double
    var text: String? = nil
    var by: String? = nil       // the agent who set it
    var id: Int { n }
    var color: Color { by == nil ? .blue : .orange }
    var json: JSONValue {
        var o: Dict = ["n": .number(Double(n)), "t": .number((t * 1000).rounded() / 1000)]
        if let text, !text.isEmpty { o["text"] = .string(text) }
        if let by { o["by"] = .string(by) }
        return .object(o)
    }
    var label: String { "?\(n)" }
}

extension Dictionary where Key == String, Value == JSONValue {
    var quickMarks: [QuickMark] {
        get { (self["quick_marks"]?.array ?? []).compactMap { v in v.object.flatMap { o in o["t"]?.double.map { QuickMark(n: Int(o["n"]?.double ?? 0), t: $0, text: o["text"]?.string, by: o["by"]?.string) } } } }
        set { self["quick_marks"] = newValue.isEmpty ? nil : .array(newValue.map(\.json)) }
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
        let m = QuickMark(n: n, t: (t ?? time).clamped(0, timelineLength)); if t == nil { keepWhatIsSeen(for: m) }
        changeQuickMarks { $0.append(m) }
        hiddenMarkLayers.remove(.app)
    }
    func moveQuickMark(_ n: Int, to t: Double) {
        changeQuickMarks { ms in if let i = ms.firstIndex(where: { $0.n == n }) { ms[i].t = t.clamped(0, timelineLength) } }
    }
    /// An empty comment is none.
    func setQuickMark(_ n: Int, text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        changeQuickMarks { ms in if let i = ms.firstIndex(where: { $0.n == n }) { ms[i].text = s.isEmpty ? nil : s } }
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

/// Opens the window of a mark while the pointer is on it. It stays while the pointer is in the window, or somebody writes there.
struct MarkWindow: ViewModifier {
    @EnvironmentObject var model: AppModel
    let mark: QuickMark
    var closed = false          // it is being dragged
    @State private var open = false
    @State private var inside = false
    @State private var writing = false
    @State private var wait: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { over(flag: $0) }
            .onChange(of: closed) { if closed { wait?.cancel(); open = false } }
            .onDisappear { wait?.cancel() }
            .background(NotePopover(open: $open, held: writing) {
                MarkNote(mark: mark, writing: $writing) { open = false }.environmentObject(model).onHover { inside = $0; if !$0 { leave() } else { wait?.cancel() } }
            }.allowsHitTesting(false))
            .onChange(of: open) { if !open { inside = false; writing = false } }
    }
    private func over(flag: Bool) {
        wait?.cancel(); guard flag else { return leave() }; guard !closed, !open else { return }
        wait = Task { try? await Task.sleep(nanoseconds: 120_000_000); if !Task.isCancelled { open = true } }
    }
    private func leave() {
        wait?.cancel()
        wait = Task { try? await Task.sleep(nanoseconds: 350_000_000); if !Task.isCancelled, !inside, !writing { open = false } }
    }
}

/// A window below a thing on a timeline. Unlike SwiftUI's own it does not take the press that closes it: the thing under the pointer can be dragged at once.
/// Only while it is `held` (somebody writes in it) a press beside it closes it and does nothing else.
struct NotePopover<Content: View>: NSViewRepresentable {
    @Binding var open: Bool
    let held: Bool
    @ViewBuilder let content: Content

    final class Keeper: NSObject, NSPopoverDelegate {
        var popover: NSPopover?, closed: () -> Void = {}
        func popoverDidClose(_ n: Notification) { if n.object as? NSPopover === popover { popover = nil; closed() } }
    }
    func makeCoordinator() -> Keeper { Keeper() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        let k = context.coordinator; k.closed = { open = false }
        if let p = k.popover {
            p.behavior = held ? .transient : .applicationDefined
            if open { (p.contentViewController as? NSHostingController<Content>)?.rootView = content } else { k.popover = nil; p.close() }
        } else if open {
            let p = NSPopover(), c = NSHostingController(rootView: content); c.sizingOptions = .preferredContentSize
            p.contentViewController = c; p.behavior = held ? .transient : .applicationDefined; p.delegate = k; k.popover = p
            DispatchQueue.main.async { if k.popover === p, v.window != nil { p.show(relativeTo: v.bounds, of: v, preferredEdge: v.isFlipped ? .maxY : .minY) } }
        }
    }
    static func dismantleNSView(_ v: NSView, coordinator k: Keeper) { let p = k.popover; k.popover = nil; p?.close() }
}

/// What is in that window: whose mark it is, the comment, and what can be done with it.
struct MarkNote: View {
    @EnvironmentObject var model: AppModel
    let mark: QuickMark
    @Binding var writing: Bool
    var close: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(mark.label).font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 1).background(mark.color, in: RoundedRectangle(cornerRadius: 4))
                Text(clock(mark.t)).monospacedDigit()
                if let by = mark.by { Text(by) }
            }.font(.caption).foregroundStyle(.secondary)
            if writing {
                TextField("Comment", text: $text, axis: .vertical).lineLimit(1...8).textFieldStyle(.roundedBorder).focused($focused).onSubmit(save)
            } else if let t = mark.text {
                Text(t).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack {
                if writing { Button("Save", action: save).keyboardShortcut(.defaultAction); Button("Cancel") { writing = false } }
                else {
                    Button { close(); model.deleteQuickMark(mark.n) } label: { Label("Checked", systemImage: "checkmark") }.help("Takes the mark away. ⌘Z brings it back")
                    Spacer()
                    Button(mark.text == nil ? "Add Comment" : "Edit") { text = mark.text ?? ""; writing = true; focused = true }
                }
            }.controlSize(.small)
        }
        .padding(12).frame(width: 280, alignment: .leading)
    }
    private func save() { model.setQuickMark(mark.n, text: text); writing = false }
}

/// A quick mark in the lane of marks: click to go there, drag to move.
struct QuickFlag: View {
    @EnvironmentObject var model: AppModel
    let mark: QuickMark
    let width: CGFloat
    let duration: Double
    var from = 0.0      // the second at the left edge; `duration` of them are shown
    @State private var dragStart: Double?

    var body: some View {
        Text(mark.label).font(.system(size: 9, weight: .bold)).monospacedDigit().fixedSize()
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(mark.color, in: UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 5, topTrailingRadius: 5))
            .foregroundStyle(.white)
            .modifier(MarkWindow(mark: mark, closed: dragStart != nil))
            .offset(x: CGFloat((mark.t - from) / duration) * width, y: 2)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let was = dragStart ?? mark.t; dragStart = was
                    let t = was + Double(v.translation.width / width) * duration
                    model.moveQuickMark(mark.n, to: t); model.time = t.clamped(from, from + duration)
                }
                .onEnded { _ in dragStart = nil })
            .onTapGesture { model.time = min(mark.t, from + duration) }
            .contextMenu {
                Button("Go to Quick Mark \(mark.n)") { model.time = min(mark.t, from + duration) }
                Button("Move to Playhead") { model.moveQuickMark(mark.n, to: model.time) }
                Button("Delete", role: .destructive) { model.deleteQuickMark(mark.n) }
                Divider()
                Button("Delete All Quick Marks", role: .destructive) { model.deleteAllQuickMarks() }
            }
    }
}
