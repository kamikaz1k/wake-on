/* Dressed garlands for one page, for trim.sh: dense, symmetrical, with ribbon, berries and cones.
   params: out (folder), look (one of LOOKS), samples, percentage, passes (draft: one picture with
   everything lit; or base, rim, a, b, c as garland.js makes them). The picture is one page's
   stretch (it repeats sideways) and `SHAPE` of that tall.
   A path is followed from the middle outwards, as a florist does it, so both halves mirror each
   other while no two sprigs are the same. Lengths in metres; paths in screen widths, y down. */
import bpy from 'bpy';
import { rng, add, sub, mul, norm, cross, turn, mix, Shape, material, bulb, place, cycles } from './fir.js';
import { ball, strip, clothOf, giltOf, bowOf } from './dress.js';
import { Plant, SPECIES, foliage, twigs, buds } from './conifer.js';

const M = 0.62, spacing = 1.15, SHAPE = 0.90, tile = spacing * M, K = M / 1.25;
/* paths: the right half, each [x, y, thickness]. full: sprigs at each step. */
const LOOKS = {
  // Round the page as round a doorway: across the top and down both sides, a ribbon wound through it.
  doorway: { of: { nordmann: 0.62, pine: 0.16, cedar: 0.22 }, frost: 0, full: 7, seed: 5,
    paths: [[[0, 0.075, 1], [0.2, 0.095, 1], [0.36, 0.07, 1.05], [0.475, 0.09, 1.2], [0.485, 0.24, 1.0], [0.480, 0.46, 0.92], [0.49, 0.68, 0.8], [0.49, 0.84, 0.5]], [[0.46, 0.05, 1], [0.60, 0.05, 1]]],
    ribbon: [0.075, 0.135, 0.22], bow: [[0, 0.115, 0.85]], cones: 12, berries: 10 },
  // Parted in the middle like curtains: full at the corners, thinning inwards and down, a bow on each.
  parted: { of: { nordmann: 0.75, cedar: 0.25 }, frost: 0, full: 8, seed: 9,
    paths: [[[0.45, 0.07, 1.25], [0.33, 0.135, 1.1], [0.21, 0.125, 0.85], [0.10, 0.055, 0.5]], [[0.43, 0.07, 1.25], [0.475, 0.20, 1.1], [0.48, 0.36, 0.85], [0.495, 0.52, 0.5]], [[0.44, 0.05, 1.2], [0.60, 0.05, 1.2]]],
    ribbon: null, color: [0.085, 0.0015, 0.004], bow: [[0.365, 0.135, 0.92]], cones: 10, berries: 22 },
  // Banked up as along a mantelpiece: one deep bed of green, berries, cones and snow.
  mantel: { of: { nordmann: 0.60, pine: 0.15, cedar: 0.25 }, frost: 0.48, full: 13, seed: 14,
    paths: [[[0, 0.115, 1.25], [0.16, 0.085, 1.1], [0.32, 0.085, 1.15], [0.46, 0.125, 1.35], [0.60, 0.125, 1.35]], [[0.47, 0.12, 1.2], [0.49, 0.26, 0.9], [0.50, 0.36, 0.5]]],
    ribbon: null, bow: [], cones: 18, berries: 34 },
};
const look = LOOKS[params.look], R = rng(look.seed), down = [0, 0, -1], room = [0, -1, 0];
await ba.session.reset({ width: 2048, height: 512, fps: 24 });
const scene = cycles(2048, Math.round(2048 * SHAPE / 2) * 2, params.samples || 96);
scene.view_settings.view_transform = 'AgX'; scene.view_settings.look = 'AgX - High Contrast';

/* A smooth line through a path's points: its place and thickness at 0…1 of its length. */
function line(points, side) {
  const p = points.map(([x, y, w]) => [side * x * M, 0, -y * M, w]), out = [];
  for (let i = 0; i < p.length - 1; i++) {
    const a = p[Math.max(0, i - 1)], b = p[i], c = p[i + 1], d = p[Math.min(p.length - 1, i + 2)];
    for (let j = 0; j < 24; j++) { const t = j / 24; out.push([0, 1, 2, 3].map(k => 0.5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t * t * t))); }
  }
  out.push(p[p.length - 1]);
  const run = [0]; for (let i = 1; i < out.length; i++) run.push(run[i - 1] + Math.hypot(out[i][0] - out[i - 1][0], out[i][2] - out[i - 1][2]));
  const long = run[run.length - 1];
  return { long, at: s => { let i = 1; while (i < run.length - 1 && run[i] < s) i++; const t = Math.min(1, Math.max(0, (s - run[i - 1]) / (run[i] - run[i - 1]))), a = out[i - 1], b = out[i];
    return { P: [a[0] + (b[0] - a[0]) * t, 0, a[2] + (b[2] - a[2]) * t], t: norm([b[0] - a[0], 0, b[2] - a[2]]), w: a[3] + (b[3] - a[3]) * t }; } };
}
const lines = [-1, 1].flatMap(side => look.paths.map(p => line(p, side)));

