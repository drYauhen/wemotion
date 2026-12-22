import XCTest
@testable import WeMotion

final class ScrollTests: XCTestCase {
    func testSectionAndLine() {
        var d: Dict = ["type": .string("lyrics"), "sections": .object(["chorus": .object(["exit": .string("soar")])]),
                       "lines": .object(["L7": .object(["y": .number(500)])])]
        let before = d
        XCTAssertEqual(LineStyle.section(d, "chorus"), "off"); XCTAssertNil(LineStyle.line(d, "L7"))
        LineStyle.setSection(&d, "chorus", "auto"); LineStyle.setLine(&d, "L7", "off"); LineStyle.setLine(&d, "L8", "jump")
        XCTAssertEqual(LineStyle.section(d, "chorus"), "auto")
        XCTAssertEqual(LineStyle.line(d, "L7"), "off"); XCTAssertEqual(LineStyle.line(d, "L8"), "jump")
        XCTAssertEqual(d["sections"]?.object?["chorus"]?.object?["exit"], .string("soar"))
        LineStyle.setSection(&d, "chorus", "off"); LineStyle.setLine(&d, "L7", nil); LineStyle.setLine(&d, "L8", nil)
        XCTAssertEqual(d, before)     // back to plates leaves nothing behind
    }

    func testYamlSpellings() {
        XCTAssertEqual(LineStyle.tag(.bool(false)), "off"); XCTAssertEqual(LineStyle.tag(.bool(true)), "auto")
        XCTAssertEqual(LineStyle.tag(.string("steady")), "steady"); XCTAssertEqual(LineStyle.tag(nil), "off")
    }
}
