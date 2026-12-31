// The style `thin line`: a tiny head, legs of one stroke, a huge skirt. Color lies a little beside the line, as in an old print.
// She moves like a bell on a thread: the skirt leads, arms and legs are soft and follow it.
{
const REST = {x: 0, y: 0, tilt: 0, lean: 0, hd: 0, le: [-84, 66], lh: [-70, 168], re: [84, 66], rh: [70, 168], lf: [24, 0], rf: [-20, 0], lk: 0, rk: 0};
const mk = o => ({...REST, ...o}), mir = p => { const f = a => [-a[0], a[1]]; return {x: -p.x, y: p.y, tilt: -p.tilt, lean: -p.lean, hd: -p.hd, le: f(p.re), lh: f(p.rh), re: f(p.le), rh: f(p.lh), lf: f(p.rf), rf: f(p.lf), lk: -p.rk, rk: -p.lk}; };
const A = {
  cross:  mk({x: 14, tilt: -5, lean: 3, hd: -9, le: [-96, 34], lh: [-46, 120], re: [104, -22], rh: [206, -66]}),
  lamp:   mk({x: -16, tilt: 6, lean: -4, hd: 10, le: [-62, -88], lh: [-20, -196], re: [98, 38], rh: [48, 124], lf: [10, 0], rf: [54, 0], rk: 14}),
  wide:   mk({x: 0, tilt: 3, lean: -2, hd: 6, le: [-108, -16], lh: [-214, 14], re: [108, -16], rh: [214, 14], lf: [-26, 0], rf: [26, 0]}),
  bow:    mk({x: 8, y: 46, tilt: -4, lean: 8, hd: 17, le: [-108, 56], lh: [-168, 142], re: [108, 56], rh: [168, 142], lf: [34, 0], rf: [-34, 0], lk: 54, rk: -54}),
  hop:    mk({x: 0, y: -74, tilt: -7, lean: 5, hd: -12, le: [-92, -56], lh: [-168, -138], re: [92, -56], rh: [168, -138], lf: [-74, -120], rf: [58, -66], lk: -34, rk: 30}),
  kick:   mk({x: -30, y: -8, tilt: 13, lean: -8, hd: -12, le: [-104, -30], lh: [-196, -92], re: [100, 24], rh: [200, 6], lf: [-12, 0], rf: [216, -176], rk: -14}),
  swing:  mk({x: 46, tilt: -14, lean: 8, hd: -12, le: [-78, -78], lh: [-58, -190], re: [106, 10], rh: [204, 52], lf: [-34, 0], rf: [30, 0], lk: 10}),
  halo:   mk({x: -30, tilt: 10, lean: -6, hd: 11, le: [-88, -76], lh: [-34, -178], re: [88, -76], rh: [34, -178], lf: [16, 0], rf: [-14, 0]}),
  rest:   mk({x: 6, tilt: -2, lean: 1, hd: -5}),
  rest2:  mk({x: -8, tilt: 3, lean: -2, hd: 6}),
};
const MOVES = {
  cool:    {keys: ["cross", "cross", "lamp", "lamp", "wide", "wide", "~cross", "bow"], snap: .5, ease: k => 1 - Math.exp(-6 * k) * Math.cos(9 * k) * (1 - k), bounce: .35},
  playful: {keys: ["hop", "bow", "~kick", "wide", "~hop", "bow", "kick", "lamp"], snap: .85, ease: k => k * k * (3 - 2 * k), bounce: 1},
  flowing: {keys: ["swing", "swing", "~swing", "~swing", "halo", "halo", "~halo", "~halo"], snap: 1, ease: k => k, bounce: .2, glide: 1},
  "just standing": {keys: ["rest", "rest", "rest", "rest", "rest2", "rest2", "rest2", "rest2"], snap: 1, ease: k => k, bounce: .12, glide: 1},
};
const named = n => n[0] === "~" ? mir(A[n.slice(1)]) : A[n], num = (a, b, k) => typeof a === "number" ? lerp(a, b, k) : [lerp(a[0], b[0], k), lerp(a[1], b[1], k)];
function where(b0) {
  const m = MOVES[val.manner], b = b0 + 64, i = Math.floor(b), n = m.keys.length, o = {}, e = .5 + .72 * val.energy, f = b - i;
  if (m.glide) { const g = (b % 8) / 8 * 4, j = Math.floor(g), k = (1 - Math.cos(Math.PI * (g - j))) / 2, a = named(m.keys[(j * 2 + 7) % 8]), c = named(m.keys[j * 2 % 8]); for (const q in a) o[q] = num(a[q], c[q], k); }
  else { const k = m.ease(clamp(f / m.snap)), a = named(m.keys[(i + n - 1) % n]), c = named(m.keys[i % n]); for (const q in a) o[q] = num(a[q], c[q], k); }
  for (const q of ["x", "y", "tilt", "lean", "hd"]) o[q] *= e;
  const s = .62 + .52 * val.energy; for (const q of ["lf", "rf"]) o[q] = [o[q][0], o[q][1] * s];
  o.y += m.bounce * e * 12 * Math.cos(f * 2 * Math.PI);
  const wave = 7 * e * Math.sin(b * Math.PI / 2); o.lh = [o.lh[0], o.lh[1] + wave]; o.rh = [o.rh[0], o.rh[1] - wave];
  const P = V(o.x, -606 + o.y), C = add(P, up(o.lean, 92)), H = add(C, up(o.lean + o.hd * .5, 78));
  return {o, W: P, C, H, hd: o.hd + o.lean};
}
const bend = (a, c, b, n = 14) => Array.from({length: n + 1}, (_, i) => { const t = i / n, u = 1 - t; return V(u * u * a.x + 2 * u * t * c.x + t * t * b.x, u * u * a.y + 2 * u * t * c.y + t * t * b.y); });
const via = (a, m, b) => bend(a, V(2 * m.x - (a.x + b.x) / 2, 2 * m.y - (a.y + b.y) / 2), b);
const thick = () => 1.5 + 3.6 * val.line;
function stroke(p, c, w = thick(), press = 0) { const n = p.length - 1; ribbon(p, p.map((_, i) => w * (.72 + .4 * Math.sin(Math.PI * (i / n * .8 + .1)) + press * (i / n - .5))), c); disc(p[0], w * .78, c); disc(p[n], w * .78, c); }
function shape(pts, fill, off = [0, 0], w = thick()) { if (fill) { x.save(); x.translate(off[0], off[1]); curve(pts, fill); x.restore(); } if (w) { curve(pts, null); x.strokeStyle = val.ink; x.lineWidth = w * 1.7; x.lineJoin = "round"; x.stroke(); } }

const SKIRT = {   // right side from the waist down to the middle of the hem
  "A-line": [[14, 0], [70, 92], [128, 200], [172, 292], [120, 312], [58, 300], [0, 314]],
  full:     [[14, 0], [112, 22], [214, 116], [222, 214], [120, 274], [56, 282], [0, 284]],
  narrow:   [[14, 0], [86, 62], [108, 158], [82, 262], [54, 316], [28, 322], [0, 322]],
  long:     [[14, 0], [60, 120], [112, 290], [170, 480], [176, 542], [86, 556], [0, 552]],
};
function skirt(b, q) {
  const e = where(b - .22), slow = where(b - .5), w = .62 + .76 * val.skirt, push = (e.W.x - q.W.x) * 1.5 + (slow.W.x - q.W.x) * .5, a = (q.o.tilt * .4 + e.o.tilt * .6) * D, puff = clamp((q.W.y - e.W.y) * -.0045, -.16, .2), half = SKIRT[val.dress], long = half[6][1];
  const go = (u, v) => { const k = clamp(v / long, 0, 1.1), X = u * w * (1 - puff * .5 * k) + push * k ** 1.4 + 5 * k * Math.sin(u * .03 + b * Math.PI), Y = v * (1 + puff * -.7); return V(q.W.x + X * Math.cos(a) + Y * -Math.sin(a), q.W.y + X * Math.sin(a) + Y * Math.cos(a)); };
  return {go, long, w: Math.max(...half.map(p => p[0])), pts: [...half.map(p => go(...p)), ...half.slice(0, 6).reverse().map(p => go(-p[0], p[1]))]};
}
function pattern(s, b) {
  const L = s.long, R = s.w, two = val.second;
  if (val.pattern === "stripes") { const n = val.dress === "long" ? 5 : 3; for (let i = 0; i < n; i++) { const y = L * (.2 + i * .84 / n), h = L * .36 / n, top = [], bot = []; for (let j = 0; j <= 8; j++) { const u = lerp(-R * 1.1, R * 1.1, j / 8), c = 26 * (1 - (j / 4 - 1) ** 2) - 13; top.push(s.go(u, y + c)); bot.push(s.go(u, y + h * (1.05 + .22 * Math.sin(i * 2 + j * .5)) + c)); } curveOpen(top, bot.reverse(), two); } }
  if (val.pattern === "geometric") { const G = 2.399963; for (let i = 1; i < 26; i++) { const r = Math.sqrt(i / 25), u = R * r * Math.cos(i * G), v = L * (.56 + .5 * r * Math.sin(i * G)), c = s.go(u, v), z = R * (.05 + .045 * (i * 7 % 4) / 3) * (.55 + .75 * v / L); if (i % 3) disc(c, z, two); else { x.beginPath(); x.arc(c.x, c.y, z * 1.1, 0, 7); x.strokeStyle = two; x.lineWidth = thick() * 1.9; x.stroke(); } } }
}
function folds(s) { for (const [u, k0, k1] of [[-.5, .1, .8], [-.18, .16, .62], [.2, .12, .9], [.55, .2, .7]]) stroke([0, .25, .5, .75, 1].map(j => { const v = s.long * lerp(k0, k1, j); return s.go(u * s.w * Math.sin(Math.min(1, v / s.long + .15) * 1.5), v); }), val.ink, thick() * .55); }

function shoe(leg, o) {          // `leg` runs from the hip to the ankle, o: where the toe looks
  const kind = val.shoes, n = leg.length - 1, a = leg[n], p = leg[n - 2], dir = Math.atan2(a.y - p.y, a.x - p.x) - Math.PI / 2, c = val.boots, w = thick(), high = HIGH[kind];
  const cuff = {"go-go boots": .56, "ankle boots": .84, sneakers: .93}[kind];
  if (cuff) { const part = leg.slice(Math.round(n * cuff)), m = part.length - 1, wd = k => part.map((_, i) => (kind === "go-go boots" ? 13 - 5 * i / m : 9.5) + k); ribbon(part, wd(w * .85), val.ink); ribbon(part, wd(-w * .3), c); }
  x.save(); x.translate(a.x, a.y); x.rotate(dir); x.scale(o, 1);
  const f = kind === "barefoot" ? null : high ? [[-9, -6], [8, -6], [17, 14], [42, 32], [22, 34], [2, 20], [-3, 34], [-9, 34]] : kind === "sneakers" ? [[-11, -4], [8, -4], [18, 6], [38, 12], [40, 24], [-12, 24]] : [[-9, 6], [2, 14], [18, 13], [36, 18], [32, 25], [-9, 24]];
  if (!f) stroke([V(0, -4), V(-5, 13), V(0, 21), V(14, 20), V(30, 24)], val.ink); else { if (kind !== "go-go boots" && kind !== "ankle boots" && kind !== "sneakers") stroke([V(0, -8), V(-2, 8)], val.ink); poly(P2(f), c); x.beginPath(); f.forEach((q, i) => i ? x.lineTo(...q) : x.moveTo(...q)); x.closePath(); x.strokeStyle = val.ink; x.lineWidth = w * 1.4; x.lineJoin = "round"; x.stroke(); if (kind === "sneakers") { x.beginPath(); x.rect(-13, 16, 54, 9); x.fillStyle = CREAM; x.fill(); x.stroke(); } }
  x.restore();
}

const Z = .8;                    // the hairdos are drawn for a larger head
function hanging(b, q, h, lead) {
  const a = q.hd * D, n = 9;
  h.locks.forEach((L, i) => { const [side, length, spread, w, late] = L, from = h.from ?? -8, sc = Z, many = h.braid ? 1 : 7;
    for (let j = 0; j < many; j++) { const u = many === 1 ? 0 : j / (many - 1) * 2 - 1, len = length * (h.blunt ? 1 : 1 - .16 * ((j * 5 + i * 3) % 4) / 3), r = V(q.H.x + sc * (side * Math.cos(a) - from * Math.sin(a)), q.H.y + sc * (from * Math.cos(a) + side * Math.sin(a))), pts = [];
      for (let g = 0; g <= n; g++) { const k = g / n, e = where(b - k * late * (.35 + 1.2 * val.swing)); pts.push(V(r.x + (e.H.x - q.H.x) * (1 + .9 * val.swing) * Math.min(1, k * 1.8) + spread * .9 * k ** (from < -10 ? .55 : 1.2) + u * w * (.55 + .75 * k) + (h.blunt ? 0 : 6 * k * Math.sin(k * 7 + j + i - b * Math.PI / 2)), r.y + (e.H.y - q.H.y) * .5 * k + len * k * .92 - (from < -40 ? 30 * Math.sin(Math.PI * Math.min(1, k * 2.2)) : 0))); }
      if (h.braid) { for (let g = 0; g < n; g++) { const c = at(pts[g], pts[g + 1], .5), t = Math.atan2(pts[g + 1].y - pts[g].y, pts[g + 1].x - pts[g].x); disc(c, 13 - g * .5, val.hairColor, 9.5 - g * .4, t); } disc(pts[n], 6, val.color); }
      else { const wide = h.blunt ? 5.2 : 4.4; ribbon(pts, pts.map((_, g) => wide * (h.blunt ? 1 : 1 - .72 * g / n)), val.hairColor); } } });
}
const paper = pts => curve(P2(pts), val.hairColor);
function head(q, h) {
  x.save(); x.translate(q.H.x, q.H.y); x.rotate(q.hd * D); x.scale(Z, Z); const w = thick() / Z;
  for (const o of h.back) paper(o); for (const [a, y, r] of h.knot || []) disc(V(a, y), r, val.color);
  disc(V(0, 5), 31, CREAM, 40); x.beginPath(); x.ellipse(0, 5, 31, 40, 0, 0, 7); x.strokeStyle = val.ink; x.lineWidth = w * 1.5; x.stroke();
  if (val.face) { x.strokeStyle = rgb(val.ink).reduce((p, c) => p + c, 0) > 420 ? INK : val.ink; x.lineCap = "round"; x.lineWidth = w * 1.5; for (const s of [-1, 1]) { x.beginPath(); x.arc(s * 13, -1, 7, .12 * Math.PI, .88 * Math.PI); x.stroke(); } disc(V(0, 23), 6, RED, 4); disc(V(-19, 14), 6, "rgba(232,92,92,.32)"); disc(V(19, 14), 6, "rgba(232,92,92,.32)"); }
  for (const o of h.front) paper(o.p);
  if (h.band) { x.strokeStyle = val.color; x.lineWidth = 8; x.lineCap = "butt"; x.beginPath(); x.moveTo(-41, -27); x.quadraticCurveTo(0, -66, 41, -27); x.stroke(); }
  if (h.tie && !(h.knot || []).length) disc(V(0, -49), 17, val.color, 6);
  if (h.hoops) { x.strokeStyle = val.second; x.lineWidth = w * 1.8; for (const s of [-1, 1]) { x.beginPath(); x.arc(s * 36, 32, 13, 0, 7); x.stroke(); } }
  x.restore();
}
function inHand(b, h, q) {
  const e = where(b - .35), sway = (e.C.x - q.C.x) * .9, c = val.color, k = val.second;
  if (val.holds === "flower") { const t = V(h.x + 10 + sway, h.y - 74); stroke(via(V(h.x - 4, h.y + 26), V(h.x + 8, h.y - 20), t), val.ink, thick() * .8); for (let i = 0; i < 5; i++) { const a = i * 1.2566 + b * .25; disc(V(t.x + 15 * Math.cos(a), t.y + 15 * Math.sin(a)), 14, c, 9, a); } disc(t, 8, k); }
  if (val.holds === "heart") { const s = 1 + .14 * Math.exp(-4 * (((b % 1) + 1) % 1)); x.save(); x.translate(h.x, h.y - 26); x.scale(s, s); x.rotate(sway * .004); x.beginPath(); x.moveTo(0, 26); x.bezierCurveTo(-44, -4, -26, -38, 0, -14); x.bezierCurveTo(26, -38, 44, -4, 0, 26); x.fillStyle = RED; x.fill(); x.restore(); }
  if (val.holds === "balloon") { const t = V(q.C.x + 100 + Math.log(1 + Math.exp((h.x - q.C.x - 100) / 25)) * 25 + sway * 1.6, Math.max(h.y - 170, -905));   // never before her face
    stroke(via(h, V((h.x + t.x) / 2 + 12 * Math.sin(b * Math.PI / 2), (h.y + t.y) / 2), t), val.ink, thick() * .5); disc(V(t.x + 5, t.y - 36), 37, c, 45, sway * .004); x.beginPath(); x.ellipse(t.x, t.y - 40, 37, 45, sway * .004, 0, 7); x.strokeStyle = val.ink; x.lineWidth = thick() * 1.4; x.stroke(); }
}
WORLDS["thin line"] = b => {
  pen.translate(W / 2, 1140); pen.scale(1.13, 1.13);
  const q = where(b), h = HAIR[val.hair], o = q.o, s = skirt(b, q), side = V(Math.cos(o.lean * D), Math.sin(o.lean * D)), S0 = add(q.C, V(-34 * side.x, -34 * side.y + 2)), S1 = add(q.C, V(34 * side.x, 34 * side.y + 2));
  hanging(b, q, h);
  const lift = HIGH[val.shoes] ? 34 : 25;
  for (const [f, k, d] of [[o.rf, o.rk, 1], [o.lf, o.lk, -1]]) { const hip = s.go(d * 16, Math.min(s.long * .7, 190)), toe = f[0] === 0 ? d : Math.abs(f[1]) > 40 ? Math.sign(f[0]) : d, an = V(f[0] + o.x * .25, f[1] - lift), m = at(hip, an, .5); const leg = via(hip, V(m.x + k, m.y - Math.abs(k) * .1), an); stroke(leg, val.ink, thick() * 1.12); shoe(leg, toe); }
  // the skirt: color, pattern, then the line, which does not quite meet them
  x.save(); x.translate(9, 7); curve(s.pts, val.color); x.clip(); pattern(s, b); x.restore();
  if (val.pattern === "plain") folds(s); shape(s.pts, null);
  const wa = V(13 * side.x, 13 * side.y), body = [V(S0.x + 4, S0.y + 6), at(q.C, q.W, .2), V(S1.x - 4, S1.y + 6), at(S1, add(q.W, wa), .55), add(q.W, wa), V(q.W.x - wa.x, q.W.y - wa.y), at(S0, V(q.W.x - wa.x, q.W.y - wa.y), .55)];
  poly(body.map(c => V(c.x + 4, c.y + 3)), val.color); x.beginPath(); body.forEach((c, i) => i ? x.lineTo(c.x, c.y) : x.moveTo(c.x, c.y)); x.closePath(); x.strokeStyle = val.ink; x.lineWidth = thick() * 1.5; x.lineJoin = "round"; x.stroke();
  stroke([V(q.W.x - wa.x * 1.35, q.W.y - wa.y), V(q.W.x + wa.x * 1.35, q.W.y + wa.y)], val.second, 6);
  stroke([S0, V(q.C.x, q.C.y - 1), S1], val.ink); stroke([q.C, at(q.C, q.H, .62)], val.ink);
  head(q, h);
  for (const [p, e, f, d] of [[S0, o.le, o.lh, -1], [S1, o.re, o.rh, 1]]) { const hand = V(q.C.x + f[0], q.C.y + f[1]); if (d > 0) inHand(b, hand, q); stroke(via(p, V(q.C.x + e[0], q.C.y + e[1]), hand), val.ink); disc(hand, thick() * 1.7, val.ink); }
};
}
