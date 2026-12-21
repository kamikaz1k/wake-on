/* The book's last page: a tree in the snow at dusk, with a crystal star, for trim.sh. Metres.
   params: out (folder), look (one of LOOKS; nordmann if left out), samples, percentage, passes
   (some of base, a, b, c, star, detail; all but detail if left out), lights (the percentage for
   a, b and c, when a look is only being tried: the app's own want them as large as the picture). `detail` renders
   tree-detail.png: the tree alone, `DETAIL` of the picture, at 3840 across, for zooming in.
   Renders tree-base.png (moonlight; bulbs and star dark), tree-light-a/b/c.png (every third bulb
   alone, with what it lights), tree-star.png (the star alone), and writes tree.json: where the
   star and the hooks for ornaments are on the page. */
import bpy from 'bpy';
import { world_to_camera_view } from 'bpy_extras.object_utils';
import { Vector } from 'mathutils';
import { rng, add, sub, mul, norm, cross, turn, dot, Shape, material, wood, bulb, place, cycles } from './fir.js';
import { Plant, SPECIES, foliage, twigs, buds, snow as snowy, conifer, lush, pads } from './conifer.js';

/* The trees to choose from (see `conifer` for what the numbers shape), and the evening each stands in. */
const LOOKS = {
  // A Caucasian fir as it's grown for Christmas: full, glossy, its tiers just showing.
  nordmann: { species: 'nordmann', whorls: 11, wide: 0.34, per: 8, between: 7, year: 0.075, rise: [-0.10, 0.80], tip: 0.9, hang: 0.05, bare: 0.20, taper: 1.0, frost: 0.12, pads: 0,
              moon: 0.75, fill: 5600, sky: 0.55 },
  // A noble fir: open, in clear tiers you can see between to the trunk, blue-grey, a dusting of snow, a harder moon.
  noble: { species: 'noble', whorls: 8, wide: 0.33, per: 7, between: 1, year: 0.085, rise: [-0.04, 0.65], tip: 0.5, hang: 0.0, bare: 0.28, taper: 0.9, frost: 0.45, pads: 0.12,
           moon: 1.5, fill: 4200, sky: 0.45, bulbs: 0.4 },   // bulbs: pale needles and snow throw back far more of their light
  // A spruce after snowfall: its boughs sweep down and up again, the twigs hang, snow lies on every one.
  spruce: { species: 'spruce', whorls: 12, wide: 0.33, per: 8, between: 8, year: 0.06, rise: [-0.32, 0.65], tip: 1.3, hang: 0.25, bare: 0.12, taper: 0.9, frost: 0.85, pads: 0.5,
            moon: 0.9, fill: 6400, sky: 0.75, bulbs: 0.2 },
  // Three fuller than any that grow (see `lush`). As on a card: deep green, close, round-shouldered, many lights.
  storybook: { lush: true, species: 'nordmann', wide: 0.345, tiers: 7, step: 0.46, thick: 1500, droop: 0.50, frost: 0.10, pads: 0, lights: 2.2, moon: 1.5, fill: 11000, sky: 0.65, bulbs: 0.8 },
  // After a fall of snow: the same, every skirt edged in white.
  snowy: { lush: true, species: 'noble', wide: 0.345, tiers: 7, step: 0.50, thick: 1450, droop: 0.50, frost: 0.72, pads: 0.42, lights: 1.8, moon: 0.95, fill: 5200, sky: 0.60, bulbs: 0.28, boughs: 15 },
  // Dressed: broad, with gold ribbon falling round it, berries and cones.
  grand: { lush: true, species: 'nordmann', wide: 0.39, tiers: 6, step: 0.40, thick: 1500, droop: 0.50, taper: 0.92, frost: 0, pads: 0, lights: 2.6, dressed: true, moon: 1.5, fill: 11000, sky: 0.65, bulbs: 0.7 },
  // As one stands in a sitting room: a straight, even cone, fine tips held out level, lights deep inside it too.
  classic: { lush: true, species: 'nordmann', wide: 0.335, tiers: 11, step: 0.16, thick: 2600, size: 0.82, droop: 0.18, taper: 0.88, warm: true, point: true, boughs: 24, frost: 0, pads: 0, deep: true, lights: 3.4, moon: 1.3, fill: 9000, sky: 0.6, bulbs: 0.75 },
  // The same, hung with red and gold glass and clip-on candles.
  parlour: { lush: true, species: 'nordmann', wide: 0.335, tiers: 11, step: 0.16, thick: 2600, size: 0.82, droop: 0.18, taper: 0.88, warm: true, point: true, boughs: 24, frost: 0, pads: 0, deep: true, lights: 3.4, baubles: true, moon: 1.3, fill: 9000, sky: 0.6, bulbs: 0.75 },
};
const look = LOOKS[params.look || 'nordmann'], sp = SPECIES[look.species];
/* The part of the picture the tree is in, for `detail`: left, top, right, bottom, in screen widths from its middle. */
const DETAIL = [-0.48, -0.70, 0.48, 0.58];

