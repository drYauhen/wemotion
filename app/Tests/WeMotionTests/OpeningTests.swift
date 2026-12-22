import XCTest
import SwiftUI
@testable import WeMotion

/// What is seen while projects and slides open. Runs on a copy of a library with "Collage Demo" and "Held Poses Demo",
/// see WindowTests for the two variables it needs.
@MainActor
final class OpeningTests: XCTestCase {
    func testNothingWrongIsSeenWhileOpening() async throws {
        let e = ProcessInfo.processInfo.environment
        guard let lib = e["WEMOTION_TEST_LIBRARY"], let out = e["WEMOTION_TEST_SHOTS"] else { throw XCTSkip("no library copy given") }
        UserDefaults.standard.set(lib, forKey: "libraryDir")
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let model = AppModel(); defer { model.server.stop(); model.helper.stop() }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1440, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1440, height: 868))
        func shot(_ n: String) throws {
            let v = window.contentView!; v.layoutSubtreeIfNeeded(); v.displayIfNeeded()
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
            try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(n).png"))
        }
        /// Watches until the cover is gone: no warnings, and no frame of what was open before.
        func opens(_ label: String) async throws {
            let t0 = Date(); var pictured = false
            XCTAssertNotNil(model.waiting, label)
            while model.waiting != nil {
                let t = Date().timeIntervalSince(t0)
                if t > 20 { return XCTFail("\(label): still covered") }
                if !pictured, t > 0.6 { pictured = true; try shot("opening-\(label)") }
                XCTAssertTrue(model.warnings.isEmpty, label)
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            print(String(format: "OPENED %@ in %.2f s", label, Date().timeIntervalSince(t0)))
            XCTAssertNotNil(model.previewImage, label); XCTAssertEqual(model.layout.count, model.scene.layers.count, label)
        }
        while model.projects.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        for (k, name) in ["Collage Demo", "Held Poses Demo", "Collage Demo"].enumerated() {
            model.openProject(try XCTUnwrap(model.projects.first { $0.name == name })); try await opens("\(k)-\(name)")
            XCTAssertEqual(model.mode, .animate); XCTAssertEqual(model.projectDir?.lastPathComponent, name)
            let slide = try XCTUnwrap(model.scene.layers.last(where: \.isSlide))
            model.time = 3   // a frame is on its way when the slide is opened
            model.openSlide(slide.id); try await opens("\(k)-slide")
            model.closeSlides(to: 0); try await opens("\(k)-back")
            while !model.thumbsPending.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertTrue(model.scene.layers.allSatisfy { !$0.isSlide || model.slideThumbs[$0.id] != nil }); XCTAssertFalse(model.isDirty)
            try shot("opened-\(k)")
            model.showLibrary(); while model.screen != .library { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertNil(model.waiting)
        }
    }
}
