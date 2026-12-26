import SwiftUI

// Tracks as things of their own (what they remember: TrackNote in Rows.swift): an empty one made by hand, its speaker and its padlock.

extension AppModel {
    /// Pictures dropped here become panels, screens or parts of a collage, they do not lie down on a track.
    var dropsMakeSlides: Bool { scene.panelsKey != nil || scene.behavior == "carousel" || scene.behavior == "relay" || insideCollage }

    /// An empty track over `n`, else over the selected piece. With nothing selected: for pictures under the titles, for sounds at the bottom.
    func addTrack(sound: Bool, over n: Int? = nil) {
        guard lockedAround == nil, sound || !dropsMakeSlides else { return }
        let rows = scene.rows, fits = { (t: Int) in sound == (t < 0) }
        let chosen = scene.layers.indices.filter { selected.contains(scene.layers[$0].id) }.compactMap { rows[$0] }.filter(fits).max()
        let clips = scene.topClips, all = scene.trackNumbers.filter(fits)
        var s = scene; let want = s.addTrack(over: n ?? chosen ?? (sound ? (all.min() ?? 0) - 1 : clips ?? all.max() ?? -1), sound: sound)
        put(s, from: scene, tracks: want)
    }
    func canRemoveTrack(_ n: Int) -> Bool { lockedAround == nil && scene.note(n).map { $0.kept && !$0.locked } == true && !scene.rows.values.contains(n) }
    func removeTrack(_ n: Int) { if canRemoveTrack(n) { var s = scene; s.remember(n) { $0.kept = false; $0.muted = false }; scene = s } }

    /// Can anything on it be heard now.
    func isSilent(_ n: Int, _ ids: Set<Layer.ID>) -> Bool {
        let v = layers(ids).filter(canSound); return scene.note(n)?.muted == true || !v.isEmpty && v.allSatisfy(\.isMuted)
    }
    /// The speaker of a track: muted, also what comes on it later. The pieces keep their own speakers; when all of them are off, they are switched on.
    func muteTrack(_ n: Int, _ on: Bool, _ ids: Set<Layer.ID>) {
        var s = scene; s.remember(n) { $0.muted = on }
        let v = layers(ids).filter(canSound)
        if !on, v.allSatisfy(\.isMuted) { for i in s.layers.indices where v.contains(where: { $0.id == s.layers[i].id && !$0.isLocked }) { s.layers[i].mute(false) } }
        if s != scene { scene = s }
    }
    /// The padlock of a track: everything on it, and nothing more comes on it.
    func lockTrack(_ n: Int, _ on: Bool, _ ids: Set<Layer.ID>) {
        var s = scene; s.remember(n) { $0.locked = on }
        for i in s.layers.indices where ids.contains(s.layers[i].id) { s.layers[i].set(.locked, on) }
        if s != scene { scene = s }
    }

    /// Where files would come to lie if they were let go now. `lengths` of all pictures and clips, and of all sounds; nil: none, or not read yet.
    func landings(_ lengths: (seen: Double?, heard: Double?), at t: Double, over n: Int?) -> [Landing] {
        [lengths.seen.map { landing(sound: false, long: $0, at: t, over: n) }, lengths.heard.map { landing(sound: true, long: $0, at: t, over: n) }].compactMap { $0 }
    }
    /// How long the files are one after another. The headers of clips are read, so not on the main thread.
    nonisolated static func lengths(_ files: [URL]) -> (seen: Double?, heard: Double?) {
        var a: Double?, b: Double?
        for u in files {
            if SoundFile.isSound(u) { b = (b ?? 0) + (SoundFile.length(u) ?? 3) }
            else if PageAsset.isPage(u) { a = (a ?? 0) + 3 }
            else if ImageDrop.isImage(u) { a = (a ?? 0) + (VideoFile.isVideo(u) ? VideoFile.info(u)?.duration ?? 3 : 3) }
        }
        return (a, b)
    }
}

struct AddTrackMenu: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Menu {
            Button("Track for Pictures and Clips") { model.addTrack(sound: false) }.disabled(model.dropsMakeSlides)
            Button("Track for Sounds") { model.addTrack(sound: true) }
        } label: { Image(systemName: "plus").font(.system(size: 10)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(model.lockedAround != nil)
            .help("An empty track over the selected one. It stays until you remove it.").accessibilityLabel("Add Track")
    }
}

/// The speaker, the eye and the padlock of a track.
struct TrackButtons: View {
    @EnvironmentObject var model: AppModel
    let n: Int, ids: Set<Layer.ID>
    var body: some View {
        let ls = model.layers(ids), silent = model.isSilent(n, ids), muted = model.scene.note(n)?.muted == true, locked = ls.isEmpty ? model.scene.note(n)?.locked == true : ls.allSatisfy(\.isLocked)
        HStack(spacing: 4) {
            if n < 0 || ls.isEmpty || muted || ls.contains(where: model.canSound) {
                Button { model.muteTrack(n, !silent, ids) } label: {
                    Image(systemName: silent ? "speaker.slash.fill" : "speaker.wave.2").foregroundStyle(silent ? AnyShapeStyle(muted || n < 0 ? Color.orange : Color.secondary.opacity(0.55)) : AnyShapeStyle(Color.secondary)).frame(width: 15).contentShape(Rectangle())
                }
                .help(muted ? "The track is muted, also for what comes on it later. Click to hear it." : silent ? "Nothing on it is heard. Click to hear it." : "Mute the track, also in the video and for what comes on it later").accessibilityLabel(silent ? "Unmute Track" : "Mute Track")
            }
            if !ls.isEmpty, n >= 0 { StateButtons(ids: ids, size: 9, only: .hidden) }
            Button { model.lockTrack(n, !locked, ids) } label: {
                Image(systemName: locked ? "lock.fill" : "lock.open").foregroundStyle(locked ? Color.orange : Color.secondary.opacity(0.55)).frame(width: 13).contentShape(Rectangle())
            }
            .help(locked ? "The track is locked. Click to unlock it with everything on it." : "Lock the track: nothing on it can be changed, and nothing new comes on it").accessibilityLabel(locked ? "Unlock Track" : "Lock Track")
        }
        .font(.system(size: 9)).buttonStyle(.plain).disabled(model.lockedAround != nil)
    }
}

struct TrackMenu: View {
    @EnvironmentObject var model: AppModel
    let n: Int
    var body: some View {
        Button("Add Track Above") { model.addTrack(sound: n < 0, over: n) }.disabled(model.lockedAround != nil || n >= 0 && model.dropsMakeSlides)
        if model.scene.note(n)?.kept == true {
            Button("Remove Track") { model.removeTrack(n) }.disabled(!model.canRemoveTrack(n)).help("Only an empty track can be removed")
        }
    }
}
