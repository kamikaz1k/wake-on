#!/usr/bin/env node
/* Bakes the four snow globe designs into Resources/Globes/<id>.globe for GlobeStyle.swift: relief,
   colours and materials of the base, the blank name plate, feet, the room's reflections and
   out-of-focus background, the light the ball throws on the table, and the numbers. Also the trees
   and the lamp that stand inside (theatre.globe).
     node bake.js            needs Playwright (PLAYWRIGHT=<folder of the module>) and its Chromium
   The designs are drawn by src/ (a WebGL page). The live glass, snow and table are in GlobeShaders.metal.
   File: UInt32 length of the JSON, the JSON, then raw-deflated parts the JSON lists. */
const fs = require('fs'), path = require('path'), zlib = require('zlib');
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const src = path.join(__dirname, 'src'), out = path.join(__dirname, '../../Resources/Globes');
const page0 = '<!doctype html><canvas id="c" style="width:400px;height:800px"></canvas>' +
  ['err', 'designs', 'scenes', 'sub'].map(i => `<div id="${i}"></div>`).join('') + '<button id="shake"></button><button id="motion"></button><select id="month"></select>' +
  fs.readdirSync(src).filter(f => f.endsWith('.js')).sort().map(f => '<script>' + fs.readFileSync(path.join(src, f), 'utf8') + '</script>' + (f.startsWith('01') ? '<script>G.PHOTOS = {};</script>' : '')).join('\n');