/* Everything is one mesh used many times, and again one tile to each side. */
let n = 0;
const put = (mesh, P, dir, up, k = 1) => { for (const s of [-1, 0, 1]) place(mesh, 'G' + n++, add(P, [s * tile, 0, 0]), dir, up, k); };
const hidden = ob => { ob.hide_render = true; return ob.data; };

/* Cut sprigs, long and short, of each plant. */
const X = [1, 0, 0], Z = [0, 0, 1], kinds = Object.keys(look.of), cut = {};
for (const name of kinds) {
  const sp = SPECIES[name], mats = [foliage(sp, 'Needles-' + name, look.frost, 60), twigs(sp, 'Bark-' + name), buds(sp, 'Bud-' + name)];
  cut[name] = [];
  for (let i = 0; i < 9; i++) {
    const p = new Plant(), long = i < 5;
    if (name === 'cedar') p.frond(R, [0, 0, 0], X, Z, long ? 0.105 : 0.07, sp, [0.25, 0, -0.5]);
    else if (name === 'pine') p.tassel(R, [0, 0, 0], X, Z, long ? 0.05 : 0.035, Object.assign({}, sp, { long: 0.72 }));
    else p.sprig(R, [0, 0, 0], X, Z, long ? 0.12 + 0.02 * R() : 0.07 + 0.02 * R(), sp, 2, [0, 0, -0.4]);
    cut[name].push(hidden(await p.upload('Cut-' + name + i, mats)));
  }
}
const choose = () => { let u = R(); for (const k of kinds) { u -= look.of[k]; if (u < 0) return k; } return kinds[0]; };
for (const l of lines) for (let s = 0; s < l.long; s += 0.013) {
  const { P, t, w } = l.at(s), end = s / l.long;
  for (let j = 0; j < look.full * Math.min(1, w + 0.15); j++) {
    const long = j % 2 === 0, name = choose(), roll = R() * 2 * Math.PI, splay = (long ? 0.30 : 0.65) + 0.55 * R();
    const out = turn(norm(cross(t, [0, 1, 0])), t, roll), off = 0.026 * w * Math.sqrt(R());
    const dir = norm(add(add(mul(t, Math.cos(splay)), mul(out, Math.sin(splay))), mul(down, 0.16 * R())));
    const mesh = cut[name][long ? Math.floor(R() * 5) : 5 + Math.floor(R() * 4)];
    put(mesh, add(P, mul(out, off)), dir, turn(norm(add(out, mul(t, -0.3))), dir, (R() - 0.5) * 1.3), (0.72 + 0.36 * R()) * (0.55 + 0.45 * w) * (1 - 0.25 * end * (w < 0.7)));
  }
}

/* Where something sits on the front of it: `across` -1…1, `deep` towards the room. */
const face = (l, s, across, deep) => { const { P, t, w } = l.at(s); return { P: add(add(P, mul(norm(cross(t, [0, 1, 0])), across * 0.050 * w)), [0, -deep * w, 0]), t, w }; };
const taken = (look.bow || []).flatMap(([x, y]) => [-1, 1].map(k => [k * x * M, 0, -y * M, 0.062]));
const free = (P, r) => !taken.some(q => Math.hypot(q[0] - P[0], q[2] - P[2]) < q[3] + r);
const total = lines.reduce((a, l) => a + l.long, 0);
/* `count` of something, spread evenly by length over both halves, clear of what's there. */
function scatter(count, r, across, deep, make) {
  let made = 0;
  for (let tries = 0; tries < count * 60 && made < count; tries++) {
    let s = R() * total, l = lines[0]; for (const one of lines) { l = one; if (s < one.long) break; s -= one.long; }
    const f = face(l, Math.min(s, l.long * 0.97), across * (2 * R() - 1), deep * (0.85 + 0.3 * R()));
    if (Math.abs(f.P[0]) > tile / 2 || !free(f.P, r)) continue;
    taken.push([f.P[0], 0, f.P[2], r]); make(f); made++;
  }
}

