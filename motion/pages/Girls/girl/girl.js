// Who she is (hair, colors, dress, shoes, manner) is the same for all; how she is built, moves and is drawn is up to the style.
let LONG = 1;                                 // s, how long the 16 beats of the dance last
window.clip = {prepare(v, info) { val = v; LONG = info.duration; }, show(t) {
  x = pen; pen.setTransform(1, 0, 0, 1, 0, 0); pen.globalAlpha = 1; pen.clearRect(0, 0, W, H);
  WORLDS[val.style](t / LONG * 16 + val.shift);
  out.clearRect(0, 0, W, H); out.drawImage(sheet, 0, 0);
}};