/* Runs in the page. Parts come back as base64. */
function bakeDesign(index) {
  const G = window.__globe.G, gl = G.gl, parts = {};
  const b64 = a => { const u = new Uint8Array(a.buffer, a.byteOffset, a.byteLength); let s = ''; for (let i = 0; i < u.length; i += 32768) s += String.fromCharCode.apply(null, u.subarray(i, i + 32768)); return btoa(s); };
  const put = (name, a, info) => { parts[name] = Object.assign({ data: b64(a) }, info); };
  const pixels = cv => { /* row 0 = v 0, as the page uploads it */
    const d = cv.getContext('2d').getImageData(0, 0, cv.width, cv.height).data, o = new Uint8Array(d.length), n = cv.width * 4;
    for (let y = 0; y < cv.height; y++) o.set(d.subarray(y * n, (y + 1) * n), (cv.height - 1 - y) * n); return o; };
  /* height as 16 bits, cavity as 8 (kept in the high byte) */
  const relief = (data, w, h, name) => { let mx = 1e-6; for (let i = 0; i < w * h; i++) mx = Math.max(mx, Math.abs(data[i * 2])); const o = new Int16Array(w * h * 2);
    for (let i = 0; i < w * h; i++) { o[i * 2] = Math.round(data[i * 2] / mx * 32767); o[i * 2 + 1] = Math.round(data[i * 2 + 1] * 127) * 256; } put(name, o, { w, h, scale: mx }); };
  const rgb9e5 = px => { const n = px.length / 4, o = new Uint32Array(n);
    for (let i = 0; i < n; i++) { const c = [0, 1, 2].map(k => Math.min(Math.max(px[i * 4 + k], 0), 65408)), m = Math.max(c[0], c[1], c[2]);
      let e = Math.max(-16, Math.floor(Math.log2(Math.max(m, 1e-9)))) + 16; if (Math.round(m / Math.pow(2, e - 24)) === 512) e++; const s = Math.pow(2, e - 24);
      o[i] = (Math.round(c[0] / s) | Math.round(c[1] / s) << 9 | Math.round(c[2] / s) << 18 | e << 27) >>> 0; } return o; };
  const read = (f, w, h) => { const px = new Float32Array(w * h * 4); gl.bindFramebuffer(gl.FRAMEBUFFER, f.f); gl.readPixels(0, 0, w, h, gl.RGBA, gl.FLOAT, px); return px; };
  if (!window.hooked) { window.hooked = true;
    const tex = G.tex; G.tex = o => Object.assign(tex(o), { kept: o.data });
    const up = G.MeshB.prototype.upload; G.MeshB.prototype.upload = function () { return Object.assign(up.call(this), { v: this.v, i: this.i }); };
    const pb = G.Plate.prototype.build; G.Plate.prototype.build = function (f) { const ct = G.canvasTex, got = []; G.canvasTex = (c, o) => { got.push(c); return ct(c, o); }; pb.call(this, f); G.canvasTex = ct; [this.alb, this.mr] = got; };
    G.quality.plateW = 640; }
  const D = G.designs[index], B = D.build('');
  G.design = D; G.buildEnv(D);
  const m = p => { const t = p.mat; return { alb: t.alb || [0.5, 0.5, 0.5], metal: t.metal || 0, rough: t.rough === undefined ? 0.4 : t.rough, coat: t.coat || 0, coatRough: t.coatRough || 0.06, patina: t.patina || [0.1, 0.08, 0.05],
    patinaAmt: t.patinaAmt || 0, wearCol: t.wearCol || [1, 1, 1], wear: t.wear || 0, aniso: t.aniso || 0, roughVar: t.roughVar === undefined ? 0.12 : t.roughVar, grain: t.grain || 0 }; };
  const info = { id: D.id, name: D.name, yc: B.yc, height: B.height, footR: B.footR, collarY: B.collarY };
  for (const p of B.parts) {
    if (p.plate) {
      const q = p.plate; info.plate = { mat: m(p), r: q.r, y0: q.y0, y1: q.y1, half: q.half, slope: q.slope || 0, pxu: q.pxu };
      relief(q.ht.kept, q.W, q.H, 'plateRelief'); put('plateColor', pixels(q.alb), { w: q.W, h: q.H }); put('plateMaterial', pixels(q.mr), { w: q.W, h: q.H });
    } else if (p.tile) {
      const T = p.tile, N = 181, pr = new Float32Array(N * 4); for (let j = 0; j < N; j++) { const a = T.prof.at(j / (N - 1)), n = T.prof.normal(j / (N - 1)); pr.set([a[0], a[1], n[0], n[1]], j * 4); }
      info.body = { mat: m(p), rep: T.rep, length: T.prof.L }; put('profile', pr, { w: N, h: 1 });
      relief(T.ht.kept, T.W, T.H, 'relief'); put('color', pixels(T.alb), { w: T.W, h: T.H }); put('material', pixels(T.mr), { w: T.W, h: T.H });
    } else { info.feet = { mat: m(p) }; put('feet', new Float32Array(p.mesh.v)); put('feetIndex', new Uint32Array(p.mesh.i)); }
  }
  const S = G.envT.spec; for (let l = 0; l <= 6; l++) put('room' + l, rgb9e5(read(G.envF.spec[l], S.w >> l, S.h >> l)), { w: S.w >> l, h: S.h >> l });
  put('background', rgb9e5(read(G.envF.blur, 512, 256)), { w: 512, h: 256 });
  put('caustic', G.causticLUT(1.34, 128, 96, 1.8, 6, D.lightSize || 0.11), { w: 128, h: 96 });
  const E = G.envU, n = E.uNL.int; info.lights = { dir: Array.from(E.uLp.v4.subarray(0, n * 4)), col: Array.from(E.uLc.v4.subarray(0, n * 4)), bokehR: E.uBokehR };
  const s = D.style || B.plateStyle;
  info.text = { font: s.font, size: s.size, upper: !!s.upper, spacing: s.spacing || 0, ty: s.ty || 0.52, oval: s.shape === 'oval', ink: s.ink, coat: s.coat || 0 };
  Object.assign(info, { tableLight: G.tableLight, keyDir: D.keyDir, keyCol: D.keyCol, table: { kind: D.table.kind, a: D.table.a, b: D.table.b, rough: D.table.rough, spec: D.table.spec, dof: D.table.dof },
    rim: D.rim, baseCol: D.baseCol, glow: D.glow, key: D.inside.key, amb: D.inside.amb, emis: D.inside.emis, glassRefl: D.glassRefl === undefined ? 1 : D.glassRefl, mix: D.snow.mix, glitter: D.snow.glitter, exposure: D.exposure, bloom: D.bloom });
  return { info, parts };
}

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const exe = process.env.CHROME;
  const browser = await chromium.launch({ headless: true, executablePath: exe, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] });
  const page = await browser.newPage({ viewport: { width: 400, height: 800 } });
  page.on('pageerror', e => console.log('page:', e.message)); page.on('console', m => m.type() === 'error' && console.log(m.text()));
  const html = path.join(require('os').tmpdir(), 'globe-bake.html'); fs.writeFileSync(html, page0);
  await page.goto('file://' + html + '?q=phone&paused=1&scene=village');
  await page.waitForFunction(() => window.__globe && (window.__globe.G.ready || window.__globe.G.failed), null, { timeout: 60000 });
  const failed = await page.evaluate(() => window.__globe.G.failed); if (failed) throw new Error(failed);
  const write = (id, { info, parts }) => {
    const blobs = []; let at = 0; info.parts = {};
    for (const [name, p] of Object.entries(parts)) { const raw = Buffer.from(p.data, 'base64'), z = zlib.deflateRawSync(raw, { level: 9 }); blobs.push(z); info.parts[name] = { at, length: z.length, bytes: raw.length, w: p.w || 0, h: p.h || 0, scale: p.scale || 1 }; at += z.length; console.log(' ', id, name, p.w || '', p.h || '', (z.length / 1024).toFixed(0) + ' KB'); }
    const json = Buffer.from(JSON.stringify(info)), head = Buffer.alloc(4); head.writeUInt32LE(json.length); fs.writeFileSync(path.join(out, id + '.globe'), Buffer.concat([head, json, ...blobs]));
  };
  for (let i = 0; i < 4; i++) { const d = await page.evaluate(bakeDesign, i); write(d.info.id, d); }
  write('theatre', await page.evaluate(() => {
    const G = window.__globe.G, t = G.theatreLayers(), parts = {}, info = { layers: [], lights: t.lights };
    const b64 = u => { let s = ''; for (let i = 0; i < u.length; i += 32768) s += String.fromCharCode.apply(null, u.subarray(i, i + 32768)); return btoa(s); };
    for (const L of t.layers) { info.layers.push({ name: L.name, z: L.z, rect: [L.x0, L.y0, L.w, L.h], thick: L.thick, tops: L.tops });
      for (const [k, cv] of [['', L.color], ['Glow', L.glow]]) { const d = cv.getContext('2d').getImageData(0, 0, cv.width, cv.height).data, o = new Uint8Array(d.length); /* premultiplied */
        for (let i = 0; i < d.length; i += 4) { const a = d[i + 3] / 255; for (let c = 0; c < 3; c++) o[i + c] = Math.round(d[i + c] * a); o[i + 3] = d[i + 3]; }
        parts[L.name + k] = { data: b64(o), w: cv.width, h: cv.height }; } }
    return { info, parts };
  }));
  await browser.close();
})();
