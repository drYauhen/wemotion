import AVFoundation
import XCTest
@testable import WeMotion

/// Sounds beside a song, and a song that is attached (Sounds.swift).
@MainActor
final class SoundsTests: XCTestCase {
    static let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-sounds")
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported"); UserDefaults.standard.removeObject(forKey: "clipsWithSound")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    private func model(_ layers: [Layer] = [], duration: Double = 10, _ props: Dict = [:]) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(duration); s.props.merge(props) { $1 }; s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    private func wav(_ n: String, _ seconds: Double) throws -> URL {
        let u = Self.dir.appendingPathComponent(n + ".wav"); try? FileManager.default.removeItem(at: u)
        let f = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(seconds * 8000))!
        b.frameLength = b.frameCapacity; try AVAudioFile(forWriting: u, settings: f.settings).write(from: b); return u
    }
    private func shape(_ n: String, _ a: Double, _ long: Double) -> Layer { Layer(d: ["type": .string("image"), "name": .string(n), "start": .number(a), "duration": .number(long)]) }
    private func sound(_ n: String, _ a: Double, _ long: Double, _ more: Dict = [:]) -> Layer { var l = shape(n, a, long); l.d["type"] = .string("sound"); l.d["src"] = .string("/no.wav"); l.d.merge(more) { $1 }; return l }
    private func rows(_ m: AppModel) -> [String: Int] { Dictionary(uniqueKeysWithValues: m.scene.rows.map { (m.scene.layers[$0].title, $1) }) }
    private func id(_ m: AppModel, _ n: String) -> Layer.ID { m.scene.layers.first { $0.title == n }!.id }
    private func one(_ m: AppModel, _ n: String) -> Layer { m.scene.layers.first { $0.title == n }! }

    func testSoundsHaveTracksOfTheirOwn() {
        let m = model([shape("A", 0, 5), sound("x", 0, 5), shape("B", 2, 5), sound("y", 5, 3), sound("z", 6, 3)]), o = m.scene
        XCTAssertEqual(rows(m), ["A": 0, "B": 1, "x": -1, "y": -1, "z": -2])
        m.dragPiece(id(m, "x"), .move, by: 0, track: -2, from: o, snap: 0); XCTAssertEqual(rows(m), ["A": 0, "B": 1, "x": -2, "y": -1, "z": -2])
        m.scene = o; m.dragPiece(id(m, "x"), .move, by: 0, track: 1, from: m.scene, snap: 0); XCTAssertEqual(rows(m)["x"], -1)       // never among the pictures
        m.dragPiece(id(m, "x"), .move, by: 4, track: -1, from: m.scene, snap: 0)                                                     // taken there: the nearest free one, the others stay
        XCTAssertEqual(rows(m), ["A": 0, "B": 1, "y": -1, "z": -2, "x": -3])
        XCTAssertEqual(SceneDoc(json: m.project.json).rows, m.scene.rows)
        m.dragPiece(id(m, "A"), .move, by: 0, track: -3, from: m.scene, snap: 0); XCTAssertEqual(rows(m)["A"], 0); XCTAssertEqual(rows(m)["y"], -1)
        m.dragPiece(id(m, "A"), .move, by: 0, track: 2, from: m.scene, snap: 0); XCTAssertEqual(rows(m)["A"], 1); XCTAssertEqual(rows(m)["x"], -3)
    }

    func testDroppedFiles() throws {
        let m = model(duration: 4), a = try wav("a", 6), b = try wav("b", 1); m.time = 0
        m.drop([a, b], at: 1, track: nil)
        XCTAssertEqual(m.scene.layers.map(\.type), ["sound", "sound"]); XCTAssertEqual(m.scene.layers.map(\.title), ["a", "b"]); XCTAssertEqual(one(m, "a").d["src"], .string(a.path))
        XCTAssertEqual(m.scene.span(0), 1...7); XCTAssertEqual(m.scene.span(1), 7...8); XCTAssertEqual(m.scene.duration, 4)            // the active zone stays as it is
        m.addShape(); XCTAssertEqual(m.scene.layers.map(\.type), ["shape", "sound", "sound"])                                            // pictures lie before the sounds
        m.scene.props["panels"] = .object([:]); m.drop([b], at: 0, track: nil); XCTAssertEqual(m.scene.layers.filter(\.isSound).count, 3)  // no panel for a sound
        XCTAssertFalse(m.scene.layers.contains(where: \.isSlide))
    }

    func testCutAndSlipped() throws {
        let a = try wav("c", 6), m = model([sound("c", 1, 4, ["src": .string(a.path), "from": .number(1), "speed": .number(1), "fade_in": .number(1), "fade_out": .number(1)])]), o = m.scene
        m.dragPiece(id(m, "c"), .trimStart, by: 1, from: o, snap: 0); XCTAssertEqual(one(m, "c").d["from"], .number(2)); m.scene = o
        m.dragPiece(id(m, "c"), .slip, by: -9, from: o, snap: 0); XCTAssertEqual(one(m, "c").d["from"], .number(2)); m.scene = o
        m.selected = [id(m, "c")]; m.time = 3; m.split()
        let l = m.scene.layers; XCTAssertEqual(l.count, 2); XCTAssertEqual(l[1].d["from"], .number(3)); XCTAssertEqual(rows(m).values.map { $0 }, [-1, -1])
        XCTAssertNotNil(l[0].d["fade_in"]); XCTAssertNil(l[0].d["fade_out"]); XCTAssertNil(l[1].d["fade_in"]); XCTAssertNotNil(l[1].d["fade_out"])
    }

    func testMuting() {
        let clip = Layer(d: ["type": .string("video"), "name": .string("V"), "src": .string("/v.mp4"), "duration": .number(3)])
        var s = Layer.slide("S", duration: 3); s.d["layers"] = .array([.object(clip.d)])
        let m = model([clip, s, sound("x", 0, 2)]); m.heardFiles["/v.mp4"] = true
        XCTAssertTrue(one(m, "V").isMuted); XCTAssertFalse(m.canSound(one(m, "S"))); XCTAssertFalse(m.scene.clipsSound)
        m.mute(false, [id(m, "V")]); XCTAssertEqual(one(m, "V").d["sound"], .bool(true)); XCTAssertTrue(m.scene.clipsSound)
        m.mute(true, Set(m.scene.layers.map(\.id))); XCTAssertNil(one(m, "V").d["sound"]); XCTAssertEqual(one(m, "x").d["sound"], .bool(false)); XCTAssertNil(one(m, "S").d["sound"])
        m.inside(id(m, "S")) { $0.layers[0].mute(false) }; XCTAssertTrue(m.canSound(one(m, "S"))); XCTAssertTrue(m.scene.clipsSound)
        m.mute(true, [id(m, "S")]); XCTAssertEqual(one(m, "S").d["sound"], .bool(false)); XCTAssertNil(m.scene.opened(one(m, "S")).props["sound"])
        m.openSlide(id(m, "S")); m.scene.clipsMuted = true; m.closeSlides(to: 0); XCTAssertEqual(one(m, "S").d["clip_sound"], .bool(false))
        m.solo([id(m, "V")]); XCTAssertFalse(one(m, "x").has(.hidden)); XCTAssertTrue(one(m, "S").has(.hidden))
    }

    func testTheSoundOfAClipByItself() throws {
        let a = try wav("d", 3), clip = Layer(d: ["type": .string("video"), "name": .string("V"), "src": .string(a.path), "start": .number(2), "duration": .number(4), "from": .number(0.5), "volume": .number(0.5), "sound": .bool(true)])
        let m = model([clip]); m.heardFiles[a.path] = true; m.detachSound(id(m, "V"))
        XCTAssertNil(one(m, "V").d["sound"]); XCTAssertNil(one(m, "V").d["volume"])
        let l = one(m, "V, sound"); XCTAssertEqual(m.selection, l.id); XCTAssertEqual(l.d["from"], .number(0.5)); XCTAssertEqual(l.d["volume"], .number(0.5)); XCTAssertEqual(m.scene.span(1), 2...6)
        m.undo(); XCTAssertEqual(m.scene.layers.map(\.d), [clip.d])
    }

    func testTheSongLanesComeWithASong() {
        XCTAssertEqual(model().markLayers, [.app])
        XCTAssertEqual(model([], ["music": .object(["audio": .string("/s.wav")])]).markLayers, MarkLayer.allCases)
        var s = Layer.slide("S", duration: 3); s.d["music"] = .object(["audio": .string("/s.wav")]); XCTAssertEqual(model([s]).markLayers, MarkLayer.allCases)
    }

    func testASoundIsTheSongAndASoundAgain() async throws {
        let a = try wav("e", 6), m = model([sound("e", 2, 4, ["src": .string(a.path), "from": .number(0.5), "volume": .number(0.7)])])
        let block: Dict = ["audio": .string(a.path), "song": .string("music/e/song.json"), "offset": .number(0)]
        m.scene.layers[0].d[AddOn.off] = .object(["music": .object(block)])      // it was one before: nothing has to be found
        await m.makeSong(m.scene.layers[0].id)
        XCTAssertTrue(m.scene.layers.isEmpty); XCTAssertEqual(m.scene.song?["offset"], .number(1.5)); XCTAssertEqual(m.scene.song?["volume"], .number(0.7)); XCTAssertEqual(m.scene.song?["song"], block["song"])
        let song = m.scene.song; m.unmakeSong()
        XCTAssertNil(m.scene.song); let l = m.scene.layers[0]; XCTAssertEqual(m.scene.span(0), 1.5...7.5); XCTAssertNil(l.d["from"]); XCTAssertEqual(m.markLayers, [.app])
        await m.makeSong(l.id); XCTAssertEqual(m.scene.song, song)
        m.scene.layers = [sound("f", 0, 2, ["src": .string(a.path), "speed": .number(2)])]; await m.makeSong(m.scene.layers[0].id); XCTAssertEqual(m.scene.layers.count, 1)
        m.scene.layers[0].d["speed"] = nil; m.scene.layers[0].d[AddOn.off] = .object(["music": .object(block)]); await m.makeSong(m.scene.layers[0].id)
        XCTAssertEqual(m.scene.layers.map(\.title), ["e"]); XCTAssertEqual(m.scene.song?["offset"], .number(0))      // the one before is a sound now
    }

    func testOnlyTheSoundIsNew() {
        let clip = Layer(d: ["type": .string("video"), "src": .string("/v.mp4"), "duration": .number(3)]), m = model([clip]), was = m.videoKey
        func same() -> Bool { AppModel.seen(was) == AppModel.seen(m.videoKey) }
        m.mute(false, [m.scene.layers[0].id]); m.scene.layers[0].mute(false); m.scene.layers.append(sound("x", 0, 2)); m.scene.clipsMuted = true; XCTAssertNotEqual(was, m.videoKey); XCTAssertTrue(same())
        m.scene.layers[0].d["from"] = .number(1); XCTAssertFalse(same()); m.scene.layers[0].d["from"] = nil; XCTAssertTrue(same())
        m.scene.props["duration"] = .number(12); XCTAssertFalse(same())
    }

    func testTheSongFades() async throws {
        let a = try wav("g", 30), song: Dict = ["audio": .string(a.path), "offset": .number(-2), "song": .string("s.json"), "fade_in": .number(1), "fade_out": .number(2)]
        let m = model([], ["music": .object(song)]), was = m.videoKey
        XCTAssertEqual(m.songHeard, 0...10); XCTAssertNil(m.playedJSON["music"]?.object?["_lies"])
        m.setSong(song.merging(["fade_out": .number(3)]) { $1 }, on: nil); XCTAssertNotEqual(was, m.videoKey); XCTAssertEqual(AppModel.seen(was), AppModel.seen(m.videoKey))      // the picture stays
        m.setZone(6); XCTAssertEqual(m.songHeard, 0...6)
        m.unmakeSong(); XCTAssertEqual(m.scene.layers[0].d["fade_in"], .number(1)); XCTAssertEqual(m.scene.layers[0].d["fade_out"], .number(3))
        m.scene.layers[0].d["fade_in"] = nil; await m.makeSong(m.scene.layers[0].id)
        XCTAssertNil(m.scene.song?["fade_in"]); XCTAssertEqual(m.scene.song?["fade_out"], .number(3)); XCTAssertEqual(m.scene.song?["song"], .string("s.json"))
    }

    func testTheFadesOfTheSongInAnOpenSlide() throws {
        let a = try wav("h", 30), song: Dict = ["audio": .string(a.path), "fade_out": .number(2)]
        var s = Layer.slide("S", duration: 4); s.setStart(3); s.d["from"] = .number(1); let around = model([s], ["music": .object(song)])
        around.openSlide(id(around, "S")); XCTAssertEqual(around.songHeard, -2...8)
        XCTAssertEqual(around.playedJSON["music"]?.object?["_lies"], .array([.number(-2), .number(8)]))
        s.d["music"] = .object(song); let own = model([s]); own.openSlide(id(own, "S")); XCTAssertEqual(own.songHeard, 1...5)
        own.closeSlides(to: 0); XCTAssertNil(own.scene.ownSong(one(own, "S"))?["_lies"])
        own.selected = [id(own, "S")]; own.time = 5; own.split(); let l = own.scene.layers.map { own.scene.ownSong($0)! }
        XCTAssertEqual(l.count, 2); XCTAssertNil(l[0]["fade_out"]); XCTAssertEqual(l[1]["fade_out"], .number(2))      // no hole at the cut
    }

    /// Eugene hears nothing of a test, and everything of his own app.
    func testTestsAreSilent() throws {
        XCTAssertTrue(Speakers.off); XCTAssertFalse(Speakers.silent([:], tested: false)); XCTAssertFalse(Speakers.silent(["WEMOTION_SILENT": "0"], tested: false)); XCTAssertTrue(Speakers.silent(["WEMOTION_SILENT": "1"], tested: false))
        let l = LiveSound(); try l.take(try wav("quiet", 2), from: [:]); XCTAssertEqual(l.player?.volume, 0); l.play(from: 0.5); XCTAssertNotNil(l.now); l.stop()      // it runs, only nobody hears it
        XCTAssertEqual(Speakers.player(AVPlayerItem(url: try wav("quiet2", 1))).volume, 0)
        let made = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/WeMotion").standardizedFileURL, includingPropertiesForKeys: nil)
            .flatMap { f in ((try? String(contentsOf: f, encoding: .utf8)) ?? "").components(separatedBy: "\n").filter { $0.contains("AVPlayer(") || $0.contains("AVAudioPlayer(") || $0.contains("AVAudioEngine(") || $0.contains("AVQueuePlayer(") } }
        XCTAssertEqual(made.count, 2, "a new player has to be silent in tests, too: Speakers in LiveSound.swift")
    }
}
