import SwiftUI
import WebKit

// A web page as a clip (motion/page.py). On the timeline it is an ordinary clip that the engine makes from the page; opened (Clip.swift) it is the page
// itself, alive, with the sliders it asks for in the inspector. Nobody has to render: when a value or a file of the page has changed and the page is not
// open any more, its clip is made anew by itself. The project keeps only the folder and the values.

/// `asset.json` of a page: what WeMotion knows of it.
struct PageAsset: Equatable {
    struct Control: Equatable, Identifiable {
        let id, name, kind: String; let value: JSONValue; let min, max: Double; let options: [String]
        /// It is shown only while other controls have one of these values. What was set stays when it is not shown.
        var when: [String: [JSONValue]] = [:]
        /// A project mostly has one value of it: the inspector says what the other clips of this page have, and a new clip begins with it.
        var shared = false
    }
    let folder: URL, name, page: String, size: CGSize, duration: Double, transparent: Bool, controls: [Control]
    /// How many beats of a song it lasts when it is a dance: it ends where it began (Dance.swift).
    var beats: Double?
    /// It gets the words and beats of the song around it: each of its clips belongs to a place in the song.
    var listens = false

    static func isPage(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.appendingPathComponent("asset.json").path) }

    @MainActor private static var known: [String: (at: Date?, asset: PageAsset?)] = [:]
    /// Read once for every version of the file.
    @MainActor static func of(_ folder: URL) -> PageAsset? {
        let f = folder.appendingPathComponent("asset.json"), at = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date
        if let k = known[f.path], k.at == at { return k.asset }
        let a = at == nil ? nil : read(folder, f); known[f.path] = (at, a); return a
    }
    private static func read(_ folder: URL, _ f: URL) -> PageAsset? {
        guard let data = try? Data(contentsOf: f), let o = try? JSONSerialization.jsonObject(with: data), let d = JSONValue(any: o).object,
              let s = d["size"]?.array?.compactMap(\.double), s.count == 2, s[0] > 0, s[1] > 0, let long = d["duration"]?.double, long > 0 else { return nil }
        let cs = (d["controls"]?.array ?? []).compactMap { c -> Control? in
            guard let c = c.object, let id = c["id"]?.string, let kind = c["kind"]?.string, let v = c["value"] else { return nil }
            return Control(id: id, name: c["name"]?.string ?? id, kind: kind, value: v, min: c["min"]?.double ?? 0, max: Swift.max(c["max"]?.double ?? 1, (c["min"]?.double ?? 0) + 0.0001), options: (c["options"]?.array ?? []).compactMap(\.string),
                           when: (c["when"]?.object ?? [:]).mapValues { $0.array ?? [$0] }, shared: c["shared"] == .bool(true))
        }
        return PageAsset(folder: folder, name: d["name"]?.string?.nonEmpty ?? folder.lastPathComponent, page: d["page"]?.string ?? "index.html", size: CGSize(width: s[0], height: s[1]), duration: long, transparent: d["transparent"] == .bool(true), controls: cs, beats: d["beats"]?.double, listens: d["song"] == .bool(true))
    }

    /// The values of all controls: those of the layer, else as the page says.
    func values(_ given: Dict) -> Dict { Dictionary(controls.map { ($0.id, given[$0.id] ?? $0.value) }) { a, _ in a } }

    /// The controls that mean something with these values.
    func shown(_ given: Dict) -> [Control] { let v = values(given); return controls.filter { c in c.when.allSatisfy { k, ok in v[k].map(ok.contains) ?? true } } }

    /// Changes when a file of the page does.
    static func stamp(_ folder: URL) -> String {
        var out = ""
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: .skipsHiddenFiles) else { return out }
        for case let u as URL in e {
            if e.level == 1, u.lastPathComponent == "clips" { e.skipDescendants(); continue }
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]); if v?.isDirectory == true { continue }
            out += "\(u.lastPathComponent)|\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)\n"
        }
        return out
    }
}

/// One clip that the project needs: a page with values.
struct PageWish: Hashable {
    let folder: URL, values: Dict, fps: Double
    var stamp = ""
    /// A page that listens: which clip it is, as the engine says, and what it hears. Empty: that is not known yet.
    var key = "", song: JSONValue?
    static func == (a: Self, b: Self) -> Bool { a.folder == b.folder && a.fps == b.fps && a.stamp == b.stamp && a.key == b.key && a.values == b.values }
    func hash(into h: inout Hasher) { h.combine(folder); h.combine(stamp); h.combine(values.count) }
}