const wide = 1.2, tall = 2.17;            // the picture, in screen widths
const W = 1440, H = Math.round(W * tall / wide / 2) * 2, R = rng(11), height = 2.0;
await ba.session.reset({ width: W, height: H, fps: 24 });
const scene = cycles(W, H, params.samples || 160);
scene.render.film_transparent = false;
scene.view_settings.view_transform = 'AgX'; scene.view_settings.look = 'AgX - Medium High Contrast';

const green = foliage(sp, 'Needles', look.frost, 9), bark = twigs(sp), bud = buds(sp), trunk = wood();
// A small sprig each, pointing along x: a leader and its two side shoots. The tree is thousands of them, overlapping.
const sprays = [];
for (let i = 0; i < 7; i++) { const s = new Plant(); s.sprig(rng(40 + i), [0, 0, 0], [1, 0, 0], [0, 0, 1], 0.17, sp, look.lush ? 2 : 1, [0, 0, -1]); const ob = await s.upload('Spray' + i, [green, bark, bud]); ob.hide_render = true; sprays.push(ob.data); }
if (look.pads) look.pads = { share: look.pads, meshes: await pads(R, snowy('Lying'), look.lush ? 6 : 4, look.lush) };

const { timber, tips, stations, count: n } = (look.lush ? lush : conifer)(R, sprays, look, height);
await timber.upload('Timber', [trunk]);

/* Bulbs at the ends of sprays, mostly on the side we see. */
const lit = ['A', 'B', 'C'].map(g => bulb('Bulb' + g, 0)), bulbs = [];
for (const s of stations) {
  if (s.deep && s.out[1] > 0.3) continue;
  if (R() > (s.out[1] < 0.2 ? 0.20 : 0.07) * (s.deep ? 0.6 : 1) * Math.min(1, 1500 / stations.length) * (look.lights || 1)) continue;
  if (bulbs.some(b => Math.hypot(b[0] - s.P[0], b[1] - s.P[1], b[2] - s.P[2]) < (look.lights ? 0.065 : 0.09))) continue;
  bulbs.push(add(s.P, add(mul(s.out, 0.02), [0, 0, 0.012])));
}
bulbs.forEach((P, i) => {
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: look.lush ? 0.0052 : 0.007, segments: 12, ring_count: 6, location: P });
  const b = bpy.context.active_object; b.scale = [0.85, 0.85, 1.4]; b.data.shade_smooth(); b.data.materials.append(lit[i % 3]); b.name = 'Bulb' + i;
});

