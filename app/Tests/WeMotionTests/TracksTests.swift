import AVFoundation
import XCTest
@testable import WeMotion

/// Tracks made by hand, what a track remembers, and where files that are dropped come to lie (Tracks.swift, Rows.swift, Pieces.swift).
@MainActor
final class TracksTests: XCTestCase {
    static let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tracks")
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported"); UserDefaults.standard.removeObject(forKey: "clipsWithSound")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    private func model(_ layers: [Layer] = [], duration: Double = 60, _ props: Dict = [:]) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(duration); s.props.merge(props) { $1 }; s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    private func thing(_ n: String, _ a: Double, _ long: Double, _ type: String = "image") -> Layer { Layer(d: ["type": .string(type), type == "text" ? "text" : "name": .string(n), "start": .number(a), "duration": .number(long)]) }
    private func title(_ l: Layer) -> String { l.title.replacingOccurrences(of: ".png", with: "") }
    private func rows(_ m: AppModel) -> [String: Int] { Dictionary(uniqueKeysWithValues: m.scene.rows.map { (title(m.scene.layers[$0]), $1) }) }
    private func id(_ m: AppModel, _ n: String) -> Layer.ID { m.scene.layers.first { $0.title == n }!.id }
    private func start(_ m: AppModel, _ n: String) -> Double { m.scene.span(m.scene.layers.firstIndex { title($0) == n }!).lowerBound }
    private func names(_ m: AppModel) -> [String] { m.scene.layers.map(title) }
    private func wav(_ n: String, _ seconds: Double) throws -> URL {
        let u = Self.dir.appendingPathComponent(n + ".wav"); try? FileManager.default.removeItem(at: u)
        let f = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(seconds * 8000))!
        b.frameLength = b.frameCapacity; try AVAudioFile(forWriting: u, settings: f.settings).write(from: b); return u
    }
    private func png(_ n: String) throws -> URL {
        let u = Self.dir.appendingPathComponent(n + ".png"), r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try r.representation(using: .png, properties: [:])!.write(to: u); return u
    }

    func testAnEmptyTrackIsMadeAndRemoved() {
        let m = model([thing("A", 0, 5), thing("T", 0, 5, "text"), thing("x", 0, 5, "sound")])
        m.addTrack(sound: false)                                                                   // under the titles
        XCTAssertEqual(m.scene.trackNumbers, [2, 1, 0, -1]); XCTAssertEqual(rows(m), ["A": 0, "T": 2, "x": -1]); XCTAssertEqual(m.scene.note(1)?.kept, true)
        XCTAssertEqual(SceneDoc(json: m.project.json).trackNumbers, [2, 1, 0, -1])
        m.selected = [id(m, "T")]; m.addTrack(sound: false); XCTAssertEqual(m.scene.trackNumbers, [3, 2, 1, 0, -1]); XCTAssertEqual(m.scene.note(3)?.kept, true)
        m.addTrack(sound: true); XCTAssertEqual(m.scene.trackNumbers.last, -2); XCTAssertEqual(rows(m)["x"], -1)
        m.addTrack(sound: true, over: -1); XCTAssertEqual(rows(m)["x"], -2); XCTAssertEqual(m.scene.trackNotes.filter { $0.n < 0 }.map(\.n), [-1, -3])
        XCTAssertFalse(m.canRemoveTrack(0)); m.removeTrack(0); XCTAssertEqual(m.scene.trackNumbers.count, 7)
        for n in m.scene.trackNumbers { m.removeTrack(n) }
        for n in m.scene.trackNumbers.reversed() { m.removeTrack(n) }
        while let n = m.scene.trackNumbers.first(where: m.canRemoveTrack) { m.removeTrack(n) }
        XCTAssertNil(m.scene.props["tracks"]); XCTAssertEqual(rows(m), ["A": 0, "T": 1, "x": -1]); XCTAssertNil(m.scene.layers[0].d["track"])
        while m.canUndo { m.undo() }; XCTAssertEqual(rows(m), ["A": 0, "T": 1, "x": -1])
    }

    func testAMadeTrackStaysWhenItsPieceGoes() {
        let m = model([thing("A", 0, 5), thing("B", 0, 5)]); m.addTrack(sound: false, over: 1)
        m.dragPiece(id(m, "A"), .move, by: 0, track: 2, from: m.scene, snap: 0); XCTAssertEqual(rows(m), ["B": 0, "A": 1]); XCTAssertEqual(m.scene.trackNotes.map(\.n), [1]); XCTAssertEqual(names(m), ["B", "A"])
        m.dragPiece(id(m, "A"), .move, by: 20, track: 0, from: m.scene, snap: 0); XCTAssertEqual(rows(m), ["B": 0, "A": 0]); XCTAssertEqual(m.scene.trackNumbers, [1, 0])
    }

    func testAMutedTrack() {
        let m = model([thing("x", 0, 5, "sound"), thing("y", 0, 5, "sound")]); m.muteTrack(-2, true, [id(m, "y")])
        XCTAssertTrue(m.scene.onMutedTrack(id(m, "y"))); XCTAssertFalse(m.scene.onMutedTrack(id(m, "x"))); XCTAssertNil(m.scene.layers[1].d["sound"]); XCTAssertEqual(m.scene.layers[1].d["track"], .number(-2))
        m.dragPiece(id(m, "x"), .move, by: 20, track: -2, from: m.scene, snap: 0); XCTAssertTrue(m.scene.onMutedTrack(id(m, "x")), "\(rows(m))")      // the other track is gone, this one is still muted
        let n = m.scene.tracks[id(m, "x")]!; m.muteTrack(n, false, [id(m, "x"), id(m, "y")]); XCTAssertNil(m.scene.props["tracks"])
        m.mute(true, Set(m.scene.layers.map(\.id))); XCTAssertTrue(m.isSilent(-1, Set(m.scene.layers.map(\.id)))); m.muteTrack(-1, false, Set(m.scene.layers.map(\.id))); XCTAssertFalse(m.scene.layers.contains(where: \.isMuted))
    }
    func testMutingATrackKeepsThePicture() {
        let m = model([thing("A", 0, 5), thing("B", 0, 5), thing("x", 0, 5, "sound")]), was = m.videoKey
        m.muteTrack(-1, true, []); XCTAssertNotEqual(was, m.videoKey); XCTAssertEqual(AppModel.seen(was), AppModel.seen(m.videoKey))
    }

    func testALockedTrack() throws {
        let m = model([thing("A", 0, 5), thing("B", 0, 5)]), a = id(m, "A"), b = id(m, "B"); m.lockTrack(0, true, [a])
        XCTAssertTrue(m.scene.layers[0].isLocked); XCTAssertEqual(m.scene.note(0)?.locked, true)
        m.dragPiece(b, .move, by: 20, track: 0, from: m.scene, snap: 0); XCTAssertEqual(rows(m), ["B": 0, "A": 1])      // beside it
        m.drop([try png("p")], at: 30, track: 1); XCTAssertEqual(rows(m), ["B": 0, "A": 1, "p": 2])
        m.set(.locked, false, [a]); XCTAssertNil(m.scene.props["tracks"])                      // unlocked by itself: the track is, too
        m.addTrack(sound: false, over: 2); m.lockTrack(3, true, []); XCTAssertFalse(m.canRemoveTrack(3)); m.lockTrack(3, false, []); XCTAssertTrue(m.canRemoveTrack(3))
    }

    func testARowLiesWhereItIsLetGoOrOnANewTrack() throws {
        let p = try png("p"), q = try png("q"), m = model([thing("A", 0, 10), thing("B", 15, 5), thing("T", 0, 40, "text")]), o = m.scene
        m.drop([p, q], at: 25, track: 0); XCTAssertEqual(rows(m), ["A": 0, "B": 0, "p": 0, "q": 0, "T": 1]); XCTAssertEqual([start(m, "p"), start(m, "q")], [25, 28])
        m.scene = o; m.drop([p], at: 11, track: 0); XCTAssertEqual(rows(m)["p"], 0)
        m.scene = o; m.drop([p, q], at: 11, track: 0)                                              // 6 s do not go into 5: both on a new one, at the same moment
        XCTAssertEqual(rows(m), ["A": 0, "B": 0, "p": 1, "q": 1, "T": 2]); XCTAssertEqual([start(m, "p"), start(m, "q")], [11, 14]); XCTAssertEqual(start(m, "B"), 15); XCTAssertEqual(names(m).last, "T")
        m.undo(); XCTAssertEqual(m.scene, o)
        m.drop([p], at: 2, track: 2); XCTAssertEqual(rows(m)["p"], 2); m.scene = o; m.drop([p], at: 2, track: -1); XCTAssertEqual(rows(m), ["p": 0, "A": 1, "B": 1, "T": 2])
    }

    func testSoundsAndPicturesTogether() throws {
        let p = try png("p"), a = try wav("a", 4), b = try wav("b", 4), m = model([thing("A", 0, 10), thing("T", 0, 40, "text"), thing("x", 6, 5, "sound"), thing("y", 0, 60, "sound")]), o = m.scene
        XCTAssertEqual(rows(m), ["A": 0, "T": 1, "x": -1, "y": -2])
        m.drop([a, p, b], at: 12, track: 0); XCTAssertEqual(rows(m), ["A": 0, "p": 0, "T": 1, "x": -1, "a": -1, "b": -1, "y": -2]); XCTAssertEqual([start(m, "a"), start(m, "p"), start(m, "b")], [12, 12, 16])
        m.scene = o; m.drop([a, p, b], at: 0, track: 0)                                            // the first would have fitted, the row does not
        XCTAssertEqual(rows(m), ["A": 0, "p": 1, "T": 2, "a": -1, "b": -1, "x": -2, "y": -3]); XCTAssertEqual([start(m, "a"), start(m, "p"), start(m, "b")], [0, 0, 4])
        m.scene = o; m.drop([a, p], at: 12, track: -2); XCTAssertEqual(rows(m), ["A": 0, "p": 1, "T": 2, "x": -1, "a": -2, "y": -3])
        m.scene = o; m.drop([a], at: 0, track: -3); XCTAssertEqual(rows(m)["a"], -3)
        m.scene = o; m.addRow([a, b], at: 0); XCTAssertEqual(rows(m)["a"], -3); XCTAssertEqual(rows(m)["b"], -3)
    }

    func testTheOutlineSaysTheSame() throws {
        let m = model([thing("A", 0, 10), thing("x", 0, 5, "sound")]); XCTAssertEqual(AppModel.lengths([try png("p"), try png("q"), try wav("a", 4)]).seen, 6)
        let l = m.landings((6, 4), at: 8, over: 0)
        XCTAssertEqual(l, [.init(sound: false, track: 1, fresh: true, span: 8...14), .init(sound: true, track: -1, fresh: false, span: 8...12)])
        XCTAssertEqual(m.landings((nil, 4), at: 2, over: 0), [.init(sound: true, track: -1, fresh: true, span: 2...6)])
    }

    func testPastTheEndOfASong() throws {
        let p = try png("p"), m = model([], duration: 4, ["music": .object(["audio": .string("/s.wav")])]); m.drop([p], at: 0, track: nil); XCTAssertNil(m.news)
        m.drop([p], at: 3, track: 0); XCTAssertNotNil(m.news); XCTAssertEqual(m.scene.duration, 4)
    }

    func testInAndOutOfASlide() {
        let m = model([thing("x", 0, 5, "sound"), thing("A", 0, 5)]); m.muteTrack(-1, true, []); m.selected = Set(m.scene.layers.map(\.id)); m.makeSlide()
        let s = m.scene.layers[0]; XCTAssertTrue(m.scene.opened(s).layers.first { $0.isSound }!.isMuted); XCTAssertNil(m.scene.props["tracks"])
        m.openSlide(s.id); m.addTrack(sound: true); m.closeSlides(to: 0); XCTAssertEqual(m.scene.opened(m.scene.layers[0]).trackNumbers, [0, -1, -2])
    }
}
