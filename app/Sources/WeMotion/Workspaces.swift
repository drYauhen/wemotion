import SwiftUI
import AppKit

// Workspaces: folders of the project list. A project is in one of them or in none. They are only a list of names, `workspaces.json` in
// the library folder; the project folders stay where they are, so no path ever breaks. Without them (the folder button in the toolbar)
// the list is one long grid. Agents read and fill them with `python -m motion --projects` and `--put` (motion/workspaces.py).

struct Workspaces: Codable, Equatable {
    struct One: Codable, Equatable, Identifiable {
        var name: String, projects: [String] = []
        var id: String { name }

        init(name: String, projects: [String] = []) { (self.name, self.projects) = (name, projects) }
        init(from d: Decoder) throws {      // an agent may leave the list out
            let c = try d.container(keyedBy: CodingKeys.self)
            self.init(name: try c.decode(String.self, forKey: .name), projects: try c.decodeIfPresent([String].self, forKey: .projects) ?? [])
        }
    }
    var workspaces: [One] = []

    func holding(_ project: String) -> String? { workspaces.first { $0.projects.contains(project) }?.name }
    func has(_ name: String) -> Bool { workspaces.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } }

    /// nil = out of every workspace. A workspace that is not there yet is made.
    mutating func put(_ project: String, in name: String?) {
        for i in workspaces.indices { workspaces[i].projects.removeAll { $0 == project } }
        guard let name else { return }
        if !workspaces.contains(where: { $0.name == name }) { workspaces.append(One(name: name)) }
        workspaces[workspaces.firstIndex { $0.name == name }!].projects.append(project)
    }
    mutating func rename(project: String, to new: String) {
        let w = holding(project); put(project, in: nil); if let w { put(new, in: w) }
    }

    static func file(_ library: URL) -> URL { library.appendingPathComponent("workspaces.json") }

    /// nil when there is a file that cannot be read; it is then left alone.
    static func load(_ library: URL) -> Workspaces? {
        guard let d = try? Data(contentsOf: file(library)) else { return FileManager.default.fileExists(atPath: file(library).path) ? nil : Workspaces() }
        return try? JSONDecoder().decode(Workspaces.self, from: d)
    }
    func save(_ library: URL) throws {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(self).write(to: Self.file(library), options: .atomic)
    }
}

extension AppModel {
    /// The workspace that is open in the project list.
    var inWorkspace: String? { showWorkspaces ? openWorkspace : nil }

    /// Every change begins from the file: an agent may have written there.
    func changeWorkspaces(_ f: (inout Workspaces) -> Void) {
        guard var w = Workspaces.load(libraryDir) else {
            return alert("Couldn't change the workspaces", "workspaces.json in the library folder cannot be read. It is left as it is.")
        }
        let before = w
        f(&w)
        if w != before { do { try w.save(libraryDir) } catch { return alert("Couldn't save the workspaces", error.localizedDescription) } }
        workspaces = w
    }

    func move(_ project: String, to workspace: String?) { changeWorkspaces { $0.put(project, in: workspace) } }