/// The clips of the pages in the open project: which are there, which is being made, what went wrong.
@MainActor final class PageClips: ObservableObject {
    @Published private(set) var making: String?
    /// How many are still to be made, this one included.
    @Published private(set) var left = 0
    @Published private(set) var made: [PageWish: (file: URL, notes: [String])] = [:]
    @Published private(set) var failed: [PageWish: String] = [:]
    /// The pages of the project that listen to the song, each where it stands. Only the engine knows what they hear, at any depth (motion/page.py, `listening`).
    @Published private(set) var heard: [(wish: PageWish, at: Double)] = []
    private struct Asked: Equatable { let project: Dict, stamps: String }
    private var asked: Asked?, last: Asked?
    private var seen: Set<PageWish> = [], loop: Task<Void, Never>?
    private(set) var stamps: [URL: String] = [:]
    lazy var engine = EngineServer(root: EnginePaths.defaultRoot, work: work)
    private let work: Work
    init(work: Work) { self.work = work }

    func watch(_ m: AppModel) {
        guard loop == nil else { return }
        engine.root = m.root
        loop = Task { [weak self, weak m] in
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(400)); guard let self, let m else { return }; await look(m) }
        }
    }

    /// Makes what is missing, one after another. A value that still changes is waited for, and so is a page that is open.
    func look(_ m: AppModel) async {
        guard m.docOpen else { return }
        let open = m.openedClip.flatMap { m.wish($0.l) }
        var all = m.pageWishes; stamps = [:]
        for f in Set(all.map(\.folder)) { stamps[f] = PageAsset.stamp(f) }
        all = Set(all.map { var w = $0; w.stamp = stamps[$0.folder] ?? ""; return w })
        if let open { m.clipPage?.files(are: stamps[open.folder] ?? "") }
        await listen(m, all)
        all = all.filter { PageAsset.of($0.folder)?.listens != true }.union(asked == last ? heard.map(\.wish) : [])
        if let open = m.openedClip?.l, let h = hears(m, open) { m.clipPage?.hear(h.wish.song) }
        let missing = all.filter { w in !(made[w].map { FileManager.default.fileExists(atPath: $0.file.path) } ?? false) && failed[w] == nil && !(open.map { $0.folder == w.folder && $0.values == w.values } ?? false) }, still = missing.filter(seen.contains)
        seen = missing
        if left != missing.count { left = missing.count }
        guard let w = still.first else { return }
        making = PageAsset.of(w.folder)?.name ?? w.folder.lastPathComponent; defer { making = nil }
        do {
            var ask: [String: Any] = ["cmd": "page_clip", "folder": w.folder.path, "values": JSONValue.object(w.values).any, "fps": w.fps]
            if let s = w.song { ask["song"] = s.any }
            let r = try await engine.call(ask)
            made[w] = (w.folder.appendingPathComponent(r["file"] as? String ?? ""), r["notes"] as? [String] ?? [])
            m.pageIsMade()
        } catch { failed[w] = error.localizedDescription }
        if missing.count == 1 { m.pagesAreMade() }
    }

    /// Asks anew what the pages hear when the project, one of these pages or the song has changed, and has come to rest.
    private func listen(_ m: AppModel, _ all: Set<PageWish>) async {
        let ears = all.filter { PageAsset.of($0.folder)?.listens == true }
        guard !ears.isEmpty else { if !heard.isEmpty { heard = [] }; asked = nil; last = nil; return }
        let song = ["song", "beats"].compactMap { m.project.props["music"]?.object?[$0]?.string }.map { f in (try? FileManager.default.attributesOfItem(atPath: m.resolveAsset(f).path))?[.modificationDate] as? Date }
        let now = Asked(project: m.project.json, stamps: Set(ears.map(\.stamp)).sorted().joined() + "\(song)"); defer { last = now }
        guard now != asked, now == last else { return }
        do {
            let r = try await engine.call(["cmd": "page_songs", "scene": JSONValue.object(now.project).any, "base": (m.assetBase ?? m.root).path])
            func plain(_ u: URL) -> String { u.standardizedFileURL.path }
            heard = (r["pages"] as? [[String: Any]] ?? []).compactMap { p in
                guard let f = p["folder"] as? String, let folder = ears.first(where: { plain($0.folder) == plain(URL(fileURLWithPath: f)) })?.folder else { return nil }
                let song = p["song"].flatMap { $0 is NSNull ? nil : JSONValue(any: $0) }
                return (PageWish(folder: folder, values: JSONValue(any: p["values"] ?? [:]).object ?? [:], fps: p["fps"] as? Double ?? 30, stamp: stamps[folder] ?? "", key: p["key"] as? String ?? "", song: song), p["at"] as? Double ?? 0)
            }
        } catch { heard = [] }      // the preview says what is wrong with the scene
        asked = now
    }
    /// What a clip on the open timeline hears: the page with the most equal values that is nearest to it in the song.
    func hears(_ m: AppModel, _ l: Layer) -> (wish: PageWish, at: Double)? {
        guard let a = m.pageAsset(l), a.listens else { return nil }
        let v = a.values(l.d["page"]?.object?["values"]?.object ?? [:]), h = m.heard, speed = max(l.pace.speed(at: 0), 0.01)
        let at = (l.d["start"]?.double ?? 0) - (l.d["from"]?.double ?? 0) / speed - (h.offset - m.songOrigin)
        func far(_ o: (wish: PageWish, at: Double)) -> (Double, Int) { ((abs(o.at - at) * 20).rounded(), v.filter { o.wish.values[$0.key] != $0.value }.count) }
        return heard.filter { $0.wish.folder == a.folder }.min { far($0) < far($1) }
    }

    func state(_ w: PageWish) -> (file: URL, notes: [String])? { var w = w; w.stamp = stamps[w.folder] ?? ""; return made[w] }
    func trouble(_ w: PageWish) -> String? { var w = w; w.stamp = stamps[w.folder] ?? ""; return failed[w] }
}

