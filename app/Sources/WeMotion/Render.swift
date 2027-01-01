import SwiftUI

// The finished video: what the gear beside Render sets, the render itself, and what an agent learns of it (Agent.swift, "render").

/// How the finished video is made. One setting for all projects; the bitrate follows the size of the picture.
struct RenderSettings: Codable, Equatable {
    var formats = ["mp4"]
    var quality = "normal"          // one of `qualities`, or "own": then `mbps` counts
    var mbps = 8.0
    var scale = 1.0

    /// Megabits a second for 1920×1080, the same table as in motion/export.py.
    static let qualities: [(key: String, name: String, mbps: Double)] = [("small", "Small", 3), ("normal", "Normal", 6), ("high", "High", 12), ("best", "Best", 24)]
    static let sizes: [(scale: Double, name: String)] = [(1, "Full"), (2.0 / 3, "⅔"), (0.5, "Half")]
    static let sound = 0.256
    static let about: [(key: String, name: String, text: String)] = [
        ("mp4", "MP4", "The finished video with its sound, for YouTube and everywhere else"),
        ("mov", "MOV", "For editing in CapCut or Final Cut: transparent, always without sound, very large"),
        ("webm", "WebM", "Transparent and small, without sound, for web pages and OBS"),
        ("png", "PNG", "Every frame as a picture, in a folder"),
    ]

    func rate(_ quality: String, _ s: SceneDoc) -> Double {
        guard let q = Self.qualities.first(where: { $0.key == quality }) else { return mbps }
        return max((q.mbps * s.width * s.height * scale * scale / (1920 * 1080) * (s.fps > 30 ? 1.5 : 1) * 10).rounded() / 10, 0.5)
    }
    func rate(_ s: SceneDoc) -> Double { rate(quality, s) }

    /// Bytes of one format, when that can be said before. An mp4 is as large as its bitrate says; a mov depends on the picture, this is what a full one takes (a quarter of a byte for a pixel).
    func bytes(_ format: String, _ s: SceneDoc, part: ClosedRange<Double>? = nil) -> Double? {
        let long = part.map { $0.upperBound - $0.lowerBound } ?? s.duration
        switch format {
        case "mp4": return (rate(s) + Self.sound) * long / 8 * 1e6
        case "mov": return s.width * s.height * scale * scale * s.fps * long / 4
        default: return nil
        }
    }
    static func size(_ bytes: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    func summary(_ s: SceneDoc, part: ClosedRange<Double>? = nil) -> String {
        if formats.isEmpty { return "no format" }
        return Self.about.filter { formats.contains($0.key) }.map { f in bytes(f.key, s, part: part).map { "\(f.name) about \(Self.size($0))" } ?? f.name }.joined(separator: ", ")
    }

    func arguments(_ s: SceneDoc) -> [String] { ["--mbps", String(rate(s))] + (scale == 1 ? [] : ["--scale", String(scale)]) }

    /// The settings of the person with what an agent wants otherwise.
    func asked(_ r: [String: Any], formats known: [String]) throws -> RenderSettings {
        var o = self
        if let f = r["formats"] as? [String] {
            guard !f.isEmpty, f.allSatisfy(known.contains) else { throw AgentError("Formats are " + known.joined(separator: ", ")) }
            o.formats = f
        }
        if let q = r["quality"] as? String {
            guard Self.qualities.contains(where: { $0.key == q }) else { throw AgentError("Quality is one of " + Self.qualities.map(\.key).joined(separator: ", ")) }
            o.quality = q
        }
        if let m = (r["mbps"] as? NSNumber)?.doubleValue {
            guard (0.5...200).contains(m) else { throw AgentError("mbps goes from 0.5 to 200") }
            o.quality = "own"; o.mbps = m
        }
        if let k = (r["scale"] as? NSNumber)?.doubleValue {
            guard (0.1...1).contains(k) else { throw AgentError("scale goes from 0.1 to 1, 1 is the size of the project") }
            o.scale = k
        }
        return o
    }

    static func kept() -> RenderSettings {
        UserDefaults.standard.data(forKey: "renderSettings").flatMap { try? JSONDecoder().decode(RenderSettings.self, from: $0) } ?? RenderSettings()
    }
    func keep() {
        if NSClassFromString("XCTestCase") != nil { return }      // a test never changes the ones of the person
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "renderSettings")
    }
}

/// The render that runs, or the last one since the app was started.
struct RenderRun {
    enum State: String { case running, done, failed, stopped }
    let project: String, by: String?, folder: URL, what: String, started = Date()      // by: the agent that asked for it
    var state = State.running, ended: Date?, files: [URL] = [], error: String?
    var goes: Bool { state == .running }
}

extension AppModel {
    var rendering: Bool { renderRun?.goes == true }
    var renderSummary: String { renderSettings.summary(project) }

    /// The button: starts it, or stops the one that runs.
    func render() {
        if rendering { stopRender(); return }
        do { try startRender(renderSettings) } catch { alert("Render didn't start", error.localizedDescription) }
    }

