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
}

struct CastRule: Identifiable, Equatable {
    let id: Int
    let summary: String
    let role: String
    let why: String
    let fromHeroList: Bool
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

struct CastBrowser: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var st = CastState()
    @AppStorage("castView") private var view = "roles"

    static func open() { NotificationCenter.default.post(name: .openCast, object: nil) }

    private var layerID: Layer.ID? { model.lyricsLayerID }
    private var layer: Dict { layerID.map { model.layerBinding($0).wrappedValue } ?? [:] }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Words & Roles").font(.title2).fontWeight(.semibold)
                Text("the look decides how each role is drawn").foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $view) {
                    Text("Roles").tag("roles")
                    Text("Colors").tag("colors")
                }
                .pickerStyle(.segmented).frame(width: 160)
                .help("Roles: who plays what. Colors: the plate and text colors the look gives each word (no fonts or sizes).")
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
            legend.padding(.horizontal).padding(.bottom, 8)
            Divider()
            if let e = st.error {
                Text(e).foregroundStyle(.red).padding()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !st.rules.isEmpty { rulesView }
                    linesView
                }
                .padding()
            }
        }
        .frame(minWidth: 820, idealWidth: 920, minHeight: 600, idealHeight: 760)
        .onAppear { reload() }
        .onChange(of: layer) { _, _ in reload() }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach(st.roles, id: \.self) { r in
                HStack(spacing: 4) {
                    Circle().fill(RoleColor.of(r)).frame(width: 8, height: 8)
                    Text(r).font(.caption)
                    if !st.lookRoles.contains(r) {
                        Text("→ " + fallback(r)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .help(st.lookRoles.contains(r) ? "The look draws this role" : "The look has no recipe for this role; it is drawn like \(fallback(r))")
            }
            Spacer()
        }
    }

    private func fallback(_ r: String) -> String {
        ["name": "hero", "accent": "hero", "title": "hero", "shout": "hero", "whisper": "body", "backing_loud": "backing"][r] ?? "body"
    }

    private var rulesView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cast rules (in order, later ones win)").font(.headline)
            ForEach(st.rules) { r in
                HStack(spacing: 8) {
                    Text(r.role).font(.caption.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(RoleColor.of(r.role).opacity(0.3), in: Capsule())
                    Text(r.summary).font(.callout).lineLimit(2)
                    Text(r.why).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if !r.fromHeroList {
                        Button { deleteRule(r.id) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Delete this rule")
                    }
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private var linesView: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(st.lines.enumerated()), id: \.element.id) { i, L in
                if i == 0 || st.lines[i - 1].section != L.section || st.lines[i - 1].n != L.n {
                    Text([L.section ?? "—", L.n.map { "#\($0)" }].compactMap { $0 }.joined(separator: " "))
                        .font(.headline).padding(.top, 8)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L.id).font(.caption2).monospaced().foregroundStyle(.tertiary).frame(width: 34, alignment: .trailing)
                    FlowRow(spacing: 4) {
                        if L.kind == "backing", let w0 = L.words.first {
                            chip(CastWord(id: L.id, text: "(" + w0.text + ")", core: nil, role: w0.role, why: w0.why,
                                          bg: w0.bg, fg: w0.fg, dots: w0.dots), line: L)
                        } else {
                            ForEach(L.words) { w in chip(w, line: L) }
                        }
                    }
                }
            }
        }
    }

    private func chip(_ w: CastWord, line: CastLine) -> some View {
        Menu {
            Section("This word") {
                ForEach(st.roles, id: \.self) { r in Button(r) { setWord(w.id, r) } }
                Button("Other role…") { if let r = askRole() { setWord(w.id, r) } }
                Button("Reset to the rules") { setWord(w.id, nil) }
            }
            if let core = w.core {
                Section("Every “\(core)”") {
                    ForEach(st.roles, id: \.self) { r in Button(r) { addRule(core, r) } }
                    Button("Other role…") { if let r = askRole() { addRule(core, r) } }
                }
            }
        } label: {
            if view == "colors" {
                Text(w.text).font(.callout.weight(w.emphasis ? .heavy : .semibold)).italic(w.emphasis)
                    .foregroundStyle(Color(hex: w.fg ?? "#000000"))
            } else {
                Text(w.text).font(.callout)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        // the color sits behind the menu: a borderless menu draws its label as plain text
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
        .help("\(w.id) · \(w.role)" + (w.why.map { " — \($0)" } ?? ""))
    }

    private func askRole() -> String? {
        model.askText("Role", info: "Any name. A look without a recipe for it draws it like a related role (or body).",
                      value: "accent")?.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "_")
    }

    // MARK: edits

    private func edit(_ f: (inout Dict) -> Void) {
        guard let id = layerID else { return }
        let b = model.layerBinding(id)
        var d = b.wrappedValue
        f(&d)
        b.wrappedValue = d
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

    private func addRule(_ core: String, _ role: String) {
        edit { d in
            var cast = d["cast"]?.array ?? []
            cast.append(.object(["match": .array([.string(core)]), "role": .string(role), "why": .string("set by hand")]))
            d["cast"] = .array(cast)
        }
    }

    /// Rule ids count the hero list first (engine order); cast rules follow.
    private func deleteRule(_ id: Int) {
        let offset = (layer["hero"]?.array?.isEmpty == false) ? 1 : 0
        edit { d in
            var cast = d["cast"]?.array ?? []
            let k = id - offset
            if cast.indices.contains(k) { cast.remove(at: k) }
            d["cast"] = cast.isEmpty ? nil : .array(cast)
        }
    }

    // MARK: load

    private func reload() {
        guard let m = model.musicBlock, let rel = m["song"]?.string else { st.error = "This project has no song."; return }
        let base = model.assetBase ?? model.root
        let song = rel.hasPrefix("/") ? rel : base.appendingPathComponent(rel).path
        let layerAny = JSONValue.object(layer).any
        Task { @MainActor in
            do {
                let r = try await model.server.call(["cmd": "cast", "layer": layerAny, "song": song])
                st.error = nil
                st.lookRoles = r["look_roles"] as? [String] ?? []
                st.roles = r["known_roles"] as? [String] ?? []
                st.lines = (r["lines"] as? [[String: Any]] ?? []).map { L in
                    CastLine(id: L["id"] as? String ?? "", kind: L["kind"] as? String ?? "lead",
                             section: L["section"] as? String, n: L["n"] as? Int,
                             words: (L["words"] as? [[String: Any]] ?? []).map {
                                 CastWord(id: $0["id"] as? String ?? "", text: $0["text"] as? String ?? "",
                                          core: $0["core"] as? String, role: $0["role"] as? String ?? "body",
                                          why: $0["why"] as? String, bg: $0["bg"] as? String, fg: $0["fg"] as? String,
                                          dots: $0["dots"] as? Bool ?? false,
                                          emphasis: ($0["role"] as? String).map { $0 != "body" } ?? false)
                             })
                }
                st.rules = (r["rules"] as? [[String: Any]] ?? []).enumerated().map { i, r in
                    CastRule(id: i, summary: Self.summary(r), role: r["role"] as? String ?? "?",
                             why: r["why"] as? String ?? "", fromHeroList: (r["why"] as? String) == "hero list")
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
