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
                .onAppear { delegate.model = model; model.watchEvents(); model.openAgentDoor() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project…") { model.showNewProject = true }.keyboardShortcut("n")
                Button("Projects") { model.showLibrary() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Divider()
                Button("Import Scene File…") { model.importSceneFile() }
                Button("Open Scene File…") { model.open() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }.keyboardShortcut("s")
                Button("Save As…") { model.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undoCommand() }.keyboardShortcut("z")
                Button("Redo") { model.undoCommand(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(before: .toolbar) {
                Button("Look Closer") { model.looking.zoom(by: 1.5) }.keyboardShortcut("=")
                Button("Look from Farther") { model.looking.zoom(by: 1 / 1.5) }.keyboardShortcut("-")
                Button("Fit") { model.looking.fit() }.keyboardShortcut("0", modifiers: [.command, .option])
                Button("1:1") { model.looking.pixels() }.keyboardShortcut("1", modifiers: [.command, .option])
                Divider()
            }
            CommandMenu("Slides") {
                Button("Open Slide or Clip") { model.openSelectedSlide() }.keyboardShortcut(.return, modifiers: .command)
                Button("Back One Level") { if model.clipOpen != nil { model.closeClip() } else { model.closeSlides(to: model.trail.count - 1) } }.keyboardShortcut(.upArrow, modifiers: .command)
                Button("Back to the Project") { model.closeSlides(to: 0) }.keyboardShortcut("0")
                Divider()
                Button("New Blank Slide") { model.addBlankSlide() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New Slide from a Template…") { model.showTemplates = true }.disabled(model.screen != .editor)
                Button("New Slides from Images…") { model.chooseImageSlides() }
                Button("Turn Selected Layers into a Slide") { model.makeSlide() }.keyboardShortcut("g")
                Button("Take Slide Apart") { if let id = model.selection { model.unpackSlide(id) } }.keyboardShortcut("g", modifiers: [.command, .shift])
                Divider()
                ScriptButton()
                Button("Add Marker…") { model.addMarker() }.keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Quick Mark (M)") { model.addQuickMark() }.disabled(model.screen != .editor || model.clipOpen != nil)
            }
            CommandMenu("Timeline") {
                Button("Split at Playhead") { model.split() }.keyboardShortcut("b").disabled(!model.canSplitSelected)
                Button("Close the Gap Before") { if let id = model.selection, let g = model.gapBefore(id) { model.closeGap(g) } }.keyboardShortcut("b", modifiers: [.command, .option])
                    .disabled(model.selection.flatMap(model.gapBefore) == nil)
                Divider()
                Button("Detach Sound") { if let id = model.selection { model.detachSound(id) } }.disabled(!(model.selection.flatMap { id in model.layers([id]).first }.map(model.canDetachSound) ?? false))
                Button(model.scene.clipsMuted ? "Unmute All Clips" : "Mute All Clips") { model.scene.clipsMuted.toggle() }.disabled(!model.scene.clipsMuted && !model.scene.clipsSound)
            }
            CommandMenu("Mode") {
                Button("Edit") { model.mode = .edit }.keyboardShortcut("1")
                Button("Animate") { model.mode = .animate }.keyboardShortcut("2")
                Button("Video") { model.mode = .video }.keyboardShortcut("3")
            }
            CommandMenu("Scene") {
                Button("Add Text") { model.addText() }.keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Add Speech Bubble") { model.addBubble() }.keyboardShortcut("b", modifiers: [.command, .shift])
                Button("Add Image…") { model.chooseImages() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Add Video…") { model.chooseVideos() }
                Button("Add Web Page…") { model.choosePage() }
                Button("Add Sound…") { model.chooseSounds() }
                Button("Attach a Song…") { model.chooseSongFile(for: nil) }.disabled(model.screen != .editor || model.lockedAround != nil)
                Button("Add SVG…") { model.chooseSvg() }
                Button("Add Shape") { model.addShape() }
                Button("Duplicate Layer") { model.duplicateSelected() }.keyboardShortcut("d")
                Divider()
                Button("Play / Pause") { model.togglePlay() }.keyboardShortcut("p")
                Button("Render") { model.render() }.keyboardShortcut("r")
                Button("Show Renders in Finder") { model.revealOutputs() }
                Divider()
                Button("Restart Engine") { model.restartEngine() }
                Toggle("Let Agents Work Here", isOn: Binding(get: { model.agentsAllowed }, set: { model.agentsAllowed = $0 }))
            }
        }
        Settings { SettingsView().environmentObject(model) }
        Window("Script", id: "script") { ScriptWindow().environmentObject(model) }.defaultSize(width: 680, height: 780)
    }
}

/// Opens the script beside the picture (Script.swift).
struct ScriptButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button("Script") { openWindow(id: "script") }.keyboardShortcut("k", modifiers: [.command, .shift]) }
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

    /// Save the open project before quitting (projects autosave, but the last edit may still be pending).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        return MainActor.assumeIsolated {
            guard model.projectDir != nil, model.isDirty else { return .terminateNow }
            Task { @MainActor in
                await model.saveProject()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.agentDoor?.close(); model?.agentEngine.stop(); model?.server.stop(); model?.helper.stop() }
    }
}
