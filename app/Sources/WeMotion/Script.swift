import SwiftUI
import AppKit

// The script of a project (motion/script.py): what happens and who says what, in one place, read from top to bottom like a book.
//   script: {about, cast: {Nova: {about, color}}, scenes: [{name, lines: [{what: "..."} | {id: d1, who: Nova, say: "..."}]}]}
// A text layer with `line: d1` takes its words from here, so a line is corrected once. The window (Slides > Script) stays open
// beside the picture; every change in it is a change of the project, with undo.

enum Script {
    /// Where a line is said: the slide, as numbers of layers from the project down, the layer in it, and when.
    struct Place: Equatable { var path: [Int], layer: Int, own: Double, time: Double, slide: String }

    static func scenes(_ props: Dict) -> [Dict] { (props["script"]?.object?["scenes"]?.array ?? []).compactMap(\.object) }
    static func lines(_ scene: Dict) -> [Dict] { (scene["lines"]?.array ?? []).compactMap(\.object) }
    static func said(_ props: Dict) -> [Dict] { scenes(props).flatMap(lines).filter { $0["say"] != nil } }
    static func cast(_ props: Dict) -> Dict { props["script"]?.object?["cast"]?.object ?? [:] }
    static func id(_ v: JSONValue?) -> String? { v?.string ?? v?.double.map { JSONValue.number($0).any }.map { "\($0)" } }
    static func line(_ props: Dict, _ name: String) -> Dict? { said(props).first { id($0["id"]) == name } }

    /// The words of the open project by line, for the names of layers in the lists.
    private(set) static var words: [String: String] = [:]
    static func remember(_ props: Dict) { words = Dictionary(said(props).compactMap { l in id(l["id"]).map { ($0, l["say"]?.string ?? "") } }) { a, _ in a } }

    static func freeID(_ props: Dict) -> String {
        "d\((said(props).compactMap { id($0["id"]).flatMap { $0.hasPrefix("d") ? Int($0.dropFirst()) : nil } }.max() ?? 0) + 1)"
    }

    /// Changes one line where it is written.
    static func change(_ props: inout Dict, _ name: String, _ f: (inout Dict) -> Void) {
        edit(&props) { s in
            for i in s.indices { var ls = lines(s[i]); for j in ls.indices where ls[j]["say"] != nil && id(ls[j]["id"]) == name { f(&ls[j]); s[i]["lines"] = .array(ls.map { .object($0) }) } }
        }
    }
    static func edit(_ props: inout Dict, _ f: (inout [Dict]) -> Void) {
        var s = props["script"]?.object ?? [:], all = scenes(props); f(&all)
        s["scenes"] = .array(all.map { .object($0) }); props["script"] = .object(s)
    }

    /// Every place where a line is said, in the order of time.
    static func places(_ project: SceneDoc) -> [String: [Place]] {
        var out: [String: [Place]] = [:]
        func walk(_ doc: SceneDoc, _ path: [Int], _ zero: Double, _ name: String) {
            let starts = doc.starts
            for (i, l) in doc.layers.enumerated() {
                if let n = l.line {
                    let own = doc.zero(l) + (l.d["start"]?.double ?? 0) + (l.d["in"]?.object?["delay"]?.double ?? 0)
                    out[n, default: []].append(Place(path: path, layer: i, own: own, time: zero + own, slide: name))
                }
                if l.isSlide, path.count < 12 { walk(doc.opened(l), path + [i], zero + (starts[i] ?? 0) - l.slideFrom, l.title) }
            }
        }
        walk(project, [], 0, "the project")
        return out.mapValues { $0.sorted { $0.time < $1.time } }
    }

