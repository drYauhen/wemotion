import SwiftUI
import AppKit
import UniformTypeIdentifiers

// A song on any slide. Everything inside a slide listens to the nearest song above it: the slide's own `music`, else the one of
// the slide it lies in, and so on up to the project (motion/slides.py). A song of its own runs on the slide's own time.

/// A song that can be put on a slide: from another project of the library, with its words and beats, or just a sound file.
struct SongFile: Identifiable, Equatable {
    var id: String { audio }
    let audio: String
    let block: Dict      // audio, song, beats, source; absolute paths
    var hasWords: Bool { block["song"] != nil }

    /// "Too High to Cry [Audio, Cleaned, Release].wav" is "Too High to Cry".
    static func name(_ music: Dict) -> String {
        guard let a = music["audio"]?.string ?? music["song"]?.string else { return "Song" }
        let n = URL(fileURLWithPath: a).deletingPathExtension().lastPathComponent
        return n.range(of: " [").map { String(n[..<$0.lowerBound]) } ?? n
    }
}

extension SceneDoc {
    /// The song of this very slide.
    var song: Dict? { props["music"]?.object.flatMap { $0.isEmpty ? nil : $0 } }
    static func fades(_ m: Dict) -> Bool { (m["fade_in"]?.double ?? 0) > 0 || (m["fade_out"]?.double ?? 0) > 0 }
    /// The song a slide inside has of its own.
    func ownSong(_ l: Layer) -> Dict? { l.isSlide ? content(l).d["music"]?.object.flatMap { $0.isEmpty ? nil : $0 } : nil }
}

extension AppModel {
    /// The slides from the open one up to the project, each with where time 0 of the open slide is on its timeline.
    var upwards: [(doc: SceneDoc, origin: Double, depth: Int)] {
        var out = [(scene, 0.0, trail.count)], at = 0.0
        for (k, o) in trail.enumerated().reversed() {
            if let i = o.doc.layers.firstIndex(where: { $0.id == o.id }) { at += (o.doc.starts[i] ?? 0) - o.doc.layers[i].slideFrom }
            out.append((o.doc, at, k))
        }
        return out
    }
    private var singer: (doc: SceneDoc, origin: Double, depth: Int)? { upwards.first { $0.doc.song != nil } }

    /// The song heard in the open slide.
    var musicBlock: Dict? { singer?.doc.song }
    /// Where time 0 of the open slide is on the timeline of the slide that song belongs to.
    var songOrigin: Double { singer?.origin ?? 0 }
    /// Is there a song around the open slide, whatever it has itself.
    var hearsAround: Bool { upwards.dropFirst().contains { $0.doc.song != nil } }
    /// What is heard of that song, on the open timeline: the slide it belongs to as it is trimmed in its place, or the project up to the end of its active zone.
    var songPiece: ClosedRange<Double>? {
        guard let s = singer else { return nil }
        let cut = s.depth == 0 ? 0 : trail[s.depth - 1].doc.layers.first { $0.id == trail[s.depth - 1].id }?.slideFrom ?? 0
        let end = s.depth == trail.count ? zoneEnd : s.doc.zoneEnd, a = max(cut, 0)
        return a - s.origin...max(min(s.doc.duration, end), a) - s.origin
    }
    /// Where the song begins and ends to be heard, on the open timeline: there its fades lie. The file can be over before the slide is.
    var songHeard: ClosedRange<Double>? {
        guard let m = musicBlock, let p = songPiece else { return nil }
        let at = (m["offset"]?.double ?? 0) - songOrigin, over = m["audio"]?.string.flatMap { SoundFile.length(resolveAsset($0)) }.map { at + $0 } ?? .infinity, a = max(p.lowerBound, at)
        return a...max(min(p.upperBound, over), a)
    }
    /// Whose song it is, nil when the open slide has it itself.
    var songOwner: String? {
        guard let s = singer, s.depth < trail.count else { return nil }
        return s.depth == 0 ? "the project" : "“\(pathNames[s.depth])”"
    }
    /// The named animations known in the open slide: its own first, then those around it.
    var styles: Dict { upwards.reduce(into: [:]) { out, s in out.merge(s.doc.props["styles"]?.object ?? [:]) { mine, _ in mine } } }
    /// The colors by their roles, as they are here: those of the open slide before those around it.
    var roleColors: Dict { upwards.reduce(into: [:]) { out, s in out.merge(s.doc.props["colors"]?.object ?? [:]) { mine, _ in mine } } }
    var outfits: Dict { upwards.reduce(into: [:]) { out, s in out.merge(s.doc.props["outfits"]?.object ?? [:]) { mine, _ in mine } } }

