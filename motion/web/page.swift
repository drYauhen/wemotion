// Takes a web page picture by picture with the web view of macOS and writes a transparent ProRes 4444. Built and called by motion/page.py: a job as JSON on stdin,
// {"notes": [...]} on stdout. The window is never on the screen. The page sees only its own folder.
import AppKit
import WebKit
import Accelerate

let job = try JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as! [String: Any]
let folder = URL(fileURLWithPath: job["folder"] as! String).resolvingSymlinksInPath(), out = job["out"] as! String
let size = job["size"] as! [Int], W = size[0], H = size[1], fps = (job["fps"] as! NSNumber).doubleValue, duration = (job["duration"] as! NSNumber).doubleValue
let values = job["values"] as! [String: Any]

final class Files: NSObject, WKURLSchemeHandler {      // the same as in the app, Page.swift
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
    let driver = try String(contentsOfFile: job["driver"] as! String, encoding: .utf8)
    conf.userContentController.addUserScript(WKUserScript(source: driver, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    let block = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "webclip-local", encodedContentRuleList: #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#)
    conf.userContentController.add(block!)
    let rect = NSRect(x: 0, y: 0, width: W, height: H), web = WKWebView(frame: rect, configuration: conf)
    if job["transparent"] as! Bool { web.setValue(false, forKey: "drawsBackground"); web.underPageBackgroundColor = .clear }
    // a window that is never on the screen; it takes no focus
    let win = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = web; win.isOpaque = false; win.backgroundColor = .clear
    web.navigationDelegate = loaded
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in loaded.go = c; web.load(URLRequest(url: URL(string: "webclip://asset/\((job["page"] as! String).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)")!)) }
    let notes = try await web.callAsyncJavaScript("return await __webclip.start(values, info)", arguments: ["values": values, "info": ["size": size, "duration": duration, "fps": fps, "song": job["song"] ?? NSNull()]], contentWorld: .page) as? [String] ?? []
    let count = max(Int((duration * fps).rounded()), 1), pipe = Pipe(), ff = Process()
    ff.executableURL = URL(fileURLWithPath: job["ffmpeg"] as! String); ff.standardInput = pipe
    ff.arguments = "-y -v error -f rawvideo -pix_fmt rgba -s \(W)x\(H) -r \(fps) -i - -vf scale=out_color_matrix=bt709:out_range=tv -c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le -alpha_bits 16 -vendor apl0 -q:v 9 -color_primaries bt709 -color_trc bt709 -colorspace bt709".split(separator: " ").map(String.init) + [out]
    try ff.run()
    let shot = WKSnapshotConfiguration(); shot.afterScreenUpdates = true; shot.rect = rect
    shot.snapshotWidth = NSNumber(value: Double(W) / Double(win.backingScaleFactor))
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    // the first picture is asked for once more: a video in the page is not there at the first look
    _ = try await web.callAsyncJavaScript("return await __webclip.seek(0)", arguments: [:], contentWorld: .page); _ = try await web.takeSnapshot(configuration: shot); try await Task.sleep(for: .milliseconds(60))
    for i in 0..<count {
        _ = try await web.callAsyncJavaScript("return await __webclip.seek(t)", arguments: ["t": Double(i) / fps], contentWorld: .page)
        let cg = try await web.takeSnapshot(configuration: shot).cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high; ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        var v = vImage_Buffer(data: ctx.data!, height: vImagePixelCount(H), width: vImagePixelCount(W), rowBytes: W * 4); vImageUnpremultiplyData_RGBA8888(&v, &v, vImage_Flags(kvImageNoFlags))
        try pipe.fileHandleForWriting.write(contentsOf: Data(bytesNoCopy: ctx.data!, count: W * H * 4, deallocator: .none))
    }
    try pipe.fileHandleForWriting.close(); ff.waitUntilExit()
    guard ff.terminationStatus == 0 else { throw NSError(domain: "ffmpeg", code: Int(ff.terminationStatus)) }
    print(String(decoding: try JSONSerialization.data(withJSONObject: ["notes": notes]), as: UTF8.self))
}
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
Task { @MainActor in do { try await work(); exit(0) } catch {
    let e = error as NSError; FileHandle.standardError.write("\(e.userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription)\n".data(using: .utf8)!); exit(1) } }
app.run()
