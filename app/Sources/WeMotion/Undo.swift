import SwiftUI
import AppKit

// Undo and redo for everything that changes a project. Every edit goes through `scene` (AppModel.commit), so a step is simply
// how things were before and after: the project, the open slide with the slides around it, and what was selected.
// One drag is one step, so is typing in one field without a pause, and so is everything one command changes.

struct EditState: Equatable {
    var project: SceneDoc
    var trail: [AppModel.Opened]
    var scene: SceneDoc
    var selected: Set<Layer.ID>
    var time: Double
}

struct EditStep {
    var before: EditState, after: EditState
    var path: String?       // the one text or number that changed, nil = something else
    var at: Date
    var dragged: Bool       // made with the mouse held down
    var agent: String?      // the agent that made it, nil = a person
}

struct EditHistory {
    static let limit = 300, pause = 1.0
    private(set) var done: [EditStep] = [], undone: [EditStep] = []
    private var open = false      // the last step can still take in the next edit

    mutating func record(_ before: EditState, _ after: EditState, mouseDown: Bool, together: Bool = false, agent: String? = nil, at now: Date = Date()) {
        guard before.project != after.project else { return }
        undone = []
        let path = mouseDown ? nil : Self.changed(.object(before.project.json), .object(after.project.json))
        if open, let last = done.last, together || last.dragged && mouseDown || path != nil && path == last.path && now.timeIntervalSince(last.at) < Self.pause {
            done[done.count - 1].after = after; done[done.count - 1].at = now
            if last.before.project == after.project { done.removeLast(); open = false }   // dragged back to where it was
            return
        }
        done.append(EditStep(before: before, after: after, path: path, at: now, dragged: mouseDown, agent: agent)); open = true
        if done.count > Self.limit { done.removeFirst() }
    }

    /// The next edit is a step of its own.
    mutating func close() { open = false }

    mutating func undo() -> EditState? {
        guard let s = done.popLast() else { return nil }
        undone.append(s); open = false; return s.before
    }
    mutating func redo() -> EditState? {
        guard let s = undone.popLast() else { return nil }
        done.append(s); open = false; return s.after
    }

    /// The way to the only text or number that differs; nil when more than that changed.
    static func changed(_ a: JSONValue, _ b: JSONValue) -> String? {
        switch (a, b) {
        case (.string, .string), (.number, .number): return ""
        case (.object(let x), .object(let y)):
            guard x.count == y.count else { return nil }
            var key: String?
            for (k, v) in x where y[k] != v { if key != nil || y[k] == nil { return nil }; key = k }
            return key.flatMap { k in changed(x[k]!, y[k]!).map { "/\(k)\($0)" } }
        case (.array(let x), .array(let y)):
            guard x.count == y.count else { return nil }
            let d = x.indices.filter { x[$0] != y[$0] }
            return d.count == 1 ? changed(x[d[0]], y[d[0]]).map { "/\(d[0])\($0)" } : nil
        default: return nil
        }
    }
}

extension AppModel {
    var canUndo: Bool { screen == .editor && !history.done.isEmpty }
    var canRedo: Bool { screen == .editor && !history.undone.isEmpty }
    func undo() { if canUndo, let s = history.undo() { restore(s) } }
    func redo() { if canRedo, let s = history.redo() { restore(s) } }

    /// ⌘Z and ⇧⌘Z from the menu.
    func undoCommand(redo again: Bool = false) {
        let window = NSApp.keyWindow, text = window?.firstResponder as? NSTextView
        if NSApp.modalWindow != nil || window?.sheetParent != nil {     // a dialog: only the text typed in it
            if let u = text?.undoManager { if again { if u.canRedo { u.redo() } } else if u.canUndo { u.undo() } }
            return
        }
        // what is being typed in the inspector counts first, then the step is taken back
        if text != nil { window?.makeFirstResponder(nil) }
        DispatchQueue.main.async { again ? self.redo() : self.undo() }
    }

    /// Watches the mouse, so that one press is one step, and the Delete key, so that it removes what is selected wherever it was
    /// clicked: in the list, on the timeline or on the canvas.
    func watchEvents() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return e }
                if e.type != .keyDown { self.history.close(); self.speedOrigin = nil; return e }
                let plain = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
                if e.modifierFlags.intersection([.command, .option, .control]).isEmpty, NSApp.modalWindow == nil, let w = e.window, w.sheetParent == nil, w.attachedSheet == nil,
                   w.identifier?.rawValue.hasPrefix("script") != true, !(w.firstResponder is NSText), self.playerKey(e.keyCode, shift: e.modifierFlags.contains(.shift), again: e.isARepeat) { return nil }
                if plain, e.keyCode == 46, !e.isARepeat, self.screen == .editor, self.clipOpen == nil, NSApp.modalWindow == nil,      // M, wherever it is on the keyboard
                   let w = e.window, w.sheetParent == nil, w.attachedSheet == nil, w.identifier?.rawValue.hasPrefix("script") != true, !(w.firstResponder is NSText) { self.addQuickMark(); return nil }
                guard plain, e.keyCode == 51 || e.keyCode == 117, self.screen == .editor, !self.selected.isEmpty, NSApp.modalWindow == nil,
                      let w = e.window, w.sheetParent == nil, w.attachedSheet == nil, w.identifier?.rawValue.hasPrefix("script") != true, !(w.firstResponder is NSText) else { return e }
                if self.clipOpen != nil { self.removeSpeedPoint(); return nil }      // not the clip somebody is in
                if self.speedOpen, self.speedPoint != nil { self.removeSpeedPoint() } else { self.deleteSelected() }; return nil
            }
        }
    }
}
