/* The book's last page: a fir in the snow at dusk, with a crystal star, for trim.sh. Metres.
   params: out (folder), samples, percentage, passes (some of base, a, b, c, star; all if left out).
   Renders tree-base.png (moonlight; bulbs and star dark), tree-light-a/b/c.png (every third bulb
   alone, with what it lights), tree-star.png (the star alone), and writes tree.json: where the
   star and the hooks for ornaments are on the page. */
import bpy from 'bpy';
import { world_to_camera_view } from 'bpy_extras.object_utils';
import { Vector } from 'mathutils';
import { rng, add, sub, mul, norm, cross, turn, dot, Shape, material, needles, ramp, greens, wood, bulb, place, cycles } from './fir.js';

const wide = 1.2, tall = 2.17;            // the picture, in screen widths
const W = 1440, H = Math.round(W * tall / wide / 2) * 2, R = rng(11), height = 2.0;
await ba.session.reset({ width: W, height: H, fps: 24 });
const scene = cycles(W, H, params.samples || 160);
scene.render.film_transparent = false;
scene.view_settings.view_transform = 'AgX'; scene.view_settings.look = 'AgX - Medium High Contrast';

const green = needles(0.5, 9), bark = wood();
ramp(green, greens);
const o = { density: 850, flat: 0.55, needle: 0.022, width: 0.0019, stem: 0.002, every: 0.022 };
const sprays = [];
for (let i = 0; i < 4; i++) { const s = new Shape(); s.spray(rng(40 + i), 0.19 + 0.02 * i, o); const ob = await s.upload('Spray' + i, [green, bark]); ob.hide_render = true; sprays.push(ob.data); }

/* Boughs in whorls up the trunk, shorter and steeper towards the top, each a row of sprays. */
const timber = new Shape(), tips = [], stations = [];
timber.tube([0, 0, -0.1], [0, 0, height * 0.6], 0.035, 0.018, 0, 8); timber.tube([0, 0, height * 0.6], [0, 0, height], 0.018, 0.005, 0, 8);
let n = 0;
function bough(z, azimuth, L, rise) {
  const out = [Math.cos(azimuth), Math.sin(azimuth), 0], side = [-out[1], out[0], 0];
  const at = s => [out[0] * L * s, out[1] * L * s, z + L * ((Math.tan(rise) - 0.18) * s + 0.24 * s * s)];
  const along = s => norm(sub(at(s + 0.01), at(s - 0.01)));
  for (let i = 0; i < 8; i++) timber.tube(at(i / 8), at((i + 1) / 8), 0.009 * (1 - i / 9), 0.009 * (1 - (i + 1) / 9), 0, 4);
  const step = 0.05 / L;
  let k = 0;
  for (let s = 0.10 + R() * step; s < 0.97; s += step * (0.8 + 0.4 * R()), k++) {
    const t = along(s), up = norm(cross(side, t)), way = k % 2 ? 1 : -1;
    const dir = norm(add(turn(t, up, way * (0.75 + 0.35 * R())), mul(up, 0.25 * (R() - 0.3))));
    const scale = (0.55 + 0.5 * (1 - s)) * (0.85 + 0.3 * R()) * Math.min(1, 0.45 + L * 1.6), P = at(s);
    place(sprays[Math.floor(R() * 4)], 'T' + n++, P, dir, norm(add(up, mul(side, 0.4 * (R() - 0.5)))), scale);
    // Some stand up from the bough or hang under it, so it isn't a flat plate.
    if (R() < 0.6) place(sprays[Math.floor(R() * 4)], 'T' + n++, P, norm(add(t, mul(up, (R() < 0.7 ? 1 : -1) * (0.5 + 0.5 * R())))), side, scale * 0.8);
    stations.push({ P: add(P, mul(dir, 0.11 * scale)), out });
  }
  const end = at(0.97), t = along(0.97);
  place(sprays[Math.floor(R() * 4)], 'T' + n++, end, t, norm(cross(side, t)), 0.7 * Math.min(1, 0.45 + L * 1.6));
  tips.push({ P: add(end, mul(t, 0.10)), out, L });
}
const whorls = 23;
for (let k = 0; k < whorls; k++) {
  const u = k / (whorls - 1), z = 0.18 + 1.74 * Math.pow(u, 0.95), L = 0.68 * Math.pow(1 - (z - 0.15) / 1.80, 0.9) + 0.03, count = Math.round(7 - 3 * u), turnBy = R() * 6;
  for (let i = 0; i < count; i++) bough(z + 0.03 * (R() - 0.5), turnBy + (i + 0.3 * (R() - 0.5)) / count * 2 * Math.PI, L * (0.85 + 0.3 * R()), -0.20 + 1.0 * Math.pow(u, 1.3) + 0.3 * (R() - 0.5));
  // Shorter ones between, so the trunk doesn't show.
  if (k < whorls - 1) for (let i = 0; i < 7; i++) bough(z + 0.02 + 0.05 * R(), R() * 6.28, L * (0.35 + 0.45 * R()), 0.1 + 1.0 * Math.pow(u, 1.3) + 0.5 * (R() - 0.5));
}
place(sprays[0], 'Leader', [0, 0, height - 0.15], [0, 0, 1], [1, 0, 0], 0.7);
timber.tube([0, 0, height - 0.02], [0, 0, height + 0.04], 0.004, 0.004, 0);
await timber.upload('Timber', [bark]);

