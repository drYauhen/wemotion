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

    func testTakeAndGiveInTheFamily() throws {
        try ##"{"name": "Box", "size": [320, 180], "duration": 1, "controls": [{"id": "style", "name": "Style", "kind": "choice", "value": "paper", "options": ["paper", "line"]}, {"id": "thick", "name": "Thick", "kind": "number", "value": 0.4, "min": 0, "max": 1, "when": {"style": ["line"]}}, {"id": "hair", "name": "Hair", "kind": "color", "value": "#000000"}]}"##.write(to: page.appendingPathComponent("asset.json"), atomically: true, encoding: .utf8)
        let m = model(); m.addImages([page]); let folder = m.scene.layers[0].d["page"]!.object!["folder"]!
        func girl(_ n: String, _ v: Dict, _ more: Dict = [:]) -> JSONValue { .object(["type": .string("video"), "name": .string(n), "page": .object(["folder": folder, "values": .object(v)])].merging(more) { $1 }) }
        func slide(_ n: String, _ l: [JSONValue], _ more: Dict = [:]) -> JSONValue { .object(["type": .string("slide"), "name": .string(n), "layers": .array(l)].merging(more) { $1 }) }
        func thick(_ x: Double) -> Dict { ["style": .string("line"), "thick": .number(x)] }
        var s = SceneDoc(json: ["width": .number(320), "height": .number(180), "fps": .number(10), "duration": .number(10)])
        s.props["shared"] = .object(["Hall": .object(["duration": .number(5), "layers": .array([girl("Eva", thick(0.8))])]), "Attic": .object(["duration": .number(5), "layers": .array([girl("Old", thick(0.8))])])])
        s.layers = SceneDoc(json: ["layers": .array([
            slide("First", [girl("Anna", thick(0.1)), girl("Zoe", ["style": .string("paper")])]),
            slide("Second", [slide("Deep", [girl("Bella", thick(0.9)), girl("Bella", thick(0.9)), girl("Bella", thick(0.7))])]),
            slide("Third", [girl("Bella", thick(0.9)), girl("Cleo", thick(0.6))], ["locked": .bool(true)]),
            .object(["type": .string("slide"), "name": .string("H1"), "use": .string("Hall")]), .object(["type": .string("slide"), "name": .string("H2"), "use": .string("Hall")]),
            .object(["type": .string("slide"), "name": .string("A1"), "use": .string("Attic")]), .object(["type": .string("slide"), "name": .string("A2"), "use": .string("Attic"), "locked": .bool(true)])])]).layers
        m.loadDoc(s, dir: dir.appendingPathComponent("project")); m.openSlide(m.scene.layers[0].id); let me = m.scene.layers[0]; m.selected = [me.id]
        let c = m.pageAsset(me)!.controls[1], kin = m.kin(of: me)
        XCTAssertEqual(kin.map { "\($0.name) \($0.places) \($0.locked)" }.sorted(), ["Bella 1 0", "Bella 3 1", "Cleo 1 1", "Eva 1 0", "Old 1 1", "Zoe 1 0"])
        XCTAssertEqual(kin.filter { !$0.has(c) }.map(\.name), ["Zoe"]); XCTAssertEqual(kin.first { $0.places == 3 }?.slides, ["Deep", "Third"])
        // alone, or the same in several places: there is nobody to take from, and no pipette
        let one = AppModel(); one.loadDoc(SceneDoc(json: ["width": .number(320), "height": .number(180), "duration": .number(10), "layers": .array([girl("Anna", thick(0.1)), slide("Again", [girl("Anna", thick(0.1))])])]), dir: dir.appendingPathComponent("project"))
        XCTAssertNotNil(one.pageAsset(one.scene.layers[0])); XCTAssertTrue(one.kin(of: one.scene.layers[0]).isEmpty)
        // to all: the other style and what is locked stay as they are, the open slide and the selection too
        let before = m.project, steps = m.history.done.count; m.give(c, .number(0.1), to: kin.filter { $0.has(c) })
        func all() -> [String: [Double?]] { var o: [String: [Double?]] = [:]
            func walk(_ v: JSONValue) { if let d = v.object { if let p = d["page"]?.object { o[d["name"]!.string!, default: []].append(p["values"]?.object?["thick"]?.double) } else { for k in d.keys.sorted() { walk(d[k]!) } } } else { v.array?.forEach(walk) } }
            walk(.object(m.project.json)); return o }
        XCTAssertEqual(all(), ["Anna": [0.1], "Zoe": [nil], "Bella": [0.1, 0.1, 0.1, 0.9], "Cleo": [0.6], "Eva": [0.1], "Old": [0.8]])
        XCTAssertEqual(m.scene.layers.map(\.title), ["Anna", "Zoe"]); XCTAssertEqual(m.selected, [me.id]); XCTAssertEqual(m.history.done.count, steps + 1)
        m.undo(); XCTAssertEqual(m.project, before); m.redo()
        // the value of the page itself is not written, and only the one that is meant gets it
        m.give(c, c.value, to: m.kin(of: me).filter { $0.name == "Eva" }); XCTAssertEqual(all()["Eva"], [nil]); XCTAssertEqual(all()["Bella"], [0.1, 0.1, 0.1, 0.9])
        XCTAssertFalse(c.takes(.number(3))); XCTAssertFalse(m.pageAsset(me)!.controls[0].takes(.string("clay")))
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

    func testAPageHearsTheSong() async throws {
        try #"{"name": "Ear", "size": [320, 180], "duration": 1, "transparent": true, "song": true}"#.write(to: page.appendingPathComponent("asset.json"), atomically: true, encoding: .utf8)
        try "<!DOCTYPE html><style>body{margin:0}#b{position:absolute;height:60px;background:red}</style><div id=b></div><script>let s; window.clip = {prepare(v, i) { s = i.song }, show(t) { b.style.width = (s ? s.lines[0].words[0].start * 100 : 10) + 'px' }}</script>".write(to: page.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try #"{"lines": [{"id": "L1", "text": "Two", "start_s": 12, "end_s": 13, "words": [{"text": "Two", "start_s": 12, "end_s": 13}]}]}"#.write(to: dir.appendingPathComponent("project/song.json"), atomically: true, encoding: .utf8)
        let m = model(); m.scene.props["music"] = .object(["song": .string("song.json"), "offset": .number(-10)]); m.addImages([page]); let id = m.scene.layers[0].id
        m.scene.layers[0].d["start"] = .number(1)
        func made() async throws -> URL { try await until("its clip") { await m.pages.look(m); return m.clipFile(m.scene.layers[0]).map { FileManager.default.fileExists(atPath: $0.path) } == true }; return m.clipFile(m.scene.layers[0])! }
        let a = try await made(); XCTAssertEqual(m.pages.heard.map(\.at), [11])
        XCTAssertEqual(a.deletingPathExtension().lastPathComponent, m.pages.heard[0].wish.key)      // whole numbers on the way through the app: still the clip that the engine looks for
        m.openClip(id); try await until("alive, it hears the same") { await m.pages.look(m); guard m.clipPage?.shown != nil else { return false }; return try await box(m)[1] == 100 }; m.closeClip()
        m.scene.layers[0].d["start"] = .number(0.5); try await until("asked anew") { await m.pages.look(m); return m.pages.heard.map(\.at) == [10.5] }
        let b = try await made(); XCTAssertNotEqual(a, b)      // at another place in the song it is another clip
        m.scene.layers[0].d["start"] = .number(1); try await until("asked again") { await m.pages.look(m); return m.pages.heard.map(\.at) == [11] }
        let c = try await made(); XCTAssertEqual(a, c); XCTAssertTrue(m.pages.failed.isEmpty)
    }

    func testThePreviewVideoWaitsForAllClips() async throws {
        let m = model(); m.addImages([page]); m.addImages([page]); m.scene.layers[1].d["page"] = .object(["folder": .string("assets/box"), "values": .object(["wide": .number(70)])])
        var began = 0; let count = m.$videoRendering.filter { $0 }.sink { _ in began += 1 }; defer { count.cancel(); m.cancelVideo() }
        m.mode = .video; XCTAssertEqual(began, 1)
        try await until("both clips") { m.pages.made.count == 2 && m.pages.making == nil }; XCTAssertEqual(began, 2)      // once more for both of them, not once for each
    }

    func testWhatGoesWrongIsSaid() async throws {
        try write(move: 200, script: "<script>window.clip = {prepare() { throw new Error('no honey') }}</script>")
        let m = model(); m.addImages([page]); let w = m.wish(m.scene.layers[0])!
        try await until("the trouble") { m.pages.trouble(w) != nil }; XCTAssertTrue(m.pages.trouble(w)!.contains("no honey")); XCTAssertNil(m.pages.making)
        m.openClip(m.scene.layers[0].id); try await until("in the window") { m.clipPage?.trouble?.contains("no honey") == true }
    }
}
