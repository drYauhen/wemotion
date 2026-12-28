import AVFoundation
import SwiftUI

// The clips of one page in a project are a family: the same girl drawn with other values. Beside every control of such a clip a pipette opens the others,
// with their portraits and what they have: a value can be taken from one of them, or this one's given to one or to all, in slides of any depth.
// It is a copy made once. Nothing stays linked: what goes together and what does not, is another question in every project.

/// One member: a name with a look. Clips of one name with other values are members of their own, the same ones in several places are one.
struct PageKin: Identifiable, Equatable {
    let name: String, asset: PageAsset, layer: Layer
    /// The values of all controls.
    let values: Dict
    /// The slides where it stands, and how many of its places are locked.
    var slides: [String], places = 1, locked = 0
    let id: Int
    func has(_ c: PageAsset.Control) -> Bool { asset.shown(values).contains { $0.id == c.id && $0.kind == c.kind } }
}

extension PageAsset.Control {
    /// Whether the control can have this value: the page of another clip can be an older copy.
    func takes(_ v: JSONValue) -> Bool {
        switch kind {
        case "number": v.double.map { $0 >= min - 1e-6 && $0 <= max + 1e-6 } ?? false
        case "choice": v.string.map(options.contains) ?? false
        case "check": v == .bool(true) || v == .bool(false)
        default: v.string != nil
        }
    }
}

extension AppModel {
    /// Goes through all clips of pages, in slides of any depth, linked ones once. `f` gets the clip, the name of its slide and whether it is locked.
    private func eachPage(_ f: (inout Dict, String, Bool) -> Void) -> Dict {
        var held: Set<String> = []        // a linked slide that is locked in one of its places
        func uses(_ v: JSONValue, _ locked: Bool) {
            if let d = v.object {
                let l = locked || Layer(d: d).isLocked; if l, let n = Layer(d: d).use { held.insert(n) }
                for x in d.values { uses(x, l) }
            } else if let a = v.array { for x in a { uses(x, locked) } }
        }
        func walk(_ v: JSONValue, _ slide: String, _ locked: Bool) -> JSONValue {
            if var d = v.object {
                let l = Layer(d: d), locked = locked || l.isLocked
                if l.pageFolder != nil { f(&d, slide, locked); return .object(d) }
                let own = l.isSlide ? l.title : slide
                for k in d.keys.sorted() { d[k] = walk(d[k]!, own, locked) }
                return .object(d)
            }
            return v.array.map { .array($0.map { walk($0, slide, locked) }) } ?? v
        }
        var root = project.json
        var before = -1; while held.count != before { before = held.count; uses(.object(root), false); for (n, s) in root["shared"]?.object ?? [:] where held.contains(n) { uses(s, true) } }
        for k in root.keys.sorted() {
            if k == "shared", let s = root[k]?.object { root[k] = .object(Dictionary(uniqueKeysWithValues: s.keys.sorted().map { ($0, walk(s[$0]!, $0, held.contains($0))) })) }
            else { root[k] = walk(root[k]!, "", false) }
        }
        return root
    }

    private func pageValues(_ d: Dict, _ a: PageAsset) -> Dict { a.values(d["page"]?.object?["values"]?.object ?? [:]) }

    /// The others that were made from the page of this clip, in the order of the project.
    func kin(of me: Layer) -> [PageKin] {
        guard let a = pageAsset(me) else { return [] }
        let mine = pageValues(me.d, a); var out: [PageKin] = []
        _ = eachPage { d, slide, locked in
            let l = Layer(d: d); guard let b = pageAsset(l), b.name == a.name else { return }
            let v = pageValues(d, b); if l.title == me.title, v == mine { return }
            if let i = out.firstIndex(where: { $0.name == l.title && $0.values == v }) {
                out[i].places += 1; if locked { out[i].locked += 1 }; if !slide.isEmpty, !out[i].slides.contains(slide) { out[i].slides.append(slide) }
            } else { out.append(PageKin(name: l.title, asset: b, layer: l, values: v, slides: slide.isEmpty ? [] : [slide], locked: locked ? 1 : 0, id: out.count)) }
        }
        return out
    }

