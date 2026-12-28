import XCTest
import WebKit
@testable import WeMotion

/// Web pages as clips (Page.swift): the layer, the live page, and the clip that is made by itself.
@MainActor
final class PageTests: XCTestCase {
    private var dir: URL!
    override func setUp() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
        dir = d.appendingPathComponent("page-\(UUID().uuidString)"); try write(move: 200)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    private var page: URL { dir.appendingPathComponent("box") }
    private func write(move: Int, script: String = "") throws {
        try FileManager.default.createDirectory(at: page, withIntermediateDirectories: true); try FileManager.default.createDirectory(at: dir.appendingPathComponent("project"), withIntermediateDirectories: true)
        try #"{"name": "Box", "size": [320, 180], "duration": 1, "transparent": true, "controls": [{"id": "wide", "name": "Width", "kind": "number", "value": 40, "min": 10, "max": 100}, {"id": "on", "name": "On", "kind": "check", "value": true}]}"#.write(to: page.appendingPathComponent("asset.json"), atomically: true, encoding: .utf8)
        try "<!DOCTYPE html><style>body{margin:0}#b{position:absolute;height:60px;width:calc(var(--wide)*1px);background:red;animation:go 1s linear both}@keyframes go{to{transform:translateX(\(move)px)}}</style><div id=b></div>\(script)".write(to: page.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    }
    private func model() -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.props["duration"] = .number(10); s.props["fps"] = .number(10); s.props["width"] = .number(320); s.props["height"] = .number(180)
        m.loadDoc(s, dir: dir.appendingPathComponent("project")); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; return m
    }
    private func until(_ what: String, _ s: Double = 30, _ ok: @MainActor () async throws -> Bool) async throws {
        let end = Date().addingTimeInterval(s); while Date() < end { if try await ok() { return }; try await Task.sleep(for: .milliseconds(50)) }; XCTFail("not in time: \(what)")
    }
    private func box(_ m: AppModel) async throws -> [Double] {
        let r = try await m.clipPage!.web.callAsyncJavaScript("const r = document.getElementById('b').getBoundingClientRect(); return [r.left, r.width, innerWidth]", arguments: [:], contentWorld: .page); return (r as? [Double] ?? []).map { ($0 * 10).rounded() / 10 }
    }

