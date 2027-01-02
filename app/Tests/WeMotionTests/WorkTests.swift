import XCTest
@testable import WeMotion

/// The wheel that says something goes on inside (Work.swift), and how long the bar under the picture is.
@MainActor
final class WorkTests: XCTestCase {
    private func pause(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    func testOnlyWhatTakesLongIsSaid() async throws {
        let w = Work(); w.end(w.begin(.other)); try await pause(0.7); XCTAssertEqual(w.shown, [])
        let sound = w.begin(.sound), clips = w.begin(.clips); try await pause(0.1); XCTAssertEqual(w.shown, [])
        try await pause(0.7); XCTAssertEqual(w.shown, [.clips, .sound])
        w.end(clips); try await pause(0.2); XCTAssertEqual(w.shown, [.clips, .sound])      // no flicker
        try await pause(0.8); XCTAssertEqual(w.shown, [.sound])
        w.end(sound); try await pause(1); XCTAssertEqual(w.shown, [])
        let again = w.begin(.render); try await pause(0.7); XCTAssertEqual(w.shown, [.render]); w.end(again)
    }

    func testARenderAndAPreviewVideoCount() async throws {
        let m = AppModel(); defer { m.server.stop(); m.helper.stop() }
        m.videoRendering = true; m.renderRun = RenderRun(project: "P", by: nil, folder: m.root, what: ""); try await pause(0.8)
        XCTAssertTrue(m.work.shown.contains(.video)); XCTAssertTrue(m.work.shown.contains(.render))
        m.videoRendering = false; m.renderRun?.state = .done; try await pause(1)
        XCTAssertFalse(m.work.shown.contains(.video)); XCTAssertFalse(m.work.shown.contains(.render))
    }

    /// The bar ends where the video ends; the timeline goes on after it.
    func testTheBarIsAsLongAsTheVideo() {
        let m = AppModel(); defer { m.server.stop(); m.helper.stop() }
        var s = SceneDoc.blank(); s.layers = [.slide("A", duration: 4), .slide("Aside", duration: 4)]; s.layers[1].setStart(20); s.props["duration"] = .number(20)
        m.loadDoc(s); m.screen = .editor
        for mode in [AppModel.Mode.edit, .animate] { m.mode = mode; XCTAssertEqual(m.barSpan, 0...20); XCTAssertGreaterThan(m.timelineLength, 24) }
        m.time = 21; XCTAssertEqual(m.time, 21); XCTAssertEqual(m.barSpan, 0...20)      // the playhead may stand in what is kept aside
        m.heldZone = 12; XCTAssertEqual(m.barSpan, 0...12); m.heldZone = nil            // it follows the flag while that is dragged
        m.previewRange = 2...5; XCTAssertEqual(m.barSpan, 0...20)
    }
}
