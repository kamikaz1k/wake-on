/* What stands inside every snow globe (Resources/Globes/theatre.globe): snowy firs at the back,
   a little lit Christmas tree, a street lamp. Three flat layers, as in a paper theatre, each a
   picture of real things: colour with its outline, and what glows. The ball is 1 across its
   radius, x to the right, z towards us (here Blender's -y), feet on GlobeShaders' groundY.
   params: out (folder), samples. Renders <layer>.png and <layer>-glow.png, writes theatre.json. */
import bpy from 'bpy';
import { rng, add, mul, Shape, material, needles, ramp, greens, wood, bulb, cycles, fir } from './fir.js';

const groundY = (x, z) => -0.705 + 0.17 * (x * x + z * z) + 0.026 * Math.sin(3.1 * x + 1.3) * Math.cos(2.3 * z) + 0.016 * Math.sin(5.7 * x - 2.0 * z + 0.6);
const gy = (x, z) => groundY(x, z) - 0.03;
const layers = [
  { name: 'wings', z: -0.30, rect: [-0.92, -0.72, 1.84, 1.40], thick: 0.03 },
  { name: 'tree', z: -0.10, rect: [-0.95, -0.72, 1.90, 1.45], thick: 0.035 },
  { name: 'lamp', z: 0.42, rect: [-0.90, -0.72, 1.80, 1.10], thick: 0.03 },
];
const lampX = -0.66, lampH = 0.56, treeX = 0.62, treeH = 0.56;
const lights = [{ pos: [lampX, +(gy(lampX, 0.42) + 0.475).toFixed(4), 0.44], col: [3.0, 2.0, 0.9], r: 0.26 }, { pos: [treeX, +(gy(treeX, -0.1) + 0.28).toFixed(4), 0.02], col: [1.6, 1.2, 0.8], r: 0.25 }];
fs.write('theatre.json', JSON.stringify({ layers, lights }));

await ba.session.reset({ width: 1024, height: 1024, fps: 24 });
const scene = cycles(1024, 1024, params.samples || 128);
scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None';
const bark = wood(), o = { density: 850, flat: 0.55, needle: 0.024, width: 0.0024, stem: 0.002, every: 0.022 };

/* A fir kept aside as a collection, to stand wherever it's wanted. */
async function grow(name, seed, frost) {
  const green = needles(frost, 9); ramp(green, greens.map(([at, c]) => [at, mul(c, 1.5)]));
  const sprays = [];
  for (let i = 0; i < 4; i++) { const s = new Shape(); s.spray(rng(seed * 10 + i), 0.19 + 0.02 * i, o); const ob = await s.upload(name + 'Spray' + i, [green, bark]); ob.hide_render = true; sprays.push(ob.data); }
  const tree = fir(rng(seed), sprays, 2.0, name), timber = await tree.timber.upload(name + 'Timber', [bark]);
  const all = bpy.data.collections.new(name);
  for (const ob of [...tree.objects, timber]) { all.objects.link(ob); scene.collection.objects.unlink(ob); }
  return Object.assign(tree, { all });
}
/* `tall` in the ball's units; `slim` narrows it, so it keeps to the edge. */
function stand(tree, name, x, z, tall, slim, turned) {
  const ob = bpy.data.objects.new(name, null); scene.collection.objects.link(ob);
  ob.instance_type = 'COLLECTION'; ob.instance_collection = tree.all;
  const k = tall / 2.04; ob.location = [x, -z, gy(x, z)]; ob.scale = [k * slim, k * slim, k]; ob.rotation_euler = [0, 0, turned];
  return ob;
}
const shown = { wings: [], tree: [], lamp: [] };
const snowy = [await grow('A', 3, 1.0), await grow('B', 5, 0.9)];
[[-0.72, 0.74, 0.62, 0.4], [-0.50, 0.50, 0.68, 2.0], [0.74, 0.66, 0.64, 3.3], [0.52, 0.44, 0.70, 5.1]].forEach(([x, tall, slim, turned], i) => shown.wings.push(stand(snowy[i % 2], 'Wing' + i, x, -0.30, tall, slim, turned)));