    func testALayerOfItsOwn() throws {
        let m = model(); XCTAssertTrue(m.addImages([page])); let l = m.scene.layers[0]
        XCTAssertEqual(l.type, "video"); XCTAssertEqual(l.pageFolder, "assets/box"); XCTAssertEqual(l.title, "Box"); XCTAssertNil(l.d["src"]); XCTAssertEqual(l.d["width"], .number(320)); XCTAssertEqual(m.scene.span(0), 0...1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("project/assets/box/index.html").path)); XCTAssertEqual(m.fileLength(l), 1); XCTAssertTrue(m.canOpenClip(l))
        m.addImages([page]); XCTAssertEqual(m.scene.layers[1].pageFolder, "assets/box-2"); XCTAssertEqual(m.pageWishes.count, 2)
        XCTAssertEqual(m.pageWishes.first?.values, ["wide": .number(40), "on": .bool(true)])
    }

    func testControlsThatDependAndWhatTheProjectHas() throws {
        try ##"{"name": "Box", "size": [320, 180], "duration": 1, "controls": [{"id": "style", "name": "Style", "kind": "choice", "value": "paper", "options": ["paper", "line"], "shared": true}, {"id": "ink", "name": "Ink", "kind": "color", "value": "#000000", "when": {"style": ["line"]}}, {"id": "skin", "name": "Skin", "kind": "color", "value": "#FFFFFF", "when": {"style": "paper"}}]}"##.write(to: page.appendingPathComponent("asset.json"), atomically: true, encoding: .utf8)
        let m = model(); m.addImages([page]); let a = m.pageAsset(m.scene.layers[0])!, c = a.controls[0]
        XCTAssertEqual(a.shown([:]).map(\.id), ["style", "skin"]); XCTAssertEqual(a.shown(["style": .string("line")]).map(\.id), ["style", "ink"])
        XCTAssertTrue(m.sharedValues(a, c, but: m.scene.layers[0]).isEmpty)      // alone, there is nothing to say
        m.scene.layers[0].d["name"] = .string("Anna"); m.scene.layers[0].d["page"] = .object(["folder": .string("assets/box"), "values": .object(["style": .string("line")])])
        m.addImages([page]); let l = m.scene.layers[1]      // a new one begins with the style of the project
        XCTAssertEqual(l.d["page"]?.object?["values"]?.object?["style"], .string("line"))
        let o = m.sharedValues(a, c, but: l); XCTAssertEqual(o.map(\.value), ["line"]); XCTAssertEqual(o.first?.names, ["Anna"])
    }

    func testADanceGoesRound() throws {
        try #"{"name": "Dance", "size": [320, 180], "duration": 8, "beats": 16, "controls": []}"#.write(to: page.appendingPathComponent("asset.json"), atomically: true, encoding: .utf8)
        let m = model(), beat = 60 / 97.3; m.scene.props["duration"] = .number(200)
        try JSONSerialization.data(withJSONObject: ["beat_s": (0..<400).map { 0.2 + Double($0) * beat }]).write(to: dir.appendingPathComponent("project/beats.json"))
        m.scene.props["music"] = .object(["beats": .string("beats.json"), "offset": .number(-31)]); m.addImages([page]); let id = m.scene.layers[0].id
        // pulled longer it does not stand still, and nothing has to be set for that
        m.dragPiece(id, .trimEnd, by: 172, from: m.scene, snap: 0); XCTAssertEqual(m.scene.span(0).upperBound, 180, accuracy: 0.01); XCTAssertNil(m.scene.layers[0].d["end"]); XCTAssertNil(m.tail(m.scene.layers[0], 180))
        func at(_ i: Int, _ t: Double) -> Double { m.dance(m.scene.layers[i], start: m.scene.span(i).lowerBound)!.place(t) }
        for n in [52, 101, 300] { let x = at(0, -31 + 0.2 + Double(n) * beat) / 0.5; XCTAssertEqual(x, x.rounded(), accuracy: 1e-6) }      // on the beat, also after minutes
        // cut in two it goes on where it was
        let t = 100.0, was = at(0, 130); m.time = t; XCTAssertEqual(m.secondNow(0)!, at(0, t), accuracy: 1e-6); m.selected = [id]; m.split(); XCTAssertEqual(m.scene.layers.count, 2)
        XCTAssertEqual(at(1, 130), was, accuracy: 1e-3); XCTAssertLessThan(m.scene.layers[1].d["from"]!.double!, 8)
        // danced once and then it stands, when that is chosen
        m.scene.layers[0].d["end"] = .string("hold"); XCTAssertEqual(at(0, 60), 8); XCTAssertNotNil(m.tail(m.scene.layers[0], 100))
    }

    func testOpenItIsAliveAndClosedItsClipIsMade() async throws {
        let m = model(); m.addImages([page]); let id = m.scene.layers[0].id
        try await until("the first clip") { m.clipFile(m.scene.layers[0]) != nil }
        let first = m.clipFile(m.scene.layers[0])!; XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        m.openThing(id); XCTAssertEqual(m.clipOpen, id); XCTAssertNil(m.clipPlayer)
        let live = m.clipPage!, screen = PagePicture.Screen(live), win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 211, height: 119), styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = screen; screen.layoutSubtreeIfNeeded()
        m.clipTime = 0.5; try await until("0.5 s") { live.shown == 0.5 }
        var b = try await box(m); XCTAssertEqual(b[0], 100, accuracy: 1); XCTAssertEqual(b[1], 40, accuracy: 0.6); XCTAssertEqual(b[2], 320)      // the page is as wide as it wants, in any window
        // a value is seen at once and the clip waits until the page is closed
        m.scene.layers[0].d["page"] = .object(["folder": .string("assets/box"), "values": .object(["wide": .number(90)])]); live.give(live.asset.values(["wide": .number(90)]))
        try await until("the new width") { try await abs(self.box(m)[1] - 90) < 1 }
        try await Task.sleep(for: .seconds(1.3)); XCTAssertNil(m.clipFile(m.scene.layers[0])); XCTAssertNil(m.pages.making)
        m.toggleClip(); try await until("it plays") { m.clipTime > 0.7 }; try await until("it ends") { !m.clipPlaying }; b = try await box(m); XCTAssertGreaterThan(b[0], 170)
        m.closeClip(); XCTAssertNil(m.clipPage)
        try await until("the new clip") { m.clipFile(m.scene.layers[0]) != nil }; XCTAssertNotEqual(m.clipFile(m.scene.layers[0]), first)
        m.screen = .editor; let steps = m.history.done.count; m.undo(); XCTAssertEqual(m.clipFile(m.scene.layers[0]), first); XCTAssertEqual(m.history.done.count, steps - 1)      // the old one is still there
    }

    func testAPageWithAClockOfItsOwnAndAChangedFile() async throws {
        try write(move: 200, script: "<script>let n=0;setInterval(()=>{n++;document.title=n},100)</script>")
        let m = model(); m.addImages([page]); m.openClip(m.scene.layers[0].id); let live = m.clipPage!
        func count() async throws -> Int { Int(try await live.web.callAsyncJavaScript("return document.title", arguments: [:], contentWorld: .page) as? String ?? "") ?? 0 }
        m.clipTime = 0.85; try await until("forward") { live.shown == 0.85 }; var n = try await count(); XCTAssertEqual(n, 8)
        m.clipTime = 0.35; try await until("back") { live.shown == 0.35 }; n = try await count(); XCTAssertEqual(n, 3)
        try await Task.sleep(for: .seconds(1)); let copy = dir.appendingPathComponent("project/assets/box/index.html")
        try String(contentsOf: copy, encoding: .utf8).replacingOccurrences(of: "200px", with: "100px").write(to: copy, atomically: true, encoding: .utf8)
        try await until("the changed page") { try await abs(self.box(m)[0] - 35) < 1 && live.shown == 0.35 }
    }

    func testWhatGoesWrongIsSaid() async throws {
        try write(move: 200, script: "<script>window.clip = {prepare() { throw new Error('no honey') }}</script>")
        let m = model(); m.addImages([page]); let w = m.wish(m.scene.layers[0])!
        try await until("the trouble") { m.pages.trouble(w) != nil }; XCTAssertTrue(m.pages.trouble(w)!.contains("no honey")); XCTAssertNil(m.pages.making)
        m.openClip(m.scene.layers[0].id); try await until("in the window") { m.clipPage?.trouble?.contains("no honey") == true }
    }
}
