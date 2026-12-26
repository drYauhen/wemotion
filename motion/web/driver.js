// Runs in the page before any of its own scripts. It takes the clock away from the page: nothing moves until seek(t).
// What a page may offer: window.clip = {prepare(values, info), show(t)}, both may be async. CSS animations need nothing at all (motion/page.py).
// The same file is used where the clip is made (page.swift) and where the page is seen live (app, Page.swift).
(() => {
  const real = {raf: window.requestAnimationFrame.bind(window), timeout: window.setTimeout.bind(window)};
  let now = 0, id = 1, used = false; const EPOCH = 1700000000000, frames = new Map(), timers = new Map();
  performance.now = () => now;
  const D = Date;
  window.Date = class extends D { constructor(...a) { a.length ? super(...a) : super(EPOCH + now); } static now() { return EPOCH + now; } };
  window.requestAnimationFrame = f => (used = true, frames.set(++id, f), id);
  window.cancelAnimationFrame = i => frames.delete(i);
  window.setTimeout = (f, ms = 0, ...a) => (timers.set(++id, {f, at: now + Math.max(+ms || 0, 1), a}), id);
  window.setInterval = (f, ms = 0, ...a) => (timers.set(++id, {f, at: now + Math.max(+ms || 0, 1), every: Math.max(+ms || 0, 1), a}), id);
  window.clearTimeout = window.clearInterval = i => timers.delete(i);
  let s = 1234567; Math.random = () => { s = (s + 0x6D2B79F5) | 0; let x = Math.imul(s ^ s >>> 15, 1 | s); x = x + Math.imul(x ^ x >>> 7, 61 | x) ^ x; return ((x ^ x >>> 14) >>> 0) / 4294967296; };

  const STEP = 1000 / 60;
  function run(to) {                       // the page's own clock goes on in steps of 1/60 s, as in a browser
    for (;;) {
      const next = Math.min(now + STEP, to);
      for (;;) {
        const due = [...timers].filter(([, x]) => x.at <= next).sort((a, b) => a[1].at - b[1].at)[0];
        if (!due) break;
        const [i, x] = due; now = Math.max(now, x.at);
        if (x.every) x.at += x.every; else timers.delete(i);
        x.f(...x.a);
      }
      now = next;
      const list = [...frames.values()]; frames.clear(); for (const f of list) f(now);
      if (now >= to - 1e-6) return;
    }
  }
  const born = new WeakMap(); let started = false;
  // what the pictures of the web view leave out without a word
  function notes() {
    let flat = false, glass = false;
    for (const el of document.querySelectorAll("body, body *")) { const c = getComputedStyle(el); flat ||= c.transformStyle === "preserve-3d" || c.perspective !== "none"; glass ||= (c.backdropFilter || c.webkitBackdropFilter || "none") !== "none"; }
    return [flat && "3D transforms of CSS come out flat in the clip: 3D is made with WebGL", glass && "backdrop-filter is not seen in the clip"].filter(Boolean);
  }
  const own = () => !!(used || timers.size || frames.size) && !window.clip?.show;      // a script that adds up its steps can not go back
  const once = (el, ev) => new Promise(r => { el.addEventListener(ev, r, {once: true}); real.timeout(r, 3000); });
  window.__webclip = {
    own,
    async start(values, info) {
      const root = document.documentElement;
      for (const [k, v] of Object.entries(values)) { root.style.setProperty("--" + k, typeof v === "boolean" ? +v : v); for (const el of document.querySelectorAll(`[data-control="${k}"]`)) el.textContent = v; }
      if (document.readyState !== "complete") await new Promise(r => addEventListener("load", r, {once: true}));
      await document.fonts.ready;
      if (window.clip?.prepare) await window.clip.prepare(values, info);
      started = false;      // what `prepare` has made anew runs from the beginning
      await document.fonts.ready;
      for (const v of document.querySelectorAll("video")) { v.pause(); v.muted = true; if (v.readyState < 2) await once(v, "loadeddata"); }
      return notes();
    },
    async seek(t) {
      const ms = t * 1000;
      if (ms < now - 1e-6 && own()) return "again";
      if (ms > now) run(ms);
      for (const a of document.getAnimations({subtree: true})) {
        if (!born.has(a)) born.set(a, started ? now : 0);      // one that a script starts later counts from there
        a.pause(); a.currentTime = ms - born.get(a);
      }
      started = true;
      for (const s of document.querySelectorAll("svg")) { s.pauseAnimations(); s.setCurrentTime(t); }
      for (const v of document.querySelectorAll("video")) {
        const at = Math.min(t, v.duration - 1e-3) + 1e-4;
        if (Math.abs(v.currentTime - at) > 1e-5) { const p = once(v, "seeked"); v.currentTime = at; await p; }
      }
      if (window.clip?.show) await window.clip.show(t);
      return true;
    }
  };
})();
