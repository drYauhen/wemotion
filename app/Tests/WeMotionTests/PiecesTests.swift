import XCTest
@testable import WeMotion

/// Everything on the timeline is a piece with a start and an end, on a track (Pieces.swift, Rows.swift).
@MainActor
final class PiecesTests: XCTestCase {
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
    }
    private func model(_ layers: [Layer], duration: Double = 20) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(duration); s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    private func piece(_ n: String, _ a: Double? = nil, _ long: Double? = nil, _ more: Dict = [:]) -> Layer {
        var d: Dict = ["type": .string("text"), "text": .string(n)]
        d["start"] = a.map { .number($0) }; d["duration"] = long.map { .number($0) }
        return Layer(d: d.merging(more) { $1 })
    }
    private func names(_ m: AppModel) -> [String] { m.scene.layers.map(\.title) }
    private func rows(_ m: AppModel) -> [String: Int] { Dictionary(uniqueKeysWithValues: m.scene.rows.map { (m.scene.layers[$0].title, $1) }) }
    private func id(_ m: AppModel, _ n: String) -> Layer.ID { m.scene.layers.first { $0.title == n }!.id }
    private func span(_ m: AppModel, _ n: String) -> [Double] { let s = m.scene.span(m.scene.layers.firstIndex { $0.title == n }!); return [s.lowerBound, s.upperBound] }

    func testAllKindsShareTracks() {
        var at8 = Layer.slide("S", duration: 3); at8.setStart(8)
        let m = model([piece("Ground"), piece("A", 0, 4), at8, piece("B", 4, 4), piece("Top", 2)])
        XCTAssertEqual(rows(m), ["Ground": 0, "A": 1, "B": 1, "S": 1, "Top": 2])
        XCTAssertEqual(span(m, "Ground"), [0, 20]); XCTAssertEqual(span(m, "Top"), [2, 20])
        XCTAssertNil(m.scene.layers[0].d["track"])
    }

    func testMovedAndTrimmedAtBothEnds() {
        let m = model([piece("A", 2, 6)]), o = m.scene, a = id(m, "A")
        m.dragPiece(a, .move, by: 3, from: o, snap: 0); XCTAssertEqual(span(m, "A"), [5, 11])
        m.dragPiece(a, .move, by: -9, from: o, snap: 0); XCTAssertEqual(span(m, "A"), [0, 6])
        m.dragPiece(a, .trimEnd, by: -2, from: o, snap: 0); XCTAssertEqual(span(m, "A"), [2, 6])
        m.dragPiece(a, .trimStart, by: 1, from: o, snap: 0); XCTAssertEqual(span(m, "A"), [3, 8])
        m.dragPiece(a, .trimStart, by: 50, from: o, snap: 0); XCTAssertEqual(span(m, "A")[1], 8); XCTAssertEqual(span(m, "A")[0], 7.9, accuracy: 0.001)
        m.dragPiece(a, .move, by: 0, from: o, snap: 1); XCTAssertEqual(m.scene, o)
    }

    /// A clip goes on from the same picture, and what was set for a moment stays at it.
    func testWhatIsLeftOfACutPieceStaysAtItsMoment() {
        let m = model([Layer(d: ["type": .string("video"), "name": .string("V"), "src": .string("/no.mp4"), "start": .number(4), "duration": .number(8), "speed": .number(2), "from": .number(1),
                                 "out": .object(["preset": .string("fade"), "at": .number(6)]), "move": .object(["x": .array([.array([.number(0), .number(0)]), .array([.number(3), .number(90)])])]),
                                 "effects": .array([.object(["effect": .string("flash"), "at": .array([.number(2), .number(5)])])])])]), o = m.scene, v = id(m, "V")
        m.dragPiece(v, .trimStart, by: 2, from: o, snap: 0); let d = m.scene.layers[0].d
        XCTAssertEqual(span(m, "V"), [6, 12]); XCTAssertEqual(d["from"], .number(5)); XCTAssertEqual(d["out"]?.object?["at"], .number(4))
        XCTAssertEqual(d["move"]?.object?["x"]?.array?.compactMap { $0.array?[0].double }, [-2, 1]); XCTAssertEqual(d["effects"]?.array?[0].object?["at"], .array([.number(0), .number(3)]))
        m.dragPiece(v, .trimEnd, by: -1, from: o, snap: 0)      // it leaves at its new end
        XCTAssertNil(m.scene.layers[0].d["out"]?.object?["at"]); XCTAssertEqual(m.scene.layers[0].d["out"]?.object?["preset"], .string("fade"))
    }

    func testAPieceWithoutAnEnd() {
        let m = model([piece("A"), Layer(d: ["type": .string("lyrics")])]), o = m.scene, a = id(m, "A")
        m.dragPiece(a, .trimStart, by: 3, from: o, snap: 0); XCTAssertEqual(span(m, "A"), [3, 20]); XCTAssertTrue(m.scene.layers[0].isOpen)
        m.dragPiece(a, .trimEnd, by: -5, from: o, snap: 0); XCTAssertEqual(m.scene.layers[0].d["duration"], .number(15))
        m.dragPiece(a, .move, by: 4, from: o, snap: 0); XCTAssertEqual(span(m, "A"), [4, 24]); XCTAssertEqual(m.scene.duration, 20)
        m.growAfterDrag(); XCTAssertEqual(m.scene.duration, 24)
        m.scene = o; m.dragPiece(o.layers[1].id, .move, by: 4, from: o, snap: 0); XCTAssertEqual(m.scene, o)      // words come when they are sung
        m.dragPiece(o.layers[1].id, .trimStart, by: 4, from: o, snap: 0); XCTAssertEqual(m.scene.layers[1].d["start"], .number(4))
    }

    func testToAnotherTrack() {
        let m = model([piece("A", 0, 5), piece("B", 1, 5), piece("C", 8, 4)]), o = m.scene
        XCTAssertEqual(rows(m), ["A": 0, "B": 1, "C": 0])
        m.dragPiece(id(m, "C"), .move, by: 0, track: 1, from: o, snap: 0)                       // free there
        XCTAssertEqual(rows(m), ["A": 0, "B": 1, "C": 1])
        m.dragPiece(id(m, "A"), .move, by: 0, track: 1, from: o, snap: 0)                       // taken: over it, and drawn over it
        XCTAssertEqual(rows(m), ["C": 0, "B": 1, "A": 2]); XCTAssertLessThan(names(m).firstIndex(of: "B")!, names(m).firstIndex(of: "A")!)
        m.dragPiece(id(m, "B"), .move, by: 0, track: 0, from: o, snap: 0); XCTAssertEqual(rows(m)["B"], 0); XCTAssertEqual(rows(m)["A"], 1)
        m.dragPiece(id(m, "A"), .move, by: 0, track: 2, from: o, snap: 0); XCTAssertGreaterThan(rows(m)["A"]!, rows(m)["B"]!)
        m.dragPiece(id(m, "C"), .move, by: -8, track: 1, from: o, snap: 0)                      // along and up in one go
        XCTAssertEqual(span(m, "C"), [0, 4]); XCTAssertEqual(rows(m), ["A": 0, "B": 1, "C": 2])
        XCTAssertEqual(SceneDoc(json: m.project.json).rows, m.scene.rows)
        m.dragPiece(id(m, "C"), .move, by: 0, track: 0, from: o, snap: 0); XCTAssertEqual(m.scene, o)
    }

    func testPanelsKeepTheirOrder() {
        let m = model([.slide("One", duration: 20), .slide("Two", duration: 20), piece("Words", 0, 5)]); m.scene.props["panels"] = .object([:]); let o = m.scene
        m.dragPiece(id(m, "One"), .move, by: 0, track: 1, from: o, snap: 0); XCTAssertEqual(m.scene, o)
        m.dragPiece(id(m, "Words"), .move, by: 0, track: 0, from: o, snap: 0); XCTAssertEqual(m.scene.layers.filter(\.isSlide).map(\.title), ["One", "Two"])
    }

    func testNewThingsStandAtThePlayhead() {
        let m = model([]); m.time = 6; m.addText(); XCTAssertEqual(m.scene.span(0), 6...11); m.undo()
        m.time = 17; m.addShape(); XCTAssertEqual(m.scene.span(0), 17...20); XCTAssertTrue(m.scene.layers[0].isOpen)
        m.time = 20; m.addText(); XCTAssertEqual(m.scene.span(1), 20...25); XCTAssertEqual(m.scene.duration, 25); m.undo(); XCTAssertEqual(m.scene.duration, 20)
        m.setSong(["audio": .string("x.wav")], on: nil); m.time = 20; m.addText(); XCTAssertEqual(m.scene.duration, 20); XCTAssertEqual(m.scene.span(1), 15...20)
        m.selected = [m.scene.layers[1].id]; m.scene.layers[1].setStart(2); m.scene.layers[1].setDuration(3); m.duplicateSelected()
        XCTAssertEqual(m.scene.span(2), 5...8)
    }

    func testFilesInARow() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-pieces"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
        let files = try ["a.png", "b.png", "c.png"].map { n -> URL in let u = dir.appendingPathComponent(n); try png.write(to: u); return u }
        let m = model([piece("Ground"), Layer(d: ["type": .string("lyrics")])]); m.mode = .animate
        m.drop(files, at: 2, track: 2); XCTAssertEqual(m.scene.layers.filter { $0.type == "image" }.count, 3)
        XCTAssertEqual(["a.png", "b.png", "c.png"].map { span(m, $0) }, [[2, 5], [5, 8], [8, 11]]); XCTAssertEqual(Set(["a.png", "b.png", "c.png"].map { rows(m)[$0]! }).count, 1)
        XCTAssertGreaterThan(rows(m)["a.png"]!, rows(m)["Lyrics"]!); m.undo(); XCTAssertEqual(m.scene.layers.count, 2)
        m.time = 1; m.dropImages(files); XCTAssertEqual(m.scene.layers.last?.type, "lyrics"); XCTAssertEqual(rows(m)["a.png"], 1); m.undo()     // on the canvas: under the lyrics
        m.mode = .edit; m.dropImages(files); XCTAssertEqual(span(m, "a.png"), span(m, "c.png")); XCTAssertEqual(rows(m)["c.png"]! - rows(m)["a.png"]!, 2)
    }

    func testMarksHoldAnyPiece() {
        let m = model([piece("A", 1, 4)]); m.scene.markers = [Marker(id: 0, t: 6, name: "Drop")]; m.time = 15; let o = m.scene
        m.dragPiece(id(m, "A"), .move, by: 4.9, from: o, snap: 0.3); XCTAssertEqual(m.scene.layers[0].pin("start"), ["marker": .string("Drop")])
        m.moveMarker(0, to: 8); XCTAssertEqual(span(m, "A"), [8, 12])
    }

    func testIntoASlideAndBack() {
        let m = model([piece("Ground"), piece("A", 4, 3), piece("B", 7, 3)]); m.selected = [id(m, "A"), id(m, "B")]; m.makeSlide()
        let s = m.scene.layers[1]; XCTAssertEqual(m.scene.span(1), 4...10); XCTAssertEqual(m.scene.opened(s).span(1), 3...6); XCTAssertTrue(m.canUnpack(s))
        m.unpackSlide(s.id); XCTAssertEqual(span(m, "A"), [4, 7]); XCTAssertEqual(span(m, "B"), [7, 10])
    }
}
