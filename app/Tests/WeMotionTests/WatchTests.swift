import AVFoundation
import SwiftUI
import XCTest
@testable import WeMotion

/// Video mode as a player: Watch.swift.
@MainActor
final class WatchTests: XCTestCase {
    private var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Films.folder = dir.appendingPathComponent("previews")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func model() -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["fps"] = .number(24); s.layers = [.slide("A", duration: 4), .slide("B", duration: 4)]; s.layers[1].setStart(4)
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.waiting = nil; return m
    }
    private func made(_ name: String) throws -> URL {
        let d = dir.appendingPathComponent(name); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appendingPathComponent("clip_preview.mp4"); try Data(name.utf8).write(to: u); return u
    }

    func testTheLastOneOfAProjectStays() throws {
        let p = dir.appendingPathComponent("My Song"), m = model(), key = m.videoKey; XCTAssertNil(Films.load(p))
        let a = Films.save(Film(url: try made("a"), scene: key, range: nil, percent: 50), of: p)
        let got = try XCTUnwrap(Films.load(p)); XCTAssertEqual(got.url, a.url); XCTAssertEqual(got.scene, key); XCTAssertNil(got.range); XCTAssertEqual(got.percent, 50)
        let b = Films.save(Film(url: try made("b"), scene: key, range: 1...2.5, percent: 100), of: p)
        XCTAssertEqual(Films.load(p)?.range, 1...2.5); XCTAssertEqual(try String(contentsOf: b.url, encoding: .utf8), "b"); XCTAssertFalse(FileManager.default.fileExists(atPath: a.url.path))
        XCTAssertNil(Films.load(dir.appendingPathComponent("Another")))
        for i in 0..<Films.keep { _ = Films.save(Film(url: try made("x\(i)"), scene: key, range: nil, percent: 25), of: dir.appendingPathComponent("P\(i)")) }
        XCTAssertNil(Films.load(p)); XCTAssertNotNil(Films.load(dir.appendingPathComponent("P0")))
    }

    func testAnOldOneIsShownUntilANewOneIsAskedFor() throws {
        let m = model(); m.films[[]] = Film(url: try made("a"), scene: m.videoKey, range: nil, percent: m.videoPercent)
        m.mode = .video; XCTAssertTrue(m.videoIsCurrent); XCTAssertFalse(m.videoRendering); m.addQuickMark(); XCTAssertTrue(m.videoIsCurrent)
        m.mode = .animate; m.scene.layers[0].set(.locked, false); m.scene.layers[0].d["scale"] = .number(0.5); m.mode = .video
        XCTAssertFalse(m.videoIsCurrent); XCTAssertTrue(m.canWatch); XCTAssertFalse(m.videoRendering)
        m.watch(true); XCTAssertTrue(m.watching); m.mode = .animate; XCTAssertFalse(m.watching); m.watch(true); XCTAssertFalse(m.watching)
        m.openSlide(m.scene.layers[0].id); XCTAssertNil(m.videoURL)       // a slide has its own
        m.closeSlides(to: 0); XCTAssertNotNil(m.videoURL)
    }

    /// A project that is made while another is open begins without a video, so Video mode makes its own.
    func testANewProjectDoesNotShowTheVideoOfTheOneBefore() async throws {
        UserDefaults.standard.set(dir.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
        let m = model(); XCTAssertEqual(m.libraryDir.path, dir.path); m.films[[]] = Film(url: try made("a"), scene: m.videoKey, range: nil, percent: m.videoPercent); XCTAssertTrue(m.canWatch)
        m.createProject(name: "Vertical", kind: .blank, width: 1080, height: 1920)
        for _ in 0..<100 where m.projectDir == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(m.projectDir?.lastPathComponent, "Vertical"); XCTAssertNil(m.videoURL); XCTAssertFalse(m.canWatch); await m.leaveProject()
    }

    func testOnlyItsOwnFilesAreTakenAway() throws {
        let m = model(), mine = try made("a"), own = Films.session.appendingPathComponent("b/clip.mp4")
        try FileManager.default.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true); try Data().write(to: own)
        m.films = [[]: Film(url: mine, scene: nil, range: nil, percent: 50), [UUID()]: Film(url: own, scene: nil, range: nil, percent: 50)]; m.forgetFilms()
        XCTAssertTrue(FileManager.default.fileExists(atPath: mine.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: own.deletingLastPathComponent().path))
    }

    /// In Video mode and in Animate a click on the bar draws the playhead and not the whole window; that follows at rest.
    func testThePlayheadMovesAlone() async throws {
        let m = model(); m.films[[]] = Film(url: try made("a"), scene: m.videoKey, range: nil, percent: m.videoPercent); m.mode = .video
        for _ in 0..<400 where m.screen != .library { try await Task.sleep(nanoseconds: 50_000_000) }      // the library and the catalog come in first, that is the last thing they do
        m.screen = .editor; try await Task.sleep(nanoseconds: 500_000_000); var all = 0, head = 0; let a = m.objectWillChange.sink { all += 1 }, b = m.playhead.$time.dropFirst().sink { _ in head += 1 }
        for i in 1...10 { m.time = Double(i) / 10 }; XCTAssertEqual(head, 10); XCTAssertEqual(all, 0); try await Task.sleep(nanoseconds: 600_000_000); XCTAssertEqual(all, 1)
        m.mode = .animate; try await Task.sleep(nanoseconds: 600_000_000); all = 0; m.time = 3; XCTAssertEqual(all, 0)
        m.mode = .edit; all = 0; m.time = 4; XCTAssertGreaterThan(all, 0); withExtendedLifetime((a, b)) {}
    }

    /// The timeline keeps room after the last thing; the bar under the video does not, so its end is the last frame.
    func testTheBarIsAsLongAsTheVideo() throws {
        let m = model(), end = m.zoneEnd; XCTAssertGreaterThan(m.timelineLength, end); m.films[[]] = Film(url: try made("a"), scene: m.videoKey, range: nil, percent: m.videoPercent); m.mode = .video
        XCTAssertEqual(m.videoSpan, 0...end); m.step(frames: 9999); XCTAssertEqual(m.time, end - 1 / 24, accuracy: 1e-6)
        m.peek(x: 800, bar: CGRect(x: 0, y: 0, width: 800, height: 20)); XCTAssertEqual(try XCTUnwrap(m.peek.place).time, end, accuracy: 1e-9)
        m.setZone(end - 3); XCTAssertEqual(m.videoSpan, 0...end, "an old video keeps its length")
        m.films[[]]?.range = 2...4; XCTAssertEqual(m.videoSpan, 2...4)
    }

    func testTheSmallOneBesideIt() async throws {
        let d = dir.appendingPathComponent("s"), film = d.appendingPathComponent("AB12.mp4"), p = Process(); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.environment = EnginePaths.environment; p.arguments = ["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=red:s=360x640:d=2:r=24", "-f", "lavfi", "-i", "color=blue:s=360x640:d=2:r=24", "-filter_complex", "concat=n=2:v=1", "-pix_fmt", "yuv420p", film.path]
        try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0)
        let m = model(); m.films[[]] = Film(url: film, scene: m.videoKey, range: 1...5, percent: m.videoPercent); m.previewRange = 1...5; m.mode = .video; await m.peek.watch(film)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: d.path)), ["AB12.mp4", "AB12.small.mp4"])
        func color(_ x: CGFloat) async throws -> [CGFloat] {      // the bar is the film: seconds 1 to 5 of the timeline
            m.peek(x: x, bar: CGRect(x: 0, y: 500, width: 800, height: 20)); try await Task.sleep(nanoseconds: 200_000_000)
            let i = try XCTUnwrap(m.peek.image); XCTAssertGreaterThan(i.height, i.width); XCTAssertEqual(i.height, SmallFilm.side)
            let c = try XCTUnwrap(NSBitmapImageRep(cgImage: i).colorAt(x: 20, y: 20)); return [c.redComponent, c.blueComponent]
        }
        let a = try await color(360); XCTAssertGreaterThan(a[0], a[1]); let b = try await color(440); XCTAssertGreaterThan(b[1], b[0]); let c = try await color(800); XCTAssertGreaterThan(c[1], c[0])
        XCTAssertEqual(try XCTUnwrap(m.peek.place).time, 5, accuracy: 1e-9)
        await m.peek.watch(nil); XCTAssertNil(m.peek.image); let none = await SmallFilm.make(d.appendingPathComponent("no.mp4")); XCTAssertNil(none)
        let room = CGSize(width: 1000, height: 800), s = CGSize(width: 200, height: 112); XCTAssertEqual(PeekView.middle(CGPoint(x: 5, y: 700), size: s, in: room), CGPoint(x: 106, y: 636)); XCTAssertEqual(PeekView.middle(CGPoint(x: 990, y: 700), size: s, in: room).x, 894)
    }

    func testSingleFrames() {
        let m = model(); m.mode = .animate; m.time = 1
        m.step(frames: 1); XCTAssertEqual(m.time, 25 / 24, accuracy: 1e-9); m.step(frames: -3); XCTAssertEqual(m.time, 22 / 24, accuracy: 1e-9)
        for _ in 0..<40 { m.step(frames: 1) }; XCTAssertEqual(m.time, 62 / 24, accuracy: 1e-9)
        m.time = 0; m.step(frames: -1); XCTAssertEqual(m.time, 0); m.step(frames: 9999); XCTAssertEqual(m.time, m.timelineLength - 1 / 24, accuracy: 1e-6)
        XCTAssertTrue(m.playerKey(123, shift: true, again: false)); XCTAssertEqual(m.time, m.timelineLength - 25 / 24, accuracy: 1e-6)
        XCTAssertFalse(m.playerKey(49, shift: false, again: false)); m.mode = .edit; XCTAssertFalse(m.playerKey(124, shift: false, again: false))
    }

    func testAsLargeAsFits() {
        let hd = CGSize(width: 1920, height: 1080)
        let s = WatchView.size(in: CGSize(width: 1512, height: 900), of: hd); XCTAssertEqual(s.width / s.height, 16 / 9, accuracy: 0.001); XCTAssertEqual(s.width, 1512 - 2 * WatchView.side, accuracy: 0.5)
        XCTAssertEqual(WatchView.size(in: CGSize(width: 4000, height: 3000), of: hd), hd)
        XCTAssertLessThanOrEqual(WatchView.size(in: CGSize(width: 1512, height: 900), of: CGSize(width: 1080, height: 1920)).height, 900 - WatchView.below)
    }

    /// As wide as the video, and under a tall one more than that, but never so wide that the buttons have no room.
    func testTheBarUnderATallVideo() {
        let room = CGSize(width: 1512, height: 900), wide = WatchView.size(in: room, of: CGSize(width: 1920, height: 1080)), tall = WatchView.size(in: room, of: CGSize(width: 1080, height: 1920))
        XCTAssertEqual(WatchView.bar(in: room, under: wide), wide.width); XCTAssertEqual(WatchView.bar(in: room, under: tall), 1512 * WatchView.least); XCTAssertGreaterThan(WatchView.bar(in: room, under: tall), 1.5 * tall.width)
        XCTAssertEqual(WatchView.bar(in: CGSize(width: 300, height: 900), under: CGSize(width: 90, height: 160)), 300 - 2 * WatchView.side)
    }
}

