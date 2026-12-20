/* The five ornaments a photo can hang in, for pack.js: each as a picture with a plain print where
   the photo goes, so the phone only has to put the photo in. Path-traced once, in a room of
   windows, lamps and pale cards that leaves clear glass clear and gives cut stones something to
   catch. params: out (folder), samples, only (a name).
   For each of glass, crystal, medallion, jewelled, silvered, 528 x 672 (2.2 by 2.8 radii, the
   middle 1.1 above the foot): <name>-gold.png and <name>-silver.png with the print black,
   <name>-white.png with it pale; crystal-normal.png, the facets' normals. Writes ornaments.json:
   where each one's thread ties on. Lengths: an ornament is built with radius 1 and made 0.11. */
import bpy from 'bpy';
import { Vector } from 'mathutils';
import { rng, add, mul, norm, Shape, material, place, cycles } from './fir.js';

const W = 528, H = 672, size = 0.11, names = ['glass', 'crystal', 'medallion', 'jewelled', 'silvered'];
let R = rng(41);
await ba.session.reset({ width: W, height: H, fps: 24 });
const scene = cycles(W, H, params.samples || 256);
scene.cycles.film_transparent_glass = true;
scene.cycles.max_bounces = 32; scene.cycles.transmission_bounces = 32; scene.cycles.glossy_bounces = 16; scene.cycles.transparent_max_bounces = 32;
scene.cycles.caustics_refractive = true; scene.cycles.caustics_reflective = true; scene.cycles.sample_clamp_indirect = 12;
scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None';

/* Materials. */
const solid = (name, c, o) => material(name, [['b', 'ShaderNodeBsdfPrincipled', {}, Object.assign({ 'Base Color': [...c, 1] }, o)], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const glassOf = (name, ior, colour = [1, 1, 1, 1]) => material(name, [['g', 'ShaderNodeBsdfGlass', {}, { IOR: ior, Roughness: 0, Color: colour }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'g.BSDF' }]]);
/* Cut crystal splits light: red, green and blue each bend their own way (more than the real
   thing, so it shows at this size). */
const cut = (name, ior, spread) => material(name, [['r', 'ShaderNodeBsdfGlass', {}, { IOR: ior - spread, Roughness: 0, Color: [1, 0, 0, 1] }], ['g', 'ShaderNodeBsdfGlass', {}, { IOR: ior, Roughness: 0, Color: [0, 1, 0, 1] }],
  ['b', 'ShaderNodeBsdfGlass', {}, { IOR: ior + spread, Roughness: 0, Color: [0, 0, 1, 1] }], ['rg', 'ShaderNodeAddShader', {}, { 0: 'r.BSDF', 1: 'g.BSDF' }], ['all', 'ShaderNodeAddShader', {}, { 0: 'rg.Shader', 1: 'b.BSDF' }],
  ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'all.Shader' }]]);
const glass = glassOf('Blown', 1.5), crystal = cut('Crystal', 1.56, 0.022), gold = solid('Gold', [1, 0.70, 0.28], { Metallic: 1, Roughness: 0.16 });
const brilliant = cut('Brilliant', 1.80, 0.045), foil = solid('Foil', [0.97, 0.97, 0.98], { Metallic: 1, Roughness: 0.03 });
// Chips: cut crystal with a little milk in it, so a heap of them is bright in any room.
const stoneGlass = material('Stone', [['r', 'ShaderNodeBsdfGlass', {}, { IOR: 1.60, Roughness: 0, Color: [1, 0, 0, 1] }], ['g', 'ShaderNodeBsdfGlass', {}, { IOR: 1.62, Roughness: 0, Color: [0, 1, 0, 1] }],
  ['b', 'ShaderNodeBsdfGlass', {}, { IOR: 1.64, Roughness: 0, Color: [0, 0, 1, 1] }], ['rg', 'ShaderNodeAddShader', {}, { 0: 'r.BSDF', 1: 'g.BSDF' }], ['all', 'ShaderNodeAddShader', {}, { 0: 'rg.Shader', 1: 'b.BSDF' }],
  ['d', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.95, 0.97, 1, 1], Roughness: 0.25 }], ['m', 'ShaderNodeMixShader', {}, { Fac: params.milk ?? 0.22, 1: 'all.Shader', 2: 'd.BSDF' }],
  ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'm.Shader' }]]);
/* Where the photo goes there's a plain print: black in one picture, pale in another, and the
   difference between the two is the light that falls on it, through whatever is before it. */
