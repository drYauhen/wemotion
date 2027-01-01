import XCTest
import SwiftUI
@testable import WeMotion

/// The mouse on the strip of the marks. SwiftUI hears it only in a window with the keyboard, so for some seconds this takes it from the person at the computer: only when asked for.
@MainActor
final class MouseTests: XCTestCase {
    func testAMarkIsTakenAlongItsStrip() async throws {
        guard ProcessInfo.processInfo.environment["WEMOTION_TEST_MOUSE"] != nil else { throw XCTSkip("takes the keyboard for some seconds") }
        NSApplication.shared.setActivationPolicy(.accessory); NSApp.finishLaunching()
        let m = AppModel(); for _ in 0..<100 where m.screen != .library || m.waiting != nil { try await Task.sleep(nanoseconds: 50_000_000) }
        var s = SceneDoc.blank(); s.props["duration"] = .number(60); s.layers = [.slide("A", duration: 60)]; s.quickMarks = [QuickMark(n: 1, t: 10), QuickMark(n: 2, t: 30)]
        m.loadDoc(s); m.films[[]] = Film(url: URL(fileURLWithPath: "/tmp/none.mp4"), scene: m.videoKey, range: nil, percent: 50); m.mode = .video
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 100), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        defer { w.close() }
        let open = NotePopoverTry()
        w.contentView = NSHostingView(rootView: ZStack { WatchBar(width: 600).environmentObject(m); NoteOverFlag(open: open) }.frame(width: 700, height: 100))
        w.alphaValue = 0.02; w.orderFrontRegardless(); w.makeKey(); pump(0.5)

        func pump(_ t: Double) { let end = Date().addingTimeInterval(t); while let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
        func mouse(_ k: NSEvent.EventType, _ x: Double, _ y: Double) {
            NSApp.postEvent(NSEvent.mouseEvent(with: k, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); pump(0.03)
        }
        func drag(_ x: Double, _ y: Double) { mouse(.leftMouseDown, x, y); for i in 1...6 { mouse(.leftMouseDragged, x + Double(i) * 10, y) }; mouse(.leftMouseUp, x + 60, y); pump(0.1) }
        func flag() -> Double { 50 + 600 * m.scene.quickMarks[1].t / 60 + 8 }

        drag(flag(), 34); XCTAssertEqual(m.scene.quickMarks.map(\.t), [10, 30]); XCTAssertEqual(m.time, 36.8, accuracy: 0.1)      // the bar goes there and takes no mark along
        drag(flag(), 58); XCTAssertEqual(m.scene.quickMarks.map(\.t), [10, 36]); XCTAssertEqual(m.time, 36)
        open.on = true; pump(0.1); try await Task.sleep(nanoseconds: 500_000_000); pump(0.2); XCTAssertTrue(NSApp.windows.contains { $0.isVisible && $0 !== w })
        drag(flag(), 58); XCTAssertEqual(m.scene.quickMarks.map(\.t), [10, 42], "a window of a comment that is open does not take the press")
        open.on = false; pump(0.1); try await Task.sleep(nanoseconds: 500_000_000); pump(0.2); XCTAssertFalse(NSApp.windows.contains { $0.isVisible && $0 !== w })
    }
}

private final class NotePopoverTry: ObservableObject { @Published var on = false }
private struct NoteOverFlag: View {
    @ObservedObject var open: NotePopoverTry
    var body: some View { NotePopover(open: $open.on, held: false) { Text("Comment").padding() }.frame(width: 20, height: 16).allowsHitTesting(false) }
}