extension AppModel {
    func pageAsset(_ l: Layer) -> PageAsset? { l.pageFolder.flatMap { PageAsset.of(resolveAsset($0)) } }

    func wish(_ l: Layer) -> PageWish? {
        guard let a = pageAsset(l) else { return nil }
        var w = PageWish(folder: a.folder, values: a.values(l.d["page"]?.object?["values"]?.object ?? [:]), fps: project.props["fps"]?.double ?? 30)
        if a.listens, let h = pages.hears(self, l), h.wish.values == w.values { w = h.wish }
        return w
    }
    /// Every page in the project, in slides of any depth.
    var pageWishes: Set<PageWish> {
        var out: Set<PageWish> = []
        func walk(_ v: JSONValue) {
            if let d = v.object {
                if d["page"]?.object != nil, d["type"]?.string == "video" { if let w = wish(Layer(d: d)) { out.insert(w) } }
                else { for x in d.values { walk(x) } }
            } else if let a = v.array { for x in a { walk(x) } }
        }
        walk(.object(project.json)); return out
    }

    /// Which values of a shared control the clips of this page have in the project, with their names. `but`: the values of the clip that asks, it is left out once.
    func sharedValues(_ a: PageAsset, _ c: PageAsset.Control, but me: Layer? = nil) -> [(value: String, names: [String])] {
        var out: [(value: String, names: [String])] = [], left = me?.d
        func walk(_ v: JSONValue) {
            if let d = v.object {
                if d["page"]?.object != nil, d["type"]?.string == "video" {
                    if d == left { left = nil; return }
                    let l = Layer(d: d); guard let b = pageAsset(l), b.name == a.name, let t = b.values(d["page"]?.object?["values"]?.object ?? [:])[c.id]?.string else { return }
                    let n = d["name"]?.string ?? b.name
                    if let i = out.firstIndex(where: { $0.value == t }) { if !out[i].names.contains(n) { out[i].names.append(n) } } else { out.append((t, [n])) }
                } else { for k in d.keys.sorted() { walk(d[k]!) } }
            } else if let x = v.array { x.forEach(walk) }
        }
        walk(.object(project.json)); return out.sorted { $0.names.count > $1.names.count }
    }

    /// The file that a clip plays: its own one, or the one made from its page.
    func clipFile(_ l: Layer) -> URL? {
        if l.pageFolder != nil { return wish(l).flatMap { pages.state($0)?.file } }
        return l.d["src"]?.string.map(resolveAsset)
    }

