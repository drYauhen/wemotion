import SwiftUI

// What the program does inside while the person goes on working: a small wheel beside the time, and in words when the pointer rests on it.
// Every call of an engine counts by itself (Engine.swift), so a new command needs nothing here. Having to wait is another thing: `waiting` covers the window.

@MainActor final class Work: ObservableObject {
    enum Kind: Int, CaseIterable {
        case picture, sharp, clips, sound, pages, video, render, small, other
        /// nil: asked only to know how far something is.
        init?(cmd: String?) {
            switch cmd {
            case "ahead": return nil
            case "still": self = .small
            case "sound": self = .sound
            case "page_clip", "page_songs": self = .pages
            default: self = .other
            }
        }
        var text: String {
            switch self {
            case .picture: return "drawing the picture"
            case .sharp: return "drawing the picture at full size"
            case .clips: return "getting the clips ready ahead of the playhead"
            case .sound: return "mixing the sound"
            case .pages: return "making the clips of web pages"
            case .video: return "making the preview video"
            case .render: return "rendering the video"
            case .small: return "drawing small pictures"
            case .other: return "reading and preparing files"
            }
        }
    }
    /// What has taken longer than a moment. It stays a little after its end, so that many short ones do not flicker.
    @Published private(set) var shown: [Kind] = []
    nonisolated static let late = 0.4, stays = 0.6
    private var running: [Int: (kind: Kind, since: Date)] = [:], seen: [Kind: Date] = [:], next = 0, loop: Task<Void, Never>?

    func begin(_ k: Kind) -> Int {
        next += 1; running[next] = (k, Date())
        if loop == nil { loop = Task { [weak self] in while let self, self.look() { try? await Task.sleep(nanoseconds: 100_000_000) } } }
        return next
    }
    func end(_ id: Int?) { if let id { running[id] = nil } }

    /// False when there is nothing more to look at.
    private func look() -> Bool {
        let now = Date()
        for r in running.values where now.timeIntervalSince(r.since) >= Self.late { seen[r.kind] = now }
        seen = seen.filter { now.timeIntervalSince($0.value) < Self.stays }
        let s = Kind.allCases.filter { seen[$0] != nil }; if s != shown { shown = s }
        if running.isEmpty, seen.isEmpty { loop = nil; return false }
        return true
    }
}

/// The wheel. Its place is always kept, so nothing moves when it comes and goes.
struct WorkSign: View {
    @ObservedObject var work: Work
    var body: some View {
        ZStack {
            if !work.shown.isEmpty {
                ProgressView().controlSize(.small).transition(.opacity)
                    .help("Still at work: " + work.shown.map(\.text).joined(separator: ", ") + ". You can go on. What you do not see yet may still be on its way.")
                    .accessibilityLabel("Still at work")
            }
        }
        .frame(width: 16, height: 16).animation(.easeInOut(duration: 0.25), value: work.shown.isEmpty)
    }
}
