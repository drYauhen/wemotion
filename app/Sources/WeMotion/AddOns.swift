import SwiftUI

// The inspector has two halves. On top is what a thing cannot be without: its file or text, its size, place and time (Inspector.swift).
// Below is what was added to it, and + Add with all the rest. Both come from `AddOn.all`: one list for pictures, videos, texts, slides and
// the project, in which every section says what it is for, which keys of the file are its own, and what it begins with.
// A new feature is one more entry here. It is then found under + Add and seen on the panel only where it was added.
//
// A section is on the panel when its keys are in the file. The power sign (the eye only hides while working, Locks.swift) moves them to `switched_off` (of what is in a slide: `inside_off`),
// where the engine does not look, and back; Delete Section, behind the three dots, removes them.

/// What the inspector shows: a layer, or with `layer == nil` what is open, a slide or the project.
@MainActor
struct Subject {
    let model: AppModel
    let layer: Layer?
    let d: Dict                       // as it is now: the thing itself and its place
    let content: Dict                 // and, of a slide or the project, what is in it
    let place: Binding<Dict>
    let inside: Binding<Dict>

    init(_ model: AppModel, layer id: Layer.ID?) {
        self.model = model
        layer = id.flatMap { id in model.scene.layers.first { $0.id == id } }
        place = id.map(model.layerBinding) ?? model.openLayerBinding
        if let id, layer?.isSlide == true {
            inside = Binding(get: { model.scene.layers.first { $0.id == id }.map { model.scene.opened($0).props } ?? [:] },
                             set: { v in model.inside(id) { $0.props = v } })
        } else {
            inside = id == nil ? Binding(get: { model.scene.props }, set: { model.scene.props = $0 }) : .constant([:])
        }
        d = place.wrappedValue; content = inside.wrappedValue
    }

    var type: String { layer?.type ?? "" }
    var isProject: Bool { layer == nil && model.openLayer == nil }
    /// A slide from outside or inside, or the project: it has things in it.
    var holds: Bool { layer == nil || type == "slide" }
    func isOne(of types: String...) -> Bool { types.contains(type) }
    /// It is put somewhere on the picture, moves and has a look.
    var isPlaced: Bool { isOne(of: "text", "image", "video", "svg", "shape", "slide", "ribbon") }
    var isPanel: Bool { layer.map(model.scene.isPanel) ?? false }
    var isScreen: Bool { model.scene.behavior == "carousel" && (layer.map(model.scene.isPlaced) ?? false) }
    var isInRelay: Bool { layer != nil && model.scene.behavior == "relay" && d["in_relay"]?.string != "still" }
    var box: LayerBox? { layer == nil ? nil : model.selectedIndex.flatMap { model.layout[safe: $0] } }

    /// With what is switched off, as if it was on.
    var full: Dict { d.merging(d[AddOn.off]?.object ?? [:]) { $1 } }
    var isSheet: Bool { !FigureSheet.windows(d).isEmpty }
}

@MainActor
struct AddOn: Identifiable {
    enum Group: String, CaseIterable { case inside = "Inside", shape = "Shape", look = "Look", motion = "Motion", effects = "Effects", template = "Template" }
    enum State { case absent, on, off }
    /// One line under + Add. Most sections have one, Behavior has one for each behavior, Effects one for each effect.
    struct Choice { let title: String, help: String, start: (Subject) -> Void }

    nonisolated static let off = "switched_off", insideOff = "inside_off"

    let id: String
    let group: Group
    let title: String
    let help: String
    let keys: [String]                                        // it is there when one of them is
    var mine: (JSONValue) -> Bool = { _ in true }             // else the key says something of somebody else
    var along: (Dict) -> [String] = { _ in [] }               // more keys that go and come back with them
    let fits: (Subject) -> Bool
    var heading: ((Subject) -> String)? = nil
    var unused: (Subject) -> String? = { _ in nil }           // why it does nothing here; it is not offered then
    var usual: (Dict) -> Bool = { _ in false }                // it is on when the file says nothing
    var none: JSONValue? = nil                                // what says "no" to the usual
    var given: (Subject) -> Bool = { _ in false }             // there is something to show that is not its own
    var several = false                                       // more can be added when it is there already
    var choices: ((Subject) -> [Choice])? = nil
    var start: (Subject) -> Void = { _ in }
    let rows: (Subject) -> AnyView

    static func isContent(_ key: String) -> Bool { SceneDoc.contentKeys.contains(key) }

