import XCTest
@testable import WeMotion

final class ShapesTests: XCTestCase {
    func testChoice() {
        var d: Dict = [:]
        XCTAssertEqual(ShapeChoice.names(d), ["star"])
        ShapeChoice.toggle(&d, "star"); XCTAssertEqual(ShapeChoice.names(d), ["star"], "one always stays")
        ShapeChoice.toggle(&d, "shark"); ShapeChoice.toggle(&d, "star"); XCTAssertEqual(d["figures"], .array([.string("shark")]))
        ShapeChoice.add(&d, ["turtle", "shark"]); XCTAssertEqual(ShapeChoice.names(d), ["shark", "turtle"])
        XCTAssertEqual(ShapeChoice.names(["figures": .string("heart")]), ["heart"])
    }

    func testShuffle() {
        var d: Dict = [:]
        ShapeChoice.shuffle(&d); XCTAssertEqual(d["seed"]?.double, 2)
        d["seed"] = .number(9999); ShapeChoice.shuffle(&d); XCTAssertEqual(d["seed"]?.double, 1)
    }

    func testOutline() {
        let s = ShapeInfo.parse([["name": "box", "path": "/x/box.svg", "own": true, "outlines": [[0, 0, 1, 0, 1, 1, 0, 1]]]])
        XCTAssertEqual(s.first?.own, true)
        XCTAssertEqual(FigureOutline(outlines: s[0].outlines).path(in: CGRect(x: 0, y: 0, width: 40, height: 20)).boundingRect, CGRect(x: 10, y: 0, width: 20, height: 20))
    }
}
