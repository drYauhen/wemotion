import XCTest
@testable import WeMotion

final class ReviewTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func testNothingWrittenLeavesNoFile() throws {
        try Review().save(dir); XCTAssertFalse(FileManager.default.fileExists(atPath: Review.file(dir).path))
        var r = Review(); r.notes = [.init(text: "  ")]; try r.save(dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Review.file(dir).path))
    }

    func testThereAndBack() throws {
        var r = Review(); r.stars = 0; r.summary = "Girl walks"; r.notes = [.init(kind: .first, text: "Three panels", date: "2026-12-23", slide: ["Trio"], from: 1.5, to: 3)]
        try r.save(dir); let b = try XCTUnwrap(Review.load(dir))
        XCTAssertEqual(b.stars, 0); XCTAssertEqual(b.summary, r.summary); XCTAssertEqual(b.notes[0].slide, ["Trio"]); XCTAssertEqual(b.notes[0].kind, .first)
        XCTAssertEqual(b.notes[0].place, "Trio, 1.5s – 3s")
        try Review().save(dir); XCTAssertNil(Review.load(dir)?.stars)       // taken back
    }

    func testWrittenByAnAgent() throws {
        try Data(#"{"stars": 9, "notes": [{"text": "x", "kind": "odd"}, {"text": "y", "from": 2}]}"#.utf8).write(to: Review.file(dir))
        let r = try XCTUnwrap(Review.load(dir)); XCTAssertEqual(r.stars, 5); XCTAssertEqual(r.notes.map(\.text), ["x", "y"])
        try Data("{oops".utf8).write(to: Review.file(dir)); XCTAssertNil(Review.load(dir))
    }
}