    func stopRender() { renderRun?.state = .stopped; renderJob?.cancel() }

    /// What an agent asks for. Nothing it makes takes the place of a file that is there, unless it says so.
    func agentRender(_ r: [String: Any]) throws {
        let s = try renderSettings.asked(r, formats: catalog.formats), number = { (k: String) in (r[k] as? NSNumber)?.doubleValue }
        var part: ClosedRange<Double>?, folder: URL?
        if number("start") != nil || number("end") != nil {
            let a = max(number("start") ?? 0, 0), b = min(number("end") ?? project.duration, project.duration)
            guard b - a >= 0.1 else { throw AgentError("The part has to lie in the project, 0 to \(fmt(project.duration)) s, and `end` after `start`") }
            part = a...b
        }
        if let f = r["folder"] as? String {
            let p = (f as NSString).expandingTildeInPath; var dir: ObjCBool = false
            guard p.hasPrefix("/"), FileManager.default.fileExists(atPath: p, isDirectory: &dir), dir.boolValue else { throw AgentError("There is no folder “\(f)”, it needs the full path of one that is there") }
            guard FileManager.default.isWritableFile(atPath: p) else { throw AgentError("WeMotion may not write into “\(f)”") }
            folder = URL(fileURLWithPath: p)
        }
        try startRender(s, name: r["name"] as? String, by: r["agent"] as? String ?? "Agent", into: folder, part: part, replaces: r["replace"] as? Bool ?? false)
    }

    /// The whole project, or a part of it, into `renderDir` or another folder. `name`: of the file, without it that of the project.
    /// `replaces`: a file with this name makes room once the new one is finished; else the new one gets a number. It is made beside and only then put there: a folder in the cloud never sees half a video.
    func startRender(_ s: RenderSettings, name: String? = nil, by agent: String? = nil, into folder: URL? = nil, part: ClosedRange<Double>? = nil, replaces: Bool = true) throws {
        guard renderJob == nil else { throw AgentError("A video is being rendered already") }
        let formats = catalog.formats.filter(s.formats.contains)
        guard !formats.isEmpty else { throw AgentError("No format is chosen, see the gear beside Render") }
        let name = name?.trimmingCharacters(in: .whitespaces) ?? sceneName
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { throw AgentError("“\(name)” cannot be the name of a file") }
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("wemotion-render"), file = dir.appendingPathComponent(name + ".json"), out = folder ?? renderDir, made = dir.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true); try fm.createDirectory(at: out, withIntermediateDirectories: true); try fm.createDirectory(at: made, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: JSONValue.object(project.json).any).write(to: file)
        let job = RenderJob()
        try job.start(root: root, sceneFile: file, base: assetBase ?? root, outDir: made, formats: formats, extraArgs: s.arguments(project) + (part.map { ["--range", String(format: "%.3f-%.3f", $0.lowerBound, $0.upperBound)] } ?? []),
                      onProgress: { [weak self] done, total in self?.renderProgress.time = Double(done) / Double(max(total, 1)) },
                      onFinish: { [weak self] ok, files, err in 
                          guard let self else { return }
                          do { self.rendered(ok, ok ? try Self.put(files.map { URL(fileURLWithPath: $0) }, into: out, replaces: replaces) : [], err) }
                          catch { self.rendered(false, [], "The video is finished but could not be put into \(out.path): \(error.localizedDescription) It lies in \(made.path)"); return }
                          try? fm.removeItem(at: made)
                      })
        renderJob = job; renderProgress.time = 0; renderMessage = nil; lastOutputs = []
        renderRun = RenderRun(project: sceneName, by: agent, folder: out, what: (part.map { "\(fmt($0.lowerBound))-\(fmt($0.upperBound)) s, " } ?? "") + s.summary(project, part: part))
    }

    /// Puts finished files into a folder. Those of one render keep one name: `Song 2.mp4`, `Song 2.mov`.
    static func put(_ files: [URL], into folder: URL, replaces: Bool) throws -> [URL] {
        let fm = FileManager.default
        func place(_ u: URL, _ n: Int) -> URL {
            let end = u.pathExtension, name = u.deletingPathExtension().lastPathComponent
            return folder.appendingPathComponent(name + (n > 1 ? " \(n)" : "") + (end.isEmpty ? "" : "." + end))
        }
        var n = 1; if !replaces { while files.contains(where: { fm.fileExists(atPath: place($0, n).path) }) { n += 1 } }
        return try files.map { u in
            let to = place(u, n)
            if replaces, fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: u) } else { try fm.moveItem(at: u, to: to) }
            return to
        }
    }

    private func rendered(_ ok: Bool, _ files: [URL], _ err: String) {
        renderJob = nil
        guard var run = renderRun else { return }
        run.ended = Date()
        if ok {
            run.state = .done; run.files = files; lastOutputs = run.files
            renderMessage = "Done: " + run.files.map { u in Self.bytes(u).map { "\(u.lastPathComponent), \(RenderSettings.size(Double($0)))" } ?? u.lastPathComponent }.joined(separator: ", ")
        } else if run.state == .stopped { renderMessage = "Render stopped" } else {
            run.state = .failed; run.error = err.isEmpty ? "The render ended unexpectedly" : String(err.suffix(2000)); renderMessage = "Render failed"
        }
        renderRun = run
        if run.state == .failed, run.by == nil { alert("Render failed", run.error ?? "") }      // an agent reads it itself
    }

    private static func bytes(_ u: URL) -> Int? {
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &folder), !folder.boolValue else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.intValue
    }

    var renderState: [String: Any] {
        guard let r = renderRun else { return ["state": "none"] }
        var o: [String: Any] = ["state": r.state.rawValue, "project": r.project, "what": r.what, "seconds": (r.ended ?? Date()).timeIntervalSince(r.started), "folder": r.folder.path]
        if let b = r.by { o["by"] = b }; if let e = r.error { o["error"] = e }
        if r.goes { o["progress"] = renderProgress.time }
        o["files"] = r.files.map { u in ["path": u.path, "bytes": Self.bytes(u) ?? 0] as [String: Any] }
        return o
    }
}

