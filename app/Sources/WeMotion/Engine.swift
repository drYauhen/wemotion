import Foundation

/// Bridge to the Python engine (`python -m motion`). The app is only a shell:
/// previews and all scene operations run the same code as the CLI.
enum EngineError: LocalizedError {
    case noPython(String), dead, python(String), frame(String, key: String)      // frame: it could not be drawn, said in words (Troubles.swift)
    var errorDescription: String? {
        switch self {
        case .noPython(let p): return "Engine Python not found: \(p)\nCreate the environment: cd <wemotion folder> && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt"
        case .dead: return "The engine exited unexpectedly (see the console)"
        case .python(let e), .frame(let e, _): return e
        }
    }
}

enum EnginePaths {
    /// The wemotion folder (with motion/, scenes/, .venv). Defaults to the location of the app's sources.
    static var defaultRoot: URL {
        URL(fileURLWithPath: #filePath)            // app/Sources/WeMotion/Engine.swift
            .deletingLastPathComponent()           // WeMotion
            .deletingLastPathComponent()           // Sources
            .deletingLastPathComponent()           // app
            .deletingLastPathComponent()           // wemotion
    }

    static func python(_ root: URL) -> URL { root.appendingPathComponent(".venv/bin/python") }

    /// Apps launched from Finder get a minimal PATH; add Homebrew so ffmpeg is found.
    /// The user's look library (Looks/ in the project library); the engine finds looks there.
    static var looksDir: String?

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        if let d = looksDir { env["WEMOTION_LOOKS"] = d }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        env["PYTHONUNBUFFERED"] = "1"
        return env
    }
}

/// Long-lived `python -m motion --serve` process: one JSON line per request and per reply.
final class EngineServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "wemotion.engine")
    private var proc: Process?
    private var input: FileHandle?
    private var reader: LineReader?
    private var nextId = 0
    private let lock = NSLock()
    private var leaves: FileHandle?      // where to say that somebody waits, while a frame is drawn that gives way
    var root: URL
    /// Told of every call, so that the person sees that something goes on (Work.swift).
    let work: Work?

    init(root: URL, work: Work? = nil) { self.root = root; self.work = work }

    func restart() { queue.async { self.stopSync() } }
    func stop() { queue.sync { stopSync() } }

    private func stopSync() {
        proc?.terminate(); proc = nil; input = nil; reader = nil
    }

    private func startSync() throws {
        let py = EnginePaths.python(root)
        guard FileManager.default.isExecutableFile(atPath: py.path) else { throw EngineError.noPython(py.path) }
        let p = Process()
        p.executableURL = py
        p.arguments = ["-m", "motion", "--serve"]
        p.currentDirectoryURL = root
        p.environment = EnginePaths.environment
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe
        try p.run()
        proc = p; input = inPipe.fileHandleForWriting; reader = LineReader(outPipe.fileHandleForReading)
    }

    private func callSync(_ req: [String: Any]) throws -> [String: Any] {
        if proc?.isRunning != true { try startSync() }
        nextId += 1
        var r = req; r["id"] = nextId
        if let d = EnginePaths.looksDir { r["looks_dir"] = d }
        var data = try JSONSerialization.data(withJSONObject: r)
        data.append(0x0A)
        do { try input?.write(contentsOf: data) } catch { stopSync(); throw EngineError.dead }
        if req["gives_way"] as? Bool == true { lock.withLock { leaves = input } }
        defer { lock.withLock { leaves = nil } }
        guard let line = reader?.readLine() else { stopSync(); throw EngineError.dead }
        let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
        if let x = obj["trouble"] as? [String: String], let text = x["text"], let key = x["key"] { throw EngineError.frame(text, key: key) }
        if obj["ok"] as? Bool != true { throw EngineError.python(obj["error"] as? String ?? line) }
        return obj
    }

    /// The full frame that is drawn while nothing moves is left for what is asked now; it goes on later from where it was (motion/tools.py, `gives_way`).
    func hurry() {
        lock.withLock { try? leaves?.write(contentsOf: Data("{\"cmd\": \"hurry\"}\n".utf8)); leaves = nil }
    }

    func call(_ req: [String: Any], as kind: Work.Kind? = nil) async throws -> [String: Any] {
        var id: Int?
        if let work, let k = kind ?? Work.Kind(cmd: req["cmd"] as? String) { id = await work.begin(k) }
        hurry()
        let r: Result<[String: Any], Error> = await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: Result { try self.callSync(req) }) }
        }
        await work?.end(id)
        return try r.get()
    }
}

final class LineReader {
    private let fh: FileHandle
    private var buf = Data()
    init(_ fh: FileHandle) { self.fh = fh }

    func readLine() -> String? {
        while true {
            if let nl = buf.firstIndex(of: 0x0A) {
                let line = buf[buf.startIndex..<nl]
                buf.removeSubrange(buf.startIndex...nl)
                return String(decoding: line, as: UTF8.self)
            }
            let chunk = fh.availableData
            if chunk.isEmpty { return nil }
            buf.append(chunk)
        }
    }
}

/// Renders one scene to files with a separate CLI process (same as from the terminal).
final class RenderJob {
    let process = Process()
    private var outBuf = Data()
    private var errBuf = Data()
    private(set) var outputs: [String] = []

    /// onProgress(done, total) and onFinish(ok, outputs, stderr) are called on the main thread.
    func start(root: URL, sceneFile: URL, base: URL, outDir: URL, formats: [String], extraArgs: [String] = [],
               onProgress: @escaping (Int, Int) -> Void,
               onFinish: @escaping (Bool, [String], String) -> Void) throws {
        let py = EnginePaths.python(root)
        guard FileManager.default.isExecutableFile(atPath: py.path) else { throw EngineError.noPython(py.path) }
        process.executableURL = py
        process.arguments = ["-m", "motion", sceneFile.path, "-o", outDir.path, "-f", formats.joined(separator: ","), "--progress", "--base", base.path] + extraArgs
        process.currentDirectoryURL = root
        process.environment = EnginePaths.environment
        let out = Pipe(), err = Pipe()
        process.standardOutput = out; process.standardError = err

        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            guard let self else { return }
            let chunk = h.availableData
            if chunk.isEmpty { return }
            self.outBuf.append(chunk)
            while let nl = self.outBuf.firstIndex(of: 0x0A) {
                let line = String(decoding: self.outBuf[self.outBuf.startIndex..<nl], as: UTF8.self)
                self.outBuf.removeSubrange(self.outBuf.startIndex...nl)
                if line.hasPrefix("PROGRESS ") {
                    let p = line.split(separator: " ").compactMap { Int($0) }
                    if p.count == 2 { DispatchQueue.main.async { onProgress(p[0], p[1]) } }
                } else if line.hasPrefix("/") || line.contains("/") {
                    self.outputs.append(line)
                }
            }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            self?.errBuf.append(h.availableData)
        }
        process.terminationHandler = { [weak self] p in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let ok = p.terminationStatus == 0
            let outputs = self?.outputs ?? []
            let errText = String(decoding: self?.errBuf ?? Data(), as: UTF8.self)
            DispatchQueue.main.async { onFinish(ok, outputs, errText) }
        }
        try process.run()
    }

    func cancel() { if process.isRunning { process.terminate() } }
}
