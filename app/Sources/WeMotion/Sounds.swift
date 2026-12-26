import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// What is heard beside a song (motion/sound.py): sounds on tracks of their own under the pictures, and the sound of clips. A song is
// more than a sound: it brings beats, sections and words, and only with one are they seen in the app. So a sound that was dropped on
// the timeline can be made the song, and the song a plain sound again (Songs.swift says where a song lies).

enum SoundFile {
    static func isSound(_ u: URL) -> Bool { UTType(filenameExtension: u.pathExtension)?.conforms(to: .audio) == true }

    nonisolated(unsafe) private static var known: [String: Double?] = [:]
    private static let lock = NSLock()

    /// How long the sound in a file is, nil when there is none in it. Read once; the caller waits a moment for the header.
    static func length(_ u: URL) -> Double? {
        let at = try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date, key = "\(u.path)|\(at?.timeIntervalSince1970 ?? 0)"
        if let k = lock.withLock({ known[key] }) { return k }
        final class Box: @unchecked Sendable { var v: Double?, read = false }
        let box = Box(), done = DispatchSemaphore(value: 0)
        Task.detached {
            let asset = AVURLAsset(url: u)
            if let tracks = try? await asset.loadTracks(withMediaType: .audio) {
                if !tracks.isEmpty { box.v = try? await asset.load(.duration).seconds }
                box.read = true
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        if box.read { lock.withLock { known[key] = .some(box.v) } }
        return box.v
    }
}

extension Layer {
    var isSound: Bool { type == "sound" }
    /// It is drawn: not a zone, not a sound.
    var isPicture: Bool { !isZone && !isSound }
    /// A clip is silent until it is told to sound, everything else sounds until it is muted.
    var isMuted: Bool { type == "video" ? d["sound"] != .bool(true) : d["sound"] == .bool(false) }
    mutating func mute(_ on: Bool) { d["sound"] = type == "video" ? (on ? nil : .bool(true)) : (on ? .bool(false) : nil) }
}

extension SceneDoc {
    /// Is there anything to hear in it, at any depth: a song, a sound, a clip that sounds; or only `clips`.
    func sounds(_ l: Layer, clips: Bool = false, deep: Int = 8) -> Bool {
        if l.type == "video" { return !l.isMuted }
        guard l.isSlide else { return !clips && l.isSound }
        return deep > 0 && (!clips && ownSong(l) != nil || (content(l).d["layers"]?.array ?? []).contains { $0.object.map { sounds(Layer(d: $0), clips: clips, deep: deep - 1) } ?? false })
    }
    /// One switch for all clips in it, at any depth.
    var clipsMuted: Bool {
        get { props["clip_sound"] == .bool(false) }
        set { props["clip_sound"] = newValue ? .bool(false) : nil }
    }
    var clipsSound: Bool { layers.contains { sounds($0, clips: true) } }
}

extension AppModel {
    /// Is there sound in the file of a clip. Not known at first: it is read aside, and the window is drawn again.
    func hasSound(_ l: Layer) -> Bool {
        guard let src = l.d["src"]?.string else { return false }
        let u = resolveAsset(src); if let k = heardFiles[u.path] { return k }
        if askedFiles.insert(u.path).inserted { Task { let k = await Task.detached { SoundFile.length(u) != nil }.value; heardFiles[u.path] = k } }
        return false
    }
    /// It can be muted: there is something to hear.
    func canSound(_ l: Layer) -> Bool { l.type == "video" ? hasSound(l) || !l.isMuted : l.isSound || l.isSlide && (l.isMuted || scene.sounds(l)) }

    func mute(_ on: Bool, _ ids: Set<Layer.ID>) {
        var s = scene
        for i in s.layers.indices where ids.contains(s.layers[i].id) && canSound(s.layers[i]) && s.layers[i].isMuted != on { s.layers[i].mute(on) }
        if s != scene { scene = s }
    }

    func chooseSounds() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]; p.allowsMultipleSelection = true; p.message = "The sound stays where it is, the project only points to it"
        guard p.runModal() == .OK else { return }
        addRow(p.urls, at: time)
    }

    // MARK: the sound of a clip as a piece of its own

    func canDetachSound(_ l: Layer) -> Bool { l.type == "video" && !l.isLocked && lockedAround == nil && hasSound(l) && !l.pace.isCurve }