/// Needs "Sound Demo".
extension WindowTests {
    func testWatch() async throws {
        let m = model!; guard m.projects.contains(where: { $0.name == "Sound Demo" }) else { throw XCTSkip("no such project") }
        window.styleMask.insert([.fullSizeContentView, .closable]); window.toolbarStyle = .unified; window.contentView = nil      // as the app has it: the toolbar lies over the content
        window.contentViewController = NSHostingController(rootView: ContentView().environmentObject(m)); window.setContentSize(NSSize(width: 1440, height: 900)); window.orderFront(nil)
        func whole(_ name: String) throws {      // with the toolbar
            let v = try XCTUnwrap(window.contentView?.superview), r = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: v.bounds)); v.cacheDisplay(in: v.bounds, to: r)
            try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
        }
        m.quiet = true; m.videoPercent = 50; try await open("Sound Demo")
        m.mode = .video; try await until(60) { m.videoURL != nil && !m.videoRendering }; try await until { m.playing }
        let small = m.videoPlayer; m.watch(true); try await until { m.videoPlayer !== small && (m.videoPlayer?.rate ?? 0) > 0 }; m.togglePlay(); try await pause(0.4); XCTAssertFalse(m.playing)
        m.time = 1; try await pause(0.4); m.addQuickMark()
        func at() -> Double { m.videoPlayer!.currentTime().seconds }
        for _ in 0..<5 { m.step(frames: 1); try await pause(0.05) }; try await pause(0.3); XCTAssertEqual(m.time, 1 + 5 / m.scene.fps, accuracy: 0.002); XCTAssertEqual(at(), m.time, accuracy: 0.002)
        for i in 0..<60 { m.time = Double(i) / 60; try await pause(0.004) }; try await pause(0.4); XCTAssertEqual(at(), 59.0 / 60, accuracy: 0.002)     // a quick drag ends where it ends
        try await until(20) { FileManager.default.fileExists(atPath: SmallFilm.url(of: m.videoURL!).path) }; try await pause(0.5)
        // the pointer does not reach SwiftUI in a test: where it would be is said instead
        m.peek(x: 700, bar: CGRect(x: 76, y: 840, width: 1288, height: 20)); XCTAssertEqual(m.videoSpan.upperBound, m.zoneEnd); try await pause(0.4); XCTAssertNotNil(m.peek.image); try whole("peek-watch"); m.peek.hide()
        m.addQuickMark(); try await pause(0.5); try whole("watch"); m.watch(false); try await pause(0.8); try whole("watch-back")
        m.peek(x: 200, bar: CGRect(x: 380, y: 600, width: 300, height: 20)); try await pause(0.4); try whole("peek-back"); m.peek.hide(); XCTAssertNotNil(m.videoPlayer); XCTAssertEqual(at(), 59.0 / 60, accuracy: 0.05)
        let url = m.videoURL; let k = try XCTUnwrap(m.scene.layers.firstIndex { !$0.isLocked && $0.type == "video" }); m.scene.layers[k].d["opacity"] = .number(0.7); try await pause(1); XCTAssertEqual(m.videoURL, url); XCTAssertFalse(m.videoIsCurrent); XCTAssertFalse(m.videoRendering); try whole("watch-old")
        m.undo(); try await pause(1.5); let p = try XCTUnwrap(m.projectDir); m.showLibrary(); try await until { m.screen == .library }
        m.openProject(try XCTUnwrap(m.projects.first { $0.url == p })); try await until { m.screen == .editor && m.waiting == nil }; XCTAssertEqual(m.videoURL, url)
        m.mode = .video; try await pause(1); XCTAssertTrue(m.videoIsCurrent, "the same after it was closed"); XCTAssertFalse(m.videoRendering)
    }
}

