// The ways to fill the frame. They ask the thing to draw itself and do not know what it is.
// sky: three tones from the top; rows: from far to near [rim, face, marks]
const COLORS = {
  "mint to coral": {sky: ["#CFE6E6", "#E4E3EE", "#F4DFE3"], cloud: "#EEF1F3", ring: ["#F7DADF", "#FFF3EE", "#E58FA9"], rows: [["#D5DFE9", "#DFE7ED", "#C3D2DE"], ["#D9D0E8", "#E3DBEE", "#C6BADC"], ["#E9C6DA", "#F0D4E2", "#DAACC7"], ["#F2BFC6", "#F6CDD0", "#E39FAE"]]},
  "lilac evening": {sky: ["#A9ACDA", "#C7BAE2", "#E7CBDD"], cloud: "#DCD2EA", ring: ["#D9D0EE", "#F4EEFA", "#8E7FC4"], rows: [["#BFB6DF", "#C9C1E5", "#AFA5D6"], ["#C5AFDB", "#D0BDE2", "#B49BCF"], ["#B79BD0", "#C4ABD9", "#A387C1"], ["#A186C2", "#B097CD", "#8C70B2"]]},
  "peach morning": {sky: ["#E6D5EE", "#F8DCDD", "#FDEBD9"], cloud: "#FBEDE8", ring: ["#F9DCCB", "#FFF6EC", "#E8A07F"], rows: [["#F6DDDD", "#FAE8E5", "#ECCACC"], ["#F6D3CC", "#FAE0DA", "#EABAB2"], ["#F3C4B4", "#F8D3C6", "#E3A691"], ["#EDB09F", "#F3C2B3", "#D9917E"]]}};
const ROWS = [[600, 190, 7, -60], [770, 250, 6, 90], [980, 330, 5, -90], [1250, 400, 5, 60]];
let V, C, BEATS = [], PER = .5, sky, things = [], puffs = [];
const canvas = (w, h, f) => { const k = document.createElement("canvas"); k.width = w; k.height = h; const was = g; g = k.getContext("2d"); f(); g = was; return k; };
function cloud(w, c) { const h = w * .2; sheet(() => { g.beginPath(); g.moveTo(-w/2, 0); g.bezierCurveTo(-w*.5, -h*.6, -w*.36, -h*.7, -w*.28, -h*.55); g.bezierCurveTo(-w*.22, -h*1.35, 0, -h*1.45, w*.06, -h*.85); g.bezierCurveTo(w*.16, -h*1.2, w*.3, -h*.95, w*.31, -h*.5); g.bezierCurveTo(w*.42, -h*.6, w*.5, -h*.3, w*.5, 0); g.closePath(); }, c, 18, 8, .14); }
// a beat as a clock has it: a short jump with a little spring, then rest. Gives the number of beats gone by, with the jump in it
function ticks(t) { let n = 0; while (n < BEATS.length && BEATS[n] <= t) n++; const u = Math.min(1, (t - (BEATS[n - 1] ?? t)) / .2), q = 1 - (1 - u) ** 3 * Math.cos(u * 7); return n - 1 + q; }
window.clip = {
  prepare(v, info) { V = v; C = COLORS[v.colors]; const s = info.song; PER = s?.period || .5; BEATS = s?.beats?.length ? s.beats.filter(b => b > -2 && b < info.duration + 2) : Array.from({length: 60}, (_, i) => i * PER - 1);
    if (v.scene !== "landscape") return; const T = THINGS[v.thing]; let n = 0;
    sky = canvas(1920, 1080, () => { const q = g.createLinearGradient(0, 0, 0, 1080); C.sky.forEach((c, i) => q.addColorStop(i / 2, c)); g.fillStyle = q; g.fillRect(0, 0, 1920, 1080); });
    things = ROWS.flatMap(([y, r, many, off], k) => Array.from({length: many}, (_, i) => { const R = r + (i * 53 % 4) * 22, H = R * 1.25; n++; const me = n; return {k, n: me, R, H, x: off + i * 1920 / (many - 2), y: y + (i * 37 % 5) * 16, img: canvas(H * 2, H * 2, () => { g.translate(H, H); T.body(R, C.rows[k], me); })}; }));
    puffs = [[300, 190, 340], [1290, 230, 430], [1950, 130, 280]].map(([x, y, w]) => ({x, y, w, img: canvas(w * 1.3, w * .6, () => { g.translate(w * .65, w * .42); cloud(w, C.cloud); })})); },
  show(t) { const k = ticks(t), s = {time: t, minutes: k * V.pace, hands: V.hands}, m = V.moves, T = THINGS[V.thing]; g.setTransform(1, 0, 0, 1, 0, 0); g.clearRect(0, 0, 1920, 1080);
    if (V.scene === "window") { g.translate(V.x, V.y); T.ring(V.size / 2, C.ring, s); return; }
    g.drawImage(sky, 0, 0); if (V.clouds) puffs.forEach((p, i) => { const x = (p.x + t * (14 + i * 6) * (.4 + m * 1.2) + 400) % 2700 - 400; g.drawImage(p.img, x - p.w * .65, p.y - p.w * .42); });
    for (const o of things) { const side = o.n % 2 ? 1 : -1, sway = side * Math.cos(k * Math.PI) * m * .07 * (V.thing === "clocks" ? .55 : 1), hop = -Math.abs(Math.sin(k * Math.PI)) * 16 * m; g.save();      // tick to one side, tock to the other
      g.translate(o.x - t * (4 + o.k * 7) * m * 1.6, o.y + hop); g.rotate(sway); g.drawImage(o.img, -o.H, -o.H); T.over(o.R, C.rows[o.k], o.n, s); g.restore(); } } };
