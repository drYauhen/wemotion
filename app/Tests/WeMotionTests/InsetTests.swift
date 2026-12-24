import XCTest
@testable import WeMotion

/// Windows over a page (Inset.swift).
@MainActor final class InsetTests: XCTestCase {
    private func doc() -> SceneDoc {
        var s = SceneDoc.blank(); s.props["duration"] = .number(30); s.layers = ["Bar", "Office"].map { .slide($0, duration: 30) }; s.arrange("living_frame")
        s.addVisit(at: 1, [["Bar"]]); s.addVisit(at: 5, [["Office"]]); s.addVisit(at: 12, []); s.addInset(at: 2); return s
    }

    func testAddedToTheVisit() {
        var s = doc(); let l = s.layers[2]
        XCTAssertTrue(l.isInset); XCTAssertEqual(l.shown, ["Office"]); XCTAssertEqual(l.d["visit"], .string("Bar")); XCTAssertEqual(l.d["start"], .number(1)); XCTAssertNil(l.d["duration"])
        XCTAssertEqual(s.starts[2], 2); XCTAssertEqual(s.length(l), 3); XCTAssertEqual(s.layers.filter(s.isPanel).count, 2); XCTAssertEqual(s.role(l), "inset of Office"); XCTAssertEqual(s.showable, [["Bar"], ["Office"]])
        s.setVisitStay(0, 7); XCTAssertEqual(s.length(s.layers[2]), 6)      // it stays until the visit is over
        s.setVisitStart(0, 3); XCTAssertEqual(s.starts[2], 4)               // and moves along with it
        s.tie(2, to: nil); XCTAssertEqual(s.starts[2], 4); XCTAssertNil(s.layers[2].d["visit"])
    }

    func testStaysWhileItIsActive() {
        var s = doc(); XCTAssertEqual(s.length(s.layers[2]), 3)
        s.setVisit(1) { $0["active"] = .string("Inset") }; XCTAssertEqual(s.length(s.layers[2]), 10.9, accuracy: 0.001)      // from 2 until it is small again after 12
        s.setVisit(2) { $0["active"] = .string("Inset") }; XCTAssertEqual(s.length(s.layers[2]), 28)
    }

    func testLeaningDividers() {
        var s = doc(); XCTAssertEqual(s.lean(0), 0); s.setLean(0, 60); XCTAssertEqual(s.props["living_frame"]?.object?["slant"], .array([.number(40)])); s.setLean(0, 0); XCTAssertNil(s.props["living_frame"]?.object?["slant"])
        s.props["living_frame"] = .object(["slant": .number(12)]); s.layers.append(.slide("Yard", duration: 30)); XCTAssertEqual([s.lean(0), s.lean(1)], [12, 12]); s.setLean(1, -5); XCTAssertEqual([s.lean(0), s.lean(1)], [12, -5])
    }

    func testRowsAndNoRoute() {
        var s = doc(); s.layers[1].d["panels"] = .object(["direction": .string("down")]); s.layers[1].d["layers"] = .array(["High", "Low"].map { .object(Layer.slide($0, duration: 30).d) })
        XCTAssertEqual(s.showable, [["Bar"], ["Office", "High"], ["Office", "Low"]])
        var p = SceneDoc.blank(); p.layers = [.slide("A", duration: 9)]; p.addInset(at: 1); XCTAssertEqual(p.starts[1], 1); XCTAssertEqual(p.layers[1].shown, ["A"]); XCTAssertEqual(p.length(p.layers[1]), 3)
    }
}
