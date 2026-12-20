#!/usr/bin/env node
/* Packs the storybook's trim into Resources/Globes/trim.globe, the same kind of file as the
   globes (UInt32 length of the JSON, the JSON, raw-deflated parts): the garland and the tree's
   page as Blender drew them (garland.js, tree.js), the five ornaments (ornaments.js), the crystals
   (crystal.js) and the rooms' light. And theatre.globe: what stands inside every globe (theatre.js).
     node pack.js <folder of renders, with g, t, o and i inside>
   Photographs go in as JPEG, deflated like the rest so one reader does. */
'use strict';
const fs = require('fs'), path = require('path'), zlib = require('zlib'), { execFileSync } = require('child_process');
const C = require('./crystal.js');
const renders = process.argv[2], ffmpeg = process.env.FFMPEG || '/opt/homebrew/bin/ffmpeg';
const out = path.join(__dirname, '../../Resources/Globes/trim.globe');
const run = args => execFileSync(ffmpeg, ['-v', 'error', '-y', ...args], { maxBuffer: 1 << 30 });
/* A PNG as bytes, `channels` each, scaled to `w` wide. */
function pixels(file, w, channels = 4) {
  const probe = execFileSync(ffmpeg.replace(/ffmpeg$/, 'ffprobe'), ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file]).toString().trim().split(',').map(Number);
  const h = Math.round(probe[1] * w / probe[0]);
  return { w, h, data: run(['-i', file, '-vf', `scale=${w}:${h}:flags=lanczos`, '-f', 'rawvideo', '-pix_fmt', channels === 4 ? 'rgba' : 'rgb24', '-']) };
}
function jpeg(rgb, w, h, q) {
  const tmp = path.join(renders, 'pack.rgb'); fs.writeFileSync(tmp, rgb);
  const data = run(['-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', `${w}x${h}`, '-i', tmp, '-q:v', String(q), '-pix_fmt', 'yuvj444p', '-f', 'mjpeg', '-']); fs.unlinkSync(tmp); return data;
}
/* Light spreads a little in a lens: a soft copy added to itself. */
function bloom(v, w, h, radius, amount, wrap) {
  // `wrap`: the picture repeats sideways, and so must its glow.
  if (wrap) { const wide = new Float32Array((w + 2 * w) * h); for (let y = 0; y < h; y++) for (let x = 0; x < 3 * w; x++) wide[y * 3 * w + x] = v[y * w + x % w];
    const all = bloom(wide, 3 * w, h, radius, amount, false); return v.map((_, i) => all[Math.floor(i / w) * 3 * w + w + i % w]); }
  const a = Float32Array.from(v), b = new Float32Array(a.length);
  for (let pass = 0; pass < 3; pass++) {
    for (let y = 0; y < h; y++) { let s = 0; for (let x = -radius; x < w; x++) { if (x + radius < w) s += a[y * w + x + radius]; if (x - radius - 1 >= 0) s -= a[y * w + x - radius - 1]; if (x >= 0) b[y * w + x] = s / (2 * radius + 1); } }
    for (let x = 0; x < w; x++) { let s = 0; for (let y = -radius; y < h; y++) { if (y + radius < h) s += b[(y + radius) * w + x]; if (y - radius - 1 >= 0) s -= b[(y - radius - 1) * w + x]; if (y >= 0) a[y * w + x] = s / (2 * radius + 1); } }
  }
  return v.map((x, i) => x + amount * a[i]);
}
/* Three renders, each of every third bulb alone, as the red, green and blue of one picture. */
function lights(files, w, gain, glow, wrap) {
  let h = 0; const planes = files.map(f => { const p = pixels(f, w, 3); h = p.h; const v = new Float32Array(w * h); for (let i = 0; i < w * h; i++) v[i] = gain * (0.35 * p.data[i * 3] + 0.5 * p.data[i * 3 + 1] + 0.15 * p.data[i * 3 + 2]) / 255; return bloom(v, w, h, glow, 0.75, wrap); });
  const rgb = Buffer.alloc(w * h * 3);
  for (let i = 0; i < w * h; i++) for (let c = 0; c < 3; c++) rgb[i * 3 + c] = Math.round(255 * Math.min(1, planes[c % planes.length][i]));
  return { w, h, data: jpeg(rgb, w, h, 4) };
}

const parts = {}, chunks = []; let at = 0;
function put(name, data, w, h) { const z = zlib.deflateRawSync(data, { level: 9 }); parts[name] = { at, length: z.length, bytes: data.length, w, h, scale: 1 }; chunks.push(z); at += z.length; }
const r = f => path.join(renders, f);