    func detachSound(_ id: Layer.ID) {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }), canDetachSound(scene.layers[i]) else { return }
        let l = scene.layers[i], span = scene.span(i); var s = scene
        var a = Layer(d: ["type": .string("sound"), "name": .string(l.title + ", sound")])
        for k in ["src", "from", "to", "speed", "backwards", "volume", "fade_in", "fade_out"] { a.d[k] = l.d[k] }
        if l.d["end"]?.string ?? "loop" == "loop", let one = naturalLength(l), one < span.upperBound - span.lowerBound - 0.05 { a.d["end"] = .string("loop") }
        if span.lowerBound > 0.0005 { a.setStart(span.lowerBound) }
        a.setDuration(span.upperBound - span.lowerBound)
        for k in ["sound", "volume", "fade_in", "fade_out"] { s.layers[i].d[k] = nil }
        s.layers.append(a); scene = s; selection = a.id
    }

    // MARK: a sound becomes the song, and the song a sound

    /// Why a sound cannot be the song, nil when it can.
    func notASong(_ l: Layer) -> String? {
        l.isBackwards ? "A song runs forwards, this sound runs backwards." : l.d["speed"]?.double ?? 1 != 1 ? "A song runs at its own speed, this sound is faster or slower." : l.isLocked || lockedAround != nil ? "It is locked." : nil
    }

    /// The sound becomes the song of the open slide or of the project, at the moment where it lies; all of it is heard then. The song there was becomes a sound.
    func makeSong(_ id: Layer.ID) async {
        guard let l = scene.layers.first(where: { $0.id == id }), l.isSound, notASong(l) == nil, let src = l.d["src"]?.string, !fetchingSong else { return }
        let was = projectDir, open = trail.map(\.id), path = resolveAsset(src).path
        fetchingSong = true; defer { fetchingSong = false }
        do {
            var m = l.d[AddOn.off]?.object?["music"]?.object      // it was a song before, with these words and beats
            if m?["audio"]?.string.map({ resolveAsset($0).path }) != path {
                let known = await librarySongs().first { $0.audio == path }?.block ?? ["audio": .string(path)]
                var req: [String: Any] = ["cmd": "bring_song", "music": JSONValue.object(known).any]
                if let d = was { req["dir"] = d.path }
                m = JSONValue(any: try await helper.call(req)["music"]).object
            }
            guard projectDir == was, trail.map(\.id) == open, var m, let i = scene.layers.firstIndex(where: { $0.id == id }) else { return }
            var s = scene; let l = s.layers.remove(at: i)
            m["offset"] = Self.ms(scene.span(i).lowerBound - (l.d["from"]?.double ?? 0)); for k in Self.loudness { m[k] = l.d[k] }
            if let old = s.song.flatMap({ soundOf($0) }) { s.layers.append(old) }
            s.props["music"] = .object(m); scene = s; selected = []
        } catch { alert("Couldn't make it the song", error.localizedDescription) }
    }

    /// The song of what is open lies on a track again like any sound. It remembers its words and beats.
    func unmakeSong() {
        guard let m = scene.song, let l = soundOf(m) else { return }
        var s = scene; s.props["music"] = nil; s.layers.append(l); scene = s; selection = l.id
    }

    private static let loudness = ["volume", "fade_in", "fade_out"]
    private func soundOf(_ m: Dict) -> Layer? {
        guard let a = m["audio"]?.string else { return nil }
        let at = m["offset"]?.double ?? 0, start = max(at, 0), from = max(-at, 0), dur = scene.duration
        guard start < dur else { return nil }
        var l = Layer(d: ["type": .string("sound"), "name": .string(SongFile.name(m)), "src": .string(a), AddOn.off: .object(["music": .object(m)])])
        if start > 0 { l.setStart(start) }
        if from > 0 { l.d["from"] = Self.ms(from) }
        for k in Self.loudness { l.d[k] = m[k] }
        l.setDuration(min(SoundFile.length(resolveAsset(a)).map { max($0 - from, 0.1) } ?? .infinity, dur - start))
        return l
    }
    private static func ms(_ v: Double) -> JSONValue { .number((v * 1000).rounded() / 1000) }
}

// MARK: - Buttons and menus

/// All clips of what is open silent, or heard again. There only when a clip sounds.
struct ClipsButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let off = model.scene.clipsMuted
        if off || model.scene.clipsSound {
            Button { model.scene.clipsMuted.toggle() } label: { Label(off ? "Clips Are Muted" : "Clips", systemImage: off ? "speaker.slash.fill" : "speaker.wave.2").foregroundStyle(off ? .orange : .primary) }
                .help(off ? "No clip is heard here, each keeps its settings. Click to hear them again." : "Mute the sound of all clips at once. Songs and sounds on their own tracks stay.")
        }
    }
}

struct SoundMenu: View {
    @EnvironmentObject var model: AppModel
    let ids: Set<Layer.ID>
    var body: some View {
        let ls = model.layers(ids).filter(model.canSound), muted = ls.allSatisfy(\.isMuted)
        if !ls.isEmpty { Button(muted ? "Unmute" : "Mute") { model.mute(!muted, ids) }.disabled(ls.allSatisfy(\.isLocked)) }
        if ids.count == 1, let l = model.layers(ids).first {
            if l.type == "video", model.hasSound(l) { Button("Detach Sound") { model.detachSound(l.id) }.disabled(!model.canDetachSound(l)) }
            if l.isSound { Button("Make It the Song") { Task { await model.makeSong(l.id) } }.disabled(model.notASong(l) != nil || model.fetchingSong) }
        }
        if !ls.isEmpty { Divider() }
    }
}

