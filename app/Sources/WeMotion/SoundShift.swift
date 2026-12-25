import AVFoundation
import CoreAudio
import SwiftUI

// The sound of a preview a little earlier than its picture, for headphones that are late (Bluetooth). Only what is heard in the app:
// the project, the tracks and renders know nothing of it. Switched off, the player gets the plain file, as if this were not there.

/// Where the Mac plays its sound now.
struct SoundOutput: Equatable {
    var id: String, name: String

    static var now: SoundOutput? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice), device = AudioObjectID(0), n = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &device) == noErr, device != 0,
              let id = text(device, kAudioDevicePropertyDeviceUID) else { return nil }
        return SoundOutput(id: id, name: text(device, kAudioObjectPropertyName) ?? "Sound output")
    }
    static func onChange(_ then: @escaping @MainActor () -> Void) {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { _, _ in MainActor.assumeIsolated { then() } }
    }
    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    private static func text(_ d: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
        var a = address(s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v?.takeRetainedValue() as String? : nil
    }
}

extension AppModel {
    static let shiftRange = -500.0...1000.0
    /// Milliseconds for the output that is used now, kept for each one.
    var shiftHere: Double {
        get { output.flatMap { soundShifts[$0.id] } ?? 0 }
        set { if let o = output { soundShifts[o.id] = newValue == 0 ? nil : newValue.rounded().clamped(Self.shiftRange.lowerBound, Self.shiftRange.upperBound) } }
    }
    /// Seconds the sound is played before its picture.
    var soundAhead: Double { shiftsSound ? shiftHere / 1000 : 0 }

    func watchOutput() {
        guard shiftsSound else { return }
        output = SoundOutput.now
        if !watchesOutput { watchesOutput = true; SoundOutput.onChange { [weak self] in self?.output = SoundOutput.now } }
    }
}

enum SoundShift {
    /// The clip with its sound `ahead` seconds earlier (less than 0: later). The picture keeps its times. nil: it has no sound or cannot be read.
    static func item(_ url: URL, ahead: Double) async -> AVPlayerItem? { await asset(url, ahead: ahead).map { AVPlayerItem(asset: $0) } }

    static func asset(_ url: URL, ahead: Double) async -> AVComposition? {
        let clip = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]), out = AVMutableComposition()
        guard let v = try? await clip.loadTracks(withMediaType: .video).first, let a = try? await clip.loadTracks(withMediaType: .audio).first,
              let seen = try? await v.load(.timeRange), let heard = try? await a.load(.timeRange), let turned = try? await v.load(.preferredTransform),
              let vt = out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let at = out.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        // the part of the sound that lands inside the picture
        let by = CMTime(seconds: ahead, preferredTimescale: 48000), part = CMTimeRange(start: seen.start + by, end: seen.end + by).intersection(heard)
        do {
            try vt.insertTimeRange(seen, of: v, at: seen.start); vt.preferredTransform = turned
            if !part.isEmpty { try at.insertTimeRange(part, of: a, at: part.start - by) }
        } catch { return nil }
        return out
    }
}

struct SoundShiftSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section("Headphones") {
            Toggle("Correct late sound", isOn: $model.shiftsSound)
            if model.shiftsSound {
                if let o = model.output {
                    LabeledContent("Sound earlier by, ms") {
                        HStack(spacing: 6) {
                            TextField("", value: $model.shiftHere, format: .number.precision(.fractionLength(0))).multilineTextAlignment(.trailing).frame(width: 70)
                            Stepper("", value: $model.shiftHere, in: AppModel.shiftRange, step: 10).labelsHidden()
                        }
                    }
                    Text("For “\(o.name)”, which plays the sound now. Every output keeps its own number. Less than 0 plays the sound later.").font(.caption).foregroundStyle(.secondary)
                } else { Text("No sound output found.").font(.caption).foregroundStyle(.secondary) }
            }
            Text("For Bluetooth headphones that are late. Only what you hear in Video mode: tracks and renders stay as they are. Switched off, it does nothing and keeps the numbers.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
