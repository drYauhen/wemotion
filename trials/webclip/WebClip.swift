// The same as render_chrome.mjs with the web view of macOS: nothing to install, could live in the app as it is.
//   swiftc -O WebClip.swift -o webclip;  ./webclip <asset folder> <out.mov | folder> [--set id=value]... [--fps 30] [--at 1.2,2.5]
import AppKit
import WebKit
import Accelerate

var pos: [String] = [], set: [String: String] = [:], opt: [String: String] = [:]
var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    if a == "--set" { let p = it.next()!.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init); set[p[0]] = p[1] }
    else if a.hasPrefix("--") { opt[String(a.dropFirst(2))] = it.next() } else { pos.append(a) }
}
let folder = URL(fileURLWithPath: pos[0]).resolvingSymlinksInPath(), out = pos[1]
let asset = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("asset.json"))) as! [String: Any]
let size = asset["size"] as! [Int], W = size[0], H = size[1], fps = Double(opt["fps"] ?? "30")!, duration = (asset["duration"] as! NSNumber).doubleValue
var values: [String: Any] = [:]
for c in asset["controls"] as? [[String: Any]] ?? [] {
    let id = c["id"] as! String; values[id] = c["value"]
    if let v = set[id] { switch c["kind"] as! String {
        case "number": values[id] = min((c["max"] as! NSNumber).doubleValue, max((c["min"] as! NSNumber).doubleValue, Double(v)!))
        case "check": values[id] = v == "true"
        default: values[id] = v } }
}
let started = Date()

final class Files: NSObject, WKURLSchemeHandler {      // the page sees only its own folder
    func webView(_ w: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!, f = folder.appendingPathComponent(url.path).standardizedFileURL
        guard f.path.hasPrefix(folder.path + "/"), let d = try? Data(contentsOf: f) else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let type = ["html": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css", "ttf": "font/ttf", "png": "image/png", "svg": "image/svg+xml", "mp4": "video/mp4"][f.pathExtension] ?? "application/octet-stream"
        var head = ["Content-Type": type, "Accept-Ranges": "bytes", "Access-Control-Allow-Origin": "*"], body = d, code = 200
        if let r = task.request.value(forHTTPHeaderField: "Range"), let m = r.firstMatch(of: #/bytes=(\d+)-(\d*)/#) {
            let a = Int(m.1)!, e = min(Int(m.2) ?? d.count - 1, d.count - 1); body = d.subdata(in: a..<(e + 1)); code = 206; head["Content-Range"] = "bytes \(a)-\(e)/\(d.count)"
        }
        head["Content-Length"] = String(body.count)
        task.didReceive(HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: head)!); task.didReceive(body); task.didFinish()
    }
    func webView(_ w: WKWebView, stop task: WKURLSchemeTask) {}
}
final class Loaded: NSObject, WKNavigationDelegate {
    var go: CheckedContinuation<Void, Error>?
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { go?.resume(); go = nil }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { go?.resume(throwing: e); go = nil }
}

@MainActor func work() async throws {
    let conf = WKWebViewConfiguration(); let files = Files(), loaded = Loaded()
    conf.websiteDataStore = .nonPersistent(); conf.setURLSchemeHandler(files, forURLScheme: "webclip")
    conf.mediaTypesRequiringUserActionForPlayback = []
    let driver = try String(contentsOf: URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent(opt["driver"] ?? "driver.js"), encoding: .utf8)
    conf.userContentController.addUserScript(WKUserScript(source: driver, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    let block = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "webclip-local", encodedContentRuleList: #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#)
    conf.userContentController.add(block!)
    let rect = NSRect(x: 0, y: 0, width: W, height: H), web = WKWebView(frame: rect, configuration: conf)
    if asset["transparent"] as? Bool ?? false { web.setValue(false, forKey: "drawsBackground"); web.underPageBackgroundColor = .clear }
    // a window that is never on the screen; it takes no focus
    let win = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = web; win.isOpaque = false; win.backgroundColor = .clear
    if opt["window"] == "shown" { win.setFrameOrigin(NSPoint(x: -20000, y: -20000)); win.orderBack(nil) }
    web.navigationDelegate = loaded
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in loaded.go = c; web.load(URLRequest(url: URL(string: "webclip://asset/\(asset["page"] as! String)")!)) }
    _ = try await web.callAsyncJavaScript("return await __webclip.start(values, info)", arguments: ["values": values, "info": ["size": size, "duration": duration, "fps": fps]], contentWorld: .page)
    let ready = Date().timeIntervalSince(started)

    let times = opt["at"].map { $0.split(separator: ",").map { Double($0)! } } ?? (0..<Int((duration * fps).rounded())).map { Double($0) / fps }
    let movie = out.hasSuffix(".mov"), pipe = Pipe(), ff = Process()
    if movie {
        ff.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg"); ff.standardInput = pipe
        ff.arguments = "-y -v error -f rawvideo -pix_fmt rgba -s \(W)x\(H) -r \(fps) -i - -vf scale=out_color_matrix=bt709:out_range=tv -c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le -alpha_bits 16 -vendor apl0 -q:v 9 -color_primaries bt709 -color_trc bt709 -colorspace bt709".split(separator: " ").map(String.init) + [out]
        try ff.run()
    } else { try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true) }
    let shot = WKSnapshotConfiguration(); shot.afterScreenUpdates = true; shot.rect = rect
    shot.snapshotWidth = NSNumber(value: Double(W) / Double(win.backingScaleFactor))
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!; var tSeek = 0.0, tShot = 0.0, got = ""
    for (i, t) in times.enumerated() {
        let a = Date(); _ = try await web.callAsyncJavaScript("return await __webclip.seek(t)", arguments: ["t": t], contentWorld: .page); let b = Date(); tSeek += b.timeIntervalSince(a)
        let im = try await web.takeSnapshot(configuration: shot); let cg = im.cgImage(forProposedRect: nil, context: nil, hints: nil)!; tShot += Date().timeIntervalSince(b)
        if i == 0 { got = "\(cg.width)x\(cg.height) \(cg.bitsPerComponent) bit \(cg.colorSpace?.name as String? ?? "?") screen x\(win.backingScaleFactor)" }
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high; ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        if movie {
            var v = vImage_Buffer(data: ctx.data!, height: vImagePixelCount(H), width: vImagePixelCount(W), rowBytes: W * 4); vImageUnpremultiplyData_RGBA8888(&v, &v, vImage_Flags(kvImageNoFlags))
            try pipe.fileHandleForWriting.write(contentsOf: Data(bytesNoCopy: ctx.data!, count: W * H * 4, deallocator: .none))
        } else { try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out).appendingPathComponent(String(format: "%04d.png", i + 1))) }
    }
    if movie { try pipe.fileHandleForWriting.close(); ff.waitUntilExit() }
    let n = Double(times.count)
    print(String(format: "{\"frames\":%d,\"seconds\":%.2f,\"ready\":%.2f,\"seek_ms\":%.1f,\"shot_ms\":%.1f,\"snapshot\":\"%@\"}", times.count, Date().timeIntervalSince(started), ready, tSeek / n * 1000, tShot / n * 1000, got))
}
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
Task { @MainActor in do { try await work(); exit(0) } catch { FileHandle.standardError.write("\(error)\n".data(using: .utf8)!); exit(1) } }
app.run()
