// A page turned into frames by a Chromium browser that is already on the Mac. Nothing to install: node talks to it directly.
//   node render_chrome.mjs <asset folder> <out.mov | out folder for png> [--set id=value]... [--fps 30] [--at 1.2,2.5] [--browser path]
import {spawn} from "node:child_process"; import fs from "node:fs"; import http from "node:http"; import os from "node:os"; import path from "node:path";
const args = process.argv.slice(2), pos = [], set = {}, opt = {fps: 30, browser: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"};
for (let i = 0; i < args.length; i++) { if (args[i] === "--set") { const [k, ...v] = args[++i].split("="); set[k] = v.join("="); } else if (args[i].startsWith("--")) opt[args[i].slice(2)] = args[++i]; else pos.push(args[i]); }
const [dir, out] = pos, asset = JSON.parse(fs.readFileSync(path.join(dir, "asset.json"))), [W, H] = asset.size, fps = +opt.fps;
const values = Object.fromEntries((asset.controls ?? []).map(c => { const v = set[c.id]; return [c.id, v === undefined ? c.value : c.kind === "number" ? Math.min(c.max, Math.max(c.min, +v)) : c.kind === "check" ? v === "true" : v]; }));
for (const k in set) if (!(k in values)) throw new Error("no such control: " + k);
const T0 = performance.now(), sec = () => (performance.now() - T0) / 1000;

const root = fs.realpathSync(dir), types = {".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".ttf": "font/ttf", ".svg": "image/svg+xml", ".png": "image/png", ".mp4": "video/mp4"};
const server = http.createServer((q, r) => {   // only this asset's folder; ranges, for clips
  const f = path.join(root, decodeURIComponent(new URL(q.url, "http://x").pathname)); if (!f.startsWith(root + path.sep) || !fs.existsSync(f)) return r.writeHead(404).end();
  const b = fs.readFileSync(f), type = types[path.extname(f)] ?? "application/octet-stream", m = /bytes=(\d+)-(\d*)/.exec(q.headers.range ?? "");
  if (m) { const a = +m[1], e = m[2] ? +m[2] : b.length - 1; r.writeHead(206, {"content-type": type, "accept-ranges": "bytes", "content-range": `bytes ${a}-${e}/${b.length}`}); r.end(b.subarray(a, e + 1)); }
  else { r.writeHead(200, {"content-type": type, "accept-ranges": "bytes"}); r.end(b); }
}); await new Promise(r => server.listen(0, "127.0.0.1", r)); const port = server.address().port;

const profile = fs.mkdtempSync(path.join(os.tmpdir(), "webclip-"));   // never the person's own profile
const chrome = spawn(opt.browser, ["--headless=new", "--remote-debugging-port=0", "--user-data-dir=" + profile, "--no-first-run", "--no-default-browser-check", "--disable-background-networking", "--disable-component-update", "--disable-sync", "--disable-extensions",
  "--force-device-scale-factor=1", "--force-color-profile=srgb", "--hide-scrollbars", `--window-size=${W},${H}`, "--proxy-server=http://127.0.0.1:9", "--proxy-bypass-list=127.0.0.1", "--mute-audio", ...(opt.flags?.split(" ") ?? []), "about:blank"], {stdio: ["ignore", "ignore", "pipe"]});
const ws = await new Promise((ok, no) => { let s = ""; chrome.stderr.on("data", d => { s += d; const m = /ws:\/\/\S+/.exec(s); if (m) ok(m[0]); }); chrome.on("exit", () => no(new Error("browser: " + s))); });
const page = (await (await fetch(ws.replace("ws:", "http:").replace(/\/devtools.*/, "/json"))).json()).find(p => p.type === "page");
const sock = new WebSocket(page.webSocketDebuggerUrl); await new Promise(r => sock.onopen = r);
let id = 0; const wait = new Map(), errors = [];
sock.onmessage = e => { const m = JSON.parse(e.data); if (m.id) { const [ok, no] = wait.get(m.id); wait.delete(m.id); m.error ? no(new Error(m.error.message)) : ok(m.result); }
  else if (m.method === "Runtime.exceptionThrown") errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text); else if (m.method === "Network.loadingFailed") errors.push("not loaded: " + m.params.errorText); };
const send = (method, params = {}) => new Promise((ok, no) => { wait.set(++id, [ok, no]); sock.send(JSON.stringify({id, method, params})); });
const run = async x => { const r = await send("Runtime.evaluate", {expression: x, awaitPromise: true, returnByValue: true}); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text); return r.result.value; };
let code = 0;
try {
  await send("Page.enable"); await send("Runtime.enable"); await send("Network.enable");
  await send("Emulation.setDeviceMetricsOverride", {width: W, height: H, deviceScaleFactor: 1, mobile: false});
  if (asset.transparent) await send("Emulation.setDefaultBackgroundColorOverride", {color: {r: 0, g: 0, b: 0, a: 0}});
  await send("Page.addScriptToEvaluateOnNewDocument", {source: fs.readFileSync(new URL("driver.js", import.meta.url), "utf8")});
  await send("Page.navigate", {url: `http://127.0.0.1:${port}/${asset.page}`});
  for (let i = 0; i < 200 && !await run(`location.port==="${port}" && !!window.__webclip`).catch(() => false); i++) await new Promise(r => setTimeout(r, 25));
  await run(`__webclip.start(${JSON.stringify(values)}, ${JSON.stringify({size: asset.size, duration: asset.duration, fps})})`);
  const gpu = await run(`(()=>{const g=document.createElement("canvas").getContext("webgl2"),e=g?.getExtension("WEBGL_debug_renderer_info");return e?g.getParameter(e.UNMASKED_RENDERER_WEBGL):"no webgl"})()`), ready = sec();
  const movie = out.endsWith(".mov"), times = opt.at ? opt.at.split(",").map(Number) : Array.from({length: Math.round(asset.duration * fps)}, (_, i) => i / fps);
  let ff, done; if (movie) { ff = spawn("ffmpeg", ["-y", "-v", "error", "-f", "image2pipe", "-c:v", "png", "-r", String(fps), "-i", "-", "-vf", "scale=out_color_matrix=bt709:out_range=tv", "-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le", "-alpha_bits", "16", "-vendor", "apl0", "-q:v", "9", "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", out], {stdio: ["pipe", "inherit", "inherit"]}); done = new Promise((ok, no) => ff.on("exit", c => c ? no(new Error("ffmpeg " + c)) : ok())); } else fs.mkdirSync(out, {recursive: true});
  let tSeek = 0, tShot = 0;
  for (let i = 0; i < times.length; i++) {
    let a = performance.now(); await run(`__webclip.seek(${times[i]})`); let b = performance.now(); tSeek += b - a;
    const png = Buffer.from((await send("Page.captureScreenshot", {format: "png", optimizeForSpeed: true})).data, "base64"); tShot += performance.now() - b;
    if (!movie) fs.writeFileSync(path.join(out, String(i + 1).padStart(4, "0") + ".png"), png); else if (!ff.stdin.write(png)) await new Promise(r => ff.stdin.once("drain", r));
  }
  if (movie) { ff.stdin.end(); await done; }
  console.log(JSON.stringify({frames: times.length, seconds: +sec().toFixed(2), ready: +ready.toFixed(2), seek_ms: +(tSeek / times.length).toFixed(1), shot_ms: +(tShot / times.length).toFixed(1), gpu, errors}));
} catch (e) { console.error(e.message, errors); code = 1; }
const gone = new Promise(r => chrome.on("exit", r)); chrome.kill(); await gone; server.close(); server.closeAllConnections(); fs.rmSync(profile, {recursive: true, force: true, maxRetries: 5}); process.exit(code);
