import XCTest
@testable import WeMotion

/// The route of a Living Frame (Route.swift).
@MainActor final class RouteTests: XCTestCase {
    private func doc() -> SceneDoc {
        var s = SceneDoc.blank(); s.props["duration"] = .number(30); s.layers = ["Bar", "Office"].map { .slide($0, duration: 30) }; s.arrange("living_frame")
        s.addVisit(at: 1, [["Bar"]]); s.addVisit(at: 5, [["Office"]]); s.addVisit(at: 8, [["Bar"]]); s.addVisit(at: 12, [])
        s.layers.append(Layer(d: ["type": .string("text"), "text": .string("Hi"), "in": .object(["delay": .number(9)]), "out": .object(["at": .number(11)]), "bubble": .object([:])]))
        return s
    }
    private func starts(_ s: SceneDoc) -> [Double] { s.route!.visits.indices.map(s.route!.start) }
    private func comes(_ s: SceneDoc) -> Double { s.zero(s.layers[2]) + (s.layers[2].d["start"]?.double ?? 0) + s.layers[2].d["in"]!.object!["delay"]!.double! }

    func testTimes() {
        var s = doc(); XCTAssertEqual(starts(s), [1, 5, 8, 12]); XCTAssertEqual(s.route!.visits.compactMap { $0["at"] }.count, 1); XCTAssertEqual(s.route!.index(at: 8.5), 2); XCTAssertNil(s.route!.index(at: 0.5))
        s.setVisitStay(0, 6); XCTAssertEqual(starts(s), [1, 7, 10, 14])
        s.setVisitStart(1, 6); XCTAssertEqual(starts(s), [1, 6, 9, 13]); s.removeVisit(1); XCTAssertEqual(starts(s), [1, 9, 13]); s.removeVisit(0); XCTAssertEqual(starts(s), [9, 13])
        s.addVisit(at: 3, [["Bar"], ["Office"]]); XCTAssertEqual(starts(s), [3, 9, 13]); XCTAssertEqual(s.route!.title(0), "Bar + Office")
    }

    func testBubbleOfAVisit() {
        var s = doc(); s.tie(2, to: 2); XCTAssertEqual(s.layers[2].d["visit"], .string("Bar 2")); XCTAssertEqual(comes(s), 9); XCTAssertEqual(s.layers[2].d["in"]?.object?["delay"], .number(1)); XCTAssertEqual(s.layers[2].d["out"]?.object?["at"], .number(3))
        XCTAssertEqual(s.visitSpan(s.layers[2].d), 8...12)
        s.setVisitStay(0, 6); XCTAssertEqual(comes(s), 11)                                            // it moves along
        s.setVisit(2) { $0["name"] = .string("The answer") }; XCTAssertEqual(s.layers[2].d["visit"], .string("The answer"))
        s.removeVisit(0); XCTAssertEqual(comes(s), 11); s.removeVisit(1); XCTAssertNil(s.layers[2].d["visit"]); XCTAssertEqual(comes(s), 11)
        s = doc(); s.tie(2, to: 0); XCTAssertEqual(s.layers[2].d["visit"], .string("Bar")); s.setVisit(0) { $0["active"] = .string("Office") }; XCTAssertEqual(s.route!.index(of: s.layers[2].d["visit"]!.string!), 0)
        s.tie(2, to: nil); XCTAssertNil(s.layers[2].d["visit"]); XCTAssertEqual(comes(s), 9)
    }

    func testAVisitThatStands() {
        var v: Dict = ["active": .string("Bar"), "states": .object(["active": .object(["view": .string("thick")])])]; let was = v
        Route.stand(&v, true); XCTAssertTrue(Route.stands(v)); XCTAssertEqual(v["states"]?.object?["active"]?.object?["view"], .string("thick")); Route.stand(&v, false); XCTAssertEqual(v, was)
        v = [:]; Route.stand(&v, true); Route.stand(&v, false); XCTAssertNil(v["states"])
    }

    func testSets() {
        var o: Dict = [:]; RouteFields.sets[1].2(&o); XCTAssertEqual(o["states"]?.object?["inactive"]?.object?["plays"], .bool(true)); XCTAssertEqual(o["camera"]?.object?["follow"], .bool(false))
        RouteFields.sets[0].2(&o); XCTAssertNil(o["states"]); XCTAssertNil(o["camera"]?.object?["follow"])
    }
}
