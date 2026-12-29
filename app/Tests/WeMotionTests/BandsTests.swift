import XCTest
@testable import WeMotion

final class BandsTests: XCTestCase {
    func testColors() {
        XCTAssertEqual(Bands.parse("#5B2333 none, #EB5 red #12345"), ["#5B2333", "none", "#EB5"]); XCTAssertEqual(Bands.text(["#111111", "none"]), "#111111 none")
        XCTAssertEqual(Bands.more(["#1"], ["#1", "none", "#2"]), ["#1", "#2"])
        let all = Bands.more(["#1", "#2", "#3"], ["#1", "#2", "#3"]); XCTAssertEqual(all, ["#1", "#2", "#3", "#2"], "never next to itself")
        XCTAssertEqual(Bands.more(Array(repeating: "#1", count: Bands.most), ["#1"]).count, Bands.most)
    }

    /// A setting is shown only while it does something, also when what it hangs on is not set.
    func testWhen() throws {
        let p = { (k: String, d: String, when: Dict?) -> JSONValue in
            var o: Dict = ["key": .string(k), "default": .string(d), "label": .string(k)]; if let when { o["when"] = .object(when) }; return .object(o)
        }
        let e = try XCTUnwrap(EdgeInfo(["name": .string("bands"), "params": .array([p("comes", "at once", nil), p("goes", "at once", nil), p("from", "left", ["comes|goes": .array([.string("as a ribbon")])]), p("comes_in", "1", ["comes": .array([.string("drawn")])])])]))
        let shown = { (now: Dict) in e.params.filter { $0.matters(now, e.params) }.map(\.key) }
        XCTAssertEqual(shown([:]), ["comes", "goes"]); XCTAssertEqual(shown(["goes": .string("as a ribbon")]), ["comes", "goes", "from"]); XCTAssertEqual(shown(["comes": .string("drawn")]), ["comes", "goes", "comes_in"])
    }

    /// A transition whose settings have names of their own shows them in their order; the others stay as they were.
    func testTransition() throws {
        let c = Catalog(json: ["transitions": .array([
            .object(["name": .string("bands"), "order": .array([.string("rounds"), .string("colors")]), "schema": .object(["colors": .object(["default": .string(""), "label": .string("Colors"), "kind": .string("colors")]), "rounds": .object(["default": .number(1), "label": .string("Rounds")])])]),
            .object(["name": .string("push"), "order": .array([.string("from")]), "schema": .object(["from": .object(["default": .string("left")])])])])])
        XCTAssertEqual(c.transitions[0].settings.map(\.label), ["Rounds", "Colors"]); XCTAssertEqual(c.transitions[0].settings[1].kind, "colors"); XCTAssertTrue(c.transitions[1].settings.isEmpty)
    }

    func testShadow() {
        let edge: JSONValue = .object(["kind": .string("bands")])
        XCTAssertFalse(ShadowFields.usual(["type": .string("image"), "edge": edge])); XCTAssertTrue(ShadowFields.usual(["type": .string("image"), "edge": edge, "pieces": .object([:])]))
        XCTAssertFalse(ShadowFields.usual(["type": .string("video"), "edge": edge, "outline": .object(["mask": .string("form")])]))
        XCTAssertTrue(ShadowFields.usual(["type": .string("video"), "edge": edge, "outline": .object(["mask": .string("auto")])]))
    }
}
