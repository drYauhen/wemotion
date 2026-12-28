import SwiftUI
import AppKit

// A closer look at the picture in the window: pinch, ⌘-scroll, Fit and 1:1. It is only a way of looking, nothing of it is in the project
// and nothing of it reaches a render. The picture is really laid out larger (`k` grows, see PreviewCanvas), so whatever is drawn or
// grabbed over it keeps its place and the handles keep their size.

/// Where the picture stands in its room. Pure numbers, see LookTests.
struct Look: Equatable {
    /// The room for the picture. `pixel`: pixels of the screen in one point, 2 on a Retina display.
    struct Room: Equatable {
        var pane = CGSize.zero, canvas = CGSize.zero
        var margin: CGFloat = 20, pixel: CGFloat = 2
        /// The zoom at which all of the picture is seen.
        var fit: CGFloat {
            guard canvas.width > 0, canvas.height > 0 else { return 1 }
            return max(min((pane.width - 2 * margin) / canvas.width, (pane.height - 2 * margin) / canvas.height), 0.005) * pixel
        }
        var closest: CGFloat { max(8, fit * 4) }
    }

    /// Pixels of the screen for one pixel of the video; nil = Fit, whatever the window's size.
    private(set) var zoom: CGFloat?
    /// The point of the picture in the middle of the room, 0...1.
    private(set) var center = CGPoint(x: 0.5, y: 0.5)

    /// Only 1:1 may be smaller than Fit: it is asked for by name.
    func zoom(in r: Room) -> CGFloat { zoom.map { $0 == 1 ? 1 : max($0, r.fit) } ?? r.fit }

    /// The picture in the room, on whole pixels of the screen. A picture larger than the room always fills it, up to the margin.
    func frame(in r: Room) -> CGRect {
        let k = zoom(in: r) / r.pixel, w = r.canvas.width * k, h = r.canvas.height * k
        func at(_ size: CGFloat, _ pane: CGFloat, _ c: CGFloat) -> CGFloat {
            let x = size + 2 * r.margin <= pane + 0.5 ? (pane - size) / 2 : (pane / 2 - c * size).clamped(pane - r.margin - size, r.margin)
            return (x * r.pixel).rounded() / r.pixel
        }
        return CGRect(x: at(w, r.pane.width, center.x), y: at(h, r.pane.height, center.y), width: w, height: h)
    }

    /// Zooms and keeps what is under `p` (a point of the room, default: its middle) where it is. `z` nil or not more than Fit: Fit.
    mutating func set(_ z: CGFloat?, at p: CGPoint? = nil, in r: Room) {
        let old = frame(in: r), p = p ?? CGPoint(x: r.pane.width / 2, y: r.pane.height / 2)
        guard let z, z == 1 || z > r.fit, old.width > 0, old.height > 0 else { self = Look(); return }
        zoom = min(z, r.closest)
        let k = zoom(in: r) / r.pixel, w = r.canvas.width * k, h = r.canvas.height * k
        place(CGPoint(x: p.x - (p.x - old.minX) / old.width * w, y: p.y - (p.y - old.minY) / old.height * h), CGSize(width: w, height: h), r)
    }

    /// Pinch and the like. Out ends at Fit.
    mutating func zoom(by f: CGFloat, at p: CGPoint? = nil, in r: Room) {
        let now = zoom(in: r)
        if f > 1 || now > r.fit { set(now * f, at: p, in: r) }
    }

    /// False: all of the picture is seen, there is nowhere to go.
    @discardableResult mutating func move(_ d: CGSize, in r: Room) -> Bool {
        let f = frame(in: r)
        guard f.width + 2 * r.margin > r.pane.width + 0.5 || f.height + 2 * r.margin > r.pane.height + 0.5 else { return false }
        place(CGPoint(x: f.minX + d.width, y: f.minY + d.height), f.size, r)
        return true
    }

    private mutating func place(_ o: CGPoint, _ s: CGSize, _ r: Room) {
        center = CGPoint(x: (r.pane.width / 2 - o.x) / s.width, y: (r.pane.height / 2 - o.y) / s.height)
        let f = frame(in: r)        // what is past the edge is not kept
        center = CGPoint(x: (r.pane.width / 2 - f.minX) / s.width, y: (r.pane.height / 2 - f.minY) / s.height)
    }
}

