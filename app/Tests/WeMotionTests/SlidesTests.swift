import XCTest
@testable import WeMotion

@MainActor
final class SlidesTests: XCTestCase {
    /// The tests never look into the real library.
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
    }

    private func shape(_ n: Double) -> Layer { Layer(d: ["type": .string("shape"), "size": .array([.number(n), .number(n)])]) }
    private func model(_ layers: [Layer], duration: Double? = 20) -> AppModel {
        let m = AppModel()
        var s = SceneDoc.blank(); s.props["duration"] = duration.map { .number($0) }; s.layers = layers
        m.loadDoc(s); return m
    }
    private func row(_ name: String, _ d: Double) -> Layer { var l = Layer.slide(name, duration: d); l.d["gap"] = .number(0); return l }

    func testEditDeepInsideReachesTheProject() {
        let m = model([shape(1), .slide("A", duration: 5, layers: [.slide("B", duration: 3, layers: [shape(2)])])])
        m.openSlide(m.scene.layers[1].id); m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.pathNames.dropFirst(), ["A", "B"])
        m.scene.layers.append(shape(3))
        let a = m.project.opened(m.project.layers[1]), b = a.opened(a.layers[0])
        XCTAssertEqual(b.layers.count, 2); XCTAssertEqual(b.duration, 3); XCTAssertEqual(a.duration, 5)
        m.closeSlides(to: 0)
        XCTAssertTrue(m.trail.isEmpty); XCTAssertEqual(m.scene, m.project)
        XCTAssertEqual(m.selected, [m.scene.layers[1].id])
    }

    func testOpeningIsNotAnEdit() {
        let m = model([row("A", 5), row("B", 3)], duration: nil)
        m.openSlide(m.scene.layers[1].id); m.closeSlides(to: 0)
        XCTAssertFalse(m.isDirty)
    }

    func testOriginAndSongOffset() {
        var a = Layer.slide("A", duration: 9, layers: [{ var b = Layer.slide("B", duration: 4); b.setStart(3); return b }()])
        a.setStart(10); a.d["from"] = .number(1)
        let m = model([a]); m.project.props["music"] = nil
        m.scene.props["music"] = .object(["song": .string("s")])
        m.openSlide(m.scene.layers[0].id); m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.timelineOrigin, 12)
        XCTAssertEqual(m.activeJSON["music"]?.object?["offset"]?.double, -12)
        m.scene.layers.append(shape(1))
        XCTAssertNil(m.project.props["music"]?.object?["offset"])
    }

    func testMakeSlideKeepsTimesAndCanBeUndone() {
        let m = model([row("A", 5), row("B", 3), row("C", 4), shape(1)], duration: nil)
        m.selected = [m.scene.layers[1].id, m.scene.layers[3].id]
        m.makeSlide()
        XCTAssertEqual(m.scene.layers.map(\.title).count, 3)
        XCTAssertEqual(m.scene.starts[1], 8)                      // C did not move
        XCTAssertEqual(m.scene.duration, 12)
        let s = m.scene.layers[2]
        XCTAssertEqual(m.scene.opened(s).starts[0], 5)            // B neither
        XCTAssertTrue(m.canUnpack(s))
        m.unpackSlide(s.id)
        XCTAssertEqual(m.scene.layers.count, 4); XCTAssertEqual(m.scene.duration, 12)
    }

    func testRowFlowsAndFreeSlideStays() {
        let m = model([row("A", 5), row("B", 3)], duration: nil)
        let o = m.scene
        m.dragSlide(o.layers[0].id, .trimEnd, by: 2, from: o, snap: 0)
        XCTAssertEqual(m.scene.starts[1], 7)
        m.dragSlide(o.layers[0].id, .trimStart, by: 2, from: o, snap: 0)
        XCTAssertEqual(m.scene.layers[0].slideFrom, 2); XCTAssertEqual(m.scene.starts[1], 3)
        var f = Layer.slide("F", duration: 4); f.setStart(6)
        let n = model([f]); let p = n.scene
        n.dragSlide(f.id, .trimStart, by: 1, from: p, snap: 0)
        XCTAssertEqual(n.scene.starts[0], 7); XCTAssertEqual(n.scene.layers[0].slideDuration, 3); XCTAssertEqual(n.scene.layers[0].slideFrom, 1)
        n.dragSlide(f.id, .move, by: -5.8, from: p, snap: 0.3)
        XCTAssertEqual(n.scene.starts[0], 0)                      // stuck to the beginning
    }

    func testNewSlidesGoUnderTheLyrics() {
        let m = model([shape(1), Layer(d: ["type": .string("lyrics")])])
        m.time = 4; m.addBlankSlide(); m.addBlankSlide()
        XCTAssertEqual(m.scene.layers.map(\.type), ["shape", "slide", "slide", "lyrics"])
        XCTAssertEqual(m.scene.starts, [1: 4, 2: 7])
    }
}
