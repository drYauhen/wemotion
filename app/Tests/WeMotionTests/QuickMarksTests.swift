import XCTest
@testable import WeMotion

@MainActor
final class QuickMarksTests: XCTestCase {
    private func model() -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.layers = [.slide("A", duration: 4, layers: [.slide("Deep", duration: 4)]), .slide("B", duration: 4)]; s.layers[1].setStart(4)
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; m.waiting = nil; return m
    }

    func testNumbersGoThroughTheWholeProject() {
        let m = model(), start = m.project; m.time = 1; m.addQuickMark(); m.openSlide(m.scene.layers[0].id); m.waiting = nil
        m.time = 0.5; m.addQuickMark(); m.addQuickMark(at: 2)
        XCTAssertEqual(m.scene.quickMarks.map(\.n), [2, 3]); m.deleteQuickMark(2); XCTAssertEqual(m.scene.quickMarks, [QuickMark(n: 3, t: 2)])      // 3 stays 3
        m.closeSlides(to: 0); XCTAssertEqual(m.scene.quickMarks.map(\.n), [1]); m.addQuickMark(); XCTAssertEqual(m.scene.quickMarks.map(\.n), [1, 4])
        XCTAssertEqual(m.scene.opened(m.scene.layers[0]).quickMarks.map(\.n), [3])
        m.openSlide(m.scene.layers[0].id); m.deleteAllQuickMarks()
        XCTAssertFalse(m.hasQuickMarks); XCTAssertEqual(m.trail.count, 1); m.addQuickMark(at: 1); XCTAssertEqual(m.scene.quickMarks.map(\.n), [1])     // begins again
        m.undo(); m.undo(); XCTAssertEqual(m.project.json.quickNumbers.sorted(), [1, 3, 4])
        while m.canUndo { m.undo() }; XCTAssertEqual(m.project.json, start.json)
    }

    func testAMarkInterruptsNothing() {
        let m = model(); m.mode = .animate; m.playing = true; let drawn = m.activeJSON, video = m.videoKey
        m.addQuickMark(); m.openSlide(m.scene.layers[0].id); m.playing = true; m.addQuickMark(at: 1); m.closeSlides(to: 0)
        XCTAssertEqual(m.activeJSON, drawn); XCTAssertEqual(m.videoKey, video); XCTAssertNotNil(m.project.json["quick_marks"])
        m.playing = true; m.addQuickMark(at: 3); XCTAssertTrue(m.playing); m.playing = false
    }

    /// The picture of a mark: kept when it is set, gone with it, back with ⌘Z; other files in the folder are left alone.
    func testItsPictureGoesWithIt() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString); try fm.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? fm.removeItem(at: dir) }
        let m = model(); m.projectDir = dir; m.mode = .animate; m.time = 1
        m.previewImage = NSImage(size: NSSize(width: 1920, height: 1080), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        let d = dir.appendingPathComponent("marks"), files = { ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).sorted() }
        m.addQuickMark(); m.syncMarkPictures(); XCTAssertEqual(files(), ["1 at 1.000 s.jpg"])
        let p = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: d.appendingPathComponent("1 at 1.000 s.jpg")))); XCTAssertEqual(p.pixelsWide, 640); XCTAssertEqual(p.pixelsHigh, 360)
        let corner = try XCTUnwrap(p.colorAt(x: 3, y: 3)), middle = try XCTUnwrap(p.colorAt(x: 320, y: 180)); XCTAssertGreaterThan(corner.blueComponent, 0.7); XCTAssertGreaterThan(middle.redComponent, 0.7)      // the number is at the top left
        try Data().write(to: d.appendingPathComponent("mine.jpg"))
        m.deleteQuickMark(1); m.syncMarkPictures(); XCTAssertEqual(files(), ["mine.jpg"]); m.undo(); m.syncMarkPictures(); XCTAssertEqual(files(), ["1 at 1.000 s.jpg", "mine.jpg"])
        m.moveQuickMark(1, to: 2); m.syncMarkPictures(); XCTAssertEqual(files(), ["mine.jpg"])      // what was seen belongs to the old second
        m.addQuickMark(at: 3); m.syncMarkPictures(); XCTAssertEqual(files(), ["mine.jpg"])      // not under the playhead: drawn when it is asked for
    }

    /// In Video mode it is the frame of the video.
    func testItsPictureOutOfTheVideo() async throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString); try fm.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? fm.removeItem(at: dir) }
        let u = dir.appendingPathComponent("v.mp4"), p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.environment = EnginePaths.environment
        p.arguments = ["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=red:s=320x180:r=24:d=2", "-f", "lavfi", "-i", "color=lime:s=320x180:r=24:d=2", "-filter_complex", "concat=n=2", "-pix_fmt", "yuv420p", u.path]
        try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0)
        let m = model(); m.projectDir = dir; m.films[[]] = Film(url: u, scene: m.videoKey, range: nil, percent: 50); m.mode = .video
        m.addQuickMark(at: 1); m.addQuickMark(at: 3); m.syncMarkPictures(); let d = dir.appendingPathComponent("marks")
        for _ in 0..<100 where ((try? fm.contentsOfDirectory(atPath: d.path))?.count ?? 0) < 2 { try await Task.sleep(nanoseconds: 50_000_000) }
        let a = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: d.appendingPathComponent("1 at 1.000 s.jpg")))?.colorAt(x: 160, y: 90)), b = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: d.appendingPathComponent("2 at 3.000 s.jpg")))?.colorAt(x: 160, y: 90))
        XCTAssertGreaterThan(a.redComponent, 0.7); XCTAssertGreaterThan(b.greenComponent, 0.7); XCTAssertLessThan(b.redComponent, 0.5)
    }

    func testAlsoInALockedSlide() {
        let m = model(); m.scene.layers[0].set(.locked, true); m.openSlide(m.scene.layers[0].id); m.addQuickMark(at: 1)
        XCTAssertNil(m.lockNews); XCTAssertEqual(m.scene.quickMarks.count, 1); XCTAssertEqual(m.project.json.quickNumbers, [1])
    }

    func testANumberIsThereOnce() {
        let m = model(), a = m.scene.layers[0].id; m.openSlide(a); m.addQuickMark(at: 1); m.addQuickMark(at: 3); m.closeSlides(to: 0)
        m.selection = a; m.duplicateSelected(); XCTAssertEqual(m.project.json.quickNumbers.sorted(), [1, 2]); m.undo()
        m.selection = a; m.time = 2; m.split(); XCTAssertEqual(m.project.json.quickNumbers.sorted(), [1, 2])
        XCTAssertEqual(m.scene.layers.prefix(2).map { $0.d.quickMarks.map(\.n) }, [[1], [2]]); m.undo()
        m.unpackSlide(a); XCTAssertEqual(m.scene.quickMarks, [QuickMark(n: 1, t: 1), QuickMark(n: 2, t: 3)])
    }

    func testACommentAndAMarkOfAnAgent() {
        let m = model(); var s = m.scene; s.quickMarks = [QuickMark(n: 1, t: 1, text: "The scooter is small", by: "Claude")]
        m.agentApply(s, by: "Claude", summary: "1 mark to look at"); XCTAssertEqual(m.scene.quickMarks, s.quickMarks); XCTAssertEqual(m.scene.quickMarks[0].color, .orange)
        m.addQuickMark(at: 2); XCTAssertEqual(m.scene.quickMarks[1], QuickMark(n: 2, t: 2)); XCTAssertEqual(m.scene.quickMarks[1].color, .blue)
        m.setQuickMark(2, text: "  too dark \n"); m.moveQuickMark(1, to: 1.5)
        XCTAssertEqual(m.scene.quickMarks, [QuickMark(n: 1, t: 1.5, text: "The scooter is small", by: "Claude"), QuickMark(n: 2, t: 2, text: "too dark")])
        XCTAssertEqual(SceneDoc(json: m.project.json).quickMarks, m.scene.quickMarks)
        m.setQuickMark(2, text: " "); XCTAssertNil(m.scene.quickMarks[1].text); m.undo(); XCTAssertEqual(m.scene.quickMarks[1].text, "too dark")
        m.deleteQuickMark(1); XCTAssertEqual(m.scene.quickMarks.map(\.n), [2]); m.undo(); XCTAssertEqual(m.scene.quickMarks.count, 2)
    }

    func testAnAgentSeesTheNumbers() async throws {
        let m = model(); m.addQuickMark(at: 1); m.addQuickMark(at: 2); let s = try await m.agentAnswer(["cmd": "state"]); XCTAssertEqual(s["quick_marks"] as? [Int], [1, 2])
    }
}