/* Bulbs at the ends of sprays, mostly on the side we see. */
const lit = ['A', 'B', 'C'].map(g => bulb('Bulb' + g, 0)), bulbs = [];
for (const s of stations) {
  if (R() > (s.out[1] < 0.2 ? 0.20 : 0.07)) continue;
  if (bulbs.some(b => Math.hypot(b[0] - s.P[0], b[1] - s.P[1], b[2] - s.P[2]) < 0.09)) continue;
  bulbs.push(add(s.P, add(mul(s.out, 0.02), [0, 0, 0.012])));
}
bulbs.forEach((P, i) => {
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.007, segments: 12, ring_count: 6, location: P });
  const b = bpy.context.active_object; b.scale = [0.85, 0.85, 1.4]; b.data.shade_smooth(); b.data.materials.append(lit[i % 3]); b.name = 'Bulb' + i;
});

/* The star: five points, cut like a stone, glass that can glow. */
const star = new Shape(), sz = height + 0.075, pts = Array.from({ length: 10 }, (_, i) => { const a = Math.PI / 2 + i * Math.PI / 5, r = i % 2 ? 0.046 : 0.112; return [r * Math.cos(a), 0, sz + r * Math.sin(a)]; });
for (let i = 0; i < 10; i++) for (const y of [-0.028, 0.028]) { const a = pts[i], b = pts[(i + 1) % 10], c = [0, y, sz]; star.p.push(...a, ...b, ...c); const k = star.p.length / 3 - 3; star.fv.push(...(y < 0 ? [k, k + 1, k + 2] : [k + 1, k, k + 2])); star.fs.push(3); star.mat.push(0); }
const crystal = material('Crystal', [
  ['g', 'ShaderNodeBsdfGlass', {}, { IOR: 1.55, Roughness: 0.02, Color: [1, 1, 1, 1] }],
  ['e', 'ShaderNodeEmission', {}, { Color: [1, 0.80, 0.50, 1], Strength: 0 }],
  ['m', 'ShaderNodeAddShader', {}, { 0: 'g.BSDF', 1: 'e.Emission' }],
  ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'm.Shader' }],
]);
await star.upload('Star', [crystal]);