/* What a dressed tree wears: a wide gold ribbon falling round it in a spiral, waving in and out of the green, and sprigs of berries. */
if (look.dressed) {
  const satin = material('Satin', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.50, 0.25, 0.055, 1], Metallic: 0.7, Roughness: 0.34, 'Sheen Weight': 0.4 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
  const s = new Shape(), N = 1500, loops = 5.2, half = 0.034, pts = [];
  for (let i = 0; i <= N; i++) { const u = 0.04 + 0.88 * i / N, a = loops * 2 * Math.PI * Math.pow(u, 0.9) + 2.2, w = Math.sin(i * 0.13), r = look.wide * height * Math.pow(1 - u, look.taper) * 1.02 + 0.030 + 0.065 * w; pts.push([r * Math.cos(a), r * Math.sin(a), 0.16 + (height - 0.2) * u + 0.040 * Math.cos(i * 0.13 + 0.8)]); }
  pts.forEach((P, i) => { const out = norm([P[0], P[1], 0]), up = norm(add([0, 0, 1], mul(out, -0.45 + 0.55 * Math.cos(i * 0.13)))), k = half * (1 - 0.45 * i / N); s.p.push(...add(P, mul(up, -k)), ...P, ...add(P, mul(up, k))); if (i) { const b = 3 * i, c = b - 3; for (const j of [0, 1]) { s.fv.push(c + j, b + j, b + j + 1, c + j + 1); s.fs.push(4); s.mat.push(0); } } });
  const ob = await s.upload('Ribbon', [satin]); ob.data.shade_smooth();
  const red = material('Berry', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.42, 0.010, 0.012, 1], Roughness: 0.22, 'Coat Weight': 0.8 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.0095, segments: 14, ring_count: 8, location: [0, 0, -5] });
  const one = bpy.context.active_object.data; one.shade_smooth(); one.materials.append(red); let k = 0; const at = [];
  for (const q of stations) { if (R() > 0.12 || at.some(b => Math.hypot(...sub(b, q.P)) < 0.16)) continue; at.push(q.P); for (let j = 0; j < 8; j++) place(one, 'Berry' + k++, add(q.P, [0.034 * (R() - 0.5), 0.034 * (R() - 0.5), 0.034 * (R() - 0.5)]), [1, 0, 0], [0, 0, 1], 0.8 + 0.4 * R()); }
}

