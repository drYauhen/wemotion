// The style `color bands`: bands of color run through her from the hair to the hem. One builder for all girls of the style.
// Her body leads, whatever is made of bands comes after it: each point of a band is where its root was a moment ago.
(() => {
const x = pen, L = lerp, soft = k => k * k * (3 - 2 * k), mod = (a, n) => ((a % n) + n) % n;
const V2 = (a, b, k = 1) => [a[0] + b[0] * k, a[1] + b[1] * k], L2 = (a, b, k) => [L(a[0], b[0], k), L(a[1], b[1], k)], up = (a, l) => [Math.sin(a * D) * l, -Math.cos(a * D) * l];
// ---- pens (points are [x, y] here)
function cr(p, closed, n = 14) { const o = [], N = p.length, g = i => closed ? p[(i + N) % N] : p[clamp(i, 0, N - 1)]; for (let i = 0; i < (closed ? N : N - 1); i++) { const a = g(i - 1), b = g(i), c = g(i + 1), d = g(i + 2); for (let j = 0; j < n; j++) { const t = j / n, q = k => .5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t * t * t); o.push([q(0), q(1)]); } } if (!closed) o.push(p[N - 1]); return o; }
const trace = p => { x.beginPath(); p.forEach((q, i) => i ? x.lineTo(q[0], q[1]) : x.moveTo(q[0], q[1])); x.closePath(); }, fill = (p, c) => { trace(p); x.fillStyle = c; x.fill(); }, blob = (p, c) => fill(cr(p, true), c);
const ell = (a, b, r, s, c) => { x.beginPath(); x.ellipse(a, b, r, s, 0, 0, 7); x.fillStyle = c; x.fill(); };
const line = (p, w, c) => { x.beginPath(); cr(p).forEach((q, i) => i ? x.lineTo(q[0], q[1]) : x.moveTo(q[0], q[1])); x.lineWidth = w; x.strokeStyle = c; x.lineCap = x.lineJoin = "round"; x.stroke(); };
function edges(p, w, n = 12) { const W = cr(w.map((v, i) => [i, v]), false, 40), q = cr(p, false, n), m = q.length - 1, l = [], r = []; q.forEach((u, i) => { const a = q[Math.max(0, i - 1)], b = q[Math.min(m, i + 1)], d = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1, v = W[Math.round(i / m * (W.length - 1))][1] / 2, nx = -(b[1] - a[1]) / d * v, ny = (b[0] - a[0]) / d * v; l.push([u[0] + nx, u[1] + ny]); r.push([u[0] - nx, u[1] - ny]); }); return [l, r]; }
function tube(p, w, c, round = true) { const [l, r] = edges(p, w); fill([...l, ...r.reverse()], c); if (round) { ell(...p[0], w[0] / 2, w[0] / 2, c); const z = w.at(-1) / 2; ell(...p.at(-1), z, z, c); } }
const local = (q, f) => { x.save(); x.translate(q.H[0], q.H[1]); x.rotate(q.hd * D); f(); x.restore(); };
// ---- colors: [main, bright, warm, dark, cool, light]
const SETS = {
  sunset: ["#EE6B2D", "#F3A92B", "#E8567F", "#5B2333", "#2C8C8A", "#FFF6E2"],
  sea: ["#1F7FA8", "#7CC9C3", "#F2A65A", "#17324F", "#E4586A", "#FBF3DF"],
  berries: ["#C22E5B", "#F29CB2", "#8E4A9E", "#3B1B3F", "#F2B134", "#FFF1EA"],
  garden: ["#4E8B4A", "#F2C53D", "#E9785B", "#24402F", "#8CB9D6", "#FDF6E0"],
  night: ["#5A4FCF", "#F25F9C", "#F9B24E", "#1E1B45", "#35B6C4", "#F4EEFF"],
  coffee: ["#A9643A", "#E3B47C", "#D9825B", "#3E2723", "#7B8F6A", "#FAEFDC"],
};
let C, HAIR, LEG, SLEEVE;
const take = (list, n) => { const a = Array.from({length: n}, (_, i) => list[i % list.length]); if (n > 2 && a[n - 1] === a[0]) a[n - 1] = list[1] === a[n - 2] ? list[2] : list[1]; return a; };   // the last lies beside the first when the colors move on
function colors() {
  const hairN = Math.round(val.hairCount), wearN = Math.round(val.wearCount);
  C = SETS[val.palette] || [1, 2, 3, 4, 5, 6].map(i => val["band" + i]); const [O, M, R, B, T, W] = C;
  HAIR = take(val.hairBands === "shades of one color" ? [.12, .42, -.14, -.42].map(k => tint(val.hairColor, k)) : [R, M, O, B], hairN);
  LEG = val.wear === "overall" ? Array.from({length: wearN}, (_, i) => i === wearN >> 1 ? W : T) : take([T, W, M, O, B, R], wearN); SLEEVE = val.wear === "overall" ? [W, T, M] : [W, O, B];
}
const top = () => val.wear === "overall" ? C[4] : C[0];
// The colors go one band further on some of the beats, all the way round in 16
const flow = (b, n) => { let s = 0; if (val.flow) for (let i = 0; i < n; i++) s += soft(clamp((mod(b, 16) - Math.min(14.6, Math.round((i + .5) * 16 / n))) / .9)); return s; };
function between(l, r, cs, shift = 0) {
  const n = cs.length, j = Math.floor(shift), f = shift - j; fill([...l, ...r.slice().reverse()], cs[mod(n - 1 - j, n)]);
  for (let i = 0; i <= n; i++) { const k0 = i ? (i - 1 + f) / n : 0, k1 = Math.min(1, (i + f) / n); if (k1 - k0 < .002) continue; const e = Math.min(1, k1 + .01), at = k => l.map((q, m) => L2(q, r[m], k)); fill([...at(k0), ...at(e).reverse()], cs[mod(i - 1 - j, n)]); }
}
const bands = (p, w, cs, shift) => between(...edges(p, w), cs, shift);
function rings(X, Y, rx, ry, cs, shift = 0) {   // round in round, they come out of the middle
  const n = cs.length, j = Math.floor(shift), f = shift - j; ell(X, Y, rx, ry, cs[mod(n - 1 - j, n)]);
  for (let i = n - 1; i >= 0; i--) { const k = (i + f) / n; if (k > .02) ell(X, Y, rx * k, ry * k, cs[mod(i - 1 - j, n)]); }
}
// ---- the moves. Arms: 0 hangs down, 90 to the side, 180 up; lu, lf = left upper arm, forearm. fl, fr = where the feet stand, ll, lr = how high they are.
const ZERO = {hx: 0, hy: 0, ht: 0, st: 0, lean: 0, hd: 0, lu: 20, lf: 10, ru: 20, rf: 10, fl: -56, fr: 56, ll: 0, lr: 0};
const pose = o => ({...ZERO, ...o}), mir = p => ({hx: -p.hx, hy: p.hy, ht: -p.ht, st: -p.st, lean: -p.lean, hd: -p.hd, lu: p.ru, lf: p.rf, ru: p.lu, rf: p.lf, fl: -p.fr, fr: -p.fl, ll: p.lr, lr: p.ll});
const sway = pose({hx: 44, hy: 6, ht: -10, st: 9, lean: -7, hd: 11, lu: 142, lf: 178, ru: 52, rf: 24, fl: -92, fr: 44}),
  wide = pose({hx: -14, hy: 12, ht: 6, st: -6, lean: 3, hd: -8, lu: 92, lf: 124, ru: 104, rf: 74, fl: -104, fr: 96}),
  reach = pose({hy: -10, lu: 156, lf: 188, ru: 156, rf: 188, fl: -40, fr: 40}),
  kick = pose({hx: -34, hy: 2, ht: 12, st: -12, lean: -12, hd: -10, lu: 132, lf: 164, ru: 96, rf: 82, fl: -30, fr: 236, lr: 176}),
  low = pose({hx: 26, hy: 34, ht: -8, st: 12, lean: 8, hd: 12, lu: 66, lf: 112, ru: 74, rf: 24, fl: -112, fr: 104}),
  open = pose({hy: -8, lu: 104, lf: 96, ru: 104, rf: 96, fl: -40, fr: 40}),
  hip = pose({hx: 30, hy: 2, ht: -10, st: 8, lean: -3, hd: 7, lu: 16, lf: 22, ru: 52, rf: -38, fl: -84, fr: 40}),
  point = pose({hx: 26, hy: 4, ht: -9, st: -10, lean: -7, hd: -7, lu: 52, lf: -38, ru: 128, rf: 130, fl: -86, fr: 40}),
  hop = pose({hy: -40, ht: -6, st: 6, lean: 4, hd: 12, lu: 126, lf: 152, ru: 116, rf: 146, fl: -80, fr: 110, ll: 46, lr: 96}),
  rest = pose({hx: 16, ht: -7, st: 5, lean: -2, hd: 5, lu: 15, lf: 18, ru: 50, rf: -36, fl: -66, fr: 44}), rest2 = pose({hx: 24, ht: -9, st: 7, lean: -4, hd: -4, lu: 20, lf: 10, ru: 52, rf: -38, fl: -66, fr: 44});
const quick = k => 1 - (1 - k) ** 4;
const MOVES = {
  flowing: {keys: [sway, mir(sway), wide, reach, kick, low, mir(kick), open], each: 2, snap: .62, ease: soft, bounce: 1, turns: [5.7, 13.7]},
  cool: {keys: [hip, mir(hip), point, hip, reach, mir(point), mir(hip), wide], each: 2, snap: .26, ease: quick, bounce: .55, turns: [7.7, 13.7]},
  playful: {keys: [low, mir(low), hop, kick, mir(low), low, mir(hop), mir(kick)], each: 1, snap: .8, ease: soft, bounce: 1.3, turns: [5.7, 13.7]},
  "just standing": {keys: [rest, rest, rest2, rest2], each: 4, snap: 1, ease: soft, bounce: .2, turns: null},
};
const seen = new Map(), BODY = ["hx", "hy", "ht", "st", "lean", "hd", "ll", "lr"];
let M;
function where(b) {
  const n = M.keys.length, g = mod(b, 16) / M.each, i = Math.floor(g), k = M.ease(clamp((g - i) / M.snap)), a = M.keys[(i + n - 1) % n], c = M.keys[i % n], o = {}, e = .44 + .8 * val.energy, z = M.bounce * e;
  for (const q in a) o[q] = L(a[q], c[q], k);
  for (const q of BODY) o[q] *= e;
  for (const [X, y] of [["fl", "ll"], ["fr", "lr"]]) o[y] += clamp(Math.abs(a[X] - c[X]) / 90) * 30 * Math.sin(Math.PI * clamp(k));      // she steps, she does not slide
  o.hx += 13 * z * Math.sin(b * Math.PI); o.ht -= 3 * z * Math.sin(b * Math.PI); o.hy += 11 * z * Math.cos(b * 2 * Math.PI); o.hd += 4 * z * Math.sin(b * Math.PI + .6);
  return o;
}
const turn = b => { if (!val.turns || !M.turns) return 0; const q = mod(b, 16), [u, v] = M.turns; return 360 * (soft(clamp((q - u) / 2)) - soft(clamp((q - v) / 2))); };          // a whole turn, later one back
// The joints. The arms come a little after the body, the forearms after the arms.
function joints(b) {
  const key = b.toFixed(4); if (seen.has(key)) return seen.get(key);
  const o = where(b), a = where(b - .1), h = where(b - .22), t = turn(b), c = Math.cos(t * D), P = [o.hx, -440 + o.hy], N = V2(P, up(o.lean - o.ht * .2, 158));
  const s = o.st * D, Sh = d => V2(N, [Math.cos(s) * 50 * d * c, Math.sin(s) * 50 * d * c + 4]), Hp = d => V2(P, [27 * d * c, Math.sin(o.ht * D) * 27 * d * c]);
  const arm = (d, u, f) => { const S = Sh(d), E = V2(S, [d * c * Math.sin(u * D) * 106, Math.cos(u * D) * 106]); return [S, E, V2(E, [d * c * Math.sin(f * D) * 112, Math.cos(f * D) * 112])]; };
  const foot = (X, l) => [o.hx * .25 + (X - o.hx * .25) * (l > 60 ? 1 : c), -6 - l];
  const r = {o, t, c, s: Math.sin(t * D), P, N, H: V2(N, up(o.lean * .5 + o.hd * .5, 104)), hd: o.hd + o.lean * .4, arms: [arm(-1, a.lu, h.lf), arm(1, a.ru, h.rf)], hips: [Hp(-1), Hp(1)], feet: [foot(o.fl, o.ll), foot(o.fr, o.lr)]};
  if (seen.size > 4000) seen.clear(); seen.set(key, r); return r;
}
// ---- hair. `low`: how far the hair comes into the forehead. Locks: out = from the middle of the head, y = down, w = width; side -1, 1 = beside the face, 0 = behind her.
// `balls` go round with the head: a = where on it (0 = the face), out, y, r. `cap: 1` = the head has the color of the middle of the ball behind it.
const LONGSIDE = {out: [8, 60, 74, 66, 74, 92, 98, 76], y: [-60, -40, 10, 62, 116, 172, 228, 276], w: [30, 62, 74, 78, 86, 88, 74, 40]}, LONGBACK = {out: [0, 0, 0, 0, 0, 0, 0, 0], y: [-40, -4, 32, 67, 103, 139, 174, 210], w: [70, 76, 78, 76, 72, 66, 54, 34]};
const S = (out, y, w, more) => ({out, y, w, ...more}), BOBBACK = S([0, 0, 0, 0], [-50, -10, 28, 58], [70, 96, 104, 96]);
const STYLES = {
  "long, parted": {locks: {"-1": LONGSIDE, 1: LONGSIDE, 0: LONGBACK}},
  "long, loose": {low: 8, side: 1, locks: {"-1": S([6, 58, 70, 92, 72, 90, 126, 112], [-62, -42, 8, 58, 110, 160, 204, 256], [34, 70, 88, 92, 92, 88, 72, 26]), 1: S([10, 66, 88, 70, 98, 128, 104, 134], [-66, -46, 6, 62, 112, 164, 218, 262], [40, 80, 96, 96, 94, 88, 70, 26]), 0: LONGBACK}},
  "bob with bangs": {low: 38, locks: {"-1": S([14, 52, 60, 54, 36], [-60, -44, -4, 38, 66], [34, 60, 66, 62, 44]), 1: S([14, 52, 60, 54, 36], [-60, -44, -4, 38, 66], [34, 60, 66, 62, 44]), 0: BOBBACK}},
  Marilyn: {low: 14, balls: [[-150, 34, -26, 44], [150, 34, -26, 44], [180, 26, 20, 46], [-104, 48, 24, 31], [104, 48, 24, 31], [-96, 50, -20, 36], [96, 50, -20, 36], [-46, 26, -58, 32], [30, 22, -62, 38]]},
  flip: {low: 26, locks: {"-1": S([10, 54, 64, 56, 70, 116], [-64, -48, 0, 50, 90, 78], [36, 66, 72, 66, 50, 14]), 1: S([10, 54, 64, 56, 70, 116], [-64, -48, 0, 50, 90, 78], [36, 66, 72, 66, 50, 14]), 0: BOBBACK}},
  "high ponytail": {tight: 1, low: 16, tail: S([2, 14, 62, 104, 116, 98, 124], [-58, -104, -124, -72, 12, 92, 160], [22, 46, 66, 76, 74, 56, 16]), tie: [0, -70, 19, 10]},
  beehive: {tight: 1, low: 16, dome: [60, 92]},
  "two tails": {tight: 1, low: 14, locks: {"-1": S([48, 84, 116, 112, 94, 118], [-34, -52, -10, 56, 118, 170], [20, 50, 70, 72, 54, 14]), 1: S([48, 84, 116, 112, 94, 118], [-34, -52, -10, 56, 118, 170], [20, 50, 70, 72, 54, 14])}, ties: 1},
  "two braids": {tight: 1, low: 14, braids: S([46, 62, 70, 76, 86, 92], [20, 62, 112, 162, 212, 262], [34, 34, 32, 30, 26, 20])},
  "ballet bun": {tight: 1, low: 16, balls: [[180, 6, -78, 36]], tie: [0, -56, 26, 8]},
  afro: {cap: 1, low: 14, halo: 1},
  pixie: {tight: 1, low: 30, balls: [[96, 44, 8, 13], [-96, 44, 8, 13], [150, 24, -44, 28], [-150, 24, -44, 28]]},
};
const full = () => .6 + .8 * val.thick;       // how full the hair is, 1 = as drawn
function path(b, q, s, side) {                // where the points of a lock are now
  const fly = .5 + 1.3 * val.swing, n = s.out.length - 1, near = q.c > 0 ? L(.52, 1, q.c) : L(.52, .44, -q.c), a0 = q.hd * D, long = clamp((s.y[n] - s.y[0]) / 336, .3, 1);
  return s.out.map((out, i) => {
    const k = i / n * long, e = joints(b - k * .62 * (.5 + val.swing)), v = (joints(b - k * .4 + .08).t - joints(b - k * .4 - .08).t) / 58, a = a0 * (1 - k), wide = side ? out * L(near, 1, .35 * k * Math.abs(v)) : 0;
    const X = side * wide - 22 * q.s * (1 - k) - v * 105 * k ** 1.3 * (.4 + val.swing), Y = s.y[i] - Math.abs(v) * 80 * k * val.swing;
    return [q.H[0] + X * Math.cos(a) - Y * Math.sin(a) + (e.H[0] - q.H[0]) * fly * k + 9 * k * Math.sin(b * Math.PI - k * 4), q.H[1] + X * Math.sin(a) + Y * Math.cos(a) + (e.H[1] - q.H[1]) * .8 * k];
  });
}
function lock(b, q, s, side) {
  const n = HAIR.length, d = side > 0, f = flow(b, n), w = s.w.map(u => u * full() * (side && q.c < 0 ? 1.12 : 1));
  bands(path(b, q, s, side), w, d ? [...HAIR].reverse() : HAIR, d ? n - f : f);
}
function braid(b, q, s, side) {
  const p = cr(path(b, q, s, side), false, 3), n = HAIR.length, f = Math.floor(flow(b, n) + .5);
  p.forEach((u, i) => { const k = i / (p.length - 1), r = L(19, 11, k) * full(), z = p[Math.min(p.length - 1, i + 1)], y = p[Math.max(0, i - 1)]; x.save(); x.translate(...u); x.rotate(Math.atan2(z[1] - y[1], z[0] - y[0]) + (i % 2 ? .5 : -.5)); ell(0, 0, r * .82, r * 1.15, HAIR[mod(i - f, n)]); x.restore(); });
  ell(...p.at(-1), 9, 9, C[4]);
}
const sidesOf = q => q.t > 180 ? [0, -1, 1] : [0, 1, -1];
function hair(b, q, h, front) {              // what lies behind the head, then what lies before it
  const n = HAIR.length, f = flow(b, n), behind = q.c > 0;
  if (h.halo && !front) local(q, () => rings(0, -18, 122 * full(), 118 * full(), HAIR, f));
  if (h.dome && !front) local(q, () => rings(-6 * q.s, -66, h.dome[0] * L(1, full(), .5), h.dome[1] * full(), HAIR, f));
  if (h.tail && behind !== front) lock(b, q, h.tail, q.c >= 0 ? Math.max(.35, q.c) : Math.min(-.35, q.c));
  if (h.locks && behind !== front) for (const s of sidesOf(q)) if (h.locks[s]) lock(b, q, h.locks[s], s);
  if (h.braids) for (const s of [-1, 1]) if ((-s * q.s + (q.c < 0 ? .3 : -.3) < 0) !== front) braid(b, q, h.braids, s);
  if (h.balls) local(q, () => h.balls.map(([a, out, y, r]) => [Math.cos((a + q.t) * D), out * Math.sin((a + q.t) * D), y, r * L(1, full(), .7)]).sort((u, v) => u[0] - v[0]).forEach(([z, X, y, r]) => { if (z > 0 === front) rings(X, y, r, r, HAIR.slice(0, Math.max(2, Math.min(n, Math.round(r / 9)))), 0); }));
  if (h.tie && front) local(q, () => ell(h.tie[0] - 4 * q.s, h.tie[1], h.tie[2], h.tie[3], C[4]));
  if (h.ties && front) local(q, () => { for (const s of [-1, 1]) if (-s * q.s > -.5) ell(s * 50 * (q.c > 0 ? L(.52, 1, q.c) : L(.52, .44, -q.c)), -36, 11, 11, C[4]); });
  if (front && !behind && h.locks && h.locks[0]) local(q, () => ell(-22 * q.s, -34, 9, 15, HAIR[mod(n - 1 - Math.round(f), n)]));
}
function head(b, q, h) {                      // a round head: what is painted on it goes round with her
  const rx = 50, ry = 60, [, , R, B] = C, n = HAIR.length, m = n >> 1, paint = h.cap ? HAIR.map(() => HAIR[mod(-1 - Math.floor(flow(b, n)), n)]) : [...HAIR.slice(m), ...HAIR.slice(0, m)];
  const vis = (a, f) => { const c = Math.cos((a + q.t) * D); if (c > .06) f(Math.sin((a + q.t) * D), c); }, low = h.low || 0, wide = h.tight ? 54 : 68, part = h.side ? 14 : 0;
  local(q, () => {
    const first = -60 + low, edge = y => y < first + 2 ? 0 : y < -8 ? 6 + (wide - 6) * Math.sqrt(clamp((y - first) / (-8 - first))) : wide + 10 * clamp((y + 8) / 40);
    for (let y = -60; y < 60; y += .8) {
      const r = rx * Math.sqrt(Math.max(0, 1 - (y / ry) ** 2)), e = edge(y), w = Math.min(26, (180 - e) / n), shift = part * clamp(-y / 40), stops = [-180], cs = [];
      for (let i = n - 1; i >= 0; i--) { cs.push(paint[i]); stops.push(-(e + i * w) + shift); } cs.push(val.skin); stops.push(e + shift); for (let i = 0; i < n; i++) { cs.push(paint[i]); stops.push(i < n - 1 ? e + (i + 1) * w + shift : 180); }
      const tt = mod(q.t, 360);
      cs.forEach((c, i) => { for (const add of [-360, 0]) { const a = Math.max(-90, stops[i] + tt + add), z = Math.min(90, stops[i + 1] + tt + add); if (z > a) { x.fillStyle = c; x.fillRect(r * Math.sin(a * D), y, r * (Math.sin(z * D) - Math.sin(a * D)) + (z < 90 ? .6 : 0), 1.3); } } });
    }
    const g = val.glasses, big = g === "big" ? 1.2 : 1, lens = val.lens, ink = B;
    for (const d of [-1, 1]) vis(d * 30, (s, c) => {
      const X = 47 * s, k = c / .87;
      if (g === "none") { x.save(); x.translate(X * .86, 4); x.scale(k, 1); ell(0, 0, 6.5, 8, ink); if (val.face) line([[-13, -1], [0, -10], [13, -4], [18 * d, -9]].sort((u, v) => u[0] - v[0]), 4, ink); x.restore(); return; }
      if (g === "cat eyes") { x.save(); x.translate(X, 1); x.scale(Math.max(.15, k), 1); const go = (z, c2) => blob([[-20 * d * z, -9 * z], [6 * d * z, -14 * z], [31 * d * z, -25 * z], [21 * d * z, 8 * z], [0, 17 * z], [-17 * d * z, 8 * z]], c2); go(1, B); go(.68, lens); x.restore(); return; }
      ell(X, 2, 23 * big * Math.max(.2, k), 23 * big, B); ell(X, 2, 18 * big * Math.max(.1, k), 18 * big, lens); x.beginPath(); x.ellipse(X, 2, 18 * big * Math.max(.1, k), 18 * big, 0, 200 * D, 320 * D); x.closePath(); x.fillStyle = "rgba(255,255,255,.35)"; x.fill();
    });
    vis(0, (s, c) => { if (g !== "none") { x.save(); x.translate(47 * s, -1); x.scale(c, 1); line([[-4, 0], [4, 0]], 5, B); x.restore(); } x.save(); x.translate(40 * s, 0); x.scale(c, 1); blob([[-13, 34], [-5, 29], [0, 32], [5, 29], [13, 34], [0, 44]], val.face ? "#C9283E" : tint(val.skin, -.3)); x.restore(); });
    if (val.earrings) for (const d of [-1, 1]) if (Math.cos((d * 88 + q.t) * D) > -.35) rings(50 * Math.sin((d * 88 + q.t) * D), 44, 12, 12, [C[5], C[1]], 0);
  });
}
// ---- clothes
const wideness = () => .55 + .9 * val.width;  // 1 = as drawn
function leg(b, q, i) {
  const d = i ? 1 : -1, h = q.hips[i], f = q.feet[i], lift = clamp(-f[1] / 170), knee = [L(h[0], f[0], .5) + d * q.c * (6 + q.o.hy * .5), L(h[1], f[1], .5) - 26 * lift];
  return {d, h, f, lift, knee};
}
function trousers(b, q, i) {                  // of any length: shorts, breeches, down to the floor
  const {d, h, f, lift, knee} = leg(b, q, i), e = joints(b - .3), l = joints(b - .55), n = LEG.length, r = d * q.c > 0, sw = .4 + val.swing, cs = r ? [...LEG].reverse() : LEG, go = r ? n - flow(b, n) : flow(b, n);
  const w = (1 + .28 * Math.abs(joints(b + .1).t - joints(b - .1).t) / 70) * wideness(), pull = (l.feet[i][0] - f[0]) * .3 + (l.P[0] - q.P[0]) * .55;
  if (val.length < .95) {
    const k = L(.27, .9, val.length), p = cr([h, knee, [f[0], f[1] - 14]], false, 20), m = Math.round(k * 40), z = p[m];
    return bands([h, p[m >> 1], [z[0] + pull * .5 * sw * k, z[1]]], [58, L(62, 54, k), L(76, 128, k * k) * w], cs, go);
  }
  const drag = [pull * sw, clamp((l.feet[i][1] - f[1]) * .3, -70, 70) * sw * lift], shin = [L(knee[0], f[0], .55) + (e.feet[i][0] - f[0]) * .1, L(knee[1], f[1], .55)], end = [f[0] + drag[0], Math.min(-2, f[1] + drag[1])];
  bands([h, knee, shin, end], [58, 54, Math.max(46, 78 * w), Math.max(48, 140 * w)], cs, go);
}
function bareLeg(b, q, i, c, shoeC) {
  const {d, h, f, lift, knee} = leg(b, q, i), kind = val.shoes, high = !!HIGH[kind], a = [f[0] - (lift > .4 ? d * 14 : 0), f[1] - (high ? 34 : 20) + 6], out = lift > .4 ? d : (q.c >= 0 ? d : -d) * L(.35, 1, Math.abs(q.c));
  tube([h, knee, a], [44, 34, 17], c);
  const at = (X, Y) => [a[0] + out * X, a[1] + Y], g = f[1] + 6 - a[1];
  const sole = high ? [at(-9, -4), at(9, -4), at(18, g * .5), at(38, g - 7), at(36, g), at(16, g), at(0, g * .6)] : [at(-11, -4), at(10, -4), at(18, g * .5), at(36, g - 9), at(36, g), at(-11, g)];
  if (kind === "barefoot") return blob(sole, c);
  const slim = kind === "heels" || kind === "flats"; if (slim) blob(sole, c);
  if (slim) { x.save(); fillClip([at(-20, g * .35), at(2, g * .75), at(12, g * .75), at(26, g * .5), at(60, g * .5), at(60, g + 9), at(-20, g + 9)]); blob(sole, shoeC); x.restore(); } else blob(sole, shoeC);
  if (high) fill([at(-10, g * .2), at(-2, g * .5), at(-5, g), at(-11, g)], shoeC);
  if (kind === "go-go boots") tube([L2(knee, a, .22), L2(knee, a, .6), a], [40, 34, 20], shoeC, false);
  if (kind === "ankle boots") tube([L2(knee, a, .76), a], [27, 20], shoeC, false);
  if (kind === "sneakers") { tube([L2(knee, a, .86), a], [24, 22], shoeC, false); fill([at(-13, g - 6), at(38, g - 6), at(38, g + 1), at(-13, g + 1)], C[5]); }
}
const fillClip = p => { trace(p); x.clip(); };
function skirt(b, q, whole) {                 // over both legs, the hem goes where the legs go; `whole`: a dress, the bands begin at the shoulders
  const l = joints(b - .4), n = LEG.length, sw = .4 + val.swing, k = L(.78, 1, Math.abs(q.c)), len = val.length, spin = 1 + .22 * Math.abs(joints(b + .1).t - joints(b - .1).t) / 70, W = L(100, 172, len) * wideness() * spin, a = q.o.ht * D * .8;
  const drift = [clamp((l.P[0] - q.P[0]) * 1.1 * sw, -70, 70) * L(.5, 1, len), clamp((l.P[1] - q.P[1]) * .5 * sw, -20, 20)], u = L(.27, .95, len), hem = L(q.P[1] + 128, -30, len);
  const paths = [0, 1].map(i => { const g = leg(b, q, i); return cr([g.h, g.knee, g.f], false, 20); }), widest = (d, k) => paths.map(p => p[Math.round(u * k * 40)]).reduce((m, v) => (v[0] - m[0]) * d > 0 ? v : m);
  const side = d => {
    const w = V2(q.P, [d * 41 * k, -26 + d * 41 * Math.sin(a)]), g = widest(d, 1), half = widest(d, .66), mid = L(q.P[0], q.o.hx * .25, len);
    const X = d * Math.max(d * mid + W, d * g[0] + 26), Y = hem + d * Math.sin(a) * W * (1 - len) + Math.min(0, g[1] - hem) * .8;
    const p = [w, [L(w[0], X, .3) + d * 11, L(w[1], Y, .32)], [d * Math.max(d * (L(w[0], X, .64) + drift[0] * .4), d * half[0] + 27), L(w[1], Y, .69)], [d * Math.max(d * (X + drift[0]), d * g[0] + 24), Y + drift[1] * .6]], t = q.o.st * D, c = L2(q.N, q.P, .5);
    return whole ? [V2(q.N, [d * 52 * k * Math.cos(t), d * 52 * k * Math.sin(t) - 4]), V2(c, [d * 38 * k, 0]), ...p] : p;
  };
  between(cr(side(1), false, 10), cr(side(-1), false, 10), LEG, flow(b, n));
}
function poncho(b, q) {                       // hangs over both arms, round bands from the neck
  const e = joints(b - .22), s = joints(b - .42), sw = .4 + val.swing, k = wideness(), n = LEG.length, bow = d => { const i = (d > 0) === (q.c >= 0) ? 1 : 0, a = q.arms[i], h = L2(a[1], a[2], .62), z = e.arms[i][2], X = q.N[0] + d * Math.max(d * (h[0] - q.N[0]) + 14, 92 * k); return [V2(L2(q.N, a[0], .9), [d * 6, -14]), [d * Math.max(d * a[1][0], d * q.N[0] + 66) + d * 10, a[1][1] - 12], [X, h[1] + 4], [X + (z[0] - a[2][0]) * .3 * sw, Math.max(h[1] + 46, q.N[1] + 150 * k + (z[1] - a[2][1]) * .2 * sw)]]; };
  const R = bow(1), Q = bow(-1), low = [L(q.P[0], s.P[0], sw), q.N[1] + L(200, 330, val.length) * k], shape = cr([V2(q.N, [0, -4]), ...R, low, ...Q.reverse()], true, 8), far = Math.max(...shape.map(u => Math.hypot(u[0] - q.N[0], (u[1] - q.N[1])))) + 4;
  x.save(); fillClip(shape); rings(q.N[0], q.N[1] - 6, far, far, LEG, flow(b, n)); x.restore();
}
function arm(b, q, i) {
  const a = q.arms[i], kind = val.wear === "poncho" ? "bare" : val.sleeves, r = i === 1, sw = .4 + val.swing;
  tube(a, [28, 22, 13], val.skin); if (kind === "bare") return;
  if (kind === "narrow") { tube(a, [32, 27, 20], top()); const z = L2(a[1], a[2], .62); return SLEEVE.forEach((c, j) => tube([L2(z, a[2], j / 3), L2(z, a[2], (j + 1) / 3)], [23, 22], c, false)); }
  if (kind === "puffed") return bands([L2(a[0], a[1], -.08), L2(a[0], a[1], .2), L2(a[0], a[1], .46)], [34, 64, 32], [SLEEVE[2], SLEEVE[0], SLEEVE[1]]);
  const e = joints(b - .24).arms[i], s = joints(b - .24), f = cr(a, false, 16), m = f[15], z = f[23], hang = [z[0] + (e[2][0] - s.N[0] - a[2][0] + q.N[0]) * .22 * sw, z[1] + 12 + (e[2][1] - s.N[1] - a[2][1] + q.N[1]) * .22 * sw];
  ell(...a[0], 18, 18, top()); bands([a[0], f[8], m, hang], [35, 40, 56, 92].map(u => u * L(.55, 1, Math.abs(q.c))), r ? [...SLEEVE].reverse() : SLEEVE);
}
function girl(b) {
  const q = joints(b), h = STYLES[val.hair], fit = val.wear, far = q.s > 0 ? [1, 0] : [0, 1], w = L(.74, 1, Math.abs(q.c));
  hair(b, q, h, false);
  const legs = fit === "poncho" ? C[3] : val.skin, trouser = fit === "trousers" || fit === "overall";
  for (const i of far) { if (!trouser || val.length < .95) bareLeg(b, q, i, legs, val.boots); if (trouser) trousers(b, q, i); }
  const back = Math.abs(q.c) < .75 || q.c < 0; if (back) arm(b, q, far[0]);
  const nx = d => V2(q.N, [d * 54 * w * Math.cos(q.o.st * D), d * 54 * w * Math.sin(q.o.st * D) - 4]), hx = (d, r, y) => V2(q.P, [d * r * w, y + d * r * Math.sin(q.o.ht * D)]), mid = L2(q.N, q.P, .55);
  tube([V2(q.N, [0, 8]), L2(q.N, q.H, .7)], [26, 24], val.skin, false);
  if (fit !== "dress") blob([nx(-1), V2(q.N, [0, 8]), nx(1), V2(mid, [40 * w, 0]), hx(1, 48, -6), hx(1, 34, 24), hx(-1, 34, 24), hx(-1, 48, -6), V2(mid, [-40 * w, 0])], top());
  if (fit === "dress") skirt(b, q, true);
  if (fit === "skirt and top") { skirt(b, q); const z = 42 * Math.sin(q.o.ht * D * .8); tube([V2(q.P, [-42 * w, -26 - z]), V2(q.P, [42 * w, -26 + z])], [15, 15], C[3]); }
  if (fit === "overall") tube([hx(-1, 44, -8), hx(1, 44, -8)], [20, 20], C[1], false);
  for (const i of back ? [far[1]] : far) arm(b, q, i);
  if (fit === "poncho") poncho(b, q);
  head(b, q, h); hair(b, q, h, true);
}
let was;
WORLDS["color bands"] = b => {
  if (was !== val) { was = val; M = MOVES[val.manner]; seen.clear(); colors(); }
  x.translate(W / 2, 1160); x.scale(1.13, 1.13); girl(b);
};
})();
