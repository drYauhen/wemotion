import XCTest
@testable import WeMotion

/// Every section that can be added, on everything it fits: a new entry of `AddOn.all` is checked here by itself.
@MainActor
final class AddOnTests: XCTestCase {
    private let kinds = ["text", "image", "video", "svg", "shape", "slide", "lyrics", "zone"]

    private func model(_ layers: [Layer]) -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank(); s.layers = layers
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; return m
    }
    private func layer(_ type: String) -> Layer { type == "slide" ? .slide("S", duration: 4, layers: [.slide("A", duration: 2)]) : Layer(d: ["type": .string(type)].merging(type == "svg" ? ["src": .string(Self.drawing)] : [:]) { $1 }) }
    /// A drawing that takes two colors of the slide.
    private static let drawing: String = {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("two-roles.svg")
        try? #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="M0,0 5,0 5,5Z" data-color="dark 40 light"/></svg>"#.write(to: u, atomically: true, encoding: .utf8); return u.path
    }()
    private func addOn(_ id: String) -> AddOn { AddOn.all.first { $0.id == id }! }
    /// What the engine draws from: nothing of what is switched off.
    private func seen(_ m: AppModel) -> Dict {
        func clean(_ d: Dict) -> Dict {
            var d = d; d[AddOn.off] = nil; d[AddOn.insideOff] = nil
            if let l = d["layers"]?.array { d["layers"] = .array(l.map { .object(clean($0.object ?? [:])) }) }
            return d
        }
        return clean(m.project.json)
    }
    private func check(_ a: AddOn, _ m: AppModel, _ id: Layer.ID?, _ name: String) async {
        func s() -> Subject { Subject(m, layer: id) }
        let start = m.project.json
        for c in a.offers(s()) {
            a.add(c, to: s()); await Task.yield()
            XCTAssertEqual(a.state(s()), .on, name); XCTAssertTrue(a.isShown(s()), name)
            let on = m.project.json
            a.turn(false, s()); XCTAssertEqual(a.state(s()), .off, name); XCTAssertTrue(a.isShown(s()), name)
            for k in a.keys { XCTAssertTrue(((AddOn.isContent(k) && !a.ofTheThing ? s().content : s().d)[k] ?? a.none) == a.none, "\(name) \(k)") }
            a.turn(true, s()); XCTAssertEqual(m.project.json, on, name)
            a.turn(false, s()); a.remove(s()); XCTAssertEqual(a.state(s()), .absent, name)
            XCTAssertNil(s().d[AddOn.off], name); XCTAssertNil(s().content[AddOn.insideOff], name)
            if a.id != "behavior" { XCTAssertEqual(m.project.json, start, name) }     // a behavior also arranges the slides
        }
    }

    func testEveryOneOnEverythingItFits() async {
        XCTAssertEqual(Set(AddOn.all.map(\.id)).count, AddOn.all.count)
        for a in AddOn.all where !["animate", "effects", "figures", "strip", "tie"].contains(a.id) {       // these are there only when the file has them, ask the engine, or need a song (TieTests)
            var fits = false
            for t in kinds {
                let m = model([layer(t)]), id = m.scene.layers[0].id; m.selection = id
                if a.isOffered(Subject(m, layer: id)) { fits = true; await check(a, m, id, "\(a.id) of \(t)") }
            }
            let m = model([layer("slide")]); if a.isOffered(Subject(m, layer: nil)) { fits = true; await check(a, m, nil, "\(a.id) of the project") }
            m.openSlide(m.scene.layers[0].id); if a.isOffered(Subject(m, layer: nil)) { await check(a, m, nil, "\(a.id) of the open slide") }
            XCTAssertTrue(fits, a.id)
        }
    }

    func testABackgroundIsQuietAndAZoneHasNothingToAdd() {
        let m = model([layer("image"), layer("zone")]), s = Subject(m, layer: m.scene.layers[0].id)
        XCTAssertTrue(AddOn.all.filter { $0.isShown(s) }.isEmpty)
        let names = AddList.lines(s).flatMap(\.lines).map(\.choice.title)
        XCTAssertTrue(Set(["Cut Out", "Edge", "Shadow", "In", "Stop Motion", "Points"]).isSubset(of: names)); XCTAssertFalse(names.contains("Stroke"))
        XCTAssertEqual(AddList.lines(s, "torn paper").flatMap(\.lines).map(\.choice.title), ["Edge"])
        XCTAssertTrue(AddList.lines(Subject(m, layer: m.scene.layers[1].id)).isEmpty)
        XCTAssertEqual(AddList.lines(Subject(m, layer: nil)).flatMap(\.lines).map(\.choice.title), ["Song", "Colors", "Panels", "Carousel", "Relay", "Travel", "Effects on Everything Inside"])
    }

    /// What has an edge throws a shadow by itself: the section is there, and can be switched off and taken away.
    func testTheShadowThatComesByItself() {
        let m = model([layer("image")]), id = m.scene.layers[0].id, shadow = addOn("ground_shadow"), edge = addOn("edge")
        func s() -> Subject { Subject(m, layer: id) }
        edge.start(s()); XCTAssertEqual(shadow.state(s()), .on); let on = m.project.json
        shadow.turn(false, s()); XCTAssertEqual(s().d["ground_shadow"], .bool(false)); XCTAssertEqual(shadow.state(s()), .off)
        shadow.remove(s()); XCTAssertEqual(s().d["ground_shadow"], .bool(false)); XCTAssertEqual(shadow.state(s()), .absent); XCTAssertTrue(shadow.isOffered(s()))
        shadow.start(s()); XCTAssertEqual(shadow.state(s()), .on)
        m.scene.layers[0].d["ground_shadow"] = nil; XCTAssertEqual(m.project.json, on)
        edge.remove(s()); XCTAssertEqual(shadow.state(s()), .absent)
    }

    /// The poses of a picture go and come back with their rhythm; what they make useless says so and is not offered.
    func testPosesInAPicture() {
        let m = model([layer("image")]), id = m.scene.layers[0].id, poses = addOn("figures"), stop = addOn("stop_motion")
        func s() -> Subject { Subject(m, layer: id) }
        for (k, v) in ["figures": JSONValue.array([.array([0, 0, 0.5, 1].map { .number($0) })]), "poses": .number(5), "end": .string("hold")] { m.scene.layers[0].d[k] = v }
        XCTAssertTrue(poses.isShown(s())); XCTAssertFalse(stop.isShown(s()))
        let on = m.project.json
        poses.turn(false, s()); XCTAssertNil(s().d["poses"]); XCTAssertNil(s().d["end"]); XCTAssertFalse(stop.isShown(s()))
        poses.turn(true, s()); XCTAssertEqual(m.project.json, on)
        poses.remove(s()); XCTAssertEqual(Set(s().d.keys), ["type"])
    }

    func testEachIsOneStepBack() {
        let m = model([layer("slide")]), id = m.scene.layers[0].id, start = m.project; m.joinsCommand = false
        let edge = addOn("edge"), song = addOn("song")
        func s() -> Subject { Subject(m, layer: id) }
        edge.start(s()); let on = m.project
        edge.turn(false, s()); edge.remove(s()); XCTAssertEqual(m.project, start)
        m.undo(); XCTAssertEqual(edge.state(s()), .off); m.undo(); XCTAssertEqual(m.project, on); m.undo(); XCTAssertEqual(m.project, start)
        m.inside(id) { $0.props["music"] = .object(["audio": .string("a.wav")]) }
        song.turn(false, s()); XCTAssertNil(m.scene.ownSong(m.scene.layers[0])); m.undo(); XCTAssertNotNil(m.scene.ownSong(m.scene.layers[0]))
    }

    /// Content of a slide that stands in several places is switched off in all of them, its place only here.
    func testLinkedSlides() {
        let m = model([layer("slide")]); m.linkedCopy(m.scene.layers[0].id)
        let a = m.scene.layers[0].id, b = m.scene.layers[1].id, relay = addOn("behavior"), edge = addOn("edge")
        m.setBehavior("relay", of: a); relay.turn(false, Subject(m, layer: a))
        XCTAssertEqual(relay.state(Subject(m, layer: b)), .off); relay.turn(true, Subject(m, layer: b)); XCTAssertEqual(relay.state(Subject(m, layer: a)), .on)
        edge.start(Subject(m, layer: a)); edge.turn(false, Subject(m, layer: a)); XCTAssertEqual(edge.state(Subject(m, layer: b)), .absent)
    }

    /// A set of effects is not unused while an effect is only switched off.
    func testASetThatIsSwitchedOffIsStillUsed() {
        let off: JSONValue = .object(["effects": .array([.object(["set": .string("Glow")])])])
        XCTAssertEqual(EffectSets.places(["layers": .array([.object([AddOn.off: off])])])["Glow"], 1)
    }
}
