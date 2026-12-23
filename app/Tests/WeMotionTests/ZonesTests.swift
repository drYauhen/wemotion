import XCTest
@testable import WeMotion

final class ZonesTests: XCTestCase {
    func testZonesOfASlide() {
        var s = SceneDoc.blank(); let before = s
        s.addZone(.left); XCTAssertEqual(s.textZone, "Left")
        s.addZone(.titles); s.addZone(.left); XCTAssertEqual(s.zones.map(\.name), ["Left", "Left 2", "Titles"]); XCTAssertEqual(s.textZone, "Left")
        XCTAssertEqual(s.zones.last?.size, 0.5)
        s.renameZone("Left", "Titles"); XCTAssertEqual(s.textZone, "Left")       // taken
        s.renameZone("Left", "Side"); XCTAssertEqual(s.textZone, "Side"); XCTAssertEqual(s.zones.first { $0.name == "Side" }?.box, ZoneKind.left.box)
        for z in s.zones { s.removeZone(z.name) }
        XCTAssertEqual(s, before)
    }

    func testPanelsAreZonesAndNamesAreFoundInside() {
        var trio = SceneDoc.blank(); trio.arrange("panels"); trio.addPanels((1...3).map { Layer.slide("P\($0)", duration: 4) })
        XCTAssertEqual(trio.zones.map(\.name), ["panel 1", "panel 2", "panel 3"])
        trio.setZone(Zone(name: "panel 2", box: nil, size: 0.7)); XCTAssertEqual(trio.zones[1].size, 0.7); XCTAssertNil(trio.zones[1].box)
        trio.setZone(Zone(name: "panel 2", box: nil, size: 1)); XCTAssertNil(trio.props["zones"])
        trio.addZone(.right); trio.textZone = "panel 1"
        var root = SceneDoc.blank(); root.layers = [.slide("Trio", duration: 4)]
        root.put(trio, into: root.layers[0].id)
        XCTAssertEqual(root.opened(root.layers[0]).textZone, "panel 1")
        XCTAssertEqual(root.allZoneNames, ["panel 1", "panel 2", "panel 3", "Right"])
    }

    func testMouse() {
        let b = CGRect(x: 0.5, y: 0.1, width: 0.4, height: 0.5)
        XCTAssertEqual(b.moved(0.5, -0.5).minX, 0.6, accuracy: 1e-9); XCTAssertEqual(b.moved(0.5, -0.5).minY, 0)
        XCTAssertEqual(b.grown(1, -1).width, 0.5, accuracy: 1e-9); XCTAssertEqual(b.grown(1, -1).height, 0.04)
        var s = SceneDoc.blank(); s.layers = [.slide("A", duration: 4)]
        s.layers[0].d["scale"] = .number(0.5); s.layers[0].d["position"] = .array([.number(1440), .number(270)])
        XCTAssertEqual(s.canvasPlace(s.layers[0])?.origin, CGPoint(x: 960, y: 0)); XCTAssertEqual(s.canvasPlace(s.layers[0])?.scale, 0.5)
    }

    func testSectionsAndLines() {
        var d: Dict = ["type": .string("lyrics")]; let before = d
        LinePlace.setZone(&d, "sections", "Verse 1", "Left"); LinePlace.setSize(&d, "sections", "Verse 1", 0.7); LinePlace.setZone(&d, "lines", "L4", LinePlace.usual)
        XCTAssertEqual(d["lines"]?.object?["L4"], .object(["zone": .bool(false)])); XCTAssertEqual(LinePlace.zone(d, "lines", "L4"), LinePlace.usual)
        XCTAssertEqual(LinePlace.size(d, "sections", "Verse 1"), 0.7); XCTAssertNil(LinePlace.zone(d, "lines", "L5"))
        LineStyle.setSection(&d, "verse", "jump"); LineStyle.setSection(&d, "verse", "off")
        LinePlace.setZone(&d, "sections", "Verse 1", nil); LinePlace.setSize(&d, "sections", "Verse 1", nil); LinePlace.setZone(&d, "lines", "L4", nil)
        XCTAssertEqual(d, before)
        let s = { (n: String, k: String, o: Int) in SongSection(name: n, kind: k, occurrence: o, start: 0, end: 1) }
        XCTAssertEqual(LinePlace.names([s("Verse 1", "verse", 1), s("Chorus", "chorus", 1), s("Verse 2", "verse", 1), s("Chorus", "chorus", 2), s("Bridge", "bridge", 1)]),
                       ["Verse 1", "Chorus #1", "Verse 2", "Chorus #2"])
    }
}
