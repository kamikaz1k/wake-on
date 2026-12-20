/* Cut crystal for the storybook, traced once here so the phone only looks things up.
   For each pixel of a crystal seen straight on: the facet it's on (its normal), and where the light
   that reaches the eye through it came from: a direction in the room. The shader (StoryShaders.metal, `crystal`) turns those into colour with the room's light.
   y is up here; pictures are written top row first. */
'use strict';
const V = {
  add: (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]], sub: (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]],
  mul: (a, k) => [a[0] * k, a[1] * k, a[2] * k], dot: (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2],
  norm: a => { const l = Math.hypot(a[0], a[1], a[2]) || 1; return [a[0] / l, a[1] / l, a[2] / l]; },
};
/* Unit `d` crossing a surface with unit normal `n` (against `d`), from index 1 into `eta` times it… or null: all reflected. */
function refract(d, n, ratio) {
  const c = -V.dot(d, n), k = 1 - ratio * ratio * (1 - c * c);
  return k < 0 ? null : V.norm(V.add(V.mul(d, ratio), V.mul(n, ratio * c - Math.sqrt(k))));
}
const reflect = (d, n) => V.sub(d, V.mul(n, 2 * V.dot(d, n)));
const fresnel = (c, r0 = 0.045) => r0 + (1 - r0) * Math.pow(1 - Math.min(Math.max(c, 0), 1), 5);
/* Red, green, blue bend differently: more than real crystal, so the fire shows at this size. */
const IOR = [1.515, 1.545, 1.580];

/* A snowflake is cut stones side by side. A stone is a convex outline whose edges slope up to a
   flat top (or a ridge, when narrow), and down to a point behind. */
function stone(points, o = {}) {
  const edges = points.map((p, i) => { const q = points[(i + 1) % points.length], dx = q[0] - p[0], dy = q[1] - p[1], l = Math.hypot(dx, dy); return { p, n: [-dy / l, dx / l] }; });
  // Wound either way.
  const cx = points.reduce((s, p) => s + p[0], 0) / points.length, cy = points.reduce((s, p) => s + p[1], 0) / points.length;
  if ((cx - edges[0].p[0]) * edges[0].n[0] + (cy - edges[0].p[1]) * edges[0].n[1] < 0) edges.forEach(e => { e.n = [-e.n[0], -e.n[1]]; });
  return { edges, slope: o.slope || 1.1, top: o.top || 0.075, back: o.back || 0.8 };
}
const spin = (p, a) => [p[0] * Math.cos(a) - p[1] * Math.sin(a), p[0] * Math.sin(a) + p[1] * Math.cos(a)];
/* A long stone from `a` to `b`, pointed at both ends, `w` wide. */
function navette(a, b, w, o) {
  const dx = b[0] - a[0], dy = b[1] - a[1], l = Math.hypot(dx, dy), u = [dx / l, dy / l], s = [-u[1], u[0]];
  const at = (f, g) => [a[0] + u[0] * l * f + s[0] * w * g, a[1] + u[1] * l * f + s[1] * w * g];
  return stone([at(0, 0), at(0.2, 0.42), at(0.5, 0.5), at(0.8, 0.42), at(1, 0), at(0.8, -0.42), at(0.5, -0.5), at(0.2, -0.42)], o);
}
const polygon = (c, r, sides, turn = 0, o) => stone(Array.from({ length: sides }, (_, i) => { const a = turn + i / sides * 2 * Math.PI; return [c[0] + r * Math.cos(a), c[1] + r * Math.sin(a)]; }), o);
/* The same stones on every arm. `arm` lists stones for the arm pointing up. */
function round(arms, arm, centre) {
  const stones = centre.slice();
  for (let k = 0; k < arms; k++) for (const s of arm) stones.push({ ...s, edges: s.edges.map(e => ({ p: spin(e.p, k * 2 * Math.PI / arms), n: spin(e.n, k * 2 * Math.PI / arms) })) });
  return stones;
}
const six = (arm, centre) => round(6, arm, centre);
const up = (r0, r1, w, o) => navette([0, r0], [0, r1], w, o);
const twig = (at, angle, length, w, o) => [1, -1].map(side => navette([0, at], [side * length * Math.sin(angle), at + length * Math.cos(angle)], w, o));
const FLAKES = [
  // Long arms with two pairs of side stones.
  six([up(0.17, 0.97, 0.19), ...twig(0.42, 1.05, 0.32, 0.13), ...twig(0.64, 1.05, 0.22, 0.11)], [polygon([0, 0], 0.21, 6, Math.PI / 6, { top: 0.09 })]),
  // A star of six wide stones, a small round one between each two.
  six([up(0.05, 0.98, 0.36, { top: 0.10, slope: 0.9 }), polygon(spin([0, 0.56], Math.PI / 6), 0.085, 8, 0, { top: 0.05 })], []),
  // Fine, like a fern.
  six([up(0.10, 0.62, 0.12), polygon([0, 0.80], 0.18, 4, 0, { top: 0.06 }), ...twig(0.26, 0.95, 0.21, 0.10), ...twig(0.42, 0.95, 0.27, 0.105), ...twig(0.58, 0.95, 0.16, 0.09)], [polygon([0, 0], 0.13, 6, 0)]),
  // A big six-sided stone, with a stone at the end of each arm.
  six([up(0.33, 0.70, 0.15), polygon([0, 0.82], 0.16, 6, Math.PI / 6, { top: 0.07 }), ...twig(0.50, 1.2, 0.19, 0.10)], [polygon([0, 0], 0.36, 6, Math.PI / 6, { top: 0.12, slope: 0.7 }), polygon([0, 0], 0.16, 6, 0, { top: 0.17, slope: 1.2 })]),
  // Not a snowflake: the star on top of the tree, five long stones round a five-sided one.
  round(5, [up(0.04, 0.99, 0.50, { top: 0.13, slope: 0.8 })], [polygon([0, 0], 0.30, 5, Math.PI / 2 + Math.PI / 5, { top: 0.19, slope: 0.9 })]),
];

