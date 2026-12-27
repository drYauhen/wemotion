import XCTest
@testable import WeMotion

final class FillingTests: XCTestCase {
    func testWords() {
        let t = "blossom #F48FB1 #FFF6EC 70%, rubber duck 2 30%", f = Filling.parse(t)
        XCTAssertEqual(f, [Filling(name: "blossom", colors: ["#F48FB1", "#FFF6EC"], part: 70), Filling(name: "rubber duck 2", part: 30)])
        XCTAssertEqual(Filling.text(f), t); XCTAssertEqual(Filling.parse(" , "), [])
        XCTAssertEqual(Filling.parts(Filling.parse("star, circle, heart 50%")), [25, 25, 50])
    }

    func testChoice() {
        var f = Filling.parse("star 70%, circle 30%")
        f = Filling.toggle(f, "heart"); XCTAssertEqual(Filling.text(f), "star, circle, heart")
        f = Filling.share(f, 0, 50); XCTAssertEqual(Filling.text(f), "star 50%, circle 25%, heart 25%")
        f = Filling.toggle(Filling.toggle(f, "star"), "heart"); XCTAssertEqual(Filling.text(f), "circle"); XCTAssertEqual(Filling.toggle(f, "circle"), f, "one always stays")
    }
}
