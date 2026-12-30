import XCTest
@testable import WeMotion

/// The script, bubbles and the camera (Script.swift, Comic.swift).
@MainActor final class ComicTests: XCTestCase {
    private func doc() -> SceneDoc {
        let bubble = Layer(d: ["type": .string("bubble"), "line": .string("d1"), "in": .object(["delay": .number(2)])])
        let girl = Layer(d: ["type": .string("image"), "name": .string("Girl"), "src": .string("a.png"), "points": .object(["mouth": .array([.number(0.5), .number(0.2)])])])
        var left = Layer.slide("Left", duration: 8, layers: [girl, bubble]); left.setStart(1)
        var page = Layer.slide("Page", duration: 9, layers: [left, .slide("Right", duration: 8)]); page.d["panels"] = .object([:]); page.setStart(3)
        var s = SceneDoc.blank(); s.props["duration"] = nil; s.layers = [page]
        s.props["script"] = .object(["cast": .object(["Nova": .object([:])]), "scenes": .array([.object(["name": .string("One"), "lines": .array([
            .object(["what": .string("They stand.")]), .object(["id": .string("d1"), "who": .string("Nova"), "say": .string("Smile.")]), .object(["id": .string("d7"), "who": .string("Ada"), "say": .string("Always.")])])])])])
        return s
    }
    private func model() -> AppModel { let m = AppModel(); m.joinsCommand = false; m.mouseDown = { false }; m.loadDoc(doc()); m.screen = .editor; return m }

    func testWhereLinesAreSaid() {
        let p = Script.places(doc()); XCTAssertEqual(p["d1"], [Script.Place(path: [0, 0], layer: 1, own: 2, time: 6, slide: "Left")]); XCTAssertNil(p["d7"])
        XCTAssertEqual(Script.freeID(doc().props), "d8")
    }

    func testALineIsWrittenOnce() {
        let m = model(); XCTAssertEqual(Script.words["d1"], "Smile.")
        try? m.agentShow([0, 0], time: 2, select: 1); XCTAssertEqual(m.trail.count, 2); XCTAssertEqual(m.scene.layers[1].title, "Smile.")
        Script.change(&m.scene.props, "d1") { $0["say"] = .string("Smile, please.") }      // from deep inside it reaches the project
        XCTAssertEqual(Script.line(m.project.props, "d1")?["say"], .string("Smile, please.")); XCTAssertEqual(m.scene.layers[1].title, "Smile, please.")
        XCTAssertNil(m.project.layers[0].d["script"]); m.undo(); XCTAssertEqual(Script.line(m.project.props, "d1")?["say"], .string("Smile."))
    }

    func testDeletingALineLeavesTheWords() {
        let m = model(); try? m.agentShow([0, 0], time: 2, select: 1); m.deleteLine("d1")
        XCTAssertNil(Script.line(m.project.props, "d1")); XCTAssertEqual(m.trail.count, 2); XCTAssertNil(m.scene.layers[1].d["line"]); XCTAssertEqual(m.scene.layers[1].d["text"], .string("Smile."))
        m.undo(); XCTAssertEqual(m.project, doc().keepingIDs(of: m.project)); m.deleteLine("d7"); XCTAssertEqual(Script.said(m.project.props).count, 1)
    }

    func testWhoSpeaks() {
        let left = doc().opened(doc().opened(doc().layers[0]).layers[0]), page = doc().opened(doc().layers[0])
        XCTAssertEqual(Speaker.all(in: left).map(\.id), ["Girl"]); XCTAssertEqual(Set(Speaker.all(in: page).map(\.id)), ["Left", "Left > Girl", "Right"])
        XCTAssertEqual(Speaker.guess("Nova", Speaker.all(in: left))?.1, "mouth")      // the only mouth there is
        let two = [Speaker(way: ["Bar"], points: ["mouth", "nova"]), Speaker(way: ["Ada"], points: ["mouth"])]
        XCTAssertEqual(Speaker.guess("Nova", two)?.1, "nova"); XCTAssertEqual(Speaker.guess("Ada", two)?.0.way, ["Ada"]); XCTAssertNil(Speaker.guess("Host", two))
        let rope = [Speaker(way: ["Nova on the rope"], points: ["mouth"])]; XCTAssertNil(Speaker.guess("Ada", rope, cast: ["Ada", "Nova"])); XCTAssertEqual(Speaker.guess("Nova", rope, cast: ["Ada", "Nova"])?.1, "mouth")
    }

    func testABubbleIsALayerOfItsOwn() {
        let m = model(); try? m.agentShow([0, 0], time: 2, select: nil); m.findingSpot = true; m.addBubble("d1"); let d = m.scene.layers.last!.d
        XCTAssertEqual(d["type"], .string("bubble")); XCTAssertEqual(d["kind"], .string("speech")); XCTAssertEqual(d["to"], .string("Girl")); XCTAssertEqual(d["point"], .string("mouth")); XCTAssertEqual(m.scene.layers.last?.title, "Smile."); XCTAssertEqual(m.scene.layers.last?.icon, "bubble.left")
        let s = Subject(m, layer: m.scene.layers.last!.id); XCTAssertTrue(s.isPlaced); XCTAssertNil(AddOn.all.first { $0.id == "bubble" }); XCTAssertFalse(AddOn.all.first { $0.id == "stroke" }!.isOffered(s))
        XCTAssertEqual(RouteFields.targets(doc().opened(doc().layers[0])), ["Left", "Right"])
    }
}
