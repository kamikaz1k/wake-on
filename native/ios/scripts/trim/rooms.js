#!/usr/bin/env node
/* Packs the rooms room.js rendered into Resources/Globes/plates.globe, the same kind of file as
   the globes: for each style its two plates (the far wall; the middle of the room, with how much
   of it there is) and the list of small lamps the app draws as discs.
     node rooms.js <folder with r inside>            packs
     node rooms.js <folder> --preview <style> <page> a picture of what the app will draw, to judge by
   Plates hold the square root of the light, over `scale`, as JPEG: they're far out of focus, so
   small. */
'use strict';
const fs = require('fs'), path = require('path'), zlib = require('zlib'), { execFileSync } = require('child_process');
const renders = process.argv[2], ffmpeg = process.env.FFMPEG || '/opt/homebrew/bin/ffmpeg';
const run = args => execFileSync(ffmpeg, ['-v', 'error', '-y', ...args], { maxBuffer: 1 << 30 });
/* ffmpeg reading `data` from a file: a pipe cuts large raw pictures short. */
const fed = (data, before, after) => { const tmp = path.join(renders, 'rooms.tmp'); fs.writeFileSync(tmp, data); try { return run([...before, '-i', tmp, ...after]); } finally { fs.unlinkSync(tmp); } };
const STYLES = ['ormolu', 'hearth', 'palace', 'delft'];
/* How the room is exposed beside the globe, and how bright a fairy light's disc is (in the
   globe's units, for a disc 0.03 screen widths in radius). */
const LOOK = { ormolu: { expose: 1.0, lamp: 0.45 }, hearth: { expose: 1.0, lamp: 0.45 }, palace: { expose: 1.0, lamp: 0.45 }, delft: { expose: 0.8, lamp: 0.9 } };

/* A render as light: red, green, blue, cover, a float each. */
function exr(file) {
  const probe = execFileSync(ffmpeg.replace(/ffmpeg$/, 'ffprobe'), ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file]).toString().trim().split(',').map(Number);
  const [w, h] = probe, raw = run(['-i', file, '-f', 'rawvideo', '-pix_fmt', 'gbrapf32le', '-']), f = new Float32Array(raw.buffer, raw.byteOffset, w * h * 4), n = w * h, out = new Float32Array(n * 4);
  for (let i = 0; i < n; i++) { out[i * 4] = f[2 * n + i]; out[i * 4 + 1] = f[i]; out[i * 4 + 2] = f[n + i]; out[i * 4 + 3] = f[3 * n + i]; }
  return { w, h, data: out };
}
function room(style) {
  const info = JSON.parse(fs.readFileSync(path.join(__dirname, `room-${style}.json`), 'utf8'));
  const r = f => path.join(renders, 'r', `room-${style}-${f}.exr`);
  return { info, wall: exr(r('wall')), mid: exr(r('mid')), look: LOOK[style] };
}
/* The part of a plate the camera's walk can show, with a margin: a layer `depth` away passes
   slower the further it is. Returns the tangents it spans. */
function span(info, depth) {
  const { lens, plate } = info, walk = 13 * 1.15 * lens.width, half = 0.62 * lens.width / lens.focus;
  return [Math.max(-plate.x, (0 - plate.at) / depth - half), Math.min(plate.x, (walk - plate.at) / depth + half)];
}

