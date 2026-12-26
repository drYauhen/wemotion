import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Turns dropped items into local image or video files: Finder files come as file URLs; images dragged from a browser,
/// Photos or Preview often come only as image data, which is saved to a temporary file first.
enum ImageDrop {
    static let types: [UTType] = [.fileURL, .image, .movie, .audio]

    static func isImage(_ u: URL) -> Bool {
        UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) == true || VideoFile.isVideo(u)
    }

    /// What can lie on the timeline: these, sounds, and folders of web pages.
    static func takes(_ u: URL) -> Bool { isImage(u) || SoundFile.isSound(u) || PageAsset.isPage(u) }

    /// Loads the providers and calls `done` on the main actor with the image files, in drop order.
    static func load(_ providers: [NSItemProvider], _ done: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var found: [(Int, URL)] = []
        func add(_ i: Int, _ u: URL) { lock.lock(); found.append((i, u)); lock.unlock() }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-drops", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        for (i, p) in providers.enumerated() {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    if let u, u.isFileURL { add(i, u) }
                    group.leave()
                }
            } else if let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
                group.enter()
                p.loadFileRepresentation(forTypeIdentifier: type) { u, _ in
                    // the file is deleted when this returns, so keep a copy
                    if let u {
                        let ext = u.pathExtension.isEmpty ? (UTType(type)?.preferredFilenameExtension ?? "png") : u.pathExtension
                        let name = (p.suggestedName ?? u.deletingPathExtension().lastPathComponent)
                        var dest = tmp.appendingPathComponent(name).appendingPathExtension(ext)
                        if FileManager.default.fileExists(atPath: dest.path) {
                            dest = tmp.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(4))").appendingPathExtension(ext)
                        }
                        if (try? FileManager.default.copyItem(at: u, to: dest)) != nil { add(i, dest) }
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            let urls = found.sorted { $0.0 < $1.0 }.map { $0.1 }.filter(takes)
            MainActor.assumeIsolated {
                if urls.isEmpty { NSSound.beep() }
                done(urls)
            }
        }
    }
}

/// Asked for pictures and clips, SwiftUI hands over the content of a dropped file and hides the file itself. A clip is used from
/// where it lies, so files are read from the drag itself, whoever started it, Finder or an app that promises files (PinShell);
/// only what is no file (a picture from a browser) is taken as content.
struct FileDrop: DropDelegate {
    /// What is being dragged; tests have a board of their own.
    @MainActor static var board = NSPasteboard(name: .drag)
    @Binding var over: Bool
    var hover: (@MainActor ([URL], CGPoint?) -> Void)?      // where they are held now, nil: gone
    let perform: @MainActor ([URL], CGPoint) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: ImageDrop.types) }
    func dropEntered(info: DropInfo) { over = true; hover?(Self.files, info.location) }
    func dropExited(info: DropInfo) { over = false; hover?([], nil) }
    func dropUpdated(info: DropInfo) -> DropProposal? { hover?([], info.location); return DropProposal(operation: .copy) }
    private static var files: [URL] { board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
    func performDrop(info: DropInfo) -> Bool {
        over = false; hover?([], nil); let at = info.location
        let files = Self.files.filter(ImageDrop.takes)
        if files.isEmpty { ImageDrop.load(info.itemProviders(for: ImageDrop.types)) { perform($0, at) } }
        else { DispatchQueue.main.async { perform(files, at) } }      // whoever is dragging does not wait for the clips to be read
        return true
    }
}

extension View {
    /// Accepts dropped pictures and clips (files or image data) on this view, with the place where they were let go.
    func imageDrop(isTargeted: Binding<Bool> = .constant(false), hover: (@MainActor ([URL], CGPoint?) -> Void)? = nil, at perform: @escaping @MainActor ([URL], CGPoint) -> Void) -> some View {
        onDrop(of: ImageDrop.types, delegate: FileDrop(over: isTargeted, hover: hover, perform: perform))
    }
    func imageDrop(isTargeted: Binding<Bool> = .constant(false), _ perform: @escaping @MainActor ([URL]) -> Void) -> some View {
        imageDrop(isTargeted: isTargeted, at: { urls, _ in perform(urls) })
    }
}
