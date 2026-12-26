// Honey is poured into a word, wobbles, and runs down out of the frame. No library: one distance field and three small GPU passes.
const W = 1920, H = 1080, cv = document.getElementById("c");
const gl = cv.getContext("webgl2", {alpha: true, premultipliedAlpha: true, antialias: false, preserveDrawingBuffer: true});
gl.getExtension("EXT_color_buffer_float"); gl.getExtension("OES_texture_float_linear");

const VS = `#version 300 es
out vec2 uv; void main(){ vec2 p = vec2((gl_VertexID<<1)&2, gl_VertexID&2); uv = p; gl_Position = vec4(p*2.-1.,0.,1.); }`;
const HEAD = `#version 300 es
precision highp float; in vec2 uv; out vec4 o; const vec2 R = vec2(${W}.,${H}.);
float hash(float n){ return fract(sin(n*127.1)*43758.5453); }
float noise(float x){ float i=floor(x), f=fract(x); f=f*f*(3.-2.*f); return mix(hash(i),hash(i+1.),f); }
float smin(float a,float b,float k){ float h=max(k-abs(a-b),0.)/k; return min(a,b)-h*h*k*.25; }`;

// 1. the outline of all the honey, as a distance in px
const SHAPE = HEAD + `
uniform sampler2D word; uniform float t, thick, drips; uniform int n; uniform vec2 span[12]; uniform vec4 pour[12]; // x, y of the landing, its time, radius
float letters(vec2 p){ vec2 q = clamp(p, vec2(0.), R); return texture(word, q/R).r + length(p-q); }
void main(){
  vec2 p = vec2(uv.x, 1.-uv.y)*R;
  float k = mix(26., 70., thick);
  // blows of the landing honey run through the letters as waves
  vec2 w = vec2(0.);
  for(int i=0;i<n;i++){ float a=t-pour[i].z; if(a>0.){ vec2 v=p-pour[i].xy; float l=length(v)+1.;
    w += v/l*sin(l*.03-a*13.)*13.*exp(-a*2.6)*exp(-l*.0045)*smoothstep(0.,.12,a); } }
  w.y += 3.*sin(p.x*.008+t*2.2);
  // the melting: every column falls by itself, and leaves a thinning thread
  float m = max(t-3.05,0.)/1.95, col = 0.;
  for(int i=-2;i<=2;i++){ float c=floor(p.x/86.)+float(i), x=(c+.5+.55*(hash(c+31.)-.5))*86.; col += (.12+.88*pow(hash(c+77.),1.4))*exp(-pow((p.x-x)/(27.+14.*hash(c)),2.)); }
  col = min(col,1.2);
  float bulk = pow(m,2.3)*1500., own = col*drips*pow(m,1.3)*900.;
  float d = 1e5; vec2 q = p-w;
  for(int j=0;j<=20;j++){ float f=float(j)/20.; float thin=(1.-abs(2.*f-1.))*min(own*.045,16.)*(1.25-col);
    float e = letters(q-vec2(0.,bulk+own*f))+thin; d = j==0 ? e : smin(d,e,.01+min(own*.13,46.)); }
  // honey fills the letters from where it lands
  float fill = 1e5;
  for(int i=0;i<n;i++){ float a=t-pour[i].z; if(a<=0.) continue; vec2 v=p-pour[i].xy; v.y*=.72;
    fill = smin(fill, length(v)+45.*max(0.,max(span[i].x-p.x,p.x-span[i].y))-520.*(1.-exp(-a*mix(2.6,1.5,thick)))+12.*sin(atan(v.y,v.x)*5.+a*4.), 60.); }
  float open = smoothstep(1.9,2.6,t); fill -= open*3000.;
  d = -smin(-d,-fill,k*.6);
  // the streams
  for(int i=0;i<n;i++){ float a=t-pour[i].z, r=pour[i].w; vec2 c=pour[i].xy;
    float fall=.42, head = a<0. ? mix(-160.,c.y,pow(clamp((a+fall)/fall,0.,1.),1.7)) : c.y;
    float up = a-.5, tail = up<0. ? -400. : mix(-400.,c.y+30.,pow(clamp(up/.42,0.,1.),1.8));
    if(a<-fall || tail>=c.y) continue;
    float x = p.x-c.x-7.*sin(p.y*.012-t*9.+c.x)*smoothstep(-.1,.2,a);
    float y = clamp(p.y,tail,head), g = length(vec2(x,p.y-y));
    float rr = r*(.42+.16*sin(p.y*.02-t*16.)*(1.-thick)) + r*.75*exp(-pow((p.y-head)/70.,2.)) + r*.55*exp(-pow((p.y-tail)/60.,2.))*step(0.,up);
    d = smin(d, g-rr, k); }
  float cover = clamp(.5-d/max(length(vec2(dFdx(d),dFdy(d))),.35),0.,1.);
  o = vec4(cover, d, 0., 1.);
}`;