const prints = [];
function photo(file, r, o = {}) {
  const m = solid('Print' + prints.length, [0, 0, 0], { Roughness: o.rough ?? 0.35, 'Coat Weight': o.coat ?? 0, 'Coat Roughness': 0.03 });
  prints.push(m); return m;
}

/* Meshes with shared corners. `lathe`: an outline of [radius, height] turned round z; `sides`
   few and `flat` for cut facets; `wave(a)` scales the radius round it. */
async function lathe(name, outline, mats, o = {}) {
  const s = new Shape(), n = outline.length, around = o.sides || 96;
  for (let j = 0; j < n; j++) for (let i = 0; i < around; i++) { const a = (i + (o.half ? 0.5 * (j % 2) : 0)) / around * 2 * Math.PI, r = outline[j][0] * (o.wave ? o.wave(a) : 1); s.p.push(r * Math.cos(a), r * Math.sin(a), outline[j][1]); }
  for (let j = 0; j + 1 < n; j++) for (let i = 0; i < around; i++) {
    const k = (i + 1) % around, a = j * around + i, b = j * around + k, c = (j + 1) * around + k, d = (j + 1) * around + i;
    const mat = o.back && j >= n - 1 - o.back ? 1 : 0;   // the last `back` rings in the second material
    if (o.half) { if (j % 2 === 0) { s.fv.push(a, b, d, b, c, d); } else { s.fv.push(a, b, c, a, c, d); } s.fs.push(3, 3); s.mat.push(mat, mat); }
    else { s.fv.push(a, b, c, d); s.fs.push(4); s.mat.push(mat); }
  }
  const ob = await s.upload(name, mats);
  if (!o.flat) ob.data.shade_smooth();
  return ob;
}
const faceUs = ob => { ob.rotation_euler = [Math.PI / 2, 0, 0]; return ob; };   // its z towards the camera, its y up
const torus = (name, major, minor, loc, rot, mat) => { bpy.ops.mesh.primitive_torus_add({ major_radius: major, minor_radius: minor, major_segments: 64, minor_segments: 16, location: loc, rotation: rot }); const o = bpy.context.active_object; o.name = name; o.data.shade_smooth(); o.data.materials.append(mat); return o; };
const rod = (name, radius, from, to, mat) => { bpy.ops.mesh.primitive_cylinder_add({ radius, depth: to - from, vertices: 12, location: [0, 0, (from + to) / 2] }); const o = bpy.context.active_object; o.name = name; o.data.shade_smooth(); o.data.materials.append(mat); return o; };
const any = () => norm([R() - 0.5, R() - 0.5, R() - 0.5]);