    /// The project without a line. Where it is said, its words stay as the layer's own.
    static func without(_ name: String, _ project: SceneDoc) -> SceneDoc {
        let words = line(project.props, name)?["say"] ?? .string("")
        func free(_ v: JSONValue) -> JSONValue {
            guard var d = v.object else { return v }
            if id(d["line"]) == name { d["line"] = nil; d["text"] = words }
            if let ls = d["layers"]?.array { d["layers"] = .array(ls.map(free)) }
            return .object(d)
        }
        var p = project
        for i in p.layers.indices { if let d = free(.object(p.layers[i].d)).object { p.layers[i].d = d } }
        p.sharedSlides = p.sharedSlides.mapValues(free)
        edit(&p.props) { s in for i in s.indices { s[i]["lines"] = .array(lines(s[i]).filter { $0["say"] == nil || id($0["id"]) != name }.map { .object($0) }) } }
        return p
    }
}

extension Layer {
    /// The line of the script it says.
    var line: String? { ["text", "bubble"].contains(type) ? Script.id(d["line"]) : nil }
}

extension AppModel {
    /// Shows where a line is said: opens the slide, sets the playhead a moment after it comes, selects the bubble.
    func show(_ p: Script.Place) { try? agentShow(p.path, time: p.own + 0.5, select: p.layer) }

    func deleteLine(_ name: String) {
        guard Script.places(project)[name] != nil else { Script.edit(&scene.props) { s in for i in s.indices { s[i]["lines"] = .array(Script.lines(s[i]).filter { Script.id($0["id"]) != name }.map { .object($0) }) } }; return }
        let before = editState; replaceProject(Script.without(name, project)); record(before); history.close()
    }
}

// MARK: - The window

struct ScriptWindow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.screen != .editor { ContentUnavailableView("No project is open", systemImage: "text.book.closed") }
            else if model.scene.props["script"] == nil {
                ContentUnavailableView {
                    Label("No script yet", systemImage: "text.book.closed")
                } description: {
                    Text("What happens and who says what, all in one place. Speech bubbles take their words from here.")
                } actions: {
                    Button("Start a Script") { model.scene.props["script"] = .object(["scenes": .array([.object(["name": .string("Scene 1"), "lines": .array([.object(["what": .string("")])])])])]) }
                }
            } else { ScriptPages(places: Script.places(model.project)) }
        }
        .frame(minWidth: 520, idealWidth: 680, maxWidth: .infinity, minHeight: 400, idealHeight: 760, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .navigationTitle(model.screen == .editor ? "Script of \(model.sceneName)" : "Script")
    }
}

struct ScriptPages: View {
    let places: [String: [Script.Place]]
    @EnvironmentObject var model: AppModel
    @FocusState private var at: Spot?
    struct Spot: Hashable { let scene: Int, line: Int }

    private var props: Dict { model.scene.props }
    private var names: [String] { Script.cast(props).keys.sorted() }
    private var script: Binding<Dict> { $model.scene.props.obj("script") }
    private func edit(_ f: (inout [Dict]) -> Void) { Script.edit(&model.scene.props, f) }
    private func color(_ who: String) -> Color { Script.cast(props)[who]?.object?["color"]?.string.map { Color(hex: $0) } ?? .primary }

    /// The words of a scene or of one of its lines.
    private func text(_ i: Int, _ j: Int? = nil, _ key: String) -> Binding<String> {
        Binding(get: {
            guard let s = Script.scenes(props)[safe: i] else { return "" }
            return (j == nil ? s : Script.lines(s)[safe: j!])?[key]?.string ?? ""
        }, set: { v in
            edit { s in
                guard s.indices.contains(i) else { return }
                guard let j else { s[i][key] = .string(v); return }
                var ls = Script.lines(s[i]); guard ls.indices.contains(j) else { return }
                ls[j][key] = .string(v); s[i]["lines"] = .array(ls.map { .object($0) })
            }
        })
    }
    private func lines(_ i: Int, _ f: (inout [Dict]) -> Void) {
        edit { s in guard s.indices.contains(i) else { return }; var ls = Script.lines(s[i]); f(&ls); s[i]["lines"] = .array(ls.map { .object($0) }) }
    }

