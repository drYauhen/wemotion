import AVFoundation
import AVKit
import XCTest
import SwiftUI
import Combine
import UniformTypeIdentifiers
@testable import WeMotion

/// Draws the real window off screen on a copy of a library. Skipped unless both are set:
/// WEMOTION_TEST_LIBRARY=<copy of a library> WEMOTION_TEST_SHOTS=<folder> swift test --filter WindowTests
@MainActor
final class WindowTests: XCTestCase {
    var model: AppModel!, window: NSWindow!, shots = ""

    override func setUp() async throws {
        let e = ProcessInfo.processInfo.environment
        guard let lib = e["WEMOTION_TEST_LIBRARY"], let out = e["WEMOTION_TEST_SHOTS"] else { throw XCTSkip("no library copy given") }
        UserDefaults.standard.set(lib, forKey: "libraryDir"); shots = out
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        _ = NSApplication.shared
        Films.folder = FileManager.default.temporaryDirectory.appendingPathComponent("films-\(UUID().uuidString)")      // not the ones of the person
        model = AppModel(); model.inFront = { true }      // the window is off screen, but the person sits in front of it
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1440, height: 900), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 868))
        try await until { self.model.screen == .library && !self.model.projects.isEmpty }
    }
    override func tearDown() async throws { model?.server.stop(); window?.close() }

    func until(_ s: Double = 20, line: UInt = #line, _ ok: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(s)
        while !ok() { if Date() > end { return XCTFail("timed out", line: line) }; try await Task.sleep(nanoseconds: 50_000_000) }
    }
    func pause(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func shot(_ name: String) throws {
        let v = window.contentView!; v.layoutSubtreeIfNeeded(); v.displayIfNeeded()
        let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: r)
        try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
    }
    func open(_ name: String) async throws {
        model.openProject(try XCTUnwrap(model.projects.first { $0.name == name }))
        try await until { self.model.projectDir?.lastPathComponent == name }
        try await pause(4)
    }

    /// “Errors and Marks Demo”: Play stops at each of its two errors once, quick marks are set while it plays.
    func testPlayStopsAtAnError() async throws {
        guard model.projects.contains(where: { $0.name == "Errors and Marks Demo" }) else { throw XCTSkip("no such project") }
        model.quiet = true; try await open("Errors and Marks Demo"); model.marksExpanded = true; model.mode = .animate; model.time = 1
        model.togglePlay(); try await until { self.model.time > 1.6 }; model.addQuickMark(); XCTAssertTrue(model.playing)
        try await until { !self.model.playing }; XCTAssertEqual(model.time, 3, accuracy: 0.4); try await pause(1); XCTAssertTrue(model.stuckHere?.text.contains("`down`") == true); try shot("stopped-1")
        model.togglePlay(); try await until { self.model.time > 5 }; model.addQuickMark(); XCTAssertNil(model.stuck)
        try await until { !self.model.playing }; XCTAssertEqual(model.time, 7.2, accuracy: 0.4); XCTAssertEqual(model.troublesHere.count, 2); try await pause(1); try shot("stopped-2")
        model.scene.layers[1].d["transition"] = .object(["preset": .string("push"), "duration": .number(1), "params": .object(["from": .string("down")])])
        try await until { self.model.troublesHere.count == 1 }; XCTAssertNotNil(model.stuckHere); model.marksExpanded = false; try await pause(1); try shot("one-repaired")
    }

    /// “Long”, a copy of a long project: how long the window is busy when the playhead goes somewhere else in Animate, and when the frame is there.
    func testThePlayheadInALongProject() async throws {
        guard model.projects.contains(where: { $0.name == "Long" }) else { throw XCTSkip("no such project") }
        model.quiet = true; try await open("Long"); model.mode = .animate; try await until(120) { self.model.previewImage != nil && self.model.waiting == nil }; try await pause(3)
        func go(_ t: Double) async throws -> (busy: Double, frame: Double) {
            let was = model.previewImage, a = Date(); model.time = t
            await Task.yield(); window.contentView!.layoutSubtreeIfNeeded(); window.displayIfNeeded(); try await Task.sleep(nanoseconds: 1_000_000); let busy = Date().timeIntervalSince(a)
            while model.previewImage === was, Date().timeIntervalSince(a) < 5 { try await Task.sleep(nanoseconds: 1_000_000) }
            return (busy * 1000, Date().timeIntervalSince(a) * 1000)
        }
        func say(_ n: String, _ v: [(busy: Double, frame: Double)]) { let b = v.map(\.busy).sorted(), f = v.map(\.frame).sorted(); print("SPEED \(n): window busy \(Int(b[b.count / 2])) ms (at most \(Int(b.last!))), the frame after \(Int(f[f.count / 2])) ms (at most \(Int(f.last!)))") }
        var jumps: [(busy: Double, frame: Double)] = [], steps = jumps
        for i in 0..<30 { jumps.append(try await go(Double(i * 73 % 230) + 0.5)); try await pause(0.7) }
        for i in 0..<60 { steps.append(try await go(60 + Double(i) / 24)) }
        say("jumps", jumps); say("one frame after another", steps)
        model.time = 60; try await pause(1); var n = 0; let seen = model.canvas.$image.dropFirst().sink { _ in n += 1 }; model.togglePlay(); try await pause(5); model.togglePlay(); print("SPEED playing: \(Double(n) / 5) frames a second"); withExtendedLifetime(seen) {}
        try shot("long-animate")
    }

    /// The flag of an agent beside one of the person, and what its window shows.
    func testTheWindowOfAMark() async throws {
        guard model.projects.contains(where: { $0.name == "Errors and Marks Demo" }) else { throw XCTSkip("no such project") }
        try await open("Errors and Marks Demo"); model.marksExpanded = true; model.deleteAllQuickMarks()
        let said = QuickMark(n: 1, t: 6, text: "The scooter is small for such a long piece. Look until 0:08", by: "Claude"), own = QuickMark(n: 2, t: 9); model.scene.quickMarks = [said, own]
        try await pause(1.5); try shot("mark-flags"); model.marksExpanded = false; try await pause(0.5); try shot("mark-ticks")
        window.contentView = NSHostingView(rootView: HStack(alignment: .top) { MarkNote(mark: said, writing: .constant(false)) {}; MarkNote(mark: said, writing: .constant(true)) {}; MarkNote(mark: own, writing: .constant(false)) {} }
            .environmentObject(model).padding().background(Color(nsColor: .windowBackgroundColor)))
        try await pause(0.5); try shot("mark-windows")
    }

    /// A copy of “Go-Go Girl, Ribbon and Stripes”: the tree on the left, its rows chosen as with a click, in a wide and in a narrow list.
    func testTree() async throws {
        let name = "Go-Go Girl, Ribbon and Stripes"; guard model.projects.contains(where: { $0.name == name }) else { throw XCTSkip("no such project") }
        try await open(name); func ready() async throws { try await until(60) { self.model.waiting == nil }; try await pause(1) }; try await ready(); try shot("tree-folded")
        func ms(_ n: Int, _ f: () -> Void) -> Double { let t = Date(); for _ in 0..<n { f() }; return Date().timeIntervalSince(t) * 1000 / Double(n) }
        let first = ms(1) { model.unfoldAll() }; let count = model.outline().count, again = ms(200) { _ = model.outline() }
        let start = model.scene, edit = ms(10) { model.scene.layers[0].d["name"] = .string("\(Double.random(in: 0...1))"); _ = model.outline() }
        print("TREE rows \(count), first \(first) ms, while it plays \(again) ms, after an edit \(edit) ms"); model.scene = start
        XCTAssertLessThan(again, 1); try await pause(1); try shot("tree-unfolded")
        var table: NSTableView?; func find(_ v: NSView) { if let t = v as? NSTableView, t.numberOfRows > count { table = t }; v.subviews.forEach(find) }; find(window.contentView!)
        let t = try XCTUnwrap(table), rows = model.outline()
        func click(_ way: [Int]) async throws {
            let k = model.outline().firstIndex { $0.way == way }!, at = (0..<t.numberOfRows).first { t.numberOfRows - $0 == model.outline().count - k }!
            t.scrollRowToVisible(at); try await pause(0.3); t.selectRowIndexes([at], byExtendingSelection: false); try await pause(0.3)      // as a click does it
            try await ready()
        }
        let deep = rows.max { $0.way.count < $1.way.count }!, up = rows.first { $0.way.count == 1 && $0.way[0] != deep.way[0] }!
        try await click(deep.way); XCTAssertEqual(model.trail.count, deep.way.count - 1); XCTAssertEqual(model.selection, deep.id); try await pause(2); try shot("tree-deep")
        try await click(up.way); XCTAssertEqual(model.trail.count, 0); XCTAssertEqual(model.selection, up.id); try shot("tree-up")
        model.go(to: deep.way); model.foldAll(); model.selected = []; try await ready()
        for w in [200.0, 240] {
            window.contentView = NSHostingView(rootView: LayerList().environmentObject(model).listStyle(.sidebar).frame(width: w, height: 868).background(Color(nsColor: .windowBackgroundColor))); window.setContentSize(NSSize(width: w, height: 868))
            try await pause(1.5); try shot("tree-\(Int(w))")
        }
    }

    /// A copy of “Covered Layers”: the frame and the name of a layer that is fully covered.
    func testFrameOfACoveredLayer() async throws {
        guard model.projects.contains(where: { $0.name == "Covered Layers" }) else { throw XCTSkip("no such project") }
        try await open("Covered Layers"); model.mode = .edit; try await until { self.model.layout.count == 4 }; model.optionDown = { true }
        for n in ["Cover Yellow", "Cover Green", "Hidden Circle", "Hidden Square"] {
            model.pressCanvas(at: CGPoint(x: 960, y: 540)); model.releaseCanvas(); try await pause(0.6)
            XCTAssertEqual(model.scene.layers.first { $0.id == model.selection }?.title, n); try shot("covered-\(model.reached?.n ?? 0)")
        }
    }

    /// A copy of “Girl Kit”: the style on top, under it only its own settings, and which style the others have.
    func testStylesOfAPage() async throws {
        guard model.projects.contains(where: { $0.name == "Girl Kit" }) else { throw XCTSkip("no such project") }
        try await open("Girl Kit"); model.openSlide(model.scene.layers[0].id); let i = model.scene.layers.firstIndex { $0.type == "video" }!, id = model.scene.layers[i].id
        func style(_ s: String) { var v = model.scene.layers[i].d["page"]!.object!["values"]!.object!; v["style"] = .string(s); model.scene.layers[i].d["page"] = .object(["folder": .string("assets/girl"), "values": .object(v)]) }
        style("paper shapes"); model.selected = [id]; model.openClip(id); model.clipTime = 3; try await pause(8); try shot("style-first"); style("thin line")
        try await pause(3); try shot("style-other"); let page = model.clipPage!; XCTAssertNil(page.trouble)
        try NSBitmapImageRep(data: try await page.web.takeSnapshot(configuration: nil).tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(shots)/style-page.png")); model.closeClip()
    }

    /// A copy of “Thin Line Girls”: a pipette beside every control that others have too, and its list.
    func testFamilyOfAPage() async throws {
        guard model.projects.contains(where: { $0.name == "Thin Line Girls" }) else { throw XCTSkip("no such project") }
        try await open("Thin Line Girls"); model.openSlide(model.scene.layers[0].id); let i = model.scene.layers.firstIndex { $0.type == "video" }!, l = model.scene.layers[i]
        model.selected = [l.id]; model.openClip(l.id); try await pause(4); try shot("family-inspector")
        let c = model.pageAsset(l)!.controls.first { $0.id == "line" }!, all = model.kin(of: l).filter { $0.has(c) }; XCTAssertGreaterThan(all.count, 2)
        func list(_ n: String, _ c: PageAsset.Control, _ v: JSONValue) async throws {
            let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 700), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false
            let h = NSHostingView(rootView: KinList(control: c, layer: model.scene.layers[i], value: v, take: { _ in }, pages: model.pages).environmentObject(model).background(Color(nsColor: .windowBackgroundColor))); w.contentView = h
            try await pause(3); h.layoutSubtreeIfNeeded(); let r = h.bitmapImageRepForCachingDisplay(in: h.bounds)!; h.cacheDisplay(in: h.bounds, to: r)
            try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(shots)/\(n).png")); w.close()
        }
        func mine(_ c: PageAsset.Control) -> JSONValue { model.scene.layers[i].d["page"]?.object?["values"]?.object?[c.id] ?? c.value }
        try await until(60) { all.allSatisfy { self.model.clipFile($0.layer) != nil } }
        var p = model.scene.layers[i].d["page"]!.object!, v = p["values"]!.object!; v["line"] = .number(0.9); p["values"] = .object(v); model.scene.layers[i].d["page"] = .object(p)
        try await list("family-line", c, mine(c)); let hair = model.pageAsset(l)!.controls.first { $0.id == "hairColor" }!; try await list("family-hair", hair, mine(hair))
        let page = model.clipPage; model.give(c, mine(c), to: all); XCTAssertTrue(model.clipPage === page && page != nil)      // the open page stays open
        try await list("family-making", c, mine(c)); try shot("family-after"); model.closeClip()
        try await until(90) { self.model.kin(of: self.model.scene.layers[i]).allSatisfy { self.model.clipFile($0.layer) != nil } }; try await pause(2); try shot("family-done")
    }

    /// A copy of “Backwards Demo”: the switch, the curve turned around, and a clip that is open plays from its end.
    func testBackwards() async throws {
        guard model.projects.contains(where: { $0.name == "Backwards Demo" }) else { throw XCTSkip("no such project") }
        try await open("Backwards Demo"); let i = model.scene.layers.firstIndex { $0.title == "Bike, curve and a stop" }!, l = model.scene.layers[i]
        model.selected = [l.id]; model.time = 12; model.openSpeed(l.id); try await pause(3); try shot("backwards-curve")
        model.openClip(l.id); model.clipTime = 2.5; try await pause(2); try shot("backwards-inside")
        let from = model.clipTime; model.toggleClip(); try await pause(1.5); XCTAssertLessThan(model.clipTime, from - 0.1); XCTAssertTrue(model.clipPlaying); try shot("backwards-playing")
        try await until(8) { !self.model.clipPlaying }; XCTAssertLessThan(model.clipTime, 0.1)
        model.toggleClip(); try await pause(1); XCTAssertGreaterThan(model.clipTime, 4); model.toggleClip(); model.closeClip()
    }

    /// A copy of “Ribbon and Stripes Demo”: colors of the project, a ribbon with its points on the canvas, stripes, a wheel.
    func testRibbonAndStripes() async throws {
        guard model.projects.contains(where: { $0.name == "Ribbon and Stripes Demo" }) else { throw XCTSkip("no such project") }
        try await open("Ribbon and Stripes Demo"); XCTAssertFalse(model.catalog.ribbon.isEmpty); XCTAssertEqual(model.catalog.colorSets.count, 6)
        model.selected = []; try await pause(2); try shot("ribbon-colors"); model.mode = .edit
        for (i, n) in ["stripes", "wheel", "points", "floor"].enumerated() { model.selected = [model.scene.layers[i].id]; try await pause(2); try shot("ribbon-\(n)") }
        model.scene.props["colors"] = .object(model.catalog.colorSets[1].colors); model.addShape(); do { let i = model.selectedIndex!; model.scene.layers[i].d = BandPieces.shape(.wheel, model.scene.width, model.scene.height, from: model.scene.layers[i].d) }; try await pause(2); XCTAssertEqual(Roles.hex("main"), "#1F7FA8"); XCTAssertTrue(model.warnings.isEmpty); try shot("ribbon-sea")
        model.addRibbon(); try await pause(2); try shot("ribbon-new"); model.addRibbon(.floor); try await pause(2); XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)");
    }

    /// A copy of “Go Template, Color Bands”: a slide and the project change their style, what was changed by hand stays; the template comes by a line and by beats.
    func testStylesAndStagedTemplates() async throws {
        guard model.projects.contains(where: { $0.name == "Go Template, Color Bands" }) else { throw XCTSkip("no such project") }
        try await open("Go Template, Color Bands"); model.mode = .animate; XCTAssertEqual(model.catalog.layerRoles.count, 7); XCTAssertTrue(model.catalog.styles.contains { $0.name == "Thin Line" })
        let id = model.scene.layers[0].id; model.selected = [id]; model.time = 1.4; try await pause(3); try shot("style-slide")
        model.inside(id) { s in let i = s.layers.firstIndex { $0.d["role"] == .string("background") }!; s.layers[i].d["color"] = .string("#FF0000") }
        let before = model.scene, news = await model.restyle(id, to: "Thin Line"); XCTAssertEqual(news?.kept, ["Wall"]); XCTAssertEqual(model.style(of: id), "Thin Line"); XCTAssertEqual(model.style(of: model.scene.layers[1].id), "Color Bands")
        try await pause(3); try shot("style-slide-thin"); model.undo(); XCTAssertEqual(model.scene, before)
        model.openSlide(id); model.selected = []; _ = await model.restyle(nil, to: "Thin Line"); XCTAssertEqual(model.style(of: nil), "Thin Line"); try await pause(2); try shot("style-open")
        model.selected = [model.scene.layers.first { $0.title == "Heroine" || $0.d["name"] == .string("Heroine") }!.id]; try await pause(2); try shot("style-role"); model.closeSlides(to: 0); XCTAssertEqual(model.style(of: id), "Thin Line")
        model.selected = []; _ = await model.restyle(nil, to: "Thin Line", over: true); try await pause(3); XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)"); try shot("style-project")

        let go = try await XCTUnwrapAsync(await model.allTemplates().first { $0.name == "Go" }); XCTAssertEqual(go.styles.count, 2); XCTAssertEqual(go.thumbs.count, 2); XCTAssertEqual(model.linesHere.first?.line.text, "I’m not an angel")
        model.scene.layers = []; await model.insertStaged(go, style: "Thin Line", line: model.linesHere[1]); XCTAssertEqual(model.scene.layers.count, 1); XCTAssertEqual(model.scene.layers[0].d["start"]?.double ?? 0, 2.758, accuracy: 0.01)
        XCTAssertNotNil(model.scene.layers[0].pin("start")); XCTAssertEqual(model.scene.places(in: 0).filter(\.layer.isEmptyPlace).count, 3); try await pause(3); try shot("staged-empty")
        let clip = try XCTUnwrap((before.layers[0].d["layers"]?.array ?? []).compactMap { $0.object }.first { $0["name"] == .string("Heroine") }?["src"]?.string)
        model.fillEmpty(0, with: [clip, clip, clip].map { URL(fileURLWithPath: $0) }); try await until(60) { self.model.scene.places(in: 0).allSatisfy { !$0.layer.isEmptyPlace } }; model.time = 4.5; try await pause(4); try shot("staged-filled")
        XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)"); model.time = 7; model.selected = []; await model.insertStaged(go, style: "Color Bands", line: nil); XCTAssertEqual(model.scene.layers.count, 2); XCTAssertNotNil(model.scene.layers[1].pin("start")?["beat"])
        let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 720, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: TemplatePicker().environmentObject(model).background(Color.white)); w.orderFront(nil)
        let main = window; window = w; try await pause(2); try shot("staged-picker"); window = main; w.close()
    }
    /// A copy of “Go Template, Color Bands”: a slide without roles gets guessed ones, changes its style, is saved and comes back as it was saved.
    func testRolesOfAnOwnSlide() async throws {
        guard model.projects.contains(where: { $0.name == "Go Template, Color Bands" }) else { throw XCTSkip("no such project") }
        try await open("Go Template, Color Bands"); model.mode = .animate; let id = model.scene.layers[0].id, whole = model.scene
        let was = model.roleThings(in: id); XCTAssertEqual(was.count, 8)
        model.inside(id) { s in for i in s.layers.indices { s.layers[i].d["role"] = nil; s.layers[i].d["styled"] = nil }; s.props["style"] = nil }
        model.inside(id) { s in let i = s.layers.firstIndex { $0.d["name"] == .string("Wall") }!; s.layers[i].d["color"] = .string("#334455") }
        if let i = model.scene.layers.firstIndex(where: { $0.id == id }) { model.scene.layers[i].d["style"] = nil }
        let things = model.roleThings(in: id); XCTAssertEqual(things.map(\.guess), was.map(\.role)); XCTAssertTrue(things.allSatisfy { $0.role == nil })
        model.selected = [id]; model.time = 1.4; try await pause(3); try shot("roles-none")
        let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 560, height: 450), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: RolesSheet(things: things).environmentObject(model).background(Color.white)); w.orderFront(nil)
        let main = window; window = w; try await pause(1); try shot("roles-sheet"); window = main; w.close()
        model.setRoles(Dictionary(uniqueKeysWithValues: things.dropFirst().map { ($0.path, $0.guess) })); try await pause(2); try shot("roles-some")
        XCTAssertEqual(model.roleThings(in: id).filter { $0.role != nil }.count, 7); model.undo(); XCTAssertTrue(model.roleThings(in: id).allSatisfy { $0.role == nil })
        model.setRoles(Dictionary(uniqueKeysWithValues: things.map { ($0.path, $0.guess) })); try await pause(1)
        let long = model.scene.layers.first { $0.id == id }!.d["duration"]
        let saved = await model.saveTemplate(id, name: "Own One"); XCTAssertNotNil(saved)
        let t = try await XCTUnwrapAsync(await model.allTemplates().first { $0.name == "Own One" }); XCTAssertEqual(t.styles.count, 2); XCTAssertFalse(t.isStaged)
        model.selected = []; await model.insertTemplate(t); let a = try XCTUnwrap(model.scene.layers.first { $0.title == "Own One" }); XCTAssertEqual(a.d["duration"], long); XCTAssertNil(a.d["style"])
        func wall(_ l: Layer) -> JSONValue? { model.scene.opened(l).layers.first { $0.d["name"] == .string("Wall") }?.d["color"] }
        XCTAssertEqual(wall(a), .string("#334455")); model.scene.layers.removeAll { $0.id == a.id }
        await model.insertTemplate(t, style: "Thin Line"); let b = try XCTUnwrap(model.scene.layers.first { $0.title == "Own One" }); XCTAssertEqual(b.d["style"], .string("Thin Line")); XCTAssertEqual(wall(b), .string("light")); model.scene = whole; try await pause(3)
    }
    /// The place of the templates: a copy of a ready one is opened and changed, one layer is saved as a template; what was made from one stays.
    func testTemplatesPlace() async throws {
        guard model.projects.contains(where: { $0.name == "Go Template, Color Bands" }) else { throw XCTSkip("no such project") }
        let fm = FileManager.default; for t in model.templates() where ["Go, mine", "My Floor"].contains(t.name) { try fm.removeItem(at: t.url) }
        try await open("Go Template, Color Bands"); model.openSlide(model.scene.layers[0].id)
        let floor = try XCTUnwrap(model.scene.layers.first { $0.type == "ribbon" }), saved = await model.saveTemplate(floor.id, name: "My Floor"); XCTAssertNotNil(saved)
        model.closeSlides(to: 0); let whole = model.scene
        let mine = try await XCTUnwrapAsync(await model.allTemplates().first { $0.name == "My Floor" }); XCTAssertNotNil(mine.thumb)
        model.selected = []; await model.insertTemplate(mine); let made = try XCTUnwrap(model.scene.layers.first { $0.title == "My Floor" }); XCTAssertEqual(model.scene.opened(made).layers.map(\.type), ["ribbon"]); XCTAssertEqual(model.scene.opened(made).layers[0].d["ribbon"], floor.d["ribbon"])
        model.scene = whole; try await pause(2); model.showLibrary(); try await until { self.model.screen == .library }; XCTAssertFalse(model.inTemplates)
        let go = try await XCTUnwrapAsync(await model.allTemplates().first { $0.name == "Go" }), was = try String(contentsOf: go.sceneURL, encoding: .utf8), own = try await XCTUnwrapAsync(await model.copyTemplate(go)); XCTAssertEqual(own.lastPathComponent, "Go, mine")
        model.inTemplates = true; try await pause(2); try shot("templates-place")
        let pic = try Data(contentsOf: own.appendingPathComponent("thumb.png"))
        model.openProject(ProjectInfo(url: own, modified: .now, thumb: nil)); try await until { self.model.projectDir == own && self.model.screen == .editor }; XCTAssertEqual(model.trail.count, 1); XCTAssertEqual(model.scene.layers.count, 7)
        let i = try XCTUnwrap(model.scene.layers.firstIndex { $0.d["role"] == .string("background") }); model.scene.layers[i].d["color"] = .string("#112233"); model.mode = .animate; try await pause(4); try shot("template-open")
        model.showLibrary(); try await until { self.model.screen == .library }; XCTAssertTrue(model.inTemplates); try await pause(2)
        XCTAssertTrue(try String(contentsOf: own.appendingPathComponent("scene.yaml"), encoding: .utf8).contains("#112233")); XCTAssertEqual(try Data(contentsOf: own.appendingPathComponent("thumb.png")), pic); XCTAssertEqual(try String(contentsOf: go.sceneURL, encoding: .utf8), was)
        let all = await model.allTemplates(), again = try XCTUnwrap(all.first { $0.name == "Go, mine" }); XCTAssertTrue(again.isStaged, "it keeps its timing")
        try await open("Go Template, Color Bands"); await model.insertStaged(again, style: "Thin Line", line: model.linesHere[1]); let put = try XCTUnwrap(model.scene.layers.first { $0.title == "Go, mine" })
        XCTAssertEqual(model.scene.opened(put).layers.first { $0.d["role"] == .string("background") }?.d["color"], .string("#112233"), "changed by hand, it stays in every style"); XCTAssertEqual(put.d["style"], .string("Thin Line")); model.scene = whole; try await pause(2)
        XCTAssertTrue(all.filter(\.ready).map(\.name).contains("Go"))
    }
    /// Every template that comes with the program, in an empty project: it is listed, cannot be thrown away, a copy of it opens, and it is put in with its web page and without a word from the engine.
    func testReadyTemplates() async throws {
        let fm = FileManager.default; for t in model.templates() where t.url.lastPathComponent.contains(", mine") || t.url.lastPathComponent == "Paper Window" { try fm.removeItem(at: t.url) }
        let here = try fm.contentsOfDirectory(atPath: model.readyTemplatesDir.path).filter { !$0.hasPrefix(".") }.sorted(), ready = await model.allTemplates().filter(\.ready)
        XCTAssertEqual(ready.map(\.name).sorted(), here); XCTAssertTrue(ready.allSatisfy { $0.thumb != nil && $0.isStaged && !$0.about.isEmpty })
        for t in ready { model.trashTemplate(t); model.renameTemplate(t, to: "Gone"); XCTAssertTrue(fm.fileExists(atPath: t.sceneURL.path)) }
        let window = try XCTUnwrap(ready.first { $0.name == "Paper Window" }), copied = await model.copyTemplate(window), own = try XCTUnwrap(copied)
        XCTAssertTrue(fm.fileExists(atPath: own.appendingPathComponent("assets/paper-world/asset.json").path)); try fm.copyItem(at: own, to: model.templatesDir.appendingPathComponent("Paper Window"))
        let all = await model.allTemplates(); XCTAssertEqual(all.filter { $0.name == "Paper Window" }.map(\.ready), [true], "the name belongs to the ready one"); XCTAssertEqual(all.filter { !$0.ready && $0.name.hasPrefix("Paper Window, mine") }.count, 2)
        model.inTemplates = true; try await pause(2); try shot("ready-templates"); model.inTemplates = false
        model.createProject(name: "Ready \(UUID().uuidString.prefix(4))", kind: .blank, width: 1920, height: 1080); try await until { self.model.screen == .editor && self.model.projectDir != nil }; try await pause(1)
        let pic = try XCTUnwrap(model.projectDir).appendingPathComponent("try.png"); try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(window.thumb?.tiffRepresentation))?.representation(using: .png, properties: [:])).write(to: pic)
        for t in ready {
            model.selected = []; await model.insertStaged(t, style: t.style, line: nil); let i = try XCTUnwrap(model.scene.layers.firstIndex { $0.title == t.name }, t.name)
            for p in model.scene.places(in: i) where p.layer.isMedia { model.fillPlace(p.path, with: pic) }
            try await until(60) { self.model.scene.places(in: i).allSatisfy { !$0.layer.isMedia || !$0.layer.isEmptyPlace } }; try await pause(3)      // a figure is looked for first
        }
        let made = try XCTUnwrap(model.scene.layers.first { $0.title == "Paper Window" }), inside = model.scene.opened(made).layers
        XCTAssertEqual(inside.compactMap { $0.d["src"]?.string }.count, 3, "the people before the window came along"); XCTAssertEqual(inside.first { $0.placeWith != nil }?.d["crop"], inside[0].d["crop"])
        model.mode = .animate; model.time = 2; try await until(60) { self.model.warnings.isEmpty }; XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)"); try await pause(3); try shot("ready-in-a-project")
    }
    /// Scenery: the heading and the colors in the window of the templates, a place in a ready set, and colors of only one thing in it.
    /// A slide with Travel and a thing that passes, with their settings beside them.
    func testTravel() async throws {
        guard model.projects.contains(where: { $0.name == "Walking Past" }) else { throw XCTSkip("no such project") }
        try await open("Walking Past"); let i = try XCTUnwrap(model.scene.layers.firstIndex { $0.title == "London" }); model.selected = [model.scene.layers[i].id]; model.time = 4
        
        let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 360, height: 760), styleMask: [.titled], backing: .buffered, defer: false), s = Subject(model, layer: model.scene.layers[i].id)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: Form { BehaviorFields(layer: s.layer, props: s.inside) }.formStyle(.grouped).environmentObject(model)); w.orderFront(nil); try await pause(2)
        let keep = window; window = w; try shot("travel-settings"); window = keep; w.close()
        model.openSlide(model.scene.layers[i].id); try await pause(3); try shot("travel-open")
        let bus = try XCTUnwrap(model.scene.layers.first { $0.title == "Bus" }); XCTAssertEqual(model.scene.role(bus), "2.7 away"); model.selected = [bus.id]; try await pause(2); try shot("travel-thing")
    }

    func testScenery() async throws {
        let all = await model.allTemplates(), london = try XCTUnwrap(all.first { $0.name == "London" }); XCTAssertEqual(london.group, "Scenery"); XCTAssertEqual(london.drawn, "Paper Cutout"); XCTAssertEqual(london.colors.count, 6)
        XCTAssertEqual(Set(london.colorThumbs.keys), Set(model.catalog.colorSets.map(\.name))); XCTAssertEqual(TemplateInfo.grouped(all.filter(\.ready)).map(\.title), ["Scenery", "More that comes with WeMotion"])
        model.createProject(name: "Scenery \(UUID().uuidString.prefix(4))", kind: .blank, width: 1920, height: 1080); try await until { self.model.screen == .editor && self.model.projectDir != nil }; try await pause(1)
        let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 720, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: TemplatePicker().environmentObject(model).background(Color.white)); w.orderFront(nil); try await pause(2)
        let keep = window; window = w; try shot("scenery-picker"); window = keep; w.close()
        await model.insertStaged(london, style: nil, line: nil, colors: "night"); let i = try XCTUnwrap(model.scene.layers.firstIndex { $0.title == "London" }); XCTAssertEqual(model.scene.opened(model.scene.layers[i]).props["colors"]?.object?["main"], .string("#5A4FCF"))
        model.mode = .animate; model.time = 2; try await pause(3); try shot("scenery-night")
        model.openSlide(model.scene.layers[i].id); let box = try XCTUnwrap(model.scene.layers.first { $0.title == "Phone box" }); model.selected = [box.id]
        let add = try XCTUnwrap(AddOn.all.first { $0.id == "own_colors" }), s = Subject(model, layer: box.id); XCTAssertTrue(add.fits(s)); XCTAssertEqual(s.drawnRoles, ["main", "dark", "cool", "light"]); add.start(s); XCTAssertTrue(add.isShown(Subject(model, layer: box.id)))
        XCTAssertEqual(model.scene.layers.first { $0.id == box.id }?.d["colors"]?.object?.count, 4); let k = try XCTUnwrap(model.scene.layers.firstIndex { $0.id == box.id }); var o = model.scene.layers[k].d["colors"]!.object!; o["main"] = .string("#E5484D"); model.scene.layers[k].d["colors"] = .object(o)
        XCTAssertFalse(add.fits(Subject(model, layer: model.scene.layers.first { $0.title == "People" }!.id))); try await pause(4); try shot("scenery-own-colors"); XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)")
    }
    private func XCTUnwrapAsync<T>(_ v: T?) async throws -> T { try XCTUnwrap(v) }

    /// A copy of “Song Fade Demo”: the fades in the settings of the song and in its lane, and the preview video keeps its picture when only a fade is new.
    func testSongFades() async throws {
        guard model.projects.contains(where: { $0.name == "Song Fade Demo" }) else { throw XCTSkip("no such project") }
        try await open("Song Fade Demo"); model.selected = []; try await pause(1); try shot("song-fade"); XCTAssertEqual(model.songHeard, 0...model.scene.duration)
        let was = AppModel.seen(model.videoKey); model.setSong(model.scene.song!.merging(["fade_out": .number(6)]) { $1 }, on: nil); try await pause(1); try shot("song-fade-longer")
        XCTAssertEqual(was, AppModel.seen(model.videoKey)); model.setZone(12); try await pause(1); try shot("song-fade-zone"); XCTAssertEqual(model.songHeard, 0...12)
    }

    /// A copy of “Band Frames Demo”: the settings of a frame of bands, only those that matter, the transition from it, and an empty one.
    func testBandFrames() async throws {
        guard model.projects.contains(where: { $0.name == "Band Frames Demo" }) else { throw XCTSkip("no such project") }
        window.setContentSize(NSSize(width: 1440, height: 1700)); window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 1700))
        try await open("Band Frames Demo"); let first = model.scene.layers.firstIndex { $0.title == "A ribbon" || $0.d["name"]?.string?.contains("ibbon") == true }!
        let next = model.scene.layers.first { $0.d["transition"]?.object?["preset"] == .string("bands") }!
        model.selected = [next.id]; try await pause(1.5); try shot("bands-transition")
        model.openSlide(model.scene.layers[first].id); let i = model.scene.layers.firstIndex { $0.d["edge"] != nil }!
        model.selected = [model.scene.layers[i].id]; model.time = 1.2; try await pause(3); try shot("bands-ribbon")
        model.scene.layers[i].d["edge"] = .object(["kind": .string("bands")]); model.scene.layers[i].d["outline"] = .object(["mask": .string("form"), "form": .string("heart")]); try await pause(3); try shot("bands-plain")
        model.closeSlides(to: 0)
    }

    func testEveryProjectOpensUnchanged() async throws {
        for p in model.projects {
            let before = try String(contentsOf: p.sceneURL, encoding: .utf8)
            try await open(p.name)
            XCTAssertFalse(model.warnings.contains { $0.contains("Missing") }, p.name)
            try shot("project-\(p.name)")
            for l in model.scene.layers where l.isSlide {
                model.openSlide(l.id); try await pause(0.3); model.closeSlides(to: 0)
            }
            XCTAssertFalse(model.isDirty, p.name)
            try await pause(1.2)
            XCTAssertEqual(before, try String(contentsOf: p.sceneURL, encoding: .utf8), p.name)
        }
    }

    /// Needs "Sound Demo": two clips with their sound, music and a bell. With the toolbar of the window, too.
    func testSounds() async throws {
        let c = NSHostingController(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 868)); c.sceneBridgingOptions = .all
        window.styleMask.insert([.titled, .fullSizeContentView]); window.contentViewController = c; window.setContentSize(NSSize(width: 1440, height: 900))
        func all(_ name: String) throws {
            let v = window.contentView!.superview!; v.layoutSubtreeIfNeeded(); let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
            try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
        }
        try await open("Sound Demo"); let m = model!; m.joinsCommand = false; XCTAssertFalse(m.isDirty); let start = m.project
        m.mode = .animate; m.time = 3; try await pause(2); try all("sound-open"); XCTAssertEqual(m.markLayers, [.app])
        func id(_ n: String) -> Layer.ID { m.scene.layers.first { $0.title == n }!.id }
        m.selection = id("Music"); try await pause(1); try all("sound-selected")
        m.selection = id("Heels"); try await pause(1); try all("sound-clip")
        // only the sound changes: the picture of the video stays
        m.previewPercent = 25; m.videoPercent = 25; m.mode = .video; try await until(60) { m.videoURL != nil && !m.videoRendering }; let first = m.videoURL, t = Date()
        m.mute(true, [id("Music")]); try await until(60) { m.videoURL != first && !m.videoRendering }; print("SOUND ONLY", Date().timeIntervalSince(t))
        m.scene.clipsMuted = true; try await pause(1); try all("sound-muted")
        m.mode = .animate; m.mute(false, [id("Music")]); await m.makeSong(id("Music")); XCTAssertNotNil(m.scene.song?["beats"]); XCTAssertEqual(m.markLayers, MarkLayer.allCases); try await pause(3); try all("sound-song")
        m.selection = nil; try await pause(1); m.unmakeSong(); XCTAssertNil(m.scene.song); try await pause(1)
        m.detachSound(id("Bike")); XCTAssertEqual(m.scene.layers.filter(\.isSound).count, 4); try await pause(1); try all("sound-detached"); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        while m.canUndo { m.undo() }
        XCTAssertTrue(m.project == start); try await until { !m.isDirty }
    }

    /// Needs "Speed Curve Demo": the curve under the timeline and a point set by a typed number.
    func testSpeedCurve() async throws {
        try await open("Speed Curve Demo"); let m = model!; m.joinsCommand = false; m.mouseDown = { false }; let start = m.project
        let id = m.scene.layers.first { $0.title == "Curve" }!.id; m.openSpeed(id); try await pause(2); try shot("speed-open"); m.speedPoint = 1; try await pause(1); try shot("speed-point")
        var p: [Pace.Point] { m.scene.layers.first { $0.id == id }!.pace.points }
        func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? v.subviews.flatMap(fields) }
        let f = try XCTUnwrap(fields(window.contentView!).first { $0.stringValue == ExactField.write(p[1].speed) })
        window.makeFirstResponder(f); let t = try XCTUnwrap(window.firstResponder as? NSTextView); t.selectAll(nil)
        for c in "1,35" { t.insertText(String(c), replacementRange: t.selectedRange()); try await pause(0.1) }
        XCTAssertEqual(p[1].speed, 1.35); XCTAssertEqual(t.string, "1,35"); window.makeFirstResponder(nil); try await pause(0.5); try shot("speed-typed"); XCTAssertEqual(p[1].speed, 1.35)
        m.removeSpeedPoint(); XCTAssertEqual(p.count, 3); try await pause(0.5); m.setSpeed(id, Pace(even: 1)); try await pause(1); try shot("speed-even")
        m.giveSpeed(SpeedShapes.own[0].pace, to: [id]); try await pause(1); try shot("speed-shape")
        var q = m.scene.layers.first { $0.id == id }!.pace; q.points[1].hold = 3; m.setSpeed(id, q); m.speedPoint = 1; try await pause(1); try shot("speed-stands")
        while m.canUndo { m.undo() }
        XCTAssertTrue(m.project == start); try await until { !m.isDirty }
    }

    /// The curve fits into a smaller window: a row that is too wide for its place makes the layout of the window go round in circles.
    /// (At 1000, the least the app allows, this window does so off screen without the curve, too.)
    func testSpeedCurveInASmallerWindow() async throws {
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1250, height: 700)); window.setContentSize(NSSize(width: 1250, height: 720))
        try await open("Speed Curve Demo"); let m = model!; m.openSpeed(m.scene.layers[0].id); try await pause(1); m.speedPoint = 1; try await pause(1); try shot("speed-small")
    }

    /// Needs "Sound Demo": Animate is heard, the playhead stands where the sound is, also after a jump, an edit, in a range and with late headphones.
    func testLiveSound() async throws {
        try await open("Sound Demo"); let m = model!, l = m.liveSound; l.volume = 0; m.joinsCommand = false; m.shiftsSound = false; m.quiet = false; m.previewPercent = 25; m.mode = .animate; m.time = 2
        let clicked = Date(); m.togglePlay(); try await until { l.now != nil }; print("LIVE wait", Date().timeIntervalSince(clicked))
        func together(_ s: String, by: Double = 0) { XCTAssertEqual(l.now ?? -9, m.time + by, accuracy: 0.08, s) }
        let a = Date(), t = m.time; try await pause(3); together("plays"); XCTAssertEqual(m.time - t, Date().timeIntervalSince(a), accuracy: 0.15)
        m.time = 10; try await pause(0.5); together("jump"); XCTAssertEqual(m.time, 10.5, accuracy: 0.2)
        let was = l.player, i = m.scene.layers.firstIndex { $0.isSound }!; m.scene.layers[i].mute(true); try await until { l.player !== was }; try await pause(0.3); together("edit"); try shot("live-sound")
        m.previewRange = 4...5; try await pause(2.5); together("range"); XCTAssertTrue((3.9...5.1).contains(m.time)); m.previewRange = nil
        m.output = SoundOutput(id: "x", name: "X"); m.shiftsSound = true; m.soundShifts["x"] = 200; m.output = SoundOutput(id: "x", name: "X"); m.time = 6; try await pause(0.5); together("late", by: m.soundAhead)
        m.shiftsSound = false; m.time = m.scene.zoneEnd - 0.4; try await pause(1.2); XCTAssertLessThan(m.time, 1.5); together("begins again")
        let before = m.project; m.quiet = true; XCTAssertNil(l.now); let q = m.time; try await pause(1); XCTAssertNil(l.now); XCTAssertEqual(m.time - q, 1, accuracy: 0.2); XCTAssertFalse(m.soundWaits); try shot("live-sound-quiet"); XCTAssertEqual(m.project, before)
        m.scene.layers[i].mute(false); try await pause(1); XCTAssertNil(l.now); m.quiet = false; try await until { l.now != nil }; try await pause(0.3); together("heard again")
        m.togglePlay(); XCTAssertNil(l.now); let stood = m.time; try await pause(0.3); XCTAssertEqual(m.time, stood)
        m.togglePlay(); try await until { l.now != nil }; m.mode = .video; XCTAssertNil(l.now)
        m.quiet = true; try await until(60) { m.videoPlayer != nil }; XCTAssertTrue(m.videoPlayer!.isMuted); m.quiet = false; XCTAssertFalse(m.videoPlayer!.isMuted)
    }

    /// A preview video that is made anew after an edit, also one of an agent, goes on when the one before it was playing and else stands still.
    /// What the person asks for plays, when they are still in the app. Needs "Sound Demo".
    func testMusicNeverStartsByItself() async throws {
        let m = model!; var here = true; m.inFront = { here }; try await openShort("Sound Demo"); let i = m.scene.layers.firstIndex { $0.isSound }!
        func loud(_ v: Double) { agent { $0.layers[i].d["volume"] = .number(v) } }
        try await video("Video mode", plays: true) { m.mode = .video }
        try await video("sound by an agent while it plays", plays: true) { loud(0.5) }
        m.togglePlay(); try await pause(0.3); XCTAssertEqual(rate, 0); let stood = m.time
        try await video("sound by an agent", plays: false) { loud(0.6) }; XCTAssertEqual(m.time, stood, accuracy: 0.05)
        try await video("sound by the person", plays: false) { m.scene.layers[i].d["volume"] = .number(0.7) }
        try await video("another size", plays: true) { m.videoPercent = 50 }
        m.togglePlay(); try await pause(0.3); here = false
        try await video("gone to another app", plays: false) { m.videoPercent = 25 }; here = true
        m.time = 2; try await pause(0.7); XCTAssertEqual(rate, 0, "stands at the end"); m.time = 1.5
        m.togglePlay(); try await until(5) { m.time > 1.9 }; try await until(5) { m.time < 1 }; XCTAssertGreaterThan(rate, 0, "Play, round and round")
        try await until(5) { m.time > 1.98 }; m.togglePlay(); try await pause(0.7); XCTAssertEqual(rate, 0, "paused at the end")
        m.mode = .animate; try await pause(1); loud(0.8); try await pause(3); XCTAssertNil(m.liveSound.now); XCTAssertFalse(m.playing)
        m.togglePlay(); try await until { m.liveSound.now != nil }; let sound = m.liveSound.player
        loud(0.9); try await until { m.liveSound.player !== sound }; try await pause(0.5); XCTAssertNotNil(m.liveSound.now, "goes on in Animate"); XCTAssertTrue(m.playing); m.togglePlay()
    }
    /// The same for the clip of a page, which makes a new video by itself when it is ready. Needs "Page Only", a project with one page as a layer (its many pictures make "Web Page Clip Demo" too slow for this).
    func testAPageThatIsMadeStartsNoMusic() async throws {
        let m = model!; guard m.projects.contains(where: { $0.name == "Page Only" }) else { throw XCTSkip("no such project") }
        try await openShort("Page Only"); let k = try XCTUnwrap(m.project.layers.firstIndex { $0.pageFolder != nil }), c = try XCTUnwrap(m.pageAsset(m.project.layers[k])?.controls.first { $0.value.double != nil })
        func made() -> Bool { m.pages.left == 0 && m.pages.making == nil }
        try await pause(1); try await until(60) { made() }
        func change(_ v: Double) { agent { var p = $0.layers[k].d["page"]!.object!; p["values"] = .object([c.id: .number(v)]); $0.layers[k].d["page"] = .object(p) } }
        try await video("Video mode", plays: true) { m.mode = .video }; m.togglePlay(); try await pause(0.3); XCTAssertEqual(rate, 0)
        try await video("clip of a page by an agent", plays: false) { change(Double.random(in: 0.1...0.9)) }
        m.togglePlay(); try await pause(0.3); XCTAssertGreaterThan(rate, 0, "Play"); try await until(5) { m.time > 1.5 }; try await until(5) { m.time < 1 }
        try await video("the same while it plays", plays: true) { change(Double.random(in: 0.1...0.9)) }
    }
    private var rate: Float { model.videoPlayer?.rate ?? 0 }
    private func openShort(_ name: String) async throws {
        let m = model!; m.joinsCommand = false; m.shiftsSound = false; m.quiet = false; m.previewPercent = 25; m.videoPercent = 25; try await open(name); m.previewRange = 0...2
    }
    private func agent(_ change: (inout SceneDoc) -> Void) { var p = model.project; change(&p); model.agentApply(p, by: "Claude", summary: "a try") }
    /// `act` makes a new video; whether it plays then, or has played for a moment.
    private func video(_ s: String, plays: Bool, line: UInt = #line, _ act: () -> Void) async throws {
        let m = model!, was = m.videoURL; act(); try await until(60, line: line) { m.videoURL != was && m.videoIsCurrent && !m.videoRendering }
        let end = Date().addingTimeInterval(1); var heard = false; while Date() < end { if rate > 0 { heard = true }; try await pause(0.02) }
        XCTAssertEqual(heard, plays, s); XCTAssertEqual(rate > 0, plays, s)
    }

    /// Needs "Sound Demo": empty tracks, a muted and a locked one, and the outline of files that are held over the tracks.
    func testTracks() async throws {
        try await open("Sound Demo"); let m = model!; m.joinsCommand = false; let start = m.project
        m.mode = .animate; m.addTrack(sound: false); m.addTrack(sound: true); try await pause(1); try shot("tracks-empty")
        m.muteTrack(-1, true, Set(m.scene.layers.filter { $0.title == "Music" }.map(\.id))); m.lockTrack(-3, true, []); m.selection = m.scene.layers.first { $0.title == "Music" }?.id; try await pause(1); try shot("tracks-remember")
        m.landing = m.landings((5, 3), at: 4, over: 1); try await pause(0.5); try shot("tracks-held-free")
        m.landing = m.landings((5, 3), at: 4, over: 0); try await pause(0.5); try shot("tracks-held-taken")
        m.landing = nil; while m.canUndo { m.undo() }
        XCTAssertTrue(m.project == start); try await until { !m.isDirty }
    }

    /// Needs "Sound Demo": the correction for late headphones, switched on, changed and switched off while the video is open.
    func testSoundShift() async throws {
        let u = UserDefaults.standard, old = (u.object(forKey: "shiftsSound"), u.object(forKey: "soundShifts")); defer { u.set(old.0, forKey: "shiftsSound"); u.set(old.1, forKey: "soundShifts") }
        try await open("Sound Demo"); let m = model!; m.shiftsSound = false; m.soundShifts = [:]
        func moved() -> Bool { m.videoPlayer?.currentItem?.asset is AVComposition }
        func plain() -> Bool { m.videoPlayer?.currentItem?.asset is AVURLAsset }
        m.previewPercent = 25; m.videoPercent = 25; m.mode = .video; try await until(60) { m.videoURL != nil && plain() }; m.videoPlayer?.isMuted = true
        try await until { m.time > 1 }
        m.shiftsSound = true; m.output = SoundOutput(id: "test", name: "Test Headphones"); try await pause(0.5); XCTAssertTrue(plain())          // no number yet
        m.shiftHere = 150; try await until { moved() }; m.videoPlayer?.isMuted = true; let t = m.time; XCTAssertGreaterThan(t, 0.9); try await until { m.time > t + 0.5 }       // goes on from where it was
        m.videoPlayer?.pause(); try await pause(0.3); let first = m.videoPlayer, at = m.time
        m.shiftHere = 200; try await until { moved() && m.videoPlayer !== first }; try await pause(0.5); XCTAssertEqual(m.videoPlayer?.rate, 0); XCTAssertEqual(m.time, at, accuracy: 0.05)     // a pause stays one
        m.shiftsSound = false; try await until { plain() }; XCTAssertEqual(m.shiftHere, 200); m.shiftsSound = true; m.output = SoundOutput(id: "test", name: "Test Headphones"); try await until { moved() }
        window.contentViewController = NSHostingController(rootView: SettingsView().environmentObject(m)); try await pause(0.5); try shot("settings-shift-on")
        m.shiftsSound = false; try await pause(0.5); try shot("settings-shift-off")
    }

    /// Any library with a few projects.
    func testWorkspaces() async throws {
        let m = model!; m.showWorkspaces = true; m.openWorkspace = nil
        let names = m.projects.prefix(5).map(\.name)
        names.forEach { m.move($0, to: "Tests") }; m.changeWorkspaces { $0.put("nobody", in: "Songs"); $0.put("nobody", in: nil) }
        XCTAssertEqual(Workspaces.load(m.libraryDir)?.workspaces.first?.projects, Array(names))
        try await pause(1); try shot("workspaces-top")
        m.openWorkspace = "Tests"; try await pause(1); try shot("workspaces-inside")
        m.duplicateProject(try XCTUnwrap(m.projects.first { $0.name == names[0] })); XCTAssertEqual(m.workspaces.holding(names[0] + " copy"), "Tests")
        m.trashProject(try XCTUnwrap(m.projects.first { $0.name == names[0] + " copy" })); XCTAssertNil(m.workspaces.holding(names[0] + " copy"))
        m.createProject(name: "Made in Tests", kind: .blank, width: 640, height: 360, workspace: m.inWorkspace)
        try await until { m.projectDir?.lastPathComponent == "Made in Tests" }; try await pause(2); m.showLibrary()
        try await until { m.screen == .library }; XCTAssertEqual(m.workspaces.holding("Made in Tests"), "Tests"); XCTAssertEqual(m.openWorkspace, "Tests")
        m.showWorkspaces = false; try await pause(1); try shot("workspaces-off"); m.showWorkspaces = true
    }

    /// Needs "Around Demo": a song, a layer named Dancer and lines around it.
    func testLinesAroundAFigure() async throws {
        try await open("Around Demo")
        let id = try XCTUnwrap(model.lyricsLayerID)
        model.selection = id; model.mode = .animate; model.time = 46.4
        try await pause(4); try shot("around-inspector")
        window.contentView = NSHostingView(rootView: CastBrowser().environmentObject(model).frame(width: 960, height: 1900))
        window.setContentSize(NSSize(width: 960, height: 1900))
        try await pause(6); try shot("around-words")
        var d = model.layerBinding(id).wrappedValue
        d["divider"] = nil; model.chooseFigure(&d)
        XCTAssertEqual(d["divider"], .string("Dancer"))
    }

    /// Needs "Zones Demo": zones of the project and one inside a slide.
    func testZones() async throws {
        try await open("Zones Demo"); model.watchEvents()
        XCTAssertFalse(model.isDirty); let m = model!, start = m.project
        let left = try XCTUnwrap(m.scene.zones.first { $0.title == "Left" }).id
        m.showZones = true; m.mode = .animate; m.time = 10; try await pause(3); try shot("zones-lane")
        m.selection = left; try await pause(1); try shot("zones-selected")
        m.showZones = false; m.selection = nil; try await pause(1); try shot("zones-eye-off"); m.showZones = true
        // moved: the words go with it
        m.selection = left; m.scene.layers[m.selectedIndex!].zoneBox = CGRect(x: 0.01, y: 0.5, width: 0.3, height: 0.45)
        try await pause(3); try shot("zones-moved"); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        m.time = 5; m.splitZone(left); m.addZone(.titles); try await pause(2); try shot("zones-stacked")
        m.scene.layers[m.selectedIndex!].zoneOnly = true; try await pause(1)
        while m.canUndo { m.undo() }
        XCTAssertTrue(m.project == start)
        let id = try XCTUnwrap(m.lyricsLayerID); m.selection = id; m.time = 5; try await pause(3); try shot("zones-lyrics")
        window.contentView = NSHostingView(rootView: Form { PlaceSection(d: m.layerBinding(id)); ZoneSection(d: m.layerBinding(left)) }.formStyle(.grouped).environmentObject(m).frame(width: 340, height: 900))
        m.selection = left; window.setContentSize(NSSize(width: 340, height: 900)); try await pause(2); try shot("zones-form")
        window.contentView = NSHostingView(rootView: CastBrowser().environmentObject(m).frame(width: 960, height: 900))
        window.setContentSize(NSSize(width: 960, height: 900)); try await pause(5); try shot("zones-words")
    }

    /// Inside a slide of a slide: the zones of the slides around it are strips over its own.
    func testZonesAround() async throws {
        try await open("Zones Demo"); let m = model!
        let trio = try XCTUnwrap(m.scene.layers.first { $0.title == "Three panels" }).id, a = m.scene.starts[m.scene.layers.firstIndex { $0.id == trio }!]!
        m.scene.addZone(.titles, at: 0); m.scene.layers[m.scene.layers.count - 1].setZoneSpan(a - 3, a + 5, m.scene.duration)
        m.openSlide(trio); try await pause(3)
        m.scene.addZone(.left, at: 0); m.scene.layers[m.scene.layers.count - 1].setZoneSpan(4, 9, m.scene.duration); try await pause(1); try shot("around-1")
        let pink = try XCTUnwrap(m.scene.layers.first { m.scene.isPanel($0) && !m.scene.opened($0).zones.isEmpty }).id
        func names(_ id: Layer.ID) -> [String] { m.zonePlan.pale(id).map { $0.to ?? "-" } }
        XCTAssertEqual(names(m.zonesAbove[0][0].id).last, "free panel")      // the demo sends all lines there
        m.openSlide(pink); try await pause(3); try shot("around-free"); XCTAssertEqual(names(m.scene.zones[0].id), ["free panel"])
        m.editAround { d in for i in d.layers.indices where d.layers[i].type == "lyrics" { LinePlace.setZone(&d.layers[i].d, "sections", "default", nil) } }
        try await pause(1); try shot("around-2"); XCTAssertEqual(m.zonesAbove.count, 2)
        m.selection = m.scene.zones[0].id; try await pause(1); try shot("around-2-selected")
        m.scene.layers.removeAll(where: \.isZone); try await pause(1); try shot("around-2-none")
        m.goToZone(try XCTUnwrap(m.zonesAbove[0].first { $0.name == "Titles 2" })); try await pause(3); try shot("around-went"); XCTAssertEqual(m.scene.layers.first { $0.id == m.selection }?.title, "Titles 2")
        while m.canUndo { m.undo() }
        try await until { !m.isDirty }
    }

    /// Needs "Golden Dance Demo" with assets/Gold-Dance-Alpha.png, a picture with five poses.
    func testPosesInAPicture() async throws {
        try await open("Golden Dance Demo")
        let l = Layer(d: ["type": .string("image"), "src": .string("assets/Gold-Dance-Alpha.png"), "width": .number(1800),
                          "position": .array([.number(960), .number(540)])])
        model.scene.layers = [l]; model.selection = l.id; try await pause(3); try shot("poses-before")
        model.findFigures(l.id); try await until { !self.model.findingPoses }
        let d = try XCTUnwrap(model.scene.layers.first).d
        XCTAssertEqual(FigureSheet.windows(d).count, 5); XCTAssertNotNil(d["pose_beats"])
        try await pause(3); try shot("poses-found")
        model.scene.layers[0].d["edge"] = .object(["kind": .string("scissors")]); model.scene.layers[0].d["width"] = .number(3200)
        try await pause(3); try shot("poses-paper"); XCTAssertTrue(model.warnings.isEmpty)
        model.scene.layers[0].d["figures"] = .array([FigureSheet.windows(d)[3], FigureSheet.windows(d)[0]]); try await pause(3)
        try shot("poses-order")
    }

    /// Needs "Zones Demo". Stars and notes: beside the scene, which stays as it is.
    func testReview() async throws {
        try await open("Zones Demo"); let m = model!, dir = m.projectDir!, before = m.project
        let trio = try XCTUnwrap(m.scene.layers.first { $0.title == "Three panels" }), a = m.scene.starts[m.scene.layers.firstIndex { $0.id == trio.id }!]!
        m.selection = trio.id; XCTAssertEqual(m.notedSlide, ["Three panels"])
        var r = Review(); r.stars = 4; r.summary = "She walks from panel to panel, the lines take turns with her"
        r.notes = [.init(kind: .first, text: "The girl crosses three panels, never done before", slide: ["Three panels"]),
                   .init(kind: .bad, text: "The title is too small here", slide: ["Three panels", "Pink"], from: 2), .init(kind: .good, text: "Paper and torn edges go well together")]
        try r.save(dir); m.refreshStars(of: dir)
        m.show(r.notes[0]); XCTAssertEqual(m.selection, trio.id); XCTAssertEqual(m.time, a, accuracy: 0.01)
        m.show(r.notes[1]); XCTAssertEqual(m.pathNames.suffix(2), ["Three panels", "Pink"]); XCTAssertEqual(m.time, 2, accuracy: 0.01)
        m.show(.init(text: "gone", slide: ["No such slide"], from: 1)); XCTAssertEqual(m.pathNames.count, 1)
        m.selection = trio.id; XCTAssertTrue(m.project == before); XCTAssertFalse(m.isDirty)
        window.contentView = NSHostingView(rootView: ReviewView(dir: dir, inEditor: true).environmentObject(m)); window.setContentSize(NSSize(width: 460, height: 460))
        try await pause(1.5); try shot("review-notes")
        m.showLibrary(); try await until { m.screen == .library }
        XCTAssertEqual(m.projects.first { $0.name == "Zones Demo" }?.review.stars, 4)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(m).frame(width: 1100, height: 500)); window.setContentSize(NSSize(width: 1100, height: 500))
        try await pause(1.5); try shot("review-library")
    }

    /// Needs "Zones Demo". What an agent changes is seen, said in words and saved, and Show leads to it.
    func testAgent() async throws {
        try await open("Zones Demo"); let m = model!, start = m.project
        let i = try XCTUnwrap(m.scene.layers.firstIndex { $0.title == "Three panels" })
        var p = m.project; p.layers[i].d["panels"] = .object(["gap": .number(70), "margin": .number(60)])
        m.agentApply(SceneDoc(json: p.json), by: "Codex", summary: "More air between the three panels, so each picture reads on its own", place: [i]); m.time = m.scene.starts[i]! + 3
        try await pause(3); try shot("agent-banner"); XCTAssertFalse(m.isDirty)       // saved by itself
        try m.agentShow([i], time: nil, select: 0); try await until { m.waiting == nil }; XCTAssertEqual(m.pathNames.last, "Three panels")
        m.undo(); XCTAssertEqual(m.project, start); try await pause(3); XCTAssertFalse(m.isDirty)
        window.contentView = NSHostingView(rootView: AgentLog().environmentObject(m)); window.setContentSize(NSSize(width: 380, height: 160)); try await pause(0.5); try shot("agent-log"); XCTAssertEqual(m.agentChanges.count, 1)
    }

    /// The gear beside Render, and the bar below in both states.
    func testRenderOptions() async throws {
        try await open("Zones Demo"); let m = model!; m.renderSettings = RenderSettings(); try await pause(1); try shot("render-bar")
        func options(_ name: String, height: CGFloat) async throws {
            let old = window.contentView, size = window.contentView!.frame.size; defer { window.contentView = old; window.setContentSize(size) }
            window.contentView = NSHostingView(rootView: RenderOptions().environmentObject(m)); window.setContentSize(NSSize(width: 360, height: height)); try await pause(0.5); try shot(name)
        }
        try await options("render-mp4", height: 360)
        m.renderSettings.formats = ["mp4", "mov"]; m.renderSettings.quality = "own"; try await options("render-mov", height: 440)
        m.renderSettings = RenderSettings(); m.useProjectRenders = true; m.renderSettings.scale = 0.5
        try m.startRender(m.renderSettings, by: "Codex"); try await pause(6); try shot("render-codex"); m.stopRender(); try await until { m.renderJob == nil }; try await pause(0.5); try shot("render-stopped")
    }

    func testEditSaveReopen() async throws {
        try await open("Slides Demo")
        model.time = 46; try await pause(3); try shot("demo-root")
        let dancers = try XCTUnwrap(model.scene.layers.first { $0.title == "Dancers" })
        model.openSlide(dancers.id); try await pause(3); try shot("demo-inside")
        XCTAssertEqual(model.time, 46 - 44.124, accuracy: 0.01)
        model.openSlide(try XCTUnwrap(model.scene.layers.first(where: \.isSlide)).id); try await pause(2); try shot("demo-inside-2")
        model.closeSlides(to: 1)
        model.selected = Set(model.scene.layers.suffix(2).map(\.id)); model.makeSlide()
        try await pause(3); try shot("demo-made-slide")
        model.closeSlides(to: 0)
        try await until { !self.model.isDirty }
        let saved = model.project.json
        try await open("Slides Demo")
        XCTAssertEqual(JSONValue.object(saved), .object(model.project.json))
    }

    /// Needs "Timeline Demo": pictures, clips, words and a slide on shared tracks, dragged in the real window.
    func testPiecesOnTracks() async throws {
        try await open("Timeline Demo"); model.mode = .animate; model.time = 4.5; try await pause(3); try shot("pieces")
        let m = model!, clip = try XCTUnwrap(m.scene.layers.first { $0.title == "Dance middle" }).id, o = m.scene
        m.selected = [clip]; m.dragPiece(clip, .trimStart, by: 1, from: o, snap: 0); try await pause(1.5); try shot("pieces-trimmed")
        m.dragPiece(clip, .move, by: 5.5, track: 3, from: o, snap: 0); m.time = 9; try await pause(1.5); try shot("pieces-moved")
        m.dragPiece(clip, .move, by: 0, track: 0, from: o, snap: 0); try await pause(1); try shot("pieces-under")
        m.scene = o; m.selected = []; m.time = 9; m.addText(); try await pause(1.5); try shot("pieces-new")
        XCTAssertTrue(m.warnings.isEmpty)
    }

    /// Needs "Trimmed Slide Demo": the end of the active zone, room after it, in the project and in a slide.
    func testTheActiveZone() async throws {
        try await open("Trimmed Slide Demo"); let m = model!, was = m.marksExpanded; defer { m.marksExpanded = was }; m.mode = .animate; m.marksExpanded = true
        var l = m.scene.layers[0]; l.id = UUID(); l.d["name"] = .string("Kept aside"); l.setStart(9.5); l.setDuration(3)
        let slide = try XCTUnwrap(m.scene.layers.first(where: \.isSlide)).id
        m.scene.layers.insert(l, at: 1); m.time = 3; try await pause(3); try shot("zone-project"); XCTAssertEqual(m.project.duration, 9)
        // while the flag is held only the picture of the timeline changes (gestures get no mouse in a test, the drag itself is tried in the app)
        m.heldZone = 7; try await pause(0.5); try shot("zone-dragged"); XCTAssertEqual(m.project.duration, 9); m.heldZone = nil
        m.setZone(7); XCTAssertEqual(m.project.duration, 7); m.undo(); XCTAssertEqual(m.project.duration, 9)
        m.marksExpanded = false; m.time = 11; try await pause(2); try shot("zone-aside"); m.marksExpanded = true
        m.timelineZoom = 3; m.scrollTimeline(to: 8); try await pause(1); try shot("zone-zoomed")
        m.openSlide(slide); m.mode = .animate; m.setZone(7.7); m.time = 4; try await pause(3); try shot("zone-slide"); XCTAssertTrue(m.scene.duration <= 7.7)
        m.time = 8; try await pause(2); try shot("zone-slide-aside"); XCTAssertNil(m.previewError)
        m.time = 4; m.mode = .video; try await until(60) { !m.videoRendering && m.videoURL != nil }; try await pause(1); try shot("zone-slide-video"); XCTAssertNil(m.previewError)
    }

    /// Needs "Timeline Demo": everything in a slide, trimmed at both ends, seen from inside.
    func testATrimmedSlideIsWholeInside() async throws {
        try await open("Timeline Demo"); let m = model!; m.mode = .animate; m.selected = Set(m.scene.layers.filter { !$0.isZone && !$0.isOpen }.map(\.id)); m.makeSlide()
        let s = try XCTUnwrap(m.selection), long = m.scene.span(m.selectedIndex!); m.dragPiece(s, .trimStart, by: 2, from: m.scene, snap: 0); m.dragPiece(s, .trimEnd, by: -3, from: m.scene, snap: 0)
        try await pause(1.5); try shot("trimmed-outside"); m.openSlide(s); m.mode = .animate; try await pause(3); try shot("trimmed-inside")
        XCTAssertEqual(m.contentEnd, long.upperBound - long.lowerBound, accuracy: 0.01)
        m.time = m.contentEnd - 1; try await pause(2); try shot("trimmed-inside-dark"); XCTAssertNil(m.previewError)
        m.mode = .video; try await until(90) { !m.videoRendering && m.videoURL != nil }; try await pause(1.5); try shot("trimmed-inside-video"); XCTAssertNil(m.previewError)
    }

    /// Needs "Speed Curve Demo": a clip that is open, its whole file with the curve, and it plays.
    func testInsideAClip() async throws {
        try await open("Speed Curve Demo"); let m = model!; m.mode = .animate
        let c = try XCTUnwrap(m.scene.layers.first { $0.type == "video" && $0.pace.isCurve } ?? m.scene.layers.first { $0.type == "video" }).id
        m.dragPiece(c, .trimStart, by: 0.5, from: m.scene, snap: 0); m.openThing(c); try await pause(2.5); try shot("clip-inside")
        XCTAssertEqual(m.clipPlayer?.currentItem?.status, .readyToPlay); XCTAssertNil(m.clipPlayer?.error)
        func screens(_ v: NSView) -> [ClipPicture.Screen] { (v as? ClipPicture.Screen).map { [$0] } ?? v.subviews.flatMap(screens) }
        let film = try XCTUnwrap(screens(window.contentView!).first).film; XCTAssertTrue(film.isReadyForDisplay); XCTAssertGreaterThan(film.videoRect.width, 300); print("CLIP picture", film.videoRect, "in", film.frame)
        m.clipTime = 0; try await pause(0.5); let v = m.layers([c])[0].pace.speed(at: 0); m.togglePlay(); try await pause(1)
        XCTAssertTrue(m.clipPlaying); XCTAssertGreaterThan(m.clipTime, 0.2); print("CLIP after 1 s at", v, "is", m.clipTime, "rate", m.clipPlayer?.rate ?? 0)
        try await until(60) { !m.clipPlaying }; XCTAssertEqual(m.clipTime, m.fileLength(m.layers([c])[0])!, accuracy: 0.15)
        m.closeClip(); m.setSpeed(c, Pace(even: 6)); try await pause(1.5); try shot("clip-tail"); XCTAssertEqual(m.layers([c])[0].d["end"], .string("hold"))
    }

    /// Needs "Live Page Demo": a web page that is open, with its sliders; closed, its clip is made anew by itself.
    func testInsideAPage() async throws {
        try await open("Live Page Demo"); let m = model!; m.mode = .animate; m.time = 2.5; let c = try XCTUnwrap(m.scene.layers.first { $0.pageFolder != nil }).id
        m.selected = [c]; try await pause(1); try shot("page-outside")
        m.openThing(c); let page = try XCTUnwrap(m.clipPage); try await until { page.shown == 2.5 }; try await pause(0.5)
        func picture(_ n: String) async throws { try NSBitmapImageRep(data: try await page.web.takeSnapshot(configuration: nil).tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(shots)/\(n).png")) }
        try shot("page-inside"); try await picture("page-live"); print("PAGE", page.web.frame, page.web.pageZoom)
        let i = m.scene.layers.firstIndex { $0.id == c }!; m.scene.layers[i].d["page"] = .object(["folder": .string(m.scene.layers[i].pageFolder!), "values": .object(["word": .string("JAM"), "color": .string("#D01848"), "thick": .number(0.9)])])
        try await pause(1.5); try await picture("page-live-changed"); try shot("page-inside-changed"); XCTAssertNil(page.trouble)
        m.clipTime = 0; try await until { page.shown == 0 }; var n = 0, last = 0.0; m.togglePlay(); let end = Date().addingTimeInterval(2)
        while Date() < end { if let s = page.shown, s != last { n += 1; last = s }; try await Task.sleep(for: .milliseconds(3)) }
        print("PAGE pictures in 2 s:", n, "second", m.clipTime); XCTAssertEqual(m.clipTime, 2, accuracy: 0.3)
        m.clipTime = 2.5; m.closeClip(); try await until { m.pages.making != nil }; try await pause(0.3); try shot("page-making"); try await until(60) { m.pages.making == nil && m.clipFile(m.layers([c])[0]) != nil }
        try await pause(2); try shot("page-made"); XCTAssertNil(m.previewError)
    }

    /// An open web page moves with the picture also where it goes under the toolbar. Needs "Dance the Whole Song".
    func testLookInsideAPage() async throws {
        window.styleMask.insert(.fullSizeContentView); window.toolbar = NSToolbar(); try await open("Dance the Whole Song"); let m = model!, l = m.looking; m.openSlide(m.scene.layers[0].id); try await until(60) { m.waiting == nil }
        m.openThing(try XCTUnwrap(m.scene.layers.first { $0.pageFolder != nil }).id); let page = try XCTUnwrap(m.clipPage); try await until { page.shown != nil }; try await pause(1)
        func find(_ v: NSView) -> LookWheel.Catcher? { (v as? LookWheel.Catcher) ?? v.subviews.lazy.compactMap(find).first }
        func wheel(_ x: Int32, _ y: Int32) -> NSEvent { NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!)! }
        let c = try XCTUnwrap(find(window.contentView!)); c.pressed = { false }; XCTAssertEqual(l.room.canvas, page.asset.size); XCTAssertEqual(l.room.pane, c.bounds.size)
        for z in [1, 3] as [CGFloat] { for y in [-4000, 90, 4000] as [Int32] {
            l.look.set(z, in: l.room); XCTAssertNil(c.handle(wheel(0, y), .zero, l)); try await pause(0.6)
            let f = l.look.frame(in: l.room), at = c.convert(page.web.bounds, from: page.web)
            XCTAssertEqual(at.minY, f.minY, accuracy: 1); XCTAssertEqual(at.height, f.height, accuracy: 1)
            // the page inside moves with its view, all of it is there
            let js = try await page.web.evaluateJavaScript("[innerHeight, document.documentElement.getBoundingClientRect().top]") as? [Double]
            XCTAssertEqual(try XCTUnwrap(js)[0], page.asset.size.height, accuracy: 2, "\(z) \(y)"); XCTAssertEqual(js?[1], 0)
            if #available(macOS 26, *) { XCTAssertEqual(page.web.obscuredContentInsets.top, 0) }
        } }
        m.closeClip(); try await pause(1); XCTAssertEqual(l.room.canvas, CGSize(width: m.scene.width, height: m.scene.height))
    }

    /// Pictures and clips let go on the timeline, the list and the canvas, dragged from Finder and from an app that promises files.
    /// Needs "Timeline Demo".
    func testFilesDroppedInTheWindow() async throws {
        try await open("Timeline Demo"); let m = model!; m.mode = .animate; m.marksExpanded = false; try await pause(1)
        let dir = m.projectDir!.appendingPathComponent("assets"), png = dir.appendingPathComponent("sun.png"), clip = dir.appendingPathComponent("three dances.mp4"), doc = m.scene
        let old = Set(doc.layers.map(\.id)), places = ["timeline": NSPoint(x: 700, y: 60), "list": NSPoint(x: 120, y: 500), "canvas": NSPoint(x: 700, y: 600)]
        for promise in [false, true] { for files in [[png], [clip], [clip, png]] { for (name, p) in places {
            m.scene = doc; m.mode = .animate; try await pause(0.2)
            let what = "\(files.map(\.lastPathComponent)) on the \(name), promise \(promise)"
            XCTAssertTrue(FakeDrag(files, at: p, window: window, promise: promise).drop(in: window.contentView!), what)
            try await pause(0.8); let new = m.scene.layers.filter { !old.contains($0.id) }
            XCTAssertEqual(Set(new.map(\.type)), Set(files.map { $0 == clip ? "video" : "image" }), what); XCTAssertEqual(new.count, files.count, what)
            for l in new where l.type == "video" { XCTAssertEqual(l.d["src"]?.string, clip.path, what) }      // from where it lies, no copy in a temporary folder
            if name == "timeline" { XCTAssertGreaterThan(m.scene.span(m.scene.layers.firstIndex { $0.id == new.first?.id } ?? 0).lowerBound, 1, what) }
        } } }
    }

    /// Cut, a gap and transitions in the real window. Needs "Timeline Demo"; the cut project is left in the library, to be drawn and compared.
    func testCuts() async throws {
        try await open("Timeline Demo"); let m = model!; m.mode = .animate; m.time = 4.5; try await pause(1)
        func id(_ n: String) -> Layer.ID { m.scene.layers.first { $0.title == n }!.id }
        m.selected = [id("Dance middle"), id("Sun")]; XCTAssertTrue(m.canSplitSelected); m.split(); try await pause(2); try shot("cuts-split")
        let cut = m.scene; m.setTransition(id("Dance middle"), "push"); m.setTransition(id("Dance right"), "fade"); m.time = 6.25; try await pause(2); try shot("cuts-transitions")
        m.time = 3.25; try await pause(1.5); try shot("cuts-push")
        XCTAssertTrue(m.warnings.isEmpty); m.scene = cut; try await pause(2.5)
    }

    func testZoomedTimeline() async throws {
        try await open("Slides Demo")
        model.timelineZoom = 8; model.timelineScroll = 40; try await pause(3); try shot("zoomed")
    }

    /// Every project of the copy that has slides on marks: the inspector and the timeline show the pins and transitions.
    func testPinnedSlides() async throws {
        let p = try XCTUnwrap(model.projects.first { (try? String(contentsOf: $0.sceneURL, encoding: .utf8))?.contains("pin:") ?? false })
        try await open(p.name)
        XCTAssertFalse(model.isDirty); XCTAssertEqual(model.scene, model.settled(model.scene))
        XCTAssertFalse(model.catalog.transitions.isEmpty)
        model.marksExpanded = true
        model.selected = [try XCTUnwrap(model.scene.layers.first { $0.pin("start") != nil }).id]
        model.time = 44.5; model.timelineZoom = 6; model.timelineScroll = 41; try await pause(3); try shot("pinned")
        XCTAssertTrue(model.warnings.isEmpty)
    }

    /// Linked small slides: one is changed inside, saved, and every place shows it.
    func testLinkedSlides() async throws {
        try await open("Linked Slides Demo")
        XCTAssertFalse(model.isDirty)
        let small = try XCTUnwrap(model.scene.layers.first { model.scene.content($0).d["size"] != nil })
        model.selected = [small.id]; model.time = 46.5; model.timelineZoom = 3; model.timelineScroll = 40
        try await pause(3); try shot("linked")
        XCTAssertTrue(model.warnings.isEmpty)
        let places = model.places(of: small); XCTAssertGreaterThan(places, 1)
        // cut out of a full slide by the engine
        model.scene.layers.append(.slide("Dot", duration: 200, layers: [Layer(d: ["type": .string("shape"), "size": .array([.number(90), .number(60)]), "position": .array([.number(400), .number(300)])])]))
        let dot = model.scene.layers.last!.id
        model.fitSlide(dot); try await pause(3)
        let l = try XCTUnwrap(model.scene.layers.last), size = l.d["size"]?.array?.compactMap(\.double) ?? []
        XCTAssertEqual(size.first ?? 0, 104, accuracy: 24); XCTAssertEqual(l.d["position"]?.array?.first?.double ?? 0, 400, accuracy: 4)
        model.openSlide(small.id); try await pause(3); try shot("linked-inside")
        XCTAssertEqual(model.scene.width, model.project.content(small).d["size"]?.array?.first?.double)
        XCTAssertTrue(model.warnings.isEmpty)
    }

    /// A strip switched on in the open project: the settings are shown and the engine draws it.
    func testStrip() async throws {
        let p = try XCTUnwrap(model.projects.first { (try? String(contentsOf: $0.sceneURL, encoding: .utf8))?.contains("strip:") ?? false })
        try await open(p.name); XCTAssertFalse(model.isDirty)
        let l = try XCTUnwrap(model.scene.layers.first { $0.d["strip"] != nil })
        model.selected = [l.id]; model.time = 111; try await pause(3); try shot("strip")
        XCTAssertTrue(model.warnings.isEmpty)
    }

    /// The upper right slide dragged to the right, step by step: the picture of the rows stays.
    func testRowsStay() async throws {
        try await open("Running Strip Demo")
        let l = try XCTUnwrap(model.scene.layers.last { $0.d["strip"] != nil }), o = model.scene, rows = o.rows
        model.selected = [l.id]; model.time = 118; try await pause(2); try shot("rows-before")
        for k in 1...10 { model.dragPiece(l.id, .move, by: Double(k) * 4.8, from: o, snap: 0) }
        XCTAssertEqual(model.scene.rows, rows); try await pause(2); try shot("rows-after")
        XCTAssertTrue(model.warnings.isEmpty)
    }

    /// Needs "Collage Demo": the motion of a slide and the part of a layer in it are shown, changed, drawn and saved.
    func testCollageMotion() async throws {
        try await open("Collage Demo")
        XCTAssertFalse(model.isDirty); XCTAssertTrue(model.warnings.isEmpty)
        let i = try XCTUnwrap(model.scene.layers.firstIndex { CollageMotion.name($0.d, "in") == "one_by_one" }), l = model.scene.layers[i]
        XCTAssertFalse(model.catalog.collage["in"].isEmpty)
        model.selected = [l.id]; model.mode = .animate; model.time = (model.scene.starts[i] ?? 0) + 1.5; try await pause(3); try shot("collage-one-by-one")
        CollageMotion.set(&model.scene.layers[i].d, "in", "jump_and_fill"); try await pause(3); try shot("collage-jump")
        XCTAssertEqual(model.behavior(of: model.scene.layers[i]), "collage")
        XCTAssertTrue(model.warnings.isEmpty)
        model.openSlide(l.id); XCTAssertTrue(model.insideCollage)
        model.selected = []; try await pause(1); try shot("collage-open-settings")
        model.selected = [try XCTUnwrap(model.scene.layers.last).id]; try await pause(3); try shot("collage-inside")
        model.scene.layers[model.scene.layers.count - 1].d["comes_last"] = .bool(true)
        model.closeSlides(to: 0); try await until { !self.model.isDirty }
        let saved = model.project.json
        try await open("Collage Demo")
        XCTAssertEqual(JSONValue.object(saved), .object(model.project.json)); XCTAssertTrue(model.warnings.isEmpty)
        XCTAssertEqual(CollageMotion.name(model.scene.layers[i].d, "in"), "jump_and_fill")
    }

    /// Needs "Panels Demo": carousel, panels and frames are shown, changed, drawn and saved.
    func testPanelsAndCarousel() async throws {
        try await open("Panels Demo")
        XCTAssertFalse(model.isDirty); XCTAssertTrue(model.warnings.isEmpty); XCTAssertEqual(model.scene.behavior, "carousel")
        model.selected = []; model.mode = .animate; model.time = 12.2; try await pause(3); try shot("carousel-project")
        let l = try XCTUnwrap(model.scene.layers.first { $0.isSlide })
        model.selected = [l.id]; model.time = 8; try await pause(3); try shot("panels-from-outside")
        model.openSlide(l.id); XCTAssertEqual(model.scene.behavior, "panels")
        let i = try XCTUnwrap(model.scene.layers.firstIndex(where: model.scene.isPanel))
        model.selected = [model.scene.layers[i].id]; model.time = 8; try await pause(3); try shot("panel-inside")
        model.scene.setShare(0, 2); model.scene.layers[i].d["edge"] = .object(["kind": .string("film")]); try await pause(3); try shot("panel-changed")
        let n = model.scene.layers.filter(model.scene.isPanel).count
        model.addBlankSlide(); XCTAssertEqual(model.scene.layers.filter(model.scene.isPanel).count, n + 1); try await pause(3); try shot("panel-added")
        XCTAssertTrue(model.warnings.isEmpty)
        model.closeSlides(to: 0); try await until { !self.model.isDirty }
        let saved = model.project.json
        try await open("Panels Demo"); XCTAssertEqual(JSONValue.object(saved), .object(model.project.json)); XCTAssertTrue(model.warnings.isEmpty)
    }

    /// Needs "Edges Demo": one list of edges on a figure, a clip, the panels and the pieces of a photo; the shadow apart from it.
    func testEdges() async throws {
        try await open("Edges Demo"); XCTAssertTrue(model.warnings.isEmpty); XCTAssertFalse(model.isDirty)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 1500))
        window.setContentSize(NSSize(width: 1440, height: 1500)); model.mode = .animate
        let ids = model.scene.layers.map(\.id); XCTAssertTrue(model.catalog.edges.contains { $0.name == "flowers" })
        model.openSlide(ids[0]); model.selected = [model.scene.layers[6].id]; model.time = 3; try await pause(3); try shot("edges-figure")
        let line = try XCTUnwrap(model.catalog.edges.first { $0.name == "line" })
        model.scene.layers[6].d["edge"] = line.put(on: model.scene.layers[6].d["edge"]); try await pause(2); try shot("edges-changed"); model.closeSlides(to: 0)
        model.openSlide(ids[1]); model.selected = [model.scene.layers[3].id]; model.time = 3; try await pause(4); try shot("edges-clip"); model.closeSlides(to: 0)
        model.openSlide(ids[2]); model.selected = []; model.time = 2; try await pause(4); try shot("edges-panels")
        model.selected = [model.scene.layers[1].id]; model.scene.layers[1].d["edge"] = .object(["kind": .string("film")]); try await pause(3); try shot("edges-one-panel"); model.closeSlides(to: 0)
        model.openSlide(ids[4]); model.selected = [model.scene.layers[1].id]; model.time = 2; try await pause(3); try shot("edges-pieces"); model.closeSlides(to: 0)
        XCTAssertTrue(model.warnings.isEmpty); XCTAssertNil(model.previewError)
        try await until { !self.model.isDirty }; let saved = model.project.json
        try await open("Edges Demo"); XCTAssertEqual(JSONValue.object(saved), .object(model.project.json))
    }

    /// Needs a copy of "Empty Frame Demo": figures chosen by pictures, an empty frame of any form, the settings of the transition.
    func testFilling() async throws {
        guard model.projects.contains(where: { $0.name == "Empty Frame Demo" }) else { throw XCTSkip("no such project") }
        try await open("Empty Frame Demo"); let m = model!; m.mode = .animate
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(m).frame(width: 1440, height: 1300)); window.setContentSize(NSSize(width: 1440, height: 1300))
        let i = try XCTUnwrap(m.scene.layers.firstIndex { $0.title == "Heart" }), before = m.previewImage
        m.selected = [m.scene.layers[i].id]; m.time = 3; try await pause(3); try shot("filling-heart")
        var e = m.scene.layers[i].d["edge"]!.object!, p = e["params"]!.object!; p["fill"] = .string(Filling.text(Filling.toggle(Filling.parse(p["fill"]!.string!), "rubber duck"))); e["params"] = .object(p)
        m.scene.layers[i].d["edge"] = .object(e); m.scene.layers[i].d["shape"] = .string("star"); try await pause(3); try shot("filling-changed"); XCTAssertFalse(before === m.previewImage)
        m.selected = [try XCTUnwrap(m.scene.layers.first { $0.title == "Disco" }).id]; m.time = 5; try await pause(3); try shot("filling-transition")
        let n = m.scene.layers.count; m.time = 1; let w = m.scene.width, h = m.scene.height, bare = m.scene
        m.scene.layers += [BandPieces.shape(.over, w, h), BandPieces.shape(.clear, w, h)].map { Layer(d: $0) }; try await pause(3); try shot("filling-clear"); m.scene = bare; m.addShape(); m.scene.layers[m.selectedIndex!].d = BandPieces.shape(.figures, w, h); try await pause(3); XCTAssertEqual(m.scene.layers.count, n + 1); XCTAssertEqual(m.scene.layers.first { $0.id == m.selection }?.title, "Empty Frame"); try shot("filling-new")
        XCTAssertTrue(m.warnings.isEmpty); XCTAssertNil(m.previewError)
    }

    /// Needs "Edges Demo": what was added is on the panel, everything else under + Add, and the eye changes the picture.
    func testAddOns() async throws {
        try await open("Edges Demo"); model.mode = .animate; let m = model!
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(m).frame(width: 1440, height: 1300))
        window.setContentSize(NSSize(width: 1440, height: 1300)); try await until { !EffectCatalog.shared.effects.isEmpty }
        m.selected = []; try await pause(1); try shot("addons-project")
        m.selected = [m.scene.layers[0].id]; try await pause(1); try shot("addons-slide")
        m.openSlide(m.scene.layers[0].id); m.time = 3; let id = m.scene.layers[6].id
        m.selected = [m.scene.layers[0].id]; try await pause(2); try shot("addons-background")
        m.selected = [id]; try await pause(2); try shot("addons-figure")
        let edge = try XCTUnwrap(AddOn.all.first { $0.id == "edge" }), before = m.previewImage
        edge.turn(false, Subject(m, layer: id)); try await pause(2); try shot("addons-edge-off"); XCTAssertFalse(before === m.previewImage)
        m.undo(); try await pause(1)
        m.addText(); try await pause(1)
        for k in ["stroke", "shadow", "effects"] { let a = AddOn.all.first { $0.id == k }!, s = Subject(m, layer: m.selection); a.add(a.offers(s)[0], to: s) }
        try await pause(2); try shot("addons-text"); XCTAssertTrue(m.warnings.isEmpty); XCTAssertNil(m.previewError)
        m.closeSlides(to: 0); m.openSlide(m.scene.layers[1].id); m.selected = [try XCTUnwrap(m.scene.layers.first { $0.type == "video" }).id]; try await pause(2); try shot("addons-video")
        let video = m.selection
        while m.canUndo { m.undo() }
        try await until { !m.isDirty }
        window.contentView = NSHostingView(rootView: AddList(layer: video) {}.environmentObject(m)); window.setContentSize(NSSize(width: 330, height: 480)); try await pause(1); try shot("addons-list")
    }

    /// Needs "Three Songs Demo": three slides with songs of their own, no song in the project.
    func testSongs() async throws {
        try await open("Three Songs Demo"); model.marksExpanded = true
        XCTAssertFalse(model.isDirty); XCTAssertTrue(model.warnings.isEmpty); XCTAssertNil(model.musicBlock)
        model.selected = []; model.mode = .animate; model.time = 6; try await pause(3); try shot("songs-project")
        let ids = model.scene.layers.map(\.id)
        model.selected = [ids[1]]; model.time = 20; try await pause(3); try shot("songs-slide")
        model.openSlide(ids[1]); model.selected = []; try await pause(3); try shot("songs-inside")
        XCTAssertEqual(model.songOrigin, 0); XCTAssertTrue(model.songSections.contains { $0.name == "Chorus" })
        let l = try XCTUnwrap(model.scene.layers.first { $0.type == "lyrics" }); model.selected = [l.id]; try await pause(1); try shot("songs-lyrics")
        model.closeSlides(to: 0)
        let known = await model.librarySongs(); XCTAssertGreaterThanOrEqual(known.count, 3)
        let high = try XCTUnwrap(known.first { SongFile.name($0.block) == "Too High to Cry" }); XCTAssertTrue(high.hasWords)
        model.setSong(nil, on: ids[2]); await model.putSong(high, on: nil)      // now the project sings, and the third slide hears it
        model.selected = [ids[2]]; model.time = 40; try await pause(3); try shot("songs-around")
        XCTAssertEqual(model.scene.song?["song"], .string("music/too-high-to-cry/song.json")); XCTAssertNil(model.scene.ownSong(model.scene.layers[2]))
        XCTAssertTrue(model.warnings.isEmpty); XCTAssertNil(model.previewError)
        let saved = model.project.json
        try await until { !self.model.isDirty }
        try await open("Three Songs Demo"); XCTAssertEqual(JSONValue.object(saved), .object(model.project.json))
    }

    /// Needs "Effects Demo": the library of effects on poses, relays, words, a slide and a collage.
    func testEffects() async throws {
        try await open("Effects Demo"); XCTAssertTrue(model.warnings.isEmpty); XCTAssertFalse(model.isDirty)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 1500))
        window.setContentSize(NSSize(width: 1440, height: 1500)); model.mode = .animate
        try await until { !EffectCatalog.shared.effects.isEmpty }
        let flash = try XCTUnwrap(EffectCatalog.shared.info("flash")), sparks = try XCTUnwrap(EffectCatalog.shared.info("sparks"))
        XCTAssertTrue(flash.draw && sparks.draw); XCTAssertEqual(flash.params.first?.key, "color"); XCTAssertEqual(sparks.looks.count, 5)
        let bounce = try XCTUnwrap(EffectCatalog.shared.info("bounce")); XCTAssertTrue(bounce.moves && bounce.draw); XCTAssertEqual(bounce.looks.first?.name, "Hop")
        let ids = model.scene.layers.map(\.id)
        model.openSlide(ids[2]); model.selected = [model.scene.layers[1].id]; model.time = 1.4; try await pause(2); try shot("effects-two")
        model.closeSlides(to: 0)
        model.selected = [ids[5]]; model.time = 28; try await pause(2); try shot("effects-relay-slide")
        model.openSlide(ids[5]); model.selected = [model.scene.layers[1].id]; model.time = 1.4; try await pause(2); try shot("effects-given")
        model.selected = []; try await pause(1); try shot("effects-relay-inside"); model.closeSlides(to: 0)
        model.openSlide(ids[7]); model.selected = [model.scene.layers[2].id]; model.time = 2.1; try await pause(2); try shot("effects-words")
        model.closeSlides(to: 0); XCTAssertFalse(model.isDirty)
        // the poses are taken away: the effect on them stays with its settings and says why it draws nothing
        model.openSlide(ids[1]); let girl = model.scene.layers[1].id; model.selected = [girl]; try await pause(2)
        XCTAssertEqual(model.layout[1].moments?.contains("pose"), true); XCTAssertEqual(model.insideMoments?.contains("pose"), true)
        let was = model.scene.layers[1].d, e: JSONValue = .array([.object(["effect": .string("sparks"), "when": .string("pose"), "count": .number(50)]), .object(["effect": .string("flash")])])
        model.scene.layers[1].d["effects"] = e
        for k in ["figures", "pose_beats", "poses", "end"] { model.scene.layers[1].d[k] = nil }
        try await pause(3); XCTAssertEqual(model.layout[1].moments?.contains("pose"), false); try shot("effects-missing")
        XCTAssertEqual(model.scene.layers[1].d["effects"], e)
        model.scene.layers[1].d = was; try await pause(3); XCTAssertEqual(model.layout[1].moments?.contains("pose"), true); model.closeSlides(to: 0)
        struct Rows: View {   // the settings of three effects, opened
            @EnvironmentObject var model: AppModel
            var body: some View {
                Form { ForEach(["bounce", "sparks", "glitch"], id: \.self) { n in
                    EffectRow(e: .constant(["effect": .string(n)]), info: EffectCatalog.shared.info(n), expanded: .constant(true), up: nil, down: nil, remove: {})
                } }.formStyle(.grouped).frame(width: 400, height: 1500)
            }
        }
        let shown = window.contentView
        window.contentView = NSHostingView(rootView: Rows().environmentObject(model)); try await pause(1); try shot("effects-rows")
        window.contentView = shown; window.setContentSize(NSSize(width: 1440, height: 1500)); try await pause(1)
        // a shared slide would carry them, a slide with effects for its layers cannot be taken apart
        XCTAssertTrue(SceneDoc.contentKeys.contains("inside_effects")); XCTAssertFalse(model.canUnpack(model.scene.layers[4]))
        // the behavior is chosen in the list and taken away again; a new slide in a relay is there all the time
        model.setBehavior("relay", of: ids[7]); try await pause(1); XCTAssertEqual(model.behavior(of: model.scene.layers[7]), "relay")
        model.openSlide(ids[7]); model.selected = []; model.addBlankSlide()
        let new = try XCTUnwrap(model.scene.layers.first { $0.title.hasPrefix("Slide ") })
        XCTAssertEqual(model.scene.starts[model.scene.layers.firstIndex { $0.id == new.id }!], 0); XCTAssertEqual(new.slideDuration, model.scene.duration, accuracy: 0.01)
        model.scene.props["inside_effects"] = .array([.object(["effect": .string("sparks"), "when": .string("in")])]); try await pause(1)
        model.closeSlides(to: 0); model.setBehavior("", of: ids[7]); try await pause(1); XCTAssertEqual(model.behavior(of: model.scene.layers[7]), "")
        XCTAssertTrue(model.warnings.isEmpty); XCTAssertNil(model.previewError)
        let saved = model.project.json; try await until { !self.model.isDirty }
        try await open("Effects Demo"); XCTAssertEqual(JSONValue.object(saved), .object(model.project.json))
    }

    /// Needs "Carousel Effects Demo": what a carousel says and the roles in it come from the engine, effects that fit are first.
    func testEffectsInACarousel() async throws {
        try await open("Carousel Effects Demo"); XCTAssertTrue(model.warnings.isEmpty)
        let catalog = EffectCatalog.shared; catalog.load(model, force: true); try await until { !catalog.effects.isEmpty && !Moments.known.isEmpty }
        model.openSlide(model.scene.layers[6].id); let id = model.scene.layers[0].id; model.selected = [id]; model.mode = .animate; model.time = 2.6; try await until { self.model.layout.first?.insideMoments != nil }; try await pause(2); try shot("carousel-effects")
        let box = try XCTUnwrap(model.layout.first), has = try XCTUnwrap(box.insideMoments); XCTAssertEqual(box.insideRoles, ["front", "side"])
        XCTAssertTrue(has.isSuperset(of: ["in", "out", "moves", "starts", "stops", "grows", "grown", "shrinks"]))
        let (fit, other) = Moments.sorted(catalog.effects, has); print("FIT", fit.map(\.name), "OTHER", other.map(\.name))
        XCTAssertTrue(fit.contains { $0.name == "blur" }); XCTAssertTrue(other.contains { $0.name == "depth" }); XCTAssertEqual(fit.count + other.count, catalog.effects.count)
        print("WHEN", Moments.list(has, chosen: "moves").map { Moments.name($0, has) })
        struct Rows: View {
            let stack: [Dict], has: Set<String>
            var body: some View { Form { ForEach(stack.indices, id: \.self) { i in
                EffectRow(e: .constant(stack[i]), info: EffectCatalog.shared.info(stack[i]["effect"]?.string ?? ""), has: has, inside: true, roles: ["front", "side"], expanded: .constant(true), up: nil, down: nil, remove: {})
            } }.formStyle(.grouped).frame(width: 400, height: 1200) }
        }
        let stack = (model.scene.layers[0].d["inside_effects"]?.array ?? []).compactMap(\.object)
        window.contentView = NSHostingView(rootView: Rows(stack: Array(stack.prefix(2)), has: has).environmentObject(model)); try await pause(1); try shot("carousel-rows")
        model.closeSlides(to: 0); XCTAssertFalse(model.isDirty)
    }

    /// Needs "Paper from the Background": the full-size picture of a close shot takes seconds, the wheel says so, and it is left when the playhead moves; the bar ends with the video.
    func testWorkInsideIsSeen() async throws {
        let kept = model.previewPercent; defer { model.previewPercent = kept }
        model.previewPercent = 25; try await open("Paper from the Background"); model.mode = .animate; model.time = 8
        try await until(60) { self.model.work.shown.contains(.sharp) }; XCTAssertFalse(model.drawing); try shot("work-sharp")
        // it gives way: the next places come at once, and not after the end of it
        for t in [12.0, 8, 6.5, 8.3] {
            let a = Date(), was = model.previewImage; model.time = t; try await until(60) { self.model.previewImage !== was }
            print("SEEN \(t) after \(Date().timeIntervalSince(a)) s"); XCTAssertLessThan(Date().timeIntervalSince(a), 5); try await pause(1.5)
        }
        try await until(90) { !self.model.drawing && self.model.work.shown.isEmpty }; try shot("work-done")
        model.time = 20.98; try await pause(1.5); try shot("work-aside")
    }

    /// Needs both carousel demos: how many frames a second the preview shows at each size, and how soon a changed setting is seen.
    func testSpeedOfThePreview() async throws {
        let kept = model.previewPercent; defer { model.previewPercent = kept }
        for name in ["Carousel Effects Demo", "Carousel Effects Demo, pictures"] {
            model.previewPercent = 50; try await open(name); model.mode = .animate; try await until { self.model.previewImage?.size.width == 1920 }   // at rest it gets sharp
            for percent in AppModel.videoPercents {
                model.previewPercent = percent; model.time = 1; try await pause(2)
                var seen = 0; let sub = model.canvas.$image.dropFirst().sink { _ in seen += 1 }; defer { sub.cancel() }
                model.togglePlay(); try await pause(7); let fps = Double(seen) / 7, width = model.previewImage?.size.width; model.togglePlay(); try await pause(2)
                XCTAssertEqual(width, CGFloat(1920 * percent / 100)); XCTAssertEqual(model.previewImage?.size.width, 1920)
                let id = model.scene.layers[1].id; let was = seen, from = Date()
                model.layerBinding(id).wrappedValue["duration"] = .number(5 + Double(percent) / 100); try await until { seen > was }
                print("SPEED", name, percent, "fps", (fps * 10).rounded() / 10, "change", Int(Date().timeIntervalSince(from) * 1000), "ms")
                try await pause(1)
            }
            if name.hasSuffix("pictures") { model.previewPercent = 50; window.contentView = NSHostingView(rootView: TimelineBar().environmentObject(model).frame(width: 900, height: 60).background(.white)); try await pause(1); try shot("quality") }
        }
    }

    /// Needs "Bounce and Words Demo": the effects of words, and presets saved from one layer and put onto another.
    func testEffectsOnWordsAndPresets() async throws {
        try await open("Bounce and Words Demo"); XCTAssertTrue(model.warnings.isEmpty)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 1500))
        window.setContentSize(NSSize(width: 1440, height: 1500)); model.mode = .animate
        let catalog = EffectCatalog.shared; catalog.load(model, force: true); try await until { catalog.presets.contains { $0.builtin } }
        let ids = model.scene.layers.map(\.id)
        model.openSlide(ids[4]); let song = try XCTUnwrap(model.scene.layers.firstIndex { $0.type == "lyrics" })
        model.selected = [model.scene.layers[song].id]; model.time = 3; try await pause(3)
        let box = try XCTUnwrap(model.layout[safe: song])
        XCTAssertEqual(box.moments?.isSuperset(of: ["in", "out", "line", "line_out"]), true); XCTAssertEqual(box.roles?.contains("hero"), true); XCTAssertNil(box.implied)
        try shot("words-preset")
        let stack = try XCTUnwrap(model.scene.layers[song].d["effects"]?.array)
        await catalog.save("Test set", stack, model); let mine = try XCTUnwrap(catalog.presets.first { $0.name == "Test set" }); XCTAssertEqual(mine.effects.map { JSONValue.object($0) }, stack)
        model.scene.layers[song].d["effects"] = nil; try await pause(3)
        XCTAssertEqual(model.layout[song].implied?["effect"], .string("bounce")); try shot("words-by-themselves")
        model.scene.layers[song].d["effects"] = .array(mine.effects.map { .object($0) }); try await pause(2); XCTAssertTrue(model.warnings.isEmpty)
        model.closeSlides(to: 0); model.openSlide(ids[0]); let girl = model.scene.layers[1].id; model.selected = [girl]
        model.scene.layers[1].d["effects"] = .array([.object(["set": .string("Test set"), "own": .object(["bounce": .object(["height": .number(200)])])])])
        model.scene.effectSets["Test set"] = mine.set; try await pause(2); XCTAssertEqual(EffectSets.places(model.project.json)["Test set"], 1); try shot("words-preset-on-a-girl")
        XCTAssertTrue(model.warnings.isEmpty); XCTAssertNil(model.previewError)
        catalog.remove(mine, model); try await until { !catalog.presets.contains { $0.name == "Test set" } }
        model.closeSlides(to: 0)
    }

    /// Needs "Linked Sets Demo": three girls on one set, two relays on another.
    func testLinkedSets() async throws {
        try await open("Linked Sets Demo"); XCTAssertTrue(model.warnings.isEmpty)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 1500))
        window.setContentSize(NSSize(width: 1440, height: 1500)); model.mode = .animate; let m = model!
        try await until { !EffectCatalog.shared.presets.isEmpty }
        let ids = m.scene.layers.map(\.id), start = m.project
        func girls(_ i: Int) -> EffectList { EffectList(model: m, d: Binding(get: { m.scene.layers[i].d }, set: { m.scene.layers[i].d = $0 })) }
        func height(_ i: Int) -> Double? { girls(i).all.first { $0["effect"] == .string("bounce") }?["height"]?.double }
        m.openSlide(ids[0]); m.selected = [m.scene.layers[2].id]; m.time = 1; try await pause(2); try shot("sets-own")
        // a change goes to all the places, but not over what is only here
        XCTAssertEqual(height(2), 230); var e = girls(1).entry(0, 0).wrappedValue; e["height"] = .number(33); e["tilt"] = .number(4); girls(1).entry(0, 0).wrappedValue = e
        XCTAssertEqual([height(1), height(2), height(3)], [33, 230, 33]); XCTAssertEqual(girls(2).all[0]["tilt"], .number(4))
        girls(2).onlyHere(0, 0).wrappedValue = false; XCTAssertEqual(height(2), 33)
        girls(3).onlyHere(0, 1).wrappedValue = true; e = girls(3).entry(0, 1).wrappedValue; e["off"] = .bool(true); girls(3).entry(0, 1).wrappedValue = e
        XCTAssertNil(girls(1).all[1]["off"]); XCTAssertEqual(girls(3).all[1]["off"], .bool(true))
        // detached it is on its own, taken off it has nothing; an own set, a preset of the library twice
        girls(1).takeOff(0, keep: true); girls(2).change("Dancers") { $0.append(["effect": .string("flash")]) }
        XCTAssertEqual(girls(1).all.count, 2); XCTAssertEqual(girls(3).all.count, 3); girls(3).takeOff(0, keep: false); XCTAssertNil(m.scene.layers[3].d["effects"])
        let p = try XCTUnwrap(EffectCatalog.shared.presets.first { $0.name == "Poses in Light" }); girls(3).bring(p); girls(1).bring(p)
        XCTAssertEqual(EffectSets.places(m.project.json)["Poses in Light"], 2); girls(2).makeSet("Dancers"); XCTAssertNotNil(m.scene.effectSets["Dancers 2"])
        m.time = 1; try await pause(2); XCTAssertTrue(m.warnings.isEmpty); XCTAssertNil(m.previewError); m.closeSlides(to: 0)
        XCTAssertNotNil(m.project.effectSets["Dancers 2"])      // seen from the project, too
        // the settings of a relay in a set, from outside of the slide
        func relay(_ i: Int) -> EffectList {
            EffectList(model: m, inside: true, of: ids[i], d: Binding(get: { m.scene.opened(m.scene.layers[i]).props }, set: { v in m.inside(ids[i]) { s in for k in ["inside_effects", "effect_sets", "relay", "carousel"] { s.props[k] = v[k] } } }))
        }
        m.selected = [ids[2]]; m.time = 8; try await pause(2); try shot("sets-relay")
        var o = relay(1).settings("relay").wrappedValue; o["every"] = .string("bar"); relay(1).settings("relay").wrappedValue = o
        XCTAssertEqual([1, 2].map { relay($0).settings("relay").wrappedValue["every"] }, [.string("bar"), .string("bar")]); XCTAssertEqual(relay(2).settings("relay").wrappedValue["direction"], .string("left"))
        relay(2).takeOff(0, keep: true); XCTAssertEqual(m.scene.layers[2].d["relay"], .object(["every": .string("bar"), "direction": .string("left"), "stay": .number(1.6)]))
        // a slide without a behavior gets the one the set is for
        relay(3).link("Relay in Light"); XCTAssertEqual(m.behavior(of: m.scene.layers[3]), "relay"); try await pause(2); XCTAssertTrue(m.warnings.isEmpty); XCTAssertNil(m.previewError)
        // a template takes plain effects along
        let t = m.scene.alone(m.scene.layers[1]); XCTAssertNil(t.props["effect_sets"]); XCTAssertTrue(EffectSets.places(t.json).isEmpty); XCTAssertEqual(t.layers[0].d["relay"]?.object?["every"], .string("bar"))
        try await until { !m.isDirty }; try await open("Linked Sets Demo"); XCTAssertNotNil(m.project.effectSets["Dancers 2"]); XCTAssertNotEqual(m.project, start)
    }

    /// Needs "Points Demo": points on a figure with five poses, sparks from them and as she lands.
    func testPoints() async throws {
        try await open("Points Demo"); XCTAssertTrue(model.warnings.isEmpty)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 1500))
        window.setContentSize(NSSize(width: 1440, height: 1500)); model.mode = .animate; let m = model!
        try await until { !EffectCatalog.shared.effects.isEmpty }
        XCTAssertEqual(EffectCatalog.shared.info("sparks")?.params.filter(\.points).map(\.key), ["from"])
        let ids = m.scene.layers.map(\.id); m.openSlide(ids[0]); m.selected = [m.scene.layers[1].id]; m.time = 1.25; try await pause(3); try shot("points-inspector")
        XCTAssertTrue(m.layout[1].moments?.contains("land") ?? false); m.closeSlides(to: 0)
        m.openSlide(ids[1]); let girl = m.scene.layers[1].id; m.selected = [girl]; m.time = 1; try await pause(2)
        XCTAssertFalse(m.layout[1].moments?.contains("land") ?? true)
        let pics = try await m.pointPictures(m.scene.layers[1].d); XCTAssertEqual(pics.count, 5)
        let points = try XCTUnwrap(m.scene.layers[1].d["points"]?.object)
        for p in pics { let q = try XCTUnwrap(FigurePoints.place(points["hand"], p.pose)); XCTAssertTrue(p.box.contains(q)) }
        window.contentView = NSHostingView(rootView: PointsEditor(d: m.layerBinding(girl), chosen: "hand").environmentObject(m).background(Color(nsColor: .windowBackgroundColor)))
        window.setContentSize(NSSize(width: 816, height: 740)); try await pause(4); try shot("points-editor")
        // a point that is nowhere yet, one that is only in another pose
        let some = points.merging(["microphone": .array([]), "mouth": FigurePoints.put(nil, CGPoint(x: 0.3, y: 0.15), pics[1].pose, of: pics.compactMap(\.pose))]) { $1 }
        m.scene.layers[1].d["points"] = .object(some); try await pause(1); try shot("points-list"); XCTAssertTrue(m.warnings.isEmpty)
        XCTAssertFalse(FigurePoints.placed(some["microphone"])); XCTAssertTrue(FigurePoints.placed(some["mouth"]))
        // another place in one pose, the others stay
        m.scene.layers[1].d["points"] = .object(points.merging(["hand": FigurePoints.put(points["hand"], CGPoint(x: 0.1, y: 0.4), pics[0].pose, of: pics.compactMap(\.pose))]) { $1 })
        let now = try XCTUnwrap(m.scene.layers[1].d["points"]?.object); XCTAssertEqual(FigurePoints.place(now["hand"], pics[0].pose), CGPoint(x: 0.1, y: 0.4))
        XCTAssertEqual(FigurePoints.place(now["hand"], pics[1].pose), FigurePoints.place(points["hand"], pics[1].pose))
        try await pause(1); XCTAssertTrue(m.warnings.isEmpty); XCTAssertNil(m.previewError)
    }

    /// Needs "Panels Demo" and no templates yet: two of its screens become templates, one is put into a new project and filled.
    /// Needs "Shapes Demo": slides that take over through growing figures.
    func testShapes() async throws {
        window.setContentSize(NSSize(width: 1440, height: 2100))
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 2100))
        try await open("Shapes Demo")
        let id = try XCTUnwrap(model.scene.layers.first { ($0.d["name"]?.string ?? "").hasPrefix("Turtle") }?.id)
        model.selection = id; model.mode = .animate; model.time = 7.9
        try await until { !ShapeCatalog.shared.shapes.isEmpty }; try await pause(3); try shot("shapes-inspector")
        let d = model.layerBinding(id); var tr = try XCTUnwrap(d.wrappedValue["transition"]?.object), ps = try XCTUnwrap(tr["params"]?.object)
        ShapeChoice.shuffle(&ps); ShapeChoice.toggle(&ps, "jellyfish"); tr["params"] = .object(ps); d.wrappedValue["transition"] = .object(tr)
        try await pause(3); try shot("shapes-shuffled"); XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)")

        // a file of the user's own gets into the library, a file without a figure does not
        let svg = FileManager.default.temporaryDirectory.appendingPathComponent("My triangle.svg")
        try #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="M5 0L10 10L0 10Z"/></svg>"#.write(to: svg, atomically: true, encoding: .utf8)
        let names = await ShapeCatalog.shared.add([svg], model); XCTAssertEqual(names.count, 1)
        let own = try XCTUnwrap(ShapeCatalog.shared.shapes.first { $0.name == names.first }); XCTAssertTrue(own.own); XCTAssertTrue(own.path.hasPrefix(model.libraryDir.path))
        ShapeChoice.add(&ps, names); tr["params"] = .object(ps); d.wrappedValue["transition"] = .object(tr)
        try await pause(3); try shot("shapes-own"); XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)")
        try FileManager.default.removeItem(atPath: own.path)
    }

    func testTemplates() async throws {
        guard model.templates().isEmpty else { throw XCTSkip("the copy of the library has templates already") }
        try await open("Panels Demo"); model.mode = .animate
        let before = model.project.json
        for (screen, name, kinds) in [("Rider", "Three Torn Panels", ["slide", "video"]), ("Film", "Film Strips", ["slide"])] {
            let k = try XCTUnwrap(model.scene.layers.firstIndex { $0.title == screen }), id = model.scene.layers[k].id
            model.inside(id) { s in
                var n = 0
                for i in s.layers.indices where kinds.contains(s.layers[i].type) {
                    n += 1; s.layers[i].d["place"] = .object(["name": .string(s.isPanel(s.layers[i]) ? "Panel \(n)" : "Passes behind")])
                }
            }
            XCTAssertEqual(model.scene.places(in: k).count, kinds.count + 2)
            let made = await model.saveTemplate(id, name: name); XCTAssertNotNil(made)
        }
        model.scene = SceneDoc(json: before); try await until { !self.model.isDirty }
        let list = model.templates(); XCTAssertEqual(list.map(\.name), ["Film Strips", "Three Torn Panels"]); XCTAssertNotNil(list[1].thumb)

        model.createProject(name: "From Template", kind: .blank, width: 1920, height: 1080)
        try await until { self.model.projectDir?.lastPathComponent == "From Template" }; try await pause(2)
        await model.insertTemplate(list[1]); XCTAssertGreaterThan(model.scene.duration, 9); model.time = 6; try await pause(3); try shot("template-empty")
        XCTAssertEqual(model.scene.places(in: 0).filter(\.layer.isEmptyPlace).count, 4); XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)")
        let art = model.libraryDir.appendingPathComponent("Panels Demo/assets")
        model.fillEmpty(0, with: ["city.mp4", "sky_paris.png", "tram.mp4", "bus.png"].map { art.appendingPathComponent($0) })
        XCTAssertTrue(model.scene.places(in: 0).allSatisfy { !$0.layer.isEmptyPlace })
        try await pause(4); try shot("template-filled"); XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)")
        try await until { !self.model.isDirty }
        let saved = model.project.json; model.refreshProjects(); try await open("From Template"); XCTAssertEqual(JSONValue.object(saved), .object(model.project.json))
        await model.insertTemplate(list[1])   // once more: no second copy of its files
        let files = try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(model.projectDir).appendingPathComponent("assets").path)
        XCTAssertFalse(files.contains { $0.contains("-2.") }, "\(files)")
        let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 720, height: 460), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: TemplatePicker().environmentObject(model)); w.orderFront(nil)
        let main = window; window = w; try await pause(1); try shot("template-picker"); window = main; w.close()
    }

    /// Needs "Collage Demo": one behaviour at a time, from outside, inside the open slide and on the project.
    func testOneBehavior() async throws {
        try await open("Collage Demo")
        let i = try XCTUnwrap(model.scene.layers.firstIndex { CollageMotion.name($0.d, "in") == "one_by_one" }), id = model.scene.layers[i].id
        func l() -> Layer { model.scene.layers.first { $0.id == id }! }
        model.setBehavior("panels", of: id); XCTAssertEqual(model.behavior(of: l()), "panels"); XCTAssertNil(l().d["collage"])
        model.setBehavior("collage", of: id); XCTAssertEqual(model.behavior(of: l()), "collage"); XCTAssertNil(model.scene.opened(l()).props["panels"])
        XCTAssertEqual(CollageMotion.name(l().d, "in"), "one_by_one")
        model.openSlide(id)
        model.setBehavior("carousel", of: nil); XCTAssertEqual(model.openBehavior, "carousel"); XCTAssertFalse(model.insideCollage)
        model.setBehavior("collage", of: nil); XCTAssertEqual(model.openBehavior, "collage"); XCTAssertEqual(model.scene.behavior, "")
        model.openLayerBinding.wrappedValue["seed"] = .number(5)
        model.setBehavior("", of: nil); XCTAssertEqual(model.openBehavior, "")
        model.closeSlides(to: 0); XCTAssertEqual(l().d["seed"], .number(5)); XCTAssertEqual(model.behavior(of: l()), "")
        let before = model.scene; model.setBehavior("collage", of: nil); XCTAssertEqual(model.scene, before)   // not for the project
        try await until { !self.model.isDirty }; XCTAssertTrue(model.warnings.isEmpty, "\(model.warnings)")
    }

    /// Needs "Slides Demo". The slide is saved away and comes back, in the file too.
    func testUndoInTheWindow() async throws {
        try await open("Slides Demo"); model.watchEvents()
        try await until(90) { self.model.waiting == nil }
        let m = model!, start = m.project, i = try XCTUnwrap(m.scene.layers.firstIndex(where: \.isSlide)), id = m.scene.layers[i].id
        for wait in [0.3, 0.85, 1.0, 1.5] {      // before, while and after the change is written
            m.selection = id; m.deleteSelected(); XCTAssertEqual(m.scene.layers.count, start.layers.count - 1)
            try await pause(wait); if wait == 1.5 { try shot("undo-slide-gone") }
            m.undoCommand(); try await pause(0.1); XCTAssertTrue(m.project == start); XCTAssertEqual(m.selection, id)
            try await pause(2.5); XCTAssertFalse(m.isDirty, "\(wait)")
        }
        try shot("undo-slide-back")
        let saved = m.project.json; try await open("Slides Demo"); XCTAssertTrue(saved == m.project.json); XCTAssertFalse(m.canUndo)
    }

    /// Needs "Comic Demo" (out/comic/demo.py): a page with a script, bubbles and a camera; the line d7 is not on the picture yet.
    func testComic() async throws {
        try await open("Comic Demo"); try await until(60) { self.model.waiting == nil }; let m = model!, page = m.scene.layers[0].id
        m.selection = page; try await pause(1.5); XCTAssertEqual(m.scene.opened(m.scene.layers[0]).behavior, "panels"); try shot("comic-page")
        let bar = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 1100), styleMask: [.titled], backing: .buffered, defer: false)
        bar.isReleasedWhenClosed = false; bar.contentView = NSHostingView(rootView: Form { BehaviorFields(layer: m.scene.layers[0], props: m.layerBinding(page)) }.formStyle(.grouped).environmentObject(m)); bar.orderFront(nil)
        let whole = window; window = bar; try await pause(1); try shot("comic-settings"); window = whole; bar.close()
        let main = window, w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 700, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: ScriptWindow().environmentObject(m)); w.orderFront(nil)
        window = w; try await pause(1); try shot("comic-script"); window = main
        m.show(try XCTUnwrap(Script.places(m.project)["d1"]?.first)); try await until(60) { m.waiting == nil }; try await pause(2); try shot("comic-bubble")
        m.show(try XCTUnwrap(Script.places(m.project)["d6"]?.first)); try await until(60) { m.waiting == nil }
        m.time = 22; let was = m.scene; m.addBubble("d7"); let first = m.scene.layers.last?.d["position"]
        try await until(60) { !m.findingSpot }; XCTAssertNotEqual(m.scene.layers.last?.d["position"], first); m.mode = .animate; m.time = 22.6; try await pause(3); try shot("comic-added")
        XCTAssertNotNil(Script.places(m.project)["d7"]); m.undo(); if m.scene != was { m.undo() }; XCTAssertEqual(m.scene, was)
        let clip = try XCTUnwrap(m.scene.layers.first { $0.type == "video" }), p = await m.findMouths(clip.d); XCTAssertNotNil(p["mouth"]); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        try await until { !m.isDirty }; w.close()      // the undo is in the file, too
    }

    /// Needs "Comic Demo". A comic made by hand from plain panels: a look, visits, a bubble that is found, made larger and tied to its visit.
    func testComicFromNothing() async throws {
        try await open("Comic Demo"); try await until(60) { self.model.waiting == nil }; let m = model!, start = m.project, page = m.scene.layers[0].id
        m.openSlide(page); try await until(60) { m.waiting == nil }
        m.scene.layers.removeAll { !$0.isSlide }; m.setBehavior("", of: nil); m.setBehavior("panels", of: nil); m.mode = .animate
        try await pause(2); XCTAssertFalse(m.scene.hasRoute); try shot("nothing-plain")
        var o = m.scene.props["panels"]!.object!; BehaviorFields.looks[1].2(&o); m.scene.props["panels"] = .object(o)
        let names = RouteFields.targets(m.scene); m.scene.addVisit(at: 1, [[names[0]]]); m.scene.addVisit(at: 5, [[names[1]]]); XCTAssertTrue(m.onRoute)
        m.time = 3; try await pause(2); try shot("nothing-route")
        m.addBubble(); try await until(60) { !m.findingSpot }; let id = m.scene.layers.last!.id, l = { m.scene.layers.first { $0.id == id }! }
        XCTAssertEqual(l().type, "bubble"); XCTAssertNotNil(l().d["visit"]); m.time = 4; m.mode = .edit; try await pause(2)
        let box = try XCTUnwrap(m.selectedBox), at = CGPoint(x: box.box.midX, y: box.box.midY); m.selection = nil; m.select(at: at); XCTAssertEqual(m.selection, id)      // a click finds it
        let size = l().d["size"]!.double!; m.resizeSelected(by: 1.5); m.resizeOrigin = nil; XCTAssertEqual(l().d["size"]!.double!, (size * 1.5).rounded()); try await pause(2); try shot("nothing-bubble")
        XCTAssertGreaterThan(try XCTUnwrap(m.selectedBox).box.width, box.box.width * 1.2)
        m.duplicateSelected(); XCTAssertEqual(m.scene.layers.filter { $0.type == "bubble" }.count, 2); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        while m.canUndo { m.undo() }; XCTAssertEqual(m.project, start); try await until { !m.isDirty }
    }

    /// Needs "Moves in Place": one list of movements for a layer, its letters and the parts of a drawing.
    func testMovesInPlace() async throws {
        try await open("Moves in Place"); try await until(60) { self.model.waiting == nil }; let m = model!, start = m.project
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(m).frame(width: 1440, height: 1300)); window.setContentSize(NSSize(width: 1440, height: 1300))
        try await until { !EffectCatalog.shared.effects.isEmpty }; XCTAssertEqual(Set(EffectCatalog.shared.effects.filter(\.moves).map(\.name)), ["bounce", "sway", "spin", "flicker"])
        m.openSlide(m.scene.layers[2].id); try await until(60) { m.waiting == nil }; m.mode = .animate; let robot = try XCTUnwrap(m.scene.layers.first { $0.type == "svg" }).id
        m.selected = [robot]; m.time = 1.15; try await pause(2); try shot("moves-parts"); XCTAssertTrue(m.svgInfo("assets/robot.svg").targets.contains("#record"))
        let row = Binding<Dict>(get: { m.scene.layers.first { $0.id == robot }!.d["effects"]!.array![0].object! }, set: { v in let i = m.scene.layers.firstIndex { $0.id == robot }!; var a = m.scene.layers[i].d["effects"]!.array!; a[0] = .object(v); m.scene.layers[i].d["effects"] = .array(a) })
        let bar = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 620), styleMask: [.titled], backing: .buffered, defer: false); bar.isReleasedWhenClosed = false
        bar.contentView = NSHostingView(rootView: Form { EffectRow(e: row, info: EffectCatalog.shared.info("spin"), has: ["beat", "in"], parts: ["#record", ".wheel"], expanded: .constant(true), up: nil, down: nil, remove: {}) }.formStyle(.grouped).environmentObject(m)); bar.orderFront(nil)
        let whole = window; window = bar; try await pause(1); try shot("moves-settings"); window = whole; bar.close()
        let before = m.previewImage; row.wrappedValue["part"] = nil; try await pause(2); XCTAssertFalse(before === m.previewImage); XCTAssertNil(m.previewError); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)"); try shot("moves-whole")
        m.addText(); let a = AddOn.all.first { $0.id == "effects" }!, s = Subject(m, layer: m.selection), sway = try XCTUnwrap(a.offers(s).first { $0.title == "Sway" }); a.add(sway, to: s); try await pause(2); try shot("moves-text"); XCTAssertTrue(m.warnings.isEmpty)
        while m.canUndo { m.undo() }; XCTAssertEqual(m.project, start); try await until { !m.isDirty }
    }

    /// Needs "Takes Part Demo": the ball stays out of every behaviour with one setting.
    func testTakesPart() async throws {
        try await open("Takes Part Demo"); try await until(60) { self.model.waiting == nil }; let m = model!, start = m.project
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(m).frame(width: 1440, height: 2000)); window.setContentSize(NSSize(width: 1440, height: 2000))
        let ball = try XCTUnwrap(m.scene.layers.last); m.mode = .animate; m.selected = [ball.id]; m.time = 2.9; try await pause(3); try shot("part-panels"); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        for (kind, word) in [("carousel", "over the row"), ("relay", "just there")] {
            m.setBehavior(kind, of: nil); m.selected = [ball.id]; XCTAssertEqual(m.outline().first { $0.id == ball.id }?.note, word); try await pause(3); try shot("part-\(kind)")
        }
        XCTAssertNil(m.previewError)
        while m.canUndo { m.undo() }; XCTAssertEqual(m.project, start); try await until { !m.isDirty }
    }

    /// Every preset, kind and ready look sets what stands below it, down to the next title.
    func testTitlesInSettings() async throws {
        try await open("Moves in Place"); try await until(60) { self.model.waiting == nil }; let m = model!, whole = window
        func form(_ name: String, _ h: Double, _ v: some View) async throws {
            let bar = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 400, height: h), styleMask: [.titled], backing: .buffered, defer: false); bar.isReleasedWhenClosed = false
            bar.contentView = NSHostingView(rootView: Form { v }.formStyle(.grouped).environmentObject(m)); bar.orderFront(nil); window = bar; try await pause(1); try shot("titles-" + name); window = whole; bar.close()
        }
        var text: Dict = ["type": .string("text"), "in": .object(["preset": .string("drop")])], ribbon = BandPieces.ribbon(.wave, 1920, 1080)
        var page: Dict = ["route": .array([.object(["at": .number(1), "active": .string("Sway")])])]
        let t = Binding(get: { text }, set: { text = $0 }), r = Binding(get: { ribbon }, set: { ribbon = $0 }), o = Binding(get: { page }, set: { page = $0 })
        try await form("in", 620, Section("In") { AnimFields(key: "in", kind: .enter, d: t) })
        try await form("ribbon", 720, RibbonSection(d: r))
        try await form("route", 900, Section("Behavior") { RouteFields(o: o, doc: m.scene, now: 0, change: { _ in }) })
        r.wrappedValue["ribbon"] = .object(["colors": .string("main warm"), "width": .number(90), "tilt": .number(12), "beats": .number(8)])
        XCTAssertEqual(Set(BandPieces.ribbon(.straight, 1920, 1080, from: ribbon)["ribbon"]!.object!.keys), ["colors", "width", "comes", "goes"])
    }

    /// Needs "Opening Frames Demo" (out/comic/opening.py): frames that open, one of them in a row.
    func testOpening() async throws {
        try await open("Opening Frames Demo"); try await until(60) { self.model.waiting == nil }; let m = model!
        try m.agentShow([0], time: 11, select: nil); try await until(60) { m.waiting == nil }; m.mode = .animate
        XCTAssertTrue(m.onRoute); let i = try XCTUnwrap(m.scene.layers.firstIndex { $0.title == "Bar" }); m.selection = m.scene.layers[i].id; try await pause(2); try shot("opening-page")
        let states = Binding<Dict>(get: { m.scene.layers[i].d["states"]?.object ?? [:] }, set: { m.scene.layers[i].d["states"] = .object($0) })
        let bar = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        bar.isReleasedWhenClosed = false; bar.contentView = NSHostingView(rootView: Form { OpenFields(states: states) }.formStyle(.grouped).environmentObject(m)); bar.orderFront(nil)
        let whole = window; window = bar; try await pause(1); try shot("opening-settings"); window = whole; bar.close()
        try m.agentShow([0, 0], time: 3, select: nil); try await until(60) { m.waiting == nil }; XCTAssertTrue(m.onRoute); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
    }

    /// Needs "Slanted Lines Demo" (out/comic/lines.py): leaning dividers, neighbors that make room, frames of any form.
    func testLines() async throws {
        try await open("Slanted Lines Demo"); try await until(60) { self.model.waiting == nil }; let m = model!
        try m.agentShow([0], time: 4, select: nil); try await until(60) { m.waiting == nil }; m.mode = .animate; try await pause(2); try shot("lines-page")
        XCTAssertEqual(m.scene.lean(0), 9); m.scene.setLean(1, -20); XCTAssertEqual(m.scene.lean(1), -20); XCTAssertEqual(m.scene.lean(0), 9); m.scene.setLean(1, -7); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        let form = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 1500), styleMask: [.titled], backing: .buffered, defer: false), page = Binding<Dict>(get: { m.scene.props }, set: { m.scene.props = $0 })
        form.isReleasedWhenClosed = false; form.contentView = NSHostingView(rootView: Form { BehaviorFields(layer: nil, props: page) }.formStyle(.grouped).environmentObject(m)); form.orderFront(nil)
        let whole = window; window = form; try await pause(1); try shot("lines-settings"); window = whole; form.close()
        try m.agentShow([1], time: 3, select: nil); try await until(60) { m.waiting == nil }; m.selection = m.scene.layers[0].id; try await pause(2); try shot("lines-forms"); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
    }

    /// Needs "Frames Demo": frames of the library, neighbors that leave, pages without paper.
    func testFrames() async throws {
        try await open("Frames Demo"); try await until(60) { self.model.waiting == nil }; let m = model!, start = m.project
        try m.agentShow([0], time: 7.5, select: nil); try await until(60) { m.waiting == nil }; m.mode = .animate; try await pause(2); try shot("frames-page")
        XCTAssertTrue(m.catalog.frames.contains { $0.name == "Ink" && !$0.archived }); let whole = window
        let page = Binding<Dict>(get: { m.scene.props }, set: { m.scene.props = $0 }), panel = m.scene.layers[0].id; m.selection = panel; m.layerBinding(panel).wrappedValue["edge"] = .object(["extends": .string("Blue Pop")])
        for (n, h, v) in [("frames-settings", 1900.0, AnyView(Form { BehaviorFields(layer: nil, props: page) })), ("frames-panel", 700.0, AnyView(Form { LayerEdgeFields(d: m.layerBinding(panel)) }))] {
            let form = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: h), styleMask: [.titled], backing: .buffered, defer: false)
            form.isReleasedWhenClosed = false; form.contentView = NSHostingView(rootView: v.formStyle(.grouped).environmentObject(m)); form.orderFront(nil); window = form; try await pause(1); try shot(n); window = whole; form.close()
        }
        try await pause(2); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)"); try shot("frames-own"); while m.canUndo { m.undo() }; XCTAssertEqual(m.project, start); try await until { !m.isDirty }
    }

    /// Needs "Phone Call Demo" (out/comic/call.py): an inset that grows into the whole picture, two panels that share the page.
    func testCall() async throws {
        try await open("Phone Call Demo"); try await until(60) { self.model.waiting == nil }; let m = model!
        try m.agentShow([0], time: 8.5, select: nil); try await until(60) { m.waiting == nil }; m.mode = .animate
        let i = try XCTUnwrap(m.scene.layers.firstIndex(where: \.isInset)); m.selection = m.scene.layers[i].id; try await pause(2); try shot("call-grown")
        XCTAssertEqual(m.scene.length(m.scene.layers[i]), 9.5, accuracy: 0.01)
        let form = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 900), styleMask: [.titled], backing: .buffered, defer: false), id = m.scene.layers[i].id, d = Binding<Dict>(get: { m.scene.layers[i].d }, set: { m.scene.layers[i].d = $0 })
        form.isReleasedWhenClosed = false; form.contentView = NSHostingView(rootView: Form { InsetFields(id: id, d: d) }.formStyle(.grouped).environmentObject(m)); form.orderFront(nil)
        let whole = window; window = form; try await pause(1); try shot("call-settings"); window = whole; form.close(); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
    }

    /// Needs "Insets Demo" (out/comic/insets.py): a circle, a thought and a magnifying glass over a page.
    func testInset() async throws {
        try await open("Insets Demo"); try await until(60) { self.model.waiting == nil }; let m = model!
        try m.agentShow([0], time: 11.5, select: nil); try await until(60) { m.waiting == nil }; m.mode = .animate
        let i = try XCTUnwrap(m.scene.layers.firstIndex { $0.title == "Thought" }); m.selection = m.scene.layers[i].id; try await pause(2); try shot("inset-page")
        XCTAssertEqual(try XCTUnwrap(m.scene.starts[i]), 9); XCTAssertEqual(m.scene.length(m.scene.layers[i]), 5.5); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        let id = m.scene.layers[i].id, form = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        form.isReleasedWhenClosed = false; form.contentView = NSHostingView(rootView: Form { InsetFields(id: id, d: m.layerBinding(id)) }.formStyle(.grouped).environmentObject(m)); form.orderFront(nil)
        let whole = window; window = form; try await pause(1); try shot("inset-settings"); window = whole; form.close()
        m.openSlide(id); try await until(60) { m.waiting == nil }; XCTAssertEqual(m.openName, "“Disco”")      // what is seen in it lies in the panel
    }

    /// Needs "Living Frame Demo" (out/comic/living.py): a route that comes back to a panel.
    func testRoute() async throws {
        try await open("Living Frame Demo"); try await until(60) { self.model.waiting == nil }; let m = model!, page = m.scene.layers[0].id
        m.selection = page; m.time = 15; try await pause(2); try shot("route-page"); try m.agentShow([0], time: 15, select: nil); try await until(60) { m.waiting == nil }
        let bar = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 1500), styleMask: [.titled], backing: .buffered, defer: false)
        bar.isReleasedWhenClosed = false; bar.contentView = NSHostingView(rootView: Form { RouteFields(o: Binding(get: { m.scene.props["panels"]?.object ?? [:] }, set: { m.scene.props["panels"] = .object($0) }), doc: m.scene, now: m.time) { $0(&m.scene) } }.formStyle(.grouped).environmentObject(m)); bar.orderFront(nil)
        let whole = window; window = bar; try await pause(1); try shot("route-settings"); window = whole; bar.close()
        let i = try XCTUnwrap(m.scene.layers.firstIndex { $0.line == "d2" }); m.selection = m.scene.layers[i].id; m.mode = .animate; try await pause(2); try shot("route-bubble")
        XCTAssertEqual(Script.places(m.project)["d2"]?.first?.time ?? 0, 13.6, accuracy: 0.01)
        let was = m.scene; m.scene.setVisitStay(0, 6); try await pause(1); XCTAssertEqual(Script.places(m.project)["d2"]?.first?.time ?? 0, 15, accuracy: 0.01); m.undo(); XCTAssertEqual(m.scene, was)
        XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)"); try await until { !m.isDirty }
    }
}

