// The style `paper shapes`: three pens, the same hairdos, dresses and moves for each.
const P2 = p => p.map(([a, b]) => V(a, b));
function local(q, f) { x.save(); x.translate(q.Hd.x, q.Hd.y); x.rotate(q.o.hd * D); x.scale(1.14, 1.14); f(q.o.tn * 7); x.restore(); }
const FACE = () => { const l = rgb(val.skin).reduce((s, v) => s + v) / 3; return l < 105 && val.look !== "only the dress" ? CREAM : INK; };
function face(tn) {                          // two strokes and a dot, no more
  if (!val.face) return;
  x.strokeStyle = FACE(); x.lineCap = "round"; x.lineWidth = 3.6; for (const s of [-1, 1]) { x.beginPath(); x.arc(tn * 1.5 + s * 13, -3, 7.5, .15 * Math.PI, .85 * Math.PI); x.stroke(); }
  if (val.mole) disc(V(tn * 1.5 + 14, 15), 2.4, FACE());
  x.beginPath(); x.ellipse(tn * 1.5, 21, 6.2, 3.6, 0, 0, 7); x.fillStyle = RED; x.fill();
}
const CUT = {"A-line": [92, 74, 84], full: [128, 66, 134], narrow: [58, 78, 50], long: [98, 330, 100]};
// the hem hangs behind the hips a little, a long one more
function hem(b, q, wide, long) { const far = val.dress === "long", e = bones(val.manner, b - (far ? .3 : .16), val.energy), dx = (e.P.x - q.P.x) * 1.1, a = far ? dx * .08 : q.o.ht * .5 + dx * .12, c = V(q.P.x + dx * (far ? .8 : .6), q.P.y + long), w = wide * (.7 + .6 * val.skirt) * (1 + Math.min(.25, Math.abs(q.P.y - e.P.y) * .008)); return {c, w, a, l: V(c.x - Math.cos(a * D) * w, c.y - Math.sin(a * D) * w), r: V(c.x + Math.cos(a * D) * w, c.y + Math.sin(a * D) * w)}; }

