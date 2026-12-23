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
}
