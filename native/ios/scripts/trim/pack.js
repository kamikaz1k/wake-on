#!/usr/bin/env node
/* Packs the storybook's trim into Resources/Globes/trim.globe, the same kind of file as the
   globes (UInt32 length of the JSON, the JSON, raw-deflated parts): the five ornaments
   (ornaments.js), the crystals (crystal.js) and the rooms' light, and then the garland and the
   tree's page of the looks that are chosen (looks.js). And theatre.globe: what stands inside every globe (theatre.js).
     node pack.js <folder of renders, with o and i inside>
   Photographs go in as JPEG, deflated like the rest so one reader does. */
'use strict';
const fs = require('fs'), path = require('path'), zlib = require('zlib'), { execFileSync } = require('child_process');
const C = require('./crystal.js');
const renders = process.argv[2], ffmpeg = process.env.FFMPEG || '/opt/homebrew/bin/ffmpeg';
const out = path.join(__dirname, '../../Resources/Globes/trim.globe');
const run = args => execFileSync(ffmpeg, ['-v', 'error', '-y', ...args], { maxBuffer: 1 << 30 });
const { pixels, jpeg, apply } = require('./looks.js')(renders);
const parts = {}, chunks = []; let at = 0;
function put(name, data, w, h) { const z = zlib.deflateRawSync(data, { level: 9 }); parts[name] = { at, length: z.length, bytes: data.length, w, h, scale: 1 }; chunks.push(z); at += z.length; }
const r = f => path.join(renders, f);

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

const json = Buffer.from(JSON.stringify({ parts, tiles, rooms: Object.keys(C.ROOMS) })), head = Buffer.alloc(4);
head.writeUInt32LE(json.length);
fs.writeFileSync(out, Buffer.concat([head, json, ...chunks]));
// The garland and the tree come from the looks that are chosen (looks.js).
apply(out);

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