// hair, read by each style
const tones = () => ({m: val.hairColor, d: hex(rgb(val.hairColor).map((v, i) => v * [.88, .76, .6][i] + 6)), l: tint(val.hairColor, .28)});
const tone = (T, o) => o.d ? T.d : o.l ? T.l : T.m;
function hairBack(b, q, h) {
  const T = tones(), S = val.look, chain = h.braid || (h.curl && S === "circles"), n = chain ? 8 : 6;
  h.locks.forEach((L, i) => { const pts = lock(b, L, h.from, n), w = L[3];
    if (h.braid) { for (let j = 0; j < n; j++) { const c = at(pts[j], pts[j + 1], .5), r = w * (1.15 - .05 * j), a = Math.atan2(pts[j + 1].y - pts[j].y, pts[j + 1].x - pts[j].x) - Math.PI / 2; x.save(); x.translate(c.x, c.y); x.rotate(a); if (S === "circles") { disc(V(0, 0), r * 1.1, T.m); disc(V(0, 0), r * .6, T.d); } else if (S === "triangles") { poly([V(-r, -r * 1.25), V(r, -r * 1.25), V(0, r * 1.5)], j % 2 ? T.m : T.l); poly([V(0, -r * 1.25), V(r, -r * 1.25), V(0, r * 1.5)], T.d); } else disc(V(0, 0), r * 1.05, T.m, r * 1.45); x.restore(); } disc(pts[n], 7, val.color); }
    else if (chain) pts.forEach((c, j) => ring(c, w * 1.75 - j * w * .15, 3, T));
    else if (S === "triangles") fold(pts, taper(w, n, h.blunt), i % 2 ? T.l : T.m, T.d);
    else { const wave = h.blunt ? 0 : S === "circles" ? 0 : 2.2; ribbon(pts.map((c, j) => V(c.x + j * wave * Math.sin(j * 1.8 + i - b * Math.PI / 2), c.y)), taper(w * 1.08, n, h.blunt), T.m); if (h.blunt && S === "circles") disc(pts[n], w * .92, T.m); } });
  local(q, () => { if (S === "circles") { for (const [a, y, r, o] of h.discs) if (o[0] === "b") o.includes("r") ? ring(V(a, y), r, 3, T) : disc(V(a, y), r, T.m); }
    else for (const o of h.back) if (S === "triangles") { const p = P2(o); poly(p, T.m); x.save(); x.beginPath(); x.rect(0, -200, 200, 400); x.clip(); poly(p, T.d); x.restore(); } else curve(P2(o), T.m);
    for (const [a, y, r] of h.knot || []) S === "triangles" ? poly([V(a - r, y), V(a, y - r), V(a + r, y), V(a, y + r)], val.color) : disc(V(a, y), r * .85, val.color); });
}
function ring(c, r, n, T) { disc(c, r, T.m); x.strokeStyle = T.d; x.lineWidth = 2; for (let i = 1; i < n; i++) { x.beginPath(); x.arc(c.x, c.y, r * i / n, 0, 7); x.stroke(); } }
function hairFront(h, tn) {
  const T = tones(), S = val.look;
  if (S === "circles") {
    for (const [a, y, r, o] of h.discs) if (o[0] === "f") { const c = V(a + tn * .6, y); o.includes("r") ? ring(c, r, 3, T) : disc(c, r, tone(T, {d: o.includes("d"), l: o.includes("l")})); }
    if (h.shine) { x.strokeStyle = T.l; x.lineWidth = 3; x.lineCap = "round"; x.beginPath(); x.arc(0, -6, 43, -2.5, -1.8); x.stroke(); }
  } else for (const o of h.front) { const p = P2(o.p).map(c => V(c.x + tn * (Math.abs(c.x) < 32 ? .8 : 0), c.y)); S === "triangles" ? poly(p, tone(T, o)) : curve(p, T.m); }
  if (h.band) { x.strokeStyle = val.color; x.lineWidth = 7; x.lineCap = "butt"; x.beginPath(); x.moveTo(-41, -27); S === "triangles" ? (x.lineTo(0, -51), x.lineTo(41, -27)) : x.quadraticCurveTo(0, -66, 41, -27); x.stroke(); }
  if (h.tie && !(h.knot || []).length) S === "triangles" ? poly([V(-17, -52), V(17, -52), V(12, -45), V(-12, -45)], val.color) : disc(V(0, -49), 16, val.color, 5);
  if (h.hoops) { x.strokeStyle = val.second; x.lineWidth = 3.5; for (const s of [-1, 1]) { x.beginPath(); if (S === "triangles") { x.moveTo(s * 33, 14); x.lineTo(s * 33 - 9, 34); x.lineTo(s * 33 + 9, 34); x.closePath(); } else x.arc(s * 34, 27, 10, 0, 7); x.stroke(); } }
  else if (S !== "triangles") for (const s of [-1, 1]) disc(V(s * 33, 25), 4.5, val.second);
}

