import SwiftUI
import AppKit

// What we think of a project when the work is done: stars, one line that says what is special, and notes on what worked, what was
// new and what did not. It lies beside the scene as `review.json`, so it never touches the scene, its undo or its renders.
// Agents read it on request: `python -m motion --reviews` lists all projects, one line each (motion/reviews.py).

struct Review: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case good, first, bad
        var id: String { rawValue }
        var title: String { switch self { case .good: return "Worked well"; case .first: return "Done for the first time"; case .bad: return "Did not work" } }
        var icon: String { switch self { case .good: return "hand.thumbsup.fill"; case .first: return "sparkles"; case .bad: return "hand.thumbsdown.fill" } }
        var color: Color { switch self { case .good: return .green; case .first: return .yellow; case .bad: return .orange } }
    }
    struct Note: Codable, Equatable, Identifiable {
        var id = UUID()
        var kind = Kind.good, text = "", date = ""
        /// Names of the slides from the project down to the one the note is about; nil = the project.
        var slide: [String]?
        /// Seconds of that slide (or of the project); `to` is nil for one moment.
        var from: Double?, to: Double?
        enum CodingKeys: String, CodingKey { case kind, text, date, slide, from, to }

        init(kind: Kind = .good, text: String = "", date: String = "", slide: [String]? = nil, from: Double? = nil, to: Double? = nil) {
            (self.kind, self.text, self.date, self.slide, self.from, self.to) = (kind, text, date, slide, from, to)
        }
        init(from d: Decoder) throws {      // an agent may leave things out
            let c = try d.container(keyedBy: CodingKeys.self)
            self.init(kind: (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .good, text: try c.decodeIfPresent(String.self, forKey: .text) ?? "",
                      date: try c.decodeIfPresent(String.self, forKey: .date) ?? "", slide: try c.decodeIfPresent([String].self, forKey: .slide),
                      from: try c.decodeIfPresent(Double.self, forKey: .from), to: try c.decodeIfPresent(Double.self, forKey: .to))
        }

        var place: String {
            let time = from.map { a in to.map { "\(clock(a)) – \(clock($0))" } ?? clock(a) }
            return [slide?.joined(separator: " › "), time].compactMap { $0 }.joined(separator: ", ")
        }
    }
    var stars: Int?          // 0...5, nil = not rated
    var summary = ""
    var notes: [Note] = []

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        stars = try c.decodeIfPresent(Int.self, forKey: .stars).map { min(max($0, 0), 5) }
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        notes = try c.decodeIfPresent([Note].self, forKey: .notes) ?? []
    }

    /// Without the notes nothing was written in.
    var written: Review { var r = self; r.notes.removeAll { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }; return r }

    static func file(_ dir: URL) -> URL { dir.appendingPathComponent("review.json") }

    /// nil when there is a file that cannot be read; it is then left alone.
    static func load(_ dir: URL) -> Review? {
        guard let d = try? Data(contentsOf: file(dir)) else { return FileManager.default.fileExists(atPath: file(dir).path) ? nil : Review() }
        return try? JSONDecoder().decode(Review.self, from: d)
    }

    func save(_ dir: URL) throws {
        let r = written
        if r == Review() && !FileManager.default.fileExists(atPath: Self.file(dir).path) { return }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(r).write(to: Self.file(dir), options: .atomic)
    }
}

extension AppModel {
    /// The slide a new note is about: the selected one, else the open one. nil = the project.
    var notedSlide: [String]? {
        let open = Array(pathNames.dropFirst()), sel = selection.flatMap { id in scene.layers.first { $0.id == id && $0.isSlide } }
        let path = open + (sel.map { [$0.title] } ?? [])
        return path.isEmpty ? nil : path
    }

    /// Goes to what a note is about. A slide that is gone or renamed: as near as it gets.
    func show(_ n: Review.Note) {
        closeSlides(to: 0)
        let path = n.slide ?? []
        for (i, name) in path.enumerated() {
            guard let l = scene.layers.first(where: { $0.isSlide && $0.title == name }) else { return }
            if i == path.count - 1, n.from == nil {     // the slide as a whole is shown from outside
                selected = [l.id]; time = (scene.starts[scene.layers.firstIndex { $0.id == l.id }!] ?? 0).clamped(0, scene.duration); return
            }
            openSlide(l.id)
        }
        if let t = n.from { time = t.clamped(0, scene.duration) }
    }
}

