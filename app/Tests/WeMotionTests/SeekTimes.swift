import AVFoundation
import SwiftUI
import XCTest
@testable import WeMotion

extension WindowTests {
    /// How long it takes from a click on the bar until the frame is there: WEMOTION_TEST_FILM=<video of the project>.
    func testSeekTimes() async throws {
        let m = model!; guard let f = ProcessInfo.processInfo.environment["WEMOTION_TEST_FILM"] else { throw XCTSkip("no video given") }
        m.quiet = true; m.shiftsSound = false; try await open("Bambola, Full Clip")
        m.films[[]] = Film(url: URL(fileURLWithPath: f), scene: m.videoKey, range: nil, percent: m.videoPercent); m.mode = .video
        try await until { m.videoPlayer != nil }; try await pause(2); m.videoPlayer?.pause(); try await pause(1)
        for (name, on) in [("normal", false), ("only the video", true)] {
            m.watch(on); try await pause(2); m.videoPlayer?.pause(); try await pause(1)
            for ahead in [0.0, 0.15] {
                if ahead > 0 { m.shiftsSound = true; m.output = SoundOutput(id: "test", name: "Test"); m.shiftHere = 150; try await pause(3) } else { m.shiftsSound = false; try await pause(1) }
                var main: [Double] = [], whole: [Double] = [], bare: [Double] = []
                for i in 0..<12 {
                    let a = Date(); m.time = Double((i * 97) % 236) + 0.5
                    await withCheckedContinuation { c in DispatchQueue.main.async { DispatchQueue.main.async { c.resume() } } }; main.append(Date().timeIntervalSince(a) * 1000)
                    while m.seeking != nil { try await Task.sleep(nanoseconds: 500_000) }; whole.append(Date().timeIntervalSince(a) * 1000); try await pause(0.4)
                    let b = Date(); _ = await m.videoPlayer!.seek(to: CMTime(seconds: Double((i * 61) % 236) + 0.3, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); bare.append(Date().timeIntervalSince(b) * 1000); try await pause(0.4)
                }
                func s(_ v: [Double]) -> String { let v = v.sorted(); return "\(Int(v[6]))/\(Int(v[11]))" }
                print("SEEK \(m.videoRendering ? "(a video is being made) " : "")\(name), sound moved \(ahead): window \(s(main)), until the frame \(s(whole)), the player alone with what it sets off \(s(bare)) ms (median/worst)")
            }
        }
    }
}
