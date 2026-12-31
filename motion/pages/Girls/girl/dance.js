// How she moves. One skeleton, four manners. Everything comes from the second alone, so any moment can be asked for.
// Sides are those of the picture: l = left. Arms: 0 hangs down, 90 to the side, 180 up; the second number is the forearm, also from "down".
const D = Math.PI / 180, lerp = (a, b, k) => a + (b - a) * k, clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const BASE = {hx: 0, hy: 0, ht: 0, st: 0, lean: 0, hd: 0, tn: 0, lu: 14, lf: 6, ru: 14, rf: 6, fl: -26, fr: 26, ll: 0, lr: 0, kl: .1, kr: .1};
const pose = o => ({...BASE, ...o});
const flip = p => ({hx: -p.hx, hy: p.hy, ht: -p.ht, st: -p.st, lean: -p.lean, hd: -p.hd, tn: -p.tn, lu: p.ru, lf: p.rf, ru: p.lu, rf: p.lf, fl: -p.fr, fr: -p.fl, ll: p.lr, lr: p.ll, kl: p.kr, kr: p.kl});
const POSES = {
  hip:    pose({hx: 26, ht: -11, st: 8, lean: -3, hd: 7, tn: -.4, lu: 16, lf: 26, ru: 46, rf: -52, fl: -62, fr: 14, kl: .5, kr: .12}),          // weight on one leg, a hand on the hip
  frame:  pose({hx: 30, ht: -13, st: 10, lean: -5, hd: -9, tn: .5, lu: 138, lf: 236, ru: 44, rf: -52, fl: -70, fr: 12, kl: .55, kr: .1}),      // one hand behind the head
  tall:   pose({hx: -8, ht: 5, st: -4, lean: 2, hd: 4, tn: .2, lu: 146, lf: 208, ru: 140, rf: 210, fl: -14, fr: 16, kl: 0, kr: .25, lr: 8}),    // a column, both hands up
  point:  pose({hx: 24, ht: -9, st: -12, lean: -8, hd: -6, tn: .6, lu: 44, lf: -50, ru: 126, rf: 128, fl: -58, fr: 16, kl: .5, kr: .1}),       // an arm straight to the light
  jump:   pose({hx: 0, hy: -34, ht: -6, st: 6, lean: 4, hd: 12, tn: -.3, lu: 126, lf: 150, ru: 116, rf: 146, fl: -44, fr: 60, ll: 30, lr: 108, kl: .15, kr: .9}),
  kick:   pose({hx: -20, hy: -4, ht: 10, st: -10, lean: -9, hd: -12, tn: .5, lu: 96, lf: 132, ru: 104, rf: 74, fl: -12, fr: 128, ll: 0, lr: 74, kl: .1, kr: -.1}),
  swim:   pose({hx: 24, hy: 10, ht: -10, st: 14, lean: 7, hd: 9, tn: .4, lu: 158, lf: 134, ru: 62, rf: 28, fl: -50, fr: 40, kl: .55, kr: .5}),
  sway:   pose({hx: 40, hy: 6, ht: -16, st: 13, lean: -8, hd: 13, tn: -.6, lu: 150, lf: 226, ru: 30, rf: 14, fl: -54, fr: 10, kl: .6, kr: .1}),
  rest:   pose({hx: 18, ht: -8, st: 5, lean: -2, hd: 5, tn: -.25, lu: 15, lf: 20, ru: 44, rf: -52, fl: -56, fr: 14, kl: .45, kr: .1}),
  rest2:  pose({hx: 24, ht: -10, st: 8, lean: -4, hd: -4, tn: .3, lu: 19, lf: 10, ru: 46, rf: -52, fl: -56, fr: 14, kl: .55, kr: .1}),
  wave:   pose({hx: -34, hy: 4, ht: 14, st: -9, lean: 7, hd: -10, tn: .5, lu: 170, lf: 206, ru: 152, rf: 222, fl: -12, fr: 50, kl: .1, kr: .55}),
};
const m = n => flip(POSES[n]), p = n => POSES[n];
const MANNERS = {
  cool: {keys: [p("hip"), p("hip"), m("hip"), m("frame"), p("point"), p("point"), p("tall"), m("hip")], snap: .34, ease: k => 1 - (1 - k) ** 4, bounce: .55, late: 0, leg: 1.03},
  playful: {keys: [p("swim"), m("swim"), p("jump"), m("swim"), p("kick"), p("swim"), m("jump"), m("kick")], snap: .72, ease: k => 1 + 2.4 * (k - 1) ** 3 + 1.4 * (k - 1) ** 2, bounce: 1.25, late: .02, leg: 1},
  flowing: {keys: [p("sway"), p("sway"), p("wave"), p("wave"), m("sway"), p("frame"), m("wave"), p("hip")], snap: 1, ease: k => k * k * (3 - 2 * k), bounce: .3, late: .1, leg: .98},
  "just standing": {keys: [p("rest"), p("rest"), p("rest"), p("rest"), p("rest2"), p("rest2"), p("rest2"), p("rest2")], snap: 1, ease: k => k * k * (3 - 2 * k), bounce: .12, late: 0, leg: 1},
};
function mood(name, beat, energy) {
  const g = MANNERS[name], b = beat - g.late + 64, i = Math.floor(b), k = g.ease(clamp((b - i) / g.snap)), n = g.keys.length, a = g.keys[(i + n - 1) % n], c = g.keys[i % n], o = {}, e = .6 + .8 * energy;
  for (const q in a) o[q] = lerp(a[q], c[q], k);
  for (const q of ["hx", "ht", "st", "lean", "hd", "hy", "ll", "lr"]) o[q] *= e;
  const f = b - i; o.hy += g.bounce * e * (14 * Math.cos(f * 2 * Math.PI) + 5 * Math.cos(f * 4 * Math.PI));
  o.hd += 2.5 * Math.sin(b * Math.PI / 2); return o;
}
const up = (a, l) => ({x: Math.sin(a * D) * l, y: -Math.cos(a * D) * l}), add = (a, b) => ({x: a.x + b.x, y: a.y + b.y}), mix = (a, b, k) => ({x: lerp(a.x, b.x, k), y: lerp(a.y, b.y, k)});
// The joints, the floor is y = 0. She is nearly eleven heads tall: a small head, a long neck and long legs do most of the beauty.
function bones(name, beat, energy) {
  const o = mood(name, beat, energy), L = MANNERS[name].leg, s = 1 - .16 * Math.abs(o.tn), P = {x: o.hx, y: -452 * L + o.hy};
  const side = (c, a, w) => ({x: c.x + Math.cos(a * D) * w, y: c.y + Math.sin(a * D) * w});
  const W = add(P, up(o.lean * .4 - o.ht * .35, 100)), C = add(W, up(o.lean + o.ht * .1, 104)), S = [side(C, o.st, -47 * s), side(C, o.st, 47 * s)], H = [side(P, o.ht, -25 * s), side(P, o.ht, 25 * s)];
  const N = add(C, up(o.lean * .7, 8)), Hd = add(C, up(o.lean * .5 + o.hd * .6, 97));
  const arm = (q, d, u, f) => { const e = {x: q.x + d * Math.sin(u * D) * 112, y: q.y + Math.cos(u * D) * 112}; return [q, e, {x: e.x + d * Math.sin(f * D) * 108, y: e.y + Math.cos(f * D) * 108}, {x: e.x + d * Math.sin(f * D) * 142, y: e.y + Math.cos(f * D) * 142}]; };
  const leg = (h, d, x, lift, k) => { const an = {x, y: -64 - lift * 1.1}, mid = mix(h, an, .49), v = {x: an.x - h.x, y: an.y - h.y}, l = Math.hypot(v.x, v.y), out = k * (46 + lift * .7);
    return [h, {x: mid.x + d * Math.abs(v.y) / l * out, y: mid.y - lift * .25}, an, {x: x + d * (30 + lift * .1), y: -lift * .75}]; };
  return {o, P, W, C, S, H, N, Hd, s, arms: [arm(S[0], -1, o.lu, o.lf), arm(S[1], 1, o.ru, o.rf)], legs: [leg(H[0], -1, o.fl, o.ll, o.kl), leg(H[1], 1, o.fr, o.lr, o.kr)]};
}