@MainActor
final class TroublesTests: XCTestCase {
    private func model() -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.layers = [.slide("A", duration: 4), .slide("B", duration: 4)]; s.layers[1].setStart(4)
        s.layers[1].d["transition"] = .object(["preset": .string("push"), "duration": .number(1), "params": .object(["from": .string("bottom")])])
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; m.waiting = nil; m.mode = .animate; return m
    }
    private let bad = EngineError.frame("Transition: wrong", key: "k")

    func testItStopsOnceForEach() {
        let m = model(), scene = m.activeJSON
        m.playing = true; m.time = 4.3; m.met(bad, at: 4.2, in: scene)
        XCTAssertFalse(m.playing); XCTAssertEqual(m.time, 4.2); XCTAssertEqual(m.stuckHere?.text, "Transition: wrong"); XCTAssertEqual(m.troublesHere.map(\.t), [4.2])
        m.time = 1; m.drew(at: 1); XCTAssertNotNil(m.stuckHere)                                              // the strip stays while somebody looks around
        m.playing = true; m.met(bad, at: 4.4, in: scene); XCTAssertTrue(m.playing); XCTAssertEqual(m.troubles.count, 1)      // on past the same
        m.met(EngineError.frame("Another", key: "k2"), at: 6, in: scene); XCTAssertFalse(m.playing); XCTAssertEqual(m.stuck?.text, "Another"); XCTAssertEqual(m.troubles.count, 2)
        m.playing = true; m.met(bad, at: 4.2, in: m.scene.layers[0].d); XCTAssertFalse(m.playing)           // another version of the scene
        m.drew(at: 4.2); XCTAssertNil(m.stuck); XCTAssertEqual(m.troubles.map(\.key), ["k2"])               // repaired
        m.openSlide(m.scene.layers[0].id); XCTAssertTrue(m.troublesHere.isEmpty); m.closeSlides(to: 0); XCTAssertEqual(m.troublesHere.count, 1)
    }

    func testNobodyIsStoppedWhileLooking() {
        let m = model(); m.playing = false; m.time = 4.4; m.met(bad, at: 4.2, in: m.activeJSON); XCTAssertEqual(m.time, 4.4); XCTAssertNil(m.stuck); XCTAssertEqual(m.troubles.count, 1)
    }

    func testTheEngineSaysItInWordsAndItIsGoneWhenRepaired() async throws {
        let m = model(); defer { m.server.stop(); m.helper.stop() }
        m.time = 4.3; m.schedulePreview()
        for _ in 0..<150 where m.troubles.isEmpty { try await Task.sleep(nanoseconds: 100_000_000) }
        let x = try XCTUnwrap(m.troublesHere.first); XCTAssertTrue(x.text.contains("did you mean `down`"), x.text); XCTAssertTrue(x.text.hasPrefix("Transition into “B”"), x.text)
        m.time = 1; m.recheckTroubles(); try await Task.sleep(nanoseconds: 1_500_000_000); XCTAssertEqual(m.troubles.count, 1)
        m.scene.layers[1].d["transition"] = .object(["preset": .string("push"), "duration": .number(1), "params": .object(["from": .string("down")])]); m.recheckTroubles()
        for _ in 0..<150 where !m.troubles.isEmpty { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(m.troubles.isEmpty)
    }
}