/* Red and gold glass among the boughs, and candles clipped upright on them. */
if (look.baubles) {
  const glass = (n, c, metal, rough) => material(n, [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': c, Metallic: metal, Roughness: rough, 'Coat Weight': 1, 'Coat Roughness': 0.03 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
  const kinds = [glass('Red', [0.36, 0.012, 0.016, 1], 0.55, 0.16), glass('RedMatte', [0.30, 0.010, 0.014, 1], 0.2, 0.45), glass('Gold', [0.80, 0.50, 0.17, 1], 1, 0.16), glass('Champagne', [0.86, 0.70, 0.46, 1], 1, 0.32)];
  const balls = kinds.map((m, i) => { bpy.ops.mesh.primitive_uv_sphere_add({ radius: 1, segments: 28, ring_count: 16, location: [0, 0, -5] }); const o = bpy.context.active_object; o.data.shade_smooth(); o.data.materials.append(m); o.hide_render = true; return o.data; });
  const at = [];
  for (const q of stations) {
    if (q.deep || R() > 0.5) continue;
    const z = q.P[2], r = 0.040 + 0.022 * R() * (1 - 0.5 * z / height);
    if (z < 0.2 || z > height - 0.3 || at.some(b => Math.hypot(...sub(b, q.P)) < 0.21)) continue;
    at.push(q.P); place(balls[Math.floor(R() * balls.length)], 'Ball' + at.length, add(q.P, add(mul(q.out, -0.6 * r), [0, 0, -r])), [1, 0, 0], [0, 0, 1], r);
  }
  const wax = material('Wax', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.85, 0.80, 0.68, 1], Roughness: 0.4, 'Subsurface Weight': 0.5, 'Subsurface Radius': [0.3, 0.2, 0.1] }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
  const flame = material('Flame', [['e', 'ShaderNodeEmission', {}, { Color: [1, 0.62, 0.25, 1], Strength: 60 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
  const lit_ = [];
  for (const q of stations) {
    if (q.deep || q.out[1] > -0.2 || R() > 0.3 || q.P[2] < 0.3 || q.P[2] > height - 0.35 || lit_.some(b => Math.hypot(...sub(b, q.P)) < 0.28) || at.some(b => Math.hypot(...sub(b, q.P)) < 0.08)) continue;
    lit_.push(q.P);
    bpy.ops.mesh.primitive_cylinder_add({ radius: 0.0075, depth: 0.06, vertices: 12, location: add(q.P, [0, 0, 0.03]) }); bpy.context.active_object.data.materials.append(wax);
    bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.006, segments: 10, ring_count: 6, location: add(q.P, [0, 0, 0.071]) }); const f = bpy.context.active_object; f.scale = [0.7, 0.7, 1.8]; f.data.materials.append(flame);
  }
}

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
const ground = (x, y) => 0.07 * Math.sin(x * 0.7 + 1) * Math.sin(y * 0.45 + 0.5) + 0.03 * Math.sin(x * 2.1 + y * 1.3) + 0.012 * Math.sin(x * 5.3 - y * 4.1) + 0.09 * Math.exp(-(x * x + y * y) / 0.36) + 0.09 * Math.exp(-(x * x + y * y) / 0.10) + 0.012 * Math.max(0, y - 8) - 0.02;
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
// They belong to things: two firs strung with lights at the wood's edge, either side of ours,
// and a lane of lamps going away behind. Warm, of several strengths, each its own distance off,
// so the lens makes discs that differ a little in size and more in brightness.
const glow = [[1, 0.60, 0.28, 30], [1, 0.72, 0.40, 55], [1, 0.66, 0.34, 95], [1, 0.40, 0.22, 45], [0.6, 0.78, 1, 40]].map((c, i) => material('Glow' + i, [['e', 'ShaderNodeEmission', {}, { Color: [c[0], c[1], c[2], 1], Strength: c[3] }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]));
const lanterns = [];
const lantern = (x, y, z, kind) => {
  bpy.ops.mesh.primitive_ico_sphere_add({ radius: 0.035 + 0.02 * R(), subdivisions: 1, location: [x, y, z] });
  const b = bpy.context.active_object; b.name = 'Lantern' + lanterns.length; b.data.materials.append(glow[kind]); lanterns.push(b);
};
for (const [cx, cy, tall, count] of [[-4.3, 27, 3.6, 22], [4.6, 34, 4.4, 24], [-6.6, 52, 5.5, 14]]) {
  for (let i = 0; i < count; i++) { const u = (i + R()) / count, a = i * 2.4 + R(), r = 0.32 * tall * (1 - u) + 0.05;
    lantern(cx + r * Math.cos(a), cy + r * Math.sin(a), ground(cx, cy) + 0.3 + tall * u, R() < 0.12 ? 3 : Math.floor(R() * 3)); }
}
for (let i = 0; i < 7; i++) { const y = 40 + i * 9, x = 3.4 + (y - 40) * 0.07 + 0.3 * R(); lantern(x, y, ground(x, y) + 2.6, i % 4 === 3 ? 4 : 2); }

/* Dusk: the last blue in the sky, a low moon from the left. */
const world = bpy.data.worlds.new('Dusk'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background');
const wn = world.node_tree;
const tc = wn.nodes.new('ShaderNodeTexCoord'), sep = wn.nodes.new('ShaderNodeSeparateXYZ'), cr = wn.nodes.new('ShaderNodeValToRGB');
wn.links.new(tc.outputs.get('Generated'), sep.inputs.get('Vector')); wn.links.new(sep.outputs.get('Z'), cr.inputs.get('Fac')); wn.links.new(cr.outputs.get('Color'), sky.inputs.get('Color'));
const stops = [[0.0, [0.05, 0.09, 0.20]], [0.50, [0.10, 0.17, 0.36]], [0.56, [0.045, 0.085, 0.23]], [1.0, [0.004, 0.008, 0.035]]];
while (cr.color_ramp.elements.length < stops.length) cr.color_ramp.elements.new(0.5);
stops.forEach(([p, c], i) => { cr.color_ramp.elements[i].position = p; cr.color_ramp.elements[i].color = [...c, 1]; });
sky.inputs.get('Strength').default_value = look.sky;
const moon = bpy.data.lights.new('Moon', 'SUN'); moon.energy = look.moon; moon.color = [0.62, 0.76, 1]; moon.angle = 0.06;
const moonAt = bpy.data.objects.new('Moon', moon); scene.collection.objects.link(moonAt); moonAt.rotation_euler = [1.0, 0, 0.95];
const fill = bpy.data.lights.new('Fill', 'SPOT'); fill.energy = look.fill; fill.spot_size = 0.30; fill.spot_blend = 0.7; fill.shadow_soft_size = 0.6; fill.color = [0.7, 0.82, 1];
// A warm tree is lit as in a room: the lamp in front is warm, the moon weak, and its own lights glow out from inside it.
let hearth = null;
if (look.warm) { fill.color = [1, 0.80, 0.56]; moon.energy *= 0.45; const g = bpy.data.lights.new('Inside', 'POINT'); g.energy = 90; g.color = [1, 0.70, 0.38]; g.shadow_soft_size = 0.5; hearth = bpy.data.objects.new('Inside', g); scene.collection.objects.link(hearth); hearth.location = [0, 0.05, 0.7]; }
const fillAt = bpy.data.objects.new('Fill', fill); scene.collection.objects.link(fillAt); fillAt.location = [-3.5, -8, 4.2]; fillAt.rotation_euler = Vector([0, 0, 1.15]).sub(fillAt.location).to_track_quat('-Z', 'Y').to_euler();

/* The camera: the trunk's foot and the star's place fall where StoryStage hangs things. */
const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam);
scene.collection.objects.link(eye); scene.camera = eye;
eye.location = [0, -9, 1.1];
cam.sensor_fit = 'VERTICAL'; cam.sensor_height = 36; cam.lens = 82; cam.clip_end = 300;
eye.rotation_euler = Vector([0, 0, 0.92]).sub(eye.location).to_track_quat('-Z', 'Y').to_euler();
// Sharp where the ornaments hang, on the side towards us.
cam.dof.use_dof = true; cam.dof.focus_distance = 8.6; cam.dof.aperture_fstop = 1.8;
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
// And, where no bough ends, twigs on the side towards us.
const shell = stations.filter(t => t.out[1] < -0.5 && t.P[1] < -0.45 * Math.hypot(t.P[0], t.P[1]) && Math.hypot(t.P[0], t.P[1]) > 0.2 && t.P[2] < height - 0.3).map(t => ({ at: see(t.P), P: t.P }));
const hooks = [];
for (const apart of [0.15, 0.13]) for (const from of [front, shell]) for (const row of [0.32, 0.20, 0.06, -0.08, -0.22, -0.36]) {
  const near = from.filter(f => Math.abs(f.at[1] - row) < 0.07).sort((a, b) => a.at[0] - b.at[0]);
  for (const f of near) if (hooks.length < 18 && !hooks.some(h => Math.hypot(h.at[0] - f.at[0], h.at[1] - f.at[1]) < apart)) hooks.push(f);
}
// From the bottom row up, as the first tree had them.
hooks.sort((a, b) => Math.round((b.at[1] - a.at[1]) / 0.1) || a.at[0] - b.at[0]);
// Clothed all over, a full cone can be hung anywhere: in even rows from the hem to near the top, every
// fourth place for a snowflake (StoryStage.treeSpots).
const ROWS = [[-0.3, 0.285], [-0.1, 0.3], [0.1, 0.285], [0.32, 0.155], [0.3, 0.29], [-0.195, 0.14], [-0.005, 0.15], [-0.335, 0.15], [0.185, 0.14], [-0.125, -0.005], [0.04, 0.01], [-0.255, 0.01], [0.195, -0.01], [-0.065, -0.16], [0.1, -0.15], [0.02, -0.29]];
const info = { look: params.look || 'nordmann', detail: DETAIL, wide, tall, star: see([0, 0, sz]), foot: see([0, 0, 0]), hooks: look.point ? ROWS : hooks.map(h => h.at.map(v => +v.toFixed(4))), bulbs: bulbs.length, sprays: n, lens: cam.lens };
fs.write('looks/tree-' + info.look + '.json', JSON.stringify(info));

await ba.session.save({ path: params.out + '/tree.blend' });
const pct = params.percentage || 100, shots = {}, wanted = params.passes || ['base', 'a', 'b', 'c', 'star'];
// Everything lit at once: only to judge a look by.
if (wanted.includes('draft')) {
  const p = m => m.node_tree.nodes.get('Principled BSDF').inputs.get('Emission Strength'), e = crystal.node_tree.nodes.get('Emission').inputs.get('Strength');
  lit.forEach(m => { p(m).default_value = 38 * (look.bulbs ?? 1); }); e.default_value = 3;
  shots.draft = (await ba.render.frame({ path: params.out + '/tree-draft.png', percentage: pct })).stats;
  lit.forEach(m => { p(m).default_value = 0; }); e.default_value = 0;
}
// The app puts on the top whichever was chosen.
const tops = scene.objects.get('Star'); tops.hide_render = true;
if (wanted.includes('base')) shots.base = (await ba.render.frame({ path: params.out + '/tree-base.png', percentage: pct })).stats;
if (wanted.includes('detail')) {
  // Only that part of the picture, as many times finer as makes it 3840 across.
  const r = scene.render, across = (DETAIL[2] - DETAIL[0]) / wide, full = Math.round(3840 / across / 2) * 2;
  r.resolution_x = full; r.resolution_y = Math.round(full * tall / wide / 2) * 2; r.use_border = true; r.use_crop_to_border = true;
  r.border_min_x = (DETAIL[0] + wide / 2) / wide; r.border_max_x = (DETAIL[2] + wide / 2) / wide; r.border_min_y = 1 - (DETAIL[3] + tall / 2) / tall; r.border_max_y = 1 - (DETAIL[1] + tall / 2) / tall;
  shots.detail = (await ba.render.frame({ path: params.out + '/tree-detail.png', percentage: pct })).stats;
  r.use_border = false; r.use_crop_to_border = false; r.resolution_x = W; r.resolution_y = H;
}
moonAt.hide_render = true; fillAt.hide_render = true; if (hearth) hearth.hide_render = true; sky.inputs.get('Strength').default_value = 0;
for (const l of lanterns) l.hide_render = true;
scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None';
const power = m => m.node_tree.nodes.get('Principled BSDF').inputs.get('Emission Strength');
for (let g = 0; g < 3; g++) {
  if (!wanted.includes('abc'[g])) continue;
  lit.forEach((m, i) => { power(m).default_value = i === g ? 55 * (look.bulbs ?? 1) : 0; });
  shots['abc'[g]] = (await ba.render.frame({ path: params.out + '/tree-light-' + 'abc'[g] + '.png', percentage: params.lights || pct })).stats;
}
lit.forEach(m => { power(m).default_value = 0; });
crystal.node_tree.nodes.get('Emission').inputs.get('Strength').default_value = 5;
tops.hide_render = false;
if (wanted.includes('star')) shots.star = (await ba.render.frame({ path: params.out + '/tree-star.png', percentage: pct / 2 })).stats;
return { info, shots };
