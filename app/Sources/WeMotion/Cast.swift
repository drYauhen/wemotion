import SwiftUI
import AppKit

// MARK: - Words & roles: which role each sung word plays (motion/lyrics.py cast_table)
//
// The engine computes every word's role from the layer's `cast:` rules, the `hero:` list and per-word overrides
// (`words: {L24.W6: {role: hero}}`). Here you see the result and change it: one word (a hand override) or every
// form of a word (a new cast rule). The look then decides how each role is drawn.

struct CastWord: Identifiable, Equatable {
    let id: String
    let text: String
    let core: String?
    let role: String
    let why: String?
    var bg: String? = nil
    var fg: String? = nil
    var dots = false
    var emphasis = false
}

struct CastLine: Identifiable, Equatable {
    let id: String
    let kind: String
    let section: String?
    let n: Int?
    let words: [CastWord]
    // how the line is shown (motion/scroll.py): nil scroll = plates
    var scroll: String? = nil
    var mode: String? = nil
    var suggest: String? = nil
    var rushed = false
    // around a figure (motion/around.py): the first word on its right
    var around = false
    var breakAt: String? = nil
    var divider: String? = nil
    var sectionKind: String? = nil
}

struct CastRule: Identifiable, Equatable {
    let id: Int
    let summary: String
    let role: String
    let why: String
    let fromHeroList: Bool
    var idle = false      // changes no word: later rules say something else everywhere
}

final class CastState: ObservableObject {
    @Published var lines: [CastLine] = []
    @Published var rules: [CastRule] = []
    @Published var roles: [String] = []
    @Published var lookRoles: [String] = []
    @Published var error: String?
}

enum RoleColor {
    static func of(_ role: String) -> Color {
        switch role {
        case "body": return .gray
        case "hero": return .orange
        case "backing": return .teal
        case "name": return .purple
        case "shout": return .red
        case "accent": return .pink
        case "title": return .blue
        case "whisper": return .mint
        default:
            let hues: [Color] = [.green, .indigo, .brown, .cyan, .yellow]
            return hues[abs(role.hashValue) % hues.count]
        }
    }
}

struct RoleSample: Equatable {
    let base: String
    let own: Bool
    let images: [NSImage]
}