    var body: some View {
        let scenes = Script.scenes(props), left = Script.said(props).filter { places[Script.id($0["id"]) ?? ""] == nil }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                TextField("What the story is about", text: script.str("about", ""), axis: .vertical).font(.title3).foregroundStyle(.secondary)
                people
                ForEach(scenes.indices, id: \.self) { i in chapter(i, scenes[i], of: scenes.count) }
                HStack {
                    Button("Add Scene") { edit { $0.append(["name": .string("Scene \($0.count + 1)"), "lines": .array([.object(["what": .string("")])])]) } }
                    Spacer()
                    Text(left == 0 ? "Every line is on the picture" : left == 1 ? "1 line is not on the picture yet" : "\(left) lines are not on the picture yet").font(.callout).foregroundStyle(.secondary)
                }
            }
            .textFieldStyle(.plain).frame(maxWidth: 760).padding(28).frame(maxWidth: .infinity)
        }
    }

    private var people: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(names, id: \.self) { n in
                let one = script.obj("cast").obj(n)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(spacing: 6) {
                        ColorPicker("Color of \(n)", selection: one.color("color", "#808080"), supportsOpacity: false).labelsHidden().controlSize(.mini)
                        Text(n).bold().foregroundStyle(color(n)).lineLimit(1)
                    }
                    .frame(width: 130, alignment: .leading)
                    TextField("Who they are, how they look and talk", text: one.str("about", ""), axis: .vertical)
                    DotsMenu(of: n) {
                        Button("Rename…") { rename(n) }
                        Button("Remove", role: .destructive) { script.obj("cast").wrappedValue[n] = nil }
                            .disabled(Script.said(props).contains { $0["who"]?.string == n })
                    }
                }
            }
            Button("Add Character…") { _ = newCharacter() }.buttonStyle(.link)
        }
    }

    private func chapter(_ i: Int, _ s: Dict, of count: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                TextField("Name of the scene", text: text(i, nil, "name")).font(.title2.bold())
                DotsMenu(of: "the scene") {
                    Button("Move Up") { edit { $0.swapAt(i, i - 1) } }.disabled(i == 0)
                    Button("Move Down") { edit { $0.swapAt(i, i + 1) } }.disabled(i == count - 1)
                    Button("Delete Scene", role: .destructive) { edit { $0.remove(at: i) } }.disabled(Script.lines(s).contains { places[Script.id($0["id"]) ?? ""] != nil })
                }
            }
            let ls = Script.lines(s)
            ForEach(ls.indices, id: \.self) { j in row(i, j, ls[j], last: j == ls.count - 1) }
            HStack(spacing: 14) {
                Button("Add Line") { add(i, after: ls.count - 1, said: true) }
                Button("Add What Happens") { add(i, after: ls.count - 1, said: false) }
            }
            .buttonStyle(.link).padding(.leading, 120)
        }
    }

    private func row(_ i: Int, _ j: Int, _ l: Dict, last: Bool) -> some View {
        let said = l["say"] != nil, name = Script.id(l["id"]) ?? "", who = l["who"]?.string ?? ""
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if said {
                    Menu {
                        ForEach(names, id: \.self) { n in Button(n) { lines(i) { $0[j]["who"] = .string(n) } } }
                        Divider()
                        Button("Nobody, a caption") { lines(i) { $0[j]["who"] = nil } }
                        Button("New Character…") { if let n = newCharacter() { lines(i) { $0[j]["who"] = .string(n) } } }
                    } label: { Text(who.isEmpty ? "caption" : who).bold(!who.isEmpty).foregroundStyle(who.isEmpty ? .secondary : color(who)) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Who says it")
                } else { Color.clear.frame(height: 1) }
            }
            .frame(width: 110, alignment: .trailing)
            TextField(said ? "What is said" : "What happens", text: text(i, j, said ? "say" : "what"), axis: .vertical)
                .italic(!said).foregroundStyle(said ? .primary : .secondary).focused($at, equals: Spot(scene: i, line: j))
                .onSubmit { add(i, after: j, said: said) }
            if said { place(name, l) }
            DotsMenu(of: "the line") {
                Button("Add Line Below") { add(i, after: j, said: true) }
                Button("Add What Happens Below") { add(i, after: j, said: false) }
                Divider()
                Button("Move Up") { lines(i) { $0.swapAt(j, j - 1) } }.disabled(j == 0)
                Button("Move Down") { lines(i) { $0.swapAt(j, j + 1) } }.disabled(last)
                Divider()
                Button("Delete", role: .destructive) { if said { model.deleteLine(name) } else { lines(i) { $0.remove(at: j) } } }
                    .help("A bubble that says it keeps these words as its own")
            }
        }
        .font(.body)
    }

    @ViewBuilder private func place(_ name: String, _ l: Dict) -> some View {
        if let ps = places[name], let p = ps.first {
            Button { model.show(p) } label: { Text("\(clock(p.time)) \(p.slide)" + (ps.count > 1 ? " +\(ps.count - 1)" : "")).font(.caption).monospacedDigit().lineLimit(1) }
                .buttonStyle(.link).help("Show it on the picture").frame(maxWidth: 130, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
        } else {
            Button("Add Bubble") { model.addBubble(name) }.controlSize(.small).help("Puts it into \(model.openName) at the playhead, near the one who says it")
        }
    }

    /// Return goes on with the next line; two who talk take turns.
    private func add(_ i: Int, after j: Int, said: Bool) {
        let id = Script.freeID(props)
        lines(i) { ls in
            let before = ls.prefix(j + 1).filter { $0["say"] != nil }, next = before.dropLast().last?["who"] ?? before.last?["who"] ?? names.first.map { .string($0) }
            ls.insert(said ? ["id": .string(id), "who": next, "say": .string("")].compactMapValues { $0 } : ["what": .string("")], at: min(j + 1, ls.count))
        }
        DispatchQueue.main.async { at = Spot(scene: i, line: j + 1) }
    }

    private func ask(_ title: String, _ value: String = "") -> String? {
        guard let n = model.askText(title, info: "The name that stands before their lines.", value: value)?.trimmingCharacters(in: .whitespaces), !n.isEmpty, n != value else { return nil }
        if names.contains(n) { model.alert("Another name, please", "“\(n)” is there already."); return nil }
        return n
    }
    private func newCharacter() -> String? {
        guard let n = ask("New Character") else { return nil }
        let colors = ["#C6453A", "#1F7A7A", "#B07A12", "#6C4AB6", "#2F6FB3", "#4B8B3B"]
        script.obj("cast").wrappedValue[n] = .object(["color": .string(colors[names.count % colors.count])]); return n
    }
    private func rename(_ old: String) {
        guard let n = ask("Rename the Character", old) else { return }
        var p = props, s = p["script"]?.object ?? [:], c = s["cast"]?.object ?? [:]
        c[n] = c.removeValue(forKey: old); s["cast"] = .object(c); p["script"] = .object(s)
        Script.edit(&p) { all in for i in all.indices { all[i]["lines"] = .array(Script.lines(all[i]).map { l in var l = l; if l["who"]?.string == old { l["who"] = .string(n) }; return .object(l) }) } }
        model.scene.props = p
    }
}

/// What a text says when its words come from the script.
struct ScriptLineFields: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let name = Script.id(d["line"]) ?? "", l = Script.line(model.scene.props, name)
        if l != nil {
            TextEditor(text: Binding(get: { Script.line(model.scene.props, name)?["say"]?.string ?? "" }, set: { v in Script.change(&model.scene.props, name) { $0["say"] = .string(v) } }))
                .font(.body).frame(minHeight: 50, maxHeight: 90)
        } else { Text("The script has no line “\(name)”.").font(.caption).foregroundStyle(.red) }
        LabeledContent(l?["who"]?.string.map { "Said by \($0)" } ?? "From the script") {
            Button("Script…") { openWindow(id: "script") }
            Button("Make Its Own") { let w = l?["say"]; d["line"] = nil; d["text"] = w ?? .string("") }.help("The words leave the script behind: a change there is not seen here any more")
        }
    }
}
