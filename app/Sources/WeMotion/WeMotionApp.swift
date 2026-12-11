import SwiftUI
import AppKit

@main
struct WeMotionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("WeMotion", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1000, minHeight: 640)
                .onAppear { delegate.model = model }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Scene") { model.newScene() }.keyboardShortcut("n")
                Button("Open…") { model.open() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }.keyboardShortcut("s")
                Button("Save As…") { model.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandMenu("Scene") {
                Button("Add Text") { model.addText() }.keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Add Image…") { model.chooseImages() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Add Shape") { model.addShape() }
                Button("Duplicate Layer") { model.duplicateSelected() }.keyboardShortcut("d")
                Divider()
                Button("Play / Pause") { model.togglePlay() }.keyboardShortcut("p")
                Button("Render") { model.render() }.keyboardShortcut("r")
                Button("Show Renders in Finder") { model.revealOutputs() }
                Divider()
                Button("Restart Engine") { model.restartEngine() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        // when launched via `swift run` there is no .app bundle; make it a regular app with a Dock icon
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.server.stop() }
    }
}
