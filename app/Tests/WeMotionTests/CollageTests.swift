import XCTest
@testable import WeMotion

final class CollageTests: XCTestCase {
    func testChoosingAndTakingAway() {
        var l = Layer.slide("Collage", duration: 8, layers: [Layer(d: ["type": .string("shape")])])
        let before = l.d
        CollageMotion.set(&l.d, "in", "one_by_one"); CollageMotion.set(&l.d, "out", "burst")
        XCTAssertEqual(CollageMotion.name(l.d, "in"), "one_by_one"); XCTAssertEqual(CollageMotion.name(l.d, "middle"), "")
        CollageMotion.set(&l.d, "in", ""); XCTAssertEqual(l.d["collage"], .object(["out": .object(["preset": .string("burst")])]))
        CollageMotion.set(&l.d, "out", ""); XCTAssertEqual(l.d["collage"], .object([:]))   // still a collage, one without motion
        l.d["collage"] = nil; XCTAssertEqual(l.d, before)
    }

    func testTheMotionStaysWithThePlace() {
        var s = SceneDoc.blank()
        var l = Layer.slide("Collage", duration: 8, layers: [Layer(d: ["type": .string("shape"), "in_collage": .string("last")])])
        CollageMotion.set(&l.d, "in", "jump_and_fill"); l.d["seed"] = .number(4)
        s.layers = [l]
        let inside = s.opened(l)
        XCTAssertNil(inside.props["collage"]); XCTAssertEqual(inside.layers[0].d["in_collage"], .string("last"))
        s.put(inside, into: l.id)
        XCTAssertEqual(CollageMotion.name(s.layers[0].d, "in"), "jump_and_fill"); XCTAssertEqual(s.layers[0].d["seed"], .number(4))
    }

    func testCatalog() {
        let motion: Dict = ["name": .string("one_by_one"), "doc": .string("x"), "params": .object(["pace": .string("auto")]),
                            "schema": .object(["pace": .object(["choices": .array([.string("auto"), .string("beat")])])])]
        let c = Catalog(json: ["collage": .object(["in": .array([.object(motion)])])])
        XCTAssertEqual(c.collage["in"].first?.choices["pace"], ["auto", "beat"]); XCTAssertTrue(c.collage["out"].isEmpty)
    }
}
