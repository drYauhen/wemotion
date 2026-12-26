import XCTest
@testable import WeMotion

/// The active zone: only a person moves its end, nothing after it gets out (Whole.swift).
@MainActor
final class ZoneEndTests: XCTestCase {
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
    }
    private func thing(_ n: String, _ a: Double, _ long: Double?) -> Layer {
        var d: Dict = ["type": .string("image"), "name": .string(n), "start": .number(a)]; d["duration"] = long.map { .number($0) }; return Layer(d: d)
    }
    private func model(_ layers: [Layer], _ duration: Double? = 10, shared: Dict = [:]) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = duration.map { .number($0) }; s.layers = layers; s.sharedSlides = shared
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; m.mode = .animate; return m
    }
    private func id(_ m: AppModel, _ n: String) -> Layer.ID { m.scene.layers.first { $0.title == n }!.id }
    private func pictures(_ n: Int) throws -> [URL] {
        try (0..<n).map { k in
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("zone-\(k).png"), b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            try b.representation(using: .png, properties: [:])!.write(to: u); return u
        }
    }

    func testAFullTrackTakesAnotherOne() throws {
        let m = model([thing("A", 0, 10)]), u = try pictures(1)
        XCTAssertGreaterThan(m.timelineLength, 11)
        m.drop(u, at: 10, track: 0)
        XCTAssertEqual(m.scene.span(1), 10...13); XCTAssertEqual(Set(m.scene.rows.values), [0]); XCTAssertEqual(m.scene.duration, 10); XCTAssertEqual(m.timelineLength, 15, accuracy: 0.001)
        XCTAssertNotNil(m.news)
        let o = m.scene; m.dragPiece(m.scene.layers[1].id, .move, by: 20, from: o, snap: 0); XCTAssertEqual(m.scene.duration, 10); XCTAssertEqual(m.contentEnd, 33)
        XCTAssertEqual(SceneDoc(json: m.playedJSON).layers.count, 1); XCTAssertEqual(SceneDoc(json: m.wholeJSON).duration, 33)
        m.setZone(12.5); XCTAssertEqual(m.project.duration, 12.5); m.zoneToLastPiece(); XCTAssertEqual(m.project.duration, 33)
        m.setZone(-4); XCTAssertEqual(m.scene.duration, 1.0 / 30, accuracy: 0.001)
    }
    func testTheFirstThingsSayHowLongANewProjectIs() throws {
        let m = model([], nil), u = try pictures(3)
        m.drop(u, at: 0, track: nil); XCTAssertEqual(m.scene.duration, 9); m.drop(u, at: 9, track: nil); XCTAssertEqual(m.scene.duration, 9)
        let one = model([], nil); one.addShape(); XCTAssertEqual(one.scene.duration, 5); XCTAssertTrue(one.scene.layers[0].isOpen)      // there as long as the video
        let mine = model([], nil); mine.setZone(5); mine.drop(u, at: 0, track: nil); XCTAssertEqual(mine.scene.duration, 5)
        let old = model([thing("A", 0, 4)], nil); old.drop(u, at: 4, track: nil); XCTAssertEqual(old.scene.duration, 4)
    }
    func testASlideStopsAtItsZone() {
        let m = model([.slide("S", duration: 6, layers: [thing("A", 0, 6)])]), s = id(m, "S")
        m.dragPiece(s, .trimEnd, by: 3, from: m.scene, snap: 0); XCTAssertEqual(m.scene.span(0), 0...6); XCTAssertNotNil(m.news)
        m.dragPiece(s, .trimEnd, by: -4, from: m.scene, snap: 0); m.dragPiece(s, .trimEnd, by: 9, from: m.scene, snap: 0); XCTAssertEqual(m.scene.span(0), 0...6)      // what was trimmed off comes back
        // an empty one has nothing in it that would remember how long it was
        let e = model([.slide("E", duration: 6)]), i = id(e, "E"); e.dragPiece(i, .trimEnd, by: -4, from: e.scene, snap: 0); XCTAssertEqual(e.scene.zoneEnd(of: e.scene.layers[0]), 6)
        e.dragPiece(i, .trimEnd, by: 9, from: e.scene, snap: 0); XCTAssertEqual(e.scene.span(0), 0...6)
        e.dragPiece(i, .trimEnd, by: -2, from: e.scene, snap: 0); e.dragPiece(i, .slip, by: -9, from: e.scene, snap: 0); XCTAssertEqual(e.scene.layers[0].slideFrom, 2)
    }
    func testInsideASlide() throws {
        let m = model([.slide("S", duration: 6, layers: [thing("A", 0, 6)])]), before = m.project; m.openSlide(id(m, "S"))
        XCTAssertEqual(m.project, before); XCTAssertEqual(m.zoneEnd, 6)
        m.drop(try pictures(1), at: 6, track: 0); XCTAssertEqual(m.zoneEnd, 6); XCTAssertEqual(m.scene.duration, 6); XCTAssertEqual(m.project.layers[0].d["active_until"], .number(6))
        m.setZone(9); XCTAssertEqual(m.scene.duration, 6); XCTAssertEqual(m.seenPart, 0...6)       // outside it stays
        m.closeSlides(to: 0); XCTAssertEqual(m.scene.span(0), 0...6)
        m.dragPiece(id(m, "S"), .trimEnd, by: 9, from: m.scene, snap: 0); XCTAssertEqual(m.scene.span(0), 0...9)
        m.openSlide(id(m, "S")); m.setZone(4); m.closeSlides(to: 0); XCTAssertEqual(m.scene.span(0), 0...4)
        m.undo(); XCTAssertEqual(m.project.layers[0].slideDuration, 9)
    }
    func testLinkedCopiesBecomeShorterTogether() {
        func place(_ n: String, _ a: Double, _ long: Double) -> Layer { var l = Layer.slide(n, duration: long); l.d["layers"] = nil; l.d["use"] = .string("X"); l.setStart(a); return l }
        let m = model([place("P", 0, 6), place("Q", 6, 5), place("R", 12, 2)], 20, shared: ["X": .object(["layers": .array([.object(thing("A", 0, 6).d)])])])
        m.openSlide(id(m, "P")); m.setZone(3); m.closeSlides(to: 0)
        XCTAssertEqual(m.scene.layers.map(\.slideDuration), [3, 3, 2]); XCTAssertEqual(m.project.layers.map(\.slideDuration), [3, 3, 2]); XCTAssertEqual(m.project.sharedSlides["X"]?.object?["active_until"], .number(3))
    }
    func testASlideMadeOfPieces() {
        let m = model([thing("A", 2, 3), thing("B", 8, 4)]); m.selected = Set(m.scene.layers.map(\.id)); m.makeSlide()
        XCTAssertEqual(m.scene.span(0), 2...12); XCTAssertEqual(m.scene.zoneEnd(of: m.scene.layers[0]), 10); XCTAssertEqual(m.scene.duration, 10)
    }
    func testPanelsAreAsLongAsTheirPage() {
        let m = model([.slide("S", duration: 6, layers: [thing("A", 0, 6)]), .slide("T", duration: 4)], 12); m.scene.arrange("panels")
        XCTAssertEqual(m.scene.layers.map(\.slideDuration), [12, 12])
    }
    func testPlayingStaysInTheZone() {
        let m = model([thing("A", 0, 10), thing("B", 12, 3)]); XCTAssertEqual(m.playEnd(from: 3), 10); XCTAssertEqual(m.playEnd(from: 12), 15)
        m.setRange(12, 99); XCTAssertEqual(m.previewRange, 12...15); XCTAssertEqual(SceneDoc(json: m.playedJSON).duration, 15)
    }
}