/* Height of the front (or back) at a point, and which facet: 0 outside. */
function surface(stones, x, y, back) {
  let best = 0, nx = 0, ny = 0, id = 0;
  for (let k = 0; k < stones.length; k++) {
    const s = stones[k], slope = back ? s.back : s.slope;
    let least = 1e9, ex = 0, ey = 0, which = 0;
    for (let i = 0; i < s.edges.length; i++) { const e = s.edges[i], dist = (x - e.p[0]) * e.n[0] + (y - e.p[1]) * e.n[1]; if (dist < least) { least = dist; ex = e.n[0]; ey = e.n[1]; which = i; } }
    if (least <= 0) continue;
    let h = slope * least, gx = slope * ex, gy = slope * ey, f = k * 16 + which + 1;
    if (!back && h > s.top) { h = s.top; gx = gy = 0; f = k * 16 + 15; }
    if (h > best) { best = h; nx = gx; ny = gy; id = f; }
  }
  return { h: best, n: V.norm(back ? [nx, ny, -1] : [-nx, -ny, 1]), id };
}

function traceFlake(stones, x, y, ior) {
  const front = surface(stones, x, y, false);
  if (front.h <= 0) return null;
  const out = { n: front.n, facet: front.id, weight: 0, dir: [0, 0, 0] };
  let o = [x, y, front.h], d = refract([0, 0, -1], front.n, 1 / ior), w = 1 - fresnel(front.n[2]);
  const inside = p => { const f = surface(stones, p[0], p[1], false).h; return f > 0 && p[2] < f && p[2] > -surface(stones, p[0], p[1], true).h; };
  for (let bounce = 0; bounce < 8; bounce++) {
    let t = 0.002, step = 0.006, p = o;
    for (let i = 0; i < 700; i++) { p = V.add(o, V.mul(d, t + step)); if (!inside(p)) break; t += step; }
    let lo = t, hi = t + step;
    for (let i = 0; i < 12; i++) { const mid = (lo + hi) / 2; if (inside(V.add(o, V.mul(d, mid)))) lo = mid; else hi = mid; }
    o = V.add(o, V.mul(d, lo)); p = V.add(o, V.mul(d, hi - lo + 1e-4));
    const f = surface(stones, o[0], o[1], false), b = surface(stones, o[0], o[1], true);
    // Out through whichever side it's nearer; a sliver's edge counts as the side it left by.
    const m = Math.abs(o[2] - f.h) < Math.abs(o[2] + b.h) ? f.n : b.n, inward = V.mul(m, -1);
    if (V.dot(d, m) <= 0) { out.dir = d; out.weight = w; return out; }
    const through = refract(d, inward, ior);
    if (through) { out.dir = through; out.weight = w * (1 - fresnel(V.dot(through, m))); return out; }
    d = reflect(d, inward);
  }
  return out;
}

