import XCTest
@testable import WeMotion

/// The tree on the left: Project { A { One, Deep { Bottom } }, B { Two }, Top }.
@MainActor
final class OutlineTests: XCTestCase {
    private func text(_ n: String, _ more: Dict = [:]) -> Layer { Layer(d: ["type": .string("text"), "text": .string(n), "size": .number(80)].merging(more) { $1 }) }
    private func slide(_ n: String, at t: Double, _ ls: [Layer]) -> Layer { var l = Layer.slide(n, duration: 4, layers: ls); l.setStart(t); return l }
    private func model(_ layers: [Layer]) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(20); s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    private func tree() -> AppModel {
        model([slide("A", at: 0, [text("One"), slide("Deep", at: 1, [text("Bottom", ["start": .number(0.5)])])]), slide("B", at: 5, [text("Two", ["start": .number(1)])]), text("Top")])
    }
    private func names(_ m: AppModel, all: Bool = false) -> [String] { m.outline(all: all).map { String(repeating: ".", count: $0.way.count - 1) + $0.layer.title } }
    private func row(_ m: AppModel, _ n: String) -> OutlineRow { m.outline(all: true).first { $0.layer.title == n }! }

    func testFoldedAndUnfolded() {
        let m = tree(); XCTAssertEqual(names(m), ["Top", "B", "A"]); XCTAssertTrue(m.insides.isEmpty)      // what is folded is not opened
        m.fold(row(m, "A").id); XCTAssertEqual(names(m), ["Top", "B", "A", ".Deep", ".One"])
        m.unfoldAll(); XCTAssertEqual(names(m), ["Top", "B", ".Two", "A", ".Deep", "..Bottom", ".One"])
        m.foldAll(); XCTAssertEqual(names(m), ["Top", "B", "A"]); XCTAssertFalse(m.isDirty)
        XCTAssertFalse(row(m, "Top").holds); XCTAssertEqual(row(m, "Bottom").path, ["A", "Deep"])
    }

    func testOneButtonForAll() {
        let m = tree(); m.go(to: [0, 1, 0]); XCTAssertFalse(m.allUnfolded)      // B is still folded
        m.foldOrUnfoldAll(); XCTAssertTrue(m.allUnfolded); m.foldOrUnfoldAll()
        XCTAssertEqual(names(m), ["Top", "B", "A", ".Deep", "..Bottom", ".One"]); XCTAssertFalse(m.allUnfolded)      // the way stays, the button unfolds again
        let c = model([slide("C", at: 0, [text("One", ["comes_last": .bool(true)]), text("Two", ["aside": .string("over")])])]); c.scene.layers[0].d["collage"] = .object([:]); c.unfoldAll()
        XCTAssertEqual(c.outline().map(\.note), ["inside: Collage", "just there", "comes last"])
    }

    func testAClickGoesDownSidewaysAndUp() {
        let m = tree()
        m.go(to: row(m, "Bottom").way); XCTAssertEqual(m.pathNames.suffix(2), ["A", "Deep"]); XCTAssertEqual(m.selection, row(m, "Bottom").id)
        XCTAssertEqual(m.time, 0.5, accuracy: 0.001); XCTAssertEqual(names(m), ["Top", "B", "A", ".Deep", "..Bottom", ".One"])       // the way is unfolded
        XCTAssertEqual(m.outline().filter(\.mine).map(\.layer.title), ["Bottom"])
        m.unfoldAll(); m.pick([row(m, "Two").id]); XCTAssertEqual(m.pathNames.suffix(1), ["B"]); XCTAssertEqual(m.trail.count, 1); XCTAssertEqual(m.time, 1, accuracy: 0.001)
        m.pick([row(m, "One").id]); XCTAssertEqual(m.pathNames.suffix(1), ["A"]); XCTAssertEqual(m.selection, row(m, "One").id)
        m.pick([row(m, "A").id]); XCTAssertEqual(m.selection, nil); XCTAssertEqual(m.trail.count, 1)      // the open slide: its own settings
        m.pick([row(m, "B").id]); XCTAssertEqual(m.trail.count, 0); XCTAssertEqual(m.selection, row(m, "B").id); XCTAssertEqual(m.time, 5, accuracy: 0.001)
        m.pick(Set(["A", "Top", "Two"].map { row(m, $0).id })); XCTAssertEqual(m.selected, Set(["A", "Top"].map { row(m, $0).id })); XCTAssertEqual(m.trail.count, 0)
        XCTAssertFalse(m.isDirty)
    }