/* Parts several designs share. */
async function blownBall(mat, thick = 0.02) {
  const outline = [];
  for (let i = 0; i <= 80; i++) { const a = Math.PI - (Math.PI - 0.22) * i / 80; outline.push([Math.max(Math.sin(a), 1e-4), Math.cos(a)]); }
  for (let i = 1; i <= 16; i++) { const u = i / 16, k = u * u * (3 - 2 * u); outline.push([0.218 + (0.075 - 0.218) * Math.pow(k, 0.7), 0.976 + 0.20 * u]); }
  outline.push([0.075, 1.22], [0.082, 1.245], [0.10, 1.27], [0.10, 1.30], [0.075, 1.33], [0.03, 1.345], [1e-4, 1.348]);
  const ball = await lathe('Ball', outline, [mat], { sides: 128 });
  const shell = ball.modifiers.new('Shell', 'SOLIDIFY'); shell.thickness = thick; shell.offset = -1;
  torus('Eye', 0.07, 0.026, [0, 0, 1.40], [0, Math.PI / 2, 0], glass);
  torus('Ring', 0.105, 0.0125, [0.012, 0, 1.445], [Math.PI / 2 - 0.25, 0.12, 0.5], gold);
  return 1.54;
}
/* A ridged metal cap with a wire loop, on a ball's crown at height `z`. */
async function cap(z, r = 0.21) {
  await lathe('Cap', [[1e-4, z + 0.20], [r * 0.5, z + 0.20], [r * 0.9, z + 0.17], [r, z + 0.13], [r, z + 0.02], [r * 1.08, z - 0.01], [r * 1.08, z - 0.04], [r * 0.9, z - 0.05]], [gold], { sides: 96, wave: a => 1 + 0.035 * Math.cos(16 * a) });
  torus('Loop', 0.075, 0.012, [0, 0, z + 0.25], [Math.PI / 2, 0, 0.3], gold);
  torus('Ring', 0.105, 0.0125, [0.012, 0, z + 0.36], [Math.PI / 2 - 0.2, 0.12, 1.3], gold);
  return z + 0.455;
}
let stone = null;
function chips(count, top, least, most) {
  if (!stone) { bpy.ops.mesh.primitive_ico_sphere_add({ subdivisions: 1, radius: 1, location: [0, 0, -50] }); stone = bpy.context.active_object; stone.name = 'Chip'; stone.data.materials.append(stoneGlass); stone.hide_render = true; }
  let made = 0;
  const heap = (x, y) => top + 0.05 * Math.sin(3.1 * x + 1) * Math.cos(2.6 * y) + 0.03 * Math.sin(7 * x - 3 * y) + 0.13 * (x * x + y * y);
  for (let tries = 0; tries < 60000 && made < count; tries++) {
    const x = (R() * 2 - 1) * 0.85, y = (R() * 2 - 1) * 0.85, rho2 = x * x + y * y; if (rho2 > 0.90) continue;
    const floor = -Math.sqrt(0.92 - rho2) + 0.03, z = floor + (heap(x, y) - floor) * R(); if (z <= floor || z > heap(x, y)) continue;
    place(stone.data, 'Chip', [x, y, z], any(), any(), least + (most - least) * R() * R()); made++;
  }
}
/* A round print or plate facing us at depth `y`: `bulge` domes it. */
async function disc(name, file, r, y, z, o = {}) {
  const outline = [[1e-4, (o.bulge || 0)]];
  for (let i = 1; i <= 24; i++) { const u = i / 24; outline.push([r * u, (o.bulge || 0) * (1 - u * u)]); }
  outline.push([r, -(o.thick || 0.02)], [1e-4, -(o.thick || 0.02)]);
  const ob = faceUs(await lathe(name, outline, [photo(file, r, o)], { sides: 96 })); ob.location = [0, y, z]; return ob;
}

/* The designs. Each is built at the origin with radius 1, z up, the camera towards -y, and
   returns the height its thread ties on at. */
