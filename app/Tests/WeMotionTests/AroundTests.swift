import XCTest
@testable import WeMotion

final class AroundTests: XCTestCase {
    func testAroundAndScrollReplaceEachOther() {
        var d: Dict = ["type": .string("lyrics")]
        let before = d
        LineStyle.setSection(&d, "chorus", "jump"); LineStyle.setSection(&d, "chorus", "around")
        XCTAssertEqual(d["sections"]?.object?["chorus"], .object(["around": .bool(true)]))
        XCTAssertEqual(LineStyle.section(d, "chorus"), "around"); XCTAssertNil(LineStyle.line(d, "L7"))
        XCTAssertTrue(LineStyle.usesAround(d)); XCTAssertFalse(LineStyle.usesScroll(d))
        LineStyle.setLine(&d, "L7", "off"); XCTAssertEqual(LineStyle.line(d, "L7"), "off")
        LineStyle.setLine(&d, "L7", "around"); LineStyle.setBreak(&d, "L7", "L7.W3")
        XCTAssertEqual(d["lines"]?.object?["L7"], .object(["around": .bool(true), "break": .string("L7.W3")]))
        LineStyle.setBreak(&d, "L7", nil); LineStyle.setLine(&d, "L7", nil); LineStyle.setSection(&d, "chorus", "off")
        XCTAssertEqual(d, before)     // back to plates leaves nothing behind
    }

    func testFigureNames() {
        var s = SceneDoc.blank()
        let img: Dict = ["type": .string("image"), "src": .string("assets/Gold.png"), "outline": .object([:])]
        s.layers = [Layer(d: ["type": .string("image"), "src": .string("assets/paper.jpg")]), Layer(d: img), Layer(d: img), Layer(d: ["type": .string("lyrics")])]
        XCTAssertEqual(s.likelyFigure, s.layers[2].id); XCTAssertEqual(s.figureLayers.count, 3)
        XCTAssertEqual(s.figureName(s.layers[1].id), "Gold"); XCTAssertEqual(s.figureName(s.layers[1].id), "Gold")
        XCTAssertEqual(s.figureName(s.layers[2].id), "Gold 2")
        XCTAssertNil(s.layers[0].d["name"])
    }
}