    func state(_ s: Subject) -> State {
        if keys.contains(where: { k in (Self.isContent(k) ? s.content[Self.insideOff] : s.d[Self.off])?.object?[k].map(mine) ?? false }) { return .off }
        if keys.contains(where: { k in (Self.isContent(k) ? s.content : s.d)[k].map { $0 != none && mine($0) } ?? usual(s.d) }) { return .on }
        return .absent
    }
    func isShown(_ s: Subject) -> Bool { fits(s) && (state(s) != .absent || given(s)) }
    func isOffered(_ s: Subject) -> Bool { fits(s) && unused(s) == nil && (several || state(s) == .absent) }
    func offers(_ s: Subject) -> [Choice] { choices?(s) ?? [Choice(title: title, help: help, start: start)] }

    /// The power sign: what is switched off keeps its settings.
    func turn(_ on: Bool, _ s: Subject) {
        change(s) { d, k, off in
            var kept = d[off]?.object ?? [:]
            if on { if let v = kept.removeValue(forKey: k) { d[k] = v } }
            else { kept[k] = d[k] ?? (keys.contains(k) && usual(d) ? .object([:]) : nil); d[k] = keys.contains(k) ? none : nil }
            d[off] = kept.isEmpty ? nil : .object(kept)
        }
    }

    /// Delete Section.
    func remove(_ s: Subject) {
        change(s) { d, k, off in
            var kept = d[off]?.object ?? [:]; kept[k] = nil; d[off] = kept.isEmpty ? nil : .object(kept)
            d[k] = nil
            if keys.contains(k), usual(d) { d[k] = none }
        }
    }

    func add(_ c: Choice, to s: Subject) {
        if state(s) == .off { turn(true, s) }
        c.start(s)
    }

    /// What was switched off, and does not fit any more.
    static func forget(_ key: String, _ d: inout Dict) {
        guard var kept = d[off]?.object else { return }
        kept[key] = nil; d[off] = kept.isEmpty ? nil : .object(kept)
    }

    private func change(_ s: Subject, _ f: (inout Dict, String, String) -> Void) {
        var d = s.d, content = s.content
        for k in keys + along(s.full) { if Self.isContent(k) { f(&content, k, Self.insideOff) } else { f(&d, k, Self.off) } }
        if d != s.d { s.place.wrappedValue = d }
        if content != s.content { s.inside.wrappedValue = content }
    }
}

// MARK: - All of them, in the order of the panel

extension AddOn {
    private static func put(_ key: String, _ v: JSONValue) -> (Subject) -> Void { { $0.place.wrappedValue[key] = v } }

    private static func motion(_ key: String, _ title: String, _ help: String, _ kind: AnimFields.Kind, _ preset: String, fits: @escaping (Subject) -> Bool,
                               unused: @escaping (Subject) -> String?) -> AddOn {
        AddOn(id: key, group: .motion, title: title, help: help, keys: [key], fits: fits,
              heading: { s in kind != .transition && s.type == "image" && !s.isSheet && s.d["pieces"] == nil && s.place.regionCount > 0 ? "\(title) — all regions" : title },
              unused: unused, start: { AnimFields.set(preset, key, kind, s: $0) }, rows: { AnyView(AnimFields(key: key, kind: kind, d: $0.place)) })
    }