/* Snow: drifts, a mound under the tree, a slope behind. */
const snow = new Shape(), gx = 220, gy = 320;
const ground = (x, y) => 0.07 * Math.sin(x * 0.7 + 1) * Math.sin(y * 0.45 + 0.5) + 0.03 * Math.sin(x * 2.1 + y * 1.3) + 0.012 * Math.sin(x * 5.3 - y * 4.1) + 0.09 * Math.exp(-(x * x + y * y) / 0.36) + 0.012 * Math.max(0, y - 8) - 0.02;
const gp = (i, j) => { const x = (-16 + 32 * i / gx) * (1 + 5 * Math.pow(j / gy, 2.4)), y = -10 + 260 * Math.pow(j / gy, 2.4); return [x, y, ground(x, y)]; };
for (let j = 0; j <= gy; j++) for (let i = 0; i <= gx; i++) snow.p.push(...gp(i, j));
for (let j = 0; j < gy; j++) for (let i = 0; i < gx; i++) { const a = j * (gx + 1) + i; snow.fv.push(a, a + 1, a + gx + 2, a + gx + 1); snow.fs.push(4); snow.mat.push(0); }
const white = material('Snow', [
  ['n', 'ShaderNodeTexNoise', {}, { Scale: 380, Detail: 2 }],
  ['big', 'ShaderNodeTexNoise', {}, { Scale: 14, Detail: 4 }],
  ['sum', 'ShaderNodeMath', { operation: 'ADD' }, { 0: 'n.Fac', 1: 'big.Fac' }],
  ['bump', 'ShaderNodeBump', {}, { Strength: 0.12, Distance: 0.004, Height: 'sum.Value' }],
  ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.86, 0.89, 0.94, 1], Roughness: 0.55, 'Subsurface Weight': 0.6, 'Subsurface Radius': [0.05, 0.08, 0.12], 'Subsurface Scale': 0.5, 'Sheen Weight': 0.3, Normal: 'bump.Normal' }],
  ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }],
]);
const field = await snow.upload('Ground', [white]);
field.data.shade_smooth();

