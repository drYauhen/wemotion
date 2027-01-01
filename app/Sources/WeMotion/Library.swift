import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Projects library, CapCut-style.
//
// Storage: one library folder (default ~/Documents/WeMotion Projects). Each project is a folder:
//   My Clip/
//     scene.yaml     the scene; asset paths are relative to this folder
//     thumb.png      thumbnail for the library grid (written on every save)
//     assets/        images dropped into the project are copied here, so nothing breaks if originals move
//     renders/       default render output
//     links.json     what the files are (Drive ID, hash), to find them after a rename (motion/links.py)
//     review.json    stars and notes (Review.swift), only when there are any
// workspaces.json beside them says which project is in which workspace (Workspaces.swift).
// A missing asset renders as a red placeholder instead of failing the scene.

struct ProjectInfo: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let modified: Date
    let thumb: NSImage?
    var thumbDate: Date?
    var review = Review()
    var name: String { url.lastPathComponent }
    var sceneURL: URL { url.appendingPathComponent("scene.yaml") }

    static func == (a: ProjectInfo, b: ProjectInfo) -> Bool { a.url == b.url && a.modified == b.modified && a.thumbDate == b.thumbDate && a.review == b.review }
}

enum ProjectKind: String, CaseIterable, Identifiable {
    case image, text, blank, vector
    var id: String { rawValue }
    var title: String {
        switch self {
        case .image: return "Image"
        case .text: return "Text"
        case .blank: return "Blank"
        case .vector: return "Vector"
        }
    }
    var subtitle: String {
        switch self {
        case .image: return "Animate a picture: cut it out, tear it, let its poses jump on the beat"
        case .text: return "Kinetic type from a font"
        case .blank: return "Empty canvas, mix any layers"
        case .vector: return "SVG artwork — coming later"
        }
    }
    var icon: String {
        switch self {
        case .image: return "photo"
        case .text: return "textformat"
        case .blank: return "square.dashed"
        case .vector: return "scribble.variable"
        }
    }
    var available: Bool { self != .vector }
}

let canvasSizes: [(name: String, w: Double, h: Double)] = [
    ("1920×1080 · Landscape", 1920, 1080),
    ("1080×1920 · Vertical (Reels, Shorts, TikTok)", 1080, 1920),
    ("1080×1080 · Square", 1080, 1080),
    ("3840×2160 · 4K", 3840, 2160),
]

// MARK: - Model: library operations

extension AppModel {
    private var fm: FileManager { .default }

    func prepareLibrary() async {
        try? fm.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        refreshProjects()
        if projects.isEmpty && !UserDefaults.standard.bool(forKey: "samplesImported") {
            await importSamples()
            UserDefaults.standard.set(true, forKey: "samplesImported")
            refreshProjects()
        }
        screen = .library
    }

