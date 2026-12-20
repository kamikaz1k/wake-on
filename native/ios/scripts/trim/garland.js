/* One page's stretch of garland with fairy lights, for trim.sh. It repeats: everything is built
   three times, one tile apart, and the camera sees exactly one tile.
   params: out (folder), look (one of LOOKS; nordmann if left out), samples, percentage, only.
   Renders base.png (bulbs off; a lamp from the upper left in front, as the globe has it, so it's
   bright on one shoulder and dark inside and below), rim.png (only the room's light from behind
   and above, which catches the needles round its edge: the app adds it in the room's colour) and
   light-a/b/c.png (only every third bulb, with what it lights).
   It's made as a florist makes one: cut sprigs laid along a rope, each over the stems of the
   last, all pointing one way, bound on; they hang a little with their weight. */
import bpy from 'bpy';
import { rng, add, mul, norm, cross, turn, material, bulb, place, cycles } from './fir.js';
import { Plant, SPECIES, foliage, twigs, buds } from './conifer.js';

/* The looks to choose from. of: what it's bound from, and the share of each. frost: snow on it.
   full: sprigs at each binding. */
const LOOKS = {
  nordmann: { of: { nordmann: 1 }, frost: 0, full: 5, cones: 0 },
  noble: { of: { noble: 1 }, frost: 0.30, full: 5, cones: 0 },
  mixed: { of: { noble: 0.50, cedar: 0.32, pine: 0.18 }, frost: 0, full: 5, cones: 4 },
};
const look = LOOKS[params.look || 'nordmann'];
// Metres a screen width. The ornaments under it are 5 cm balls on a screen 36 cm wide; the
// garland is seen smaller than that, or it would fill the top of the page: it is, in truth, a
// little further off than what hangs from it.
const M = 0.62, spacing = 1.15, shape = 0.30;           // `shape`: as StoryStage.garlandShape
const tile = spacing * M, R = rng(7), K = M / 1.25;
await ba.session.reset({ width: 2048, height: 512, fps: 24 });
const scene = cycles(2048, Math.round(2048 * shape / 2) * 2, params.samples || 96);
scene.view_settings.view_transform = 'AgX';
scene.view_settings.look = 'AgX - High Contrast';

/* As StoryStage.garlandY, in metres, z up from the top of the screen. */
const line = x => -M * (0.085 + 0.085 * Math.pow(Math.abs(Math.sin(2 * Math.PI * (x / tile + 0.5))), 0.8));
const tangent = x => norm([0.004, 0, line(x + 0.002) - line(x - 0.002)]);

const kinds = Object.keys(look.of), plants = Object.fromEntries(kinds.map(n => [n, new Plant()])), down = [0, 0, -1];
const choose = () => { let u = R(); for (const n of kinds) { u -= look.of[n]; if (u < 0) return n; } return kinds[0]; };
let count = 0;
const rope = new Plant();
for (let x = -tile / 2; x < tile / 2 - 1e-6; x += 0.016) {
  const t = tangent(x), A = [x, 0, line(x)];
  rope.wood(A, [x + 0.016, 0, line(x + 0.016)], 0.0045, 0.0045, 6);
  for (let j = 0; j < look.full; j++) {
    const name = choose(), sp = SPECIES[name], p = plants[name];
    // Long ones lie along it, short ones stand out and fill it.
    const long = j < 2, roll = (j / look.full + R() * 0.5) * 2 * Math.PI, splay = long ? 0.25 + 0.25 * R() : 0.50 + 0.50 * R();
    const out = turn(norm(cross(t, [0, 1, 0])), t, roll);
    const dir = norm(add(add(mul(t, Math.cos(splay)), mul(out, Math.sin(splay))), mul(down, long ? 0.10 : 0.04)));
    const P = add(add(A, mul(t, (R() - 0.5) * 0.016)), mul(out, 0.005)), up = norm(add(out, mul(t, -0.35)));
    if (name === 'cedar') p.frond(R, P, norm(add(dir, mul(down, 0.25))), up, long ? 0.075 + 0.03 * R() : 0.045 + 0.025 * R(), sp);
    else if (name === 'pine') p.tassel(R, P, dir, up, long ? 0.05 : 0.03, Object.assign({}, sp, { long: 0.6 }));
    else p.sprig(R, P, dir, turn(up, dir, (R() - 0.5) * 1.2), long ? 0.095 + 0.03 * R() : 0.045 + 0.025 * R(), sp, 1);
    count++;
  }
}
// A few small cones wired in, towards the room.
const cones = new Plant();
for (let i = 0; i < look.cones; i++) { const x = -tile / 2 + (i + 0.3 + 0.4 * R()) * tile / look.cones; cones.cone(R, [x, -0.030 - 0.01 * R(), line(x) + 0.01 * (R() - 0.5)], norm([0.5 * (R() - 0.5), -0.5, -0.8]), 0.026 + 0.008 * R(), 0.0085); }
const made = [];
for (const n of kinds) made.push(await plants[n].upload('Greens-' + n, [foliage(SPECIES[n], 'Needles-' + n, look.frost, 60), twigs(SPECIES[n], 'Bark-' + n), buds(SPECIES[n], 'Bud-' + n)]));
made.push(await rope.upload('Rope', [twigs(SPECIES.pine, 'RopeA'), twigs({ bark: [0.07, 0.06, 0.03] }, 'Jute'), buds(SPECIES.pine, 'RopeB')]));
if (look.cones) made.push(await cones.upload('Cones', [buds({ bud: [0.16, 0.085, 0.04] }, 'ConeA'), twigs(SPECIES.pine, 'ConeStalk'), buds({ bud: [0.16, 0.085, 0.04] }, 'Cone')]));
for (const ob of made) for (const side of [-1, 1]) place(ob.data, ob.name + side, [side * tile, 0, 0], [1, 0, 0], [0, 0, 1]);

