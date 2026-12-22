import XCTest
@testable import WeMotion

final class ArrangeTests: XCTestCase {
    func doc() -> SceneDoc {
        var s = SceneDoc.blank(); s.props["duration"] = nil
        var a = Layer.slide("A", duration: 3), b = Layer.slide("B", duration: 5)
        a.setStart(0); b.d["gap"] = .number(0)
        s.layers = [Layer(d: ["type": .string("shape")]), a, b]
        return s
    }

    func testPanelsAreThereAllAtOnceAndACarouselInARow() {
        var s = doc(); s.arrange("panels")
        XCTAssertEqual(s.behavior, "panels"); XCTAssertEqual(s.duration, 8)
        XCTAssertEqual(s.starts, [1: 0, 2: 0]); XCTAssertEqual(s.layers[1].slideDuration, 8)
        s.arrange("carousel"); XCTAssertNil(s.props["panels"])
        XCTAssertEqual(s.starts, [1: 0, 2: 4]); XCTAssertEqual(s.duration, 8)
        var r = doc(); let before = r.layers.map(\.d); r.arrange("carousel")   // they stood in a row already
        XCTAssertEqual(r.layers.map(\.d), before)
        r.arrange(""); XCTAssertEqual(r.json, doc().json)
    }

    func testAddingPanelsAndShares() {
        var s = doc(); s.arrange("panels"); s.addPanels([.slide("C", duration: 1)])
        XCTAssertEqual(s.layers.map(\.title).last, "C"); XCTAssertEqual(s.layers[3].slideDuration, 8)
        XCTAssertEqual(s.layers[3].d["size"], .array([.number(605), .number(1028)]))   // (1920 - 2 * 26 - 2 * 26) / 3
        s.setShare(1, 2); XCTAssertEqual(s.props["panels"]?.object?["widths"], .array([.number(1), .number(2), .number(1)]))
        s.setShare(1, 1); XCTAssertNil(s.props["panels"]?.object?["widths"])
        s.layers[3].d["in_panels"] = .string("over"); XCTAssertEqual(s.layers.filter(s.isPanel).count, 2)
    }

    /// The behaviour is part of the content, the frame belongs to the place.
    func testOpeningPuttingBackAndLinks() {
        var s = SceneDoc.blank(), l = Layer.slide("P", duration: 8, layers: doc().layers)
        l.d["frame"] = .object(["kind": .string("torn")]); l.d["in_panels"] = .string("over"); s.layers = [l]
        var inside = s.opened(l); XCTAssertNil(inside.props["frame"]); XCTAssertNil(inside.props["in_panels"])
        inside.arrange("panels"); s.put(inside, into: l.id)
        XCTAssertEqual(s.opened(s.layers[0]).behavior, "panels"); XCTAssertNotNil(s.layers[0].d["frame"])
        let c = s.layers[0].d
        for k in SceneDoc.contentKeys { s.layers[0].d[k] = nil }
        s.layers[0].d["use"] = .string("P"); s.setContent(c, of: 0)
        XCTAssertNil(s.layers[0].d["panels"]); XCTAssertEqual(s.opened(s.layers[0]).behavior, "panels")
        inside = s.opened(s.layers[0]); inside.arrange(""); s.put(inside, into: l.id)
        XCTAssertNil(s.sharedSlides["P"]?.object?["panels"])
    }
}