    func refreshProjects() {
        let dirs = (try? fm.contentsOfDirectory(at: libraryDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        projects = dirs.compactMap { d -> ProjectInfo? in
            let scene = d.appendingPathComponent("scene.yaml")
            guard let attrs = try? fm.attributesOfItem(atPath: scene.path) else { return nil }
            let thumbURL = d.appendingPathComponent("thumb.png")
            let thumb = (try? Data(contentsOf: thumbURL)).flatMap { NSImage(data: $0) }
            return ProjectInfo(url: d, modified: attrs[.modificationDate] as? Date ?? .distantPast, thumb: thumb,
                               thumbDate: (try? fm.attributesOfItem(atPath: thumbURL.path))?[.modificationDate] as? Date,
                               review: Review.load(d) ?? Review())
        }
        .sorted { $0.modified > $1.modified }
        workspaces = Workspaces.load(libraryDir) ?? Workspaces()
        if let w = openWorkspace, !workspaces.workspaces.contains(where: { $0.name == w }) { openWorkspace = nil }
    }

    func refreshStars(of dir: URL) {
        if let i = projects.firstIndex(where: { $0.url.standardizedFileURL == dir.standardizedFileURL }) { projects[i].review = Review.load(dir) ?? Review() }
    }

    func chooseLibraryDir() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.directoryURL = libraryDir
        p.message = "Folder that holds your WeMotion projects"
        guard p.runModal() == .OK, let u = p.url else { return }
        libraryDir = u
        UserDefaults.standard.set(u.path, forKey: "libraryDir")
        refreshProjects()
    }

    // MARK: open / close / save

    func openProject(_ p: ProjectInfo) {
        guard !openingProject else { return }   // a second click while it opens
        openingProject = true; inTemplates = isTemplate(p.url)      // where one comes back to
        waiting = "Opening “\(p.name)”"
        Task {
            defer { openingProject = false }
            await leaveProject()
            waiting = "Opening “\(p.name)”"
            do {
                let r = try await server.call(["cmd": "load", "path": p.sceneURL.path])
                time = 0
                loadDoc(SceneDoc(json: JSONValue(any: r["scene"]).object ?? [:]), dir: p.url, file: p.sceneURL)
                restoreRange(of: p.url)
                time = scene.layers.contains(where: \.isSlide) ? 0 : thumbTime(scene)
                refreshSlideThumbs()
                lastOutputs = []; renderMessage = (r["found"] as? [String]).flatMap { $0.isEmpty ? nil : $0.joined(separator: " · ") }   // renamed or moved files
                film = Films.load(p.url)
                screen = .editor
                schedulePreview()
                if isTemplate(p.url), let l = scene.layers.first(where: \.isSlide) { openSlide(l.id) }      // what is beside its slide is not in the template
            } catch {
                waiting = nil
                refreshProjects(); screen = .library
                alert("Couldn't open “\(p.name)”", error.localizedDescription)
            }
        }
    }

    /// Back to the projects grid. Projects save themselves; a loose scene file asks first.
    func showLibrary() {
        guard confirmDiscard() else { return }
        playing = false
        Task {
            await leaveProject()
            fileURL = nil; waiting = nil
            refreshProjects()
            screen = .library
        }
    }

    /// Saves and closes the open project, if any.
    func leaveProject() async {
        guard let dir = projectDir else { return }
        if trail.isEmpty { savedRanges[dir] = previewRange }
        cancelVideo()
        autosaveTask?.cancel()
        if isDirty { await saveProject(waitForThumbnail: false) }
        unloadDoc()
    }

    /// Brings back the preview range this project had when it was closed, if it still fits the timeline in front.
    private func restoreRange(of dir: URL) {
        guard let r = savedRanges[dir], r.upperBound <= timelineLength + 0.001 else { return }
        previewRange = r
    }

    /// Called on every scene edit: projects autosave shortly after the last change.
    func sceneChanged() {
        syncMarkPictures()
        guard projectDir != nil, isDirty else { return }
        autosaveTask?.cancel()
        autosaveTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { await saveProject() }
        }
    }

    /// Closing does not wait for the thumbnail: the library shows it when it is ready.
    func saveProject(waitForThumbnail: Bool = true) async {
        guard let dir = projectDir else { return }
        let snapshot = project
        do {
            _ = try await server.call(["cmd": "save_yaml", "scene": JSONValue.object(snapshot.json).any,
                                       "path": dir.appendingPathComponent("scene.yaml").path])
            setSaved(snapshot)
            sceneChanged()      // changed while it was being written, an undo back to the last saved state too
            if waitForThumbnail { await writeThumbnail(snapshot, in: dir) }
            else { Task { await writeThumbnail(snapshot, in: dir); if screen == .library { refreshProjects() } } }
        } catch {
            renderMessage = "Autosave failed: \(error.localizedDescription)"
        }
    }