    /// A clip has been made anew: all that shows it is drawn again.
    func pageIsMade() {
        slideThumbKeys = [:]; schedulePreview(); refreshSlideThumbs()
        for k in films.keys { films[k]?.scene = nil }
    }
    /// It was the last one that was missing. The preview video begins again only now: once for all of them, not once for each.
    func pagesAreMade() { for k in films.keys { films[k]?.scene = nil }; if mode == .video { ensureVideo() } }

    func choosePage() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
        p.message = "Choose the folder of a web page, with its asset.json"
        guard p.runModal() == .OK else { return }
        let good = p.urls.filter(PageAsset.isPage)
        if good.isEmpty { alert("No page there", "The folder of a web page has an `asset.json` in it. An agent can write such a page: README.md, “Web pages”.") } else { addImages(good) }
    }

    /// The layer for a page. Its folder is copied into the project.
    func pageLayer(_ u: URL, canvas w: Double, _ h: Double) -> Layer {
        let a = PageAsset.of(u), s = a?.size ?? CGSize(width: w, height: h), k = min(1, w / s.width, h / s.height)
        let src = projectDir != nil ? ((try? copyAsset(u)) ?? u.path) : relativePath(u)
        var page: Dict = ["folder": .string(src)], same: Dict = [:]
        if let a { for c in a.controls where c.shared { if let v = sharedValues(a, c).first?.value, JSONValue.string(v) != c.value, c.options.contains(v) { same[c.id] = .string(v) } } }
        if !same.isEmpty { page["values"] = .object(same) }
        return Layer(d: ["type": .string("video"), "name": .string(a?.name ?? u.lastPathComponent), "page": .object(page), "width": .number((s.width * k).rounded()),
                         "position": .array([.number((w / 2).rounded()), .number((h / 2).rounded())])])
    }
}

extension Layer {
    var pageFolder: String? { type == "video" ? d["page"]?.object?["folder"]?.string?.nonEmpty : nil }
}

// MARK: - The page itself

/// The page while it is open: it shows the second it is told, and lets the time run like a player does.
@MainActor final class LivePage: NSObject, ObservableObject, WKNavigationDelegate {
    let asset: PageAsset, web: WKWebView
    @Published private(set) var trouble: String?
    private var info: Dict
    private var values: Dict, stamp: String?, wants: Double? = 0, fresh = true, loaded = false, busy = false
    private var ticker: Task<Void, Never>?, tick: (Double) -> Void
    /// The second that was drawn last (tests look at it).
    private(set) var shown: Double?

    /// How fast the time goes, 0: it stands, less than 0: backwards.
    var rate: Double = 0 { didSet { if (rate != 0) != (oldValue != 0) { run() } } }
    var now: Double = 0

    init(_ a: PageAsset, values v: Dict, fps: Double, root: URL, tick t: @escaping (Double) -> Void) {
        asset = a; values = v; tick = t
        info = ["size": .array([.number(a.size.width), .number(a.size.height)]), "duration": .number(a.duration), "fps": .number(fps), "song": .null]
        let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.setURLSchemeHandler(PageFiles(a.folder), forURLScheme: "webclip"); c.mediaTypesRequiringUserActionForPlayback = []
        if let driver = try? String(contentsOf: root.appendingPathComponent("motion/web/driver.js"), encoding: .utf8) { c.userContentController.addUserScript(WKUserScript(source: driver, injectionTime: .atDocumentStart, forMainFrameOnly: false)) }
        web = WKWebView(frame: .zero, configuration: c); super.init()
        if a.transparent { web.setValue(false, forKey: "drawsBackground"); web.underPageBackgroundColor = .clear }
        web.navigationDelegate = self
        // looked at closely it goes under the toolbar: WebKit would push the page down by just as much, and it would seem to stand still
        if web.responds(to: Selector(("_setAutomaticallyAdjustsContentInsets:"))) { web.setValue(false, forKey: "automaticallyAdjustsContentInsets") }
        Task {      // nothing comes from the internet, as in the clip
            if let block = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "webclip-local", encodedContentRuleList: #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#) { c.userContentController.add(block) }
            load()
        }
    }

    private func load() {
        loaded = false; fresh = true; wants = wants ?? shown ?? now
        let p = asset.page.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? asset.page
        web.load(URLRequest(url: URL(string: "webclip://asset/\(p)")!, cachePolicy: .reloadIgnoringLocalCacheData))
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded = true; draw() }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { trouble = e.localizedDescription }

