// Pens: folded paper, round shapes, ribbons.
const W = 1000, H = 1200, cv = document.getElementById("c"), out = cv.getContext("2d"), sheet = new OffscreenCanvas(W, H), pen = sheet.getContext("2d");
let x = pen, val = {};
const WORLDS = {};                            // the styles: each has its own proportions, moves and drawing, and draws her at a beat
const rgb = c => [1, 3, 5].map(i => parseInt(c.slice(i, i + 2), 16)), hex = a => "#" + a.map(v => Math.round(clamp(v, 0, 255)).toString(16).padStart(2, "0")).join("");
const tint = (c, k) => { const to = k < 0 ? [30, 8, 40] : [255, 246, 226], a = rgb(c); return hex(a.map((v, i) => lerp(v, to[i], Math.abs(k)))); };
const V = (a, b) => ({x: a, y: b});

function poly(pts, c) { x.beginPath(); pts.forEach((q, i) => i ? x.lineTo(q.x, q.y) : x.moveTo(q.x, q.y)); x.closePath(); x.fillStyle = c; x.fill(); }
function curve(pts, c, closed = true) {      // a smooth outline through the points
  const n = pts.length; x.beginPath(); x.moveTo(pts[0].x, pts[0].y);
  for (let i = 0; i < (closed ? n : n - 1); i++) { const g = j => closed ? pts[(j + n) % n] : pts[clamp(j, 0, n - 1)], a = g(i - 1), b = g(i), d = g(i + 1), e = g(i + 2); x.bezierCurveTo(b.x + (d.x - a.x) / 6, b.y + (d.y - a.y) / 6, d.x - (e.x - b.x) / 6, d.y - (e.y - b.y) / 6, d.x, d.y); }
  if (c) { x.fillStyle = c; x.fill(); }
}
function disc(q, r, c, r2 = r, a = 0) { x.beginPath(); x.ellipse(q.x, q.y, r, r2, a, 0, 7); x.fillStyle = c; x.fill(); }
function sides(pts, w) { return pts.map((q, i) => { const a = pts[Math.max(0, i - 1)], b = pts[Math.min(pts.length - 1, i + 1)], l = Math.hypot(b.x - a.x, b.y - a.y) || 1, n = V(-(b.y - a.y) / l, (b.x - a.x) / l); return [V(q.x + n.x * w[i], q.y + n.y * w[i]), V(q.x - n.x * w[i], q.y - n.y * w[i])]; }); }
function ribbon(pts, w, c) { const s = sides(pts, w); curveOpen([...s.map(q => q[0])], [...s.map(q => q[1])].reverse(), c); }
function curveOpen(a, b, c) {                // two smooth sides, the ends straight
  x.beginPath(); const go = p => { for (let i = 0; i < p.length - 1; i++) { const g = j => p[clamp(j, 0, p.length - 1)], A = g(i - 1), B = g(i), C = g(i + 1), E = g(i + 2); x.bezierCurveTo(B.x + (C.x - A.x) / 6, B.y + (C.y - A.y) / 6, C.x - (E.x - B.x) / 6, C.y - (E.y - B.y) / 6, C.x, C.y); } };
  x.moveTo(a[0].x, a[0].y); go(a); x.lineTo(b[0].x, b[0].y); go(b); x.closePath(); x.fillStyle = c; x.fill();
}
function fold(pts, w, c, dark) { const s = sides(pts, w); poly([...s.map(q => q[0]), ...s.map(q => q[1]).reverse()], c); poly([...pts, ...s.map(q => q[d(s)]).reverse()], dark); }   // a folded strip: the right half in shade
const d = s => s[0][0].x > s[0][1].x ? 0 : 1;
const at = (a, b, k) => mix(a, b, k), INK = "#2A1626", RED = "#D8273C", CREAM = "#FFF8EC";
// the foot, turned a little to the side: with a slim heel or flat. `part`: all of it, or only what a low shoe covers
const HIGH = ["go-go boots", "ankle boots", "heels"].reduce((o, k) => ({...o, [k]: 1}), {});
function foot(a, t, c, dark, round, high, low) {
  const o = t.x > a.x ? 1 : -1, h = t.y - a.y, y = k => a.y + h * k, X = d => a.x + o * d, tip = V(t.x + o * 10, t.y);
  const pts = high ? [V(X(-9), a.y), V(X(8), a.y), V(X(15), y(.55)), tip, V(X(12), t.y), V(X(-3), y(.55)), V(X(-5), t.y), V(X(-9), t.y)]
    : [V(X(-8), a.y), V(X(8), a.y), V(X(14), y(.5)), V(t.x + o * 7, y(.72)), tip, V(X(-11), t.y), V(X(-12), y(.62))];
  x.save(); if (low) { x.beginPath(); [V(X(-20), y(high ? .3 : .34)), V(X(-6), y(high ? .42 : .4)), V(X(high ? 6 : 1), y(.74)), V(X(20), y(high ? .72 : .74)), V(t.x + o * 30, y(high ? .72 : .6)), V(t.x + o * 30, t.y + 9), V(X(-20), t.y + 9)].forEach((q, i) => i ? x.lineTo(q.x, q.y) : x.moveTo(q.x, q.y)); x.clip(); }
  poly(pts, c); if (round) disc(V(t.x + o * 5, t.y - 5), 6, c, 5); if (dark) poly(high ? [pts[0], V(X(-1), a.y), pts[5], pts[6], pts[7]] : [pts[0], V(X(-1), a.y), V(X(2), t.y), pts[5], pts[6]], dark);
  x.restore();
}
// from the knee down: `skin` null = it is not drawn
function shoes(k, a, t, skin, skinDark, c, dark, two, round) {
  const kind = val.shoes, high = !!HIGH[kind], strip = (p, w) => dark ? fold(p, w, c, dark) : ribbon(p, w, c), o = t.x > a.x ? 1 : -1;
  if (kind === "go-go boots") { if (skin || round) strip([at(k, a, .2), at(k, a, .36), a], [16, 15.5, 8.5]); return foot(a, t, c, dark, round, high); }
  if (kind === "ankle boots") { strip([at(k, a, .74), a], [12.5, 9]); return foot(a, t, c, dark, round, high); }
  if (kind === "sneakers") { strip([at(k, a, .87), a], [10.5, 9.5]); foot(a, t, c, dark, round, high); x.fillStyle = two; x.beginPath(); x.roundRect(Math.min(a.x - o * 13, t.x + o * 12), t.y - 6, Math.abs(t.x - a.x) + 25, 9, dark ? 0 : 4); x.fill(); return; }
  foot(a, t, skin || "rgba(255,248,236,.34)", skinDark, round, high);
  if (kind !== "barefoot") foot(a, t, c, dark, round, high, true);
  if (kind === "barefoot") ribbon([at(k, a, .93), at(k, a, .97)], [9.5, 9.5], kind === "barefoot" ? two : c);
}
