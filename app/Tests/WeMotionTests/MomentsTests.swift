import XCTest
@testable import WeMotion

@MainActor
final class MomentsTests: XCTestCase {
    override func setUp() async throws { Self.vocabulary() }

    /// What the engine says there is, in short.
    static func vocabulary() {
        func m(_ n: String, _ l: String, _ why: String, _ w: String? = nil, lasts: Bool = false) -> [String: Any] { ["name": n, "label": l, "words": w ?? l, "why": why, "lasts": lasts] }
        Moments.known = MomentInfo.parse([m("in", "It comes", "nothing comes here", "A word is sung"), m("out", "It goes", "it stays to the end", "A word goes"), m("pose", "A new pose", "no poses here"),
                                          m("line", "A line begins", "no lines of a song here"), m("line_out", "A line goes", "no lines of a song here"), m("land", "It lands after a jump", "no jump here, add a Bounce"),
                                          m("moves", "While it moves", "nothing moves here", lasts: true), m("stops", "It stops", "nothing moves here")])
        Moments.roles = ["side": "Neighbors"]
    }

    private func fx(_ when: String? = nil, _ more: Dict = [:]) -> Dict { (when.map { ["when": .string($0)] } ?? [:]).merging(more) { $1 } }

    func testOnlyWhatHappensIsOffered() {
        XCTAssertEqual(Moments.list(["in", "out", "pose", "beat"], chosen: "change"), ["change", "in", "out", "pose", "beat", "at", "always"])
        XCTAssertEqual(Moments.list(["in", "out"], chosen: "in"), ["change", "in", "out", "at", "always"])
        XCTAssertEqual(Moments.list(["in"], chosen: "change"), ["change", "at", "always"])
        XCTAssertEqual(Moments.list(["in"], chosen: "beat"), ["beat", "in", "at", "always"])      // the chosen one stays
        XCTAssertEqual(Moments.list([], chosen: "change"), ["change", "at", "always"])
        XCTAssertEqual(Moments.list(nil, chosen: "change").count, 7)
        XCTAssertEqual(Moments.name("change", ["in", "out"]), "It comes or goes"); XCTAssertEqual(Moments.name("change", ["in"]), "It comes")
        XCTAssertEqual(Moments.name("change", nil), "It comes, goes or changes its pose")
    }

    /// What a behavior says is offered by the name the engine gives it; nothing in the app knows it.
    func testWhatTheEngineKnows() {
        let row: Set = ["in", "out", "moves", "stops"]
        XCTAssertEqual(Moments.list(row, chosen: "moves"), ["change", "in", "out", "moves", "stops", "at", "always"]); XCTAssertEqual(Moments.name("moves", row), "While it moves")
        XCTAssertTrue(Moments.lasts("moves")); XCTAssertFalse(Moments.lasts("stops")); XCTAssertEqual(Moments.missing(fx("moves"), usual: "change", ["in"]), "nothing moves here")
        XCTAssertEqual(Moments.role("side"), "Neighbors"); XCTAssertEqual(Moments.role("hero"), "Hero")
    }

    func testFittingEffectsFirst() {
        func e(_ n: String, _ when: String, _ fits: [String], needs: String? = nil) -> EffectInfo { .init(name: n, description: "", params: [], timing: ["when": .string(when)], path: "", draw: false, fits: fits, needs: needs, looks: []) }
        let all = [e("grain", "always", ["always"]), e("kick", "beat", ["beat", "stops"]), e("smear", "moves", ["moves", "always"]), e("depth", "always", ["always"], needs: "depth"), e("words", "line", ["line"])]
        let row = Moments.sorted(all, ["in", "moves", "stops"]); XCTAssertEqual(row.fit.map(\.name), ["grain", "smear", "kick"]); XCTAssertEqual(row.other.map(\.name), ["depth", "words"])
        XCTAssertEqual(Moments.sorted(all, ["in", "depth"]).other.map(\.name), ["kick", "words"]); XCTAssertEqual(Moments.sorted(all, nil).fit.count, 5)
        XCTAssertEqual(Moments.fresh(all[1], ["stops"]), ["effect": .string("kick"), "when": .string("stops")]); XCTAssertEqual(Moments.fresh(all[1], ["beat", "stops"]), ["effect": .string("kick")])
        XCTAssertEqual(Moments.fresh(all[4], ["in"]), ["effect": .string("words")])      // added all the same, its row says why nothing is seen
    }

