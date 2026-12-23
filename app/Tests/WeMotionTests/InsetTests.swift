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

    func testRowsAndNoRoute() {
        var s = doc(); s.layers[1].d["panels"] = .object(["direction": .string("down")]); s.layers[1].d["layers"] = .array(["High", "Low"].map { .object(Layer.slide($0, duration: 30).d) })
        XCTAssertEqual(s.showable, [["Bar"], ["Office", "High"], ["Office", "Low"]])
        var p = SceneDoc.blank(); p.layers = [.slide("A", duration: 9)]; p.addInset(at: 1); XCTAssertEqual(p.starts[1], 1); XCTAssertEqual(p.layers[1].shown, ["A"]); XCTAssertEqual(p.length(p.layers[1]), 3)
    }
}