    static let all: [AddOn] = [
        // what is in a slide or the project
        AddOn(id: "song", group: .inside, title: "Song", help: "Attach a song: its beats, sections and words are there for everything inside. For music that is only heard, drop the file on the timeline", keys: ["music"], fits: \.holds,
              start: { $0.inside.wrappedValue["music"] = .object([:]) }, rows: { AnyView(SongFields(layer: $0.layer)) }),
        AddOn(id: "colors", group: .inside, title: "Colors", help: "Six colors by what they do: main, bright, warm, dark, cool, light. Whatever takes them by name changes with them", keys: ["colors"], fits: \.holds,
              start: { s in s.inside.wrappedValue["colors"] = .object(Roles.now.mapValues { .string($0) }) }, rows: { AnyView(RoleColorsFields(props: $0.inside)) }),
        AddOn(id: "behavior", group: .inside, title: "Behavior", help: "", keys: ["panels", "living_frame", "carousel", "relay", "collage"], fits: \.holds,
              heading: { $0.layer == nil ? "Behavior of \($0.model.openName)" : "Behavior" },
              choices: { s in BehaviorFields.kinds(project: s.isProject).map { kind, help in
                  Choice(title: SceneDoc.title(kind), help: help) { $0.model.setBehavior(kind, of: $0.layer?.id) }
              } },
              rows: { AnyView(BehaviorFields(layer: $0.layer, props: $0.inside)) }),
        AddOn(id: "inside_effects", group: .inside, title: "Effects on Everything Inside", help: "Each layer inside gets them", keys: ["inside_effects"], fits: \.holds,
              start: { $0.inside.wrappedValue["inside_effects"] = .array([]) },
              rows: { AnyView(EffectRows(inside: true, of: $0.layer?.id, d: $0.inside)) }),

        // which shape it has and what it is divided into
        AddOn(id: "outline", group: .shape, title: "Cut Out", help: "Only the figure, without its background, or a circle, a heart, any figure of the library", keys: ["outline"], fits: { $0.isOne(of: "image", "video", "slide") },
              unused: { $0.isSheet ? "The poses are cut out of the picture already." : nil },
              start: { s in put("outline", s.isOne(of: "slide") ? .object(["mask": .string("form"), "form": .string("circle")]) : .object(["mask": .string("auto")]))(s) }, rows: { AnyView(CutoutFields(d: $0.place)) }),
        AddOn(id: "figures", group: .shape, title: "Poses in the Picture", help: "One picture with the same figure in several poses side by side: they are shown one after another", keys: ["figures"],
              along: { FigureSheet.windows($0).isEmpty ? [] : ["end", "poses", "pose_beats", "jitter"] }, fits: { $0.isOne(of: "image") },
              start: { s in put("figures", .array([]))(s); if let id = s.layer?.id { s.model.findFigures(id) } }, rows: { AnyView(FigureFields(d: $0.place)) }),
        AddOn(id: "pieces", group: .shape, title: "Pieces", help: "Torn by hand or broken like a mosaic, every piece moves on its own", keys: ["pieces"], fits: { $0.isOne(of: "image") },
              unused: { $0.isSheet ? "Not used while the picture is a row of poses." : nil },
              start: put("pieces", .object(["count": .number(26), "style": .string("torn")])), rows: { AnyView(PiecesFields(d: $0.place)) }),
        AddOn(id: "slices", group: .shape, title: "Slices", help: "Cut along straight lines into parts that move apart from each other", keys: ["guides"], along: { _ in ["regions"] }, fits: { $0.isOne(of: "image") },
              unused: { $0.isSheet ? "Not used while the picture is a row of poses." : $0.d["pieces"] != nil ? "Not used while the picture is in pieces." : nil },
              start: { $0.place.addGuide(.h) }, rows: { AnyView(SlicesFields(d: $0.place)) }),

        AddOn(id: "inset", group: .shape, title: "Inset", help: "Seen through a window that lies over the others: a circle, a cloud, a magnifying glass. It can show another panel", keys: ["inset"], fits: { $0.isOne(of: "slide") },
              unused: { $0.d["strip"] != nil ? "Not used in a running strip." : nil },
              start: { s in var d = s.place.wrappedValue; for k in ["in_panels", "in_carousel", "gap", "scale"] { d[k] = nil }; d["inset"] = .object([:]); s.place.wrappedValue = d },
              rows: { AnyView(InsetFields(id: $0.layer?.id, d: $0.place)) }),

        // how it looks
        AddOn(id: "edge", group: .look, title: "Edge", help: "Torn paper, scissors, a line, film, flowers, any figures", keys: ["edge"], fits: { $0.isPlaced && !$0.isOne(of: "text", "ribbon") },
              start: put("edge", .object(["kind": .string("torn")])), rows: { AnyView(LayerEdgeFields(d: $0.place)) }),
        AddOn(id: "ground_shadow", group: .look, title: "Shadow", help: "On what lies below it", keys: ["ground_shadow"], fits: \.isPlaced,
              usual: ShadowFields.usual, none: .bool(false), start: put("ground_shadow", .object([:])), rows: { AnyView(ShadowFields(d: $0.place)) }),
        AddOn(id: "bubble", group: .look, title: "Speech Bubble", help: "The words stand in a bubble that grows with them, its tail points at the one who speaks", keys: ["bubble"], fits: { $0.isOne(of: "text") },
              start: { s in var d = s.place.wrappedValue; AppModel.bubble(&d); s.place.wrappedValue = d }, rows: { AnyView(BubbleFields(d: $0.place)) }),
        AddOn(id: "stroke", group: .look, title: "Stroke", help: "A line around the letters", keys: ["stroke"], fits: { $0.isOne(of: "text") },
              start: put("stroke", .object(["width": .number(8), "color": .string("#1B1B2F")])), rows: { AnyView(StrokeFields(d: $0.place)) }),
        AddOn(id: "shadow", group: .look, title: "Letter Shadow", help: "Every letter has its own, close behind it", keys: ["shadow"], fits: { $0.isOne(of: "text") },
              start: put("shadow", .object(["offset": .array([.number(8), .number(10)]), "blur": .number(6), "opacity": .number(0.5), "color": .string("#000000")])),
              rows: { AnyView(LetterShadowFields(d: $0.place)) }),

        // how it moves
        tie,
        AddOn(id: "transition", group: .motion, title: "Transition from the One Before", help: "How it takes over from what ends on its track where it starts", keys: ["transition"], fits: \.isPlaced,
              unused: { s in s.isScreen ? "Not used here: the carousel brings the screens." : s.type == "slide" || s.layer.map(s.model.canTakeOver) ?? false ? nil : "Nothing on its track ends where it starts." },
              start: { s in if let id = s.layer?.id { s.model.setTransition(id, "fade") } }, rows: { AnyView(AnimFields(key: "transition", kind: .transition, d: $0.place)) }),
        motion("in", "In", "How it comes", .enter, "fade", fits: \.isPlaced, unused: comesByItself),
        motion("idle", "Idle", "What it does while it is there", .idle, "float", fits: \.isPlaced, unused: { $0.isInRelay ? comesByItself($0) : nil }),
        motion("out", "Out", "How it goes", .out, "fade", fits: \.isPlaced, unused: comesByItself),
        AddOn(id: "stop_motion", group: .motion, title: "Stop Motion", help: "It moves in steps, a few a second or on the beat, like a film shot by hand", keys: ["poses", "pose_beats"], along: { _ in ["jitter"] },
              fits: { $0.isOne(of: "image", "video") && FigureSheet.windows($0.full).isEmpty },      // else it stands with the poses
              start: put("poses", .number(12)), rows: { AnyView(PoseRhythm(d: $0.place)) }),
        AddOn(id: "strip", group: .motion, title: "Running Strip", help: "Repeated again and again in a row that never ends", keys: ["strip"], fits: { $0.isOne(of: "slide") },
              unused: { $0.isPanel ? "Not used in a panel." : $0.isScreen ? "Not used in a screen of the carousel." : nil },
              start: { StripFields.start($0) }, rows: { AnyView(StripFields(d: $0.place)) }),
        AddOn(id: "animate", group: .motion, title: "Elements", help: "Parts inside the drawing move on their own", keys: ["animate"], fits: { $0.isOne(of: "svg") },
              start: put("animate", .array([])), rows: { AnyView(SvgTrackFields(d: $0.place)) }),

        // what happens to it
        AddOn(id: "effects", group: .effects, title: "Effects", help: "", keys: ["effects"], fits: { $0.isPlaced || $0.isOne(of: "lyrics", "flight") },
              given: { !EffectRows.given($0.d, $0.model).isEmpty || $0.box?.implied != nil }, several: true,
              choices: { EffectRows.offers(EffectList(model: $0.model, d: $0.place), $0.box?.moments) },
              rows: { AnyView(EffectRows(d: $0.place)) }),
        AddOn(id: "points", group: .effects, title: "Points", help: "Named places on the figure, a hand or a heel, where effects can start", keys: ["points"], fits: { FigurePoints.kinds.contains($0.type) },
              start: put("points", .object([:])), rows: { AnyView(PointsFields(d: $0.place)) }),

        AddOn(id: "role", group: .template, title: "Role in a Style", help: "What it is for in the picture: background, floor, figure, word... A slide can then change its style as a whole", keys: ["role"],
              fits: { $0.isPlaced || $0.isOne(of: "lyrics") },
              start: { $0.place.wrappedValue["role"] = .string($0.layer.flatMap($0.model.guessRole) ?? "ornament") }, rows: { AnyView(RoleFields(d: $0.place)) }),
        AddOn(id: "place", group: .template, title: "Place in a Template", help: "Another picture, video or text can be put here", keys: ["place"], fits: { $0.layer?.canBePlace ?? false },
              start: put("place", .object([:])), rows: { AnyView(TemplateFields(d: $0.place)) }),
    ]