/* Out of focus: every point spread evenly over a disc `radius` pixels across its half, as a lens
   does, in light and not in stored colours, so a lamp opens into a disc. `data`: `n` bytes a
   pixel, colours already times their cover; it repeats sideways. */
function lens(data, w, h, n, radius) {
  const light = new Float32Array(w * h * n), out = new Float32Array(w * h * n), at = [];
  for (let i = 0; i < w * h; i++) for (let c = 0; c < n; c++) light[i * n + c] = n === 4 && c === 3 ? data[i * 4 + 3] / 255 : Math.pow(data[i * n + c] / 255, 2.2);
  for (let dy = -Math.ceil(radius); dy <= Math.ceil(radius); dy++) for (let dx = -Math.ceil(radius); dx <= Math.ceil(radius); dx++) { const k = Math.min(1, Math.max(0, radius + 0.5 - Math.hypot(dx, dy))); if (k > 0) at.push([dx, dy, k]); }
  const sum = at.reduce((s, a) => s + a[2], 0);
  for (const [dx, dy, k] of at) for (let y = Math.max(0, -dy); y < Math.min(h, h - dy); y++) for (let x = 0; x < w; x++) {
    const from = ((y + dy) * w + (x + dx + w) % w) * n, to = (y * w + x) * n; for (let c = 0; c < n; c++) out[to + c] += light[from + c] * k / sum; }
  return Buffer.from(out.map((v, i) => Math.round(255 * (n === 4 && i % 4 === 3 ? v : Math.pow(v, 1 / 2.2)))));
}
// The garland: colour over black, and how much of it there is; the light that catches its edge
// from behind; its lamps. And all of it again out of focus, for the strand that hangs further off.
{ const g = pixels(r('g/garland-base.png'), 2048), rgb = Buffer.alloc(g.w * g.h * 3), alpha = Buffer.alloc(g.w * g.h);
  for (let i = 0; i < g.w * g.h; i++) { const a = g.data[i * 4 + 3]; alpha[i] = a; for (let c = 0; c < 3; c++) rgb[i * 3 + c] = Math.round(g.data[i * 4 + c] * a / 255); }
  put('garland', jpeg(rgb, g.w, g.h, 3), g.w, g.h); put('garlandAlpha', alpha, g.w, g.h);
  const rim = pixels(r('g/garland-rim.png'), 2048), edge = Buffer.alloc(g.w * g.h * 3);
  for (let i = 0; i < g.w * g.h; i++) for (let c = 0; c < 3; c++) edge[i * 3 + c] = Math.round(rim.data[i * 4 + c] * rim.data[i * 4 + 3] / 255);
  put('garlandRim', jpeg(edge, g.w, g.h, 4), g.w, g.h);
  const l = lights(['a', 'b', 'c'].map(k => r(`g/garland-light-${k}.png`)), 1024, 1.25, 6, true); put('garlandLights', l.data, l.w, l.h);
  // Half the size will do. As far out of focus as StoryStage hangs it (`far`): the disc's radius
  // in screen widths, on a picture that is 1.15 of them wide at the garland and 1 / far of that there.
  const FAR = 1.30, APERTURE = 0.045, W = 1024, radius = APERTURE * (FAR - 1) / FAR * W * FAR / 1.15;
  const small = pixels(r('g/garland-base.png'), W), both = Buffer.alloc(W * small.h * 4), rimSmall = pixels(r('g/garland-rim.png'), W);
  // With the light from behind already in it, in a plain warm white: it's nearer the room.
  for (let i = 0; i < W * small.h; i++) { const a = small.data[i * 4 + 3]; both[i * 4 + 3] = a; for (let c = 0; c < 3; c++) both[i * 4 + c] = Math.min(255, Math.round(small.data[i * 4 + c] * a / 255 * 0.8 + 0.5 * rimSmall.data[i * 4 + c] * rimSmall.data[i * 4 + 3] / 255)); }
  const soft = lens(both, W, small.h, 4, radius), farRGB = Buffer.alloc(W * small.h * 3), farAlpha = Buffer.alloc(W * small.h);
  for (let i = 0; i < W * small.h; i++) { farAlpha[i] = soft[i * 4 + 3]; for (let c = 0; c < 3; c++) farRGB[i * 3 + c] = soft[i * 4 + c]; }
  put('garlandFar', jpeg(farRGB, W, small.h, 3), W, small.h); put('garlandFarAlpha', farAlpha, W, small.h);
  const tmp = path.join(renders, 'pack.jpg'); fs.writeFileSync(tmp, l.data);
  const lit = run(['-i', tmp, '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-']), litSoft = lens(lit, l.w, l.h, 3, radius);
  fs.unlinkSync(tmp); put('garlandFarLights', jpeg(litSoft, l.w, l.h, 3), l.w, l.h);
  console.log('StoryStage: the far strand', FAR, 'its discs', radius.toFixed(1), 'px'); }
