import SwiftUI
import AVFoundation

// The speed curve of the selected clip, large under the timeline. Across: the seconds of the clip's file, so points stay where they are
// while the piece becomes shorter or longer; when it runs backwards, from the last to the first, so time always goes to the right. Up: the speed, as many times faster as slower, 1 in the middle. Nothing sticks by itself:
// ⇧ makes a drag slow and exact, ⌘ lets it stick to the lines and to tenths of a second. What the numbers mean: Speed.swift.

enum SpeedPlot {
    static let low = 0.1, high = 10.0, lines = [0.25, 0.5, 1, 2, 4, 8]
    static func y(_ v: Double, _ h: CGFloat) -> CGFloat { h * CGFloat(1 - log(v.clamped(low, high) / low) / log(high / low)) }
    static func speed(_ y: CGFloat, _ h: CGFloat) -> Double { low * pow(high / low, 1 - Double(y / h)) }

    /// Point i moved to a place: between its neighbours, in hundredths.
    static func moved(_ p: Pace, _ i: Int, at: Double, speed: Double, within r: ClosedRange<Double>) -> Pace {
        var p = p; guard p.points.indices.contains(i) else { return p }
        let lo = p.points[safe: i - 1].map { $0.at + 0.01 } ?? r.lowerBound, hi = p.points[safe: i + 1].map { $0.at - 0.01 } ?? r.upperBound
        p.points[i].at = ((at * 100).rounded() / 100).clamped(lo, max(lo, hi)); p.points[i].speed = ((speed * 100).rounded() / 100).clamped(Pace.least, Pace.most); return p
    }

    /// A new point on the curve, and its number; nil when there is one already.
    static func adding(_ p: Pace, at x: Double, speed: Double? = nil) -> (Pace, Int)? {
        let x = (x * 1000).rounded() / 1000; guard !p.points.contains(where: { abs($0.at - x) < 0.01 }) else { return nil }
        let v = ((speed ?? p.speed(at: x)) * 100).rounded() / 100, added = Pace(points: p.points + [.init(at: x, speed: v.clamped(Pace.least, Pace.most))]); var q = added; q.back = p.back
        return (q, q.points.firstIndex { $0.at == x }!)
    }
}

/// A number typed exactly: with a point or a comma, taken as it is typed. What cannot be is red and changes nothing.
struct ExactField: View {
    let value: Double
    let range: ClosedRange<Double>
    var width: CGFloat = 50
    let set: (Double) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool

    static func parse(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
    static func write(_ v: Double) -> String { String(format: "%g", (v * 1000).rounded() / 1000) }
    private var good: Bool { Self.parse(text).map(range.contains) ?? false }

    var body: some View {
        TextField("", text: $text).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: width).focused($typing)
            .foregroundStyle(typing && !good ? Color.red : .primary)
            .onAppear { text = Self.write(value) }
            .onChange(of: value) { _, v in if !typing || Self.parse(text) != v { if !typing || good { text = Self.write(v) } } }
            .onChange(of: text) { _, _ in if typing, good, let v = Self.parse(text), abs(v - value) > 0.0004 { set(v) } }
            .onChange(of: typing) { _, now in if !now { text = Self.write(value) } }
            .onSubmit { text = Self.write(value) }
    }
}

struct SpeedCurvePanel: View {
    var inside = false      // the clip is open (Clip.swift): the curve lies over the whole file and there is nothing to close
    @EnvironmentObject var model: AppModel
    @State private var shapes: [SpeedShapes.Shape] = []
    @State private var wholeClip = false
    @State private var narrow = false      // no room for a slider beside the numbers

