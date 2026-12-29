import SwiftUI

// The place of the templates on the main screen: always there, behind a button of its own and not among the workspaces, and it may be empty.
// A template is a folder with a scene, so it opens and saves itself like a project. Slides made from it are copies: whatever happens to it here,
// they stay as they are. The same list is in + → Slide from a Template… and in the tools of the agents.

extension SceneDoc {
    var hasEmptyPlace: Bool { layers.contains { $0.isEmptyPlace || $0.isSlide && opened($0).hasEmptyPlace } }
}

extension AppModel {
    func isTemplate(_ dir: URL) -> Bool { dir.deletingLastPathComponent().standardizedFileURL.path == templatesDir.standardizedFileURL.path }

    func editTemplate(_ t: TemplateInfo) {
        guard t.ready else { return openProject(ProjectInfo(url: t.url, modified: .now, thumb: nil)) }
        let a = NSAlert()
        a.messageText = "“\(t.name)” comes with WeMotion"
        a.informativeText = "A copy of your own is made, you can change everything in it. “\(t.name)” itself stays as it is."
        a.addButton(withTitle: "Make My Copy"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Task { if let own = await copyTemplate(t) { openProject(ProjectInfo(url: own, modified: .now, thumb: nil)) } }
    }

    /// A ready one is given its usual style on the way: one sees what one changes, and what was changed by hand is known and stays when it is put in, in any style.
    @discardableResult
    func copyTemplate(_ t: TemplateInfo) async -> URL? {
        let to = freeTemplateURL(t.name + (t.ready ? ", mine" : " copy"))
        do {
            try FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: t.url, to: to)
            if t.ready, let style = t.style {
                let file = to.appendingPathComponent("scene.yaml").path, r = try await server.call(["cmd": "load", "path": file])
                guard let scene = r["scene"] as? [String: Any], let i = (scene["layers"] as? [[String: Any]])?.firstIndex(where: { $0["type"] as? String == "slide" }) else { return to }
                let made = try await server.call(["cmd": "restyle", "scene": scene, "index": i, "style": style])
                _ = try await server.call(["cmd": "save_yaml", "scene": made["scene"] ?? scene, "path": file])
            }
            return to
        } catch { alert("Couldn't copy the template", error.localizedDescription); return nil }
    }
}

struct TemplatesPlace: View {
    let search: String
    @EnvironmentObject var model: AppModel
    @State private var list: [TemplateInfo]?

    var body: some View {
        let all = (list ?? []).filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }, own = all.filter { !$0.ready }, ready = all.filter(\.ready)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    Button { model.inTemplates = false } label: { Label("All Projects", systemImage: "square.grid.2x2") }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    Label("Templates", systemImage: "square.on.square.dashed").font(.headline)
                    Spacer()
                }
                Text("Pieces to use again. In a project: + → Slide from a Template… What was made from one is a copy, it stays as it is when the template changes.").foregroundStyle(.secondary)
                if list != nil {
                    part("Yours", own)
                    if own.isEmpty, search.isEmpty { Text("None yet. In a project, right-click a slide or a single layer and choose Save as Template…").foregroundStyle(.secondary).padding(.vertical, 24) }
                    part("Come with WeMotion", ready)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await reload() } }
    }

    private func reload() async { list = await model.allTemplates() }

    @ViewBuilder private func part(_ title: String, _ ts: [TemplateInfo]) -> some View {
        if !ts.isEmpty {
            Text(title).font(.title3.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 20, alignment: .top)], alignment: .leading, spacing: 24) {
                ForEach(ts) { t in TemplateCard(t: t) { Task { await reload() } } }
            }
        }
    }
}

struct TemplateCard: View {
    let t: TemplateInfo
    let changed: () -> Void
    @EnvironmentObject var model: AppModel
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.85))
                if let i = t.thumb { Image(nsImage: i).resizable().interpolation(.high).scaledToFit() } else { Image(systemName: "square.on.square.dashed").font(.largeTitle).foregroundStyle(.secondary) }
            }
            .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(hover ? Color.accentColor : .clear, lineWidth: 3))
            HStack(spacing: 6) {
                Text(t.name).font(.headline).lineLimit(1)
                Spacer()
                DotsMenu(of: t.name) { items }
            }
            if !t.suits.isEmpty { Text(t.suits).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { model.editTemplate(t) }
        .help(t.about)
        .contextMenu { items }
    }

    @ViewBuilder private var items: some View {
        Button(t.ready ? "Make My Copy and Open It…" : "Open") { model.editTemplate(t) }
        if !t.ready {
            Button("Rename…") {
                guard let n = model.askText("Rename Template", info: "", value: t.name), n != t.name else { return }
                model.renameTemplate(t, to: n); changed()
            }
            Button("Duplicate") { Task { await model.copyTemplate(t); changed() } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.url]) }
            Divider()
            Button("Move to Trash", role: .destructive) { model.trashTemplate(t); changed() }
        }
    }
}