    /// Sections of the song heard here, on the timeline of the slide it belongs to.
    var songSections: [SongSection] { musicBlock.map(sections(of:)) ?? [] }

    /// Sections of a song on the timeline it runs on. Files are read once and again when they change.
    func sections(of m: Dict) -> [SongSection] {
        guard let rel = m["song"]?.string else { return [] }
        let url = rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : (assetBase ?? root).appendingPathComponent(rel)
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
        let key = "\(url.path)|\(date?.timeIntervalSince1970 ?? 0)", offset = m["offset"]?.double ?? 0
        if SongCache.sections[key] == nil {
            var out: [SongSection] = []
            if let data = try? Data(contentsOf: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let secs = obj["sections"] as? [[String: Any]] {
                out = secs.compactMap { s in
                    guard let a = s["start_s"] as? Double, let b = s["end_s"] as? Double else { return nil }
                    return SongSection(name: s["name"] as? String ?? "?", kind: s["kind"] as? String ?? "other",
                                       occurrence: s["occurrence"] as? Int ?? 1, start: a, end: b)
                }
            }
            SongCache.sections[key] = out
        }
        return SongCache.sections[key]!.map {
            SongSection(name: $0.name, kind: $0.kind, occurrence: $0.occurrence, start: $0.start + offset, end: $0.end + offset)
        }
    }

    /// Its words and beats, on its own seconds; nil when it has neither.
    func words(of m: Dict) -> SongWords? {
        func file(_ k: String) -> (url: URL, stamp: String)? {
            guard let rel = m[k]?.string else { return nil }
            let u = rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : (assetBase ?? root).appendingPathComponent(rel)
            guard let date = try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date else { return nil }
            return (u, "\(u.path)|\(date.timeIntervalSince1970)")
        }
        let song = file("song"), beats = file("beats"), key = "\(song?.stamp ?? "")\n\(beats?.stamp ?? "")"
        if song == nil, beats == nil { return nil }
        if let w = SongCache.words[key] { return w }
        func read(_ u: URL?) -> [String: Any]? { u.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        let w = SongWords(song: read(song?.url), beats: read(beats?.url)?["beat_s"] as? [Double] ?? []); SongCache.words[key] = w
        return w
    }

    /// The songs of all projects in the library.
    func librarySongs() async -> [SongFile] {
        guard let r = try? await helper.call(["cmd": "songs", "dir": libraryDir.path]) else { return [] }
        return (JSONValue(any: r["songs"]).array ?? []).compactMap(\.object)
            .compactMap { b in b["audio"]?.string.map { SongFile(audio: $0, block: b) } }
    }

    /// Puts a song on a slide inside the open one, or on the open one itself (nil). Its words and beats are copied into the project,
    /// the sound stays where it is.
    func putSong(_ f: SongFile, on id: Layer.ID?) async {
        fetchingSong = true; defer { fetchingSong = false }
        let was = projectDir, open = trail.map(\.id)
        do {
            var req: [String: Any] = ["cmd": "bring_song", "music": JSONValue.object(f.block).any]
            if let d = projectDir { req["dir"] = d.path }
            let r = try await helper.call(req)
            guard projectDir == was, trail.map(\.id) == open, let m = JSONValue(any: r["music"]).object else { return }   // something else is open by now
            setSong(m, on: id)
        } catch { alert("Couldn't take the song", error.localizedDescription) }
    }

    func setSong(_ m: Dict?, on id: Layer.ID?) {
        if let id { inside(id) { $0.props["music"] = m.map { .object($0) } } } else { scene.props["music"] = m.map { .object($0) } }
    }

    func chooseSongFile(for id: Layer.ID?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]; p.message = "The sound stays where it is, the project only points to it"
        guard p.runModal() == .OK, let u = p.url else { return }
        Task {
            // the same file is known with its words in another project
            let known = await librarySongs().first { $0.audio == u.path }
            await putSong(known ?? SongFile(audio: u.path, block: ["audio": .string(u.path)]), on: id)
        }
    }
}

private enum SongCache { static var sections: [String: [SongSection]] = [:], words: [String: SongWords] = [:] }

/// The song of a slide, of the open slide or of the project. Just added, it waits for one to be chosen.
struct SongFields: View {
    var layer: Layer?   // nil: what is open now
    @EnvironmentObject var model: AppModel
    @State private var songs: [SongFile] = []