    private static func comesByItself(_ s: Subject) -> String? {
        s.isInRelay ? "Not used here: the relay brings the layer in and takes it away." : s.isScreen ? "Not used here: the carousel brings the screens." : nil
    }
}

// MARK: - On the panel

/// Everything that was added, and + Add.
struct AddOnSections: View {
    var layer: Layer.ID? = nil      // nil: what is open
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = Subject(model, layer: layer)
        ForEach(AddOn.all.filter { $0.isShown(s) }) { a in
            let state = a.state(s), why = a.unused(s), title = a.heading?(s) ?? a.title
            Section {
                if let why { Text(why).font(.caption).foregroundStyle(.secondary) }
                else if state == .off && !a.given(s) { Text("Switched off. Its settings are kept.").font(.caption).foregroundStyle(.secondary) }
                else { a.rows(s) }
            } header: {
                HStack(spacing: 10) {
                    Text(title).foregroundStyle(state == .off ? .secondary : .primary)
                    Spacer()
                    if state != .absent {
                        Button { a.turn(state == .off, s) } label: { Image(systemName: "power").foregroundStyle(state == .off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor)) }
                            .help(state == .off ? "Switch it on again" : "Switch it off for a while. Its settings are kept.")
                            .accessibilityLabel("\(state == .off ? "Switch On" : "Switch Off") \(title)")
                        DotsMenu(of: title) { Button("Delete Section", role: .destructive) { a.remove(s) } }
                    }
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        if AddOn.all.contains(where: { $0.fits(s) }) { Section { AddButton(layer: layer) } }
    }
}

struct AddButton: View {
    let layer: Layer.ID?
    @EnvironmentObject var model: AppModel
    @State private var open = false

