import SwiftUI
import Foundation

// The door for agents (Claude, Codex...). The MCP server (motion/agent.py) talks to the open app here, so an agent works in the project a
// person has in front of them: every change is seen at once, is one step of undo, and says in words what was done.
//
// The door is a socket file that only this user can open; nothing listens on the network. One JSON line in, one out:
//   {"cmd": "state"}                                     what is open, what is selected, the revision
//   {"cmd": "project"}                                   the same and the whole project
//   {"cmd": "apply", "project": {...}, "revision": 12, "summary": "...", "agent": "Codex", "place": [2, 0]}
//        refused when the project has changed since that revision: the server reads it again and repeats its change
//   {"cmd": "undo"}                                      takes back the last step, only when an agent made it
//   {"cmd": "show", "slide": [2], "time": 2, "select": 0, "revision": 12}   {"cmd": "open", "name": "..."}   {"cmd": "create", "name", "width", "height"}
//   {"cmd": "render", "formats": ["mp4"], "quality": "normal", "mbps": 8, "scale": 0.5, "name": "...", "agent": "Codex"}   the finished video; what is left out is as
//        the person has set it. It answers at once; {"cmd": "render_state"} says how far it is and, at the end, which files; {"cmd": "render_stop"}
//   {"cmd": "engine", "do": "look", "args": {...}}       work on files, done by the app's engine: macOS lets the app into the folders, not every agent
// Places are numbers of layers, from the project down; the server finds them by name.

struct AgentError: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }

struct AgentChange: Identifiable, Equatable {
    let id = UUID()
    let agent: String, summary: String, project: String, at: Date
    var place: [Int] = []       // the layer it was about, as numbers from the project down; right until the next change
}

// MARK: - the socket

final class AgentDoor: @unchecked Sendable {
    static var path: String {
        ProcessInfo.processInfo.environment["WEMOTION_SOCKET"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/WeMotion/agent.sock").path
    }
    private let path: String
    private let answer: @MainActor ([String: Any]) async throws -> [String: Any]
    private var fd: Int32 = -1

    init(path: String = AgentDoor.path, answer: @escaping @MainActor ([String: Any]) async throws -> [String: Any]) { self.path = path; self.answer = answer }

    private static func address(_ path: String) -> sockaddr_un? {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString); guard bytes.count <= MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { p in bytes.withUnsafeBytes { p.copyMemory(from: $0) } }
        return a
    }
    private static func with<T>(_ a: sockaddr_un, _ f: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var a = a; return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    /// False when it cannot be opened, or when another copy of the app has it.
    @discardableResult func open() -> Bool {
        guard fd < 0, let a = Self.address(path) else { return false }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0); let taken = Self.with(a) { connect(probe, $0, $1) } == 0; Darwin.close(probe)
        if taken { return false }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var st = stat(); if lstat(path, &st) == 0 { guard st.st_mode & S_IFMT == S_IFSOCK else { return false }; unlink(path) }     // left by a copy that is gone
        let s = socket(AF_UNIX, SOCK_STREAM, 0); guard s >= 0 else { return false }
        let mask = umask(0o177); let ok = Self.with(a) { bind(s, $0, $1) } == 0; umask(mask)     // only for this user
        guard ok, listen(s, 8) == 0 else { Darwin.close(s); return false }
        fd = s
        Thread.detachNewThread { [weak self] in
            while true { let c = accept(s, nil, nil); if c < 0 { return }; guard let self else { Darwin.close(c); return }; Thread.detachNewThread { self.serve(c) } }
        }
        return true
    }

    func close() { guard fd >= 0 else { return }; shutdown(fd, SHUT_RDWR); Darwin.close(fd); fd = -1; unlink(path) }

