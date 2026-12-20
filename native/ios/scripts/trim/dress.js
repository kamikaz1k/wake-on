/* What garlands and the tree's top are dressed with: berries, wired ribbon, bows. Metres. */
import { add, sub, mul, norm, cross, turn, mix, material } from './fir.js';
const X = [1, 0, 0], room = [0, -1, 0];

/* A ball, welded, so it shades smooth. */
export function ball(s, C, r, mat) {          // welded, so it shades smooth and is one island
  const k = s.p.length / 3, nu = 14, nv = 9;
  for (let j = 0; j <= nv; j++) for (let i = 0; i < nu; i++) { const a = i / nu * 2 * Math.PI, b = j / nv * Math.PI; s.p.push(C[0] + r * Math.sin(b) * Math.cos(a), C[1] + r * Math.sin(b) * Math.sin(a), C[2] + r * Math.cos(b)); }
  for (let j = 0; j < nv; j++) for (let i = 0; i < nu; i++) { s.fv.push(k + j * nu + i, k + (j + 1) * nu + i, k + (j + 1) * nu + (i + 1) % nu, k + j * nu + (i + 1) % nu); s.fs.push(4); s.mat.push(mat); }
}

export const clothOf = dye => material('Cloth', [
  ['weave', 'ShaderNodeTexNoise', {}, { Scale: 900, Detail: 2 }], ['crease', 'ShaderNodeTexNoise', {}, { Scale: 55, Detail: 2 }], ['fine', 'ShaderNodeBump', {}, { Strength: 0.25, Distance: 0.0004, Height: 'weave.Fac' }], ['bump', 'ShaderNodeBump', {}, { Strength: 0.35, Distance: 0.004, Height: 'crease.Fac', Normal: 'fine.Normal' }],
  ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [...dye, 1], Roughness: 0.72, 'Specular IOR Level': 0.25, 'Sheen Weight': 0.5, 'Sheen Roughness': 0.4, 'Sheen Tint': [...dye.map(v => Math.min(1, v * 4)), 1], Normal: 'bump.Normal' }],
  ['thru', 'ShaderNodeBsdfTranslucent', {}, { Color: [...dye, 1] }], ['m', 'ShaderNodeMixShader', {}, { Fac: 0.12, 1: 'b.BSDF', 2: 'thru.BSDF' }],
  ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'm.Shader' }]]);
export const giltOf = () => material('Gilt', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.85, 0.62, 0.30, 1], Metallic: 1, Roughness: 0.28 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);

/* A ribbon along `points`, each {P, across, n}, `wide` across, with a gilt wire in each edge. */
export function strip(s, points, wide, edge = [0, 1]) {
  const nv = 6, k = s.p.length / 3;
  points.forEach(({ P, across, n }, i) => { for (let j = 0; j <= nv; j++) { const v = j / nv * 2 - 1; s.p.push(...add(add(P, mul(across, v * wide / 2)), mul(n || [0, 0, 0], 0.10 * wide * (v * v - 0.5)))); }
    if (i) for (let j = 0; j < nv; j++) { const a = k + (i - 1) * (nv + 1) + j, b = a + nv + 1; s.fv.push(a, a + 1, b + 1, b); s.fs.push(4); s.mat.push(0); } });
  for (let i = 1 + Math.floor(edge[0] * points.length); i < edge[1] * points.length; i++) for (const v of [-1, 1]) { const e = q => add(add(q.P, mul(q.across, v * wide / 2)), mul(q.n || [0, 0, 0], 0.05 * wide)); s.tube(e(points[i - 1]), e(points[i]), 0.0007, 0.0007, 1, 5); }
}

/* A bow in layers: loops fanned round the knot, each a teardrop seen from its broad face, and two tails. */
export function bowOf(s, R) {
    const wide = 0.036, loop = (angle, L, lift, roll) => {
      const d = [Math.cos(angle), 0, Math.sin(angle)], side = [-d[2], 0, d[0]], points = [];
      const open = norm(add(room, mul(side, roll)));
      for (let i = 0; i <= 40; i++) { const t = i / 40, e = Math.sin(Math.PI * t), P = add(add(mul(d, L * Math.pow(e, 0.85)), mul(open, lift + 0.36 * L * Math.sin(2 * Math.PI * (t - 0.5)) * -e)), mul(side, 0.004 * Math.sin(6 * t + angle))); points.push({ P, pinch: 0.35 + 0.65 * Math.min(1, e * 1.7) }); }
      points.forEach((p, i) => { const f = norm(sub(points[Math.min(40, i + 1)].P, points[Math.max(0, i - 1)].P)); p.across = mul(norm(cross(f, norm(cross(side, f)))), p.pinch); p.n = norm(cross(f, p.across)); });
      strip(s, points, wide, [0.2, 0.8]);
    };
    for (const a of [0.12, Math.PI - 0.12, -0.50, Math.PI + 0.50, 0.75, Math.PI - 0.75]) loop(a + 0.1 * (R() - 0.5), 0.082 + 0.012 * R(), 0.004, 0.45 * Math.sign(Math.cos(a)) * Math.sin(a) + 0.35);
    for (const a of [0.42, Math.PI - 0.42, 1.45, -1.2, Math.PI + 1.2]) loop(a + 0.2 * (R() - 0.5), 0.056 + 0.010 * R(), 0.020, 0.4 * (R() - 0.2));
    for (const k of [-1, 1]) { const points = []; for (let i = 0; i <= 50; i++) { const t = 0.06 + 0.94 * i / 50; points.push({ P: [k * (0.012 + 0.075 * t + 0.012 * Math.sin(5 * t)), -0.004 - 0.016 * Math.sin(7 * t + k), -0.155 * t * (k > 0 ? 1 : 0.88)] }); }
      points.forEach((p, i) => { const d = norm(sub(points[Math.min(50, i + 1)].P, points[Math.max(0, i - 1)].P)); p.n = norm(sub(room, mul(d, -d[1]))); p.across = turn(norm(cross(d, p.n)), d, 0.5 * Math.sin(5 * i / 50 + k)); }); strip(s, points, wide); }
    const knot = []; for (let i = 0; i <= 20; i++) { const a = i / 20 * 2 * Math.PI; knot.push({ P: [0, -0.026 + -0.013 * Math.cos(a), 0.015 * Math.sin(a)], across: X, n: [0, -Math.cos(a), Math.sin(a)] }); } strip(s, knot, 0.022);

}