// The tree's page.
{ const t = pixels(r('t/tree-base.png'), 1440, 3); put('scene', jpeg(t.data, t.w, t.h, 3), t.w, t.h);
  const l = lights(['a', 'b', 'c'].map(k => r(`t/tree-light-${k}.png`)), 720, 1.3, 5); put('sceneLights', l.data, l.w, l.h);
  const s = lights([r('t/tree-star.png')], 720, 0.55, 9); put('sceneStar', s.data, s.w, s.h); }

// The five ornaments a photo hangs in (ornaments.js), one under another. Across: with gold metal,
// with silver (colour over black, and how much of it there is, as the garland), and a third tile
// that holds, in red, the light that falls on the print (the pale print less the black one, so
// that 0.8 is a print as bright as the photo, up to 1.25), and for the cut crystal, in green and
// blue, which way each facet faces.
{ const TW = 528, TH = 672, names = ['glass', 'crystal', 'medallion', 'jewelled', 'silvered'], w = TW * 3, h = TH * names.length, rgb = Buffer.alloc(w * h * 3), alpha = Buffer.alloc(w * h);
  const unSRGB = v => { v /= 255; return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); };
  names.forEach((name, row) => {
    const gold = pixels(r(`o/${name}-gold.png`), TW), silver = pixels(r(`o/${name}-silver.png`), TW), white = pixels(r(`o/${name}-white.png`), TW);
    const normal = name === 'crystal' ? pixels(r('o/crystal-normal.png'), TW) : null, light = new Float32Array(TW * TH), lit = [];
    for (let i = 0; i < TW * TH; i++) { let d = 0; for (let c = 0; c < 3; c++) d += white.data[i * 4 + c] * white.data[i * 4 + 3] - gold.data[i * 4 + c] * gold.data[i * 4 + 3]; light[i] = Math.max(d / (3 * 255 * 255), 0); if (light[i] > 0.15) lit.push(light[i]); }
    lit.sort((a, b) => a - b); const gain = 0.8 / (lit[Math.floor(lit.length * 0.7)] || 1);
    for (let y = 0; y < TH; y++) for (let x = 0; x < TW; x++) {
      const i = y * TW + x, at = k => (row * TH + y) * w + k * TW + x;
      // From the ball's middle, in radii, y up.
      const qx = (x + 0.5) / TW * 2.2 - 1.1, qy = 1.7 - (y + 0.5) / TH * 2.8, facet = normal && normal.data[i * 4 + 3] > 128 && qy < 0.875 && Math.hypot(qx, qy) < 1.02;
      [gold, silver].forEach((g, k) => { let a = g.data[i * 4 + 3];
        // Cut crystal is never quite clear: it's thick.
        const body = facet ? Math.max(a, 150) : a;
        alpha[at(k)] = body; for (let c = 0; c < 3; c++) rgb[at(k) * 3 + c] = Math.round(g.data[i * 4 + c] * a / 255); });
      alpha[at(2)] = 255; rgb[at(2) * 3] = Math.round(255 * Math.min(light[i] * gain, 1.25) / 1.25);
      if (facet) { rgb[at(2) * 3 + 1] = Math.round(255 * unSRGB(normal.data[i * 4])); rgb[at(2) * 3 + 2] = Math.round(255 * unSRGB(normal.data[i * 4 + 2])); }
    }
    console.log(' ', name, 'print gain', gain.toFixed(2));
  });
  put('ornament', jpeg(rgb, w, h, 3), w, h); put('ornamentAlpha', alpha, w, h);
  console.log('StoryStage: eye', fs.readFileSync(path.join(__dirname, 'ornaments.json'), 'utf8')); }