    private func serve(_ c: Int32) {
        var on: Int32 = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let fh = FileHandle(fileDescriptor: c, closeOnDealloc: true), reader = LineReader(fh)
        while let line = reader.readLine() {
            var out: [String: Any] = ["ok": false, "error": "not a JSON line"]
            if let req = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] {
                let done = DispatchSemaphore(value: 0); let box = Box()
                Task { @MainActor in
                    do { box.value = try await self.answer(req); box.value["ok"] = true } catch { box.value = ["ok": false, "error": error.localizedDescription] }
                    done.signal()
                }
                done.wait(); out = box.value
            }
            guard var d = try? JSONSerialization.data(withJSONObject: out) else { return }
            d.append(0x0A); do { try fh.write(contentsOf: d) } catch { return }
        }
    }
    private final class Box: @unchecked Sendable { var value: [String: Any] = [:] }
}

// MARK: - what it can ask

extension AppModel {
    func openAgentDoor() {
        guard agentDoor == nil, UserDefaults.standard.object(forKey: "agents") as? Bool ?? true else { return }
        let d = AgentDoor { [weak self] r in
            guard let self else { throw AgentError("the app is closing") }
            return try await self.agentAnswer(r)
        }
        if d.open() { agentDoor = d }
    }
    var agentsAllowed: Bool {
        get { UserDefaults.standard.object(forKey: "agents") as? Bool ?? true }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "agents"); if newValue { openAgentDoor() } else { agentDoor?.close(); agentDoor = nil } }
    }

    func agentAnswer(_ r: [String: Any]) async throws -> [String: Any] {
        switch r["cmd"] as? String {
        case "state": return agentState
        case "project":
            guard screen == .editor, docOpen else { throw AgentError("No project is open in WeMotion") }
            return agentState.merging(["project": JSONValue.object(project.json).any]) { $1 }
        case "apply":
            try await agentMayEdit()
            guard let p = JSONValue(any: r["project"]).object else { throw AgentError("no project given") }
            guard r["revision"] as? Int == revision else { return ["changed": true] }     // a person was quicker
            let who = r["agent"] as? String ?? "Agent", what = r["summary"] as? String ?? "Changed the project"
            agentApply(SceneDoc(json: p), by: who, summary: what, place: r["place"] as? [Int] ?? [])
            return agentState
        case "engine":
            let does = ["scene", "check", "projects", "put", "reviews", "look", "add_files", "noted", "add_song", "catalog", "guide", "mouths", "bubble_spot", "words", "here", "quick_marks", "errors", "check_frames", "restyle", "templates", "use_template"]
            guard let what = r["do"] as? String, does.contains(what) else { throw AgentError("unknown work") }
            return try await agentEngine.call(["cmd": "agent", "do": what, "args": r["args"] ?? [:]])
        case "render":
            guard !openingProject, screen == .editor, docOpen else { throw AgentError("No project is open in WeMotion") }
            try startRender(try renderSettings.asked(r, formats: catalog.formats), name: r["name"] as? String, by: r["agent"] as? String ?? "Agent")
            return renderState
        case "render_state": return renderState
        case "render_stop":
            guard let run = renderRun, run.goes else { throw AgentError("Nothing is being rendered") }
            guard run.by != nil else { throw AgentError("The person started this render, only they stop it") }
            stopRender(); return renderState
        case "undo":
            try await agentMayEdit()
            guard let last = history.done.last else { throw AgentError("There is nothing to undo") }
            guard last.agent != nil else { throw AgentError("The last change was made by the person in the app, only they take it back") }
            undo(); return agentState
        case "show":
            try await agentMayEdit()
            guard r["revision"] as? Int == revision else { return ["changed": true] }
            try agentShow(r["slide"] as? [Int] ?? [], time: (r["time"] as? NSNumber)?.doubleValue, select: r["select"] as? Int)
            return agentState
        case "open":
            let name = r["name"] as? String ?? ""; refreshProjects()
            guard let p = projects.first(where: { $0.name == name }) else { throw AgentError("There is no project “\(name)”") }
            if projectDir?.standardizedFileURL != p.url.standardizedFileURL {
                try agentMayLeave(); openProject(p); try await agentWait { self.projectDir?.standardizedFileURL == p.url.standardizedFileURL }
            }
            return agentState
        case "create":
            try agentMayLeave()
            let name = (r["name"] as? String ?? "").trimmingCharacters(in: .whitespaces), old = projectDir
            let w = (r["width"] as? NSNumber)?.doubleValue ?? 1920, h = (r["height"] as? NSNumber)?.doubleValue ?? 1080
            guard !name.isEmpty, (16...8192).contains(w), (16...8192).contains(h) else { throw AgentError("A new project needs a name and a size") }
            createProject(name: name, kind: .blank, width: w, height: h)
            try await agentWait { self.projectDir != nil && self.projectDir != old && !self.isDirty && FileManager.default.fileExists(atPath: self.projectDir!.appendingPathComponent("scene.yaml").path) }
            return agentState
        default: throw AgentError("unknown command")
        }
    }

    var agentState: [String: Any] {
        var o: [String: Any] = ["revision": revision, "library": libraryDir.path, "open": screen == .editor && docOpen]
        guard screen == .editor, docOpen else { return o }
        o["name"] = sceneName; o["dir"] = projectDir?.path
        o["slide"] = agentPath; o["time"] = time; o["duration"] = scene.duration; o["mode"] = mode.rawValue
        o["selected"] = scene.layers.enumerated().filter { selected.contains($1.id) }.map { ["index": $0, "name": $1.title, "type": $1.type] as [String: Any] }
        if let r = previewRange { o["range"] = [r.lowerBound, r.upperBound] }
        o["quick_marks"] = project.json.quickNumbers.sorted()
        if let s = stuckHere { o["stopped"] = "\(clock(s.t)): \(s.text)" }
        o["can_undo"] = history.done.last?.agent != nil
        return o
    }
    /// The open slide, as the way of layers to it.
    private var agentPath: [[String: Any]] {
        trail.compactMap { o in o.doc.layers.firstIndex { $0.id == o.id }.map { ["index": $0, "name": o.doc.layers[$0].title] } }
    }

    /// Waits until nothing is being opened or dragged, so an agent never pulls a thing out of somebody's hand.
    private func agentMayEdit() async throws {
        for _ in 0..<400 where openingProject || waiting != nil || mouseDown() { try await Task.sleep(nanoseconds: 50_000_000) }
        guard !openingProject, waiting == nil, !mouseDown() else { throw AgentError("WeMotion is busy, try again in a moment") }
        guard screen == .editor, docOpen else { throw AgentError("No project is open in WeMotion") }
        guard NSApp?.modalWindow == nil else { throw AgentError("A dialog is open in WeMotion, the person has to close it first") }
    }
    private func agentMayLeave() throws {
        guard !openingProject else { throw AgentError("WeMotion is just opening a project, try again in a moment") }
        if screen == .editor, docOpen, projectDir == nil, isDirty { throw AgentError("A scene file with unsaved changes is open, the person has to save it first") }
        guard NSApp?.modalWindow == nil else { throw AgentError("A dialog is open in WeMotion, the person has to close it first") }
    }
    private func agentWait(_ ok: @escaping () -> Bool) async throws {
        for _ in 0..<600 { if ok(), !openingProject { return }; try await Task.sleep(nanoseconds: 50_000_000) }
        throw AgentError("WeMotion did not open it in 30 seconds")
    }

    /// Puts a changed project in place of the open one, as one step of undo. The open slide stays open while it is there.
    func agentApply(_ p: SceneDoc, by who: String, summary: String, place: [Int] = []) {
        let before = editState
        replaceProject(p)
        guard before.project != project else { return }
        recordAgent(before, who)
        let c = AgentChange(agent: who, summary: summary, project: sceneName, at: Date(), place: place)
        agentChanges.append(c); if agentChanges.count > 100 { agentChanges.removeFirst() }
        agentNews = c; agentUnseen += 1
        schedulePreview(); refreshSlideThumbs()
    }

    /// The caller records the step.
    func replaceProject(_ p: SceneDoc) {
        history.close()
        let was = trail, chosen = selected
        var doc = p.keepingIDs(of: was.first?.doc ?? scene), way: [Opened] = []
        for (k, o) in was.enumerated() {
            guard let l = doc.layers.first(where: { $0.id == o.id }), l.isSlide else { break }
            way.append(Opened(doc: doc, id: o.id))
            doc = doc.opened(l).keepingIDs(of: k + 1 < was.count ? was[k + 1].doc : scene)
        }
        if way.count == was.count { replaceOpen(doc, trail: way) } else { playing = false; if mode == .video { mode = .animate }; show(doc, trail: way) }
        if way.isEmpty { project = scene } else { var root = way[0].doc; if scene != doc { root = foldedUp() }; project = root }
        time = time.clamped(0, timelineLength)
        selected = chosen.intersection(scene.layers.map(\.id))
    }

    func agentShow(_ path: [Int], time t: Double?, select: Int?) throws {
        var doc = trail.first?.doc ?? scene     // the way is checked before anything moves
        for i in path {
            guard let l = doc.layers[safe: i], l.isSlide else { throw AgentError("There is no such slide") }
            doc = doc.opened(l)
        }
        if let select, doc.layers[safe: select] == nil { throw AgentError("There is no such layer") }
        let here = trail.compactMap { o in o.doc.layers.firstIndex { $0.id == o.id } }, same = zip(here, path).prefix { $0 == $1 }.count
        if here.count > same { closeSlides(to: same) }
        for i in path.dropFirst(same) { openSlide(scene.layers[i].id) }
        playing = false
        if let t { time = t.clamped(0, timelineLength) }
        if let select { selected = [scene.layers[select].id] }
    }
}