    func show(_ t: Double) { now = t; wants = t; draw() }
    func give(_ v: Dict) { guard v != values else { return }; values = v; fresh = true; wants = wants ?? now; draw() }
    /// The song around it, known a moment after the page is opened.
    func hear(_ s: JSONValue?) { let s = s ?? .null; guard info["song"] != s else { return }; info["song"] = s; fresh = true; wants = wants ?? now; draw() }
    /// A file was changed, by an agent for example: the page begins anew where it stands.
    func files(are s: String) { defer { stamp = s }; if let stamp, stamp != s { trouble = nil; load() } }
    func close() { rate = 0; ticker?.cancel(); web.stopLoading(); web.navigationDelegate = nil }

    /// One second after another; what comes while the page draws waits, and only the last one counts.
    private func draw() {
        guard loaded, !busy, wants != nil else { return }
        busy = true
        Task {
            while loaded, let t = wants {
                wants = nil
                do {
                    if fresh {
                        if shown != nil, try await ask("return __webclip.own()") as? Bool == true { shown = nil; wants = t; load(); break }      // it begins from its first second with the new values
                        fresh = false; _ = try await ask("return await __webclip.start(values, info)", ["values": JSONValue.object(values).any, "info": JSONValue.object(info).any])
                    }
                    if try await ask("return await __webclip.seek(t)", ["t": t]) as? String == "again" { shown = nil; wants = t; load(); break }
                    shown = t; if trouble != nil { trouble = nil }
                } catch { trouble = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription }
            }
            busy = false; if loaded, wants != nil { draw() }
        }
    }
    private func ask(_ js: String, _ with: [String: Any] = [:]) async throws -> Any? { try await web.callAsyncJavaScript(js, arguments: with, contentWorld: .page) }

    private func run() {
        ticker?.cancel(); guard rate != 0 else { return }
        ticker = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16)); guard let self, !Task.isCancelled, rate != 0 else { return }
                let n = ContinuousClock.now, dt = last.duration(to: n); last = n
                now += (Double(dt.components.seconds) + Double(dt.components.attoseconds) * 1e-18) * rate; tick(now)
            }
        }
    }
}

/// The page sees only its own folder; the same as in motion/web/page.swift.
final class PageFiles: NSObject, WKURLSchemeHandler {
    let folder: URL
    init(_ f: URL) { folder = f.resolvingSymlinksInPath() }
    func webView(_ w: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!, f = folder.appendingPathComponent(url.path).standardizedFileURL
        guard f.path.hasPrefix(folder.path + "/"), let d = try? Data(contentsOf: f) else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let type = ["html": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css", "ttf": "font/ttf", "png": "image/png", "svg": "image/svg+xml", "mp4": "video/mp4"][f.pathExtension] ?? "application/octet-stream"
        var head = ["Content-Type": type, "Accept-Ranges": "bytes", "Access-Control-Allow-Origin": "*"], body = d, code = 200
        if let r = task.request.value(forHTTPHeaderField: "Range"), let m = r.firstMatch(of: #/bytes=(\d+)-(\d*)/#), let a = Int(m.1), a < d.count {
            let e = max(min(Int(m.2) ?? d.count - 1, d.count - 1), a); body = d.subdata(in: a..<(e + 1)); code = 206; head["Content-Range"] = "bytes \(a)-\(e)/\(d.count)"
        }
        head["Content-Length"] = String(body.count)
        task.didReceive(HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: head)!); task.didReceive(body); task.didFinish()
    }
    func webView(_ w: WKWebView, stop task: WKURLSchemeTask) {}
}

/// The page in the window, as wide as there is room. The page itself always has the size it is made for.
struct PagePicture: NSViewRepresentable {
    let page: LivePage
    final class Screen: NSView {
        let page: LivePage
        init(_ p: LivePage) { page = p; super.init(frame: .zero); addSubview(p.web) }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout(); guard bounds.width > 1 else { return }
            page.web.frame = bounds; page.web.pageZoom = bounds.width / (page.asset.size.width + 0.5)      // the half keeps the width from being rounded down
        }
    }
    func makeNSView(context: Context) -> Screen { Screen(page) }
    func updateNSView(_ v: Screen, context: Context) {}
}

