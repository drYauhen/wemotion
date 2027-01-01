import XCTest
@testable import WeMotion

@MainActor
final class LocksTests: XCTestCase {
    private func model(_ layers: [Layer]) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    private func shape(_ n: String, _ more: Dict = [:]) -> Layer {
        Layer(d: ["type": .string("text"), "text": .string(n), "size": .number(80), "position": .array([.number(100), .number(100)])].merging(more) { $1 })
    }

    func testALockedLayerStaysAsItIs() {
        let m = model([shape("A"), shape("B")]), a = m.scene.layers[0].id, b = m.scene.layers[1].id
        m.toggle(.locked, [a]); let locked = m.scene
        m.scene.layers[0].d["size"] = .number(10); XCTAssertEqual(m.scene, locked); XCTAssertEqual(m.lockNews, "A")
        m.scene.layers.remove(at: 0); XCTAssertEqual(m.scene, locked)
        m.selected = [a]; m.deleteSelected(); XCTAssertEqual(m.scene, locked)
        m.set(.off, true, [a]); XCTAssertEqual(m.scene, locked)
        m.selected = [a, b]; m.deleteSelected(); XCTAssertEqual(m.scene.layers.map(\.id), [a])       // the other one may go
        m.undo(); XCTAssertEqual(m.scene.layers.count, 2)
        m.toggle(.hidden, [a]); XCTAssertTrue(m.scene.layers[0].has(.hidden))                         // only looking
        m.selected = [a]; m.duplicateSelected(); XCTAssertEqual(m.scene.layers.filter(\.isLocked).count, 1)
        m.toggle(.locked, [a]); m.scene.layers[0].d["size"] = .number(10)
        XCTAssertEqual(m.scene.layers.first { $0.id == a }?.d["size"], .number(10))
    }

    func testALockedSlideKeepsWhatIsInIt() {
        var s = Layer.slide("S", duration: 4); s.d["layers"] = .array([.object(shape("In").d)])
        let m = model([s]), id = m.scene.layers[0].id
        m.toggle(.locked, [id]); let start = m.project
        m.openSlide(id); XCTAssertEqual(m.lockedAround, 0)
        m.scene.layers[0].d["size"] = .number(5); m.addText(); m.scene.layers.removeAll()
        m.openLayerBinding.wrappedValue["duration"] = .number(9)
        XCTAssertEqual(m.project, start); XCTAssertEqual(m.scene.layers.count, 1)
        m.unlockAround(); XCTAssertNil(m.lockedAround)
        m.scene.layers[0].d["size"] = .number(5); XCTAssertNotEqual(m.project, start)
        m.undo(); m.undo(); XCTAssertEqual(m.project, start)
    }

    func testManyAtOnceAndSolo() {
        let m = model([shape("A"), shape("B"), shape("C")]), ids = m.scene.layers.map(\.id)
        m.toggle(.off, [ids[0], ids[1]]); XCTAssertEqual(m.scene.layers.map { $0.has(.off) }, [true, true, false])
        m.toggle(.off, [ids[0], ids[2]]); XCTAssertEqual(m.scene.layers.map { $0.has(.off) }, [true, true, true])
        m.undo(); m.undo(); XCTAssertFalse(m.scene.layers.contains { $0.has(.off) })
        m.solo([ids[1]]); XCTAssertEqual(m.scene.layers.map { $0.has(.hidden) }, [true, false, true])
        m.solo([ids[1]]); XCTAssertFalse(m.scene.layers.contains { $0.has(.hidden) })
    }

    func testOnlyTheCanvasHides() {
        let d: Dict = ["layers": .array([.object(["type": .string("shape"), "hidden": .bool(true)]), .object(["type": .string("slide"), "layers": .array([.object(["type": .string("text"), "hidden": .bool(true), "off": .bool(true)])])])])]
        let out = AppModel.forCanvas(d)["layers"]!.array!.map { $0.object! }
        XCTAssertEqual(out[0]["off"], .string("hidden")); XCTAssertNil(out[1]["off"])
        XCTAssertEqual(out[1]["layers"]!.array![0].object!["off"], .bool(true))
    }

    func testListFindsAndJumps() {
        var s = Layer.slide("Second", duration: 2); s.d["layers"] = .array([.object(shape("Golden hour").d)])
        let m = model([.slide("First", duration: 3), s, shape("Late", ["start": .number(3.5)])])
        XCTAssertTrue(m.scene.answers(m.scene.layers[2], "LAT")); XCTAssertFalse(m.scene.answers(m.scene.layers[2], "late no"))
        let f = m.outline(all: true).filter { m.scene.answers($0.layer, "golden") }; XCTAssertEqual(f.map(\.way), [[1, 0]]); XCTAssertEqual(f[0].path, ["Second"])
        m.jump(to: m.scene.layers[1].id); XCTAssertEqual(m.time, m.scene.starts[1] ?? -1, accuracy: 0.001)
        m.time = 0; XCTAssertTrue(m.isOn(m.scene.layers[0], at: m.time)); XCTAssertFalse(m.isOn(m.scene.layers[2], at: m.time))
        m.jump(to: m.scene.layers[2].id); XCTAssertEqual(m.time, 3.5, accuracy: 0.01); XCTAssertTrue(m.isOn(m.scene.layers[2], at: m.time))
        m.go(to: [1, 0]); XCTAssertEqual(m.trail.count, 1); XCTAssertEqual(m.selected, [m.scene.layers[0].id])
    }

    func testLoaderAndScrollBar() {
        let now = Date()
        XCTAssertEqual(WaitCover.left(since: nil, now: now), 0); XCTAssertEqual(WaitCover.left(since: now, now: now), 0.5)
        XCTAssertEqual(WaitCover.left(since: now.addingTimeInterval(-0.4), now: now), 0.1, accuracy: 0.001); XCTAssertEqual(WaitCover.left(since: now.addingTimeInterval(-2), now: now), 0)
        let a = TimelineScroller.thumb(400, zoom: 4, scroll: 0, duration: 60), b = TimelineScroller.thumb(400, zoom: 4, scroll: 45, duration: 60)
        XCTAssertEqual(a.x, 0); XCTAssertEqual(a.w, 100); XCTAssertEqual(b.x, 300)
    }

    func testALineThatDiffers() {
        var d: Dict = ["sections": .object(["chorus": .object(["scroll": .string("auto")])])]
        XCTAssertFalse(LineStyle.differs(d, "L1", "chorus"))
        LineStyle.setLine(&d, "L1", "auto"); XCTAssertFalse(LineStyle.differs(d, "L1", "chorus")); XCTAssertTrue(LineStyle.differs(d, "L1", "verse"))
        LineStyle.put(&d, "lines", "L2", "divider", .string("")); XCTAssertEqual(LineFigureMenu.own(d, "L2"), ""); XCTAssertNil(LineFigureMenu.own(d, "L1")); XCTAssertFalse(LineStyle.differs(d, "L2", "verse"))
    }
}