/// Eye, Turn off, padlock, search, the scrollbar and Words & Roles, as pictures.
extension WindowTests {
    func testBacklog() async throws {
        let m = model!
        try await open("Around Demo")
        let ids = m.scene.layers.map(\.id)
        try shot("backlog-0-plain")
        if ids.count > 1 { m.set(.hidden, true, [ids[0]]); m.set(.locked, true, [ids[1]]) }
        if ids.count > 2 { m.set(.off, true, [ids[2]]) }
        m.selected = [ids[min(1, ids.count - 1)]]
        m.zoomTimeline(4); m.scrollTimeline(to: m.scene.duration * 0.3)
        try await pause(3); try shot("backlog-1-states")
        m.scene.layers[1].d["seed"] = .number(77); XCTAssertNotNil(m.lockNews)
        try await pause(0.5); try shot("backlog-2-refused")
        m.mode = .video; try await pause(3); try shot("backlog-3-video"); m.mode = .edit
        for n in ["Perfect, Perfect, Perfect", "Around Demo"] {
            try await open(n)
            let l = try XCTUnwrap(m.scene.layers.first { $0.type == "lyrics" }); m.selected = [l.id]
            if let i = m.scene.layers.firstIndex(where: { $0.id == l.id }) {      // two rules for one word, a rule for a word nobody sings, a line that differs
                let rule = { (w: String, r: String) in JSONValue.object(["match": .array([.string(w)]), "role": .string(r), "why": .string("set by hand")]) }
                m.scene.layers[i].d["cast"] = .array([rule("i", "hero"), rule("nobodysings", "hero")] + (m.scene.layers[i].d["cast"]?.array ?? []) + [rule("i", "shout")])
                LineStyle.setLine(&m.scene.layers[i].d, "L2", "around"); LineStyle.put(&m.scene.layers[i].d, "lines", "L2", "divider", .string(""))
            }
            window.contentView = NSHostingView(rootView: CastBrowser().environmentObject(m).frame(width: 960, height: 1800).background(.white))
            try await pause(6); try shot("backlog-4-cast-\(n)")
            window.contentView = NSHostingView(rootView: ContentView().environmentObject(m).frame(width: 1440, height: 868)); try await pause(1)
        }
    }
}

