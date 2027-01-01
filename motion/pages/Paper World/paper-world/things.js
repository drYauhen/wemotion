// The things a scene is made of. A thing knows how it looks as one of many (body, over) and as the border of a window (ring). Colors: [rim, face, marks].
// A new theme = one more entry here, the scenes stay as they are.
const cvs = document.getElementById("c"), TAU = Math.PI * 2; let g = cvs.getContext("2d");
const at = (x, y, r, a) => [x + Math.sin(a) * r, y - Math.cos(a) * r];
const mix = (a, b, k) => { const p = c => [1, 3, 5].map(i => parseInt(c.slice(i, i + 2), 16)), u = p(a), v = p(b); return "#" + u.map((q, i) => Math.round(q + (v[i] - q) * k).toString(16).padStart(2, "0")).join(""); };
const path = p => { g.beginPath(); p.forEach((q, i) => i ? g.lineTo(...q) : g.moveTo(...q)); g.closePath(); };
const sheet = (f, c, b = 30, dy = 8, s = .2, rule) => { g.save(); g.shadowColor = `rgba(84,48,110,${s})`; g.shadowBlur = b; g.shadowOffsetY = dy; f(); g.fillStyle = c; g.fill(rule || "nonzero"); g.restore(); };
const circle = (x, y, r) => () => { g.beginPath(); g.arc(x, y, r, 0, TAU); };
const spoke = (a, r0, r1, w, c) => { g.save(); g.rotate(a); g.fillStyle = c; g.fillRect(-w / 2, -r1, w, r1 - r0); g.restore(); };
const hand = (a, L, w, back, c, s) => { g.save(); g.rotate(a); sheet(() => path([[0, -L], [w, -L * .82], [w * .6, back], [-w * .6, back], [-w, -L * .82]]), c, 12, 5, s); g.restore(); };
const box = (w, h, r) => () => { g.beginPath(); g.roundRect(-w / 2, -h / 2, w, h, r); };

const THINGS = {
  "clocks": {
    body(r, c) { sheet(circle(0, 0, r), c[0], 52, 10, .17); sheet(circle(0, 0, r * .87), c[1], 22, 4, .1);
      for (let i = 0; i < 60; i++) { const big = i % 15 == 0, mid = i % 5 == 0; if (!mid && r < 250) continue; spoke(i / 60 * TAU, r * (big ? .64 : mid ? .71 : .77), r * .8, r * (big ? .05 : mid ? .026 : .007), c[2]); } },
    over(r, c, n, s) { const m = (n * 23 % 32 - 20 + s.minutes) / 60 * TAU, h = (n * 5 % 6 - 3) / 12 * TAU + m / 12; /* they begin in the upper half, the lower one is mostly covered */ hand(h, r * .44, r * .05, r * .1, c[2], .15); hand(m, r * .7, r * .032, r * .1, c[2], .15); sheet(circle(0, 0, r * .05), c[0], 8, 3, .2); },
    ring(R, c, s) { const two = (a, b) => () => { g.beginPath(); g.arc(0, 0, a, 0, TAU); g.arc(0, 0, b, 0, TAU, true); };
      sheet(two(R, R * .84), c[0], 70, 12, .4); sheet(two(R * .87, R * .82), c[1], 26, 4, .25);
      for (let i = 0; i < 60; i++) { const m = i % 5 == 0; spoke(i / 60 * TAU, R * (m ? .89 : .925), R * .97, R * (m ? .04 : .008), c[2]); }
      const m = (8 + s.minutes) / 60 * TAU, h = 10 / 12 * TAU + m / 12; if (s.hands === "none") return;
      if (s.hands === "at the rim") { for (const [a, from, to, w] of [[h, .8, .66, .05], [m, .8, .56, .032]]) { g.save(); g.rotate(a); sheet(() => path([[0, -R * from], [R * w, -R * to], [-R * w, -R * to]]), c[1], 12, 5, .4); g.restore(); } return; }
      hand(h, R * .44, R * .04, R * .11, c[1], .4); hand(m, R * .74, R * .026, R * .11, c[1], .4); sheet(circle(0, 0, R * .053), c[0], 14, 4, .4); } },
  "photo frames": {
    body(r, c, n) { const w = r * (n % 2 ? 1.5 : 1.86), h = r * (n % 2 ? 1.9 : 1.5); sheet(box(w, h, r * .05), c[0], 52, 10, .17); sheet(box(w * .82, h * .8, r * .02), c[1], 16, 3, .12);
      g.save(); box(w * .76, h * .74, r * .01)(); g.clip(); g.fillStyle = mix(c[1], c[2], .3); g.fillRect(-w, -h, 2 * w, 2 * h); circle(w * .14, -h * .14, r * .15)(); g.fillStyle = c[1]; g.fill();
      path([[-w, h], [-w * .38, h * .2], [-w * .14, -h * .1], [w * .1, h * .22], [w * .24, h * .06], [w * .5, h * .34], [w, h]]); g.fillStyle = mix(c[1], c[2], .75); g.fill(); g.restore(); },
    over() {},
    ring(R, c) { const two = (a, b) => () => { g.beginPath(); g.arc(0, 0, a, 0, TAU); g.arc(0, 0, b, 0, TAU, true); };      // a round frame: it hangs on a cord, pearls run around it
      g.save(); g.lineWidth = R * .014; g.strokeStyle = c[2]; g.beginPath(); g.moveTo(-R * .42, -R * .86); g.lineTo(0, -R * 1.34); g.lineTo(R * .42, -R * .86); g.stroke(); g.restore();
      sheet(two(R, R * .84), c[0], 70, 12, .4); sheet(two(R * .87, R * .82), c[1], 26, 4, .25); sheet(two(R * .985, R * .965), c[1], 6, 2, .15);
      for (let i = 0; i < 40; i++) sheet(circle(...at(0, 0, R * .918, i / 40 * TAU), R * .019), c[2], 6, 2, .2); } } };