/// Its own object, so that moving the picture does not draw the inspector and the timeline again.
@MainActor final class Looking: ObservableObject {
    @Published var look = Look()
    /// The room that is in the window now. When a clip opens, the one it covers may still be drawn once more; the last one that came counts.
    weak var stage: LookWheel.Catcher?
    var room: Look.Room { stage?.room ?? Look.Room() }

    func fit() { if look != Look() { look = Look() } }
    func pixels(at p: CGPoint? = nil) { look.set(1, at: p, in: room) }
    func zoom(by f: CGFloat, at p: CGPoint? = nil) { look.zoom(by: f, at: p, in: room) }
}

/// The room of a picture `canvas` large. `content` gets points per pixel of the video, and the part of the picture that is seen, in points of the picture.
struct Stage<Content: View>: View {
    @ObservedObject var looking: Looking
    let canvas: CGSize
    var margin: CGFloat = 20
    @ViewBuilder let content: (CGFloat, CGRect) -> Content
    @Environment(\.displayScale) private var pixel

    var body: some View {
        GeometryReader { geo in
            let room = Look.Room(pane: geo.size, canvas: canvas, margin: margin, pixel: pixel), f = looking.look.frame(in: room)
            content(f.width / max(canvas.width, 1), CGRect(origin: .zero, size: geo.size).intersection(f).offsetBy(dx: -f.minX, dy: -f.minY))
                .frame(width: max(f.width, 1), height: max(f.height, 1))
                .position(x: f.midX, y: f.midY)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped().contentShape(Rectangle())
                .background(LookWheel(looking: looking, room: room))
                .overlay(alignment: .bottomTrailing) { LookButtons(looking: looking, room: room).padding(8) }
        }
    }
}

struct LookButtons: View {
    @ObservedObject var looking: Looking
    let room: Look.Room

    var body: some View {
        let z = looking.look.zoom
        HStack(spacing: 2) {
            button("Fit", on: z == nil) { looking.fit() }.help("All of the picture (⌥⌘0)")
            button("1:1", on: z == 1) { looking.pixels() }.help("One pixel of the video is one pixel of the screen (⌥⌘1)")
            Text("\(Int((looking.look.zoom(in: room) * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing).padding(.trailing, 6)
        }
        .font(.callout).padding(3).background(.regularMaterial, in: Capsule())
        .help("Pinch or ⌘-scroll to look closer, two fingers to move the picture, a double tap with two fingers for 1:1 and back")
    }

    private func button(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(t).padding(.horizontal, 8).padding(.vertical, 2).background(on ? Color.accentColor.opacity(0.35) : .clear, in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain)
    }
}

/// The trackpad over the picture. It only listens, clicks go to the picture.
struct LookWheel: NSViewRepresentable {
    let looking: Looking
    let room: Look.Room

    final class Catcher: NSView {
        var looking: Looking?, room = Look.Room()
        var pressed: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
        private var monitor: Any?
        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            looking?.stage = self
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] e in
                guard let self, let l = self.looking, e.window === self.window else { return e }
                let p = self.convert(e.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return e }
                return MainActor.assumeIsolated { self.handle(e, p, l) }
            }
        }

        @MainActor func handle(_ e: NSEvent, _ p: NSPoint, _ l: Looking) -> NSEvent? {
            if pressed() { return nil }       // something is being dragged, the picture stays under it
            if e.type == .magnify { l.zoom(by: 1 + e.magnification, at: p); return nil }
            if e.type == .smartMagnify { if l.look.zoom == nil { l.pixels(at: p) } else { l.fit() }; return nil }
            let step: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10
            if e.modifierFlags.contains(.command) { l.zoom(by: exp(e.scrollingDeltaY * step * 0.01), at: p); return nil }
            var look = l.look
            guard look.move(CGSize(width: e.scrollingDeltaX * step, height: e.scrollingDeltaY * step), in: room) else { return e }
            if look != l.look { l.look = look }
            return nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }

    func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.looking = looking; v.room = room; return v }
    func updateNSView(_ v: Catcher, context: Context) { v.looking = looking; v.room = room }
}