// MARK: As the app draws it (GlobeShaders.metal, `globeRoom` and `globeLamp`), to judge by
const aces = x => Math.min(1, Math.max(0, x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14)));
function preview(style, page, file, W = 660, tall = 2.17) {
  const { info, wall, mid, look } = room(style), { lens, plate } = info, H = Math.round(W * tall), img = new Float32Array(W * H * 3);
  const k = lens.width / lens.focus, horizon = 0.52, camX = page * 1.15 * lens.width;
  const sample = (p, tx, ty) => {
    const u = (tx + plate.x) / (2 * plate.x) * p.w - 0.5, v = (plate.top - ty) / (plate.top - plate.bottom) * p.h - 0.5;
    const x0 = Math.min(Math.max(Math.floor(u), 0), p.w - 2), y0 = Math.min(Math.max(Math.floor(v), 0), p.h - 2), fx = Math.min(Math.max(u - x0, 0), 1), fy = Math.min(Math.max(v - y0, 0), 1), o = [0, 0, 0, 0];
    for (let c = 0; c < 4; c++) { const a = p.data[(y0 * p.w + x0) * 4 + c], b = p.data[(y0 * p.w + x0 + 1) * 4 + c], d = p.data[((y0 + 1) * p.w + x0) * 4 + c], e = p.data[((y0 + 1) * p.w + x0 + 1) * 4 + c]; o[c] = (a * (1 - fx) + b * fx) * (1 - fy) + (d * (1 - fx) + e * fx) * fy; }
    return o;
  };
  const lamps = layer => {
    for (const l of info.lights) {
      if (l.layer !== layer) continue;
      const Y = l.p[1], ground = layer ? plate.mid : plate.wall, tx = (l.p[0] - plate.at) / Y + (plate.at - camX) / ground, ty = (l.p[2] - lens.eye) / Y;
      const cx = tx / k, cy = ty / k + horizon, rho = lens.aperture * (1 - lens.focus / Y), gain = look.lamp * l.w * (0.03 / rho) * (0.03 / rho);
      if (Math.abs(cx) > 0.6 || Math.abs(cy) > tall / 2 + 0.1) continue;
      const seed = Math.abs(Math.sin(l.p[0] * 12.9898 + l.p[2] * 78.233) * 43758.5453) % 1, field = Math.hypot(cx, cy), shift = 0.55 * field, biteA = seed * 6.2832;
      const px = (cx + 0.5) * W, py = (tall / 2 - cy) * W, R = rho * W;
      for (let y = Math.max(0, Math.floor(py - R - 2)); y <= Math.min(H - 1, Math.ceil(py + R + 2)); y++) for (let x = Math.max(0, Math.floor(px - R - 2)); x <= Math.min(W - 1, Math.ceil(px + R + 2)); x++) {
        const qx = (x + 0.5 - px) / R, qy = -(y + 0.5 - py) / R, q = Math.hypot(qx, qy), soft = Math.max(1.5 / R, 0.05);
        let a = 1 - smooth(1 - soft, 1, q);
        // The lens's own barrel cuts the disc to a lemon away from the middle of the picture.
        if (field > 1e-3) { const ex = qx + cx / field * shift, ey = qy + cy / field * shift; a *= 1 - smooth(1.22 - soft, 1.22, Math.hypot(ex, ey)); }
        // A bough or a frame in front of it: a straight bite, soft, as that's out of focus too.
        if (l.cut > 0) a *= smooth(-0.10, 0.10, qx * Math.cos(biteA) + qy * Math.sin(biteA) + 1 - 2 * l.cut);
        if (a <= 0) continue;
        const rim = smooth(0.80, 0.97, q), prof = 0.80 + 0.12 * smooth(0.3, 1, q) + 0.22 * rim;
        const i = (y * W + x) * 3;
        img[i] += gain * a * prof * l.c[0] * (1 - 0.06 * rim); img[i + 1] += gain * a * prof * l.c[1] * (1 + 0.03 * rim); img[i + 2] += gain * a * prof * l.c[2] * (1 - 0.04 * rim);
      }
    }
  };
  const smooth = (a, b, x) => { const t = Math.min(1, Math.max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t); };
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const sx = (x + 0.5) / W - 0.5, sy = tall / 2 - (y + 0.5) / W, tx = sx * k, ty = (sy - horizon) * k, c = sample(wall, tx - (plate.at - camX) / plate.wall, ty);
    for (let j = 0; j < 3; j++) img[(y * W + x) * 3 + j] = c[j] * look.expose;
  }
  lamps(0);
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const sx = (x + 0.5) / W - 0.5, sy = tall / 2 - (y + 0.5) / W, tx = sx * k, ty = (sy - horizon) * k, c = sample(mid, tx - (plate.at - camX) / plate.mid, ty);
    for (let j = 0; j < 3; j++) img[(y * W + x) * 3 + j] = img[(y * W + x) * 3 + j] * (1 - Math.min(c[3], 1)) + c[j] * look.expose;
  }
  lamps(1);
  const rgb = Buffer.alloc(W * H * 3);
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const i = (y * W + x) * 3, sy = tall / 2 - (y + 0.5) / W, table = sy < -0.15 ? 0.25 : 1; let c = [img[i], img[i + 1], img[i + 2]];
    // As `globeFinal`: half the curve on brightness alone, so warm lights go to cream.
    const l = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2], la = aces(l), b = c.map(v => v * la / Math.max(l, 1e-5)), t = Math.min(1, Math.max(0, (la - 0.55) * 1.6));
    c = c.map((v, j) => 0.55 * aces(v) + 0.45 * Math.min(1, Math.max(0, b[j] * (1 - t) + la * t)));
    for (let j = 0; j < 3; j++) { const v = c[j] * table; rgb[i + j] = Math.round(255 * (v <= 0.0031308 ? 12.92 * v : 1.055 * Math.pow(v, 1 / 2.4) - 0.055)); }
  }
  fed(rgb, ['-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', `${W}x${H}`], [file]);
}