const designs = {
  // 1. Thin blown glass, the photo a round card standing in a heap of cut chips.
  async glass(file) {
    const top = await blownBall(glass);
    chips(900, -0.60, 0.030, 0.066);
    for (let i = 0, n = 0; i < 400 && n < 30; i++) { const a = R() * 2 * Math.PI, z = -0.55 + 0.85 * R() * R(), r = Math.sqrt(1 - z * z) * 0.94; if (Math.hypot(r * Math.cos(a), z + 0.05) < 0.78) continue; n++; place(stone.data, 'Chip', [r * Math.cos(a), r * Math.sin(a), z], any(), any(), 0.022 + 0.016 * R()); }
    await disc('Print', file, 0.66, 0.0, 0.02, { rough: 0.5, thick: 0.03 });
    return top;
  },
  // 2. A ball of cut crystal: a flat window before the photo, rings of facets round it.
  async crystal(file) {
    const tilts = [29, 43, 57, 71, 85, 95, 109, 123, 137, 151], outline = [[1e-4, 0.875]];
    for (const t of tilts) { const a = t * Math.PI / 180; outline.push([Math.sin(a) / Math.cos(Math.PI / 16), Math.max(Math.min(Math.cos(a), 0.875), -0.875)]); }
    outline.push([1e-4, -0.875]);
    outline[1][0] = Math.sin(29 * Math.PI / 180); outline[outline.length - 2][0] = Math.sin(29 * Math.PI / 180);
    faceUs(await lathe('Cut', outline, [crystal], { sides: 16, half: true, flat: true }));
    await disc('Print', file, 0.70, 0.12, 0, { rough: 0.4, thick: 0.02 });
    return cap(0.93, 0.24);   // (the phone adds what the facets mirror of its room, from their normals)
  },
  // 3. Blown glass with an enamel medallion hanging inside: domed, glazed, in a gold rim.
  async medallion(file) {
    const top = await blownBall(glass);
    chips(420, -0.76, 0.026, 0.05);
    const tilt = 0, m = await disc('Enamel', file, 0.62, 0, -0.04, { bulge: 0.07, rough: 0.18, coat: 1, thick: 0.01 });
    const back = faceUs(await lathe('Back', [[1e-4, -0.012], [0.65, -0.012], [0.67, -0.03], [0.65, -0.06], [1e-4, -0.06]], [gold], { sides: 96 })); back.location = [0, 0, -0.04];
    const rim = torus('Rim', 0.635, 0.035, [0, 0, -0.04], [Math.PI / 2, 0, 0], gold), loop = torus('Bail', 0.05, 0.012, [0, 0, 0.64], [Math.PI / 2, 0, Math.PI / 2], gold);
    for (const o of [m, back, rim, loop]) { o.rotation_euler = [o.rotation_euler[0], o.rotation_euler[1], o.rotation_euler[2] + tilt]; }
    rod('Wire', 0.006, 0.68, 1.0, gold);
    return top;
  },
  // 4. A pavé frame: the photo under a domed lens, ringed with small cut stones on gold.
  async jewelled(file) {
    faceUs(await lathe('Plate', [[1e-4, -0.07], [0.96, -0.07], [1.0, -0.03], [1.0, 0.03], [0.965, 0.055], [0.78, 0.055], [0.745, 0.02], [1e-4, 0.02]], [gold], { sides: 128 }));
    await disc('Print', file, 0.745, -0.022, 0, { rough: 0.4, thick: 0.004 });
    const dome = [[1e-4, 0.20]]; for (let i = 1; i <= 24; i++) { const u = i / 24; dome.push([0.74 * u, 0.03 + 0.17 * Math.sqrt(1 - u * u * 0.97)]); } dome.push([0.74, 0.027], [1e-4, 0.027]);
    faceUs(await lathe('Lens', dome, [glass], { sides: 128 }));
    // Brilliants, girdle to girdle, standing proud of the gold on small claws; foiled behind, as
    // paste stones are, so they flash.
    const gem = await lathe('Gem', [[1e-4, 0.44], [0.46, 0.44], [1, 0.08], [1, 0.02], [1e-4, -0.86]], [brilliant, foil], { sides: 8, flat: true, back: 1 }); gem.hide_render = true; gem.location = [0, 0, -60];
    bpy.ops.mesh.primitive_uv_sphere_add({ radius: 1, segments: 12, ring_count: 6, location: [0, 0, -62] }); const claw = bpy.context.active_object; claw.data.shade_smooth(); claw.data.materials.append(gold); claw.hide_render = true;
    const count = 31, ringR = 0.872, gemR = Math.PI * ringR / count * 0.99;
    for (let i = 0; i < count; i++) { const a = i / count * 2 * Math.PI, h = (i + 0.5) / count * 2 * Math.PI;
      // Each a little askew, as set by hand: no two flash alike.
      gems.objects.link(place(gem.data, 'Gem', [ringR * Math.cos(a), -0.115, ringR * Math.sin(a)], [Math.cos(a + 0.4 + R()), 0, Math.sin(a + 0.4 + R())], norm([0.26 * (R() - 0.5), -1, 0.26 * (R() - 0.5)]), gemR));
      for (const k of [-1, 1]) place(claw.data, 'Claw', [(ringR + k * 0.072) * Math.cos(h), -0.128, (ringR + k * 0.072) * Math.sin(h)], [1, 0, 0], [0, 0, 1], 0.017); }
    torus('Bail', 0.07, 0.018, [0, 0, 1.06], [0, Math.PI / 2, 0], gold);
    torus('Ring', 0.105, 0.0125, [0.01, 0, 1.19], [Math.PI / 2 - 0.2, 0.1, 0.4], gold);
    return 1.285;
  },
  // 5. Mercury glass: an old silvered ball, mottled, with a clear round window on the photo.
  async silvered(file) {
    const silvered = material('Mercury', [['tc', 'ShaderNodeTexCoord', {}, {}], ['xyz', 'ShaderNodeSeparateXYZ', {}, { Vector: 'tc.Object' }],
      ['win', 'ShaderNodeMath', { operation: 'LESS_THAN' }, { 0: 'xyz.Y', 1: -0.80 }],
      ['n', 'ShaderNodeTexNoise', {}, { Vector: 'tc.Object', Scale: 9, Detail: 6, Roughness: 0.65 }], ['n2', 'ShaderNodeTexNoise', {}, { Vector: 'tc.Object', Scale: 60, Detail: 3 }],
      ['rough', 'ShaderNodeMapRange', {}, { Value: 'n.Fac', 'From Min': 0.35, 'From Max': 0.75, 'To Min': 0.02, 'To Max': 0.22 }],
      ['spot', 'ShaderNodeMapRange', {}, { Value: 'n2.Fac', 'From Min': 0.66, 'From Max': 0.74, 'To Min': 0, 'To Max': 1 }],
      ['col', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'spot.Result', A: [0.93, 0.92, 0.89, 1], B: [0.32, 0.29, 0.24, 1] }],
      ['metal', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'col.Result', Metallic: 1, Roughness: 'rough.Result' }], ['g', 'ShaderNodeBsdfGlass', {}, { IOR: 1.5, Roughness: 0 }],
      // The phone draws the silver, mirroring its own room: to the camera it's a hole here, to the light inside a mirror.
      ['lp', 'ShaderNodeLightPath', {}, {}], ['hole', 'ShaderNodeHoldout', {}, {}], ['m', 'ShaderNodeMixShader', {}, { Fac: 'lp.Is Camera Ray', 1: 'metal.BSDF', 2: 'hole.Holdout' }],
      ['mix', 'ShaderNodeMixShader', {}, { Fac: 'win.Value', 1: 'm.Shader', 2: 'g.BSDF' }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'mix.Shader' }]]);
    const outline = []; for (let i = 0; i <= 96; i++) { const a = Math.PI * (1 - i / 96); outline.push([Math.max(Math.sin(a), 1e-4), Math.cos(a)]); }
    const ball = await lathe('Ball', outline, [silvered], { sides: 128 });
    const shell = ball.modifiers.new('Shell', 'SOLIDIFY'); shell.thickness = 0.02; shell.offset = -1;
    torus('Bezel', 0.605, 0.022, [0, -0.805, 0], [Math.PI / 2, 0, 0], gold);
    await disc('Print', file, 0.72, -0.66, 0, { rough: 0.4, thick: 0.01 });
    return cap(0.95, 0.23);
  },
};


