import XCTest
@testable import WeMotion

@MainActor
final class SlidesTests: XCTestCase {
    /// The tests never look into the real library.
    override class func setUp() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests")
        UserDefaults.standard.set(d.path, forKey: "libraryDir"); UserDefaults.standard.set(true, forKey: "samplesImported")
    }

    private func shape(_ n: Double) -> Layer { Layer(d: ["type": .string("shape"), "size": .array([.number(n), .number(n)])]) }
    private func model(_ layers: [Layer], duration: Double? = 20) -> AppModel {
        let m = AppModel()
        var s = SceneDoc.blank(); s.props["duration"] = duration.map { .number($0) }; s.layers = layers
        m.loadDoc(s); return m
    }
    private func row(_ name: String, _ d: Double, at t: Double = 0) -> Layer { var l = Layer.slide(name, duration: d); l.setStart(t); return l }

    func testEditDeepInsideReachesTheProject() {
        let m = model([shape(1), .slide("A", duration: 5, layers: [.slide("B", duration: 3, layers: [shape(2)])])])
        m.openSlide(m.scene.layers[1].id); m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.pathNames.dropFirst(), ["A", "B"])
        m.scene.layers.append(shape(3))
        let a = m.project.opened(m.project.layers[1]), b = a.opened(a.layers[0])
        XCTAssertEqual(b.layers.count, 2); XCTAssertEqual(b.duration, 3); XCTAssertEqual(a.duration, 5)
        m.closeSlides(to: 0)
        XCTAssertTrue(m.trail.isEmpty); XCTAssertEqual(m.scene, m.project)
        XCTAssertEqual(m.selected, [m.scene.layers[1].id])
    }

    func testOpeningIsNotAnEdit() {
        let m = model([row("A", 5), row("B", 3, at: 5)], duration: nil)
        m.openSlide(m.scene.layers[1].id); m.closeSlides(to: 0)
        XCTAssertFalse(m.isDirty)
    }

    func testOriginAndSongOffset() {
        var a = Layer.slide("A", duration: 9, layers: [{ var b = Layer.slide("B", duration: 4); b.setStart(3); return b }()])
        a.setStart(10); a.d["from"] = .number(1)
        let m = model([a]); m.project.props["music"] = nil
        m.scene.props["music"] = .object(["song": .string("s")])
        m.openSlide(m.scene.layers[0].id); m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.timelineOrigin, 12)
        XCTAssertEqual(m.activeJSON["music"]?.object?["offset"]?.double, -12)
        m.scene.layers.append(shape(1))
        XCTAssertNil(m.project.props["music"]?.object?["offset"])
    }

    private func written(_ sections: [(String, Double, Double)]) -> Dict {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-song-\(UUID()).json")
        let list: [[String: Any]] = sections.map { ["name": $0.0, "kind": "verse", "start_s": $0.1, "end_s": $0.2] }
        try! JSONSerialization.data(withJSONObject: ["sections": list]).write(to: u)
        return ["song": .string(u.path), "audio": .string("/songs/High [Audio].wav")]
    }

    /// Figures of an open slide wear what the project has for them, and do what the score of the slide says.
    func testOutfitsOfTheProject() {
        var a = Layer.slide("A", duration: 5); a.d["score"] = .object(["lines": .array([])])
        let m = model([a]); m.scene.props["outfits"] = .object(["Go": .object([:])])
        m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.activeJSON["outfits"], .object(["Go": .object([:])])); XCTAssertNotNil(m.activeJSON["score"])
    }

    func testNearestSongAbove() {
        let outer = written([("Verse", 0, 10), ("Chorus", 10, 30)]), inner = written([("Intro", 0, 4), ("Hook", 4.5, 9)])
        var deep = Layer.slide("Deep", duration: 2); deep.setPin("start", ["section": .string("Hook"), "n": .number(1)])
        var b = Layer.slide("B", duration: 8, layers: [deep]); b.setStart(12)
        b.d["music"] = .object(inner.merging(["offset": .number(-1)]) { $1 })
        var a = Layer.slide("A", duration: 8, layers: [.slide("Plain", duration: 1)]); a.setStart(3)
        let m = model([a, b], duration: 30); m.setSong(outer, on: nil)
        XCTAssertEqual(m.scene.opened(m.scene.layers[1]).starts[0], 3.5)       // the pin inside stands on the slide's own song
        m.openSlide(m.scene.layers[0].id)
        XCTAssertNil(m.scene.song); XCTAssertEqual(m.songOrigin, 3); XCTAssertEqual(m.songOwner, "the project")
        XCTAssertEqual(m.activeJSON["music"]?.object?["offset"]?.double, -3)
        XCTAssertEqual(m.marks(in: m.scene).first { $0.title == "Chorus" }?.time, 7)
        m.closeSlides(to: 0); m.openSlide(m.scene.layers[1].id)
        XCTAssertEqual(m.songOrigin, 0); XCTAssertEqual(m.timelineOrigin, 12); XCTAssertNil(m.songOwner)
        XCTAssertEqual(m.activeJSON["music"]?.object?["offset"]?.double, -1)
        XCTAssertEqual(m.songSections.map(\.name), ["Intro", "Hook"]); XCTAssertEqual(m.songSections[1].start, 3.5)
        m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.songOrigin, 3.5); XCTAssertEqual(m.songOwner, "“B”")
        m.scene.layers.append(shape(1)); m.closeSlides(to: 0)                  // an edit deep inside leaves both songs where they were
        XCTAssertEqual(m.project.song, outer); XCTAssertEqual(m.project.ownSong(m.project.layers[1])?["offset"]?.double, -1)
        XCTAssertNil(m.project.ownSong(m.project.layers[0]))
        XCTAssertFalse(m.canUnpack(m.scene.layers[1])); XCTAssertNil(m.scene.alone(m.scene.layers[1]).layers[0].d["music"])
        m.setSong(nil, on: m.scene.layers[1].id); XCTAssertNil(m.scene.ownSong(m.scene.layers[1]))
        XCTAssertEqual(SongFile.name(outer), "High")
    }

    func testASongStaysWithEveryBehavior() {
        var a = Layer.slide("A", duration: 6, layers: [.slide("One", duration: 3), .slide("Two", duration: 3)]); a.setStart(2)
        let m = model([a]); let song: Dict = ["audio": .string("x.wav"), "offset": .number(-4)]
        m.setSong(["audio": .string("y.wav")], on: nil); m.setSong(song, on: a.id)
        for k in ["collage", "panels", "carousel", ""] {
            m.setBehavior(k, of: a.id); XCTAssertEqual(m.behavior(of: m.scene.layers[0]), k); XCTAssertEqual(m.scene.ownSong(m.scene.layers[0]), song, k)
        }
        m.openSlide(a.id)
        for k in ["collage", "panels", "carousel"] {
            m.setBehavior(k, of: nil); XCTAssertEqual(m.openBehavior, k); XCTAssertEqual(m.musicBlock, song, k)
        }
        m.setSong(nil, on: nil); XCTAssertEqual(m.musicBlock?["audio"], .string("y.wav")); XCTAssertEqual(m.openBehavior, "carousel")
        m.closeSlides(to: 0); XCTAssertNil(m.scene.ownSong(m.scene.layers[0])); XCTAssertEqual(m.scene.song?["audio"], .string("y.wav"))
    }

    func testLinkedCopiesShareTheirSongAndStylesComeFromAbove() {
        var a = Layer.slide("A", duration: 4, layers: [shape(1)]); a.d["music"] = .object(["audio": .string("x.wav")]); a.d["styles"] = .object(["in": .string("own")])
        let m = model([a]); m.scene.props["styles"] = .object(["in": .string("project"), "more": .string("project")])
        m.linkedCopy(a.id)
        XCTAssertNil(m.scene.layers[0].d["music"]); XCTAssertEqual(m.scene.layers.compactMap { m.scene.ownSong($0)?["audio"]?.string }, ["x.wav", "x.wav"])
        m.openSlide(m.scene.layers[1].id); m.scene.layers.append(shape(2))
        XCTAssertEqual(m.activeJSON["styles"], .object(["in": .string("own"), "more": .string("project")]))
        m.closeSlides(to: 0)
        XCTAssertEqual(m.scene.props["styles"]?.object?["in"], .string("project"))
        XCTAssertEqual(m.scene.content(m.scene.layers[0]).d["styles"], .object(["in": .string("own")]))
    }

    func testMakeSlideKeepsTimesAndCanBeUndone() {
        let m = model([row("A", 5), row("B", 3, at: 5), row("C", 4, at: 8), shape(1)], duration: nil)
        m.selected = [m.scene.layers[1].id, m.scene.layers[3].id]
        m.makeSlide()
        XCTAssertEqual(m.scene.layers.map(\.title).count, 3)
        XCTAssertEqual(m.scene.starts[1], 8)                      // C did not move
        XCTAssertEqual(m.scene.duration, 12)
        let s = m.scene.layers[2]
        XCTAssertEqual(m.scene.opened(s).starts[0], 5)            // B neither
        XCTAssertTrue(m.canUnpack(s))
        m.unpackSlide(s.id)
        XCTAssertEqual(m.scene.layers.count, 4); XCTAssertEqual(m.scene.duration, 12)
    }

    func testTrimmingMovesNothingElse() {
        let m = model([row("A", 5), row("B", 3, at: 5)], duration: nil)
        XCTAssertEqual(m.scene.starts, [0: 0, 1: 5])
        m.scene.layers[0].d["active_until"] = .number(9); let o = m.scene      // there is more in it than is seen
        m.dragPiece(o.layers[0].id, .trimEnd, by: 2, from: o, snap: 0)
        XCTAssertEqual(m.scene.starts[1], 5); XCTAssertEqual(m.scene.rows, [0: 0, 1: 1])
        m.dragPiece(o.layers[0].id, .trimEnd, by: -2, from: o, snap: 0)
        XCTAssertEqual(m.scene.starts[1], 5); XCTAssertEqual(m.scene.rows, [0: 0, 1: 0])             // the gap stays
        m.dragPiece(o.layers[0].id, .trimStart, by: 2, from: o, snap: 0)
        XCTAssertEqual(m.scene.layers[0].slideFrom, 2); XCTAssertEqual(m.scene.starts, [0: 2, 1: 5])
        var f = Layer.slide("F", duration: 4); f.setStart(6)
        let n = model([f]); let p = n.scene
        n.dragPiece(f.id, .trimStart, by: 1, from: p, snap: 0)
        XCTAssertEqual(n.scene.starts[0], 7); XCTAssertEqual(n.scene.layers[0].slideDuration, 3); XCTAssertEqual(n.scene.layers[0].slideFrom, 1)
        n.dragPiece(f.id, .move, by: -5.8, from: p, snap: 0.3)
        XCTAssertEqual(n.scene.starts[0], 0)                      // stuck to the beginning
    }

    func testNewSlidesGoUnderTheLyrics() {
        let m = model([shape(1), Layer(d: ["type": .string("lyrics")])])
        m.time = 4; m.addBlankSlide(); m.addBlankSlide()
        XCTAssertEqual(m.scene.layers.map(\.type), ["shape", "slide", "slide", "lyrics"])
        XCTAssertEqual(m.scene.starts, [1: 4, 2: 7])
    }

    private let song = [SongSection(name: "Verse", kind: "verse", occurrence: 1, start: 0, end: 9.98),
                        SongSection(name: "Chorus", kind: "chorus", occurrence: 1, start: 10, end: 20),
                        SongSection(name: "Chorus", kind: "chorus", occurrence: 2, start: 30, end: 40)]

    func testPinsAreWorkedOutAtEveryDepth() {
        var deep = Layer.slide("Deep", duration: 1); deep.setPin("start", ["section": .string("Chorus"), "n": .number(1)])
        var a = Layer.slide("A", duration: 5, layers: [deep])
        a.setPin("start", ["section": .string("Verse"), "plus": .number(4)]); a.setPin("end", ["section": .string("Chorus"), "n": .number(2), "edge": .string("end")])
        let s = SceneDoc(props: ["duration": .number(60)], layers: [a]).settled(song: HeardSong(sections: song), origin: 0)
        XCTAssertEqual(s.starts[0], 4); XCTAssertEqual(s.layers[0].slideDuration, 36)
        XCTAssertEqual(s.opened(s.layers[0]).starts[0], 6)
        XCTAssertEqual(TimeMark.all(sections: song, origin: 0, markers: []).first { $0.title == "End of Verse" }?.time, 10)
    }

    func testASlideGoesByTheProject() {
        var street = Layer.slide("Street", duration: 4, layers: [shape(1)]); street.setStart(1); street.d["clock"] = .string("project")
        let shot = { var l = Layer.slide("Shot", duration: 5, layers: [street]); l.setStart(3); return l }(), m = model([shot])
        func from() -> Double { m.project.opened(m.project.layers[0]).layers[0].slideFrom }
        m.scene.layers[0].setStart(6); XCTAssertEqual(from(), 7)      // the shot was moved
        XCTAssertNil(m.engineJSON(m.scene)["_origin"])
        m.openSlide(shot.id); XCTAssertEqual(m.scene.layers[0].slideFrom, 7); XCTAssertEqual(m.engineJSON(m.scene)["_origin"]?.double, 6)
        XCTAssertFalse(m.canSlip(m.scene.layers[0]))
        m.scene.layers[0].setStart(2); XCTAssertEqual(m.scene.layers[0].slideFrom, 8); XCTAssertEqual(m.scene.layers[0].slideDuration, 4)
        m.scene.layers[0].d["clock"] = nil; XCTAssertEqual(m.scene.layers[0].slideFrom, 8)      // it begins from there on
        m.closeSlides(to: 0); m.scene.layers[0].setStart(1); XCTAssertEqual(from(), 8)
    }

    func testSlideFollowsItsMarker() {
        var a = Layer.slide("A", duration: 2); a.setStart(1)
        let m = model([a]); m.scene.markers = [Marker(id: 0, t: 6, name: "Drop")]
        m.time = 15
        let o = m.scene
        m.dragPiece(a.id, .move, by: 4.9, from: o, snap: 0.3)      // let go near the marker: pinned
        XCTAssertEqual(m.scene.layers[0].pin("start"), ["marker": .string("Drop")])
        m.moveMarker(0, to: 8); XCTAssertEqual(m.scene.starts[0], 8)
        XCTAssertEqual(m.project.starts[0], 8)
        let p = m.scene
        m.dragPiece(a.id, .trimEnd, by: 3, from: p, snap: 0); XCTAssertEqual(m.scene.starts[0], 8); XCTAssertNotNil(m.scene.layers[0].pin("start"))
        m.dragPiece(a.id, .move, by: 2, from: p, snap: 0.3)        // pulled away: free
        XCTAssertNil(m.scene.layers[0].d["pin"]); XCTAssertEqual(m.scene.starts[0], 10)
        m.scene = p; m.deleteMarker(0)
        XCTAssertNil(m.scene.layers[0].d["pin"]); XCTAssertEqual(m.scene.starts[0], 8)
    }

    func testNewLengthInsideFreesTheEnd() {
        var a = Layer.slide("A", duration: 2); a.setPin("end", ["marker": .string("Drop")])
        let m = model([a]); m.scene.markers = [Marker(id: 0, t: 6, name: "Drop")]
        XCTAssertEqual(m.scene.layers[0].slideDuration, 6)
        m.openSlide(m.scene.layers[0].id)
        m.scene.layers.append(shape(1)); XCTAssertNotNil(m.project.layers[0].pin("end"))
        m.scene.props["duration"] = .number(3)
        m.closeSlides(to: 0)
        XCTAssertNil(m.scene.layers[0].pin("end")); XCTAssertEqual(m.scene.layers[0].slideDuration, 3)
    }

    func testLinkedCopiesShareTheirContent() {
        var a = Layer.slide("A", duration: 5, layers: [shape(1)]); a.setStart(0)
        let m = model([a], duration: 40)
        m.linkedCopy(a.id); m.linkedCopy(m.scene.layers[1].id)
        XCTAssertEqual(m.scene.starts, [0: 0, 1: 5, 2: 10]); XCTAssertEqual(m.places(of: m.scene.layers[0]), 3)
        m.openSlide(m.scene.layers[1].id)
        m.scene.layers.append(shape(2)); m.scene.props["duration"] = .number(8)
        XCTAssertFalse(m.insertableShared.contains("A"))            // not inside itself
        m.closeSlides(to: 0)
        XCTAssertEqual(m.scene.layers.map { m.scene.content($0).d["layers"]?.array?.count }, [2, 2, 2])
        XCTAssertEqual(m.scene.layers.map(\.slideDuration), [5, 8, 5])   // the length belongs to the place
        m.detach(m.scene.layers[2].id)
        m.openSlide(m.scene.layers[2].id); m.scene.layers.removeAll(); m.closeSlides(to: 0)
        XCTAssertEqual(m.scene.layers.map { m.scene.content($0).d["layers"]?.array?.count }, [2, 2, 0])
        m.selected = [m.scene.layers[0].id]; m.duplicateSelected()  // a plain copy lives on its own
        XCTAssertNil(m.scene.layers[1].use); XCTAssertEqual(m.places(of: m.scene.layers[0]), 2)
        m.time = 30; m.insertShared("A"); XCTAssertEqual(m.places(of: m.scene.layers[0]), 3)
        XCTAssertEqual(m.project, m.scene)
    }

    func testSharedSlideDeepInside() {
        let m = model([.slide("Out", duration: 9, layers: [.slide("In", duration: 4, layers: [shape(1)])])])
        m.openSlide(m.scene.layers[0].id); m.linkedCopy(m.scene.layers[0].id)
        m.openSlide(m.scene.layers[0].id); m.scene.layers.append(shape(2)); m.closeSlides(to: 0)
        XCTAssertEqual(m.scene.insertCount("In"), 2); XCTAssertEqual(m.insertableShared, ["In"])
        m.linkedCopy(m.scene.layers[0].id)                          // both hold "In" now
        m.openSlide(m.scene.layers[1].id)
        XCTAssertEqual(m.insertableShared, ["In"])
        m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.insertableShared, [])                      // neither itself nor what holds it
    }

    func testStripBelongsToThePlace() {
        var a = Layer.slide("A", duration: 5, layers: [shape(1)]); a.d["strip"] = .object(["speed": .number(90)])
        let m = model([a]); m.linkedCopy(m.scene.layers[0].id)
        m.scene.layers[1].d["strip"] = nil
        XCTAssertNil(m.scene.opened(m.scene.layers[0]).props["strip"])
        m.openSlide(m.scene.layers[0].id); m.scene.layers.append(shape(2)); m.closeSlides(to: 0)
        XCTAssertNotNil(m.scene.layers[0].d["strip"]); XCTAssertNil(m.scene.layers[1].d["strip"])
        m.scene.layers[0].d["transition"] = nil; XCTAssertFalse(m.canUnpack(m.scene.layers[0]))
    }

    /// Two choruses, each a paper with dancers over it: moving one slide leaves the others in their rows.
    func testMovingASlideLeavesTheOthersInTheirRows() {
        func at(_ n: String, _ t: Double, _ d: Double) -> Layer { var l = Layer.slide(n, duration: d); l.setStart(t); return l }
        let m = model([at("Paper 1", 44, 30), at("Dancers 1", 44, 30), at("Paper 2", 107, 41), at("Dancers 2", 107, 41)], duration: 220)
        func rows() -> [Int] { m.scene.rows.sorted { $0.key < $1.key }.map(\.value) }
        XCTAssertEqual(rows(), [0, 1, 0, 1])                       // the front slide in the upper row
        let o = m.scene, d2 = o.layers[3].id, p1 = o.layers[0].id
        m.dragPiece(d2, .move, by: 5, from: o, snap: 0); XCTAssertEqual(rows(), [0, 1, 0, 1])
        m.dragPiece(d2, .move, by: 48, from: o, snap: 0)           // clear of its paper
        XCTAssertEqual(rows(), [0, 1, 0, 1])
        XCTAssertEqual(SceneDoc(json: m.project.json).rows.sorted { $0.key < $1.key }.map(\.value), [0, 1, 0, 1])   // and after reopening
        m.dragPiece(d2, .move, by: -50, from: o, snap: 0)          // over the other dancers: a row of its own on top
        XCTAssertEqual(rows(), [0, 1, 0, 2])
        m.dragPiece(d2, .move, by: 0, from: o, snap: 0); XCTAssertEqual(rows(), [0, 1, 0, 1])
        XCTAssertNil(m.scene.layers[3].d["track"])                   // nothing to remember
        m.dragPiece(p1, .move, by: 60, from: o, snap: 0)           // the lowest slide goes below all it runs into
        XCTAssertEqual(rows(), [0, 2, 1, 2])
        // the engine draws the same whatever the rows are
        XCTAssertNil(m.scene.opened(m.scene.layers[0]).props["track"])
    }

    func testSmallSlideKeepsItsOwnCanvas() {
        var a = Layer.slide("A", duration: 5, layers: [shape(1)]); a.d["scale"] = .number(0.5)
        let m = model([a])
        m.applyFit(0, layers: .array([.object(shape(1).d)]), size: .array([.number(300), .number(400)]), shift: [100, -40])
        XCTAssertEqual(m.scene.layers[0].d["position"], .array([.number(1010), .number(520)]))
        m.openSlide(m.scene.layers[0].id)
        XCTAssertEqual(m.scene.width, 300); m.scene.props["height"] = .number(500)
        m.closeSlides(to: 0)
        XCTAssertEqual(m.scene.width, 1920); XCTAssertEqual(m.scene.height, 1080)
        XCTAssertEqual(m.scene.layers[0].d["size"], .array([.number(300), .number(500)]))
        XCTAssertFalse(m.canUnpack(m.scene.layers[0]))
    }
}

private extension SceneDoc {
    func insertCount(_ n: String) -> Int { uses(in: layers.map { .object($0.d) })[n] ?? 0 }
}