// 2. blurs of the outline: the honey is thick where there is much of it
const BLUR = HEAD + `
uniform sampler2D src; uniform vec2 dir; uniform float s;
void main(){ float a=0., b=0.; for(int i=-34;i<=34;i++){ float x=float(i)/34.*2.6, w=exp(-x*x*.5); a+=w*texture(src,uv+dir*x*s/R).r; b+=w; } o=vec4(a/b,0.,0.,1.); }`;

// 3. light
const LIGHT = HEAD + `
uniform sampler2D shape, b0, b1, b2; uniform vec3 color; uniform float t;
float up(float b){ return sqrt(clamp(b*2.-1.,0.,1.)+1e-4); }
float hh(vec2 u){ return up(texture(b0,u).r)*9. + up(texture(b1,u).r)*26. + texture(b2,u).r*62.; }
float box(vec2 p, vec2 c, vec2 s, float e){ vec2 q=abs(p-c)-s; return 1.-smoothstep(-e,e,max(q.x,q.y)); }
float studio(vec3 r){ vec2 p = r.xy/(1.+max(r.z,0.));           // a room with lamps, seen in the honey
  return box(p,vec2(-.18,.62),vec2(.42,.09),.035)*1.5 + box(p,vec2(.66,.2),vec2(.035,.34),.03)*.9 + box(p,vec2(-.72,-.05),vec2(.03,.2),.05)*.35 + smoothstep(.0,1.,r.y)*.07; }
void main(){
  float a = texture(shape,uv).r; if(a<=0.){ o=vec4(0.); return; }
  vec2 e = 1.5/R; float h = hh(uv);
  vec2 g = vec2(hh(uv+vec2(e.x,0.))-hh(uv-vec2(e.x,0.)), hh(uv+vec2(0.,e.y))-hh(uv-vec2(0.,e.y)))/3.;
  vec3 n = normalize(vec3(-g*1.25,1.)), r = reflect(vec3(0.,0.,-1.),n);
  float deep = clamp(h/92.,0.,1.), fres = pow(1.-n.z,3.);
  vec3 lin = pow(color,vec3(2.2)), dark = lin*vec3(.42,.24,.2), lit = mix(lin,vec3(1.,.86,.42),.42);
  float through = clamp(.46-n.y*.7+.16*n.x+.12*(1.-deep),0.,1.);              // light comes from above, goes through and glows below
  vec3 c = mix(dark, lin, smoothstep(-.05,.62,through));
  c = mix(c, lit, smoothstep(.6,1.1,through));
  c *= mix(.5,1.06,smoothstep(.05,.6,n.z));
  float inner = smoothstep(1.,4.5,-texture(shape,uv).g);
  c += inner*studio(r)*mix(.55,1.,fres)*vec3(1.,.97,.9);
  c += inner*pow(max(dot(n,normalize(vec3(-.42,.62,.66))),0.),190.)*2.2;
  c = c/(1.+max(c-.8,0.)*.55);
  o = vec4(pow(clamp(c,0.,1.),vec3(1./2.2))*a, a);
}`;

function program(fs) {
  const p = gl.createProgram();
  for (const [k, s] of [[gl.VERTEX_SHADER, VS], [gl.FRAGMENT_SHADER, fs]]) {
    const x = gl.createShader(k); gl.shaderSource(x, s); gl.compileShader(x);
    if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(x)); gl.attachShader(p, x);
  }
  gl.linkProgram(p); return new Proxy({}, {get: (_, k) => k === "p" ? p : gl.getUniformLocation(p, k)});
}
function target(w, h) {
  const tex = gl.createTexture(), fb = gl.createFramebuffer(); gl.bindTexture(gl.TEXTURE_2D, tex);
  gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA32F, w, h); smooth();
  gl.bindFramebuffer(gl.FRAMEBUFFER, fb); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
  return {tex, fb, w, h};
}
function smooth() { for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v); }
const bind = (u, i, tex) => { gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, tex); gl.uniform1i(u, i); };
const draw = to => { gl.bindFramebuffer(gl.FRAMEBUFFER, to ? to.fb : null); gl.viewport(0, 0, to ? to.w : W, to ? to.h : H); gl.drawArrays(gl.TRIANGLES, 0, 3); };

// exact distance to the letters, in px, right to a part of a pixel
function edt1(f, n, d, v, z) {
  let k = 0; v[0] = 0; z[0] = -1e20; z[1] = 1e20;
  for (let q = 1; q < n; q++) { let s; do { const r = v[k]; s = (f[q] - f[r] + q * q - r * r) / (2 * (q - r)); } while (s <= z[k] && --k > -1); k++; v[k] = q; z[k] = s; z[k + 1] = 1e20; }
  for (let q = 0, j = 0; q < n; q++) { while (z[j + 1] < q) j++; const r = v[j]; d[q] = f[r] + (q - r) * (q - r); }
}
function edt(g) {
  const m = Math.max(W, H), f = new Float64Array(m), d = new Float64Array(m), v = new Int32Array(m), z = new Float64Array(m + 1);
  for (let x = 0; x < W; x++) { for (let y = 0; y < H; y++) f[y] = g[y * W + x]; edt1(f, H, d, v, z); for (let y = 0; y < H; y++) g[y * W + x] = d[y]; }
  for (let y = 0; y < H; y++) { for (let x = 0; x < W; x++) f[x] = g[y * W + x]; edt1(f, W, d, v, z); for (let x = 0; x < W; x++) g[y * W + x] = d[x]; }
}

