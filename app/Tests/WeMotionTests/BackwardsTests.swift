import AVFoundation
import XCTest
@testable import WeMotion

/// A piece that runs from its end to its beginning (`backwards`, Speed.swift). A sound counts like a clip and needs no film to be read.
@MainActor
final class BackwardsTests: XCTestCase {
    private var file = ""
    override func setUp() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
        let u = d.appendingPathComponent("eight-back.wav"); file = u.path
        if !FileManager.default.fileExists(atPath: file) {
            let f = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 64000)!; b.frameLength = 64000
            try AVAudioFile(forWriting: u, settings: f.settings).write(from: b)
        }
    }
    private func model(_ more: Dict = [:], long: Double = 3) -> (AppModel, Layer.ID) {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(20)
        s.layers = [Layer(d: ["type": .string("sound"), "name": .string("A"), "src": .string(file), "start": .number(5), "duration": .number(long), "track": .number(-1)].merging(more) { $1 })]
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return (m, m.scene.layers[0].id)
    }
    private func seen(_ m: AppModel, _ i: Int, _ t: Double) -> Double { m.time = t; return m.secondNow(i) ?? -1 }
    private func n(_ m: AppModel, _ k: String, _ i: Int = 0) -> Double? { m.scene.layers[i].d[k]?.double }

    func testCountsLikeTheEngine() {      // the same numbers as in tests/test_backwards.py
        var p = Pace(points: [.init(at: 2, speed: 1, hold: 3)]); p.back = true
        XCTAssertEqual(p.time(from: 4, to: 0), 7, accuracy: 1e-6); XCTAssertEqual(p.time(from: 2, to: 0), 5, accuracy: 1e-6); XCTAssertEqual(p.time(from: 4, to: 2), 2, accuracy: 1e-6); XCTAssertEqual(p.time(from: 0, to: 4), 0)
        for (t, x) in zip([1.0, 2, 3, 5, 6], [3.0, 2, 2, 2, 1]) { XCTAssertEqual(p.reach(from: 4, after: t), x, accuracy: 1e-6) }; XCTAssertEqual(p.reach(from: 1, after: -5), 3, accuracy: 1e-6)
        var q = Pace(points: [.init(at: 0, speed: 1), .init(at: 2, speed: 2, soft: 0)]); q.back = true
        XCTAssertEqual(q.time(from: 4, to: 0), 3, accuracy: 1e-6); XCTAssertEqual(q.reach(from: 4, after: 2), 1, accuracy: 1e-6); XCTAssertEqual(q.reach(from: 1, after: -2), 4, accuracy: 1e-6)
        XCTAssertEqual(ClipRun(a: 0, b: 4, end: "loop").place(3.5, q), 3, accuracy: 1e-5); XCTAssertEqual(ClipRun(a: 0, b: 4, end: "hold").place(9, q), 0); XCTAssertEqual(ClipRun(a: 0, b: 4, end: "bounce").place(3.5, q), 0.5, accuracy: 1e-5)
    }

    func testTheSamePartInTheSamePlace() {
        for more in [["from": .number(2)], ["from": .number(2), "speed": .number(1.5)], ["from": .number(1), "speed": Pace(points: [.init(at: 1, speed: 1), .init(at: 3, speed: 2)]).json!]] as [Dict] {
            let (m, id) = model(more), was = m.shownPart(0, in: m.scene), span = m.scene.span(0), first = m.scene.layers[0].d
            m.setBackwards([id], true); let now = m.shownPart(0, in: m.scene)
            XCTAssertEqual(now.lowerBound, was.lowerBound, accuracy: 0.003); XCTAssertEqual(now.upperBound, was.upperBound, accuracy: 0.003); XCTAssertEqual(m.scene.span(0), span)
            XCTAssertEqual(seen(m, 0, 5), was.upperBound, accuracy: 0.003); XCTAssertEqual(seen(m, 0, 8), was.lowerBound, accuracy: 0.003)
            m.setBackwards([id], false); XCTAssertEqual(m.scene.layers[0].d["from"]!.double!, first["from"]!.double!, accuracy: 0.003); XCTAssertNil(m.scene.layers[0].d["to"]); XCTAssertNil(m.scene.layers[0].d["backwards"])
        }
        let (m, id) = model(["to": .number(2), "end": .string("loop")], long: 6); m.setBackwards([id], true); XCTAssertEqual(n(m, "to"), 2); XCTAssertEqual(seen(m, 0, 7.5), 1.5, accuracy: 0.001)      // again and again the same part
    }

    /// What is left is seen at the moments where it was before, whatever is cut.
    func testTrimmingAndSplitting() {
        for speed in [nil, .number(2), Pace(points: [.init(at: 1, speed: 1), .init(at: 4, speed: 2)]).json, Pace(points: [.init(at: 4.5, speed: 1, hold: 1)]).json] as [JSONValue?] {
            let (m, id) = model(["backwards": .bool(true), "to": .number(6), "speed": speed ?? .number(1)]), was = [6.5, 7, 7.9].map { seen(m, 0, $0) }
            m.dragPiece(id, .trimStart, by: 1, from: m.scene, snap: 0); for (t, x) in zip([6.5, 7, 7.9], was) { XCTAssertEqual(seen(m, 0, t), x, accuracy: 0.004) }
            m.dragPiece(id, .trimStart, by: -1, from: m.scene, snap: 0); XCTAssertEqual(seen(m, 0, 5), 6, accuracy: 0.004); for (t, x) in zip([6.5, 7, 7.9], was) { XCTAssertEqual(seen(m, 0, t), x, accuracy: 0.004) }
            m.dragPiece(id, .trimEnd, by: 0.5, from: m.scene, snap: 0); XCTAssertEqual(seen(m, 0, 7.9), was[2], accuracy: 0.004); m.dragPiece(id, .trimEnd, by: -0.5, from: m.scene, snap: 0)
            m.selected = [id]; m.time = 6.8; m.split(); XCTAssertEqual(m.scene.layers.count, 2); XCTAssertEqual(seen(m, 0, 6.5), was[0], accuracy: 0.004)
            XCTAssertEqual(seen(m, 1, 7), was[1], accuracy: 0.004); XCTAssertEqual(seen(m, 1, 7.9), was[2], accuracy: 0.004)
        }
    }

    /// One half is turned around: it comes back over what was just seen.
    func testOnlyAHalf() {
        let (m, id) = model(["from": .number(1)], long: 6); m.selected = [id]; m.time = 8; m.split(); let b = m.scene.layers[1].id
        m.setBackwards([b], true); XCTAssertEqual(seen(m, 0, 7), 3, accuracy: 0.001); XCTAssertEqual(seen(m, 1, 8), 7, accuracy: 0.001); XCTAssertEqual(seen(m, 1, 10), 5, accuracy: 0.001)
    }

    func testSlippingStaysInTheFile() {
        let (m, id) = model(["backwards": .bool(true), "to": .number(6)]), o = m.scene
        m.dragPiece(id, .slip, by: 1, from: o, snap: 0); XCTAssertEqual(n(m, "to"), 7)
        m.dragPiece(id, .slip, by: 9, from: o, snap: 0); XCTAssertNil(m.scene.layers[0].d["to"]); XCTAssertEqual(seen(m, 0, 5), 8)
        m.dragPiece(id, .slip, by: -9, from: o, snap: 0); XCTAssertEqual(n(m, "to"), 3)
        let (k, i) = model(["backwards": .bool(true), "from": .number(1), "to": .number(3)]), q = k.scene
        k.dragPiece(i, .slip, by: 2, from: q, snap: 0); XCTAssertEqual(n(k, "from"), 3); XCTAssertEqual(n(k, "to"), 5); k.dragPiece(i, .slip, by: -9, from: q, snap: 0); XCTAssertEqual(n(k, "to"), 2)
    }

    func testSpeedAndLength() {
        let (m, id) = model(["backwards": .bool(true), "to": .number(6)]); m.setSpeed(id, Pace(even: 2)); XCTAssertEqual(m.scene.span(0), 5...8); XCTAssertEqual(seen(m, 0, 5), 6); XCTAssertEqual(seen(m, 0, 7), 2, accuracy: 0.001)
        XCTAssertTrue(m.scene.layers[0].isBackwards); XCTAssertNil(m.tail(m.scene.layers[0], 3)); XCTAssertEqual(m.tail(m.scene.layers[0], 5)!, 3, accuracy: 0.001)
        let (k, i) = model(["backwards": .bool(true), "to": .number(6), "hold_length": .bool(false)]); k.setSpeed(i, Pace(even: 2)); XCTAssertEqual(k.scene.span(0).upperBound, 6.5, accuracy: 0.001)
    }

    func testAShapeGoesAsItIsSeen() {
        for (_, p) in SpeedShapes.own {
            var b = SpeedShapes.fitted(p, to: 0...10, back: true); let f = SpeedShapes.fitted(p, to: 0...10); b.back = true
            for x in stride(from: 0.33, to: 10, by: 0.7) { XCTAssertEqual(b.speed(at: 10 - x), f.speed(at: x), accuracy: 0.02) }
            let again = SpeedShapes.parts(b, of: 0...10); for x in stride(from: 0.033, to: 1, by: 0.07) { XCTAssertEqual(again.speed(at: x), p.speed(at: x), accuracy: 0.02) }
        }
        let soft = Pace(points: [.init(at: 0, speed: 1), .init(at: 0.8, speed: 4, soft: 0.3)]), t = SpeedShapes.turned(soft); for x in stride(from: 0.02, to: 1, by: 0.05) { XCTAssertEqual(t.speed(at: 1 - x), soft.speed(at: x), accuracy: 0.001) }
    }

    func testLockedStaysAndNoSong() {
        let (m, id) = model(["locked": .bool(true)]); m.setBackwards([id], true); XCTAssertFalse(m.scene.layers[0].isBackwards)
        let (k, i) = model(); XCTAssertNil(k.notASong(k.scene.layers[0])); k.setBackwards([i], true); XCTAssertNotNil(k.notASong(k.scene.layers[0]))
    }
}