/* Traces a `size` square. Returns planes of floats: n (2), dir (3), spread (3), weight, alpha, edge. */
function bake(size, trace) {
  const px = size * size, m = { n: new Float32Array(px * 2), dir: new Float32Array(px * 3), spread: new Float32Array(px * 3), weight: new Float32Array(px),
    alpha: new Float32Array(px), edge: new Float32Array(px), size };
  const sub = 4;
  for (let j = 0; j < size; j++) for (let i = 0; i < size; i++) {
    const k = j * size + i, x = (i + 0.5) / size * 2 - 1, y = 1 - (j + 0.5) / size * 2;
    // Coverage and edges from a finer grid of the cheap part.
    let covered = 0, facets = new Map();
    for (let b = 0; b < sub; b++) for (let a = 0; a < sub; a++) {
      const hit = trace(x + ((a + 0.5) / sub - 0.5) * 2 / size, y - ((b + 0.5) / sub - 0.5) * 2 / size, IOR[1], true);
      if (hit) { covered++; facets.set(hit.facet, (facets.get(hit.facet) || 0) + 1); }
    }
    m.alpha[k] = covered / (sub * sub);
    if (!covered) continue;
    m.edge[k] = 1 - Math.max(...facets.values()) / (sub * sub);
    // The pixel's own rays, nudged inside when its middle is just off the crystal.
    let at = [x, y], rays = IOR.map(n => trace(at[0], at[1], n));
    for (let b = 0; b < sub && !rays[1]; b++) for (let a = 0; a < sub && !rays[1]; a++) {
      at = [x + ((a + 0.5) / sub - 0.5) * 2 / size, y - ((b + 0.5) / sub - 0.5) * 2 / size]; rays = IOR.map(n => trace(at[0], at[1], n));
    }
    const [r, g, bl] = rays;
    if (!g) continue;
    m.n[k * 2] = g.n[0]; m.n[k * 2 + 1] = g.n[1];
    m.weight[k] = g.weight;
    for (let c = 0; c < 3; c++) { m.dir[k * 3 + c] = g.dir[c]; m.spread[k * 3 + c] = (bl && r && bl.weight > 0 && r.weight > 0) ? bl.dir[c] - r.dir[c] : 0; }
  }
  return m;
}

/* A little smaller than its square, so its neighbours in the file don't show at its edge. */
const flake = (index, size) => bake(size, (x, y, n, quick) => { x /= 0.94; y /= 0.94; if (quick) { const s = surface(FLAKES[index], x, y, false); return s.h > 0 ? { facet: s.id } : null; } return traceFlake(FLAKES[index], x, y, n); });

/* The light in each room, as a picture of every direction (across: round from behind the
   crystal; down: from straight up). Display values, 1 is white; lamps go far above it. */