    var body: some View {
        Button { open = true } label: { Label("Add", systemImage: "plus").frame(maxWidth: .infinity) }
            .controlSize(.large)
            .help("Everything else that can be done with it")
            .popover(isPresented: $open, arrowEdge: .leading) { AddList(layer: layer) { open = false }.environmentObject(model) }
            .onAppear { EffectCatalog.shared.load(model) }
    }
}

/// What can still be added, by groups. Typing looks through names and explanations, Return takes the first one.
struct AddList: View {
    let layer: Layer.ID?
    let close: () -> Void
    @EnvironmentObject var model: AppModel
    @ObservedObject private var catalog = EffectCatalog.shared
    @State private var words = ""
    @State private var over: String?
    @FocusState private var typing: Bool

    struct Line: Identifiable { let id: String; let addOn: AddOn; let choice: AddOn.Choice }

    static func lines(_ s: Subject, _ words: String = "") -> [(group: AddOn.Group, lines: [Line])] {
        let parts = words.split(separator: " ")
        return AddOn.Group.allCases.compactMap { g in
            let l = AddOn.all.filter { $0.group == g && $0.isOffered(s) }.flatMap { a in a.offers(s).map { Line(id: a.id + "/" + $0.title, addOn: a, choice: $0) } }
                .filter { l in parts.allSatisfy { "\(l.choice.title) \(l.choice.help) \(g.rawValue)".localizedCaseInsensitiveContains($0) } }
            return l.isEmpty ? nil : (g, l)
        }
    }

    var body: some View {
        let s = Subject(model, layer: layer), groups = Self.lines(s, words)
        VStack(alignment: .leading, spacing: 0) {
            TextField("Search", text: $words).textFieldStyle(.roundedBorder).focused($typing).padding(12)
                .onSubmit { if let l = groups.first?.lines.first { take(l, s) } }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.group) { g in
                        Text(g.group.rawValue).font(.caption.bold()).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 10)
                        ForEach(g.lines) { l in
                            Button { take(l, s) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(l.choice.title)
                                    if !l.choice.help.isEmpty { Text(l.choice.help).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6).fill(over == l.id ? Color.accentColor.opacity(0.18) : .clear)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).onHover { over = $0 ? l.id : over == l.id ? nil : over }
                        }
                    }
                    if groups.isEmpty { Text("Nothing like that").foregroundStyle(.secondary).padding(8) }
                }
                .padding(.horizontal, 6).padding(.bottom, 10)
            }
        }
        .frame(width: 330, height: 480)
        .onAppear { typing = true }
    }

    private func take(_ l: Line, _ s: Subject) { close(); l.addOn.add(l.choice, to: s) }
}
