import SwiftUI

// Three things a layer, a zone or a slide with all that is in it can be (keys of the layer in scene.yaml):
//   hidden: true   the eye. Not seen while working, still in the video.
//   off: true      not on the picture and not in the video, kept here with its settings. Effects use the same word.
//   locked: true   seen, but not grabbed, moved, changed or deleted, nor is anything in it. Not for agents either (motion/agent.py).
// A panel that is hidden or off keeps its place, a slide in a row keeps its time.
// The engine knows only `off`; for the canvas the app sends what is hidden as `off: hidden` (motion/scene.py).

enum LayerState: String, CaseIterable { case hidden, off, locked }

extension Layer {
    func has(_ s: LayerState) -> Bool { d[s.rawValue] == .bool(true) }
    mutating func set(_ s: LayerState, _ on: Bool) { d[s.rawValue] = on ? .bool(true) : nil }
    var isLocked: Bool { has(.locked) }
    var isGone: Bool { has(.hidden) || has(.off) }     // from the canvas
}

extension SceneDoc {
    /// Where every layer is seen in this slide's own time, as far as its own settings say.
    func isOn(_ i: Int, at t: Double, _ visible: ClosedRange<Double>?) -> Bool {
        let l = layers[i], after = t > duration + 0.0005, t = after ? t : min(t, duration - 0.001)      // what is over at the end is still there at the end
        if after, l.isOpen, !l.isZone { return true }
        if l.isZone { let s = l.zoneSpan(duration); return s.start <= t && t < s.end }
        let p = span(i); if t < p.lowerBound - 0.0005 || t >= p.upperBound { return false }
        return visible?.contains(t) ?? true
    }

    /// The title of a locked layer that would not stay as it is when `new` takes the place of this scene.
    func brokenLock(by new: SceneDoc) -> String? {
        guard layers.contains(where: \.isLocked) else { return nil }
        let was = starts, now = new.starts
        for (i, l) in layers.enumerated() where l.isLocked {
            guard let k = new.layers.firstIndex(where: { $0.id == l.id }) else { return l.title }
            let n = new.layers[k]
            if n == l, l.use == nil { continue }
            var a = l, b = n; a.set(.hidden, false); b.set(.hidden, false)
            if !b.isLocked { b.set(.locked, true) }      // it was unlocked
            // written in another way, a slide can still stand where it stood
            if l.isSlide, abs((was[i] ?? 0) - (now[k] ?? 0)) < 0.001 { for key in ["start", "gap"] { a.d[key] = nil; b.d[key] = nil } }
            for key in ["track", "row"] { a.d[key] = nil; b.d[key] = nil }      // where it is drawn on the timeline
            if a != b || content(l).d["layers"] != new.content(n).d["layers"] { return l.title }
        }
        return nil
    }

    /// Without the eyes, to see whether something else has changed.
    var allSeen: SceneDoc { var s = self; for i in s.layers.indices { s.layers[i].set(.hidden, false) }; return s }
}

extension AppModel {
    /// The slide around the open one that is locked: nothing in it can be changed.
    var lockedAround: Int? { trail.firstIndex { o in o.doc.layers.contains { $0.id == o.id && $0.isLocked } } }

    /// What is locked and would be changed, by name.
    func refused(_ old: SceneDoc, _ new: SceneDoc) -> String? {
        if let n = lockedAround, let l = trail[n].doc.layers.first(where: { $0.id == trail[n].id }), old.allSeen != new.allSeen { return l.title }
        return old.brokenLock(by: new)
    }

    func layers(_ ids: Set<Layer.ID>) -> [Layer] { scene.layers.filter { ids.contains($0.id) } }
    func all(_ ids: Set<Layer.ID>, _ s: LayerState) -> Bool { let l = layers(ids); return !l.isEmpty && l.allSatisfy { $0.has(s) } }

    func set(_ s: LayerState, _ on: Bool, _ ids: Set<Layer.ID>) {
        var doc = scene
        for i in doc.layers.indices where ids.contains(doc.layers[i].id) && !(s == .off && doc.layers[i].isLocked) { doc.layers[i].set(s, on) }
        if doc != scene { scene = doc }
    }
    func toggle(_ s: LayerState, _ ids: Set<Layer.ID>) { set(s, !all(ids, s), ids) }

