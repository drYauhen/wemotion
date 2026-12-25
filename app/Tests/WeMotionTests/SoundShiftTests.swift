import AVFoundation
import XCTest
@testable import WeMotion

/// The sound that is played earlier for late headphones (SoundShift.swift).
@MainActor
final class SoundShiftTests: XCTestCase {
    private var old: [String: Any?] = [:]
    override func setUp() async throws {
        let u = UserDefaults.standard; for k in ["shiftsSound", "soundShifts"] { old[k] = u.object(forKey: k); u.removeObject(forKey: k) }
        u.set(FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-tests").path, forKey: "libraryDir"); u.set(true, forKey: "samplesImported")
    }
    override func tearDown() async throws { for (k, v) in old { UserDefaults.standard.set(v, forKey: k) } }

    /// 3 s of gray, silent but for a tone from 1.0 to 1.5 s.
    private func clip() throws -> URL {
        let bin = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let bin else { throw XCTSkip("no ffmpeg") }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-shift.mp4"), p = Process(); p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "color=gray:s=64x64:r=30:d=3", "-f", "lavfi", "-i", "sine=880:r=48000:d=3", "-af", "volume='between(t,1,1.5)':eval=frame", "-pix_fmt", "yuv420p", u.path]
        try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0); return u
    }
    /// When the tone begins.
    private func toneStart(_ a: AVAsset) async throws -> Double {
        let r = try AVAssetReader(asset: a), t = try await a.loadTracks(withMediaType: .audio)[0]
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1]); r.add(o); r.startReading()
        while let b = o.copyNextSampleBuffer() {
            guard let d = b.dataBuffer else { continue }
            let s = try d.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            if let i = s.firstIndex(where: { abs(Int($0)) > 1000 }) { return b.presentationTimeStamp.seconds + Double(i) / 48000 }
        }
        return -1
    }

    func testTheSoundMovesAndThePictureStays() async throws {
        let u = try clip(), was = try await toneStart(AVURLAsset(url: u)); XCTAssertEqual(was, 1, accuracy: 0.03)
        for by in [0.2, 0.05, -0.3] {
            let made = await SoundShift.asset(u, ahead: by), a = try XCTUnwrap(made), at = try await toneStart(a); XCTAssertEqual(at, was - by, accuracy: 0.005)
            let v = try await a.loadTracks(withMediaType: .video)[0].load(.timeRange); XCTAssertEqual(v.start.seconds, 0, accuracy: 0.001); XCTAssertEqual(v.duration.seconds, 3, accuracy: 0.01)
            XCTAssertEqual(a.duration.seconds, 3, accuracy: 0.03)
        }
    }

    func testEveryOutputKeepsItsNumber() {
        let m = AppModel(); XCTAssertFalse(m.shiftsSound); m.shiftsSound = true
        m.output = SoundOutput(id: "a", name: "A"); XCTAssertEqual(m.soundAhead, 0); m.shiftHere = 120; XCTAssertEqual(m.soundAhead, 0.12)
        m.output = SoundOutput(id: "b", name: "B"); XCTAssertEqual(m.soundAhead, 0); m.shiftHere = 5000; XCTAssertEqual(m.shiftHere, 1000)
        m.output = SoundOutput(id: "a", name: "A"); m.shiftsSound = false; XCTAssertEqual(m.soundAhead, 0); XCTAssertEqual(m.soundShifts["a"], 120)
        let n = AppModel(); XCTAssertFalse(n.shiftsSound); XCTAssertEqual(n.soundShifts["a"], 120)
    }
}