// MARK: - Inspector

/// How loud, and how it begins and ends; the same for a sound, a clip and a song.
struct LoudnessRows: View {
    @Binding var d: Dict
    var begins = "It begins from silence and is at its volume after so long", ends = "It gets silent during its last seconds"
    var body: some View {
        SliderField(label: "Volume", value: $d.num("volume", 1), range: 0...2, help: "1 = as it is in the file")
        NumField(label: "Fade in, s", value: $d.num("fade_in", 0)).help(begins)
        NumField(label: "Fade out, s", value: $d.num("fade_out", 0)).help(ends)
    }
}

/// The dark corners of a sound that swells and dies away.
struct FadeCorners: Shape {
    let rise, fall: CGFloat
    init(d: Dict, pps: Double) { rise = CGFloat((d["fade_in"]?.double ?? 0) * pps); fall = CGFloat((d["fade_out"]?.double ?? 0) * pps) }
    func path(in r: CGRect) -> Path {
        let a = min(max(rise, 0), r.width), b = min(max(fall, 0), r.width)
        return Path { p in
            if a > 0 { p.move(to: r.origin); p.addLine(to: CGPoint(x: r.minX + a, y: r.minY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath() }
            if b > 0 { p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - b, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath() }
        }
    }
}

/// Why it is not heard, though it is switched on.
struct MutedTrackRow: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let id = model.selection, model.scene.onMutedTrack(id), let n = model.scene.tracks[id] {
            HStack { Text("Its track is muted.").font(.caption).foregroundStyle(.secondary); Spacer(); Button("Unmute") { model.muteTrack(n, false, []) } }
        }
    }
}

/// The sound of a clip. It is cut, sped up and repeated with the picture.
struct ClipSoundSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    var body: some View {
        let l = Layer(d: d)
        if d["src"] != nil {
            Section("Sound") {
                if !model.hasSound(l) && l.isMuted { Text("There is no sound in this clip.").font(.caption).foregroundStyle(.secondary) }
                else {
                    Toggle("Heard", isOn: Binding(get: { !l.isMuted }, set: { on in var l = l; l.mute(!on); d = l.d }))
                    if !l.isMuted {
                        LoudnessRows(d: $d)
                        MutedTrackRow()
                        if model.scene.clipsMuted { HStack { Text("All clips are muted here.").font(.caption).foregroundStyle(.secondary); Spacer(); Button("Unmute") { model.scene.clipsMuted = false } } }
                    }
                    if !l.pace.isSteady { Text("Silent while its speed changes.").font(.caption).foregroundStyle(.secondary) }
                    if let id = model.selection { Button("Detach Sound") { model.detachSound(id) }.disabled(!model.canDetachSound(l)).help("The sound becomes a piece of its own under the clip: move, trim or delete it apart from the picture") }
                }
            }
        }
    }
}

struct SoundSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section("Sound") {
            HStack {
                Text(d["src"]?.string ?? "—").lineLimit(2).truncationMode(.middle).font(.caption)
                Spacer()
                Button("Replace…") {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.audio]
                    if p.runModal() == .OK, let u = p.url { var n = d; n["src"] = .string(u.path); for k in ["name", "from", "to", AddOn.off] { n[k] = nil }; d = n }
                }
            }
            Toggle("Heard", isOn: Binding(get: { !Layer(d: d).isMuted }, set: { on in var l = Layer(d: d); l.mute(!on); d = l.d }))
            MutedTrackRow()
            LoudnessRows(d: $d)
            NumField(label: "From, s", value: $d.num("from", 0)).help("Where in the file it starts")
            SpeedRows(d: $d, range: 0.25...4)
            Toggle("Begins again when it is over", isOn: Binding(get: { d["end"] == .string("loop") }, set: { d["end"] = $0 ? .string("loop") : nil }))
        }
        Section("Song") {
            if let id = model.selection, let l = model.layers([id]).first {
                Button("Make It the Song") { Task { await model.makeSong(id) } }.disabled(model.notASong(l) != nil || model.fetchingSong)
                if model.fetchingSong { ProgressView("Listening to the song…").controlSize(.small) }
                Text(model.notASong(l) ?? "Its beats and sections, and its words when they are known, are then there for everything in \(model.trail.isEmpty ? "the project" : "this slide"). It can be turned back into a sound.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Settings of the app

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section("Videos") {
                Toggle("New videos come with their sound", isOn: $model.clipsWithSound)
                Text("Only for videos you put in from now on. The sound of each one can be switched on and off at any time.").font(.caption).foregroundStyle(.secondary)
            }
            SoundShiftSection()
        }
        .formStyle(.grouped).frame(width: 460).fixedSize(horizontal: false, vertical: true)
    }
}