    var body: some View {
        if model.speedOpen || inside, let i = model.selectedIndex, let l = model.scene.layers[safe: i], l.type == "video" {
            Divider()
            VStack(spacing: 8) {
                head(i, l)
                VStack(spacing: 0) {
                    if inside { ClipRuler(length: model.fileLength(l) ?? 0.1, side: SpeedCanvas.side, back: l.isBackwards) }
                    SpeedCanvas(index: i, layer: l, whole: wholeClip || inside).frame(height: inside ? 240 : 190)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .onGeometryChange(for: Bool.self) { $0.size.width < 860 } action: { narrow = $0 }
            .disabled(l.isLocked || model.lockedAround != nil)
            .onAppear { shapes = SpeedShapes.saved(model.libraryDir) }
        }
    }

    private func head(_ i: Int, _ l: Layer) -> some View {
        let p = l.pace, id = l.id, n = model.speedPoint.flatMap { p.points.indices.contains($0) ? $0 : nil }, file = model.fileLength(l) ?? 3600
        return HStack(spacing: narrow ? 6 : 10) {
            if let n {
                let q = p.points[n], lo = p.points[safe: n - 1].map { $0.at + 0.001 } ?? 0, hi = p.points[safe: n + 1].map { $0.at - 0.001 } ?? file
                let change = { (f: (inout Pace.Point) -> Void) in setPoint(id, p, n, f) }
                Group {
                    HStack(spacing: 4) { Text("Moment").fixedSize(); ExactField(value: q.at, range: lo...max(lo, hi)) { v in change { $0.at = v } }; Text("s").foregroundStyle(.secondary) }
                        .help("The second of the clip. The point stays on this picture, wherever the piece is moved or trimmed.")
                    HStack(spacing: 4) { Text("Speed").fixedSize(); ExactField(value: q.speed, range: Pace.least...Pace.most) { v in change { $0.speed = v } }; Text("×").foregroundStyle(.secondary) }
                    HStack(spacing: 4) { Text("Stands").fixedSize(); ExactField(value: q.hold, range: 0...Pace.longest) { v in change { $0.hold = v } }; Text("s").foregroundStyle(.secondary) }
                        .help("The clip stands on this picture for so long, then it goes on. Slow points before and after it make a soft stop.")
                    if n > 0 {
                        HStack(spacing: 4) {
                            Text("Softness").fixedSize(); if !narrow { Slider(value: Binding(get: { q.soft }, set: { v in change { $0.soft = (v * 100).rounded() / 100 } }), in: 0...1).frame(width: 80) }
                            ExactField(value: q.soft * 100, range: 0...100, width: 44) { v in change { $0.soft = v / 100 } }; Text("%").foregroundStyle(.secondary)
                        }
                        .help("How the speed comes to this point from the one before. 100: slowly, all the way. 0: a jump right at the point.")
                    }
                }
                .id(n)
                Button { model.removeSpeedPoint() } label: { Image(systemName: "trash") }.help("Remove the point (⌫)")
            } else {
                Text(p.isCurve ? "Click a point to set it" : "\(ExactField.write(p.even))× all the way. Add points to change it").foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { if let x = model.secondNow(i) { add(id, p, x) } } label: { if narrow { Image(systemName: "plus") } else { Label("Point", systemImage: "plus") } }
                .disabled(model.secondNow(i) == nil).help("Add a point at the playhead. A double click on the curve adds one there.")
            menu(i, l, p)
            if !inside { Button { model.openClip(id) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.buttonStyle(.borderless).help("Open the whole clip") }
            if !inside { Button { model.speedOpen = false } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close the curve") }
        }
        .lineLimit(1).font(.callout).frame(minWidth: 0, maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)      // always as high: the curve must not move under the pointer
    }

    private func setPoint(_ id: Layer.ID, _ p: Pace, _ n: Int, _ f: (inout Pace.Point) -> Void) { var p = p; f(&p.points[n]); model.setSpeed(id, p, keep: p.points[n].at) }

    private func add(_ id: Layer.ID, _ p: Pace, _ x: Double) {
        guard let (q, n) = SpeedPlot.adding(p, at: x) else { return }
        model.setSpeed(id, q, keep: x); model.speedPoint = n
    }

    private func menu(_ i: Int, _ l: Layer, _ p: Pace) -> some View {
        Menu("Curves") {
            ForEach(SpeedShapes.own, id: \.name) { s in Button(s.name) { model.giveSpeed(s.pace, to: [l.id]) } }
            if !shapes.isEmpty { Divider(); ForEach(shapes, id: \.name) { s in Button(s.name) { model.giveSpeed(s.pace, to: [l.id]) } } }
            Divider()
            Button("Save as a Preset…") {
                guard let n = model.askName("Save the curve as", "Save") else { return }
                store(shapes.filter { $0.name != n } + [(n, SpeedShapes.parts(p, of: model.curvePart(i)))])
            }
            .disabled(!p.isCurve)
            if !shapes.isEmpty { Menu("Delete a Preset") { ForEach(shapes, id: \.name) { s in Button(s.name) { store(shapes.filter { $0.name != s.name }) } } } }
            Divider()
            Button("Copy the Curve") { model.copySpeed(l.id) }.disabled(!p.isCurve)
            Button("Paste the Curve") { if let c = model.copiedSpeed { model.giveSpeed(c, to: [l.id]) } }.disabled(model.copiedSpeed == nil)
            if let n = model.speedPoint, n > 0, let soft = p.points[safe: n]?.soft {
                Button("This Softness for All Points") { var q = p; for k in q.points.indices { q.points[k].soft = soft }; model.setSpeed(l.id, q) }
            }
            Divider()
            BackwardsToggle(ids: [l.id], on: l.isBackwards)
            HoldLengthToggle(id: l.id, on: l.holdsLength)
            if !inside { Toggle("Show the Whole Clip", isOn: $wholeClip) }
            Button("No Curve, One Speed") { model.speedPoint = nil; model.setSpeed(l.id, Pace(even: 1)) }.disabled(!p.isCurve)
        }
        .fixedSize()
    }

    private func store(_ all: [SpeedShapes.Shape]) {
        do { try SpeedShapes.save(all, model.libraryDir); shapes = SpeedShapes.saved(model.libraryDir) } catch { model.alert("Couldn't save the curve", error.localizedDescription) }
    }
}

extension AppModel {
    func removeSpeedPoint() {
        guard let n = speedPoint, let l = selectedIndex.map({ scene.layers[$0] }), l.pace.points.indices.contains(n) else { return }
        var p = l.pace; let gone = p.points.remove(at: n); if p.points.isEmpty { p.even = gone.speed }
        speedPoint = nil; setSpeed(l.id, p)
    }
}

/// The curve itself, over pictures of the clip.
struct SpeedCanvas: View {
    let index: Int
    let layer: Layer
    let whole: Bool
    @EnvironmentObject var model: AppModel
    @State private var held: Held?
    @State private var strip: [NSImage] = []

    /// A drag: what it began with, and how far the pointer has come, counted slower with ⇧.
    struct Held { let point: Int?; let pace: Pace; let view: ClosedRange<Double>; var last = CGSize.zero, way = CGSize.zero }
    static let film: CGFloat = 38, side: CGFloat = 34

    private func view(_ shown: ClosedRange<Double>) -> ClosedRange<Double> {
        let file = model.fileLength(layer) ?? shown.upperBound
        if whole { return 0...max(file, 0.1) }
        let more = (shown.upperBound - shown.lowerBound) * 0.04
        return max(shown.lowerBound - more, 0)...max(min(shown.upperBound + more, file), shown.lowerBound + 0.1)
    }

    var body: some View {
        let shown = model.shownPart(index, in: model.scene), r = held?.view ?? view(shown), p = layer.pace
        GeometryReader { geo in
            let w = max(geo.size.width - Self.side, 10), h = max(geo.size.height - Self.film, 10), long = r.upperBound - r.lowerBound
            let x = { (s: Double) in CGFloat((p.back ? r.upperBound - s : s - r.lowerBound) / long) * w }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) { ForEach(strip.indices, id: \.self) { i in Image(nsImage: strip[i]).resizable().aspectRatio(contentMode: .fill).frame(width: w / CGFloat(strip.count), height: Self.film).clipped() } }
                    .frame(width: w, height: Self.film).background(Color.black.opacity(0.3)).offset(y: h)
                Canvas { c, _ in
                    c.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(.secondary.opacity(0.08)))
                    for v in SpeedPlot.lines { var l = Path(); let y = SpeedPlot.y(v, h); l.move(to: .init(x: 0, y: y)); l.addLine(to: .init(x: w, y: y)); c.stroke(l, with: .color(.secondary.opacity(v == 1 ? 0.7 : 0.25)), lineWidth: v == 1 ? 1 : 0.5) }
                    var l = Path(); for k in 0...Int(w) { let at = CGPoint(x: CGFloat(k), y: SpeedPlot.y(p.speed(at: p.back ? r.upperBound - Double(k) / Double(w) * long : r.lowerBound + Double(k) / Double(w) * long), h)); if k == 0 { l.move(to: at) } else { l.addLine(to: at) } }
                    c.stroke(l, with: .color(.purple), lineWidth: 2)
                    for e in [x(shown.lowerBound), x(shown.upperBound)].sorted().enumerated() {      // what is trimmed off
                        let cut = e.offset == 0 ? CGRect(x: 0, y: 0, width: max(e.element, 0), height: h + Self.film) : CGRect(x: e.element, y: 0, width: max(w - e.element, 0), height: h + Self.film)
                        c.fill(Path(cut), with: .color(.black.opacity(0.35)))
                    }
                    if let now = model.secondNow(index), r.contains(now) { c.fill(Path(CGRect(x: x(now) - 0.75, y: 0, width: 1.5, height: h + Self.film)), with: .color(.red)) }
                }
                .frame(width: w, height: h + Self.film)
                ForEach(p.points.indices.filter { p.points[$0].hold > 0 && r.contains(p.points[$0].at) }, id: \.self) { i in      // it stands here
                    Rectangle().fill(Color.orange).frame(width: 2, height: h + Self.film).position(x: x(p.points[i].at), y: (h + Self.film) / 2)
                }
                .allowsHitTesting(false)
                ForEach(p.points.indices, id: \.self) { i in
                    let q = p.points[i], on = model.speedPoint == i, at = CGPoint(x: x(q.at), y: SpeedPlot.y(q.speed, h))
                    if r.contains(q.at) {
                        Circle().fill(on ? Color.accentColor : q.hold > 0 ? .orange : .purple).overlay(Circle().stroke(.white, lineWidth: 1.5)).frame(width: on ? 13 : 10, height: on ? 13 : 10).position(at)
                        if on || p.points.count < 9 {
                            Text(ExactField.write(q.speed) + "×" + (q.hold > 0 ? "  ❚❚ \(ExactField.write(q.hold)) s" : "") + (on && held != nil ? "  \(String(format: "%.2f", q.at)) s" : "")).font(.system(size: on ? 11 : 9, weight: on ? .semibold : .regular)).monospacedDigit()
                                .padding(.horizontal, 4).padding(.vertical, 1).background(.regularMaterial, in: Capsule()).fixedSize()
                                .position(x: at.x.clamped(34, max(w - 34, 34)), y: at.y < 24 ? at.y + 18 : at.y - 18)
                        }
                    }
                }
                .allowsHitTesting(false)
                ForEach(SpeedPlot.lines, id: \.self) { v in Text(ExactField.write(v) + "×").font(.system(size: 9)).foregroundStyle(v == 1 ? .primary : .secondary).monospacedDigit().position(x: w + 17, y: SpeedPlot.y(v, h)) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in drag(g, w, h, view(shown), p) }.onEnded { _ in held = nil; model.speedOrigin = nil })
            .task(id: "\(model.clipFile(layer)?.path ?? "")|\(r.lowerBound)|\(r.upperBound)|\(Int(w / 60))|\(held != nil)|\(p.back)") { if held == nil { await film(r, max(Int(w / 60), 1), p.back) } }
        }
        .help("Drag a point, double-click to add one, ⇧ for a slow and exact drag, ⌘ to stick to the lines and to tenths of a second. A drag beside the points moves the playhead.")
    }

    private func drag(_ g: DragGesture.Value, _ w: CGFloat, _ h: CGFloat, _ now: ClosedRange<Double>, _ p: Pace) {
        let r = held?.view ?? now, long = r.upperBound - r.lowerBound, keys = NSEvent.modifierFlags, id = layer.id
        func second(_ x: CGFloat) -> Double { let q = Double((x / w).clamped(0, 1)) * long; return p.back ? r.upperBound - q : r.lowerBound + q }
        if held == nil {
            let at = g.startLocation
            func far(_ i: Int) -> CGFloat { hypot(CGFloat((p.back ? r.upperBound - p.points[i].at : p.points[i].at - r.lowerBound) / long) * w - at.x, SpeedPlot.y(p.points[i].speed, h) - at.y) }
            var n = p.points.indices.min { far($0) < far($1) }.flatMap { far($0) <= 14 ? $0 : nil }, p = p
            if n == nil, NSApp.currentEvent?.clickCount == 2, at.y <= h, let (q, k) = SpeedPlot.adding(p, at: second(at.x)) { p = q; n = k; model.setSpeed(id, q, keep: q.points[k].at) }
            held = Held(point: n, pace: p, view: r); model.speedPoint = n
            model.show(second: n.map { p.points[$0].at } ?? second(at.x), of: id); return
        }
        guard var k = held else { return }
        let slow: CGFloat = keys.contains(.shift) ? 0.1 : 1
        k.way.width += (g.translation.width - k.last.width) * slow; k.way.height += (g.translation.height - k.last.height) * slow; k.last = g.translation; held = k
        guard let n = k.point else { model.show(second: second(g.location.x), of: id); return }
        guard abs(k.way.width) + abs(k.way.height) > 1.5 || p != k.pace else { return }      // a click is not a drag
        let was = k.pace.points[n]
        var at = was.at + Double(k.way.width / w) * (p.back ? -long : long), v = was.speed * pow(SpeedPlot.high / SpeedPlot.low, -Double(k.way.height / h))
        if abs(k.way.height) < 0.5 { v = was.speed }
        if keys.contains(.command) {
            if let line = SpeedPlot.lines.min(by: { abs(SpeedPlot.y($0, h) - SpeedPlot.y(v, h)) < abs(SpeedPlot.y($1, h) - SpeedPlot.y(v, h)) }), abs(SpeedPlot.y(line, h) - SpeedPlot.y(v, h)) < 10 { v = line }
            at = (at * 10).rounded() / 10
        }
        let q = SpeedPlot.moved(k.pace, n, at: at, speed: v, within: 0...(model.fileLength(layer) ?? r.upperBound))
        if q != p { model.setSpeed(id, q, keep: q.points[n].at) }
    }

    private func film(_ r: ClosedRange<Double>, _ n: Int, _ back: Bool) async {
        guard let f = model.clipFile(layer) else { strip = []; return }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: f)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 160, height: 160)
        var out: [NSImage] = []
        for k in back ? Array((0..<n).reversed()) : Array(0..<n) {
            let t = r.lowerBound + (Double(k) + 0.5) / Double(n) * (r.upperBound - r.lowerBound)
            guard let im = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { continue }
            if Task.isCancelled { return }
            out.append(NSImage(cgImage: im, size: .zero))
        }
        strip = out
    }
}
