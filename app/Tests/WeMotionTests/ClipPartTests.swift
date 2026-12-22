import XCTest
@testable import WeMotion

final class ClipPartTests: XCTestCase {
    private let r = CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.8)

    func testStoredAndRead() {
        XCTAssertEqual(ClipPart.rect(ClipPart.value(r)), r)
        XCTAssertNil(ClipPart.rect(nil)); XCTAssertNil(ClipPart.rect(.array([.number(1)])))
    }

    func testTheFrameStaysInTheClip() {
        let m = ClipPart.moved(r, 5, -5)
        XCTAssertEqual(m.maxX, 1, accuracy: 1e-9); XCTAssertEqual(m.minY, 0); XCTAssertEqual(m.width, r.width)
        let c = ClipPart.corner(r, 1, 1, at: CGPoint(x: 9, y: 9))
        XCTAssertEqual(c.maxX, 1, accuracy: 1e-9); XCTAssertEqual(c.maxY, 1, accuracy: 1e-9); XCTAssertEqual(c.minX, r.minX, accuracy: 1e-9)
        let small = ClipPart.corner(r, 0, 0, at: CGPoint(x: 0.9, y: 0.95))
        XCTAssertEqual(small.width, ClipPart.least, accuracy: 1e-9); XCTAssertEqual(small.maxX, r.maxX, accuracy: 1e-9)
    }

    func testTrimmedIsTheSameFigureAndANeighbourIsNot() {
        XCTAssertTrue(ClipPart.sameFigure(r, r.insetBy(dx: 0.02, dy: 0.02)))
        XCTAssertFalse(ClipPart.sameFigure(r, r.offsetBy(dx: 0.3, dy: 0)))
        XCTAssertFalse(ClipPart.sameFigure(nil, r)); XCTAssertTrue(ClipPart.sameFigure(nil, nil))
    }
}