    private var own: Dict? { layer.map { model.scene.ownSong($0) } ?? model.scene.song }
    private var isProject: Bool { layer == nil && model.trail.isEmpty }
    /// Whose song is heard when there is none here.
    private var around: String {
        guard let m = model.musicBlock else { return "no song" }
        let owner = model.songOwner ?? (model.trail.isEmpty ? "the project" : model.openName)
        return "\(SongFile.name(m)), from \(owner)"
    }

    var body: some View {
        LabeledContent(own == nil ? "Heard here" : isProject ? "Song" : "Its own song", value: own.map(SongFile.name) ?? around)
            .task { songs = await model.librarySongs() }
        Menu(own == nil ? (isProject ? "Choose Song" : "Give It a Song of Its Own") : "Change Song") {
            ForEach(songs) { s in
                Button(SongFile.name(s.block) + (s.hasWords ? "" : " (no words)")) { Task { await model.putSong(s, on: layer?.id) } }
            }
            if !songs.isEmpty { Divider() }
            Button("Sound File…") { model.chooseSongFile(for: layer?.id) }
        }
        .disabled(model.fetchingSong)
        .help("Songs of your other projects come with their words, sections and beats. A new sound file has only beats.")
        if model.fetchingSong { ProgressView("Listening to the song…").controlSize(.small) }
        if let m = own {
            NumField(label: isProject ? "Project begins at, s of the song" : "Slide begins at, s of the song", value: Binding(
                get: { from(m) }, set: { begin(m, at: $0) }))
                .help("Which moment of the song is heard at time 0")
            LoudnessRows(d: Binding(get: { m }, set: { n in
                var n = n; if let v = n["volume"]?.double { n["volume"] = v == 1 ? nil : .number((v * 100).rounded() / 100) }
                for k in ["fade_in", "fade_out"] where n[k]?.double ?? 0 <= 0 { n[k] = nil }
                model.setSong(n, on: layer?.id)
            }), begins: "It begins from silence and is at its volume after so long",
                         ends: "It gets silent during its last seconds, up to the end of " + (isProject ? "the video. Move the end of the active zone and it goes with it" : "the slide"))
            let secs = model.sections(of: m)
            if !secs.isEmpty {
                Menu("Begin at a Section") {
                    ForEach(secs) { s in
                        let t = s.start - (m["offset"]?.double ?? 0)
                        Button("\(s.name) · \(clock(t))") { begin(m, at: t) }
                    }
                }
            }
        }
        if layer == nil, own?["audio"] != nil {
            Button("Make It a Plain Sound") { model.unmakeSong() }.help("It lies on a sound track then, to be moved and trimmed. Its words and beats are kept, *Make It the Song* brings them back.")
        }
        if !isProject, own != nil {
            Text("Words, beats and sections inside this slide come from this song. It replaces any song around while the slide is on screen.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func from(_ m: Dict) -> Double { let o = m["offset"]?.double ?? 0; return o == 0 ? 0 : -o }
    private func begin(_ m: Dict, at t: Double) {
        var m = m; m["offset"] = .number(t == 0 ? 0 : -(t * 1000).rounded() / 1000); model.setSong(m, on: layer?.id)
    }
}
