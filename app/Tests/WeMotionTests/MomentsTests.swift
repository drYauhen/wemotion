import XCTest
@testable import WeMotion

final class MomentsTests: XCTestCase {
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

    func testWords() {
        let has: Set = ["in", "out", "line", "line_out", "beat"]
        XCTAssertEqual(Moments.list(has, chosen: "in"), ["change", "in", "out", "line", "line_out", "beat", "at", "always"])
        XCTAssertEqual(["in", "out", "line", "line_out"].map { Moments.name($0, has) }, ["A word is sung", "A word goes", "A line begins", "A line goes"])
        XCTAssertEqual(Moments.missing(fx("line"), usual: "change", ["in"]), "no lines of a song here")
    }

    func testPresetIsACopyInTheStack() {
        let p = EffectPreset(name: "X", effects: [["effect": .string("bounce"), "roles": .array([.string("hero")])]], builtin: false, path: "")
        let stack: [JSONValue] = [.object(["effect": .string("glitch")]), .object(["effect": .string("bounce"), "height": .number(5)])]
        XCTAssertEqual(p.onto(stack, words: true), [stack[0], .object(p.effects[0])])
        XCTAssertEqual(p.onto(stack, words: false), [stack[0], .object(["effect": .string("bounce")])])
        XCTAssertEqual(p.onto([], words: true).count, 1)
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
