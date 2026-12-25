import XCTest
@testable import WeMotion

final class EdgeTests: XCTestCase {
    /// The list comes from the engine, a new edge needs nothing in the app.
    func testEdgesOfTheCatalog() throws {
        let param = { (k: String) -> JSONValue in .object(["key": .string(k), "default": .number(12), "min": .number(0), "max": .number(120), "label": .string("White rim, px"), "doc": .string("Paper")]) }
        let c = Catalog(json: ["edges": .array([.object(["name": .string("torn"), "title": .string("Torn paper"), "params": .array([param("rim"), param("rough")])]),
                                                .object(["name": .string("scissors"), "title": .string("Scissors"), "params": .array([param("rim"), param("snip")])])])])
        XCTAssertEqual(c.edges.map(\.title), ["Torn paper", "Scissors"])
        let p = try XCTUnwrap(c.edges[0].params.first); XCTAssertEqual(p.label, "White rim, px"); XCTAssertEqual(p.max, 120)
        // another edge keeps what both have, and the seed
        let old: JSONValue = .object(["kind": .string("torn"), "seed": .number(3), "params": .object(["rim": .number(5), "rough": .number(2)])])
        XCTAssertEqual(c.edges[1].put(on: old), .object(["kind": .string("scissors"), "seed": .number(3), "params": .object(["rim": .number(5)])]))
        XCTAssertEqual(c.edges[1].put(on: nil), .object(["kind": .string("scissors")]))
    }

    func testFramesOfTheLibrary() throws {
        let one = { (n: String, a: Bool) -> JSONValue in .object(["name": .string(n), "kind": .string("comic"), "archived": .bool(a), "views": .array([.object(["name": .string("thin"), "about": .string("quiet")])]), "roles": .object(["inactive": .string("thin"), "active": .string("thick")])]) }
        let all = Catalog(json: ["frames": .array([one("Ink", false), one("Old", true)])]).frames, ink = try XCTUnwrap(all.first)
        XCTAssertEqual(FrameInfo.shown(all, archived: false, used: nil).map(\.name), ["Ink"]); XCTAssertEqual(FrameInfo.shown(all, archived: true, used: nil).count, 2)
        XCTAssertEqual(FrameInfo.shown(all, archived: false, used: "Old").map(\.title), ["Ink", "Old (Archive)"])      // the one in use is always there
        XCTAssertEqual(ink.advice("next"), "thin"); XCTAssertEqual(ink.advice("active"), "thick"); XCTAssertNil(ink.advice("rest")); XCTAssertEqual(ink.views.map(\.about), ["quiet"])
        XCTAssertEqual(FrameInfo.edge(.string("Ink")), ["extends": .string("Ink")]); XCTAssertEqual(FrameInfo.edge(nil), [:])
        let torn = try XCTUnwrap(EdgeInfo(["name": .string("torn")]))
        XCTAssertEqual(torn.put(on: .object(["extends": .string("Ink"), "roles": .object([:]), "seed": .number(2)])), .object(["kind": .string("torn"), "seed": .number(2)]))
        XCTAssertFalse(ShadowFields.usual(["edge": .object(["kind": .string("none")])])); XCTAssertTrue(ShadowFields.usual(["edge": .string("Ink")]))
    }
}
