/* Draws the baked snowflakes and star as the shader will, to judge them without building the app:
     node preview.js <out.png> <style> [twist] */
'use strict';
const fs = require('fs'), { execFileSync } = require('child_process'), C = require('./crystal.js');
const [out, style = 'ormolu', twistArg] = process.argv.slice(2), twist = +(twistArg || 0);
const room = C.room(style);
function env(d) {
  const l = Math.hypot(d[0], d[1], d[2]) || 1, u = Math.atan2(d[0], -d[2]) / (2 * Math.PI) + 0.5, v = Math.acos(Math.max(-1, Math.min(1, d[1] / l))) / Math.PI;
  const x = u * room.w - 0.5, y = Math.min(room.h - 1, Math.max(0, v * room.h - 0.5)), x0 = Math.floor(x), y0 = Math.floor(y), fx = x - x0, fy = y - y0;
  const at = (i, j, q) => Math.pow(Math.min(room.data[(Math.min(room.h - 1, j) * room.w + ((i % room.w) + room.w) % room.w) * 3 + q] / C.ROOM_TOP, 1), 1 / 2.2);
  // As the phone will see it: stored values smoothed, then made light again.
  return [0, 1, 2].map(q => C.ROOM_TOP * Math.pow((at(x0, y0, q) * (1 - fx) + at(x0 + 1, y0, q) * fx) * (1 - fy) + (at(x0, y0 + 1, q) * (1 - fx) + at(x0 + 1, y0 + 1, q) * fx) * fy, 2.2));
}
const turnY = (d, a) => [d[0] * Math.cos(a) + d[2] * Math.sin(a), d[1], -d[0] * Math.sin(a) + d[2] * Math.cos(a)];
function shade(m, k, glassAlpha) {
  const a = m.alpha[k];
  if (a <= 0) return [0, 0, 0, 0];
  const nx = m.n[k * 2], ny = m.n[k * 2 + 1], nz = Math.sqrt(Math.max(0, 1 - nx * nx - ny * ny)), F = C.fresnel(nz);
  const x = (k % m.size + 0.5) / m.size * 2 - 1, y = 1 - (Math.floor(k / m.size) + 0.5) / m.size * 2, wide = 0.3;
  const refl = env(turnY([2 * nz * nx + wide * x, 2 * nz * ny + wide * y, 2 * nz * nz - 1], twist));
  const col = [0, 0, 0];
  let alpha = 1;
  for (let c = 0; c < 3; c++) {
    const sp = (c - 1) * 0.2, d = [0, 1, 2].map(q => m.dir[k * 3 + q] + sp * m.spread[k * 3 + q] + (q === 0 ? wide * x : q === 1 ? wide * y : 0));
    const inner = env(turnY(d, twist))[c] * m.weight[k]; alpha = glassAlpha;
    col[c] = Math.min(1, F * refl[c] + inner + m.edge[k] * 0.4 * C.ROOMS[style].window[c] * (0.4 + 0.6 * Math.max(0, -nx * 0.6 + ny * 0.7 + 0.3)));
  }
  // Clear where it isn't bright: what's behind shows through.
  const light = Math.max(...col), al = Math.max(alpha, Math.min(1, light));
  return [col[0] * a * (alpha < 1 ? Math.max(al, 0.0) : 1), col[1] * a * (alpha < 1 ? al : 1), col[2] * a * (alpha < 1 ? al : 1), a * al].map((x, i) => i < 3 ? x : x);
}
const items = C.FLAKES.map((_, i) => C.flake(i, 256)), W = 3 * 512, H = 2 * 512, img = new Uint8Array(W * H * 4), bg = C.ROOMS[style].mid;
function put(m, ox, oy, scale, glassAlpha) {
  for (let j = 0; j < m.size * scale; j++) for (let i = 0; i < m.size * scale; i++) {
    const k = Math.floor(j / scale) * m.size + Math.floor(i / scale), c = shade(m, k, glassAlpha), q = ((oy + j) * W + ox + i) * 4;
    for (let z = 0; z < 3; z++) img[q + z] = Math.round(255 * Math.min(1, c[z] + (img[q + z] / 255) * (1 - c[3])));
  }
}
for (let i = 0; i < W * H; i++) { const y = Math.floor(i / W) / H; img[i * 4] = bg[0] * 255 * (1.1 - 0.4 * y); img[i * 4 + 1] = bg[1] * 255 * (1.1 - 0.4 * y); img[i * 4 + 2] = bg[2] * 255 * (1.1 - 0.4 * y); img[i * 4 + 3] = 255; }
items.forEach((m, i) => put(m, (i % 3) * 512, Math.floor(i / 3) * 512, 2, 0.35));
fs.writeFileSync(out + '.raw', img);
execFileSync('/opt/homebrew/bin/ffmpeg', ['-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${W}x${H}`, '-i', out + '.raw', out]);
fs.unlinkSync(out + '.raw');
