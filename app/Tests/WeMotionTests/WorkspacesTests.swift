import XCTest
@testable import WeMotion

final class WorkspacesTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func testAProjectIsInOneWorkspace() throws {
        var w = Workspaces(); w.put("Plop", in: "Tests"); w.put("Song", in: "Tests"); w.put("Plop", in: "Songs")
        XCTAssertEqual(w.holding("Plop"), "Songs"); XCTAssertEqual(w.workspaces.map(\.projects), [["Song"], ["Plop"]])
        w.rename(project: "Song", to: "Song 2"); XCTAssertEqual(w.holding("Song 2"), "Tests"); XCTAssertNil(w.holding("Song"))
        w.rename(project: "Loose", to: "Loose 2"); XCTAssertNil(w.holding("Loose 2"))
        try w.save(dir); XCTAssertEqual(Workspaces.load(dir), w)
        w.put("Plop", in: nil); XCTAssertNil(w.holding("Plop")); XCTAssertTrue(w.has("songs"))
    }

    func testABrokenFileIsNotTakenForEmpty() throws {
        XCTAssertEqual(Workspaces.load(dir), Workspaces())
        try Data(#"{"workspaces": [{"name": "Tests"}]}"#.utf8).write(to: Workspaces.file(dir)); XCTAssertEqual(Workspaces.load(dir)?.workspaces.map(\.name), ["Tests"])
        try Data("{oops".utf8).write(to: Workspaces.file(dir)); XCTAssertNil(Workspaces.load(dir))
    }

    func testOnlyProjectsAreTaken() {
        XCTAssertEqual(ProjectDrag.name(ProjectDrag.text("A: b")), "A: b"); XCTAssertNil(ProjectDrag.name("some text"))
    }
}
