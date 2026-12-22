import XCTest
@testable import WeMotion

final class FiguresTests: XCTestCase {
    private func w(_ x: Double) -> JSONValue { .array([.number(x), .number(0), .number(0.2), .number(1)]) }

    func testOnlyImagesWithWholeWindowsAreSheets() {
        XCTAssertEqual(FigureSheet.windows(["type": .string("image"), "figures": .array([w(0.1), .array([.number(1)])])]), [w(0.1)])
        XCTAssertTrue(FigureSheet.windows(["type": .string("image")]).isEmpty)
        XCTAssertTrue(FigureSheet.windows(["type": .string("video"), "figures": .array([w(0.1)])]).isEmpty)
    }

    func testOrder() throws {
        let f = [w(0), w(1), w(2)]
        let e = try XCTUnwrap(FigureSheet.edited(f, 2, .earlier)); XCTAssertEqual(e.list, [w(0), w(2), w(1)]); XCTAssertEqual(e.at, 1)
        let l = try XCTUnwrap(FigureSheet.edited(f, 0, .later)); XCTAssertEqual(l.list, [w(1), w(0), w(2)]); XCTAssertEqual(l.at, 1)
        let a = try XCTUnwrap(FigureSheet.edited(f, 0, .again)); XCTAssertEqual(a.list, f + [w(0)]); XCTAssertEqual(a.at, 3)
        XCTAssertEqual(FigureSheet.edited(f, 1, .remove)?.list, [w(0), w(2)])
        XCTAssertNil(FigureSheet.edited(f, 0, .earlier)); XCTAssertNil(FigureSheet.edited(f, 2, .later))
        XCTAssertNil(FigureSheet.edited([w(0)], 0, .remove)); XCTAssertNil(FigureSheet.edited(f, 9, .again))
    }
}