/* The Christmas tree: big old-fashioned bulbs, glass balls, a gold star. They go in its collection. */
const xmas = await grow('C', 8, 0.45), R = rng(21);
const lit = bulb('Lit', 0), into = ob => { xmas.all.objects.link(ob); scene.collection.objects.unlink(ob); };
const shiny = [[0.55, 0.02, 0.03], [0.80, 0.50, 0.12], [0.55, 0.02, 0.03], [0.70, 0.72, 0.78]].map((c, i) => material('Ball' + i, [
  ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [...c, 1], Metallic: 0.85, Roughness: 0.18, 'Coat Weight': 0.5 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]));
const bulbs = [];
for (const s of xmas.stations) {
  if (R() > 0.5 || bulbs.some(b => Math.hypot(b[0] - s.P[0], b[1] - s.P[1], b[2] - s.P[2]) < 0.17)) continue;
  bulbs.push(add(s.P, add(mul(s.out, 0.03), [0, 0, 0.02])));
}
bulbs.forEach((P, i) => {
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.022, segments: 12, ring_count: 8, location: P });
  const b = bpy.context.active_object; b.scale = [0.85, 0.85, 1.3]; b.data.shade_smooth(); b.data.materials.append(lit); b.name = 'CBulb' + i; into(b);
});
const balls = [];
for (const t of xmas.tips) {
  if (t.P[2] > 1.75 || balls.some(b => Math.hypot(b[0] - t.P[0], b[1] - t.P[1], b[2] - t.P[2]) < 0.30)) continue;
  balls.push(add(t.P, [0, 0, -0.07]));
}
balls.forEach((P, i) => {
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.048, segments: 24, ring_count: 12, location: P });
  const b = bpy.context.active_object; b.data.shade_smooth(); b.data.materials.append(shiny[i % 4]); b.name = 'CBall' + i; into(b);
});
const star = new Shape(), sz = 2.13, pts = Array.from({ length: 10 }, (_, i) => { const a = Math.PI / 2 + i * Math.PI / 5, r = i % 2 ? 0.06 : 0.15; return [r * Math.cos(a), 0, sz + r * Math.sin(a)]; });
for (let i = 0; i < 10; i++) for (const y of [-0.04, 0.04]) { const a = pts[i], b = pts[(i + 1) % 10], c = [0, y, sz]; star.p.push(...a, ...b, ...c); const k = star.p.length / 3 - 3; star.fv.push(...(y < 0 ? [k, k + 1, k + 2] : [k + 1, k, k + 2])); star.fs.push(3); star.mat.push(0); }
const gold = material('StarGold', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.95, 0.66, 0.22, 1], Metallic: 1, Roughness: 0.22, 'Emission Color': [1, 0.72, 0.30, 1], 'Emission Strength': 0 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
into(await star.upload('CStar', [gold]));
shown.tree.push(stand(xmas, 'Xmas', treeX, -0.10, treeH, 0.86, 1.2));