    /// A moment when as much as possible is on screen, past its intro and before its exit, not far from the later middle.
    func thumbTime(_ s: SceneDoc) -> Double {
        let sp = s.pieces.filter { s.layers[$0.key].isPicture && !s.layers[$0.key].has(.off) }.map(\.value), best = s.duration * 0.6
        func there(_ t: Double) -> Int { sp.filter { let edge = min(0.6, ($0.upperBound - $0.lowerBound) / 2.5); return $0.lowerBound + ($0.lowerBound > 0 ? edge : 0) <= t && t <= $0.upperBound - ($0.upperBound < s.duration ? edge : 0) }.count }
        return ([best] + sp.map { ($0.lowerBound + min($0.upperBound, s.duration)) / 2 }).filter { $0 <= s.duration }
            .map { (t: $0, n: there($0)) }.max { ($0.n, -abs($0.t - best)) < ($1.n, -abs($1.t - best)) }?.t ?? 0
    }

    /// Project thumbnail: the first slide at a moment when its layers are on screen.
    func writeThumbnail(_ p: SceneDoc, in dir: URL) async {
        if isTemplate(dir), p.hasEmptyPlace { return }      // the picture of a template shows it filled
        var t = thumbTime(p)
        if let i = p.layers.firstIndex(where: \.isSlide), p.layers.allSatisfy({ $0.isSlide || !$0.isPicture }) {
            t = (p.starts[i] ?? 0) + max(thumbTime(p.opened(p.layers[i])) - p.layers[i].slideFrom, 0)
        }
        await writeStill(p.json, t: t, to: dir.appendingPathComponent("thumb.png"),
                         width: 640, base: dir, bg: p.props["preview_bg"]?.string)
    }

    func writeStill(_ json: Dict, t: Double, to url: URL, width: Int, base: URL, bg: String?) async {
        _ = try? await helper.call(["cmd": "still", "scene": JSONValue.object(json).any, "t": t,
                                    "path": url.path, "max_width": width,
                                    "base": base.path, "bg": bg ?? "#2B2F3A"])
    }

    // MARK: create

    func uniqueProjectURL(_ name: String) -> URL {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        let baseName = clean.isEmpty ? "Untitled" : clean
        var url = libraryDir.appendingPathComponent(baseName)
        var n = 2
        while fm.fileExists(atPath: url.path) { url = libraryDir.appendingPathComponent("\(baseName) \(n)"); n += 1 }
        return url
    }

    func nextUntitledName() -> String {
        var n = 1
        while fm.fileExists(atPath: libraryDir.appendingPathComponent("Untitled \(n)").path) { n += 1 }
        return "Untitled \(n)"
    }

    func createProject(name: String, kind: ProjectKind, width: Double, height: Double, images: [URL] = [], workspace: String? = nil) {
        Task {
            await leaveProject()
            let dir = uniqueProjectURL(name)
            do {
                try fm.createDirectory(at: dir.appendingPathComponent("assets"), withIntermediateDirectories: true)
                if let workspace { move(dir.lastPathComponent, to: workspace) }
                loadDoc(.new(width: width, height: height), dir: dir, file: dir.appendingPathComponent("scene.yaml"))
                time = 0; lastOutputs = []; renderMessage = nil
                screen = .editor
                switch kind {
                case .text: addText()
                case .image: if images.isEmpty { chooseImages() } else { addImages(images) }
                default: break
                }
                await saveProject()
                schedulePreview()
            } catch {
                alert("Couldn't create the project", error.localizedDescription)
            }
        }
    }

    // MARK: assets

    /// Copies a file into the open project's assets/ and returns its path relative to the project.
    func copyAsset(_ u: URL) throws -> String {
        guard let dir = projectDir else { return u.path }
        let p = u.standardizedFileURL.path, root = dir.standardizedFileURL.path + "/"
        if p.hasPrefix(root) { return String(p.dropFirst(root.count)) }
        let assets = dir.appendingPathComponent("assets")
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        let stem = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        var dest = assets.appendingPathComponent(u.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: dest.path) { dest = assets.appendingPathComponent("\(stem)-\(n)" + (ext.isEmpty ? "" : ".\(ext)")); n += 1 }
        try fm.copyItem(at: u, to: dest)
        return "assets/" + dest.lastPathComponent
    }