extension WindowTests {
    /// A tall video over the whole window: marks close together, the bar under them, an old video. Look at the pictures.
    func testWatchATallOne() async throws {
        try await pause(4); let m = model!; m.quiet = true; m.videoPercent = 25
        window.styleMask.insert([.fullSizeContentView, .closable]); window.toolbarStyle = .unified; window.contentView = nil
        let c = NSHostingController(rootView: ContentView().environmentObject(m)); c.sizingOptions = []; window.contentViewController = c; window.setContentSize(NSSize(width: 1440, height: 900)); window.orderFront(nil)
        m.createProject(name: "Tall \(UUID().uuidString.prefix(4))", kind: .blank, width: 1080, height: 1920); try await until { m.projectDir != nil && m.screen == .editor }
        func whole(_ name: String) async throws {
            window.setContentSize(NSSize(width: 1440, height: 900)); try await pause(1); XCTAssertEqual(m.screen, .editor); let v = try XCTUnwrap(window.contentView?.superview); v.layoutSubtreeIfNeeded(); let r = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: v.bounds)); v.cacheDisplay(in: v.bounds, to: r)
            XCTAssertGreaterThan(v.bounds.width, 1000); try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
        }
        var s = m.scene; s.props["duration"] = .number(60); s.layers = [.slide("A", duration: 60)]; m.scene = s; try await pause(1)
        m.mode = .video; try await until(60) { m.videoURL != nil && !m.videoRendering }; m.watch(true); if m.playing { m.togglePlay() }
        for t in [4.0, 25, 26.5, 28, 55] { m.addQuickMark(at: t) }; m.time = 27; try await pause(1); try await whole("tall")
        // the title bar has no ground of its own over the video, also after the window was drawn anew, and gets it back
        XCTAssertTrue(window.titlebarAppearsTransparent); XCTAssertEqual(window.toolbar?.isVisible, false); XCTAssertEqual(window.titleVisibility, .hidden)
        m.scene.layers[0].d["opacity"] = .number(0.7); try await pause(1); XCTAssertFalse(m.videoIsCurrent); try await whole("tall-old"); XCTAssertTrue(window.titlebarAppearsTransparent)
        m.watch(false); try await pause(1); XCTAssertFalse(window.titlebarAppearsTransparent); XCTAssertEqual(window.toolbar?.isVisible, true); try await whole("tall-back")
    }
}
