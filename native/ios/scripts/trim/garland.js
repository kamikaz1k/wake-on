/* One page's stretch of fir garland with fairy lights, for trim.sh. It repeats: everything is
   built three times, one tile apart, and the camera sees exactly one tile.
   params: out (folder), samples, percentage. Renders base.png (bulbs off; a lamp from the upper
   left in front, as the globe has it, so it's bright on one shoulder and dark inside and below),
   rim.png (only the room's light from behind and above, which catches the needles round its
   edge: the app adds it in the room's colour) and light-a/b/c.png (only every third bulb, with
   what it lights). */
import bpy from 'bpy';
import { rng, add, mul, norm, cross, turn, Shape, material, needles, ramp, greens, wood, bulb, place, cycles } from './fir.js';

const M = 1.25, spacing = 1.15, shape = 0.25;          // metres a screen width; as StoryStage and StoryArt
const tile = spacing * M, R = rng(7);
await ba.session.reset({ width: 2048, height: 512, fps: 24 });
const scene = cycles(2048, Math.round(2048 * shape), params.samples || 96);
scene.view_settings.view_transform = 'AgX';
scene.view_settings.look = 'AgX - High Contrast';

/* As StoryStage.garlandY, in metres, z up from the top of the screen. */
const line = x => -M * (0.085 + 0.085 * Math.pow(Math.abs(Math.sin(2 * Math.PI * (x / tile + 0.5))), 0.8));
const tangent = x => norm([0.004, 0, line(x + 0.002) - line(x - 0.002)]);

const green = needles(0.10, 12), bark = wood();
ramp(green, greens);
const o = { density: 1000, flat: 0.5, needle: 0.022, width: 0.0018, stem: 0.0015, every: 0.014 };
const sprays = [];
for (let i = 0; i < 4; i++) { const s = new Shape(); s.spray(rng(20 + i), 0.11 + 0.015 * i, o); const ob = await s.upload('Spray' + i, [green, bark]); ob.hide_render = true; sprays.push(ob.data); }

let count = 0;
for (let x = -tile / 2; x < tile / 2; x += 0.0095) {
  const t = tangent(x), way = R() < 0.5 ? 1 : -1, roll = R() * 2 * Math.PI, splay = 0.22 + 0.42 * R();
  const out = turn(norm(cross(t, [0, 1, 0])), t, roll);
  const dir = norm(add(mul(t, way * Math.cos(splay)), mul(out, Math.sin(splay))));
  const P = add([x + (R() - 0.5) * 0.02, 0, line(x)], mul(out, 0.012 * R()));
  const up = turn(out, dir, (R() - 0.5) * 2.5), mesh = sprays[Math.floor(R() * sprays.length)], scale = 0.8 + 0.4 * R();
  for (const k of [-1, 0, 1]) place(mesh, 'S' + count + '.' + k, add(P, [k * tile, 0, 0]), dir, up, scale);
  count++;
}

/* The lights: a dark wire wound round it, a bulb every so often, towards the room. */
const wire = new Shape(), turns = 16, bulbs = 16, lit = ['A', 'B', 'C'].map(g => bulb('Bulb' + g, 0));
const at = x => { const a = 2 * Math.PI * turns * x / tile, r = 0.05; return [x, -r * Math.cos(a) * 1.3 - 0.012, line(x) + r * Math.sin(a) * 0.9]; };
for (let i = -300; i < 600; i++) wire.tube(at(-tile / 2 + i * tile / 300), at(-tile / 2 + (i + 1) * tile / 300), 0.0011, 0.0011, 0, 3);
const w = await wire.upload('Wire', [material('WireGreen', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.01, 0.03, 0.015, 1], Roughness: 0.5 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]])]);
// Each where the wire comes round the front.
const kept = Array.from({ length: bulbs }, (_, i) => {
  const turnOf = (i + 0.5) / bulbs * turns;
  return at(-tile / 2 + (Math.round(turnOf) + 0.28 * (R() - 0.5)) * tile / turns);
});
kept.forEach((P, i) => {
  for (const k of [-1, 0, 1]) {
    bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.0045, segments: 16, ring_count: 8, location: [P[0] + k * tile, P[1] - 0.004, P[2]] });
    const b = bpy.context.active_object;
    b.scale = [0.8, 0.8, 1.5]; b.rotation_euler = [0.4 * (R() - 0.5), R() * 3, 0];
    b.data.shade_smooth(); b.data.materials.append(lit[i % 3]); b.name = 'Bulb' + i + '.' + k;
  }
});

/* The room: a lamp from the upper left in front, small enough to model it, a little back from
   the table below, and light from behind and above. Each stands once a tile, nine in a row, so
   the light repeats as the fir does and two tiles meet without a seam. */
const copies = [-4, -3, -2, -1, 0, 1, 2, 3, 4], share = 1 / 2.37;
const lamp = (name, power, size, loc, rot, color = [1, 1, 1]) => copies.map(k => {
  const l = bpy.data.lights.new(name + k, 'AREA'); l.energy = power * share; l.size = size; l.color = color;
  const ob = bpy.data.objects.new(name + k, l); scene.collection.objects.link(ob); ob.location = [loc[0] + k * tile, loc[1], loc[2]]; ob.rotation_euler = rot; return ob;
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
return { sprays: count, bulbs: kept.length, shots };
