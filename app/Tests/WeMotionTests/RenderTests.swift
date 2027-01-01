import XCTest
@testable import WeMotion

@MainActor
final class RenderTests: XCTestCase {
    private func model(seconds: Double) throws -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank()
        s.props["width"] = .number(320); s.props["height"] = .number(180); s.props["fps"] = .number(24); s.props["duration"] = .number(seconds)
        s.layers = [Layer(d: ["type": .string("shape"), "size": .array([.number(90), .number(90)])])]
        m.loadDoc(s); m.screen = .editor; m.waiting = nil; m.renderSettings = RenderSettings()
        m.useProjectRenders = false; m.outputDir = FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID().uuidString)"); return m
    }
    private func end(_ m: AppModel) async throws { for _ in 0..<600 where m.renderJob != nil { try await Task.sleep(nanoseconds: 50_000_000) }; XCTAssertNil(m.renderJob) }

    func testTheSizeIsKnownBefore() {
        var s = SceneDoc.blank(); s.props["width"] = .number(1920); s.props["height"] = .number(1080); s.props["fps"] = .number(24); s.props["duration"] = .number(240)
        var r = RenderSettings(); XCTAssertEqual(r.formats, ["mp4"]); XCTAssertEqual(r.rate(s), 6)
        XCTAssertEqual(r.bytes("mp4", s)! / 1e6, 187.7, accuracy: 0.1); XCTAssertEqual(r.bytes("mov", s)! / 1e9, 3, accuracy: 0.1); XCTAssertNil(r.bytes("webm", s))
        r.scale = 0.5; XCTAssertEqual(r.rate(s), 1.5); r.quality = "own"; r.mbps = 10; XCTAssertEqual(r.rate(s), 10)
        XCTAssertEqual(r.arguments(s), ["--mbps", "10.0", "--scale", "0.5"])
    }

    func testAnAgentRendersAndGetsTheFile() async throws {
        let m = try model(seconds: 1); defer { try? FileManager.default.removeItem(at: m.outputDir) }
        XCTAssertEqual(try m.renderSettings.asked(["mbps": 9], formats: m.catalog.formats).rate(m.project), 9)
        for wrong in [["formats": ["avi"]], ["quality": "huge"], ["scale": 3], ["name": "../x"]] as [[String: Any]] {
            do { _ = try await m.agentAnswer(wrong.merging(["cmd": "render"]) { $1 }); XCTFail("\(wrong)") } catch {}
        }
        var r = try await m.agentAnswer(["cmd": "render", "agent": "Codex", "name": "My Song", "quality": "high"]); XCTAssertEqual(r["state"] as? String, "running"); XCTAssertEqual(r["by"] as? String, "Codex")
        do { _ = try await m.agentAnswer(["cmd": "render"]); XCTFail("two at once") } catch {}
        try await end(m); r = try await m.agentAnswer(["cmd": "render_state"]); XCTAssertEqual(r["state"] as? String, "done", "\(r)")
        let f = try XCTUnwrap((r["files"] as? [[String: Any]])?.first); XCTAssertEqual((f["path"] as! String as NSString).lastPathComponent, "My Song.mp4"); XCTAssertGreaterThan(f["bytes"] as! Int, 500)
        XCTAssertEqual(m.renderSettings, RenderSettings(), "what the person has set stays")
    }

    func testAnotherFolderAndNothingIsReplaced() async throws {
        let m = try model(seconds: 2), d = m.outputDir.appendingPathComponent("Song"); defer { try? FileManager.default.removeItem(at: m.outputDir) }
        do { _ = try await m.agentAnswer(["cmd": "render", "folder": d.path]); XCTFail("there is none") } catch {}
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); let old = d.appendingPathComponent("My Song.mp4"); try Data("old".utf8).write(to: old)
        func go(_ more: [String: Any]) async throws -> String {
            m.screen = .editor       // the app, just started, goes to its library by itself
            _ = try await m.agentAnswer(["cmd": "render", "name": "My Song", "folder": d.path].merging(more) { $1 }); try await end(m)
            return (((try await m.agentAnswer(["cmd": "render_state"]))["files"] as? [[String: Any]])?.first?["path"] as? String).map { ($0 as NSString).lastPathComponent } ?? "\(m.renderState)"
        }
        var got = try await go([:]); XCTAssertEqual(got, "My Song 2.mp4"); XCTAssertEqual(try Data(contentsOf: old), Data("old".utf8))
        got = try await go([:]); XCTAssertEqual(got, "My Song 3.mp4")
        got = try await go(["replace": true]); XCTAssertEqual(got, "My Song.mp4"); XCTAssertNotEqual(try Data(contentsOf: old), Data("old".utf8))
        got = try await go(["start": 0.5, "end": 1]); XCTAssertEqual(got, "My Song_0.5-1s.mp4")
        do { _ = try await m.agentAnswer(["cmd": "render", "start": 9]); XCTFail("outside") } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: d.path).count, 4)
    }

    func testStopped() async throws {
        let m = try model(seconds: 600); defer { try? FileManager.default.removeItem(at: m.outputDir) }
        try m.startRender(m.renderSettings); XCTAssertTrue(m.rendering)
        do { _ = try await m.agentAnswer(["cmd": "render_stop"]); XCTFail("it is the person's") } catch {}
        for _ in 0..<400 where m.renderProgress.time == 0 { try await Task.sleep(nanoseconds: 50_000_000) }
        m.render(); XCTAssertFalse(m.rendering); try await end(m)
        XCTAssertEqual(m.renderRun?.state, .stopped); XCTAssertEqual(m.renderMessage, "Render stopped"); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: m.outputDir.path), [])
    }
}
