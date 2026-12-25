import AVFoundation
import XCTest
@testable import WeMotion

/// The speed of a clip, plain or a curve (Speed.swift, SpeedCurve.swift).
@MainActor
final class SpeedTests: XCTestCase {
    private var file = ""
    override func setUp() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
        let u = d.appendingPathComponent("eight.wav"); file = u.path      // eight seconds, read as the length of a sound
        if !FileManager.default.fileExists(atPath: file) {
            let f = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 64000)!; b.frameLength = 64000
            try AVAudioFile(forWriting: u, settings: f.settings).write(from: b)
        }
    }
    private func model(_ layers: [Layer], duration: Double? = 20) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = duration.map { .number($0) }; s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    /// A sound counts like a clip, and its length can be read without a video.
    private func piece(_ n: String, _ a: Double, _ long: Double, _ more: Dict = [:]) -> Layer {
        Layer(d: ["type": .string("sound"), "name": .string(n), "src": .string(file), "start": .number(a), "duration": .number(long), "track": .number(-1)].merging(more) { $1 })
    }
    private func ends(_ m: AppModel, _ i: Int = 0) -> [Double] { let s = m.scene.span(i); return [s.lowerBound, s.upperBound] }
    private let jump = Pace(points: [.init(at: 0, speed: 1), .init(at: 2, speed: 2, soft: 0)])

    func testCountsLikeTheEngine() {      // the same numbers as in tests/test_pace.py
        XCTAssertEqual(jump.time(from: 0, to: 4), 3, accuracy: 1e-6); XCTAssertEqual(jump.time(from: 1, to: 4), 2, accuracy: 1e-6)
        XCTAssertEqual(jump.reach(from: 0, after: 2.5), 3, accuracy: 1e-6); XCTAssertEqual(jump.reach(from: 3, after: -1.5), 1, accuracy: 1e-6)
        let p = Pace(points: [.init(at: 3, speed: 1), .init(at: 1, speed: 1), .init(at: 2, speed: 3)])
        XCTAssertEqual([0, 1, 1.5, 2, 2.5, 3, 9].map { p.speed(at: $0) }, [1, 1, 2, 3, 2, 1, 1])
        XCTAssertEqual(Pace(p.json), p); XCTAssertNil(Pace(even: 1).json); XCTAssertEqual(Pace(even: 1.35).json, .number(1.35))
        XCTAssertEqual(p.reach(from: 0.5, after: p.time(from: 0.5, to: 3.7)), 3.7, accuracy: 1e-3)
    }

    func testThePieceBecomesShorterAndLongerAndBack() {
        let m = model([piece("A", 2, 6, ["hold_length": .bool(false)]), piece("B", 12, 3)]), a = m.scene.layers[0].id
        m.setSpeed(a, Pace(even: 2)); XCTAssertEqual(ends(m), [2, 5]); XCTAssertEqual(ends(m, 1), [12, 15])
        m.setSpeed(a, Pace(even: 1)); XCTAssertEqual(ends(m), [2, 8]); XCTAssertNil(m.scene.layers[0].d["speed"])
        m.setSpeed(a, jump); XCTAssertEqual(ends(m)[1], 6, accuracy: 0.002)
        // a slower one ends where the next one begins, and is whole again when it is faster
        m.setSpeed(a, Pace(even: 0.5)); XCTAssertEqual(ends(m), [2, 12]); XCTAssertEqual(m.scene.layers[0].d["full_length"], .number(12)); XCTAssertEqual(ends(m, 1), [12, 15])
        m.setSpeed(a, Pace(even: 1)); XCTAssertEqual(ends(m)[1], 8, accuracy: 0.002); XCTAssertNil(m.scene.layers[0].d["full_length"])
        // trimmed by hand it shows less, and that is what counts from then on
        m.setSpeed(a, Pace(even: 0.5)); m.dragPiece(a, .trimEnd, by: -4, from: m.scene, snap: 0); m.setSpeed(a, Pace(even: 1)); XCTAssertEqual(ends(m)[1], 5, accuracy: 0.002)
    }

    func testTheLengthStays() {
        let m = model([piece("A", 0, 6, ["from": .number(1)])]), a = m.scene.layers[0].id
        m.setSpeed(a, Pace(even: 3)); XCTAssertEqual(ends(m), [0, 6]); XCTAssertEqual(m.scene.layers[0].d["from"], .number(1))
        XCTAssertEqual(m.tail(m.scene.layers[0], 6)!, 7.0 / 3, accuracy: 0.001)      // the rest is silent
        m.holdLength(a, false); m.setSpeed(a, Pace(even: 6)); XCTAssertEqual(ends(m)[1], 4.833, accuracy: 0.002)
        m.holdLength(a, true); XCTAssertNil(m.scene.layers[0].d["hold_length"])
    }

    func testLoopsStayWhole() {
        let r = ClipRun(a: 0, b: 4, end: "loop"), one = Pace(even: 1)
        XCTAssertEqual(r.length(8, one, jump), 6, accuracy: 1e-5); XCTAssertEqual(r.length(10, one, jump), 8, accuracy: 1e-5); XCTAssertEqual(r.length(8, jump, one), 10, accuracy: 1e-4)
        XCTAssertEqual(ClipRun(a: 0, b: 4, end: "bounce").length(6, one, jump), 4, accuracy: 1e-5)      // and half of the way back
        XCTAssertEqual(ClipRun(a: 0, b: 4, end: "hold").length(5, one, jump), 4, accuracy: 1e-5)
        XCTAssertEqual(r.place(3.5, jump), 0.5, accuracy: 1e-5); XCTAssertEqual(ClipRun(a: 0, b: 4, end: "hold").place(9, jump), 4)
    }

    /// Everything while the mouse is held counts from where it was pressed, so there and back is where it was.
    func testADragDoesNotPileUp() {
        let m = model([piece("A", 0, 6, ["hold_length": .bool(false)]), piece("B", 7, 2)]), a = m.scene.layers[0].id, was = [ends(m), ends(m, 1)]; m.mouseDown = { true }
        for k in stride(from: 1.0, through: 0.2, by: -0.05) { m.setSpeed(a, Pace(even: k)) }
        XCTAssertEqual(ends(m), [0, 7]); for k in stride(from: 0.2, through: 3, by: 0.1) { m.setSpeed(a, Pace(even: k)) }
        m.setSpeed(a, Pace(even: 1)); XCTAssertEqual([ends(m), ends(m, 1)], was); XCTAssertNil(m.scene.layers[0].d["full_length"]); m.speedOrigin = nil
    }

    func testCuttingAndSlippingFollowTheCurve() {
        var l = piece("A", 0, 3, ["speed": jump.json!]); l.cutHead(2.5); XCTAssertEqual(l.d["from"]!.double!, 3, accuracy: 0.001)
        l.cutHead(-1.5); XCTAssertEqual(l.d["from"]!.double!, 1, accuracy: 0.001)
        let m = model([piece("A", 0, 5, ["speed": jump.json!])]); m.time = 2.5; m.selected = [m.scene.layers[0].id]; m.split()
        XCTAssertEqual(m.scene.layers.count, 2); XCTAssertEqual(m.scene.layers[1].d["from"]!.double!, 3, accuracy: 0.001); XCTAssertEqual(m.scene.layers[1].d["speed"], jump.json)
        var s = piece("B", 0, 2, ["speed": jump.json!]); m.slip(&s, by: -1, long: 2); XCTAssertEqual(s.d["from"]!.double!, 1, accuracy: 0.001)
        m.slip(&s, by: -50, long: 2); XCTAssertEqual(s.d["from"]!.double!, 4, accuracy: 0.001)      // two seconds at double speed before its end
        XCTAssertEqual(m.naturalLength(piece("C", 0, 1, ["speed": jump.json!]))!, 5, accuracy: 0.001)
    }

    func testStops() {      // the same numbers as in tests/test_pace.py
        let p = Pace(points: [.init(at: 2, speed: 1, hold: 3)]), two = Pace(points: [.init(at: 1, speed: 2, hold: 1), .init(at: 3, speed: 2, hold: 2)])
        XCTAssertEqual(p.time(from: 0, to: 4), 7, accuracy: 1e-6); XCTAssertEqual(two.time(from: 0, to: 4), 5, accuracy: 1e-6); XCTAssertEqual(p.time(from: 0, to: 2), 2, accuracy: 1e-6)
        for (t, x) in [(1.5, 1.5), (2, 2), (4.9, 2), (5.5, 2.5)] { XCTAssertEqual(p.reach(from: 0, after: t), x, accuracy: 1e-6) }
        XCTAssertEqual(two.reach(from: 0, after: 2), 2, accuracy: 1e-6); XCTAssertEqual(p.reach(from: 3, after: -2), 2); XCTAssertEqual(p.reach(from: 3, after: -4.5), 1.5, accuracy: 1e-6)
        XCTAssertEqual(Pace(p.json), p); XCTAssertEqual(p.json, .object(["points": .array([.array([.number(2), .number(1), .number(1), .number(3)])])])); XCTAssertTrue(p.isSteady); XCTAssertFalse(jump.isSteady)
        // longer by the stop when the length follows the speed, and back; the end may lie in the stop
        let r = ClipRun(a: 0, b: 8, end: "hold"), one = Pace(even: 1)
        XCTAssertEqual(r.length(6, one, p), 9, accuracy: 1e-5); XCTAssertEqual(r.length(9, p, one), 6, accuracy: 1e-5); XCTAssertEqual(r.length(3, p, p), 3, accuracy: 1e-5)
    }

    func testCuttingInAStop() {
        let p = Pace(points: [.init(at: 2, speed: 1, hold: 3)]), m = model([piece("A", 0, 8, ["speed": p.json!])]); m.time = 3; m.selected = [m.scene.layers[0].id]; m.split()
        let b = m.scene.layers[1]; XCTAssertEqual(m.scene.layers[0].pace, p); XCTAssertEqual(b.d["from"], .number(2)); XCTAssertEqual(b.pace.points[0].hold, 2, accuracy: 0.001)      // 1 s of it was before the cut
        for t in [3.5, 4.9, 6.0, 7.5] { XCTAssertEqual(m.clipRun(b).place(t - 3, b.pace), ClipRun(a: 0, b: 8, end: "hold").place(t, p), accuracy: 0.002) }
        var l = piece("B", 0, 3, ["from": .number(3), "speed": p.json!]); l.cutHead(-2.5); XCTAssertEqual(l.d["from"], .number(2)); XCTAssertEqual(l.pace.points[0].hold, 1.5, accuracy: 0.001)
        l = piece("C", 0, 3, ["from": .number(3), "speed": p.json!]); l.cutHead(-4.5); XCTAssertEqual(l.d["from"]!.double!, 1.5, accuracy: 0.001); XCTAssertEqual(l.pace, p)
    }

    func testPointsAreExactAndKeepTheirOrder() {
        let p = Pace(points: [.init(at: 1, speed: 1), .init(at: 2, speed: 2), .init(at: 3, speed: 1)]), all = 0.0...8.0
        XCTAssertEqual(SpeedPlot.moved(p, 1, at: 2.204, speed: 1.352, within: all).points[1], .init(at: 2.2, speed: 1.35))
        XCTAssertEqual(SpeedPlot.moved(p, 1, at: 9, speed: 0.97, within: all).points[1], .init(at: 2.99, speed: 0.97))      // it does not stick to 1
        let (q, n) = SpeedPlot.adding(Pace(even: 1.35), at: 2)!; XCTAssertEqual(n, 0); XCTAssertEqual(q.points, [.init(at: 2, speed: 1.35)]); XCTAssertNil(SpeedPlot.adding(q, at: 2.001))
        for v in [0.1, 0.8, 1, 1.35, 10] { XCTAssertEqual(SpeedPlot.speed(SpeedPlot.y(v, 150), 150), v, accuracy: 1e-9) }
        XCTAssertEqual(ExactField.parse("1,35"), 1.35); XCTAssertEqual(ExactField.parse(" 1.35"), 1.35); XCTAssertNil(ExactField.parse("1.3x")); XCTAssertEqual(ExactField.write(1.35), "1.35")
    }

    func testCurvesGoToOtherClips() throws {
        let m = model([piece("A", 0, 4), piece("B", 4, 2, ["from": .number(3)])]); let r = m.shownPart(1, in: m.scene); XCTAssertEqual(r, 3...5)
        let parts = SpeedShapes.parts(jump, of: 0...4); XCTAssertEqual(parts.points.map(\.at), [0, 0.5]); XCTAssertEqual(SpeedShapes.fitted(parts, to: r).points.map(\.at), [3, 4])
        m.giveSpeed(jump, to: Set(m.scene.layers.map(\.id))); XCTAssertNil(m.scene.layers[0].d["speed"])      // sounds take no curve
        let d = m.libraryDir; try SpeedShapes.save([("Mine", parts)], d); XCTAssertEqual(SpeedShapes.saved(d).first?.pace, parts); try SpeedShapes.save([], d); XCTAssertTrue(SpeedShapes.saved(d).isEmpty)
    }

    func testRemovingTheLastPointLeavesItsSpeed() {
        var l = piece("V", 0, 3, ["speed": Pace(points: [.init(at: 1, speed: 2)]).json!]); l.d["type"] = .string("video"); l.d["track"] = nil
        let m = model([l]); m.selected = [m.scene.layers[0].id]; m.speedPoint = 0; m.removeSpeedPoint()
        XCTAssertEqual(m.scene.layers[0].d["speed"], .number(2)); XCTAssertNil(m.speedPoint)
    }
}
