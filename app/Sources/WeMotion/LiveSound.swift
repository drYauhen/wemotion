import AVFoundation
import SwiftUI

// The sound of Animate mode. The engine mixes what the preview video would have, the whole of it, without drawing a picture: that takes a
// second. While it plays, the sound leads and the picture follows: the playhead stands where the sound is, frames that are late are left out.

/// Tests, and a copy of the app that an agent starts with WEMOTION_SILENT=1, play everything as usual but nothing comes out of the speakers:
/// Eugene works at the same computer. The setting of the speaker button (`quiet`) and the sound of the Mac stay as they are.
/// Whatever is played in the app is made here or gets this `volume`.
enum Speakers {
    static func silent(_ e: [String: String], tested: Bool) -> Bool { tested || !["", "0"].contains(e["WEMOTION_SILENT"] ?? "") }
    static let off = silent(ProcessInfo.processInfo.environment, tested: NSClassFromString("XCTestCase") != nil)
    static var volume: Float { off ? 0 : 1 }
    @MainActor static func player(_ i: AVPlayerItem) -> AVPlayer { let p = AVPlayer(playerItem: i); p.volume = volume; return p }
}

/// The sound of what is open, and what it was made from.
@MainActor
final class LiveSound {
    private(set) var key: Dict?, player: AVAudioPlayer?
    var volume = Speakers.volume, mixing: Task<Void, Never>?
    var quiet = false { didSet { if quiet { stop() } } }

    func isMade(from k: Dict) -> Bool { key == k }
    /// `f` is nil when nothing is heard. The player keeps it open, so it loses its name at once: nothing stays behind, however the app ends.
    func take(_ f: URL?, from k: Dict) throws {
        stop(); player = nil; key = k
        guard let f else { return }
        defer { try? FileManager.default.removeItem(at: f) }
        player = try AVAudioPlayer(contentsOf: f); player?.volume = volume; player?.prepareToPlay()
    }
    func stop() { player?.pause() }

    /// Plays from the second `t` of the sound on. Before its beginning and after its end there is nothing to play.
    func play(from t: Double) {
        guard !quiet, let p = player else { return }
        guard t >= 0, t < p.duration - 0.01 else { return p.pause() }
        p.currentTime = t; p.play()
    }
    /// The second that is heard now, nil when there is none.
    var now: Double? { player.flatMap { $0.isPlaying ? $0.currentTime : nil } }
}

extension AppModel {
    /// What stands after the active zone is heard only when the playhead is there.
    private var playsAside: Bool { time > scene.zoneEnd + 0.0005 }
    private var heardKey: Dict { var k = playsAside ? wholeJSON : videoKey; k["_base"] = .string((assetBase ?? root).path); return k }

    /// Mixes the sound again when something has changed since. What plays goes on with the old one until the new one is there.
    func readySound() async {
        await liveSound.mixing?.value      // it may be the one that is wanted
        let t = Task { await mixSound() }; liveSound.mixing = t; await t.value
    }
    private func mixSound() async {
        let k = heardKey; guard docOpen, !liveSound.isMade(from: k) else { return }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-sound-\(UUID().uuidString.prefix(8)).wav")
        var scene = k; scene["_base"] = nil
        do {
            let r = try await helper.call(["cmd": "sound", "scene": JSONValue.object(scene).any, "path": f.path, "base": (assetBase ?? root).path])
            guard k == heardKey else { try? FileManager.default.removeItem(at: f); return }      // changed since, the next one is on its way
            try liveSound.take(r["heard"] as? Bool == true ? f : nil, from: k)
        } catch { if playing { news = "No sound: " + error.localizedDescription } }
    }
    /// The speaker beside the time was switched. When it is on again, the sound may have to be mixed first.
    func hush() {
        videoPlayer?.isMuted = quiet; hushClip()
        if quiet { liveSound.quiet = true; return }
        guard mode == .animate, clipOpen == nil else { liveSound.quiet = false; return }
        Task { soundWaits = playing; await readySound(); soundWaits = false; liveSound.quiet = quiet }
    }
    /// After an edit, so that Play need not wait.
    func readySoundSoon() {
        soundTask?.cancel(); guard !quiet else { return }
        soundTask = Task { try? await Task.sleep(nanoseconds: 500_000_000); if !Task.isCancelled, mode == .animate, clipOpen == nil { await readySound() } }
    }

    /// Plays what is open from the playhead on, until `playing` is switched off.
    func playLive() async {
        if !quiet { soundWaits = true; await readySound(); soundWaits = false }
        guard !Task.isCancelled, playing else { return }
        var last = Date(), shown: Double?, from: AVAudioPlayer?, aside = playsAside
        while !Task.isCancelled && playing {
            // moved by hand, back at the beginning, or another sound
            if time != shown || from !== liveSound.player { from = liveSound.player; liveSound.play(from: time + soundAhead) }
            else if liveSound.now == nil { liveSound.play(from: time + soundAhead) }
            if playsAside != aside { aside = playsAside; readySoundSoon() }
            shown = time
            try? await Task.sleep(nanoseconds: 1_000_000_000 / 30)
            let now = Date(), dt = now.timeIntervalSince(last); last = now
            guard !Task.isCancelled, playing else { break }
            guard time == shown else { continue }
            var t = liveSound.now.map { max($0 - soundAhead, time) } ?? time + dt
            if let r = previewRange {
                if t > r.upperBound || t < r.lowerBound - 0.05 { t = r.lowerBound }
            } else if t > playEnd(from: time) { t = 0 }
            if t >= time { shown = t }
            time = t
        }
    }
}