    /// Absolute location of an asset path from the scene.
    func resolveAsset(_ src: String) -> URL {
        if src.hasPrefix("/") { return URL(fileURLWithPath: src) }
        if let b = assetBase, fm.fileExists(atPath: b.appendingPathComponent(src).path) { return b.appendingPathComponent(src) }
        return root.appendingPathComponent(src)
    }

    // MARK: import

    /// Makes a project from a loose scene file, copying the images it uses into the project.
    @discardableResult
    func importScene(_ file: URL, open: Bool = true) async -> ProjectInfo? {
        do {
            let r = try await server.call(["cmd": "load", "path": file.path])
            var s = SceneDoc(json: JSONValue(any: r["scene"]).object ?? [:])
            let dir = uniqueProjectURL(file.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ").capitalized)
            let assets = dir.appendingPathComponent("assets")
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            func take(_ d: Dict) throws -> Dict {   // the slides inside too
                var d = d
                if let ls = d["layers"]?.array { d["layers"] = .array(try ls.map { .object(try take($0.object ?? [:])) }) }
                if let p = Layer(d: d).pageFolder {
                    let from = p.hasPrefix("/") ? URL(fileURLWithPath: p) : file.deletingLastPathComponent().appendingPathComponent(p), dest = assets.appendingPathComponent(from.lastPathComponent)
                    guard fm.fileExists(atPath: from.path) else { return d }
                    if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: from, to: dest) }
                    var o = d["page"]?.object ?? [:]; o["folder"] = .string("assets/" + dest.lastPathComponent); d["page"] = .object(o); return d
                }
                guard let src = d["src"]?.string else { return d }
                let candidates = src.hasPrefix("/") ? [URL(fileURLWithPath: src)]
                    : [file.deletingLastPathComponent().appendingPathComponent(src), root.appendingPathComponent(src)]
                guard let found = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else { return d }
                let dest = assets.appendingPathComponent(found.lastPathComponent)
                if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: found, to: dest) }
                d["src"] = .string("assets/" + dest.lastPathComponent)
                return d
            }
            for i in s.layers.indices { s.layers[i].d = try take(s.layers[i].d) }
            s.sharedSlides = try s.sharedSlides.mapValues { .object(try take($0.object ?? [:])) }
            _ = try await server.call(["cmd": "save_yaml", "scene": JSONValue.object(s.json).any,
                                       "path": dir.appendingPathComponent("scene.yaml").path])
            await writeThumbnail(s, in: dir)
            if let w = inWorkspace { move(dir.lastPathComponent, to: w) }
            refreshProjects()
            let info = projects.first { $0.url.standardizedFileURL == dir.standardizedFileURL }
            if open, let info { openProject(info) }
            return info
        } catch {
            alert("Couldn't import \(file.lastPathComponent)", error.localizedDescription)
            return nil
        }
    }

    func importSceneFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = ["yaml", "yml", "json"].compactMap { UTType(filenameExtension: $0) }
        p.directoryURL = root.appendingPathComponent("scenes")
        p.message = "Choose a scene file to turn into a project"
        guard p.runModal() == .OK, let u = p.url else { return }
        Task { await importScene(u) }
    }

    /// First launch: the repo's demo scenes become sample projects.
    func importSamples() async {
        let dir = root.appendingPathComponent("scenes")
        let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["yaml", "yml"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for f in files { await importScene(f, open: false) }
    }

    // MARK: manage

    /// A small window with one field; nil when cancelled or left empty.
    func askName(_ title: String, _ button: String, _ now: String = "") -> String? {
        let a = NSAlert()
        a.messageText = title
        let field = NSTextField(string: now)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = field
        a.addButton(withTitle: button); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    func renameProject(_ p: ProjectInfo) {
        guard let name = askName("Rename Project", "Rename", p.name), name != p.name else { return }
        let dest = uniqueProjectURL(name)
        do {
            try fm.moveItem(at: p.url, to: dest)
            if workspaces.holding(p.name) != nil { changeWorkspaces { $0.rename(project: p.name, to: dest.lastPathComponent) } }
        } catch { alert("Couldn't rename", error.localizedDescription) }
        refreshProjects()
    }

    func duplicateProject(_ p: ProjectInfo) {
        let dest = uniqueProjectURL(p.name + " copy")
        do {
            try fm.copyItem(at: p.url, to: dest)
            try? fm.removeItem(at: Review.file(dest))   // stars and notes belong to the finished work, a copy begins without them
            if let w = workspaces.holding(p.name) { move(dest.lastPathComponent, to: w) }
        } catch { alert("Couldn't duplicate", error.localizedDescription) }
        refreshProjects()
    }

    func trashProject(_ p: ProjectInfo) {
        do {
            try fm.trashItem(at: p.url, resultingItemURL: nil)
            if workspaces.holding(p.name) != nil { move(p.name, to: nil) }
        } catch { alert("Couldn't move to Trash", error.localizedDescription) }
        refreshProjects()
    }

    func revealProject(_ p: ProjectInfo) { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
}

// MARK: - Views

struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var dropping = false

    private var filtered: [ProjectInfo] {
        if !search.isEmpty { return model.projects.filter { $0.name.localizedCaseInsensitiveContains(search) } }     // in every workspace
        return model.showWorkspaces ? model.projects.filter { model.workspaces.holding($0.name) == model.openWorkspace } : model.projects
    }
    private var folders: [Workspaces.One] { model.showWorkspaces && model.openWorkspace == nil && search.isEmpty ? model.workspaces.workspaces : [] }

    var body: some View {
        Group { if model.inTemplates { TemplatesPlace(search: search) } else { grid } }
        .background(Color(nsColor: .windowBackgroundColor))
        .searchable(text: $search, placement: .toolbar, prompt: model.inTemplates ? "Search templates" : "Search projects")
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $model.inTemplates) { Label("Templates", systemImage: "square.on.square.dashed").labelStyle(.titleAndIcon) }
                    .help(model.inTemplates ? "Back to the projects" : "Pieces to use again: look at them, change them, throw them away")
                if !model.inTemplates { projectButtons }
            }
        }
        .onChange(of: model.inTemplates) { search = "" }
        .onAppear { model.refreshProjects() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshProjects() }  // an agent may have made some
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let w = model.inWorkspace, search.isEmpty { WorkspaceBar(name: w) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 20)], alignment: .leading, spacing: 24) {
                    NewProjectTile()
                    ForEach(folders) { w in WorkspaceTile(name: w.name, projects: model.projects.filter { w.projects.contains($0.name) }) }
                    ForEach(filtered) { p in ProjectCard(project: p, workspace: model.showWorkspaces && !search.isEmpty ? model.workspaces.holding(p.name) : nil) }
                }
            }
            .padding(24)
        }
        .imageDrop(isTargeted: $dropping) { imgs in
            // dropping images on the grid starts an Image project with them
            guard let first = imgs.first else { return }
            model.createProject(name: first.deletingPathExtension().lastPathComponent, kind: .image,
                                width: 1920, height: 1080, images: imgs, workspace: model.inWorkspace)
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 3).padding(8)
                    .overlay(Text("Drop images to start a new project").font(.title3.bold()).foregroundStyle(Color.accentColor))
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var projectButtons: some View {
        Button { model.showNewProject = true } label: { Label("New Project", systemImage: "plus") }
        Toggle(isOn: $model.showWorkspaces) { Label("Workspaces", systemImage: "folder") }
            .help(model.showWorkspaces ? "Show all projects in one list, without workspaces" : "Show the projects in their workspaces")
        Menu {
            Button("New Workspace…") { model.newWorkspace() }
            Divider()
            Button("Import Scene File…") { model.importSceneFile() }
            Button("Open Scene File Without Importing…") { model.open() }
            Divider()
            Button("Show Library in Finder") { NSWorkspace.shared.open(model.libraryDir) }
            Button("Choose Library Folder…") { model.chooseLibraryDir() }
            Button("Reload") { model.refreshProjects() }
        } label: { Label("More", systemImage: "ellipsis.circle") }
    }
}