// MARK: Packing
function jpeg(rgb, w, h, q, gray) {
  return fed(rgb, ['-f', 'rawvideo', '-pix_fmt', gray ? 'gray' : 'rgb24', '-s', `${w}x${h}`], ['-q:v', String(q), '-pix_fmt', gray ? 'gray' : 'yuvj444p', '-f', 'mjpeg', '-']);
}
function pack() {
  const parts = {}, chunks = [], rooms = {}; let at = 0;
  const put = (name, data, w, h) => { const z = zlib.deflateRawSync(data, { level: 9 }); parts[name] = { at, length: z.length, bytes: data.length, w, h, scale: 1 }; chunks.push(z); at += z.length; };
  for (const style of STYLES) {
    const { info, wall, mid, look } = room(style), { plate } = info, spans = {};
    for (const [name, p, depth] of [['Wall', wall, plate.wall], ['Mid', mid, plate.mid]]) {
      const [t0, t1] = span(info, depth), x0 = Math.floor((t0 + plate.x) / (2 * plate.x) * p.w), x1 = Math.ceil((t1 + plate.x) / (2 * plate.x) * p.w), w = x1 - x0;
      let top = 0; for (let i = 0; i < p.w * p.h; i++) for (let c = 0; c < 3; c++) top = Math.max(top, p.data[i * 4 + c]);
      // Stored as cube roots of at most 4: a dark wall keeps enough steps in eight bits, and what's brighter is white on screen anyway.
      const scale = Math.min(top, 4) * look.expose, rgb = Buffer.alloc(w * p.h * 3), alpha = Buffer.alloc(w * p.h);
      for (let y = 0; y < p.h; y++) for (let x = 0; x < w; x++) { const i = (y * p.w + x0 + x) * 4, o = y * w + x;
        for (let c = 0; c < 3; c++) rgb[o * 3 + c] = Math.round(255 * Math.cbrt(Math.min(1, Math.max(0, p.data[i + c] * look.expose / scale))));
        alpha[o] = Math.round(255 * Math.min(1, Math.max(0, p.data[i + 3]))); }
      put(style + name, jpeg(rgb, w, p.h, 1), w, p.h);
      if (name === 'Mid') put(style + 'MidAlpha', jpeg(alpha, w, p.h, 2, true), w, p.h);
      spans[name] = { from: -plate.x + 2 * plate.x * x0 / p.w, to: -plate.x + 2 * plate.x * x1 / p.w, scale };
    }
    // A bite out of a disc is a rare thing: straight-edged ones on every other lamp read as cut paper.
    // Eight numbers a lamp: where, which plate's depth it goes by; colour times power, how much is cut off.
    const lamps = []; for (const l of info.lights) if (l.w > 0) lamps.push(l.p[0], l.p[1], l.p[2], l.layer ? plate.mid : plate.wall, ...l.c.map(v => +(v * l.w * look.lamp).toFixed(3)), (lamps.length / 8) % 9 === 0 ? Math.min(l.cut, 0.3) : 0);
    rooms[style] = { at: plate.at, top: plate.top, bottom: plate.bottom, eye: info.lens.eye, focus: info.lens.focus, width: info.lens.width, aperture: info.lens.aperture,
                     wall: Object.assign({ depth: plate.wall }, spans.Wall), mid: Object.assign({ depth: plate.mid }, spans.Mid), lamps };
  }
  const json = Buffer.from(JSON.stringify({ parts, rooms })), head = Buffer.alloc(4), out = path.join(__dirname, '../../Resources/Globes/plates.globe');
  head.writeUInt32LE(json.length); fs.writeFileSync(out, Buffer.concat([head, json, ...chunks]));
  console.log(out, (fs.statSync(out).size / 1e6).toFixed(2), 'MB');
  for (const [k, v] of Object.entries(parts)) console.log(' ', k, v.w + 'x' + v.h, (v.length / 1e3).toFixed(0), 'kB');
}

if (process.argv[3] === '--preview') preview(process.argv[4], +process.argv[5], process.argv[6], +(process.argv[7] || 660)); else pack();
