import XCTest
@testable import WeMotion

@MainActor
final class UndoTests: XCTestCase {
    private func model(_ layers: [Layer]) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    private func slide(_ n: String) -> Layer { .slide(n, duration: 4) }

    func testADeletedSlideComesBack() {
        let m = model([slide("A"), slide("B"), slide("C")]), start = m.project
        XCTAssertFalse(m.canUndo)
        m.selection = m.scene.layers[1].id; m.deleteSelected()
        XCTAssertEqual(m.scene.layers.map(\.title), ["A", "C"]); XCTAssertTrue(m.selected.isEmpty)
        m.undo()
        XCTAssertEqual(m.project, start); XCTAssertEqual(m.scene, start); XCTAssertEqual(m.selection, start.layers[1].id); XCTAssertFalse(m.canUndo)
        m.redo(); XCTAssertEqual(m.project.layers.count, 2); XCTAssertFalse(m.canRedo)
        m.undo(); m.scene.layers[0].d["name"] = .string("New"); XCTAssertFalse(m.canRedo)      // a new edit: nothing to redo
    }

    func testStepsInsideASlide() {
        let m = model([slide("A"), slide("B")]), start = m.project, a = m.scene.layers[0].id
        m.openSlide(a); XCTAssertFalse(m.canUndo)          // looking around is no edit
        m.addText(); m.scene.addZone(.left); m.closeSlides(to: 0)
        m.undo()                                           // goes to where it was done
        XCTAssertEqual(m.trail.map(\.id), [a]); XCTAssertEqual(m.scene.layers.count, 1); XCTAssertTrue(m.scene.zones.isEmpty)
        m.undo(); XCTAssertEqual(m.project, start); XCTAssertTrue(m.scene.layers.isEmpty)
        m.redo(); m.redo(); XCTAssertEqual(m.scene.zones.map(\.title), ["Left"]); XCTAssertEqual(m.project.opened(m.project.layers[0]).zones.count, 1)
        m.closeSlides(to: 0); m.scene.layers.remove(at: 1); XCTAssertEqual(m.project.opened(m.project.layers[0]).layers.count, 2)
    }

    func testSettingsOfTheOpenSlidesPlace() {
        let m = model([slide("A")]), start = m.project
        m.openSlide(m.scene.layers[0].id)
        m.openLayerBinding.wrappedValue["collage"] = .object(["in": .string("x")])
        XCTAssertNotNil(m.project.layers[0].d["collage"])
        m.undo(); XCTAssertEqual(m.project, start); XCTAssertNil(m.openLayer?.d["collage"])
    }

    func testADragIsOneStepAndSoIsTyping() {
        let m = model([slide("A")]), start = m.project
        m.mouseDown = { true }
        for x in 1...20 { m.scene.layers[0].d["position"] = .array([.number(Double(x)), .number(5)]) }
        XCTAssertEqual(m.history.done.count, 1)
        m.history.close()                                  // the mouse was let go and pressed again
        m.scene.layers[0].d["position"] = .array([.number(99), .number(5)]); XCTAssertEqual(m.history.done.count, 2)
        m.mouseDown = { false }; m.history.close()
        for n in ["H", "He", "Hel"] { m.scene.layers[0].d["name"] = .string(n) }
        XCTAssertEqual(m.history.done.count, 3)
        m.scene.layers[0].d["duration"] = .number(2); XCTAssertEqual(m.history.done.count, 4)   // another field
        m.add(slide("B")); m.add(slide("C")); XCTAssertEqual(m.history.done.count, 6)           // fast, but two things
        for _ in 0..<6 { m.undo() }
        XCTAssertEqual(m.project, start)
    }

    func testPauseEndsAStep() {
        let s = { (n: String) in EditState(project: SceneDoc(json: ["name": .string(n)]), trail: [], scene: .blank(), selected: [], time: 0) }
        var h = EditHistory(); let t = Date()
        h.record(s("a"), s("ab"), mouseDown: false, at: t); h.record(s("ab"), s("abc"), mouseDown: false, at: t + 0.5)
        h.record(s("abc"), s("abcd"), mouseDown: false, at: t + 3)
        XCTAssertEqual(h.done.count, 2); XCTAssertEqual(h.undo(), s("abc")); XCTAssertEqual(h.undo(), s("a"))
        for i in 0..<400 { h.record(s("\(i)"), s("\(i + 1)"), mouseDown: false, at: t + Double(i * 5)) }
        XCTAssertEqual(h.done.count, EditHistory.limit)
    }

    func testOneCommandIsOneStep() async throws {
        let m = model([slide("A")]); m.joinsCommand = true; let start = m.project
        m.setBehavior("collage", of: m.scene.layers[0].id); m.scene.layers[0].d["name"] = .string("Z"); XCTAssertEqual(m.history.done.count, 1)
        try await Task.sleep(nanoseconds: 50_000_000)
        m.addText(); XCTAssertEqual(m.history.done.count, 2)
        m.undo(); m.undo(); XCTAssertEqual(m.project, start)
    }

    func testAnotherProjectStartsClean() {
        let m = model([slide("A")]); m.addText(); XCTAssertTrue(m.canUndo)
        m.loadDoc(.blank()); XCTAssertFalse(m.canUndo)
    }
}