/* The lamp: a cast iron post, a six-sided lantern of frosted glass, snow on its roof. */
const iron = material('Iron', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.035, 0.04, 0.045, 1], Metallic: 0.5, Roughness: 0.42 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const pane = material('Pane', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [1, 0.88, 0.62, 1], Roughness: 0.6, 'Subsurface Weight': 0.3, 'Emission Color': [1, 0.66, 0.28, 1], 'Emission Strength': 0 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const white = material('Snow', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.88, 0.91, 0.96, 1], Roughness: 0.6, 'Subsurface Weight': 0.5, 'Subsurface Radius': [0.02, 0.03, 0.05] }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const post = new Shape(), h = lampH, lx = lampX, ly = -0.42, lz = gy(lampX, 0.42), at = z => [lx, ly, lz + z * h];
const turnedPost = [[0, 0.070], [0.035, 0.066], [0.05, 0.040], [0.075, 0.034], [0.095, 0.022], [0.12, 0.026], [0.135, 0.018], [0.40, 0.015], [0.66, 0.013], [0.675, 0.024], [0.69, 0.024], [0.70, 0.015], [0.725, 0.020], [0.74, 0.046], [0.75, 0.046]];
for (let i = 0; i + 1 < turnedPost.length; i++) post.tube(at(turnedPost[i][0]), at(turnedPost[i + 1][0]), turnedPost[i][1] * h, turnedPost[i + 1][1] * h, 0, 20);
// The lantern: wider at the top; a bar down each corner, a rim top and bottom, a roof and a finial.
const cage = [0.75, 0.905], wide = [0.046, 0.066], corner = (k, top) => { const a = (k + 0.5) / 6 * 2 * Math.PI, r = wide[top] * h; return [lx + r * Math.sin(a), ly + r * Math.cos(a), lz + cage[top] * h]; };
for (let k = 0; k < 6; k++) {
  post.quad(corner(k, 0), corner(k + 1, 0), corner(k + 1, 1), corner(k, 1), 1);
  post.tube(corner(k, 0), corner(k, 1), 0.0055 * h, 0.0055 * h, 0, 6);
  for (const top of [0, 1]) post.tube(corner(k, top), corner(k + 1, top), 0.006 * h, 0.006 * h, 0, 6);
}
for (const [z0, z1, r0, r1] of [[0.905, 0.915, 0.066, 0.082], [0.915, 0.925, 0.082, 0.078], [0.925, 0.975, 0.078, 0.016], [0.975, 0.99, 0.016, 0.008], [0.99, 1.0, 0.014, 0.014], [1.0, 1.012, 0.014, 0.0]]) post.tube(at(z0), at(z1), r0 * h, r1 * h, 0, 6);
const lampOb = await post.upload('Lamp', [iron, pane]);
for (const p of lampOb.data.polygons) p.use_smooth = false;
bpy.ops.mesh.primitive_uv_sphere_add({ radius: 1, segments: 32, ring_count: 16, location: [lx, ly, lz + 0.945 * h] });
const cap = bpy.context.active_object; cap.name = 'LampSnow'; cap.scale = [0.074 * h, 0.074 * h, 0.036 * h]; cap.data.shade_smooth(); cap.data.materials.append(white);
bpy.ops.mesh.primitive_uv_sphere_add({ radius: 1, segments: 32, ring_count: 16, location: [lx, ly, lz + 0.03 * h] });
const drift = bpy.context.active_object; drift.name = 'FootSnow'; drift.scale = [0.10 * h, 0.10 * h, 0.035 * h]; drift.data.shade_smooth(); drift.data.materials.append(white);
shown.lamp.push(lampOb, cap, drift);

/* Daylight without a sun: sky all round, a soft lamp from the upper left in front. The globe adds
   its own light to these pictures, so they're evenly lit. */
const world = bpy.data.worlds.new('Sky'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background'); sky.inputs.get('Color').default_value = [1, 1, 1, 1]; sky.inputs.get('Strength').default_value = params.sky || 0.9;
const sun = bpy.data.lights.new('Key', 'SUN'); sun.energy = params.sun || 2.6; sun.angle = 0.5;
const sunAt = bpy.data.objects.new('Key', sun); scene.collection.objects.link(sunAt); sunAt.rotation_euler = [0.95, 0, -0.6];

const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam);
scene.collection.objects.link(eye); scene.camera = eye; cam.type = 'ORTHO'; eye.rotation_euler = [Math.PI / 2, 0, 0];
await ba.session.save({ path: params.out + '/theatre.blend' });

const shots = {}, glows = [[lit, 26], [gold, 2.5], [pane, 7]];
for (const pass of ['', '-glow']) {
  if (pass) { sky.inputs.get('Strength').default_value = 0; sunAt.hide_render = true; for (const [m, power] of glows) m.node_tree.nodes.get('Principled BSDF').inputs.get('Emission Strength').default_value = power; }
  for (const L of layers) {
    if (params.only && params.only !== L.name) continue;
    for (const [name, obs] of Object.entries(shown)) for (const ob of obs) ob.hide_render = name !== L.name;
    const [x0, y0, w, hh] = L.rect;
    scene.render.resolution_x = 1024; scene.render.resolution_y = Math.round(1024 * hh / w / 2) * 2;
    cam.ortho_scale = w; eye.location = [x0 + w / 2, -5, y0 + hh / 2];
    shots[L.name + pass] = (await ba.render.frame({ path: `${params.out}/${L.name}${pass}.png`, percentage: params.percentage || 100 })).stats.mean_luma;
  }
}
return { bulbs: bulbs.length, balls: balls.length, sprays: snowy[0].count + snowy[1].count + xmas.count, shots };