    /// Asks for a name; nil when cancelled, or when there is such a workspace already.
    private func askWorkspace(_ title: String, _ button: String, _ now: String = "") -> String? {
        guard let name = askName(title, button, now), name != now else { return nil }
        if name.caseInsensitiveCompare(now) != .orderedSame, workspaces.has(name) { alert("There is a workspace “\(name)” already", "Choose another name."); return nil }
        return name
    }
    func newWorkspace(with project: String? = nil) {
        guard let name = askWorkspace("New Workspace", "Create") else { return }
        changeWorkspaces { w in
            if !w.has(name) { w.workspaces.append(.init(name: name)) }
            if let project { w.put(project, in: name) }
        }
        showWorkspaces = true
    }
    func renameWorkspace(_ old: String) {
        guard let name = askWorkspace("Rename Workspace", "Rename", old) else { return }
        changeWorkspaces { w in if let i = w.workspaces.firstIndex(where: { $0.name == old }) { w.workspaces[i].name = name } }
        if openWorkspace == old { openWorkspace = name }
    }
    func deleteWorkspace(_ name: String) {
        let a = NSAlert()
        a.messageText = "Delete the workspace “\(name)”?"
        a.informativeText = "Its projects stay in the library, outside of any workspace."
        a.addButton(withTitle: "Delete Workspace"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        changeWorkspaces { $0.workspaces.removeAll { $0.name == name } }
        if openWorkspace == name { openWorkspace = nil }
    }
}

// MARK: - Views

/// What a project card carries when it is dragged onto a workspace.
enum ProjectDrag {
    private static let mark = "wemotion-project:"
    static func text(_ name: String) -> String { mark + name }
    static func name(_ text: String) -> String? { text.hasPrefix(mark) ? String(text.dropFirst(mark.count)) : nil }
}

private struct TakesProjects: ViewModifier {
    let workspace: String?
    @Binding var over: Bool
    @EnvironmentObject var model: AppModel
    func body(content: Content) -> some View {
        content.dropDestination(for: String.self) { texts, _ in
            let names = texts.compactMap(ProjectDrag.name)
            names.forEach { model.move($0, to: workspace) }
            return !names.isEmpty
        } isTargeted: { over = $0 }
    }
}

struct WorkspaceMenu: View {
    let name: String
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button("Rename…") { model.renameWorkspace(name) }
        Divider()
        Button("Delete Workspace…", role: .destructive) { model.deleteWorkspace(name) }
    }
}

/// Rare and dangerous things of a section, a tile, a row: behind three dots, never one click away.
struct DotsMenu<Items: View>: View {
    let of: String
    @ViewBuilder let items: Items
    var body: some View {
        Menu { items } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More for \(of)")
    }
}

struct WorkspaceTile: View {
    let name: String
    let projects: [ProjectInfo]
    @EnvironmentObject var model: AppModel
    @State private var hover = false
    @State private var over = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.14))
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if projects.isEmpty { Text("Drag projects here").font(.callout).foregroundStyle(.secondary) }
                    else {
                        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(0..<2) { r in GridRow { ForEach(0..<2) { c in small(projects[safe: r * 2 + c]) } } }
                        }
                        .padding(10)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(hover || over ? Color.accentColor : .clear, lineWidth: over ? 5 : 3))
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                Text(name).font(.headline).lineLimit(1)
                Spacer()
                DotsMenu(of: name) { WorkspaceMenu(name: name) }
            }
            Text(projects.count == 1 ? "1 project" : "\(projects.count) projects").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { model.openWorkspace = name }
        .modifier(TakesProjects(workspace: name, over: $over))
        .contextMenu { Button("Open") { model.openWorkspace = name }; WorkspaceMenu(name: name) }
    }

    private func small(_ p: ProjectInfo?) -> some View {
        RoundedRectangle(cornerRadius: 5).fill(p == nil ? Color.secondary.opacity(0.1) : Color.black.opacity(0.85))
            .overlay { if let t = p?.thumb { Image(nsImage: t).resizable().interpolation(.high).aspectRatio(contentMode: .fit) } }
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

/// Above the grid inside a workspace: the way back, which also takes projects out of it.
struct WorkspaceBar: View {
    let name: String
    @EnvironmentObject var model: AppModel
    @State private var over = false

    var body: some View {
        HStack(spacing: 8) {
            Button { model.openWorkspace = nil } label: { Label("All Projects", systemImage: "square.grid.2x2") }
                .help("Back to all projects. Drag a project here to take it out of the workspace.")
                .background(RoundedRectangle(cornerRadius: 7).stroke(over ? Color.accentColor : .clear, lineWidth: 3))
                .modifier(TakesProjects(workspace: nil, over: $over))
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            Label(name, systemImage: "folder.fill").font(.headline)
            DotsMenu(of: name) { WorkspaceMenu(name: name) }
            Spacer()
        }
    }
}

/// In the right-click menu of a project.
struct MoveToWorkspace: View {
    let project: String
    @EnvironmentObject var model: AppModel
    var body: some View {
        let now = model.workspaces.holding(project)
        Menu("Move to Workspace") {
            ForEach(model.workspaces.workspaces) { w in Button(w.name) { model.move(project, to: w.name) }.disabled(w.name == now) }
            if now != nil { Button("No Workspace") { model.move(project, to: nil) } }
            Divider()
            Button("New Workspace…") { model.newWorkspace(with: project) }
        }
    }
}
