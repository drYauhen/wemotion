import SwiftUI
import AppKit

// MARK: - Look library: the visual design of lyric plates (motion/looks.py)

struct LookInfo: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let description: String
    let extends: String?
    let path: String
    let builtin: Bool
}

extension AppModel {
    /// The lyrics layer the browser applies looks to: the selected one, or the first in the slide.
    var lyricsLayerID: Layer.ID? {
        if let s = selection, scene.layers.first(where: { $0.id == s })?.type == "lyrics" { return s }
        return scene.layers.first { $0.type == "lyrics" }?.id
    }

    var currentLookName: String? {
        lyricsLayerID.flatMap { id in scene.layers.first { $0.id == id }?.d["look"]?.string } ?? (lyricsLayerID != nil ? "Paper Pop" : nil)
    }

    func refreshLooks() {
        Task {
            do {
                let r = try await server.call(["cmd": "looks"])
                let list = (r["looks"] as? [[String: Any]] ?? []).map {
                    LookInfo(name: $0["name"] as? String ?? "?", description: $0["description"] as? String ?? "",
                             extends: $0["extends"] as? String, path: $0["path"] as? String ?? "",
                             builtin: $0["builtin"] as? Bool ?? false)
                }
                looks = list
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-looks")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for l in list {
                    let f = dir.appendingPathComponent("\(abs(l.name.hashValue))-\(UUID().uuidString.prefix(6)).png")
                    _ = try? await server.call(["cmd": "look_sample", "look": l.name, "path": f.path, "width": 1000])
                    if let img = NSImage(contentsOf: f) { lookSamples[l.name] = img }
                    try? FileManager.default.removeItem(at: f)
                }
            } catch {
                previewError = error.localizedDescription
            }
        }
    }

    func applyLook(_ name: String) {
        guard let id = lyricsLayerID else { return }
        let b = layerBinding(id)
        var d = b.wrappedValue
        d["look"] = name == "Paper Pop" ? nil : .string(name)
        b.wrappedValue = d
    }

    /// A new look in the library: a few lines that extend `base` (or a full copy of it).
    func newLook(from base: String, copy: Bool) {
        guard let name = askText(copy ? "Duplicate Look" : "New Look Based on \(base)",
                                 info: copy ? "A full copy of \(base) that you can change freely."
                                            : "Starts as \(base); you change only what differs.",
                                 value: "\(base) 2") else { return }
        Task {
            do {
                let r = try await server.call(["cmd": "look_new", "name": name, "extends": base, "copy": copy])
                refreshLooks()
                if let p = r["path"] as? String { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            } catch {
                previewError = error.localizedDescription
            }
        }
    }
}

struct LooksBrowser: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    static func open() { NotificationCenter.default.post(name: .openLooks, object: nil) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Looks").font(.title2).fontWeight(.semibold)
                Text("how the plates look: colors, fonts, plate recipe").foregroundStyle(.secondary)
                Spacer()
                Button { model.refreshLooks() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Read the look files again and redraw the samples (after editing a file)")
                Button {
                    let d = URL(fileURLWithPath: EnginePaths.looksDir ?? "")
                    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(d)
                } label: { Label("Folder", systemImage: "folder") }
                    .help("Open your Looks folder")
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if model.looks.isEmpty { ProgressView().padding() }
                    ForEach(model.looks) { l in card(l) }
                }
                .padding()
            }
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 560, idealHeight: 720)
        .onAppear { model.refreshLooks() }
    }

    private func card(_ l: LookInfo) -> some View {
        let current = model.currentLookName == l.name
        return HStack(alignment: .top, spacing: 14) {
            Group {
                if let img = model.lookSamples[l.name] {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.1)).overlay(ProgressView())
                }
            }
            .frame(width: 460, height: 300, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(l.name).font(.headline)
                    if current { Text("in use").font(.caption).padding(.horizontal, 6).background(Color.accentColor.opacity(0.25), in: Capsule()) }
                }
                Text(l.builtin ? "built-in" : (l.extends.map { "based on \($0)" } ?? "your look"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(l.description).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Use in This Project") { model.applyLook(l.name) }
                    .disabled(model.lyricsLayerID == nil || current)
                    .help(model.lyricsLayerID == nil ? "Open a slide with a lyrics layer first" : "Use this look for the lyrics layer")
                HStack {
                    Button("New Based on It…") { model.newLook(from: l.name, copy: false) }
                        .help("A new look that starts as this one; its file holds only what you change")
                    Button("Duplicate…") { model.newLook(from: l.name, copy: true) }
                        .help("A full independent copy")
                }
                HStack {
                    Button(l.builtin ? "View File" : "Edit File") { NSWorkspace.shared.open(URL(fileURLWithPath: l.path)) }
                        .help(l.builtin ? "Built-in looks are read-only: make a new look based on it to change it" : "Open the YAML file; press Refresh after saving")
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: l.path)]) } label: {
                        Image(systemName: "magnifyingglass")
                    }.help("Show in Finder")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(current ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.05)))
    }
}

extension Notification.Name {
    static let openLooks = Notification.Name("WeMotionOpenLooks")
}