struct LivePageView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var page: LivePage
    var body: some View {
        Stage(looking: model.looking, canvas: page.asset.size, margin: 0) { _, _ in
            ZStack { Color(hex: model.project.props["preview_bg"]?.string ?? "#2B2F3A"); PagePicture(page: page).id(ObjectIdentifier(page)) }
        }
        .overlay(alignment: .top) {
            if let t = page.trouble { Label(t, systemImage: "exclamationmark.triangle.fill").font(.callout).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(10).textSelection(.enabled) }
        }
    }
}

// MARK: - Its sliders

struct PageSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel
    @ObservedObject var pages: PageClips

    var body: some View {
        let l = Layer(d: d), a = model.pageAsset(l), w = model.wish(l)
        Section(a?.name ?? "Web Page") {
            if let a {
                let kin = model.kin(of: l)
                ForEach(a.shown(given)) { c in
                    if kin.contains(where: { $0.has(c) }) { HStack { control(c); KinButton(control: c, layer: l, value: given[c.id] ?? c.value) { put(c, $0) } } } else { control(c) }
                    if c.shared { others(a, c, l) }
                }
                HStack {
                    if model.clipOpen == nil || model.clipOpen != model.selection { Button("Open the Page") { if let id = model.selection { model.openClip(id) } }.help("The page itself, alive, while you move its sliders (or double-click the clip)") }
                    Spacer()
                    if given.isEmpty == false { Button("Reset") { set([:]) }.help("All values as the page says") }
                }
                if let t = w.flatMap(pages.trouble) { Text(t).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                ForEach(w.flatMap(pages.state)?.notes ?? [], id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            } else { Text("There is no page in \(l.pageFolder ?? "this folder"), or its asset.json cannot be read.").font(.caption).foregroundStyle(.red) }
        }
    }

    private var given: Dict { d["page"]?.object?["values"]?.object ?? [:] }
    private func set(_ v: Dict) { $d.obj("page").wrappedValue["values"] = v.isEmpty ? nil : .object(v) }
    private func put(_ c: PageAsset.Control, _ v: JSONValue) { var g = given; g[c.id] = v == c.value ? nil : v; set(g) }

    /// What the others in the project have, so that they stay one family.
    @ViewBuilder private func others(_ a: PageAsset, _ c: PageAsset.Control, _ l: Layer) -> some View {
        let all = model.sharedValues(a, c, but: l), mine = (given[c.id] ?? c.value).string
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Already in this project:")
                ForEach(all, id: \.value) { o in Label("\(o.value): \(o.names.joined(separator: ", "))", systemImage: o.value == mine ? "checkmark" : "circle").lineLimit(2) }
            }.font(.caption).foregroundStyle(all.contains { $0.value == mine } ? Color.secondary : .orange)
        }
    }

    @ViewBuilder private func control(_ c: PageAsset.Control) -> some View {
        let v = given[c.id] ?? c.value
        switch c.kind {
        case "number": SliderField(label: c.name, value: Binding(get: { (given[c.id] ?? c.value).double ?? c.min }, set: { put(c, .number(($0 * 1000).rounded() / 1000)) }), range: c.min...c.max)
        case "color": ColorPicker(c.name, selection: Binding(get: { Color(hex: (given[c.id] ?? c.value).string ?? "#FFFFFF") }, set: { put(c, .string($0.hex)) }), supportsOpacity: false)
        case "check": Toggle(c.name, isOn: Binding(get: { v == .bool(true) }, set: { put(c, .bool($0)) }))
        case "choice": Picker(c.name, selection: Binding(get: { v.string ?? "" }, set: { put(c, .string($0)) })) { ForEach(c.options, id: \.self) { Text($0).tag($0) } }
        default: TextField(c.name, text: Binding(get: { (given[c.id] ?? c.value).string ?? "" }, set: { put(c, .string($0)) }))
        }
    }
}

/// Said over the picture while the clip of a page is made.
struct PagesMaking: View {
    @ObservedObject var pages: PageClips
    var body: some View {
        if let n = pages.making {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(pages.left > 1 ? "Making “\(n)” anew, \(pages.left) to go…" : "Making “\(n)” anew…").font(.callout) }
                .padding(.horizontal, 10).padding(.vertical, 6).background(.regularMaterial, in: Capsule()).padding(8).allowsHitTesting(false)
        }
    }
}