struct NewProjectTile: View {
    @EnvironmentObject var model: AppModel
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                .foregroundStyle(hover ? Color.accentColor : Color.secondary.opacity(0.5))
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 28, weight: .medium))
                        Text("New Project").font(.headline)
                    }
                    .foregroundStyle(hover ? Color.accentColor : .secondary)
                }
            Text(" ").font(.headline)
            Text(" ").font(.caption)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { model.showNewProject = true }
    }
}

struct ProjectCard: View {
    let project: ProjectInfo
    var workspace: String?      // said on the card when it was found by a search
    @EnvironmentObject var model: AppModel
    @State private var hover = false
    @State private var reviewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.85))
                if let t = project.thumb {
                    Image(nsImage: t).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(hover ? Color.accentColor : Color.clear, lineWidth: 3))
            Text(project.name).font(.headline).lineLimit(1)
            HStack(spacing: 6) {
                Text(project.modified.formatted(.relative(presentation: .named)))
                if let workspace { Label(workspace, systemImage: "folder").labelStyle(.titleAndIcon).lineLimit(1) }
                Spacer()
                if !project.review.notes.isEmpty { Label("\(project.review.notes.count)", systemImage: "note.text").labelStyle(.titleAndIcon) }
                if project.review.stars != nil { StarRow(stars: project.review.stars) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { model.openProject(project) }
        .draggable(ProjectDrag.text(project.name))
        .help(project.review.summary)
        .sheet(isPresented: $reviewing) { ReviewView(dir: project.url) { reviewing = false } }
        .contextMenu {
            Button("Open") { model.openProject(project) }
            Button("Stars and Notes…") { reviewing = true }
            Button("Rename…") { model.renameProject(project) }
            MoveToWorkspace(project: project.name)
            Button("Duplicate") { model.duplicateProject(project) }
            Button("Show in Finder") { model.revealProject(project) }
            Divider()
            Button("Move to Trash", role: .destructive) { model.trashProject(project) }
        }
    }
}