    /// Only these are seen; once more, and all are seen again.
    func solo(_ ids: Set<Layer.ID>) {
        var doc = scene
        let others = doc.layers.indices.filter { !ids.contains(doc.layers[$0].id) && doc.layers[$0].isPicture }, alone = others.allSatisfy { doc.layers[$0].has(.hidden) }
        for i in doc.layers.indices where doc.layers[i].isPicture { doc.layers[i].set(.hidden, !alone && !ids.contains(doc.layers[i].id)) }
        if doc != scene { scene = doc }
    }

    func unlockAround() {
        guard let n = lockedAround else { return }
        let before = editState
        changeAround { t in if let i = t[n].doc.layers.firstIndex(where: { $0.id == t[n].id }) { t[n].doc.layers[i].set(.locked, false) } }
        record(before)
    }

    /// What the canvas shows: everything but what is hidden. Zones are never drawn; the lines still go to them.
    static func forCanvas(_ d: Dict) -> Dict {
        var d = d
        if d["hidden"] == .bool(true), d["type"]?.string != "zone", d["off"] != .bool(true) { d["off"] = .string("hidden") }
        if let ls = d["layers"]?.array { d["layers"] = .array(ls.map { $0.object.map { .object(forCanvas($0)) } ?? $0 }) }
        if let made = d["shared"]?.object { d["shared"] = .object(made.mapValues { $0.object.map { .object(forCanvas($0)) } ?? $0 }) }
        return d
    }

    func isOn(_ l: Layer) -> Bool {
        guard let i = scene.layers.firstIndex(where: { $0.id == l.id }) else { return false }
        return scene.isOn(i, at: time, l.isSlide || l.isZone ? nil : spans(layer: l.d, units: layout[safe: i]?.units.count ?? 1, region: nil).visible)
    }

    /// Where it begins on the open timeline.
    func beginning(_ id: Layer.ID) -> Double? {
        guard let i = scene.layers.firstIndex(where: { $0.id == id }) else { return nil }
        let l = scene.layers[i]
        return (l.isZone ? l.zoneSpan(scene.duration).start : scene.span(i).lowerBound).clamped(0, timelineLength)
    }
    func jump(to id: Layer.ID) { if let t = beginning(id) { playing = false; time = t } }
}

/// The eye and the padlock of a layer, or of all layers of a track. Pale while there is nothing to say.
struct StateButtons: View {
    @EnvironmentObject var model: AppModel
    let ids: Set<Layer.ID>
    var size: CGFloat = 11
    var eye = true
    var only: LayerState?       // the eye alone, beside the buttons of a track

    var body: some View {
        let ls = model.layers(ids), hidden = !ls.isEmpty && ls.allSatisfy { $0.has(.hidden) }, locked = !ls.isEmpty && ls.allSatisfy(\.isLocked), off = !ls.isEmpty && ls.allSatisfy { $0.has(.off) }
        HStack(spacing: size * 0.45) {
            if off {
                Button { model.set(.off, false, ids) } label: { Image(systemName: "power").foregroundStyle(.red).frame(width: size * 1.4).contentShape(Rectangle()) }
                    .help("Turned off: not on the picture and not in the video. Click to turn it on again.").accessibilityLabel("Turn On")
            }
            let voices = ls.filter(model.canSound)
            if !voices.isEmpty, only == nil {
                let muted = voices.allSatisfy(\.isMuted)
                Button { model.mute(!muted, ids) } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2").foregroundStyle(muted ? AnyShapeStyle(voices.allSatisfy { $0.type == "video" } ? Color.secondary.opacity(0.55) : .orange) : AnyShapeStyle(Color.secondary)).frame(width: size * 1.7).contentShape(Rectangle())
                }
                .help(muted ? "Silent. Click to hear it." : "Mute it, also in the video").accessibilityLabel(muted ? "Unmute" : "Mute")
            }
            if eye, !ls.allSatisfy(\.isSound) || ls.isEmpty {
                Button { if NSEvent.modifierFlags.contains(.option) { model.solo(ids) } else { model.toggle(.hidden, ids) } } label: {
                    Image(systemName: hidden ? "eye.slash" : "eye").foregroundStyle(hidden ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.secondary.opacity(0.55))).frame(width: size * 1.6).contentShape(Rectangle())
                }
                .help(hidden ? "Hidden here, still in the video. Click to see it again." : "Hide it while you work. It stays in the video. ⌥-click: see only this one, once more: see all.")
                .accessibilityLabel(hidden ? "Show" : "Hide")
            }
            if only == nil { Button { model.toggle(.locked, ids) } label: {
                Image(systemName: locked ? "lock.fill" : "lock.open").foregroundStyle(locked ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Color.secondary.opacity(0.55))).frame(width: size * 1.4).contentShape(Rectangle())
            }
            .help(locked ? "Locked with everything in it. Click to unlock." : "Lock it: still seen, but not grabbed, moved, changed or deleted, not by agents either")
            .accessibilityLabel(locked ? "Unlock" : "Lock") }
        }
        .font(.system(size: size)).buttonStyle(.plain)
    }
}

