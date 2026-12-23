import XCTest
@testable import WeMotion

final class ZonesTests: XCTestCase {
    private func slides(_ n: Int = 2) -> SceneDoc {
        var s = SceneDoc.blank(); s.props["duration"] = .number(20)
        s.layers = (0..<n).map { var l = Layer.slide("S\($0)", duration: 10); l.setStart(Double($0) * 10); return l } + [Layer(d: ["type": .string("lyrics")])]
        return s
    }
    private func spans(_ s: SceneDoc) -> [[Double]] { s.zones.map { let a = $0.zoneSpan(s.duration); return [a.start, a.end] } }

    func testNewZones() {
        var s = slides()
        s.addZone(.left); XCTAssertNil(s.zones[0].d["start"]); XCTAssertNil(s.zones[0].d["duration"])       // the whole time
        s.addZone(.titles, at: 12); s.addZone(.left, at: 4); s.addZone(.free, at: 19.9)
        XCTAssertEqual(s.zones.map(\.title), ["Left", "Titles", "Left 2", "Zone"])
        XCTAssertEqual(spans(s), [[0, 20], [12, 20], [4, 12], [0, 4]]); XCTAssertEqual(s.zones[1].zoneSize, 0.5)
        XCTAssertEqual(s.zones.map { s.zoneRows[$0.id] }, [1, 0, 0, 0])     // the oldest lies lowest
    }

    func testSplit() {
        var s = slides(); let id = s.addZone(.left)
        XCTAssertNil(s.splitZone(id, at: 0)); XCTAssertNotNil(s.splitZone(id, at: 8))
        XCTAssertEqual(spans(s), [[0, 8], [8, 20]]); XCTAssertEqual(s.zones.map(\.title), ["Left", "Left"]); XCTAssertNil(s.zones[1].d["duration"])
        XCTAssertNil(s.splitZone(s.layers[0].id, at: 5))
    }

    func testZonesStayAfterTheLayers() {
        var s = slides(); s.addZone(.left); s.layers.append(.slide("New", duration: 2)); let t = s.zonesLast()
        XCTAssertEqual(t.layers.map(\.type), ["slide", "slide", "lyrics", "slide", "zone"]); XCTAssertEqual(t.zonesLast(), t)
        XCTAssertEqual(s.topOfSlides, 2)
    }

    func testNamesAndRenaming() {
        var trio = SceneDoc.blank(); trio.arrange("panels"); trio.addPanels((1...3).map { Layer.slide("P\($0)", duration: 4) }); trio.addZone(.right)
        var root = SceneDoc.blank(); root.layers = [.slide("Trio", duration: 4)]
        root.put(trio, into: root.layers[0].id); root.addZone(.left)
        XCTAssertEqual(root.allZoneNames, ["Left", "panel 1", "panel 2", "panel 3", "free panel", "Right"]); XCTAssertEqual(root.zoneCount("Right"), 1)
        var d: Dict = ["type": .string("lyrics")]; LinePlace.setZone(&d, "lines", "L4", "Right"); LinePlace.setZone(&d, "sections", "verse", "Left")
        root.layers.append(Layer(d: d)); root.sendLines(from: "Right", to: "Side")
        XCTAssertEqual(LinePlace.zone(root.layers.last!.d, "lines", "L4"), "Side"); XCTAssertEqual(LinePlace.zone(root.layers.last!.d, "sections", "verse"), "Left")
    }

    @MainActor func testZonesOfTheSlidesAround() {
        // the project holds Outer at 10..20, that one holds Inner at 2..8, trimmed by 1: 0 of Inner is 11 of the project
        var deep = SceneDoc.blank(); deep.props["duration"] = .number(7); deep.addZone(.free)
        var mid = SceneDoc.blank(); mid.props["duration"] = .number(10)
        var l = Layer.slide("Inner", duration: 6); l.setStart(2); l.d["from"] = .number(1); mid.layers = [l]; mid.put(deep, into: l.id)
        mid.addZone(.left, at: 3)
        var root = SceneDoc.blank(); root.props["duration"] = .number(20)
        var o = Layer.slide("Outer", duration: 10); o.setStart(10); root.layers = [o, Layer(d: ["type": .string("lyrics")])]; root.put(mid, into: o.id)
        root.addZone(.titles, at: 0); root.layers[2].setZoneSpan(5, 13, 20)
        root.addZone(.right); root.layers[3].setZoneSpan(12, 14, 20); root.layers[3].zoneOnly = true

        let m = AppModel(); m.screen = .editor; m.joinsCommand = false; m.mouseDown = { false }; m.scene = root
        func seen() -> [[String]] { m.zonesAbove.map { $0.map { "\($0.name) \($0.owner) \($0.start) \($0.end)" } } }
        XCTAssertEqual(seen(), [])
        m.openSlide(o.id); XCTAssertEqual(seen(), [["Titles Project 0.0 3.0"]])
        m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(seen(), [["Titles Project 0.0 2.0"], ["Left Outer 2.0 7.0"]])     // the project first
        XCTAssertEqual(ZoneAbove.taken(m.zonesAbove.flatMap { $0 }, 0, 7), [0..<7])
        XCTAssertEqual(ZoneAbove.taken(m.zonesAbove[0], 1, 7), [1..<2]); XCTAssertEqual(ZoneAbove.taken(m.zonesAbove[0], 3, 7), [])
        // a level without zones takes no strip; a double-click goes to the zone from any depth, at the same moment
        let was = m.trail
        m.editAround { $0.layers.removeAll { $0.title == "Left" } }
        XCTAssertEqual(seen(), [["Titles Project 0.0 2.0"]]); m.time = 1; m.goToZone(m.zonesAbove[0][0])
        XCTAssertTrue(m.trail.isEmpty); XCTAssertEqual(m.selection.flatMap { id in m.scene.zones.first { $0.id == id }?.title }, "Titles"); XCTAssertEqual(m.time, 12, accuracy: 0.001)
        m.scene = root; m.openSlide(o.id); m.openSlide(m.scene.layers[0].id); XCTAssertEqual(m.trail.count, was.count)
        XCTAssertEqual(m.zonesAbove[1][0].path.count, 2)
        // lyrics do not know the zones above them
        let ly = Layer(d: ["type": .string("lyrics")])
        m.editAround { if $0.layers.contains(where: { $0.title == "Inner" }) { $0.layers.insert(ly, at: 1) } }
        XCTAssertEqual(seen(), [["Left Outer 2.0 7.0"]])
        m.scene.layers.insert(ly, at: 0); XCTAssertEqual(seen(), [])
        XCTAssertEqual(ZoneLane.height(.blank(), above: 0), 0); XCTAssertGreaterThan(ZoneLane.height(.blank(), above: 1), 0)
    }