// MARK: - what is seen of it

/// The gear beside Render.
struct RenderGear: View {
    @EnvironmentObject var model: AppModel
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName: "gearshape") }
            .help("How the finished video is made: format, quality, size. Now: \(model.renderSummary)")
            .popover(isPresented: $open, arrowEdge: .top) { RenderOptions().environmentObject(model) }
    }
}

struct RenderOptions: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.renderSettings, p = model.project
        VStack(alignment: .leading, spacing: 14) {
            Text("Finished Video").font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(RenderSettings.about.filter { model.catalog.formats.contains($0.key) }, id: \.key) { f in
                    Toggle(isOn: on(f.key)) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(f.name)
                                if s.formats.contains(f.key), let b = s.bytes(f.key, p) { Text("about \(RenderSettings.size(b))").foregroundStyle(.secondary).monospacedDigit() }
                            }
                            Text(f.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if s.formats.contains("mp4") {
                Divider()
                Picker("MP4 quality", selection: quality) {
                    ForEach(RenderSettings.qualities, id: \.key) { q in Text("\(q.name), \(s.rate(q.key, p).formatted()) Mbit/s").tag(q.key) }
                    Text("Own Bitrate").tag("own")
                }
                if s.quality == "own" {
                    LabeledContent("Mbit/s") {
                        TextField("", value: Binding(get: { s.mbps }, set: { model.renderSettings.mbps = $0.clamped(0.5, 200) }), format: .number.precision(.fractionLength(0...1)))
                            .multilineTextAlignment(.trailing).frame(width: 70)
                    }
                }
            }
            Picker("Size", selection: $model.renderSettings.scale) {
                ForEach(RenderSettings.sizes, id: \.scale) { x in Text("\(x.name), \(pixels(p.width * x.scale))×\(pixels(p.height * x.scale))").tag(x.scale) }
            }
            if s.formats.contains("mov") {
                HStack(alignment: .firstTextBaseline, spacing: 6) { Warning(); Text("A MOV has no sound. Take MP4 for a video to publish.").font(.callout).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(16).frame(width: 360)
    }

    private func pixels(_ v: Double) -> String { let n = Int(v.rounded(.toNearestOrEven)); return String(n + n % 2) }
    private func on(_ f: String) -> Binding<Bool> {
        Binding(get: { model.renderSettings.formats.contains(f) }, set: { on in
            model.renderSettings.formats.removeAll { $0 == f }; if on { model.renderSettings.formats.append(f) }
        })
    }
    /// An own number begins with the one there was.
    private var quality: Binding<String> {
        Binding(get: { model.renderSettings.quality }, set: { q in
            var s = model.renderSettings; if q == "own", s.quality != "own" { s.mbps = s.rate(model.project) }
            s.quality = q; model.renderSettings = s
        })
    }
}

struct RenderBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Menu {
                if model.projectDir != nil {
                    Button("Project’s renders folder") { model.setUseProjectRenders(true) }
                }
                Button("Choose Folder…") { model.chooseOutputDir() }
                Divider()
                Button("Show in Finder") { model.revealOutputs() }
            } label: {
                Label(model.renderDir.lastPathComponent, systemImage: "folder")
            }
            .fixedSize()
            .help("Renders go to " + model.renderDir.path)
            Spacer()
            if let r = model.renderRun, r.goes {
                Text(r.by.map { "\($0) renders \(r.what)" } ?? r.what).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Timed(playhead: model.renderProgress) { ProgressView(value: $0) }.frame(width: 140)
            } else {
                Text(model.renderMessage ?? model.renderSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Button("Show in Finder") { model.revealOutputs() }
            RenderGear()
            Button(model.rendering ? "Stop" : "Render") { model.render() }
                .keyboardShortcut("r")
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