/// The same in a menu, and what is rare.
struct StateMenu: View {
    @EnvironmentObject var model: AppModel
    let ids: Set<Layer.ID>

    var body: some View {
        let some = ids.count > 1 ? " \(ids.count) Layers" : "", off = model.all(ids, .off), hidden = model.all(ids, .hidden), locked = model.all(ids, .locked)
        if ids.count == 1, let id = ids.first { Button("Go to Its Start") { model.jump(to: id) } }
        Button((off ? "Turn On" : "Turn Off") + some) { model.set(.off, !off, ids) }.disabled(locked)
        if !model.layers(ids).allSatisfy(\.isSound) {
            Button((hidden ? "Show" : "Hide") + some + (hidden ? "" : " While Working")) { model.set(.hidden, !hidden, ids) }
            Button("See Only " + (ids.count > 1 ? "These" : "This One")) { model.solo(ids) }
        }
        Button((locked ? "Unlock" : "Lock") + some) { model.set(.locked, !locked, ids) }
        Divider()
    }
}

/// On top of the inspector: why something is not seen or cannot be changed.
struct StateSection: View {
    @EnvironmentObject var model: AppModel
    let ids: Set<Layer.ID>

    var body: some View {
        let ls = model.layers(ids), off = ls.contains { $0.has(.off) }, hidden = ls.contains { $0.has(.hidden) }, locked = ls.contains(where: \.isLocked), all = ls.count > 1
        if off || hidden || locked || model.lockedAround != nil {
            Section {
                if model.lockedAround != nil { row("lock.fill", "The slide around it is locked", "Unlock") { model.unlockAround() } }
                if locked { row("lock.fill", all ? "Some are locked" : "Locked: it cannot be changed", "Unlock") { model.set(.locked, false, ids) } }
                if off { row("power", all ? "Some are turned off" : "Turned off: not in the video", "Turn On") { model.set(.off, false, ids) } }
                if hidden { row("eye.slash", all ? "Some are hidden" : "Hidden here, still in the video", "Show") { model.set(.hidden, false, ids) } }
            }
        }
    }
    private func row(_ icon: String, _ text: String, _ button: String, _ act: @escaping () -> Void) -> some View {
        HStack { Label(text, systemImage: icon).foregroundStyle(.secondary); Spacer(); Button(button, action: act) }
    }
}

struct NewsBanner: View {
    @EnvironmentObject var model: AppModel
    let text: String

    var body: some View {
        Label(text, systemImage: "info.circle.fill").font(.callout).padding(.horizontal, 12).padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule()).overlay(Capsule().stroke(Color.accentColor.opacity(0.7), lineWidth: 1.5)).padding(.top, 10)
            .task(id: text) { try? await Task.sleep(nanoseconds: 4_000_000_000); if !Task.isCancelled { model.news = nil } }
    }
}

/// Says why nothing happened: what somebody wanted to change is locked.
struct LockBanner: View {
    @EnvironmentObject var model: AppModel
    let name: String

    var body: some View {
        Label("“\(name)” is locked", systemImage: "lock.fill").font(.callout).padding(.horizontal, 12).padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule()).overlay(Capsule().stroke(.orange.opacity(0.7), lineWidth: 1.5)).padding(.top, 10)
            .task(id: name) { try? await Task.sleep(nanoseconds: 2_500_000_000); if !Task.isCancelled { model.lockNews = nil } }
    }
}
