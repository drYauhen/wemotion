import XCTest
@testable import WeMotion

/// A slide that was trimmed outside shows all of itself inside (Whole.swift).
@MainActor
final class WholeTests: XCTestCase {
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
    }
    private func thing(_ n: String, _ a: Double, _ long: Double?, _ more: Dict = [:]) -> Layer {
        var d: Dict = ["type": .string("image"), "name": .string(n), "start": .number(a)]; d["duration"] = long.map { .number($0) }
        return Layer(d: d.merging(more) { $1 })
    }
    /// Three things of 10 s in a slide at 5, 5 s trimmed off its beginning and 8 off its end.
    private func trimmed(_ more: [Layer] = []) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(60)
        var l = Layer.slide("S", duration: 30, layers: [thing("A", 0, 10), thing("B", 10, 10), thing("C", 20, 10)] + more); l.setStart(5); s.layers = [l]
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false
        m.dragPiece(l.id, .trimStart, by: 5, from: m.scene, snap: 0); m.dragPiece(l.id, .trimEnd, by: -8, from: m.scene, snap: 0)
        return m
    }
    private func id(_ m: AppModel, _ n: String) -> Layer.ID { m.scene.layers.first { $0.title == n }!.id }

    func testAllOfItIsThere() {
        let m = trimmed(), before = m.project
        XCTAssertEqual(m.contentEnd, 60); XCTAssertEqual(m.timelineLength, 69)
        m.openSlide(id(m, "S"))
        XCTAssertEqual(m.seenPart, 5...22); XCTAssertEqual(m.zoneEnd, 30); XCTAssertEqual(m.timelineLength, 34.5)
        m.zoomTimeline(3); m.scrollTimeline(to: 99); XCTAssertEqual(m.timelineScroll, 23, accuracy: 0.001)
        m.closeSlides(to: 0); XCTAssertEqual(m.project, before)
    }
    func testChangesInTheDarkLeaveTheSlideAsLongAsItIs() {
        let m = trimmed(); m.openSlide(id(m, "S")); let o = m.scene
        m.heldLength = m.timelineLength; m.dragPiece(id(m, "C"), .move, by: 10, from: o, snap: 0)
        XCTAssertEqual(m.timelineLength, 34.5)      // not while it is dragged
        m.heldLength = nil; XCTAssertEqual(m.timelineLength, 46); XCTAssertEqual(m.zoneEnd, 30); XCTAssertEqual(m.seenPart, 5...22)
        let new = m.standing(thing("D", 0, nil, ["start": .null]), at: 25); XCTAssertEqual(new.d["start"], .number(25)); XCTAssertEqual(new.d["duration"], .number(5))
        m.closeSlides(to: 0); XCTAssertEqual(m.scene.span(0), 10...27); XCTAssertEqual(m.scene.layers[0].slideFrom, 5)
    }
    func testDrawnToItsEnd() {
        let m = trimmed([thing("Ground", 0, nil), thing("Leaves", 2, nil, ["out": .object(["preset": .string("fade")])])]); m.openSlide(id(m, "S"))
        let w = SceneDoc(json: m.wholeJSON); XCTAssertEqual(w.duration, 30)
        XCTAssertNil(w.layers[3].d["duration"]); XCTAssertEqual(w.layers[4].d["duration"], .number(20))      // it leaves where it leaves outside
        XCTAssertEqual(SceneDoc(json: m.activeJSON).duration, 22)
    }
    func testNothingIsDarkInAWholeSlide() {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(20); s.layers = [.slide("S", duration: 6, layers: [thing("A", 0, 6), thing("B", 0, nil)])]
        m.loadDoc(s); m.openSlide(id(m, "S")); XCTAssertEqual(m.seenPart, 0...6); XCTAssertEqual(m.zoneEnd, 6); XCTAssertEqual(m.timelineLength, 8); XCTAssertEqual(m.wholeJSON, m.activeJSON)
    }
}