struct NewProjectSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: ProjectKind = .image
    @State private var sizeIndex = 0
    @State private var workspace: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New Project").font(.title2.bold())
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            Text("Start from").font(.headline)
            HStack(spacing: 12) {
                ForEach(ProjectKind.allCases) { k in
                    KindTile(kind: k, selected: kind == k).onTapGesture { if k.available { kind = k } }
                }
            }
            Picker("Canvas", selection: $sizeIndex) {
                ForEach(canvasSizes.indices, id: \.self) { i in Text(canvasSizes[i].name).tag(i) }
            }
            if model.showWorkspaces, !model.workspaces.workspaces.isEmpty {
                Picker("Workspace", selection: $workspace) {
                    Text("None").tag(String?.none)
                    ForEach(model.workspaces.workspaces) { w in Text(w.name).tag(String?.some(w.name)) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") {
                    let s = canvasSizes[sizeIndex]
                    dismiss()
                    model.createProject(name: name, kind: kind, width: s.w, height: s.h, workspace: workspace)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 620)
        .onAppear { name = model.nextUntitledName(); workspace = model.inWorkspace }
    }
}

struct KindTile: View {
    let kind: ProjectKind
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: kind.icon).font(.title2)
            Text(kind.title).font(.headline)
            Text(kind.subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2))
        .opacity(kind.available ? 1 : 0.45)
        .contentShape(Rectangle())
    }
}