    /// The engine says which moments an effect answers to.
    func testAnswersComeFromTheEngine() {
        let e = EffectInfo(name: "melt", description: "", params: [], timing: ["when": .string("pose")], path: "", draw: true, fits: ["pose", "in"], answers: ["pose", "in"], looks: [])
        XCTAssertEqual(Moments.fresh(e, ["in"]), ["effect": .string("melt"), "when": .string("in")]); XCTAssertEqual(Moments.sorted([e], ["beat"]).other.map(\.name), ["melt"])
        XCTAssertEqual(Moments.list(["in", "pose", "beat"], chosen: "pose").filter(e.answers.contains), ["in", "pose"])
    }

    func testWords() {
        let has: Set = ["in", "out", "line", "line_out", "beat"]
        XCTAssertEqual(Moments.list(has, chosen: "in"), ["change", "in", "out", "line", "line_out", "beat", "at", "always"])
        XCTAssertEqual(["in", "out", "line", "line_out"].map { Moments.name($0, has) }, ["A word is sung", "A word goes", "A line begins", "A line goes"])
        XCTAssertEqual(Moments.missing(fx("line"), usual: "change", ["in"]), "no lines of a song here")
    }

    func testLinkedSets() {
        let p = EffectPreset(name: "X", effects: [fx("beat", ["effect": .string("bounce"), "height": .number(40)]), ["effect": .string("sparks")], ["effect": .string("sparks")]], builtin: false, path: "")
        var sets: Dict = ["X": p.set]
        XCTAssertEqual(EffectSets.effects(p.set).map(EffectSets.key), ["bounce", "sparks", "sparks 2"])
        XCTAssertEqual(EffectSets.numbered(EffectSets.effects(p.set).filter { $0["id"] != nil } + [["effect": .string("sparks")], ["effect": .string("sparks")]]).map(EffectSets.key), ["sparks 2", "sparks", "sparks 3"])
        let stack: [JSONValue] = [.object(["effect": .string("glitch")]), .object(["effect": .string("bounce"), "height": .number(5)])]
        let on = EffectPreset.link("X", onto: stack, sets); XCTAssertEqual(on, [stack[0], .object(["set": .string("X")])]); XCTAssertEqual(EffectPreset.link("X", onto: on, sets), on)
        XCTAssertEqual(EffectSets.unfolded(on, sets), [stack[0]] + p.effects.map { .object($0) })
        // what is its own stays, the rest follows the set
        let base = EffectSets.effects(p.set)[0]; var mine = base; mine["height"] = .number(90); mine["when"] = nil
        let own = EffectSets.difference(mine, from: base); XCTAssertEqual(own, ["height": .number(90), "when": .null]); XCTAssertEqual(EffectSets.merged(base, own), mine)
        let ref: Dict = ["set": .string("X"), "own": .object(["bounce": .object(own)])]
        sets["X"] = .object(["effects": .array([.object(["effect": .string("bounce"), "height": .number(1), "tilt": .number(3)])]), "relay": .object(["every": .string("bar")])])
        XCTAssertEqual(EffectSets.effects(of: ref, sets), [["effect": .string("bounce"), "height": .number(90), "tilt": .number(3)]])
        let slide: Dict = ["relay": .object([:]), "inside_effects": .array([.object(ref)]), "layers": .array([.object(["effects": .array(on)])])]
        XCTAssertEqual(EffectSets.detached(slide, sets)["relay"], .object(["every": .string("bar")])); XCTAssertEqual(EffectSets.places(["layers": .array([.object(slide)])]), ["X": 2])
        XCTAssertEqual(EffectSets.free("X", sets), "X 2")
    }

    func testWhyNothingIsDrawn() {
        XCTAssertEqual(Moments.missing(fx("pose"), usual: "change", ["in"]), "no poses here")
        XCTAssertEqual(Moments.missing(fx(), usual: "beat", ["in"]), "no song here")
        XCTAssertEqual(Moments.missing(fx("out"), usual: "change", ["in"]), "it stays to the end")
        XCTAssertEqual(Moments.missing(fx("at"), usual: "change", ["in"]), "no times yet")
        XCTAssertEqual(Moments.missing(fx("always", ["sections": .array([.string("chorus")])]), usual: "change", ["in", "beat"]), "the song has no sections")
        XCTAssertNil(Moments.missing(fx(), usual: "change", ["in"])); XCTAssertNil(Moments.missing(fx("pose"), usual: "change", nil))
        XCTAssertNil(Moments.missing(fx("pose", ["off": .bool(true)]), usual: "change", ["in"]))
    }
}
