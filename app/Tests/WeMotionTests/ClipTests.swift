import XCTest
@testable import WeMotion

/// Inside a clip, and a piece that is longer than its clip (Clip.swift).
@MainActor
final class ClipTests: XCTestCase {
    private var file: URL!
    override func setUp() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
        file = d.appendingPathComponent("wemotion-inside-\(UUID().uuidString).mp4"); try await PiecesTests.clip(file, frames: 40)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: file) }
    private func model(_ from: Double, _ long: Double, _ more: Dict = [:], props: Dict = [:]) -> (AppModel, Layer.ID) {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(30); s.props.merge(props) { $1 }
        s.layers = [Layer(d: ["type": .string("video"), "name": .string("V"), "src": .string(file.path), "start": .number(2), "from": .number(from), "duration": .number(long)].merging(more) { $1 })]
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return (m, m.scene.layers[0].id)
    }
    private func end(_ m: AppModel) -> String? { m.scene.layers[0].d["end"]?.string }

    func testInAndOut() {
        let (m, v) = model(1, 1.5), whole = m.fileLength(m.scene.layers[0])!, was = m.project; m.time = 3
        m.openThing(v); XCTAssertEqual(m.clipOpen, v); XCTAssertEqual(m.clipTime, 2, accuracy: 0.01); XCTAssertEqual(m.pathNames.last, "V"); XCTAssertFalse(m.canSplit(v))
        m.show(second: whole - 0.2, of: v); XCTAssertEqual(m.clipTime, whole - 0.2, accuracy: 0.001); XCTAssertEqual(m.time, 3)      // also where it is dark
        m.show(second: 1.25, of: v); m.closeClip(); XCTAssertNil(m.clipOpen); XCTAssertNil(m.clipPlayer); XCTAssertEqual(m.time, 2.25, accuracy: 0.01); XCTAssertEqual(m.project, was)
        m.openThing(v); m.selected = []; XCTAssertNil(m.clipOpen)
        m.openThing(v); m.mode = .video; XCTAssertNil(m.clipOpen); m.mode = .animate
        m.openThing(v); m.closeSlides(to: 0); XCTAssertNil(m.clipOpen)
    }
    func testACurveOverTheWholeFile() {
        let (m, v) = model(1, 1), whole = m.fileLength(m.scene.layers[0])!; m.openThing(v)
        m.giveSpeed(Pace(points: [.init(at: 0, speed: 1), .init(at: 1, speed: 2)]), to: [v])
        let p = m.scene.layers[0].pace.points; XCTAssertEqual(p[0].at, 0); XCTAssertEqual(p[1].at, whole, accuracy: 0.001)
        XCTAssertEqual(m.scene.span(0), 2...3); XCTAssertEqual(m.scene.layers[0].d["from"], .number(1)); XCTAssertEqual(m.clipOpen, v)
        m.undo(); XCTAssertNil(m.scene.layers[0].d["speed"]); XCTAssertEqual(m.clipOpen, v)
    }
    func testTheLastPictureStays() {
        let (m, v) = model(1, 1.5); m.setSpeed(v, Pace(even: 4)); XCTAssertEqual(m.scene.span(0), 2...3.5); XCTAssertEqual(end(m), "hold"); XCTAssertNotNil(m.tail(m.scene.layers[0], 1.5))
        let (n, w) = model(1, 1.5); let o = n.scene; n.dragPiece(w, .trimEnd, by: 6, from: o, snap: 0); XCTAssertEqual(end(n), "hold")
        n.dragPiece(w, .trimEnd, by: 7, from: o, snap: 0); XCTAssertEqual(end(n), "hold"); n.dragPiece(w, .trimEnd, by: 0.1, from: o, snap: 0); XCTAssertNil(end(n))
        let (l, x) = model(1, 9); l.setSpeed(x, Pace(even: 2)); XCTAssertNil(end(l)); XCTAssertNil(l.tail(l.scene.layers[0], 9))      // it began again before and goes on
        let (k, y) = model(1, 1.5, ["end": .string("loop")]); k.setSpeed(y, Pace(even: 4)); XCTAssertEqual(end(k), "loop")
    }
}