    /// Gives a value to others, in all their places that are not locked. One step of undo.
    func give(_ c: PageAsset.Control, _ v: JSONValue, to all: [PageKin]) {
        let root = eachPage { d, _, locked in
            let l = Layer(d: d); guard !locked, let b = pageAsset(l), let own = b.controls.first(where: { $0.id == c.id }), own.takes(v) else { return }
            let was = pageValues(d, b); guard all.contains(where: { $0.name == l.title && $0.asset.name == b.name && $0.values == was }), var p = d["page"]?.object else { return }
            var g = p["values"]?.object ?? [:]; g[c.id] = v == own.value ? nil : v; p["values"] = g.isEmpty ? nil : .object(g); d["page"] = .object(p)
        }
        let before = editState; replaceProject(SceneDoc(json: root)); guard before.project != project else { return }
        history.record(before, editState, mouseDown: false); history.close(); schedulePreview(); refreshSlideThumbs()
    }
}

/// The pipette beside a control: who else has it, and with what value.
struct KinButton: View {
    let control: PageAsset.Control, layer: Layer, value: JSONValue
    let take: (JSONValue) -> Void
    @EnvironmentObject var model: AppModel
    @State private var open = false

    var body: some View {
        Button { open = true } label: { Image(systemName: "eyedropper") }
            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Take “\(control.name)” from another one, or give it to the others")
            .accessibilityLabel("\(control.name) of the others")
            .popover(isPresented: $open, arrowEdge: .leading) { KinList(control: control, layer: layer, value: value, take: take, pages: model.pages).environmentObject(model) }
    }
}

struct KinList: View {
    let control: PageAsset.Control, layer: Layer, value: JSONValue
    let take: (JSONValue) -> Void
    @EnvironmentObject var model: AppModel
    @ObservedObject var pages: PageClips

    var body: some View {
        let all = model.kin(of: layer).filter { $0.has(control) }, other = all.filter { $0.values[control.id] != value && $0.locked < $0.places }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { Text(control.name).font(.headline); Spacer(); Text(layer.title).foregroundStyle(.secondary); ValueSign(kind: control.kind, value: value) }
            Divider()
            if all.count > 5 { ScrollView { rows(all) }.frame(height: 400) } else { rows(all) }
            if other.count > 1 {
                Divider()
                HStack { Spacer(); Button("Give to All \(other.count)") { model.give(control, value, to: other) }.help("All of them get what \(layer.title) has") }
            }
        }
        .padding(14).frame(width: 380)
    }

    private func rows(_ all: [PageKin]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(all) { k in
                let v = k.values[control.id] ?? control.value
                HStack(spacing: 10) {
                    Portrait(file: model.clipFile(k.layer))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k.name).lineLimit(1)
                        Text(k.slides.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        ValueSign(kind: control.kind, value: v)
                    }
                    Spacer(minLength: 4)
                    if v == value { Label("Same", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary) } else {
                        VStack(spacing: 4) {
                            Button { take(v) } label: { Text("Take").frame(width: 44) }.disabled(!control.takes(v)).help("\(layer.title) gets what \(k.name) has")
                            if k.locked < k.places { Button { model.give(control, value, to: [k]) } label: { Text("Give").frame(width: 44) }.help("\(k.name) gets what \(layer.title) has") }
                        }.controlSize(.small)
                    }
                    if k.locked > 0 { Image(systemName: "lock.fill").foregroundStyle(.secondary).help(k.locked == k.places ? "Locked: it can only be taken from" : "Locked in \(k.locked) of its \(k.places) places, these stay as they are") }
                }
            }
        }
    }
}

/// A value to look at: a color as a color, the rest in words.
struct ValueSign: View {
    let kind: String, value: JSONValue
    var body: some View {
        switch kind {
        case "color": RoundedRectangle(cornerRadius: 3).fill(Color(hex: value.string ?? "#FFFFFF")).stroke(.secondary.opacity(0.6), lineWidth: 0.5).frame(width: 30, height: 14)
        case "number": Text((value.double ?? 0).formatted(.number.precision(.fractionLength(0...2)))).monospacedDigit()
        case "check": Text(value == .bool(true) ? "on" : "off")
        default: Text(value.string ?? "").lineLimit(1)
        }
    }
}

/// A picture out of a clip. While the clip is made anew the old one stays, pale, with a sign that it is worked on.
struct Portrait: View {
    let file: URL?
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.86))
            if let image { Image(nsImage: image).resizable().scaledToFit().padding(2).opacity(file == nil ? 0.35 : 1) }
            if file == nil || image == nil { ProgressView().controlSize(.small) }
        }
        .frame(width: 64, height: 76)
        .task(id: file) {
            guard let file else { return }
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: file)); g.maximumSize = CGSize(width: 200, height: 200)
            if let im = try? await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image, !Task.isCancelled { image = NSImage(cgImage: im, size: .zero) }
        }
    }
}