struct StarRow: View {
    let stars: Int?
    var size: CGFloat = 11
    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= stars ?? 0 ? "star.fill" : "star").font(.system(size: size)).foregroundStyle(i <= stars ?? 0 ? Color.yellow : Color.secondary.opacity(0.6))
            }
        }
    }
}

/// Stars and notes of one project. In the open project a note can also point at a slide or a time.
struct ReviewView: View {
    @EnvironmentObject var model: AppModel
    let dir: URL
    var inEditor = false
    var close: (() -> Void)?
    @State private var review = Review()
    @State private var kept = Review()
    @State private var broken = false
    @FocusState private var focus: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(dir.lastPathComponent).font(.headline).lineLimit(1)
                Spacer()
                if let close { Button("Done") { keep(); close() }.keyboardShortcut(.defaultAction) }
            }
            if broken { Label("review.json in the project folder cannot be read. It is left as it is.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { i in
                    Button { review.stars = i } label: {
                        Image(systemName: i <= review.stars ?? 0 ? "star.fill" : "star").font(.title2).foregroundStyle(i <= review.stars ?? 0 ? Color.yellow : .secondary)
                    }
                    .buttonStyle(.plain).help("\(i) of 5")
                }
                Text(review.stars.map { "\($0) of 5" } ?? "Not rated").foregroundStyle(.secondary).padding(.leading, 6)
                Spacer()
                Menu { Button("0 stars") { review.stars = 0 }; Button("Not rated") { review.stars = nil } } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            TextField("What is special about it, in a line", text: $review.summary, axis: .vertical).lineLimit(1...3).textFieldStyle(.roundedBorder)
            Divider()
            if review.notes.isEmpty {
                Text("No notes yet. Write down what worked, what you did for the first time, what did not come out.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { ForEach($review.notes) { $n in row($n) } }.padding(2)
            }
            .frame(height: min(CGFloat(review.notes.count) * 58 + 4, 320))
            HStack {
                Text("New note on").foregroundStyle(.secondary)
                Button("Project") { add(nil, nil, nil) }
                if inEditor {
                    if let s = model.notedSlide { Button("Slide “\(s.last!)”") { add(s, nil, nil) } }
                    if let r = model.previewRange { Button("\(clock(r.lowerBound)) – \(clock(r.upperBound))") { add(openPath, r.lowerBound, r.upperBound) }.help("The preview range") }
                    else { Button("Now, \(clock(model.time))") { add(openPath, model.time, nil) }.help("The moment under the playhead") }
                }
            }
            .lineLimit(1)
        }
        .padding(16)
        .frame(width: 460)
        .disabled(broken)
        .onAppear { if let r = Review.load(dir) { review = r; kept = r } else { broken = true } }
        .task(id: review) { try? await Task.sleep(nanoseconds: 500_000_000); if !Task.isCancelled { keep() } }
        .onDisappear { keep() }
    }

    private var openPath: [String]? { let p = Array(model.pathNames.dropFirst()); return p.isEmpty ? nil : p }

    private func row(_ n: Binding<Review.Note>) -> some View {
        let v = n.wrappedValue
        return HStack(alignment: .top, spacing: 8) {
            Menu {
                ForEach(Review.Kind.allCases) { k in Button { n.wrappedValue.kind = k } label: { Label(k.title, systemImage: k.icon) } }
            } label: { Image(systemName: v.kind.icon).foregroundStyle(v.kind.color) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24).help(v.kind.title)
            VStack(alignment: .leading, spacing: 3) {
                TextField(v.kind.title, text: n.text, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder).focused($focus, equals: v.id)
                if !v.place.isEmpty {
                    if inEditor { Button { model.show(v) } label: { Label(v.place, systemImage: "scope") }.buttonStyle(.link).help("Go there") }
                    else { Label(v.place, systemImage: "scope").foregroundStyle(.secondary) }
                }
            }
            .font(.callout)
            Button { review.notes.removeAll { $0.id == v.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove this note")
        }
    }

    private func add(_ slide: [String]?, _ from: Double?, _ to: Double?) {
        let round = { (t: Double) in (t * 100).rounded() / 100 }
        let n = Review.Note(date: Date().formatted(.iso8601.year().month().day()), slide: slide, from: from.map(round), to: to.map(round))
        review.notes.append(n); focus = n.id
    }

    private func keep() {
        guard !broken, review != kept else { return }
        do { try review.save(dir); kept = review; model.refreshStars(of: dir) } catch { model.alert("Couldn't save the notes", error.localizedDescription) }
    }
}