let P, T, word, val, pours, spans;
window.clip = {
  async prepare(values, info) {
    val = values;
    await document.fonts.load("100px Bagel"); await document.fonts.load("64px RobotoVF");
    const line = document.getElementById("line"); line.textContent = "";
    if (values.small) [...values.line].forEach((ch, i) => { const s = document.createElement("span"); s.textContent = ch === " " ? "\u00a0\u00a0" : ch; s.style.setProperty("--i", i); line.append(s); });

    const c = new OffscreenCanvas(W, H), x = c.getContext("2d", {willReadFrequently: true});
    x.font = "100px Bagel"; const size = Math.min(520, 100 * 1560 / x.measureText(values.word).width);
    x.font = `${size}px Bagel`; x.textAlign = "left"; x.textBaseline = "alphabetic"; x.fillStyle = "#fff";
    const full = x.measureText(values.word), left = (W - full.width) / 2, base = 500 + (full.actualBoundingBoxAscent - full.actualBoundingBoxDescent) / 2;
    x.fillText(values.word, left, base);
    const px = x.getImageData(0, 0, W, H).data, out = new Float64Array(W * H), inn = new Float64Array(W * H), sd = new Float32Array(W * H);
    for (let i = 0; i < W * H; i++) { const a = px[i * 4 + 3] / 255; out[i] = a >= 1 ? 0 : a <= 0 ? 1e10 : Math.max(0, .5 - a) ** 2; inn[i] = a <= 0 ? 0 : a >= 1 ? 1e10 : Math.max(0, a - .5) ** 2; }
    edt(out); edt(inn); for (let i = 0; i < W * H; i++) sd[i] = Math.sqrt(out[i]) - Math.sqrt(inn[i]);

    // one stream a letter, into the thickest place of its upper half
    pours = []; spans = []; const letters = [...values.word].map((ch, i, all) => ({ch, a: left + x.measureText(all.slice(0, i).join("")).width, b: left + x.measureText(all.slice(0, i + 1).join("")).width})).filter(l => l.ch.trim()).slice(0, 12);
    const order = letters.map((_, i) => (i * 3) % letters.length), seen = new Set();
    letters.forEach((l, i) => {
      let best = 0, bx = (l.a + l.b) / 2, by = 420;
      for (let y = Math.round(500 - size * .36); y < 500; y += 3) for (let u = Math.round(l.a); u < l.b; u += 3) if (sd[y * W + u] < best) { best = sd[y * W + u]; bx = u; by = y; }
      let o = order[i]; while (seen.has(o)) o = (o + 1) % letters.length; seen.add(o);
      pours.push([bx, by, .42 + o * Math.min(.17, 1 / letters.length), 26 + 16 * values.thick]); spans.push(l.a, l.b);   // it fills its own letter only
    });

    P ??= {shape: program(SHAPE), blur: program(BLUR), light: program(LIGHT)};
    T ??= {shape: target(W, H), tmp: [target(W, H), target(W, H), target(W, H)], b: [target(W, H), target(W, H), target(W, H)]};
    word ??= gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, word); gl.texImage2D(gl.TEXTURE_2D, 0, gl.R32F, W, H, 0, gl.RED, gl.FLOAT, sd); smooth();
  },
  show(t) {
    let p = P.shape; gl.useProgram(p.p); bind(p.word, 0, word); gl.uniform1f(p.t, t); gl.uniform1f(p.thick, val.thick); gl.uniform1f(p.drips, val.drips);
    gl.uniform1i(p.n, pours.length); gl.uniform4fv(p.pour, new Float32Array(pours.flat())); gl.uniform2fv(p.span, new Float32Array(spans)); draw(T.shape);
    p = P.blur; gl.useProgram(p.p);
    [5, 15, 42].forEach((s, i) => { gl.uniform1f(p.s, s); bind(p.src, 0, T.shape.tex); gl.uniform2f(p.dir, 1, 0); draw(T.tmp[i]); bind(p.src, 0, T.tmp[i].tex); gl.uniform2f(p.dir, 0, 1); draw(T.b[i]); });
    p = P.light; gl.useProgram(p.p); bind(p.shape, 0, T.shape.tex); T.b.forEach((b, i) => bind(p["b" + i], i + 1, b.tex));
    const c = parseInt(val.color.slice(1), 16); gl.uniform3f(p.color, (c >> 16) / 255, (c >> 8 & 255) / 255, (c & 255) / 255); gl.uniform1f(p.t, t);
    gl.clearColor(0, 0, 0, 0); gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.clear(gl.COLOR_BUFFER_BIT); draw(null); gl.finish();
  }
};