/* A room to mirror, none of it in the picture or straight behind the camera. */
const lampGlow = material('Lamp', [['o', 'ShaderNodeObjectInfo', {}, {}], ['hue', 'ShaderNodeMapRange', {}, { Value: 'o.Random', 'From Min': 0, 'From Max': 1, 'To Min': 0.44, 'To Max': 0.56 }],
  ['h', 'ShaderNodeHueSaturation', {}, { Hue: 'hue.Result', Saturation: 1, Value: 1, Color: [1, 0.82, 0.62, 1] }], ['bright', 'ShaderNodeMapRange', {}, { Value: 'o.Random', 'From Min': 0, 'From Max': 1, 'To Min': 0.3, 'To Max': 1.7 }],
  ['s', 'ShaderNodeMath', { operation: 'MULTIPLY' }, { 0: 'bright.Result', 1: params.lamps ?? 22 }], ['e', 'ShaderNodeEmission', {}, { Color: 'h.Color', Strength: 's.Value' }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
const L = rng(9);
for (let i = 0; i < 260; i++) {
  const d = norm([L() * 2 - 1, L() * 2 - 1, L() * 2 - 1]), P = mul(d, 2.2 + 1.2 * L());
  if (d[1] < -0.62 || (d[1] > 0 && Math.abs(P[0]) < 0.2 && Math.abs(P[2]) < 0.25)) continue;
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.012 + 0.022 * L(), segments: 16, ring_count: 8, location: P }); bpy.context.active_object.data.materials.append(lampGlow);
}
/* Stones are cut to send light back the way it came, and the lamps keep clear of the camera so
   no print mirrors one: these few, round the camera, shine on the stones alone. */
const gems = bpy.data.collections.new('Gems');
const gemGlow = material('GemLamp', [['e', 'ShaderNodeEmission', {}, { Color: [1, 0.95, 0.88, 1], Strength: 160 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
for (let i = 0; i < 110; i++) {
  const t = 0.10 + 0.75 * L(), a = L() * 2 * Math.PI, P = mul(norm([Math.sin(t) * Math.cos(a), -Math.cos(t), Math.sin(t) * Math.sin(a)]), 2.4 + L());
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.010 + 0.016 * L(), segments: 12, ring_count: 6, location: P }); const o = bpy.context.active_object; o.data.materials.append(gemGlow);
  o.light_linking.receiver_collection = gems;
}
const cardGlow = material('Card', [['e', 'ShaderNodeEmission', {}, { Color: [1, 0.98, 0.95, 1], Strength: params.cards ?? 0.9 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
for (const [loc, rot, w] of [[[-3.2, 0.5, -0.2], [0, Math.PI / 2, 0], 2.6], [[3.2, 0.5, -0.2], [0, -Math.PI / 2, 0], 2.6], [[0, 0.4, 2.9], [Math.PI, 0, 0], 3], [[0, 1.2, -2.6], [0, 0, 0], 3]]) {
  bpy.ops.mesh.primitive_plane_add({ size: w, location: loc, rotation: rot }); bpy.context.active_object.data.materials.append(cardGlow); }
const light = (name, power, w, h, loc, aim = [0, 0, 0]) => {
  const l = bpy.data.lights.new(name, 'AREA'); l.shape = 'RECTANGLE'; l.size = w; l.size_y = h; l.energy = power;
  const ob = bpy.data.objects.new(name, l); scene.collection.objects.link(ob); ob.location = loc;
  ob.rotation_euler = Vector(aim).sub(ob.location).to_track_quat('-Z', 'Y').to_euler(); return l;
};
light('WindowA', 130, 0.6, 1.3, [-2.3, -0.6, 2.2]); light('WindowB', 90, 0.6, 1.3, [-1.9, -1.2, 2.9]); light('WindowC', 50, 0.5, 1.2, [2.5, -0.4, 2.0]); light('Ceiling', 80, 3, 3, [0.3, -0.6, 3.0]);
const world = bpy.data.worlds.new('Room'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background').inputs; sky.get('Color').default_value = [0.62, 0.64, 0.68, 1]; sky.get('Strength').default_value = params.sky ?? 0.22;
const cam = bpy.data.cameras.new('Cam'), view = bpy.data.objects.new('Cam', cam); scene.collection.objects.link(view); scene.camera = view;
cam.type = 'ORTHO'; cam.sensor_fit = 'HORIZONTAL'; cam.ortho_scale = 2.2 * size; view.location = [0, -2, 0.3 * size]; view.rotation_euler = [Math.PI / 2, 0, 0];

const normals = material('Normals', [['geo', 'ShaderNodeNewGeometry', {}, {}], ['v', 'ShaderNodeVectorMath', { operation: 'MULTIPLY_ADD' }, { 0: 'geo.Normal', 1: [0.5, 0.5, 0.5], 2: [0.5, 0.5, 0.5] }],
  ['e', 'ShaderNodeEmission', {}, { Color: 'v.Vector', Strength: 1 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
const metalColour = gold.node_tree.nodes.get('Principled BSDF').inputs.get('Base Color'), eyes = {}, shots = {}, holders = {};
for (const name of names) {
  if (params.only && params.only !== name) continue;
  R = rng(41 + names.indexOf(name));
  const before = new Set(Array.from(bpy.data.objects).map(o => o.name)), first = prints.length;
  eyes[name] = await designs[name]();
  bpy.ops.object.empty_add({ location: [0, 0, 0] });
  const holder = bpy.context.active_object; holder.name = 'Ornament ' + name;
  const parts = Array.from(bpy.data.objects).filter(o => !before.has(o.name) && o !== holder && !o.hide_render);
  for (const o of parts) o.parent = holder;
  holder.scale = [size, size, size]; holders[name] = { parts, prints: prints.slice(first) };
  for (const o of parts) o.hide_render = true;
}
await ba.session.save({ path: params.out + '/ornaments.blend' });
for (const name of Object.keys(holders)) {
  const h = holders[name], paper = v => { for (const m of h.prints) m.node_tree.nodes.get('Principled BSDF').inputs.get('Base Color').default_value = [v, v, v, 1]; };
  for (const o of h.parts) o.hide_render = false;
  for (const [shot, metal, v] of [['gold', [1, 0.70, 0.28, 1], 0], ['silver', [0.93, 0.94, 0.96, 1], 0], ['white', [1, 0.70, 0.28, 1], 0.8]]) {
    metalColour.default_value = metal; paper(v);
    shots[name + '-' + shot] = (await ba.render.frame({ path: `${params.out}/${name}-${shot}.png` })).stats.mean_luma;
  }
  if (name === 'crystal') {
    bpy.context.view_layer.material_override = normals; scene.cycles.samples = 16;
    await ba.render.frame({ path: `${params.out}/crystal-normal.png` });
    bpy.context.view_layer.material_override = null; scene.cycles.samples = params.samples || 256;
  }
  for (const o of h.parts) o.hide_render = true;
}
if (!params.only) fs.write('ornaments.json', JSON.stringify({ eye: eyes }));
return { eyes, shots };
