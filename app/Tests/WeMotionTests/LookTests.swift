import XCTest
import SwiftUI
@testable import WeMotion

final class LookTests: XCTestCase {
    let room = Look.Room(pane: CGSize(width: 840, height: 640), canvas: CGSize(width: 1920, height: 1080), margin: 20, pixel: 2)

    /// The point of the picture (0...1) that is seen at `p`.
    func under(_ p: CGPoint, _ l: Look, _ r: Look.Room) -> CGPoint { let f = l.frame(in: r); return CGPoint(x: (p.x - f.minX) / f.width, y: (p.y - f.minY) / f.height) }

    func testFitAndPixels() {
        var l = Look(), f = l.frame(in: room)
        XCTAssertEqual(f.width, 800, accuracy: 0.01); XCTAssertEqual(f.midX, 420, accuracy: 0.5); XCTAssertEqual(f.midY, 320, accuracy: 0.5)
        l.set(1, in: room); f = l.frame(in: room)
        XCTAssertEqual(f.width, 960); XCTAssertEqual(f.height, 540)      // 1920 pixels of a Retina screen
        l.set(nil, in: room); XCTAssertEqual(l, Look())
    }

    func testZoomKeepsWhatIsUnderThePointer() {
        var l = Look(); l.set(3, in: room)
        let p = CGPoint(x: 300, y: 400), was = under(p, l, room)
        for _ in 0..<5 { l.zoom(by: 1.1, at: p, in: room) }
        let now = under(p, l, room)
        XCTAssertEqual(was.x, now.x, accuracy: 0.002); XCTAssertEqual(was.y, now.y, accuracy: 0.002)
    }

    func testLimits() {
        var l = Look()
        l.zoom(by: 0.5, in: room); XCTAssertEqual(l, Look())                                    // Fit is the end
        for _ in 0..<50 { l.zoom(by: 1.3, in: room) }; XCTAssertEqual(l.zoom(in: room), room.closest)
        XCTAssertTrue(l.move(CGSize(width: 99999, height: 99999), in: room)); var f = l.frame(in: room)
        XCTAssertEqual(f.minX, 20); XCTAssertEqual(f.minY, 20)                                  // never lost past the edge
        l.move(CGSize(width: -10, height: 0), in: room); XCTAssertEqual(l.frame(in: room).minX, 10, accuracy: 0.5)    // and back at once
        l.move(CGSize(width: -99999, height: -99999), in: room); f = l.frame(in: room)
        XCTAssertEqual(f.maxX, 820, accuracy: 0.5); XCTAssertEqual(f.maxY, 620, accuracy: 0.5)
        for _ in 0..<50 { l.zoom(by: 0.8, in: room) }; XCTAssertEqual(l, Look())
        XCTAssertFalse(l.move(CGSize(width: 5, height: 5), in: room))
    }

    func testPixelsInALargeWindow() {
        var r = room; r.pane = CGSize(width: 1500, height: 900); var l = Look(); l.set(1, in: r)
        XCTAssertEqual(l.frame(in: r).width, 960)                                               // smaller than Fit, but really 1:1
        l.zoom(by: 0.5, in: r); XCTAssertEqual(l.zoom, 1)
        l.zoom(by: 1.05, in: r); XCTAssertEqual(l, Look())
    }

    func testAWiderWindow() {
        var l = Look(); l.set(1.2, in: room); var r = room; r.pane = CGSize(width: 2000, height: 1200)
        XCTAssertEqual(l.zoom(in: r), r.fit)                                                    // an enlarged picture is never smaller than Fit
    }
}
