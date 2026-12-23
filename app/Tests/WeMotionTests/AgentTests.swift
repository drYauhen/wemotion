import XCTest
@testable import WeMotion

@MainActor
final class AgentTests: XCTestCase {
    private func model() -> AppModel {
        let m = AppModel(); var s = SceneDoc.blank()
        s.layers = [.slide("A", duration: 4, layers: [Layer(d: ["type": .string("text"), "text": .string("Hi"), "size": .number(80)]), Layer(d: ["type": .string("shape")])]), .slide("B", duration: 4)]
        m.loadDoc(s); m.screen = .editor; m.mouseDown = { false }; m.joinsCommand = false; m.waiting = nil; return m
    }
    private func ask(_ m: AppModel, _ r: [String: Any]) async throws -> [String: Any] { try await m.agentAnswer(r) }

    func testAnAgentsChangeIsOneStepAndLeavesTheOpenSlideOpen() async throws {
        let m = model(), a = m.scene.layers[0].id; m.openSlide(a); m.waiting = nil
        let start = m.project, text = m.scene.layers[0].id; m.selected = [text]
        let got = try await ask(m, ["cmd": "project"])
        XCTAssertEqual((got["slide"] as? [[String: Any]])?.first?["name"] as? String, "A")
        var p = JSONValue(any: got["project"]).object!, ls = p["layers"]!.array!, l = ls[0].object!, inner = l["layers"]!.array!
        inner[0] = .object(["type": .string("text"), "text": .string("Hello"), "size": .number(120)]); inner.insert(.object(["type": .string("shape"), "size": .array([.number(9), .number(9)])]), at: 0)
        l["layers"] = .array(inner); ls[0] = .object(l); ls.append(.object(["type": .string("slide"), "name": .string("C")])); p["layers"] = .array(ls)
        let r = try await ask(m, ["cmd": "apply", "project": JSONValue.object(p).any, "revision": got["revision"]!, "summary": "Bigger", "agent": "Codex", "place": [0, 1]])
        XCTAssertNil(r["changed"]); XCTAssertEqual(m.trail.map(\.id), [a]); XCTAssertEqual(m.scene.layers.count, 3); XCTAssertEqual(m.scene.layers[1].title, "Hello")
        XCTAssertEqual(m.project.layers.map(\.title), ["A", "B", "C"]); XCTAssertEqual(m.agentNews?.summary, "Bigger")
        XCTAssertEqual(m.history.done.count, 1); XCTAssertEqual(m.history.done.last?.agent, "Codex")
        m.scene.layers[1].d["size"] = .number(130)        // a person goes on: a step of its own, and no longer the agent's to take back
        XCTAssertEqual(m.history.done.count, 2)
        do { _ = try await ask(m, ["cmd": "undo"]); XCTFail() } catch {}
        m.undo(); _ = try await ask(m, ["cmd": "undo"])
        XCTAssertEqual(m.project, start); XCTAssertEqual(m.scene.layers[0].id, text)
    }

    func testAnOldRevisionIsRefused() async throws {
        let m = model(), got = try await ask(m, ["cmd": "project"])
        m.scene.layers[0].d["name"] = .string("Mine"); let now = m.project
        let r = try await ask(m, ["cmd": "apply", "project": got["project"]!, "revision": got["revision"]!, "summary": "x"])
        XCTAssertEqual(r["changed"] as? Bool, true); XCTAssertEqual(m.project, now)
    }

    func testTheOpenSlideIsTakenAway() async throws {
        let m = model(); m.openSlide(m.scene.layers[1].id); m.waiting = nil
        var p = m.project; p.layers.remove(at: 1)
        m.agentApply(p, by: "A", summary: "Removed B")
        XCTAssertTrue(m.trail.isEmpty); XCTAssertEqual(m.scene.layers.map(\.title), ["A"]); XCTAssertEqual(m.project.layers.count, 1)
        m.undo(); XCTAssertEqual(m.pathNames.last, "B")
    }

    func testIDsStay() {
        let t = { (s: String) in Layer(d: ["type": .string("text"), "text": .string(s)]) }
        let old = SceneDoc(props: [:], layers: [t("a"), t("b"), t("b"), t("c")])
        let new = SceneDoc(props: [:], layers: [t("c"), t("b"), t("b"), t("renamed")]).keepingIDs(of: old)
        XCTAssertEqual(new.layers[0].id, old.layers[3].id); XCTAssertEqual(new.layers[1].id, old.layers[1].id); XCTAssertEqual(new.layers[2].id, old.layers[2].id)
        XCTAssertEqual(Set(new.layers.map(\.id)).count, 4)
    }

    func testShow() async throws {
        let m = model(); let r = m.revision
        _ = try await ask(m, ["cmd": "show", "slide": [0], "select": 1, "time": 1, "revision": r])
        XCTAssertEqual(m.pathNames.last, "A"); XCTAssertEqual(m.selected, [m.scene.layers[1].id]); XCTAssertEqual(m.time, 1); XCTAssertFalse(m.canUndo)
        m.waiting = nil
        do { _ = try await ask(m, ["cmd": "show", "slide": [7], "revision": r]); XCTFail() } catch {}
        XCTAssertEqual(m.pathNames.last, "A")
    }

    func testTheDoor() async throws {
        let path = NSTemporaryDirectory() + "wm-\(UUID().uuidString.prefix(6)).sock"
        let d = AgentDoor(path: path) { r in ["got": r["x"] ?? 0] }
        XCTAssertTrue(d.open()); XCTAssertFalse(AgentDoor(path: path) { _ in [:] }.open())      // somebody has it
        let rights = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int; XCTAssertEqual(rights, 0o600)
        let out = await Task.detached { () -> String in
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/nc"); p.arguments = ["-U", path]
            let i = Pipe(), o = Pipe(); p.standardInput = i; p.standardOutput = o; try? p.run()
            i.fileHandleForWriting.write(Data("{\"x\": 5}\n".utf8)); let line = LineReader(o.fileHandleForReading).readLine(); p.terminate(); return line ?? ""
        }.value
        let j = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any]
        XCTAssertEqual(j?["got"] as? Int, 5); XCTAssertEqual(j?["ok"] as? Bool, true)
        d.close(); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
}
