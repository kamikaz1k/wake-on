#!/usr/bin/env node
/* Packs the storybook's trim into Resources/Globes/trim.globe, the same kind of file as the
   globes (UInt32 length of the JSON, the JSON, raw-deflated parts): the garland and the tree's
   page as Blender drew them (garland.js, tree.js), the crystals (crystal.js) and the rooms' light.
     node pack.js <folder of renders>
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
function bloom(v, w, h, radius, amount) {
  const a = Float32Array.from(v), b = new Float32Array(a.length);
  for (let pass = 0; pass < 3; pass++) {
    for (let y = 0; y < h; y++) { let s = 0; for (let x = -radius; x < w; x++) { if (x + radius < w) s += a[y * w + x + radius]; if (x - radius - 1 >= 0) s -= a[y * w + x - radius - 1]; if (x >= 0) b[y * w + x] = s / (2 * radius + 1); } }
    for (let x = 0; x < w; x++) { let s = 0; for (let y = -radius; y < h; y++) { if (y + radius < h) s += b[(y + radius) * w + x]; if (y - radius - 1 >= 0) s -= b[(y - radius - 1) * w + x]; if (y >= 0) a[y * w + x] = s / (2 * radius + 1); } }
  }
  return v.map((x, i) => x + amount * a[i]);
}
/* Three renders, each of every third bulb alone, as the red, green and blue of one picture. */
function lights(files, w, gain, glow) {
  let h = 0; const planes = files.map(f => { const p = pixels(f, w, 3); h = p.h; const v = new Float32Array(w * h); for (let i = 0; i < w * h; i++) v[i] = gain * (0.35 * p.data[i * 3] + 0.5 * p.data[i * 3 + 1] + 0.15 * p.data[i * 3 + 2]) / 255; return bloom(v, w, h, glow, 0.75); });
  const rgb = Buffer.alloc(w * h * 3);
  for (let i = 0; i < w * h; i++) for (let c = 0; c < 3; c++) rgb[i * 3 + c] = Math.round(255 * Math.min(1, planes[c % planes.length][i]));
  return { w, h, data: jpeg(rgb, w, h, 4) };
}

const parts = {}, chunks = []; let at = 0;
function put(name, data, w, h) { const z = zlib.deflateRawSync(data, { level: 9 }); parts[name] = { at, length: z.length, bytes: data.length, w, h, scale: 1 }; chunks.push(z); at += z.length; }
const r = f => path.join(renders, f);

// The garland: colour over black, and how much of it there is.
{ const g = pixels(r('g/garland-base.png'), 2048), rgb = Buffer.alloc(g.w * g.h * 3), alpha = Buffer.alloc(g.w * g.h);
  for (let i = 0; i < g.w * g.h; i++) { const a = g.data[i * 4 + 3]; alpha[i] = a; for (let c = 0; c < 3; c++) rgb[i * 3 + c] = Math.round(g.data[i * 4 + c] * a / 255); }
  put('garland', jpeg(rgb, g.w, g.h, 3), g.w, g.h); put('garlandAlpha', alpha, g.w, g.h);
  const l = lights(['a', 'b', 'c'].map(k => r(`g/garland-light-${k}.png`)), 1024, 1.25, 6); put('garlandLights', l.data, l.w, l.h); }
// The tree's page.
{ const t = pixels(r('t/tree-base.png'), 1440, 3); put('scene', jpeg(t.data, t.w, t.h, 3), t.w, t.h);
  const l = lights(['a', 'b', 'c'].map(k => r(`t/tree-light-${k}.png`)), 720, 1.3, 5); put('sceneLights', l.data, l.w, l.h);
  const s = lights([r('t/tree-star.png')], 720, 1.0, 6); put('sceneStar', s.data, s.w, s.h); }

// The crystals: for the ball and each snowflake, a tile of facets (normal x, y, edge, cover) and a
// tile of where light comes from (direction x, y, z and how much; grey with the photo's share
// where it comes from the photo). The ball also says where on the photo, for red and for blue.
const AW = 2048, AH = 512, atlas = Buffer.alloc(AW * AH * 4), tiles = {};
function tile(name, m, x0, y0) {
  const n = m.size; tiles[name] = [x0, y0, n];
  for (let j = 0; j < n; j++) for (let i = 0; i < n; i++) {
    const k = j * n + i, a = ((y0 + j) * AW + x0 + i) * 4, b = ((y0 + j) * AW + x0 + n + i) * 4, byte = v => Math.round(255 * Math.min(1, Math.max(0, v)));
    atlas[a] = byte(m.n[k * 2] * 0.5 + 0.5); atlas[a + 1] = byte(m.n[k * 2 + 1] * 0.5 + 0.5); atlas[a + 2] = byte(m.edge[k]); atlas[a + 3] = byte(m.alpha[k]);
    const photo = m.photo[k] > 0;
    for (let c = 0; c < 3; c++) atlas[b + c] = photo ? 128 : byte(m.dir[k * 3 + c] * 0.5 + 0.5);
    atlas[b + 3] = byte(photo ? m.photo[k] : m.weight[k]);
  }
}
const ball = C.ball(512); tile('ball', ball, 0, 0);
C.FLAKES.forEach((_, i) => tile('flake' + i, C.flake(i, 256), (i % 2) * 512 + 1024, Math.floor(i / 2) * 256));
put('crystal', atlas, AW, AH);
{ const uv = new Uint16Array(512 * 512 * 4), word = v => Math.round(65535 * Math.min(1, Math.max(0, v * 0.5 + 0.5)));
  for (let k = 0; k < 512 * 512; k++) { uv[k * 4] = word(ball.uvR[k * 2]); uv[k * 4 + 1] = word(-ball.uvR[k * 2 + 1]); uv[k * 4 + 2] = word(ball.uvB[k * 2]); uv[k * 4 + 3] = word(-ball.uvB[k * 2 + 1]); }
  put('crystalPhoto', Buffer.from(uv.buffer), 512, 512); }
// Every room's light, one under the other.
{ const names = Object.keys(C.ROOMS), all = Buffer.concat(names.map(s => Buffer.from(C.roomBytes(C.room(s))))); put('rooms', all, 256, 128 * names.length); }

const tree = JSON.parse(fs.readFileSync(path.join(__dirname, 'tree.json'), 'utf8'));
const json = Buffer.from(JSON.stringify({ parts, tiles, rooms: Object.keys(C.ROOMS), tree })), head = Buffer.alloc(4);
head.writeUInt32LE(json.length);
fs.writeFileSync(out, Buffer.concat([head, json, ...chunks]));
console.log(out, (fs.statSync(out).size / 1e6).toFixed(2), 'MB');
for (const [k, v] of Object.entries(parts)) console.log(' ', k, v.w + 'x' + v.h, (v.length / 1e3).toFixed(0), 'kB');
console.log('StoryStage: star', tree.star.map(v => v.toFixed(3)).join(', '), '\nhooks', JSON.stringify(tree.hooks));
