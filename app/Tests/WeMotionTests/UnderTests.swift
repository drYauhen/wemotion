import XCTest
@testable import WeMotion

/// ⌥-clicks on the canvas: from the frontmost layer down to the last one.
@MainActor
final class UnderTests: XCTestCase {
    private func model() -> (AppModel, [Layer.ID]) {
        let m = AppModel(); var s = SceneDoc.blank()
        s.layers = ["Bottom", "Middle", "Top", "Aside"].map { Layer(d: ["type": .string("shape"), "name": .string($0), "position": .array([.number(500), .number(500)])]) }
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false
        let all = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        m.layout = [CGRect(x: 400, y: 400, width: 200, height: 200), all, all, CGRect(x: 0, y: 0, width: 50, height: 50)].map { LayerBox(box: $0, units: [$0], sliced: false) }
        return (m, m.scene.layers.map(\.id))
    }
    private let p = CGPoint(x: 500, y: 500)

    func testGoesDownAndAroundAgain() {
        let (m, id) = model()
        m.select(at: p); XCTAssertEqual(m.selection, id[2]); XCTAssertNil(m.reached)
        m.selectUnder(at: p); XCTAssertEqual(m.selection, id[1]); XCTAssertEqual(m.reached, Reached(id: id[1], n: 2, of: 3))
        m.selectUnder(at: p); XCTAssertEqual(m.selection, id[0])
        m.selectUnder(at: p); XCTAssertEqual(m.selection, id[2]); XCTAssertEqual(m.reached?.n, 1)
        m.selection = id[3]; XCTAssertNil(m.reached)
        m.select(at: p); XCTAssertEqual(m.selection, id[2])       // an ordinary click takes the top one, as ever
        m.selectUnder(at: CGPoint(x: 2000, y: 0)); XCTAssertNil(m.selection)
    }

    func testPressesOfTheMouse() {
        let (m, id) = model(); var alt = false; m.optionDown = { alt }
        func click() { m.pressCanvas(at: p); m.releaseCanvas() }
        click(); XCTAssertEqual(m.selection, id[2]); click(); XCTAssertEqual(m.selection, id[2]); XCTAssertNil(m.reached)
        alt = true; click(); XCTAssertEqual(m.selection, id[1]); click(); XCTAssertEqual(m.selection, id[0])
        // a drag moves what is covered, and the click after it goes on
        m.pressCanvas(at: p); XCTAssertEqual(m.selection, id[0]); m.dragCanvas(by: CGSize(width: 10, height: 0)); m.releaseCanvas()
        XCTAssertEqual(m.selection, id[0]); XCTAssertEqual(m.scene.layers[0].d["position"], .array([.number(510), .number(500)]))
        click(); XCTAssertEqual(m.selection, id[2])
        m.selection = id[3]; click(); XCTAssertEqual(m.selection, id[2])      // from elsewhere: the top one, not two at once
        m.selection = id[0]; alt = false; click(); XCTAssertEqual(m.selection, id[2]); XCTAssertNil(m.reached)
    }

    func testPassesOverLockedAndHidden() {
        let (m, id) = model(); m.toggle(.locked, [id[1]])
        XCTAssertEqual(m.stack(at: p).map(\.0), [id[2], id[0]])
        m.toggle(.hidden, [id[2]]); XCTAssertEqual(m.stack(at: p).map(\.0), [id[0]])
    }
}