/* Cones: open, two sizes, tips a little frosted where there's snow. */
const coneMats = [buds({ bud: [0.17, 0.085, 0.04] }, 'ConeA'), twigs(SPECIES.pine, 'ConeStalk'), buds({ bud: [look.frost ? 0.30 : 0.19, look.frost ? 0.22 : 0.10, look.frost ? 0.17 : 0.048] }, 'Cone')], cones = [];
for (let i = 0; i < 3; i++) { const p = new Plant(); p.cone(R, [0, 0, 0], X, 0.046 + 0.006 * i, 0.0165 + 0.002 * i); cones.push(hidden(await p.upload('ConeMesh' + i, coneMats))); }
scatter(look.cones, 0.027, 0.75, 0.050, f => put(cones[Math.floor(R() * 3)], f.P, norm([R() - 0.5, -0.75, -0.2 - 0.6 * R()]), Z, 0.85 + 0.3 * R()));

/* Berries: a sprig of them, shiny, each on its stalk. */
const red = material('Berry', [
  ['geo', 'ShaderNodeNewGeometry'],
  ['c', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'geo.Random Per Island', A: [0.20, 0.003, 0.004, 1], B: [0.46, 0.012, 0.010, 1] }],
  ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'c.Result', Roughness: 0.22, 'Coat Weight': 0.8, 'Coat Roughness': 0.06, 'Subsurface Weight': 0.15, 'Subsurface Radius': [0.004, 0.001, 0.001], 'Subsurface Scale': 0.5 }],
  ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const stalk = twigs(SPECIES.pine, 'Stalk');
const sprays = [];
for (let i = 0; i < 4; i++) {
  const s = new Shape(), many = 9 + Math.floor(R() * 5), all = [];
  for (let t = 0; t < 400 && all.length < many; t++) { const C = [0.030 * Math.sqrt(R()) , 0.020 * (2 * R() - 1), 0.020 * (2 * R() - 1)], r = 0.0048 + 0.0016 * R(); if (all.some(q => Math.hypot(...sub(q.C, C)) < q.r + r)) continue; all.push({ C, r }); }
  for (const { C, r } of all) { ball(s, C, r, 0); s.tube([-0.025, 0, 0], C, 0.0008, 0.0006, 1, 4); }
  const ob = await s.upload('Berries' + i, [red, stalk]); ob.data.shade_smooth(); sprays.push(hidden(ob));
}
scatter(look.berries, 0.024, 0.85, 0.058, f => put(sprays[Math.floor(R() * 4)], f.P, norm(add(f.t, [R() - 0.5, -0.5, R() - 0.5])), [0, -1, 0.2], 0.95 + 0.35 * R()));

/* Ribbon: cloth with a wire in each edge. A strip along `points`, each {P, across}, `wide` across. */
const dye = look.color || look.ribbon, cloth = dye && clothOf(dye), gilt = giltOf();
async function cloths(name, build) { const s = new Shape(); build(s); const ob = await s.upload(name, [cloth, gilt]); ob.data.shade_smooth(); return hidden(ob); }
if (look.ribbon) {
  // It snakes over the front, ducking into the green at each turn.
  const mesh = await cloths('Wound', s => { for (const side of [-1, 1]) {
    const l = line(look.paths[0], side), points = [], turns = Math.round(l.long / 0.145);
    for (let i = 0; i <= 420; i++) { const q = 0.03 + (l.long - 0.04) * i / 420, a = q / l.long * turns * 2 * Math.PI, f = face(l, q, 0, 0), c = norm(cross(f.t, [0, 1, 0]));
      points.push({ P: add(add(f.P, mul(c, 0.052 * f.w * Math.sin(a))), [0, -f.w * (0.060 + 0.034 * Math.cos(2 * a)) - 0.006, 0]) }); }
    points.forEach((p, i) => { const d = norm(sub(points[Math.min(420, i + 1)].P, points[Math.max(0, i - 1)].P)); p.n = norm(sub(room, mul(d, -d[1]))); p.across = turn(norm(cross(d, p.n)), d, 0.45 * Math.sin(i * 0.05 + side)); });
    strip(s, points, 0.036);
  } });
  put(mesh, [0, 0, 0], X, Z);
}
for (const [x, y, size] of look.bow) {
  // Loops fanned round the knot, each a teardrop seen from its broad face, the lower layer larger; and two tails.
  const mesh = await cloths('Bow' + x, s => {
    bowOf(s, R);
  });
  for (const side of x ? [-1, 1] : [1]) put(mesh, [side * x * M, -0.098, -y * M], [1, 0, 0], norm([side * -0.12, 0, 1]), size);
}