const ROOMS = {
  //         above              around             below              window            lamps              how many, how bright
  ormolu:  { up: [0.30, 0.20, 0.11], mid: [0.44, 0.30, 0.18], low: [0.10, 0.08, 0.05], window: [1.6, 1.25, 0.85], lamp: [1.0, 0.80, 0.50], lamps: 92, power: 7 },
  hearth:  { up: [0.20, 0.11, 0.06], mid: [0.36, 0.20, 0.10], low: [0.12, 0.06, 0.03], window: [1.5, 0.95, 0.50], lamp: [1.0, 0.66, 0.34], lamps: 80, power: 7 },
  palace:  { up: [0.05, 0.08, 0.20], mid: [0.10, 0.16, 0.36], low: [0.03, 0.04, 0.10], window: [1.2, 1.35, 1.7], lamp: [1.0, 0.86, 0.62], lamps: 92, power: 7 },
  delft:   { up: [0.93, 0.93, 0.92], mid: [0.80, 0.80, 0.78], low: [0.62, 0.62, 0.60], window: [2.4, 2.4, 2.5], lamp: [1.0, 0.90, 0.72], lamps: 60, power: 4 },
  classic: { up: [0.03, 0.06, 0.18], mid: [0.16, 0.26, 0.46], low: [0.70, 0.78, 0.92], window: [0.9, 1.1, 1.6], lamp: [1.0, 0.76, 0.42], lamps: 100, power: 8 },
};
function hash(n) { const s = Math.sin(n * 127.1 + 311.7) * 43758.5453; return s - Math.floor(s); }
/* The direction of a pixel: u 0.5 is straight behind the crystal. */
function envDir(u, v) { const a = (u - 0.5) * 2 * Math.PI, p = v * Math.PI; return [Math.sin(p) * Math.sin(a), Math.cos(p), -Math.sin(p) * Math.cos(a)]; }
function room(style, w = 256, h = 128) {
  const R = ROOMS[style], out = new Float32Array(w * h * 3), lamps = [];
  for (let i = 0; i < R.lamps; i++) {
    const d = V.norm([hash(i * 3.1 + 1) * 2 - 1, (hash(i * 5.3 + 2) * 2 - 1) * 0.8 + 0.15, hash(i * 7.7 + 3) * 2 - 1]);
    lamps.push({ d, r: 0.02 + 0.06 * Math.pow(hash(i + 50), 2), power: R.power * (0.35 + 1.3 * hash(i + 80)), tint: hash(i + 9) });
  }
  for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) {
    const d = envDir((i + 0.5) / w, (j + 0.5) / h), k = (j * w + i) * 3;
    const t = d[1], c = t > 0 ? R.mid.map((m, q) => m + (R.up[q] - m) * Math.pow(t, 0.7)) : R.mid.map((m, q) => m + (R.low[q] - m) * Math.pow(-t, 0.5));
    // Darker corners of the room, so facets differ.
    const shade = Math.sin(d[0] * 3.1 + 1) * Math.sin(d[2] * 2.3 + d[1] * 2.9) + 0.5 * Math.sin(d[0] * 7 + d[1] * 5) * Math.sin(d[2] * 6 - 1);
    for (let q = 0; q < 3; q++) c[q] *= Math.max(0.12, 0.75 + 0.6 * shade);
    // A window up and to the left, towards the viewer, with its bars.
    const wd = V.norm([-0.55, 0.62, 0.56]), wx = V.norm([0.7, 0, 0.7]), wy = V.norm([0.4, 0.78, -0.4]);
    const a = V.dot(d, wx) / Math.max(V.dot(d, wd), 1e-3), b = V.dot(d, wy) / Math.max(V.dot(d, wd), 1e-3);
    if (V.dot(d, wd) > 0 && Math.abs(a) < 0.42 && Math.abs(b) < 0.55 && Math.abs(a) > 0.02 && Math.abs(Math.abs(b) - 0.2) > 0.02) for (let q = 0; q < 3; q++) c[q] += R.window[q];
    for (const l of lamps) {
      const ang = Math.acos(Math.min(1, V.dot(d, l.d)));
      if (ang < l.r * 3) { const s = l.power * Math.exp(-ang * ang / (l.r * l.r)); for (let q = 0; q < 3; q++) c[q] += s * (R.lamp[q] + (1 - R.lamp[q]) * 0.5 * l.tint); }
    }
    out[k] = c[0]; out[k + 1] = c[1]; out[k + 2] = c[2];
  }
  return { w, h, data: out };
}
const ROOM_TOP = 8;   // the brightest a room's picture holds
const roomBytes = r => { const o = new Uint8Array(r.w * r.h * 4); for (let i = 0; i < r.w * r.h; i++) { for (let q = 0; q < 3; q++) o[i * 4 + q] = Math.round(255 * Math.pow(Math.min(r.data[i * 3 + q] / ROOM_TOP, 1), 1 / 2.2)); o[i * 4 + 3] = 255; } return o; };

module.exports = { V, flake, FLAKES, room, roomBytes, envDir, ROOMS, ROOM_TOP, fresnel };