const STYLES = {};
STYLES.triangles = (b, q, h) => {
  const sk = val.skin, sd = tint(sk, -.1), col = val.color, two = val.second, dk = tint(col, -.28), lt = tint(col, .32), bt = val.boots, bd = tint(bt, -.13), [wide, long] = CUT[val.dress];
  hairBack(b, q, h);
  for (const l of [q.legs[1], q.legs[0]]) { const [hp, k, a, t] = l;
    fold([hp, at(hp, k, .5), k, at(k, a, .3), a], [23, 18, 10.5, 13.5, 7.5], sk, sd); shoes(k, a, t, sk, sd, bt, bd, two); }
  fold([at(q.Hd, q.C, .1), at(q.Hd, q.C, .6), q.C, at(q.C, q.W, .25)], [8.5, 8, 11, 34], sk, sd);
  const [sl, sr] = q.S, w = q.W, wl = V(w.x - 21 * q.s, w.y), wr = V(w.x + 21 * q.s, w.y), il = at(sl, sr, .13), ir = at(sl, sr, .87), v = at(q.C, w, .34), nk = V(q.C.x, q.C.y - 16);
  poly([at(sl, q.C, .1), at(sl, nk, .75), at(sr, nk, .75), at(sr, q.C, .1), at(sr, w, .5), at(sl, w, .5)], sk);
  poly([il, v, ir, at(sr, wr, .42), wr, wl, at(sl, wl, .42)], col); poly([v, ir, at(sr, wr, .42), wr, w], val.pattern === "stripes" ? two : dk);
  const e = hem(b, q, wide, long), hl = q.H[0], hr = q.H[1], slim = val.dress === "narrow" || val.dress === "long";
  const pl = slim ? V(hl.x - 24, hl.y - 8) : at(wl, e.l, .5), pr = slim ? V(hr.x + 24, hr.y - 8) : at(wr, e.r, .5), body = [wl, wr, pr, e.r, e.l, pl];
  if (val.pattern === "stripes") { const n = 8, cs = [col, two, CREAM, col, two, col, CREAM, two], dr = k => (slim ? 10 : 26) * Math.sin(Math.PI * k); for (let i = 0; i < n; i++) { const u = i / n, z = (i + 1) / n, A = V(at(e.l, e.r, u).x, at(e.l, e.r, u).y + dr(u)), Z = V(at(e.l, e.r, z).x, at(e.l, e.r, z).y + dr(z)); poly([at(wl, wr, u), at(wl, wr, z), at(pl, pr, z), Z, A, at(pl, pr, u)], cs[i]); poly([at(wl, wr, z), at(pl, pr, z), Z, at(A, Z, .55)], "rgba(60,0,50,.13)"); } }
  else { poly(body, col); poly([w, wr, pr, e.r, e.c], dk);
    if (val.pattern === "geometric") { x.save(); x.beginPath(); body.forEach((c, i) => i ? x.lineTo(c.x, c.y) : x.moveTo(c.x, c.y)); x.closePath(); x.clip(); poly([wl, at(e.l, e.r, .08), at(e.l, e.r, .36)], two); poly([w, at(e.l, e.r, .5), at(e.l, e.r, .72)], lt); poly([at(wr, e.r, .45), e.r, at(e.l, e.r, .78)], two); x.restore(); poly([il, at(il, v, .55), at(sl, wl, .8)], two); }
    else { poly([at(wl, pl, .3), at(pl, e.l, .3), at(e.l, e.r, .22), at(w, wl, .5)], lt); poly([il, at(il, v, .5), at(sl, wl, .9)], lt); } }
  local(q, tn => { disc(V(tn, 4), 29, sk, 39); x.save(); x.beginPath(); x.ellipse(tn, 4, 29, 39, 0, 0, 7); x.clip(); poly([V(tn * 1.6, -40), V(40, -40), V(40, 50), V(tn * 1.6, 50)], tint(sk, -.07)); x.restore(); face(tn); hairFront(h, tn); });
  for (const a of q.arms) { disc(a[0], 11, sk); fold([a[0], a[1], at(a[1], a[2], .3), a[2], a[3]], [11, 8, 8.5, 5, 0], sk, sd); }
};
STYLES.circles = (b, q, h) => {
  const sk = val.skin, col = val.color, two = val.second, dk = tint(col, -.3), lt = tint(col, .45), bt = val.boots;
  hairBack(b, q, h);
  for (const l of [q.legs[1], q.legs[0]]) { const [hp, k, a, t] = l; ribbon([hp, at(hp, k, .5), k, at(k, a, .3), a], [23, 19, 11, 14, 8], sk); shoes(k, a, t, sk, null, bt, null, two, true); if (val.shoes === "go-go boots") disc(at(k, a, .2), 16, bt, 5, Math.atan2(a.y - k.y, a.x - k.x) + 1.57); }
  ribbon([q.Hd, at(q.Hd, q.C, .6), q.C, at(q.C, q.W, .25)], [9, 9, 13, 32], sk); ribbon([q.S[0], V(q.C.x, q.C.y - 3), q.S[1]], [11, 13, 11], sk); poly([q.S[0], q.S[1], at(q.S[1], q.W, .4), at(q.S[0], q.W, .4)], sk);
  const far = val.dress === "long", nar = val.dress === "narrow", R = {"A-line": 96, full: 122, narrow: 64, long: 82}[val.dress] * (.7 + .6 * val.skirt), tall = far ? 205 : nar ? R * 1.3 : R * .86, e = hem(b, q, R, 0), c = V(e.c.x, q.W.y + 12 + tall * .93), n = val.pattern;
  ribbon([at(q.C, q.W, .12), at(q.C, q.W, .42), q.W, at(q.W, c, .3)], [30, 34, 21, far || nar ? 38 : 30], col);
  x.save(); x.translate(c.x, c.y); x.rotate((far ? -(c.x - q.W.x) * .1 : e.a) * D); x.beginPath(); x.ellipse(0, 0, R, tall, 0, 0, 7); x.fillStyle = n === "stripes" ? two : col; x.fill(); x.clip(); const r = R;
  if (n === "geometric") for (let y = far ? -1 : 0; y <= (far ? 1 : 0); y++) [[-r * .5, two, lt], [r * .5, dk, two]].forEach(([u, k, m]) => { const o = r * .1 + y * r * 1.08; x.beginPath(); x.arc(u, o, r * .5, Math.PI, 0); x.fillStyle = k; x.fill(); x.beginPath(); x.arc(u, o, r * .5, 0, Math.PI); x.fillStyle = m; x.fill(); disc(V(u, o), r * .22, col); });
  else if (n === "stripes") { const m = Math.max(r, tall), cs = [col, two, CREAM]; for (let i = 0; i < 7; i++) disc(V(-r * .35, -tall), m * (2.3 - i * .33), cs[i % 3]); }
  else { disc(V(r * .45, 0), r, dk, tall); disc(V(-r * .12, 0), r * .95, col, tall * 1.1); disc(V(-r * .45, -tall * .2), r * .13, lt, tall * .3, .1); }
  x.restore(); if (n !== "plain") disc(q.W, 22, two, 6, q.o.ht * D);
  for (const a of q.arms) { ribbon([a[0], a[1], a[2], a[3]], [11, 9, 6, 5], sk); disc(a[1], 9, sk); disc(a[3], 7, sk); disc(a[2], 9, two, 5, Math.atan2(a[3].y - a[2].y, a[3].x - a[2].x) + 1.57); }
  local(q, tn => { disc(V(tn, 4), 32, sk, 36); face(tn); hairFront(h, tn); });
};
STYLES["only the dress"] = (b, q, h) => {        // no skin at all: it is whatever lies behind her
  const col = val.color, two = val.second, bt = val.boots, cut = f => { x.globalCompositeOperation = "destination-out"; f("#000"); x.globalCompositeOperation = "source-over"; }, slim = val.dress === "narrow" || val.dress === "long";
  hairBack(b, q, h);
  cut(c => ribbon([q.Hd, at(q.Hd, q.C, .5), at(q.Hd, q.C, .84), q.C, at(q.C, q.W, .3)], [10, 9, 11, 44, 36], c));
  for (const l of [q.legs[1], q.legs[0]]) { const [hp, k, a, t] = l; if (val.shoes === "go-go boots") ribbon([at(hp, k, .8), k, at(k, a, .3), at(k, a, .72), a], [15.5, 13, 15.5, 10, 8.5], bt); else ribbon([at(hp, k, .62), at(hp, k, .8), k, at(k, a, .3), a], [17.5, 15.5, 10.5, 13.5, 7.5], "rgba(255,248,236,.34)");   // thin stockings say where the leg is
    shoes(k, a, t, null, null, bt, null, two); }
  const [sl, sr] = q.S, w = q.W, e = hem(b, q, CUT[val.dress][2], CUT[val.dress][1]), hl = q.H[0], hr = q.H[1], L = [at(sl, sr, .14), at(sl, w, .4), V(w.x - 21, w.y)], R = [V(w.x + 21, w.y), at(sr, w, .4), at(sl, sr, .86)], neck = at(q.C, w, slim ? .2 : .34);
  if (slim) { L.push(V(hl.x - 23, hl.y - 6)); R.unshift(V(hr.x + 23, hr.y - 6)); } else { L.push(at(V(w.x - 24, w.y), e.l, .45)); R.unshift(at(V(w.x + 24, w.y), e.r, .45)); }
  x.beginPath(); const go = p => { for (let i = 0; i < p.length - 1; i++) { const G = j => p[clamp(j, 0, p.length - 1)], A = G(i - 1), B = G(i), C = G(i + 1), E = G(i + 2); x.bezierCurveTo(B.x + (C.x - A.x) / 6, B.y + (C.y - A.y) / 6, C.x - (E.x - B.x) / 6, C.y - (E.y - B.y) / 6, C.x, C.y); } };
  x.moveTo(L[0].x, L[0].y); go([...L, e.l]); x.quadraticCurveTo(e.c.x, e.c.y + (slim ? 19 : 34), e.r.x, e.r.y); go([e.r, ...R]); x.quadraticCurveTo(neck.x + 4, neck.y + 14, L[0].x, L[0].y); x.closePath(); x.fillStyle = col; x.fill();
  x.save(); x.clip();
  if (val.pattern === "geometric") { poly([at(w, sl, .5), at(w, sr, .1), at(e.l, e.r, .3), V(e.l.x - 60, e.l.y - 30)], two); poly([V(w.x + 60, w.y - 40), V(w.x - 6, w.y + 30), at(e.l, e.r, .62), V(e.r.x + 60, e.r.y - 60)], tint(col, -.35)); }
  else if (val.pattern === "stripes") [[two, -.9, 26], [CREAM, -.35, 15], [two, .2, 24], [CREAM, .72, 17]].forEach(([c, u, z]) => { const f = V(e.c.x + e.w * u, e.c.y + 40), y = slim ? .7 : 1; ribbon([V(w.x + 30 * u, w.y - 90), V(w.x + 12 * u, w.y), at(V(w.x + (26 * u + 30) * y, w.y), f, .5), f], [4, 4, z * .6 * y, z * y], c); });
  else ribbon([at(sl, w, .3), V(w.x - 10, w.y), V(lerp(w.x, e.l.x, slim ? .3 : .28), lerp(w.y, e.c.y, .4)), at(e.l, e.r, .16)], [2, 4, 7, 3], tint(col, .6));
  x.restore();
  for (const a of q.arms) { cut(c => ribbon([a[0], a[1], a[2]], [13, 11, 9], c)); ribbon([at(a[0], a[1], .5), a[1], at(a[1], a[2], .5), a[2], at(a[2], a[3], .5), a[3]], [11, 10, 8.5, 6, 7.5, 1.5], bt); }
  local(q, tn => { cut(c => disc(V(tn, 5), 30, c, 39)); face(tn); hairFront(h, tn); });
};
// asked for by girl.js
WORLDS["paper shapes"] = beat => {
  pen.translate(W / 2, 1150); pen.scale(1.17, 1.17); const q = bones(val.manner, beat, val.energy);
  if (!HIGH[val.shoes]) for (const l of q.legs) l[2] = V(l[2].x, l[3].y - 38);   // flat: the ankle is lower
  STYLES[val.look](beat, q, HAIR[val.hair]);
};