/* Small warm bulbs all over the front and edges. */
const lit = ['A', 'B', 'C'].map(g => bulb('Bulb' + g, 0)), globes = [];
for (const m of lit) { const s = new Shape(); ball(s, [0, 0, 0], 0.0031, 0); const ob = await s.upload('BulbMesh' + globes.length, [m]); ob.data.shade_smooth(); globes.push(hidden(ob)); }
const bulbs = [];
for (let tries = 0; tries < 6000 && bulbs.length < total * 62; tries++) {
  let s = R() * total, l = lines[0]; for (const one of lines) { l = one; if (s < one.long) break; s -= one.long; }
  const f = face(l, s, 2.4 * R() - 1.2, 0.030 + 0.045 * R());
  if (Math.abs(f.P[0]) > tile / 2 || bulbs.some(b => Math.hypot(...sub(b, f.P)) < 0.030) || (look.bow.length && !free(f.P, -0.03) && taken.slice(0, look.bow.length * 2).some(q => Math.hypot(q[0] - f.P[0], q[2] - f.P[2]) < 0.05))) continue;
  put(globes[bulbs.length % 3], f.P, norm([R() - 0.5, -0.5, R()]), Z, 0.9 + 0.3 * R()); bulbs.push(f.P);
}

/* The room's light, as garland.js has it; each lamp stands once a tile so it repeats. */
const lamp = (name, power, size, loc, rot) => [-4, -3, -2, -1, 0, 1, 2, 3, 4].map(k => { const l = bpy.data.lights.new(name + k, 'AREA'); l.energy = power / 2.37 * K * K; l.size = size * K; const ob = bpy.data.objects.new(name + k, l); scene.collection.objects.link(ob); ob.location = [loc[0] * K + k * tile, loc[1] * K, loc[2] * K]; ob.rotation_euler = rot; return ob; });
const front = [...lamp('Key', 300, 0.9, [-0.9, -1.5, 1.3], [0.85, 0, -0.55]), ...lamp('Fill', 14, 2.5, [0.9, -1.6, -1.2], [1.8, 0, 0.5])];
const behind = [...lamp('Back', 260, 1.2, [0.25, 1.1, 0.75], [-0.98, 0, 0.2]), ...lamp('Low', 40, 1.5, [-0.4, 0.9, -0.9], [-2.2, 0, 0])];
const world = bpy.data.worlds.new('Room'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background'); sky.inputs.get('Color').default_value = [0.6, 0.65, 0.75, 1]; sky.inputs.get('Strength').default_value = 0.02;
const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam);
scene.collection.objects.link(eye); scene.camera = eye;
cam.type = 'ORTHO'; cam.ortho_scale = tile; eye.location = [0, -3, -tile * SHAPE / 2]; eye.rotation_euler = [Math.PI / 2, 0, 0];

const pct = params.percentage || 100, passes = params.passes || ['base', 'rim', 'a', 'b', 'c'];
const shot = async name => ba.render.frame({ path: params.out + '/garland-' + name + '.png', percentage: pct });
const power = (m, v) => { m.node_tree.nodes.get('Principled BSDF').inputs.get('Emission Strength').default_value = v; };
const on = (list, yes) => { for (const l of list) l.hide_render = !yes; };
if (passes.includes('draft')) { lit.forEach(m => power(m, 70)); for (const l of behind) l.data.energy *= 0.25; await shot('draft'); for (const l of behind) l.data.energy *= 4; lit.forEach(m => power(m, 0)); }
on(behind, false);
if (passes.includes('base')) await shot('base');
on(front, false); sky.inputs.get('Strength').default_value = 0; scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None';
if (passes.includes('rim')) { on(behind, true); await shot('rim'); on(behind, false); }
for (let g = 0; g < 3; g++) if (passes.includes('abc'[g])) { lit.forEach((m, i) => power(m, i === g ? 160 : 0)); await shot('light-' + 'abc'[g]); }
return { look: params.look, sprigs: n, bulbs: bulbs.length };