struct CastBrowser: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var st = CastState()
    @AppStorage("castView") private var view = "roles"

    // edits are a draft until Save; undo/redo walk through the draft's history
    @State private var original: Dict?
    @State private var draft: Dict?
    @State private var history: [Dict] = []
    @State private var future: [Dict] = []
    @State private var samples: [String: RoleSample] = [:]
    @State private var confirmSave = false
    @State private var confirmClose = false
    @State private var showOtherRoles = false

    static func open() { NotificationCenter.default.post(name: .openCast, object: nil) }

    private var layerID: Layer.ID? { model.lyricsLayerID }
    private var stored: Dict { layerID.map { model.layerBinding($0).wrappedValue } ?? [:] }
    private var current: Dict { draft ?? stored }
    private var dirty: Bool { draft != nil && draft != original }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let e = st.error { Text(e).foregroundStyle(.red).padding() }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    legend
                    if !st.rules.isEmpty { rulesView }
                    Picker("", selection: $view) {
                        Text("Roles").tag("roles")
                        Text("Colors").tag("colors")
                    }
                    .pickerStyle(.segmented).frame(width: 180)
                    .help("Roles: who plays what. Colors: the plate and text colors each word gets (no fonts or sizes).")
                    .padding(.top, 4)
                    linesView
                }
                .padding()
            }
        }
        .frame(minWidth: 860, idealWidth: 960, minHeight: 620, idealHeight: 800)
        .interactiveDismissDisabled(dirty)
        .onAppear {
            original = stored; draft = stored
            reload()
            tidy()
        }
        .confirmationDialog("Save the role changes to the project?", isPresented: $confirmSave) {
            Button("Save") { save() }
            Button("Keep Editing", role: .cancel) {}
        } message: { Text("The animation will use the new roles and line styles.") }
        .confirmationDialog("You have unsaved role changes.", isPresented: $confirmClose) {
            Button("Save and Close") { save(); dismiss() }
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Words & Roles").font(.title2).fontWeight(.semibold)
            if dirty { Text("edited").font(.caption).padding(.horizontal, 6).background(Color.orange.opacity(0.25), in: Capsule()) }
            Spacer()
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .keyboardShortcut("z", modifiers: .command).disabled(history.isEmpty).help("Undo (⌘Z)")
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(future.isEmpty).help("Redo (⇧⌘Z)")
            Button("Cancel") { cancel() }.disabled(!dirty).help("Drop all changes since the last save")
            Button("Save") { confirmSave = true }.disabled(!dirty).keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
            Button("Close") { if dirty { confirmClose = true } else { dismiss() } }
                .keyboardShortcut(.cancelAction)
        }
        .padding()
    }

    // MARK: legend: every role with the plates it can get

    private var usage: [String: Int] {
        var n: [String: Int] = [:]
        for L in st.lines { for w in L.words { n[w.role, default: 0] += 1 } }
        return n
    }

    private var legend: some View {
        let used = usage
        let main = st.roles.filter { st.lookRoles.contains($0) || used[$0] != nil }
        let other = st.roles.filter { !main.contains($0) }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Roles and their plates").font(.headline)
            ForEach(main, id: \.self) { r in roleRow(r, count: used[r] ?? 0) }
            if !other.isEmpty {
                DisclosureGroup(isExpanded: $showOtherRoles) {
                    ForEach(other, id: \.self) { r in roleRow(r, count: 0) }
                } label: {
                    Text("More roles you can use (\(other.count))").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func roleRow(_ r: String, count: Int) -> some View {
        let smp = samples[r]
        return HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 5) {
                Circle().fill(RoleColor.of(r)).frame(width: 9, height: 9)
                Text(r).font(.callout.weight(.semibold))
            }
            .frame(width: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                if let b = smp?.base, b != r { Text("drawn like \(b)").font(.caption2).foregroundStyle(.secondary) }
                Text(count == 0 ? "not used" : "\(count) word\(count == 1 ? "" : "s")").font(.caption2).foregroundStyle(.secondary)
                if let n = smp?.images.count, n > 1 { Text("\(n) color variants").font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(width: 110, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array((smp?.images ?? []).enumerated()), id: \.offset) { _, img in
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(height: 30)
                    }
                    if smp == nil { ProgressView().controlSize(.small) }
                }
            }
        }
    }

    // MARK: rules

    private var rulesView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cast rules (in order, later ones win)").font(.headline)
            ForEach(st.rules) { r in
                HStack(spacing: 8) {
                    Text(r.role).font(.caption.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(r.idle ? Color.secondary.opacity(0.15) : RoleColor.of(r.role).opacity(0.3), in: Capsule())
                    Text(r.summary).font(.callout).lineLimit(2)
                    if r.idle {
                        Text("no effect").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 1)
                            .overlay(Capsule().stroke(Color.secondary.opacity(0.5)))
                            .help("No word gets its role from this rule: other rules or single words decide everywhere. Without it nothing changes.")
                    }
                    Text(r.why).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if !r.fromHeroList {
                        Button { deleteRule(r.id) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Delete this rule")
                    }
                }
                .foregroundStyle(r.idle ? .secondary : .primary)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: lyrics

    private var linesView: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(st.lines.enumerated()), id: \.element.id) { i, L in
                if i == 0 || st.lines[i - 1].section != L.section || st.lines[i - 1].n != L.n {
                    Text([L.section ?? "—", L.n.map { "#\($0)" }].compactMap { $0 }.joined(separator: " "))
                        .font(.headline).padding(.top, 8)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L.id).font(.caption2).monospaced().foregroundStyle(.tertiary).frame(width: 42, alignment: .trailing)
                    HStack(spacing: 4) {
                        if L.kind == "lead" && L.suggest != nil {
                            LineStyleMenu(line: L, own: LineStyle.line(current, L.id), differs: LineStyle.differs(current, L.id, L.sectionKind)) { m in
                                edit { d in LineStyle.setLine(&d, L.id, m); if m == "around" { model.chooseFigure(&d) } }
                            }
                            if L.around { LineFigureMenu(line: L, d: current) { edit($0) } }
                            LinePlaceMenu(id: L.id, d: current, names: model.scene.allZoneNames) { edit($0) }
                        }
                    }
                    .frame(width: 168, alignment: .leading)
                    FlowRow(spacing: 4) {
                        if L.kind == "backing", let w0 = L.words.first {
                            chip(CastWord(id: L.id, text: "(" + w0.text + ")", core: nil, role: w0.role, why: w0.why,
                                          bg: w0.bg, fg: w0.fg, dots: w0.dots, emphasis: true))
                        } else {
                            ForEach(L.words) { w in
                                if L.around, w.id != L.words.first?.id {
                                    BreakMark(on: w.id == L.breakAt, byHand: current["lines"]?.object?[L.id]?.object?["break"] != nil) {
                                        let own = current["lines"]?.object?[L.id]?.object?["break"]?.string
                                        edit { LineStyle.setBreak(&$0, L.id, own == w.id ? nil : w.id) }
                                    }
                                }
                                chip(w)
                            }
                        }
                    }
                }
            }
        }
    }

    @State private var picked: String?

    private func chip(_ w: CastWord) -> some View {
        Button { picked = w.id } label: {
            if view == "colors" {
                Text(w.text).font(.callout.weight(w.emphasis ? .heavy : .semibold)).italic(w.emphasis)
                    .foregroundStyle(Color(hex: w.fg ?? "#000000"))
            } else {
                Text(w.text).font(.callout)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, view == "colors" && w.emphasis ? 9 : 6).padding(.vertical, view == "colors" && w.emphasis ? 4 : 2)
        .background {
            if view == "colors" {
                RoundedRectangle(cornerRadius: w.emphasis ? 7 : 4)
                    .fill(w.bg.map { Color(hex: $0) } ?? Color.clear)
                    .overlay { if w.dots { DotsPattern().clipShape(RoundedRectangle(cornerRadius: w.emphasis ? 7 : 4)) } }
                    .shadow(color: .black.opacity(w.bg == nil ? 0 : 0.25), radius: 0, x: 2, y: 2)
            } else {
                RoundedRectangle(cornerRadius: 4).fill(RoleColor.of(w.role).opacity(w.role == "body" ? 0.12 : 0.45))
            }
        }
        .overlay { if picked == w.id { RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor, lineWidth: 2) } }
        .help("\(w.id) · \(w.role)" + (w.why.map { " — \($0)" } ?? ""))
        .popover(isPresented: Binding(get: { picked == w.id }, set: { if !$0 { picked = nil } }), arrowEdge: .bottom) {
            WordRolePicker(word: w, roles: st.roles, detailed: view == "colors", layer: current,
                           onWord: { r in picked = nil; setWord(w.id, r) },
                           onEvery: { r in picked = nil; if let c = w.core { addRule(c, r) } },
                           onOther: { every in picked = nil; if let r = askRole() { if every, let c = w.core { addRule(c, r) } else { setWord(w.id, r) } } })
                .environmentObject(model)
        }
    }

    private func askRole() -> String? {
        model.askText("Role", info: "Any name. A look without a recipe for it draws it like a related role (or body).",
                      value: "accent")?.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "_")
    }

    // MARK: draft, undo, save

    private func edit(_ f: (inout Dict) -> Void) {
        var d = current
        history.append(d); future.removeAll()
        f(&d)
        draft = d
        reload()
    }

    private func undo() {
        guard let prev = history.popLast() else { return }
        future.append(current); draft = prev; reload()
    }

    private func redo() {
        guard let next = future.popLast() else { return }
        history.append(current); draft = next; reload()
    }

    private func cancel() {
        draft = original; history.removeAll(); future.removeAll(); reload()
    }

    private func save() {
        guard let id = layerID, let d = draft else { return }
        model.layerBinding(id).wrappedValue = d
        guard stored == d else { st.error = "Not saved: the lyrics, or the slide around them, are locked. Unlock them and save again."; return }
        original = d
    }

    private func setWord(_ wid: String, _ role: String?) {
        edit { d in
            var words = d["words"]?.object ?? [:]
            var w = words[wid]?.object ?? [:]
            w["hero"] = nil
            w["role"] = role.map { .string($0) }
            w["why"] = nil
            words[wid] = w.isEmpty ? nil : .object(w)
            d["words"] = words.isEmpty ? nil : .object(words)
        }
    }

    /// One rule for the same words in the same place: the engine puts this one in place of the older, or needs none (set_rule in motion/lyrics.py).
    private func addRule(_ core: String, _ role: String) {
        let rule: Dict = ["match": .array([.string(core)]), "role": .string(role), "why": .string("set by hand")]
        rules(with: rule) { d in edit { $0["cast"] = d } }
    }

    /// Rules that were said twice, from before. The words keep their roles, so this is not a change to save.
    private func tidy() {
        rules(with: nil) { cast in
            guard history.isEmpty, !dirty, cast != current["cast"] else { return }
            var d = current; d["cast"] = cast
            original = d; draft = d; reload()
        }
    }

    private func rules(with rule: Dict?, then: @escaping (JSONValue?) -> Void) {
        guard let song = songPath else { return }
        Task { @MainActor in
            do {
                while true {
                    let before = current
                    var req: [String: Any] = ["cmd": "cast_rule", "layer": JSONValue.object(before).any, "song": song]
                    if let rule { req["rule"] = JSONValue.object(rule).any }
                    let cast = JSONValue(any: try await model.server.call(req)["cast"])
                    guard current == before else { continue }     // changed meanwhile
                    then(cast.array?.isEmpty == false ? cast : nil); return
                }
            } catch { st.error = error.localizedDescription }
        }
    }

    private var songPath: String? {
        guard let rel = model.musicBlock?["song"]?.string else { return nil }
        return rel.hasPrefix("/") ? rel : (model.assetBase ?? model.root).appendingPathComponent(rel).path
    }

    /// Rule ids count the hero list first (engine order); cast rules follow.
    private func deleteRule(_ id: Int) {
        let offset = (current["hero"]?.array?.isEmpty == false) ? 1 : 0
        edit { d in
            var cast = d["cast"]?.array ?? []
            let k = id - offset
            if cast.indices.contains(k) { cast.remove(at: k) }
            d["cast"] = cast.isEmpty ? nil : .array(cast)
        }
    }

    // MARK: load

    private func reload() {
        guard let song = songPath else { st.error = "This project has no song."; return }
        let layerAny = JSONValue.object(current).any
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-roles").path
        Task { @MainActor in
            do {
                let r = try await model.server.call(["cmd": "cast", "layer": layerAny, "song": song, "size": [model.scene.width, model.scene.height]])
                st.error = nil
                st.lookRoles = r["look_roles"] as? [String] ?? []
                st.lines = (r["lines"] as? [[String: Any]] ?? []).map { L in
                    CastLine(id: L["id"] as? String ?? "", kind: L["kind"] as? String ?? "lead",
                             section: L["section"] as? String, n: L["n"] as? Int,
                             words: (L["words"] as? [[String: Any]] ?? []).map {
                                 CastWord(id: $0["id"] as? String ?? "", text: $0["text"] as? String ?? "",
                                          core: $0["core"] as? String, role: $0["role"] as? String ?? "body",
                                          why: $0["why"] as? String, bg: $0["bg"] as? String, fg: $0["fg"] as? String,
                                          dots: $0["dots"] as? Bool ?? false,
                                          emphasis: ($0["role"] as? String).map { $0 != "body" } ?? false)
                             },
                             scroll: L["scroll"] as? String, mode: L["mode"] as? String,
                             suggest: L["suggest"] as? String, rushed: L["rushed"] as? Bool ?? false,
                             around: L["around"] as? Bool ?? false, breakAt: L["break"] as? String,
                             divider: L["divider"] as? String, sectionKind: L["section_kind"] as? String)
                }
                st.rules = (r["rules"] as? [[String: Any]] ?? []).enumerated().map { i, r in
                    CastRule(id: i, summary: Self.summary(r), role: r["role"] as? String ?? "?",
                             why: r["why"] as? String ?? "", fromHeroList: (r["why"] as? String) == "hero list", idle: r["idle"] as? Bool ?? false)
                }
                let rs = try await model.server.call(["cmd": "role_samples", "layer": layerAny, "song": song, "dir": dir])
                var smp: [String: RoleSample] = [:]
                for (role, v) in rs["roles"] as? [String: [String: Any]] ?? [:] {
                    let imgs = (v["plates"] as? [[String: Any]] ?? []).compactMap { ($0["path"] as? String).flatMap { NSImage(contentsOfFile: $0) } }
                    smp[role] = RoleSample(base: v["base"] as? String ?? role, own: v["own"] as? Bool ?? false, images: imgs)
                }
                samples = smp
                st.roles = smp.keys.sorted { a, b in
                    let order = ["body", "hero", "backing"]
                    let ia = order.firstIndex(of: a) ?? 99, ib = order.firstIndex(of: b) ?? 99
                    return ia != ib ? ia < ib : a < b
                }
            } catch {
                st.error = error.localizedDescription
            }
        }
    }

    static func summary(_ r: [String: Any]) -> String {
        var parts: [String] = []
        func list(_ v: Any?) -> String {
            if let a = v as? [Any] { return a.map { "\($0)" }.joined(separator: ", ") }
            return v.map { "\($0)" } ?? ""
        }
        if let m = r["match"] { parts.append("words: " + list(m)) }
        if let i = r["ids"] { parts.append("ids: " + list(i)) }
        if let k = r["kind"] { parts.append("in \(k)") }
        if let s = r["section"] { parts.append("in “\(s)”") }
        if let n = r["n"] { parts.append("#" + list(n)) }
        if let l = r["lines"] { parts.append("\(l) lines") }
        return parts.isEmpty ? "every word" : parts.joined(separator: " · ")
    }
}