/* A wood on the slope behind, out of focus, and the lights of somewhere beyond it. */
const wood_ = bpy.data.collections.new('Fir');
for (const ob of Array.from(scene.collection.objects)) if (/^(T\d+|Top\d|Leader|Timber)$/.test(ob.name)) wood_.objects.link(ob);
for (let i = 0; i < 70; i++) {
  const y = 55 + 110 * Math.pow(R(), 1.3), x = (R() * 2 - 1) * (3 + y * 0.2), ob = bpy.data.objects.new('Far' + i, null);
  scene.collection.objects.link(ob);
  ob.instance_type = 'COLLECTION'; ob.instance_collection = wood_;
  const k = 1.7 + 1.9 * R(); ob.location = [x, y, ground(x, y) - 0.3]; ob.scale = [k * (0.8 + 0.3 * R()), k, k]; ob.rotation_euler = [0, 0, R() * 6];
}
const glow = [[1, 0.62, 0.30], [1, 0.75, 0.45], [1, 0.45, 0.30], [0.55, 0.75, 1]].map((c, i) => material('Glow' + i, [['e', 'ShaderNodeEmission', {}, { Color: [...c, 1], Strength: 14 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]));
const lanterns = [];
for (let i = 0; i < 44; i++) {
  const y = 34 + 20 * R(), x = (R() * 2 - 1) * (1.5 + y * 0.12), z = ground(x, y) + 0.5 + 4.5 * R() * R();
  bpy.ops.mesh.primitive_ico_sphere_add({ radius: 0.05 + 0.07 * R(), subdivisions: 1, location: [x, y, z] });
  const b = bpy.context.active_object; b.name = 'Lantern' + i; b.data.materials.append(glow[i % 7 === 0 ? 3 : i % 3]); lanterns.push(b);
}

/* Dusk: the last blue in the sky, a low moon from the left. */
const world = bpy.data.worlds.new('Dusk'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background');
const wn = world.node_tree;
const tc = wn.nodes.new('ShaderNodeTexCoord'), sep = wn.nodes.new('ShaderNodeSeparateXYZ'), cr = wn.nodes.new('ShaderNodeValToRGB');
wn.links.new(tc.outputs.get('Generated'), sep.inputs.get('Vector')); wn.links.new(sep.outputs.get('Z'), cr.inputs.get('Fac')); wn.links.new(cr.outputs.get('Color'), sky.inputs.get('Color'));
const stops = [[0.0, [0.05, 0.09, 0.20]], [0.50, [0.10, 0.17, 0.36]], [0.56, [0.045, 0.085, 0.23]], [1.0, [0.004, 0.008, 0.035]]];
while (cr.color_ramp.elements.length < stops.length) cr.color_ramp.elements.new(0.5);
stops.forEach(([p, c], i) => { cr.color_ramp.elements[i].position = p; cr.color_ramp.elements[i].color = [...c, 1]; });
sky.inputs.get('Strength').default_value = 0.55;
const moon = bpy.data.lights.new('Moon', 'SUN'); moon.energy = 0.75; moon.color = [0.62, 0.76, 1]; moon.angle = 0.06;
const moonAt = bpy.data.objects.new('Moon', moon); scene.collection.objects.link(moonAt); moonAt.rotation_euler = [1.0, 0, 0.95];
const fill = bpy.data.lights.new('Fill', 'SPOT'); fill.energy = 4200; fill.spot_size = 0.30; fill.spot_blend = 0.7; fill.shadow_soft_size = 0.6; fill.color = [0.7, 0.82, 1];
const fillAt = bpy.data.objects.new('Fill', fill); scene.collection.objects.link(fillAt); fillAt.location = [-3.5, -8, 4.2]; fillAt.rotation_euler = Vector([0, 0, 1.15]).sub(fillAt.location).to_track_quat('-Z', 'Y').to_euler();

/* The camera: the trunk's foot and the star's place fall where StoryStage hangs things. */
const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam);
scene.collection.objects.link(eye); scene.camera = eye;
eye.location = [0, -9, 1.1];
cam.sensor_fit = 'VERTICAL'; cam.sensor_height = 36; cam.lens = 82; cam.clip_end = 300;
eye.rotation_euler = Vector([0, 0, 0.92]).sub(eye.location).to_track_quat('-Z', 'Y').to_euler();
cam.dof.use_dof = true; cam.dof.focus_distance = 9.0; cam.dof.aperture_fstop = 1.1;
const see = P => { bpy.context.view_layer.update(); const v = world_to_camera_view(scene, eye, Vector(P)); return [(v.x - 0.5) * wide, (0.5 - v.y) * tall]; };
const want = { foot: 0.50, top: -0.575 };
const middle = () => (see([0, 0, 0])[1] + see([0, 0, height])[1]) / 2;
for (let i = 0; i < 6; i++) {
  cam.lens *= (want.foot - want.top) / (see([0, 0, 0])[1] - see([0, 0, height])[1]);
  const before = middle(); cam.shift_y += 0.01;
  const slope = (middle() - before) / 0.01; cam.shift_y += ((want.foot + want.top) / 2 - before) / slope - 0.01;
}

/* Hooks: ends of boughs that face us, spread over the tree, the largest gaps first. */
const front = tips.filter(t => t.out[1] < -0.15 && t.P[2] < height - 0.25).map(t => ({ at: see(t.P), P: t.P }));
const hooks = [];
for (const row of [0.32, 0.20, 0.06, -0.08, -0.22, -0.36]) {
  const near = front.filter(f => Math.abs(f.at[1] - row) < 0.07).sort((a, b) => a.at[0] - b.at[0]);
  for (const f of near) if (!hooks.some(h => Math.hypot(h.at[0] - f.at[0], h.at[1] - f.at[1]) < 0.15)) hooks.push(f);
}
const info = { wide, tall, star: see([0, 0, sz]), foot: see([0, 0, 0]), hooks: hooks.map(h => h.at.map(v => +v.toFixed(4))), bulbs: bulbs.length, sprays: n, lens: cam.lens };
fs.write('tree.json', JSON.stringify(info));

await ba.session.save({ path: params.out + '/tree.blend' });
const pct = params.percentage || 100, shots = {}, wanted = params.passes || ['base', 'a', 'b', 'c', 'star'];
if (wanted.includes('base')) shots.base = (await ba.render.frame({ path: params.out + '/tree-base.png', percentage: pct })).stats;
moonAt.hide_render = true; fillAt.hide_render = true; sky.inputs.get('Strength').default_value = 0;
for (const l of lanterns) l.hide_render = true;
scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None';
const power = m => m.node_tree.nodes.get('Principled BSDF').inputs.get('Emission Strength');
for (let g = 0; g < 3; g++) {
  if (!wanted.includes('abc'[g])) continue;
  lit.forEach((m, i) => { power(m).default_value = i === g ? 55 : 0; });
  shots['abc'[g]] = (await ba.render.frame({ path: params.out + '/tree-light-' + 'abc'[g] + '.png', percentage: pct / 2 })).stats;
}
lit.forEach(m => { power(m).default_value = 0; });
crystal.node_tree.nodes.get('Emission').inputs.get('Strength').default_value = 5;
if (wanted.includes('star')) shots.star = (await ba.render.frame({ path: params.out + '/tree-star.png', percentage: pct / 2 })).stats;
return { info, shots };
