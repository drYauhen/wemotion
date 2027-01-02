import XCTest
@testable import WeMotion

final class ArrangeTests: XCTestCase {
    func doc() -> SceneDoc {
        var s = SceneDoc.blank(); s.props["duration"] = nil
        var a = Layer.slide("A", duration: 3), b = Layer.slide("B", duration: 5)
        a.setStart(0); b.setStart(3)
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
        s.layers[3].d["aside"] = .string("over"); XCTAssertEqual(s.layers.filter(s.isPanel).count, 2)
    }

    /// The behaviour is part of the content, the edge belongs to the place.
    func testOpeningPuttingBackAndLinks() {
        var s = SceneDoc.blank(), l = Layer.slide("P", duration: 8, layers: doc().layers)
        l.d["edge"] = .object(["kind": .string("torn")]); l.d["aside"] = .string("over"); s.layers = [l]
        var inside = s.opened(l); XCTAssertNil(inside.props["edge"]); XCTAssertNil(inside.props["aside"])
        inside.arrange("panels"); s.put(inside, into: l.id)
        XCTAssertEqual(s.opened(s.layers[0]).behavior, "panels"); XCTAssertNotNil(s.layers[0].d["edge"])
        let c = s.layers[0].d
        for k in SceneDoc.contentKeys { s.layers[0].d[k] = nil }
        s.layers[0].d["use"] = .string("P"); s.setContent(c, of: 0)
        XCTAssertNil(s.layers[0].d["panels"]); XCTAssertEqual(s.opened(s.layers[0]).behavior, "panels")
        inside = s.opened(s.layers[0]); inside.arrange(""); s.put(inside, into: l.id)
        XCTAssertNil(s.sharedSlides["P"]?.object?["panels"])
    }

    func testRoles() {
        var s = doc(); XCTAssertNil(s.behaviorSummary); XCTAssertTrue(s.layers.allSatisfy { s.role($0) == nil })
        s.arrange("carousel"); XCTAssertEqual(s.behaviorSummary, "Carousel, 2 screens"); XCTAssertEqual(s.layers.map { s.role($0) }, [nil, "screen", "screen"])
        s.layers[2].d["aside"] = .string("over"); XCTAssertEqual(s.behaviorSummary, "Carousel, 1 screen"); XCTAssertEqual(s.role(s.layers[2]), "over the row")
        s.arrange("panels"); s.layers[0].d["aside"] = .string("behind"); s.layers[2].d["aside"] = .string("over")
        XCTAssertEqual(s.layers.map { s.role($0) }, ["behind the frames", "panel", "over the panels"])
    }

    /// Every slide and the project can go back to no behaviour, and nothing is left in the file.
    func testNoBehavior() {
        var c = doc(); c.arrange("panels"); let n = c.layers.filter(c.isPanel).count; XCTAssertEqual(c.behaviorSummary, "Panels, \(n) panels"); XCTAssertFalse(c.hasRoute)
        c.addVisit(at: 1, [[c.layers.first(where: c.isPanel)!.title]]); XCTAssertTrue(c.hasRoute); XCTAssertEqual(c.behaviorSummary, "Panels, \(n) panels, a route"); c.setShare(1, 2)
        var o = c.props["panels"]!.object!; BehaviorFields.looks[1].2(&o); XCTAssertEqual(o["shadow"], .bool(false)); XCTAssertNotNil(o["edge"]); BehaviorFields.looks[0].2(&o); XCTAssertEqual(Set(o.keys), ["route", "widths"])
        var s = doc(); s.arrange("panels"); s.arrange(""); XCTAssertEqual(s.behavior, ""); XCTAssertNil(s.json["panels"]); XCTAssertNil(s.json["carousel"])
        XCTAssertEqual(s.starts, [1: 0, 2: 0])   // both at once: they lie over each other
        var p = SceneDoc.blank(); let l = Layer.slide("S", duration: 8, layers: doc().layers); p.layers = [l]
        for k in ["panels", "carousel", ""] { var i = p.opened(p.layers[0]); i.arrange(k); p.put(i, into: l.id); XCTAssertEqual(p.opened(p.layers[0]).behavior, k) }
        XCTAssertNil(p.layers[0].d["panels"]); XCTAssertNil(p.layers[0].d["carousel"])
    }

    /// Travel guesses how far things are, once; the sky, clips and words stay with the camera.
    func testTravel() {
        var s = SceneDoc.blank(); let of = { (t: String) in Layer(d: ["type": .string(t)]) }; s.layers = [of("svg"), of("svg"), of("image"), of("svg"), of("video"), of("text")]
        s.arrange("travel"); XCTAssertEqual(s.behavior, "travel"); XCTAssertEqual(s.behaviorSummary, "Travel, 3 pass by")
        XCTAssertEqual(s.layers.map { $0.d["passes"]?.object?["distance"]?.double }, [nil, 16, 4.4, 1.2, nil, nil]); XCTAssertEqual(s.role(s.layers[3]), "1.2 away"); XCTAssertNil(s.role(s.layers[4]))
        s.layers[1].d["passes"] = nil; s.arrange("carousel"); XCTAssertNil(s.props["travel"]); s.arrange("travel"); XCTAssertNil(s.layers[1].d["passes"])      // what was set stays
        let steps: [JSONValue] = [.object(["at": .number(4), "go": .number(0)]), .object(["at": .number(7)])]; XCTAssertEqual([1, 4, 6.9, 8].map { BehaviorFields.pace(steps, at: $0) }, [1, 0, 0, 1])
    }

    /// Whether a layer takes part is one setting: it stays when the behaviour changes.
    func testAsideStaysWithAnotherBehaviour() {
        var s = SceneDoc(json: ["duration": .number(6)]); s.layers = [.slide("One", duration: 3, layers: []), .slide("Two", duration: 3, layers: []), .slide("Ball", duration: 3, layers: [])]
        s.arrange("panels"); s.layers[2].d["aside"] = .string("behind"); XCTAssertEqual(s.role(s.layers[2]), "behind the frames"); XCTAssertEqual(s.behaviorSummary, "Panels, 2 panels")
        s.arrange("carousel"); XCTAssertEqual(s.role(s.layers[2]), "over the row"); XCTAssertEqual(s.behaviorSummary, "Carousel, 2 screens")
        s.arrange("relay"); XCTAssertEqual(s.role(s.layers[2]), "just there")
    }
}
