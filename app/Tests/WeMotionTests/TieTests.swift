import XCTest
@testable import WeMotion

/// A thing on a word or a beat of the song (Words.swift).
@MainActor
final class TieTests: XCTestCase {
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
    }
    private func file(_ o: [String: Any]) -> String {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tie-\(UUID()).json"); try! JSONSerialization.data(withJSONObject: o).write(to: u); return u.path
    }
    private func line(_ t: String, _ ws: [(String, Double, Double)]) -> [String: Any] {
        ["text": t, "start_s": ws[0].1, "end_s": ws.last!.2, "words": ws.map { ["text": $0.0, "start_s": $0.1, "end_s": $0.2] }]
    }
    private var fine: [[String: Any]] { [line("I'm fine, fine!", [("I'm", 1, 1.2), ("fine,", 1.5, 1.8), ("fine!", 2, 2.4)]), line("Fine by me", [("Fine", 5, 5.5), ("by", 5.6, 5.8), ("me", 6, 30)])] }
    private func song(_ lines: [[String: Any]]?, offset: Double = 10) -> Dict {
        var m: Dict = ["beats": .string(file(["beat_s": (0..<30).map { Double($0) + 0.25 }])), "offset": .number(offset)]
        if let lines { m["song"] = .string(file(["lines": lines])) }; return m
    }
    private func model(_ d: Dict, _ music: Dict) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(60); s.props["music"] = .object(music)
        s.layers = [Layer(d: d.merging(["type": .string("text"), "text": .string("FINE")]) { $1 })]
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; m.selection = m.scene.layers[0].id; return m
    }
    private var addOn: AddOn { AddOn.all.first { $0.id == "tie" }! }
    private func subject(_ m: AppModel) -> Subject { Subject(m, layer: m.scene.layers[0].id) }
    private func add(_ m: AppModel, _ n: Int = 0) { addOn.add(addOn.offers(subject(m))[n], to: subject(m)) }
    private func span(_ m: AppModel) -> [Double] { [m.scene.span(0).lowerBound, m.scene.span(0).upperBound].map { ($0 * 1000).rounded() / 1000 } }

    func testOnAWordAndBack() {
        let m = model(["start": .number(11.6)], song(fine)); XCTAssertEqual(addOn.state(subject(m)), .absent); XCTAssertEqual(addOn.offers(subject(m)).count, 2)
        add(m); XCTAssertEqual(span(m), [11.5, 12.4]); XCTAssertEqual(addOn.state(subject(m)), .on)       // what had no end leaves with the line
        XCTAssertEqual(m.scene.layers[0].pin("start"), ["word": .string("fine"), "line": .string("I'm fine, fine!"), "n": .number(1)])
        var moved = m.scene.song!; moved["offset"] = .number(20); m.scene.props["music"] = .object(moved); XCTAssertEqual(span(m), [21.5, 22.4])      // it moves with the song
        addOn.turn(false, subject(m)); XCTAssertEqual(addOn.state(subject(m)), .off); XCTAssertFalse(m.scene.layers[0].isTied); XCTAssertEqual(span(m), [21.5, 22.4])
        addOn.turn(true, subject(m)); addOn.remove(subject(m)); XCTAssertNil(m.scene.layers[0].d["pin"]); XCTAssertEqual(span(m), [21.5, 22.4])
    }
    func testDraggedFromWordToWord() {
        let m = model(["start": .number(11.4)], song(fine)), id = m.scene.layers[0].id; add(m); let o = m.scene
        m.dragPiece(id, .move, by: 3.45, from: o, snap: 0.1); XCTAssertEqual(span(m), [15, 19]); m.tellFreed(id, since: o); XCTAssertNil(m.news)
        XCTAssertEqual(m.scene.layers[0].pin("end")?["line"], .string("Fine by me"))
        m.dragPiece(id, .move, by: 0.52, from: o, snap: 0.1); XCTAssertEqual(m.scene.layers[0].pin("start")?["n"], .number(2)); XCTAssertEqual(span(m), [12, 12.4])
        m.dragPiece(id, .move, by: 25, from: o, snap: 0.1); XCTAssertNil(m.scene.layers[0].d["pin"]); XCTAssertEqual(span(m), [36.5, 37.4]); m.tellFreed(id, since: o); XCTAssertNotNil(m.news)
        m.dragPiece(id, .trimEnd, by: -0.55, from: o, snap: 0.1); XCTAssertEqual(span(m), [11.5, 11.8]); XCTAssertEqual(m.scene.layers[0].pin("end")?["edge"], .string("end")); XCTAssertNotNil(m.scene.layers[0].pin("start"))
        m.dragPiece(id, .trimEnd, by: 3, from: o, snap: 0.1); XCTAssertEqual(span(m), [11.5, 15.4]); XCTAssertNil(m.scene.layers[0].pin("end")); XCTAssertTrue(m.scene.layers[0].isTied)
    }
    func testAWordThatIsGoneStaysWhereItWas() {
        let m = model(["start": .number(15), "duration": .number(2)], song(fine)); add(m); XCTAssertEqual(span(m), [15, 17])
        m.scene.props["music"] = .object(song([line("Fine with me", [("Fine", 3, 4), ("with", 4, 5), ("me", 5, 6)])], offset: 0))
        XCTAssertEqual(span(m), [15, 17]); XCTAssertNil(m.mark(m.scene.layers[0].pin("start")!)); XCTAssertEqual(addOn.state(subject(m)), .on)      // never another word by itself
        var l = m.scene.layers[0]; l.tie(to: m.nearestSung(3, beat: false)!); m.scene.layers[0] = l; XCTAssertEqual(span(m), [3, 5])
        m.scene.props["music"] = nil; XCTAssertEqual(span(m), [3, 5]); XCTAssertTrue(addOn.isShown(subject(m)))
    }
    func testBeats() {
        let m = model(["start": .number(12), "duration": .number(1)], song(nil)); XCTAssertEqual(addOn.offers(subject(m)).map(\.title), ["On a Beat"])
        add(m); XCTAssertEqual(span(m), [12.25, 13.25]); var l = m.scene.layers[0]; l.setPin("end", ["beat": .number(5)]); m.scene.layers[0] = l; XCTAssertEqual(span(m), [12.25, 14.25])
        m.dragPiece(l.id, .move, by: 3.02, from: m.scene, snap: 0.1); XCTAssertEqual(span(m), [15.25, 17.25]); XCTAssertEqual(m.scene.layers[0].pin("end"), ["beat": .number(8)])
        XCTAssertTrue(addOn.offers(Subject(model([:], [:]), layer: nil)).isEmpty)
    }
    func testInASlideAndAMarkIsNotATie() {
        let m = model(["start": .number(4)], song(fine)); var s = Layer.slide("S", duration: 9, layers: m.scene.layers); s.setStart(10); s.d["from"] = .number(1); m.scene.layers = [s]
        m.openSlide(m.scene.layers[0].id); XCTAssertEqual(WordPicker.lines(m).count, 2); XCTAssertEqual(WordPicker.lines(m, "by me").count, 1)
        add(m); XCTAssertEqual(span(m), [3, 3.4]); m.closeSlides(to: 0); m.dragPiece(m.scene.layers[0].id, .move, by: 1, from: m.scene, snap: 0)
        XCTAssertEqual(m.scene.opened(m.scene.layers[0]).starts, [:]); XCTAssertEqual(m.scene.opened(m.scene.layers[0]).span(0).lowerBound, 2)      // the slide goes, the word is sung when it is sung
        let k = model(["start": .number(4)], song(fine)); k.scene.markers = [Marker(id: 0, t: 6, name: "Drop")]; k.scene.layers[0].setPin("start", ["marker": .string("Drop")])
        XCTAssertEqual(addOn.state(subject(k)), .absent); XCTAssertEqual(span(k)[0], 6)
    }

    /// A slide that is opened has another time 0: its pieces stand on their words there, too, and on the way back.
    func testInAnOpenedSlide() {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(60); s.props["music"] = .object(song(fine))
        let text: Dict = ["type": .string("text"), "text": .string("FINE"), "start": .number(0), "duration": .number(1), "pin": .object(["start": .object(["word": .string("fine"), "line": .string("Fine by me")])])]
        s.layers = [Layer(d: ["type": .string("slide"), "start": .number(14), "duration": .number(5), "layers": .array([.object(text)])])]
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }
        m.openSlide(m.scene.layers[0].id); XCTAssertEqual(m.scene.span(0).lowerBound, 1, accuracy: 0.001)      // sung at 15
        m.closeSlides(to: 0); XCTAssertEqual(m.scene.layers[0].d["layers"]?.array?.first?.object?["start"]?.double ?? -1, 1, accuracy: 0.001)
    }
}