/* The lights: a dark wire wound round it, a bulb every so often, towards the room. */
const wire = new Plant(), turns = 12, bulbs = 12, lit = ['A', 'B', 'C'].map(g => bulb('Bulb' + g, 0));
const at = x => { const a = 2 * Math.PI * turns * x / tile, r = 0.030; return [x, -r * Math.cos(a) * 1.25 - 0.006, line(x) + r * Math.sin(a) * 0.9]; };
for (let i = -300; i < 600; i++) wire.tube(at(-tile / 2 + i * tile / 300), at(-tile / 2 + (i + 1) * tile / 300), 0.0009, 0.0009, 0, 3);
const w = await wire.upload('Wire', [material('WireGreen', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.01, 0.03, 0.015, 1], Roughness: 0.5 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]])]);
// Each where the wire comes round the front.
const kept = Array.from({ length: bulbs }, (_, i) => {
  const turnOf = (i + 0.5) / bulbs * turns;
  return at(-tile / 2 + (Math.round(turnOf) + 0.28 * (R() - 0.5)) * tile / turns);
});
kept.forEach((P, i) => {
  for (const k of [-1, 0, 1]) {
    bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.0030, segments: 16, ring_count: 8, location: [P[0] + k * tile, P[1] - 0.003, P[2]] });
    const b = bpy.context.active_object;
    b.scale = [0.8, 0.8, 1.7]; b.rotation_euler = [0.4 * (R() - 0.5), R() * 3, 0];
    b.data.shade_smooth(); b.data.materials.append(lit[i % 3]); b.name = 'Bulb' + i + '.' + k;
  }
});

/* The room: a lamp from the upper left in front, small enough to model it, a little back from
   the table below, and light from behind and above. Each stands once a tile, nine in a row, so
   the light repeats as the fir does and two tiles meet without a seam. */
const copies = [-4, -3, -2, -1, 0, 1, 2, 3, 4], share = 1 / 2.37;   // lamps keep their places as the garland was first lit, in its old size: `k` brings them to this one
const lamp = (name, power, size, loc, rot, color = [1, 1, 1]) => copies.map(k => {
  const l = bpy.data.lights.new(name + k, 'AREA'); l.energy = power * share * K * K; l.size = size * K; l.color = color;
  const ob = bpy.data.objects.new(name + k, l); scene.collection.objects.link(ob); ob.location = [loc[0] * K + k * tile, loc[1] * K, loc[2] * K]; ob.rotation_euler = rot; return ob;
});
const front = [...lamp('Key', 300, 0.9, [-0.9, -1.5, 1.3], [0.85, 0, -0.55]), ...lamp('Fill', 9, 2.5, [0.9, -1.6, -1.2], [2.1, 0, 0.5])];
const behind = [...lamp('Back', 260, 1.2, [0.25, 1.1, 0.75], [-0.98, 0, 0.2]), ...lamp('Low', 40, 1.5, [-0.4, 0.9, -0.9], [-2.2, 0, 0])];
for (const l of behind) l.hide_render = true;
const room = [...front, ...behind];
const world = bpy.data.worlds.new('Room'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background'); sky.inputs.get('Color').default_value = [0.6, 0.65, 0.75, 1]; sky.inputs.get('Strength').default_value = 0.02;

const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam);
scene.collection.objects.link(eye); scene.camera = eye;
cam.type = 'ORTHO'; cam.ortho_scale = tile; eye.location = [0, -3, -tile * shape / 2]; eye.rotation_euler = [Math.PI / 2, 0, 0];

await ba.session.save({ path: params.out + '/garland.blend' });
const pct = params.percentage || 100, shots = {};
shots.base = (await ba.render.frame({ path: params.out + '/garland-base.png', percentage: pct })).stats;
if (!params.only) {
  for (const l of front) l.hide_render = true;
  sky.inputs.get('Strength').default_value = 0;
  scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None';
  for (const l of behind) l.hide_render = false;
  shots.rim = (await ba.render.frame({ path: params.out + '/garland-rim.png', percentage: pct })).stats;
  for (const l of behind) l.hide_render = true;
  for (let g = 0; g < 3; g++) {
    lit.forEach((m, i) => { m.node_tree.nodes.get('Principled BSDF').inputs.get('Emission Strength').default_value = i === g ? 160 : 0; });
    shots['abc'[g]] = (await ba.render.frame({ path: params.out + '/garland-light-' + 'abc'[g] + '.png', percentage: pct })).stats;
  }
}
return { look: params.look || 'nordmann', sprigs: count, bulbs: kept.length, shots };
