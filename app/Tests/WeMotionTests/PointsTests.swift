import XCTest
@testable import WeMotion

final class PointsTests: XCTestCase {
    private func n(_ v: Double...) -> JSONValue { .array(v.map { .number($0) }) }

    func testOnePlaceForAll() {
        let v = FigurePoints.put(nil, CGPoint(x: 0.12345, y: 0.5), nil, of: [])
        XCTAssertEqual(v, n(0.1235, 0.5)); XCTAssertEqual(FigurePoints.place(v, nil), CGPoint(x: 0.1235, y: 0.5))
        XCTAssertNil(FigurePoints.place(.array([]), nil)); XCTAssertNil(FigurePoints.place(nil, .number(1)))
    }

    func testAPlaceInEveryPose() {
        let poses: [JSONValue] = [.number(1.26), .number(2.5), .number(4)]
        var v = FigurePoints.put(n(0.2, 0.2), CGPoint(x: 0.7, y: 0.1), poses[1], of: poses)      // the others keep what they had
        XCTAssertEqual(poses.map { FigurePoints.place(v, $0)?.x }, [0.2, 0.7, 0.2])
        v = FigurePoints.put(v, CGPoint(x: 0.9, y: 0.1), .number(2.5004), of: poses); XCTAssertEqual(v.array?.count, 3); XCTAssertEqual(FigurePoints.place(v, poses[1])?.x, 0.9)
        let a = n(0, 0, 0.2, 1), b = n(0.5, 0, 0.2, 1), w = FigurePoints.put(nil, CGPoint(x: 0.1, y: 0.3), a, of: [a, b])
        XCTAssertNotNil(FigurePoints.place(w, a)); XCTAssertNil(FigurePoints.place(w, b))
    }

    func testRename() {
        var d: Dict = ["points": .object(["hand": n(0.1, 0.2)]), "effects": .array([.object(["effect": .string("sparks"), "from": .string("hand"), "color": .string("hand")])])]
        FigurePoints.rename(&d, "hand", to: "palm") { $0 == "sparks" ? ["from"] : [] }
        XCTAssertEqual(FigurePoints.names(d), ["palm"]); XCTAssertEqual(d["effects"]?.array?[0].object?["from"], .string("palm")); XCTAssertEqual(d["effects"]?.array?[0].object?["color"], .string("hand"))
        FigurePoints.rename(&d, "palm", to: nil) { _ in [] }; XCTAssertNil(d["points"])
    }

    @MainActor func testLanding() {
        MomentsTests.vocabulary()
        XCTAssertEqual(Moments.list(["in", "out", "land", "beat"], chosen: "land"), ["change", "in", "out", "land", "beat", "at", "always"])
        XCTAssertFalse(Moments.list(["in"], chosen: "in").contains("land"))
        XCTAssertNotNil(Moments.missing(["when": .string("land")], usual: "change", ["in"])); XCTAssertNil(Moments.missing(["when": .string("land")], usual: "change", ["in", "land"]))
    }
}
