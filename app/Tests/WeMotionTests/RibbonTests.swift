import XCTest
@testable import WeMotion

final class RibbonTests: XCTestCase {
    override func tearDown() { Roles.now = Roles.usual }

    func testRoles() {
        Roles.now = Roles.usual.merging(["main": "#FF0000"]) { $1 }
        XCTAssertEqual(Roles.hex("main"), "#FF0000"); XCTAssertEqual(Roles.hex("cool"), "#2C8C8A"); XCTAssertEqual(Roles.hex("#123456"), "#123456")
        XCTAssertEqual(Bands.parse("main none mian #EB5"), ["main", "none", "#EB5"])
    }

    /// The colors of a slide go before those around it, and belong to what is in it.
    func testColorsOfASlide() {
        let inner: Dict = ["type": .string("slide"), "start": .number(0), "duration": .number(2), "layers": .array([]), "colors": .object(["main": .string("#00FF00")])]
        let s = SceneDoc(json: ["width": .number(100), "height": .number(100), "duration": .number(2), "colors": .object(["main": .string("#FF0000")]), "layers": .array([.object(inner)])])
        XCTAssertEqual(s.opened(s.layers[0]).props["colors"], .object(["main": .string("#00FF00")]))
        var t = s, o = s.opened(s.layers[0]); o.props["colors"] = .object(["main": .string("#0000FF")]); t.put(o, into: s.layers[0].id)
        XCTAssertEqual(t.layers[0].d["colors"], .object(["main": .string("#0000FF")])); XCTAssertEqual(t.props["colors"], s.props["colors"])
        XCTAssertNil(s.alone(s.layers[0]).props["colors"], "a template takes the colors of the project it comes to")
    }

    func testPoints() {
        let p = RibbonLine.first(1000, 500); XCTAssertEqual(RibbonLine.points(["points": RibbonLine.json(p)]), p); XCTAssertLessThan(p[0].x, 0); XCTAssertGreaterThan(p.last!.x, 1000)
        XCTAssertEqual(RibbonLine.shift([:], 100, 100), .zero); XCTAssertEqual(RibbonLine.shift(["position": .array([.number(60), .number(40)])], 100, 100), CGSize(width: 10, height: -10))
    }

    /// The settings come from the engine in its order.
    func testCatalog() {
        let c = Catalog(json: ["fields": .object(["ribbon": .array([.object(["key": .string("width"), "default": .number(200)]), .object(["key": .string("colors"), "default": .string("main"), "kind": .string("colors")])])]),
                               "color_sets": .array([.object(["name": .string("sea"), "colors": .object(["main": .string("#1F7FA8")])])])])
        XCTAssertEqual(c.ribbon.map(\.key), ["width", "colors"]); XCTAssertEqual(c.colorSets.first?.name, "sea"); XCTAssertTrue(c.stripes.isEmpty)
    }

    /// What the + menu puts down fits the frame, also a tall one.
    func testReadyOnes() {
        let w = BandPieces.wheel(1080, 1920), e = w["edge"]?.object?["params"]?.object
        XCTAssertEqual(w["size"], .array([.number(648), .number(648)])); XCTAssertLessThanOrEqual(e?["width"]?.double ?? 1e9, 900); XCTAssertEqual(BandPieces.ribbon(1080, 1920, floor: true)["ribbon"]?.object?["below"], .string("the last color"))
        XCTAssertEqual(BandPieces.stripes(1080, 1920)["size"], .array([.number(1080), .number(1920)]))
    }
}