// The crystals: for each snowflake and the tree's star, a tile of facets (normal x, y, edge,
// cover) and beside it a tile of where light comes from (direction x, y, z and how much).
const AW = 1024, AH = 768, atlas = Buffer.alloc(AW * AH * 4), tiles = {};
function tile(name, m, x0, y0) {
  const n = m.size; tiles[name] = [x0, y0, n];
  for (let j = 0; j < n; j++) for (let i = 0; i < n; i++) {
    const k = j * n + i, a = ((y0 + j) * AW + x0 + i) * 4, b = ((y0 + j) * AW + x0 + n + i) * 4, byte = v => Math.round(255 * Math.min(1, Math.max(0, v)));
    atlas[a] = byte(m.n[k * 2] * 0.5 + 0.5); atlas[a + 1] = byte(m.n[k * 2 + 1] * 0.5 + 0.5); atlas[a + 2] = byte(m.edge[k]); atlas[a + 3] = byte(m.alpha[k]);
    for (let c = 0; c < 3; c++) atlas[b + c] = byte(m.dir[k * 3 + c] * 0.5 + 0.5);
    atlas[b + 3] = byte(m.weight[k]);
  }
}
C.FLAKES.forEach((_, i) => tile('flake' + i, C.flake(i, 256), (i % 2) * 512, Math.floor(i / 2) * 256));
put('crystal', atlas, AW, AH);
// Every room's light, one under the other.
{ const names = Object.keys(C.ROOMS), all = Buffer.concat(names.map(s => Buffer.from(C.roomBytes(C.room(s))))); put('rooms', all, 256, 128 * names.length); }

const tree = JSON.parse(fs.readFileSync(path.join(__dirname, 'tree.json'), 'utf8'));
const json = Buffer.from(JSON.stringify({ parts, tiles, rooms: Object.keys(C.ROOMS), tree })), head = Buffer.alloc(4);
head.writeUInt32LE(json.length);
fs.writeFileSync(out, Buffer.concat([head, json, ...chunks]));
console.log(out, (fs.statSync(out).size / 1e6).toFixed(2), 'MB');
for (const [k, v] of Object.entries(parts)) console.log(' ', k, v.w + 'x' + v.h, (v.length / 1e3).toFixed(0), 'kB');
console.log('StoryStage: star', tree.star.map(v => v.toFixed(3)).join(', '), '\nhooks', JSON.stringify(tree.hooks));

// What stands inside every globe (theatre.js), in the file GlobeInside.Trees reads: each layer's
// colour and its glow, 768 square, and where its top is, for snow to lie on.
{ const info = JSON.parse(fs.readFileSync(path.join(__dirname, 'theatre.json'), 'utf8')), N = 768, list = {}, blobs = []; let to = 0;
  const add = (name, data) => { const z = zlib.deflateRawSync(data, { level: 9 }); list[name] = { at: to, length: z.length, bytes: data.length, w: N, h: N, scale: 1 }; blobs.push(z); to += z.length; };
  const square = file => run(['-i', file, '-vf', `scale=${N}:${N}:flags=lanczos`, '-f', 'rawvideo', '-pix_fmt', 'rgba', '-']);
  for (const L of info.layers) {
    const c = square(r(`i/${L.name}.png`)), g = square(r(`i/${L.name}-glow.png`)), color = Buffer.alloc(N * N * 4), glow = Buffer.alloc(N * N * 4);
    for (let i = 0; i < N * N; i++) { const a = c[i * 4 + 3], b = Math.min(g[i * 4 + 3], a);
      for (let k = 0; k < 3; k++) { color[i * 4 + k] = Math.round(c[i * 4 + k] * a / 255); glow[i * 4 + k] = Math.round(g[i * 4 + k] * b / 255); } color[i * 4 + 3] = a; glow[i * 4 + 3] = b; }
    // Snow comes to rest on a layer's top edge where that is level. A fir's edge is level only
    // by chance, at a bough's tip, and a heap there hangs in the air; the star wants none. So
    // only the lamp's cap holds it.
    L.tops = L.name !== 'lamp' ? new Array(256).fill(-9) : Array.from({ length: 256 }, (_, k) => { const u = ((k + 0.5) / 128 - 1 - L.rect[0]) / L.rect[2]; if (u < 0 || u >= 1) return -9; const x = Math.floor(u * N);
      for (let y = 0; y < N; y++) if (color[(y * N + x) * 4 + 3] > 128) return +(L.rect[1] + L.rect[3] * (1 - y / N)).toFixed(4); return -9; });
    add(L.name, color); add(L.name + 'Glow', glow);
  }
  const json = Buffer.from(JSON.stringify({ layers: info.layers, lights: info.lights, parts: list })), head = Buffer.alloc(4), file = path.join(__dirname, '../../Resources/Globes/theatre.globe');
  head.writeUInt32LE(json.length); fs.writeFileSync(file, Buffer.concat([head, json, ...blobs]));
  console.log(file, (fs.statSync(file).size / 1e6).toFixed(2), 'MB'); }