    @MainActor func testInTheApp() {
        let m = AppModel(); m.screen = .editor; m.joinsCommand = false; m.mouseDown = { false }; m.scene = slides(); m.time = 0
        m.addZone(.left); let z = m.selection!, s0 = m.scene
        XCTAssertEqual(m.scene.layers.last?.id, z)
        // the lane: an edge sticks to the end of a slide, the zone cannot leave the timeline
        m.dragZone(z, .trimEnd, by: -9.9, from: s0, snap: 0.2); XCTAssertEqual(spans(m.scene), [[0, 10]])
        m.dragZone(z, .move, by: 9.95, from: m.scene, snap: 0.2); XCTAssertEqual(spans(m.scene), [[10, 20]])
        m.dragZone(z, .move, by: 5, from: m.scene, snap: 0.2); XCTAssertEqual(spans(m.scene), [[10, 20]])
        m.dragZone(z, .trimStart, by: 3, from: m.scene, snap: 0.2); XCTAssertEqual(spans(m.scene), [[13, 20]])
        m.time = 15; m.splitZone(z); XCTAssertEqual(spans(m.scene), [[13, 15], [15, 20]])
        // lines follow a new name only when no zone keeps the old one
        let ly = m.scene.layers.first { $0.type == "lyrics" }!.id
        LinePlace.setZone(&m.layerBinding(ly).wrappedValue, "sections", "verse", "Left")
        m.renameZone(z, "Side"); XCTAssertEqual(LinePlace.zone(m.layerBinding(ly).wrappedValue, "sections", "verse"), "Left")
        m.renameZone(m.scene.zones[1].id, "Low"); XCTAssertEqual(LinePlace.zone(m.layerBinding(ly).wrappedValue, "sections", "verse"), "Low")
        // delete and back
        let full = m.scene; m.selection = z; m.deleteSelected(); XCTAssertEqual(m.scene.zones.count, 1)
        m.undo(); XCTAssertEqual(m.scene, full); XCTAssertEqual(m.selection, z)
        // new things go under the zones; a slide is not put between them
        m.selection = nil; m.addText(); XCTAssertTrue(m.scene.layers.last!.isZone); m.addBlankSlide(); XCTAssertEqual(m.scene.layers.map(\.type), ["slide", "slide", "slide", "lyrics", "text", "zone", "zone"])
        // a zone goes into a slide and comes out again at the same time
        m.scene = slides(); m.time = 4; m.addZone(.left); m.selected = [m.scene.layers[0].id, m.scene.zones[0].id]; m.makeSlide()
        XCTAssertTrue(m.scene.zones.isEmpty); XCTAssertEqual(m.scene.layers.map(\.type), ["slide", "slide", "lyrics"])
        let boxed = m.selection!; XCTAssertEqual(m.scene.allZoneNames, ["Left"])
        // renamed inside a slide: the lyrics around it follow
        LinePlace.setZone(&m.layerBinding(m.scene.layers.last!.id).wrappedValue, "lines", "L1", "Left")
        m.openSlide(boxed); m.renameZone(m.scene.zones[0].id, "Mine"); m.closeSlides(to: 0)
        XCTAssertEqual(LinePlace.zone(m.scene.layers.last { $0.type == "lyrics" }!.d, "lines", "L1"), "Mine")
        m.unpackSlide(boxed); XCTAssertEqual(spans(m.scene), [[4, 20]])
    }

    func testMouse() {
        let b = CGRect(x: 0.5, y: 0.1, width: 0.4, height: 0.5)
        XCTAssertEqual(b.moved(0.5, -0.5).minX, 0.6, accuracy: 1e-9); XCTAssertEqual(b.moved(0.5, -0.5).minY, 0)
        XCTAssertEqual(b.grown(1, -1).width, 0.5, accuracy: 1e-9); XCTAssertEqual(b.grown(1, -1).height, 0.04)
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
