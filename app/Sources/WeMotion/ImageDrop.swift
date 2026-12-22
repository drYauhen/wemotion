import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Turns dropped items into local image or video files: Finder files come as file URLs; images dragged from a browser,
/// Photos or Preview often come only as image data, which is saved to a temporary file first.
enum ImageDrop {
    static let types: [UTType] = [.fileURL, .image, .movie]

    static func isImage(_ u: URL) -> Bool {
        UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) == true || VideoFile.isVideo(u)
    }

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
            let urls = found.sorted { $0.0 < $1.0 }.map { $0.1 }.filter(isImage)
            MainActor.assumeIsolated {
                if urls.isEmpty { NSSound.beep() }
                done(urls)
            }
        }
    }
}

extension View {
    /// Accepts dropped images (files or image data) on this view.
    func imageDrop(isTargeted: Binding<Bool>? = nil, _ perform: @escaping @MainActor ([URL]) -> Void) -> some View {
        onDrop(of: ImageDrop.types, isTargeted: isTargeted) { providers in
            ImageDrop.load(providers, perform)
            return true
        }
    }
}
