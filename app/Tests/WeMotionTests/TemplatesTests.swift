import XCTest
@testable import WeMotion

final class TemplatesTests: XCTestCase {
    func image(_ src: String, place: String? = nil) -> Layer {
        var l = Layer(d: ["type": .string("image"), "src": .string(src), "width": .number(400), "crop": .array([.number(0), .number(0), .number(0.5), .number(1)])])
        if let place { l.d["place"] = .object(["name": .string(place)]) }
        return l
    }
    func nested() -> SceneDoc {
        var s = SceneDoc.blank(), deep = Layer.slide("Deep", duration: 3, layers: [image("a.png"), image("b.png", place: "Face")])
        deep.setStart(0)
        var panel = Layer.slide("Panel", duration: 3, layers: [image("c.png")]); panel.setStart(0); panel.d["place"] = .object([:])
        var top = Layer.slide("Top", duration: 3, layers: [deep, panel]); top.setStart(2); top.d["aside"] = .string("over")
        s.layers = [top]; return s
    }

    func testPlacesAtAnyDepth() {
        var s = nested(); let p = s.places(in: 0)
        XCTAssertEqual(p.map(\.path), [[0, 0, 1], [0, 1]]); XCTAssertEqual(p.map(\.layer.placeName), ["Face", "Panel"])
        s.change(at: [0, 0, 1]) { doc, i in doc.layers[i].d["src"] = .string("new.png") }
        XCTAssertEqual(s.places(in: 0)[0].layer.d["src"], .string("new.png")); XCTAssertEqual(s.places(in: 0)[1].layer.d, p[1].layer.d)
    }

    func testEmptying() {
        let s = nested(); var t = s.alone(s.layers[0]); t.emptyPlaces { _ in [200, 300] }
        XCTAssertNil(t.layers[0].d["aside"])
        let p = t.places(in: 0); XCTAssertTrue(p.allSatisfy(\.layer.isEmptyPlace))
        XCTAssertNil(p[0].layer.d["crop"]); XCTAssertEqual(p[0].layer.d["place"]?.object?["size"], .array([.number(200), .number(300)]))
        XCTAssertEqual(p[1].layer.d["place"]?.object?["name"], .string("Panel"))
        XCTAssertEqual(t.opened(t.opened(t.layers[0]).layers[0]).layers[0].d["src"], .string("a.png"))   // the rest stays
    }

    func testFillingAPlace() {
        var d: Dict = ["type": .string("video"), "from": .number(3), "poses": .number(12)]
        PlaceFit.fill(&d, type: "image", src: "x.png", size: CGSize(width: 1000, height: 500), box: [200, 200])   // too wide: the sides go
        XCTAssertEqual(d["width"], .number(400)); XCTAssertEqual(d["crop"], .array([.number(0.25), .number(0), .number(0.5), .number(1)]))
        XCTAssertNil(d["from"]); XCTAssertEqual(d["poses"], .number(12))
        PlaceFit.fill(&d, type: "image", src: "x.png", size: CGSize(width: 500, height: 1000), box: [200, 200])
        XCTAssertEqual(d["width"], .number(200)); XCTAssertEqual(d["crop"], .array([.number(0), .number(0.25), .number(1), .number(0.5)]))
        d["outline"] = .object(["mask": .string("points"), "points": .array([])])   // a figure is never cropped
        PlaceFit.fill(&d, type: "image", src: "x.png", size: CGSize(width: 500, height: 1000), box: [200, 200])
        XCTAssertEqual(d["width"], .number(100)); XCTAssertNil(d["crop"]); XCTAssertEqual(d["outline"]?.object?["mask"], .string("auto"))
        XCTAssertEqual(PlaceFit.box([200, 200], shown: [100, 200])!, [200, 200]); XCTAssertEqual(PlaceFit.box([200, 200], shown: [200, 400])!, [400, 400])
        XCTAssertEqual(PlaceFit.box([], shown: [1, 2])!, [1, 2])
    }

    func testWhatStandsInAPlaceOnceMore() {
        var s = nested(), twin = image("a.png"); twin.d["place"] = .object(["with": .string("Face")])
        s.change(at: [0, 0, 0]) { doc, i in doc.layers[i] = twin }
        XCTAssertEqual(s.places(in: 0).map(\.layer.placeName), ["Face", "Panel"], "it is no place of its own")
        s.emptyPlaces { _ in [200, 300] }; XCTAssertNil(s.layer(at: [0, 0, 0])?.d["src"]); XCTAssertNil(s.layer(at: [0, 0, 1])?.d["src"])
        var d: Dict = ["outline": .object(["mask": .string("form")]), "place": .object(["fit": .string("cover")])]
        PlaceFit.fill(&d, type: "image", src: "x.png", size: CGSize(width: 1000, height: 500), box: [200, 200]); XCTAssertEqual(d["width"], .number(400)); XCTAssertNotNil(d["crop"])
    }

    func testSharedSlidesAndAnotherScreen() {
        var t = SceneDoc.blank(); t.sharedSlides = ["Fig": .object(["layers": .array([.object(image("a.png").d)])])]
        let use = Layer(d: ["type": .string("slide"), "use": .string("Fig"), "start": .number(0), "duration": .number(2)])
        t.layers = [.slide("T", duration: 2, layers: [use])]
        var s = SceneDoc.blank(width: 1080, height: 1920); s.sharedSlides = ["Fig": .object(["layers": .array([])])]
        let l = s.adopt(t)!
        XCTAssertEqual(l.d["layers"]?.array?[0].object?["use"], .string("Fig 2")); XCTAssertEqual(Set(s.sharedSlides.keys), ["Fig", "Fig 2"])
        XCTAssertEqual(l.d["size"], .array([.number(1920), .number(1080)])); XCTAssertEqual(l.d["scale"], .number(0.563))
    }
}