/// Lays children out left to right and wraps to new rows.
struct FlowRow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 800
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); w = max(w, x)
        }
        return CGSize(width: min(w, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

extension Notification.Name {
    static let openCast = Notification.Name("WeMotionOpenCast")
}

/// Light polka dots, like the hero plates.
struct DotsPattern: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 9, r: CGFloat = 1.6
            var y: CGFloat = 0, row = 0
            while y < size.height + step {
                var x: CGFloat = row % 2 == 0 ? 0 : step / 2
                while x < size.width + step {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.22)))
                    x += step
                }
                y += step; row += 1
            }
        }
        .allowsHitTesting(false)
    }
}

/// The role picker of one word. Roles view: role colors only. Colors view: the word itself in every role, in the
/// exact colors it would get, and for "every …" the color variants each role has.
struct WordRolePicker: View {
    @EnvironmentObject var model: AppModel
    let word: CastWord
    let roles: [String]
    let detailed: Bool
    let layer: Dict
    let onWord: (String?) -> Void
    let onEvery: (String) -> Void
    let onOther: (Bool) -> Void
    @State private var this: [String: NSImage] = [:]
    @State private var every: [String: [NSImage]] = [:]

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text("This word: \(word.text)").font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
                ForEach(roles, id: \.self) { r in
                    row(r, current: r == word.role) {
                        if detailed {
                            if let img = this[r] { Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(height: 26) }
                            else { ProgressView().controlSize(.small).frame(height: 26) }
                        }
                    } action: { onWord(r) }
                }
                Divider().padding(.vertical, 4)
                Button("Other role…") { onOther(false) }.buttonStyle(.link)
                Button("Reset to the rules") { onWord(nil) }.buttonStyle(.link)
            }
            if let core = word.core {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Every “\(core)”").font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
                    ForEach(roles, id: \.self) { r in
                        row(r, current: false) {
                            if detailed {
                                HStack(spacing: 3) {
                                    ForEach(Array((every[r] ?? []).enumerated()), id: \.offset) { _, img in
                                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(height: 20)
                                    }
                                }
                                .frame(height: 26)
                            }
                        } action: { onEvery(r) }
                    }
                    Divider().padding(.vertical, 4)
                    Button("Other role…") { onOther(true) }.buttonStyle(.link)
                }
            }
        }
        .padding(12)
        .task { if detailed { await load() } }
    }

    private func row<V: View>(_ r: String, current: Bool, @ViewBuilder preview: () -> V, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: current ? "checkmark" : "circle.fill")
                    .font(.system(size: current ? 10 : 8, weight: .bold))
                    .foregroundStyle(current ? Color.primary : RoleColor.of(r))
                    .frame(width: 12)
                preview()
                Text(r).font(.callout)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(current ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
    }

    private func load() async {
        guard let m = model.musicBlock, let rel = m["song"]?.string else { return }
        let base = model.assetBase ?? model.root
        let song = rel.hasPrefix("/") ? rel : base.appendingPathComponent(rel).path
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wemotion-roles").path
        guard let r = try? await model.server.call(["cmd": "word_options", "layer": JSONValue.object(layer).any,
                                                    "song": song, "word": word.id, "dir": dir]) else { return }
        var t: [String: NSImage] = [:], e: [String: [NSImage]] = [:]
        for (role, v) in r["this"] as? [String: [String: Any]] ?? [:] {
            if let p = v["path"] as? String, let img = NSImage(contentsOfFile: p) { t[role] = img }
        }
        for (role, v) in r["every"] as? [String: [[String: Any]]] ?? [:] {
            e[role] = v.compactMap { ($0["path"] as? String).flatMap { NSImage(contentsOfFile: $0) } }
        }
        this = t; every = e
    }
}