/// A drag of files as Finder (a file address) or PinShell (a promise and an address) starts it, let go over a point of a window.
@MainActor final class FakeDrag: NSObject, NSDraggingInfo {
    let at: NSPoint, window: NSWindow, board = NSPasteboard(name: .init("wemotion-test-\(UUID().uuidString)")), promises = Promises()
    final class Promises: NSObject, NSFilePromiseProviderDelegate {
        func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType fileType: String) -> String { "promised" }
        func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) { completionHandler(nil) }
    }
    final class Promise: NSFilePromiseProvider {
        var file: URL!
        override func writableTypes(for b: NSPasteboard) -> [NSPasteboard.PasteboardType] { super.writableTypes(for: b) + [.fileURL] }
        override func pasteboardPropertyList(forType t: NSPasteboard.PasteboardType) -> Any? { t == .fileURL ? file.absoluteString : super.pasteboardPropertyList(forType: t) }
    }
    init(_ files: [URL], at p: NSPoint, window w: NSWindow, promise: Bool) {
        at = p; window = w; super.init(); board.clearContents(); FileDrop.board = board; numberOfValidItemsForDrop = files.count
        board.writeObjects(files.map { f in
            guard promise else { return f as NSURL }
            let q = Promise(fileType: UTType(filenameExtension: f.pathExtension)!.identifier, delegate: promises); q.file = f; return q
        })
    }
    func drop(in root: NSView) -> Bool {
        func takers(_ v: NSView) -> [NSView] { (v.registeredDraggedTypes.isEmpty || !v.convert(v.bounds, to: nil).contains(at) ? [] : [v]) + v.subviews.flatMap(takers) }
        for t in takers(root).reversed() {
            _ = t.draggingEntered(self)
            if t.draggingUpdated(self) == [] { t.draggingExited(self); continue }
            let ok = t.prepareForDragOperation(self) && t.performDragOperation(self); if ok { t.concludeDragOperation(self) }
            return ok
        }
        return false
    }
    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { at }
    var draggedImageLocation: NSPoint { at }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { ObjectIdentifier(self).hashValue }
    func slideDraggedImage(to p: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

extension WindowTests {
    /// The picture looked at closely, WEMOTION_TEST_PROJECT names the project. Clicks do not reach SwiftUI in a test, they were tried in the app.
    func testLook() async throws {
        try await open(ProcessInfo.processInfo.environment["WEMOTION_TEST_PROJECT"] ?? "Sticker"); let m = model!, l = m.looking, start = m.project
        func find(_ v: NSView) -> LookWheel.Catcher? { (v as? LookWheel.Catcher) ?? v.subviews.lazy.compactMap(find).first }
        m.mode = .edit; m.selection = m.scene.layers.last?.id; try await pause(1); try shot("look-fit"); let c = try XCTUnwrap(find(window.contentView!)); c.pressed = { false }
        for (name, z) in [("pixels", 1.0), ("closer", 3.0), ("closest", 8.0)] as [(String, CGFloat)] { l.look.set(z, in: l.room); try await pause(0.7); try shot("look-\(name)") }
        // two fingers and ⌘-scroll
        func wheel(_ x: Int32, _ y: Int32, _ flags: CGEventFlags = []) -> NSEvent { let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!; e.flags = flags; return NSEvent(cgEvent: e)! }
        l.look.set(3, in: l.room); var was = l.look.frame(in: l.room)
        XCTAssertNil(c.handle(wheel(-40, 30), .zero, l)); XCTAssertEqual(l.look.frame(in: l.room).minX, was.minX - 40, accuracy: 0.6); XCTAssertEqual(l.look.frame(in: l.room).minY, was.minY + 30, accuracy: 0.6)
        was = l.look.frame(in: l.room); XCTAssertNil(c.handle(wheel(0, 20, .maskCommand), NSPoint(x: 400, y: 300), l)); XCTAssertGreaterThan(l.look.frame(in: l.room).width, was.width)
        l.fit(); XCTAssertNotNil(c.handle(wheel(0, 20), .zero, l))
        // at rest it is sharp, whatever the size of the preview
        m.previewPercent = 25; l.pixels(); try await until { m.previewImage?.size.width == l.room.canvas.width }
        m.videoPercent = 25; m.mode = .video; try await until(60) { m.videoURL != nil && !m.videoRendering }; try await pause(1); try shot("look-video"); XCTAssertEqual(l.look.zoom, 1)
        // a film is not in the shots: where the player stands is asked instead
        func player(_ v: NSView) -> AVPlayerView? { (v as? AVPlayerView) ?? v.subviews.lazy.compactMap(player).first }
        let film = try XCTUnwrap(player(window.contentView!)), stage = try XCTUnwrap(find(window.contentView!))
        for z in [nil, 1, 3] as [CGFloat?] {
            l.look.set(z, in: l.room); try await pause(0.6); let f = l.look.frame(in: l.room), r = stage.convert(film.bounds, from: film)
            for (a, b) in [(r.minX, f.minX), (r.minY, f.minY), (r.width, f.width), (film.videoBounds.width, f.width)] { XCTAssertEqual(a, b, accuracy: 1, "\(z ?? 0)") }
            XCTAssertEqual(film.controlsStyle, z == nil ? .floating : .none)
        }
        XCTAssertEqual(start, m.project)
    }
}

/// Needs "Go Girls, words tied to the song": captions on their words, a color that comes back on "fine".
extension WindowTests {
    func testTies() async throws {
        try await open("Go Girls, words tied to the song"); try await until(60) { self.model.waiting == nil }; let m = model!
        func panel(_ name: String, _ v: some View, _ size: NSSize) async throws {
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: v.environmentObject(m)); w.orderFront(nil)
            let whole = window; window = w; try await pause(1); try shot(name); window = whole; w.close()
        }
        let words = try XCTUnwrap(m.scene.layers.first { $0.title == "Words: bad day fine" }).id
        m.openSlide(words); try await until(60) { m.waiting == nil }; try await pause(1)
        let i = try XCTUnwrap(m.scene.layers.firstIndex { $0.d["text"]?.string == "FINE" }), id = m.scene.layers[i].id
        XCTAssertEqual(m.scene.span(i).lowerBound, 1.63, accuracy: 0.01); m.mode = .animate; m.selection = id; m.time = 1.9; try await pause(2); try shot("ties-window")
        try await panel("ties-section", Form { Section("On a Word or a Beat") { TieFields(d: m.layerBinding(id), id: id) } }.formStyle(.grouped), NSSize(width: 360, height: 420))
        try await panel("ties-picker", WordPicker(chosen: m.scene.layers[i].d["pin"]?.object?["start"]?.object) { _ in }, NSSize(width: 420, height: 460))
        m.scene.layers[i].d["pin"] = .object(["start": .object(["word": .string("Fine"), "line": .string("A line that is gone")])]); try await pause(2); try shot("ties-gone"); m.undo()
        m.closeSlides(to: 0); try await until(60) { m.waiting == nil }
        m.openSlide(try XCTUnwrap(m.scene.layers.first { $0.title.hasPrefix("7 Bruise") }).id); try await until(60) { m.waiting == nil }
        let c = try XCTUnwrap(m.scene.layers.first { $0.title == "Coco (clip)" }).id; m.selection = c; m.time = 1; m.mode = .edit; try await pause(3); try shot("color-window")
        try await panel("color-settings", Form { Section("Effects") { EffectRow(e: Binding(get: { m.scene.layers.first { $0.id == c }?.d["effects"]?.array?.first?.object ?? [:] }, set: { _ in }), info: EffectCatalog.shared.info("color"), expanded: .constant(true), up: nil, down: nil, remove: {}) } }.formStyle(.grouped), NSSize(width: 360, height: 760))
    }
}

extension WindowTests {
    /// From the click on a project until its first picture. Needs a project "Bam" in the library copy.
    func testOpeningALongProject() async throws {
        try await Task.sleep(nanoseconds: 6_000_000_000); let m = model!; m.refreshProjects(); window.orderFront(nil)
        guard let p = m.projects.first(where: { $0.name == "Bam" }) else { throw XCTSkip("no such project") }
        for i in 1...2 {
            let a = Date(); m.openProject(p); while m.screen != .editor { try await Task.sleep(nanoseconds: 5_000_000) }
            let b = Date(); while m.waiting != nil { try await Task.sleep(nanoseconds: 5_000_000) }
            print("OPEN", i, String(format: "editor %.2f picture %.2f s", b.timeIntervalSince(a), Date().timeIntervalSince(a)))
            try await Task.sleep(nanoseconds: 8_000_000_000); m.showLibrary(); while m.screen != .library { try await Task.sleep(nanoseconds: 20_000_000) }
        }
    }
}
