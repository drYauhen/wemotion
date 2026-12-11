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
                Button("Новая сцена") { model.newScene() }.keyboardShortcut("n")
                Button("Открыть…") { model.open() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Сохранить") { model.save() }.keyboardShortcut("s")
                Button("Сохранить как…") { model.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandMenu("Сцена") {
                Button("Добавить текст") { model.addText() }.keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Добавить картинку…") { model.chooseImages() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Добавить фигуру") { model.addShape() }
                Button("Дублировать слой") { model.duplicateSelected() }.keyboardShortcut("d")
                Divider()
                Button("Воспроизвести / пауза") { model.togglePlay() }.keyboardShortcut("p")
                Button("Рендер") { model.render() }.keyboardShortcut("r")
                Button("Показать рендеры в Finder") { model.revealOutputs() }
                Divider()
                Button("Перезапустить движок") { model.restartEngine() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        // запуск через `swift run` — без .app-бандла; делаем обычным приложением с иконкой в доке
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.server.stop() }
    }
}