    func testUnfoldedStaysWithItsSlide() {
        let m = tree(); m.unfoldAll(); m.fold(row(m, "B").id); let ids = Set(m.outline(all: true).map(\.id)), was = ["Top", "B", "A", ".Deep", "..Bottom", ".One"]
        XCTAssertEqual(names(m), was)
        m.go(to: [0, 1, 0]); m.closeSlides(to: 0); XCTAssertEqual(names(m), was); XCTAssertEqual(Set(m.outline(all: true).map(\.id)), ids)
        m.scene.layers.swapAt(0, 1); XCTAssertEqual(names(m), ["Top", "A", ".Deep", "..Bottom", ".One", "B"])
        m.undo(); XCTAssertEqual(names(m), was)
        m.openSlide(row(m, "A").id); m.scene.layers[0].d["text"] = .string("New"); m.scene.layers.swapAt(0, 1)
        XCTAssertEqual(names(m), ["Top", "B", "A", ".New", ".Deep", "..Bottom"])
        m.closeSlides(to: 0); m.undo(); m.undo(); XCTAssertEqual(names(m), was); XCTAssertEqual(Set(m.outline(all: true).map(\.id)), ids)
        m.loadDoc(m.project); XCTAssertEqual(names(m), ["Top", "B", "A"])
    }

    func testSearchFindsEverywhere() {
        let m = tree(); m.go(to: [0, 1, 0])
        XCTAssertEqual(m.outline(all: true).filter { m.scene.answers($0.layer, "t") && !$0.layer.isSlide }.map(\.way), [[2], [1, 0], [0, 1, 0], [0, 0]])
        m.pick([row(m, "Deep").id], looking: true); XCTAssertEqual(m.pathNames.suffix(1), ["A"]); XCTAssertEqual(m.selection, row(m, "Deep").id)       // found: it is selected, not only shown
    }

    func testLinkedCopies() {
        let m = tree(); m.linkedCopy(row(m, "A").id); m.unfoldAll()
        XCTAssertEqual(names(m).filter { $0 == "..Bottom" }.count, 2); XCTAssertEqual(Set(m.outline().map(\.id)).count, m.outline().count)
        let both = m.outline().filter { $0.layer.title == "Bottom" }; XCTAssertEqual(m.outline().filter { $0.layer.use != nil }.count, 2)
        m.pick([both[0].id]); XCTAssertEqual(m.trail.count, 2); m.scene.layers[0].d["text"] = .string("Both")
        XCTAssertEqual(m.outline().filter { $0.layer.title == "Both" }.map(\.id), both.map(\.id))
        // one that holds itself is shown once and does not go on for ever
        var s = SceneDoc.blank(); let u = Layer(d: ["type": .string("slide"), "name": .string("Loop"), "use": .string("X"), "duration": .number(2)])
        s.props["shared"] = .object(["X": .object(["layers": .array([.object(u.d)])])]); s.layers = [u]
        m.loadDoc(s); m.unfoldAll(); XCTAssertEqual(names(m), ["Loop", ".Loop"])
    }

    func testAnInsetOfAPanelHasNothingOfItsOwn() {
        let i = slide("Eye", at: 0, [text("x")]); var l = i; l.d["inset"] = .object(["of": .string("A")])
        let m = model([slide("A", at: 0, [text("One")]), l]); m.unfoldAll(); XCTAssertEqual(names(m), ["Eye", "A", ".One"])
    }

    func testOrderChangesOnlyInTheOpenSlide() {
        let m = tree(); m.unfoldAll()      // Top, B, .Two, A, .Deep, ..Bottom, .One
        m.moveRows([0], to: 3); XCTAssertEqual(m.scene.layers.map(\.title), ["A", "Top", "B"])      // under B and all that is in it
        m.undo(); m.moveRows([1], to: 7); XCTAssertEqual(m.scene.layers.map(\.title), ["B", "A", "Top"]); m.undo()
        let was = m.project
        m.moveRows([2], to: 0); XCTAssertEqual(m.project, was)          // it lies in another slide
        m.openSlide(row(m, "A").id)      // its rows are 4...6
        m.moveRows([6], to: 0); m.moveRows([4], to: 3); XCTAssertEqual(m.project, was)      // out of the slide, and over its name
        m.moveRows([6], to: 4); XCTAssertEqual(m.scene.layers.map(\.title), ["Deep", "One"])
    }
}
