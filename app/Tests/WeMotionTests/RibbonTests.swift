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

    /// Ready looks fit the frame, also a tall one, and keep what is not theirs.
    func testReadyLooks() {
        let w = BandPieces.shape(.wheel, 1080, 1920, from: ["name": .string("Mine"), "start": .number(2), "gradient": .array([]), "radius": .number(20)]), e = w["edge"]?.object?["params"]?.object
        XCTAssertEqual(w["size"], .array([.number(648), .number(648)])); XCTAssertLessThanOrEqual(e?["width"]?.double ?? 1e9, 900); XCTAssertEqual(w["name"], .string("Mine")); XCTAssertEqual(w["start"], .number(2)); XCTAssertNil(w["gradient"]); XCTAssertNil(w["radius"])
        let s = BandPieces.shape(.stripes, 1080, 1920, from: w); XCTAssertEqual(s["size"], .array([.number(1080), .number(1920)])); XCTAssertNil(s["edge"]); XCTAssertEqual(s["role"], .string("background"))
        let o1 = BandPieces.shape(.over, 1080, 1920, from: s); XCTAssertEqual(o1["empty"], .bool(true)); XCTAssertNil(o1["stripes"]); XCTAssertNil(BandPieces.shape(.clear, 1080, 1920, from: o1)["edge"])
        var r = BandPieces.ribbon(.wave, 1080, 1920); r["ribbon"] = .object((r["ribbon"]?.object ?? [:]).merging(["colors": .string("dark light"), "width": .number(90)]) { $1 })
        let f = BandPieces.ribbon(.floor, 1080, 1920, from: r), o = f["ribbon"]?.object
        XCTAssertEqual(o?["colors"], .string("dark light")); XCTAssertEqual(o?["width"], .number(90)); XCTAssertEqual(o?["below"], .string("the last color")); XCTAssertNil(o?["line"]); XCTAssertEqual(f["role"], .string("floor")); XCTAssertEqual(f["name"], .string("Floor"))
        XCTAssertNil(BandPieces.ribbon(.straight, 1080, 1920, from: f)["ribbon"]?.object?["below"])
    }
}