extension SceneDoc {
    /// The same layers keep their ids, so what is selected or open stays so: first those that did not change, then by name and kind.
    func keepingIDs(of old: SceneDoc) -> SceneDoc {
        var out = self, free = old.layers, left: [Int] = []
        for i in out.layers.indices {
            if let k = free.firstIndex(where: { $0.d == out.layers[i].d }) { out.layers[i].id = free.remove(at: k).id } else { left.append(i) }
        }
        var more: [Int] = []
        for i in left {
            if let k = free.firstIndex(where: { $0.type == out.layers[i].type && $0.title == out.layers[i].title }) { out.layers[i].id = free.remove(at: k).id } else { more.append(i) }
        }
        for i in more {     // renamed: the one that stood there
            if let o = old.layers[safe: i], o.type == out.layers[i].type, let k = free.firstIndex(where: { $0.id == o.id }) { out.layers[i].id = free.remove(at: k).id }
        }
        return out
    }
}

// MARK: - what is seen of it

/// Says what an agent has just changed. It goes after a few seconds in front of a person: while they are in another app (in the chat with
/// the agent, most likely) it waits for them.
struct AgentBanner: View {
    @EnvironmentObject var model: AppModel
    let change: AgentChange

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "ellipsis.bubble.fill").foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(change.agent).bold()): \(change.summary)").lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if model.agentUnseen > 1 { Text("and \(model.agentUnseen - 1) more before it, in the bubble menu above").font(.caption).foregroundStyle(.secondary) }
            }
            if model.history.done.last?.agent != nil {
                if !change.place.isEmpty, model.agentChanges.last == change {
                    Button("Show") { try? model.agentShow(Array(change.place.dropLast()), time: nil, select: change.place.last) }
                }
                Button("Undo") { model.undo(); gone() }
            }
            Button { gone() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.purple.opacity(0.6), lineWidth: 1.5))
        .shadow(color: .purple.opacity(0.25), radius: 8)
        .padding(.top, 10)
        .task(id: change.id) {
            var left = 24       // half seconds
            while left > 0 { try? await Task.sleep(nanoseconds: 500_000_000); if Task.isCancelled { return }; if NSApp.isActive { left -= 1 } }
            if model.agentNews == change { gone() }
        }
    }
    private func gone() { model.agentNews = nil; model.agentUnseen = 0 }
}

/// The latest changes agents made since the app was started, the newest first.
struct AgentLog: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Changed by Agents").font(.headline)
            ForEach(model.agentChanges.suffix(12).reversed()) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.summary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Text("\(c.agent), \(c.project), \(c.at.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16).frame(width: 380)
    }
}
