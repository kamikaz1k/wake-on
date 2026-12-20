/* Ornament designs as finished stills, to choose from: one design, three of it hung under the
   garland at different depths, in a dark warm room and in a pale one, through a real aperture.
   Everything is path-traced as it stands: the room lights it, the glass bends what's behind it.
   params: option (1…6), out (folder), photos (folder with face.png, w2.jpg, w0.jpg), samples,
   percentage, only ('dark' | 'pale' | 'depth').
   Writes dark.png and pale.png (1200 x 1500, the middle one close) and depth.png (1800 x 900).
   Lengths are metres; an ornament is built with radius 1 and made 0.11. */
import bpy from 'bpy';
import { Vector } from 'mathutils';
import { rng, add, mul, norm, cross, turn, Shape, material, needles, ramp, greens, wood, bulb, place, cycles } from '../fir.js';

const option = params.option || 1, R = rng(40 + option), size = 0.11;
await ba.session.reset({ width: 1200, height: 1500, fps: 24 });
const scene = cycles(1200, 1500, params.samples || 256);
scene.render.film_transparent = false; scene.render.image_settings.color_mode = 'RGB';
scene.cycles.max_bounces = 32; scene.cycles.transmission_bounces = 32; scene.cycles.glossy_bounces = 16; scene.cycles.transparent_max_bounces = 32;
scene.cycles.caustics_refractive = true; scene.cycles.caustics_reflective = true; scene.cycles.sample_clamp_indirect = 12;
scene.view_settings.view_transform = 'AgX'; scene.view_settings.look = 'AgX - Medium High Contrast';

/* Materials. */
const solid = (name, c, o) => material(name, [['b', 'ShaderNodeBsdfPrincipled', {}, Object.assign({ 'Base Color': [...c, 1] }, o)], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const glassOf = (name, ior, colour = [1, 1, 1, 1]) => material(name, [['g', 'ShaderNodeBsdfGlass', {}, { IOR: ior, Roughness: 0, Color: colour }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'g.BSDF' }]]);
/* Cut crystal splits light: red, green and blue each bend their own way (more than the real
   thing, so it shows at this size). */
const cut = (name, ior, spread) => material(name, [['r', 'ShaderNodeBsdfGlass', {}, { IOR: ior - spread, Roughness: 0, Color: [1, 0, 0, 1] }], ['g', 'ShaderNodeBsdfGlass', {}, { IOR: ior, Roughness: 0, Color: [0, 1, 0, 1] }],
  ['b', 'ShaderNodeBsdfGlass', {}, { IOR: ior + spread, Roughness: 0, Color: [0, 0, 1, 1] }], ['rg', 'ShaderNodeAddShader', {}, { 0: 'r.BSDF', 1: 'g.BSDF' }], ['all', 'ShaderNodeAddShader', {}, { 0: 'rg.Shader', 1: 'b.BSDF' }],
  ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'all.Shader' }]]);
const glass = glassOf('Blown', 1.5), crystal = cut('Crystal', 1.56, 0.022), gold = solid('Gold', [1, 0.70, 0.28], { Metallic: 1, Roughness: 0.16 });
const stoneGlass = cut('Stone', 1.62, 0.02), brilliant = cut('Brilliant', 1.80, 0.045);
/* A photo on whatever is drawn in its own x and y, `r` to the edge; the middle square of it. */
const pictures = {};
function photo(file, r, o = {}) {
  const img = pictures[file] || (pictures[file] = bpy.data.images.load(params.photos + '/' + file)), w = img.size[0], h = img.size[1], m = Math.min(w, h);
  return material('Photo ' + file + r, [['tc', 'ShaderNodeTexCoord', {}, {}],
    ['map', 'ShaderNodeMapping', {}, { Vector: 'tc.Object', Scale: [m / w / (2 * r), m / h / (2 * r), 1], Location: [0.5, 0.5, 0] }],
    ['img', 'ShaderNodeTexImage', { image: img, extension: 'EXTEND' }, { Vector: 'map.Vector' }],
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'img.Color', Roughness: o.rough ?? 0.35, 'Coat Weight': o.coat ?? 0, 'Coat Roughness': 0.03, 'Emission Color': 'img.Color', 'Emission Strength': o.glow ?? 0 }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
}

/* Meshes with shared corners. `lathe`: an outline of [radius, height] turned round z; `sides`
   few and `flat` for cut facets; `wave(a)` scales the radius round it. */
async function lathe(name, outline, mats, o = {}) {
  const s = new Shape(), n = outline.length, around = o.sides || 96;
  for (let j = 0; j < n; j++) for (let i = 0; i < around; i++) { const a = (i + (o.half ? 0.5 * (j % 2) : 0)) / around * 2 * Math.PI, r = outline[j][0] * (o.wave ? o.wave(a) : 1); s.p.push(r * Math.cos(a), r * Math.sin(a), outline[j][1]); }
  for (let j = 0; j + 1 < n; j++) for (let i = 0; i < around; i++) {
    const k = (i + 1) % around, a = j * around + i, b = j * around + k, c = (j + 1) * around + k, d = (j + 1) * around + i;
    if (o.half) { if (j % 2 === 0) { s.fv.push(a, b, d, b, c, d); } else { s.fv.push(a, b, c, a, c, d); } s.fs.push(3, 3); s.mat.push(0, 0); }
    else { s.fv.push(a, b, c, d); s.fs.push(4); s.mat.push(0); }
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
  async 1(file) {
    const top = await blownBall(glass);
    chips(900, -0.60, 0.030, 0.066);
    for (let i = 0, n = 0; i < 400 && n < 30; i++) { const a = R() * 2 * Math.PI, z = -0.55 + 0.85 * R() * R(), r = Math.sqrt(1 - z * z) * 0.94; if (Math.hypot(r * Math.cos(a), z + 0.05) < 0.72) continue; n++; place(stone.data, 'Chip', [r * Math.cos(a), r * Math.sin(a), z], any(), any(), 0.022 + 0.016 * R()); }
    await disc('Print', file, 0.60, 0.0, 0.02, { rough: 0.5, thick: 0.03 });
    return top;
  },
  // 2. A ball of cut crystal: a flat window before the photo, rings of facets round it.
  async 2(file) {
    const tilts = [29, 43, 57, 71, 85, 95, 109, 123, 137, 151], outline = [[1e-4, 0.875]];
    for (const t of tilts) { const a = t * Math.PI / 180; outline.push([Math.sin(a) / Math.cos(Math.PI / 16), Math.max(Math.min(Math.cos(a), 0.875), -0.875)]); }
    outline.push([1e-4, -0.875]);
    outline[1][0] = Math.sin(29 * Math.PI / 180); outline[outline.length - 2][0] = Math.sin(29 * Math.PI / 180);
    faceUs(await lathe('Cut', outline, [crystal], { sides: 16, half: true, flat: true }));
    await disc('Print', file, 0.70, 0.12, 0, { rough: 0.4, thick: 0.02, glow: 0.1 });
    return cap(0.93, 0.24);
  },
  // 3. Blown glass with an enamel medallion hanging inside: domed, glazed, in a gold rim.
  async 3(file) {
    const top = await blownBall(glass);
    chips(420, -0.76, 0.026, 0.05);
    const tilt = -0.12, m = await disc('Enamel', file, 0.58, 0, -0.04, { bulge: 0.07, rough: 0.18, coat: 1, thick: 0.01 });
    const back = faceUs(await lathe('Back', [[1e-4, -0.012], [0.61, -0.012], [0.63, -0.03], [0.61, -0.06], [1e-4, -0.06]], [gold], { sides: 96 })); back.location = [0, 0, -0.04];
    const rim = torus('Rim', 0.595, 0.035, [0, 0, -0.04], [Math.PI / 2, 0, 0], gold), loop = torus('Bail', 0.05, 0.012, [0, 0, 0.60], [Math.PI / 2, 0, Math.PI / 2], gold);
    for (const o of [m, back, rim, loop]) { o.rotation_euler = [o.rotation_euler[0] + 0.10, o.rotation_euler[1], o.rotation_euler[2] + tilt]; }
    rod('Wire', 0.006, 0.64, 1.0, gold);
    return top;
  },
  // 4. A pavé frame: the photo under a domed lens, ringed with small cut stones on gold.
  async 4(file) {
    faceUs(await lathe('Plate', [[1e-4, -0.07], [0.96, -0.07], [1.0, -0.03], [1.0, 0.03], [0.965, 0.055], [0.78, 0.055], [0.745, 0.02], [1e-4, 0.02]], [gold], { sides: 128 }));
    await disc('Print', file, 0.745, -0.022, 0, { rough: 0.4, thick: 0.004 });
    const dome = [[1e-4, 0.20]]; for (let i = 1; i <= 24; i++) { const u = i / 24; dome.push([0.74 * u, 0.03 + 0.17 * Math.sqrt(1 - u * u * 0.97)]); } dome.push([0.74, 0.027], [1e-4, 0.027]);
    faceUs(await lathe('Lens', dome, [glass], { sides: 128 }));
    // Brilliants, girdle to girdle, standing proud of the gold on small claws.
    const gem = await lathe('Gem', [[1e-4, 0.40], [0.56, 0.40], [1, 0.08], [1, 0.02], [1e-4, -0.86]], [brilliant], { sides: 8, flat: true }); gem.hide_render = true; gem.location = [0, 0, -60];
    bpy.ops.mesh.primitive_uv_sphere_add({ radius: 1, segments: 12, ring_count: 6, location: [0, 0, -62] }); const claw = bpy.context.active_object; claw.data.shade_smooth(); claw.data.materials.append(gold); claw.hide_render = true;
    const count = 31, ringR = 0.872, gemR = Math.PI * ringR / count * 0.99;
    for (let i = 0; i < count; i++) { const a = i / count * 2 * Math.PI, h = (i + 0.5) / count * 2 * Math.PI;
      place(gem.data, 'Gem', [ringR * Math.cos(a), -0.115, ringR * Math.sin(a)], [Math.cos(a + 0.4), 0, Math.sin(a + 0.4)], [0, -1, 0], gemR);
      for (const k of [-1, 1]) place(claw.data, 'Claw', [(ringR + k * 0.072) * Math.cos(h), -0.128, (ringR + k * 0.072) * Math.sin(h)], [1, 0, 0], [0, 0, 1], 0.017); }
    torus('Bail', 0.07, 0.018, [0, 0, 1.06], [0, Math.PI / 2, 0], gold);
    torus('Ring', 0.105, 0.0125, [0.01, 0, 1.19], [Math.PI / 2 - 0.2, 0.1, 0.4], gold);
    return 1.285;
  },
  // 5. Mercury glass: an old silvered ball, mottled, with a clear round window on the photo.
  async 5(file) {
    const silvered = material('Mercury', [['tc', 'ShaderNodeTexCoord', {}, {}], ['xyz', 'ShaderNodeSeparateXYZ', {}, { Vector: 'tc.Object' }],
      ['win', 'ShaderNodeMath', { operation: 'LESS_THAN' }, { 0: 'xyz.Y', 1: -0.80 }],
      ['n', 'ShaderNodeTexNoise', {}, { Vector: 'tc.Object', Scale: 9, Detail: 6, Roughness: 0.65 }], ['n2', 'ShaderNodeTexNoise', {}, { Vector: 'tc.Object', Scale: 60, Detail: 3 }],
      ['rough', 'ShaderNodeMapRange', {}, { Value: 'n.Fac', 'From Min': 0.35, 'From Max': 0.75, 'To Min': 0.02, 'To Max': 0.22 }],
      ['spot', 'ShaderNodeMapRange', {}, { Value: 'n2.Fac', 'From Min': 0.66, 'From Max': 0.74, 'To Min': 0, 'To Max': 1 }],
      ['col', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'spot.Result', A: [0.93, 0.92, 0.89, 1], B: [0.32, 0.29, 0.24, 1] }],
      ['m', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'col.Result', Metallic: 1, Roughness: 'rough.Result' }], ['g', 'ShaderNodeBsdfGlass', {}, { IOR: 1.5, Roughness: 0 }],
      ['mix', 'ShaderNodeMixShader', {}, { Fac: 'win.Value', 1: 'm.BSDF', 2: 'g.BSDF' }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'mix.Shader' }]]);
    const outline = []; for (let i = 0; i <= 96; i++) { const a = Math.PI * (1 - i / 96); outline.push([Math.max(Math.sin(a), 1e-4), Math.cos(a)]); }
    const ball = await lathe('Ball', outline, [silvered], { sides: 128 });
    const shell = ball.modifiers.new('Shell', 'SOLIDIFY'); shell.thickness = 0.02; shell.offset = -1;
    torus('Bezel', 0.605, 0.022, [0, -0.805, 0], [Math.PI / 2, 0, 0], gold);
    await disc('Print', file, 0.72, -0.66, 0, { rough: 0.4, thick: 0.01, glow: 0.5 });
    return cap(0.95, 0.23);
  },
  // 6. A bevelled crystal disc: the photo fused behind a flat table, a ring of facets at its edge.
  async 6(file) {
    faceUs(await lathe('Disc', [[1e-4, 0.13], [0.76, 0.13], [0.90, 0.075], [1.0, 0.0], [0.93, -0.06], [0.84, -0.10], [1e-4, -0.10]], [crystal], { sides: 20, half: true, flat: true }));
    await disc('Print', file, 0.80, 0.103, 0, { rough: 0.35, thick: 0.004 });
    faceUs(await lathe('Backing', [[1e-4, -0.108], [0.82, -0.108], [0.82, -0.125], [1e-4, -0.125]], [gold], { sides: 96 }));
    await lathe('Clasp', [[1e-4, 1.09], [0.07, 1.085], [0.09, 1.05], [0.10, 0.95], [0.11, 0.93]], [gold], { sides: 48 });
    torus('Bail', 0.06, 0.014, [0, 0, 1.13], [0, Math.PI / 2, 0], gold);
    torus('Ring', 0.105, 0.0125, [0.01, 0, 1.25], [Math.PI / 2 - 0.2, 0.1, 0.4], gold);
    return 1.345;
  },
};

/* The garland overhead, as garland.js makes it, lit bulbs and all. */
const M = 1.25, tile = 1.15 * M, G = rng(7);
const line = x => -M * (0.085 + 0.085 * Math.pow(Math.abs(Math.sin(2 * Math.PI * (x / tile + 0.5))), 0.8));
{ const tangent = x => norm([0.004, 0, line(x + 0.002) - line(x - 0.002)]), green = needles(0.22, 12), bark = wood(), sprays = [];
  ramp(green, greens);
  const o = { density: 1000, flat: 0.5, needle: 0.020, width: 0.0017, stem: 0.0015, every: 0.014 };
  for (let i = 0; i < 4; i++) { const s = new Shape(); s.spray(rng(20 + i), 0.11 + 0.015 * i, o); const ob = await s.upload('Spray' + i, [green, bark]); ob.hide_render = true; sprays.push(ob.data); }
  for (let x = -0.75; x < 0.75; x += 0.0095) {
    const t = tangent(x), way = G() < 0.5 ? 1 : -1, roll = G() * 2 * Math.PI, splay = 0.22 + 0.42 * G(), out = turn(norm(cross(t, [0, 1, 0])), t, roll);
    const dir = norm(add(mul(t, way * Math.cos(splay)), mul(out, Math.sin(splay)))), P = add([x + (G() - 0.5) * 0.02, 0, line(x)], mul(out, 0.012 * G()));
    place(sprays[Math.floor(G() * sprays.length)], 'S', P, dir, turn(out, dir, (G() - 0.5) * 2.5), 0.8 + 0.4 * G());
  }
  const lit = bulb('Bulb', 45);
  for (let i = 0; i < 20; i++) { const x = -0.72 + 1.44 * (i + 0.5) / 20 + 0.02 * (G() - 0.5), a = G() * 2 - 1;
    bpy.ops.mesh.primitive_uv_sphere_add({ radius: 0.0045, segments: 16, ring_count: 8, location: [x, -0.055 - 0.01 * G(), line(x) + 0.04 * a] });
    const b = bpy.context.active_object; b.scale = [0.8, 0.8, 1.5]; b.data.shade_smooth(); b.data.materials.append(lit); } }

/* Three of the design, each with its photo: near, in focus, far. */
const hung = [['w2.jpg', [-0.235, -0.45, -0.43]], ['face.png', [0.03, 0, -0.42]], ['w0.jpg', [0.40, 0.55, -0.36]]], thread = solid('Thread', [0.85, 0.62, 0.28], { Metallic: 1, Roughness: 0.35 });
for (const [file, at] of hung) {
  const before = new Set(Array.from(bpy.data.objects).map(o => o.name));
  const top = await designs[option](file);
  rod('Thread', 0.007, top - 0.01, top + 5, thread);
  bpy.ops.object.empty_add({ location: [0, 0, 0] });
  const holder = bpy.context.active_object; holder.name = 'Ornament ' + file;
  for (const o of Array.from(bpy.data.objects)) if (!before.has(o.name) && o !== holder && !o.hide_render) o.parent = holder;
  holder.location = at; holder.scale = [size, size, size]; holder.rotation_euler = [0, 0, (R() - 0.5) * 0.25];
}

/* The room behind, out of focus: a wall, small lamps that open into discs, windows to the left
   and one to the right that the glass can mirror. */
bpy.ops.mesh.primitive_plane_add({ size: 30, location: [0, 3.2, 0], rotation: [Math.PI / 2, 0, 0] });
const wall = bpy.context.active_object, paint = solid('Wall', [0.5, 0.5, 0.5], { Roughness: 0.8 }); wall.data.materials.append(paint);
// Each lamp its own brightness and a little its own colour.
const lampGlow = material('Lamp', [['o', 'ShaderNodeObjectInfo', {}, {}], ['hue', 'ShaderNodeMapRange', {}, { Value: 'o.Random', 'From Min': 0, 'From Max': 1, 'To Min': 0.465, 'To Max': 0.535 }],
  ['h', 'ShaderNodeHueSaturation', {}, { Hue: 'hue.Result', Saturation: 1, Value: 1, Color: [1, 0.7, 0.4, 1] }], ['bright', 'ShaderNodeMapRange', {}, { Value: 'o.Random', 'From Min': 0, 'From Max': 1, 'To Min': 0.25, 'To Max': 1.6 }],
  ['s', 'ShaderNodeMath', { operation: 'MULTIPLY' }, { 0: 'bright.Result', 1: 30 }], ['e', 'ShaderNodeEmission', {}, { Color: 'h.Color', Strength: 's.Value' }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
const lampAt = (loc, r) => { bpy.ops.mesh.primitive_uv_sphere_add({ radius: r, segments: 16, ring_count: 8, location: loc }); bpy.context.active_object.data.materials.append(lampGlow); };
for (let i = 0; i < 9; i++) lampAt([(R() * 2 - 1) * 1.2, 1.6 + 1.2 * R(), -0.10 + 0.32 * R()], 0.008 + 0.02 * R());   // some behind the garland's edge
// More of them all round the room, out of the picture, for facets and silver to catch; and pale
// cards to the sides and above. None straight behind the camera, where a flat face or a
// lens would mirror it across the photo.
for (let i = 0; i < 90; i++) { const d = norm([R() * 2 - 1, R() * 2 - 1.2, R() * 2 - 1]); if (d[1] > 0.55 || d[1] < -0.62) continue; lampAt(add([0, 0, -0.4], mul(d, 2.2 + 1.2 * R())), 0.012 + 0.02 * R()); }
const cardGlow = material('Card', [['e', 'ShaderNodeEmission', {}, { Color: [1, 1, 1, 1], Strength: 1 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
for (const [loc, rot, w] of [[[-3.2, 0.5, -0.2], [0, Math.PI / 2, 0], 2.6], [[3.2, 0.5, -0.2], [0, -Math.PI / 2, 0], 2.6], [[0, 0.4, 2.9], [Math.PI, 0, 0], 3]]) {
  bpy.ops.mesh.primitive_plane_add({ size: w, location: loc, rotation: rot }); bpy.context.active_object.data.materials.append(cardGlow); }
for (let i = 0; i < 64; i++) lampAt([(R() * 2 - 1) * 1.7, 1.5 + 1.5 * R(), -1.2 + 2.0 * R()], 0.008 + 0.026 * R() * R());
const light = (name, w, h, loc, aim = [0, 0, -0.4], seen = true) => {
  const l = bpy.data.lights.new(name, 'AREA'); l.shape = 'RECTANGLE'; l.size = w; l.size_y = h;
  const ob = bpy.data.objects.new(name, l); scene.collection.objects.link(ob); ob.location = loc;
  ob.rotation_euler = Vector(aim).sub(ob.location).to_track_quat('-Z', 'Y').to_euler();
  if (!seen) { ob.visible_glossy = false; ob.visible_transmission = false; }   // it lights, and no glass mirrors it
  return l;
};
const lights = { a: light('WindowA', 0.9, 1.8, [-2.0, -1.4, 1.7]), b: light('WindowB', 0.9, 1.8, [-1.8, -2.0, 2.3]), c: light('WindowC', 0.7, 1.6, [2.4, -0.9, 1.5]), fir: light('Garland', 1.2, 0.5, [0.1, -1.3, -1.0], [0, 0, -0.16], false), top: light('Ceiling', 3, 3, [0.3, -0.6, 2.6]), wash: light('Wash', 4, 3, [0, 0.6, 2.4], [0, 3.2, -0.3]) };
const world = bpy.data.worlds.new('Room'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background').inputs, find = (m, type) => Array.from(m.node_tree.nodes).find(n => n.type === type).inputs, lampHue = find(lampGlow, 'HUE_SAT'), lampPower = find(lampGlow, 'MATH'), card = find(cardGlow, 'EMISSION'), wallColour = paint.node_tree.nodes.get('Principled BSDF').inputs.get('Base Color');
const rooms = {
  dark: { wall: [0.034, 0.015, 0.008, 1], sky: [0.10, 0.065, 0.045, 1], strength: 0.4, lamps: [1, 0.60, 0.28, 1], glow: 13, a: 95, b: 70, c: 30, top: 40, wash: 50, fir: 45, card: [1, 0.80, 0.58, 1], cards: 1.1, tint: [1, 0.90, 0.78] },
  pale: { wall: [0.72, 0.70, 0.66, 1], sky: [0.78, 0.77, 0.75, 1], strength: 0.6, lamps: [1, 0.95, 0.86, 1], glow: 14, a: 150, b: 110, c: 60, top: 100, wash: 170, fir: 50, card: [1, 0.98, 0.95, 1], cards: 1.8, tint: [1, 0.98, 0.95] },
};
function room(name) {
  const r = rooms[name]; wallColour.default_value = r.wall; sky.get('Color').default_value = r.sky; sky.get('Strength').default_value = r.strength;
  lampHue.get('Color').default_value = r.lamps; lampPower[1].default_value = r.glow; card.get('Color').default_value = r.card; card.get('Strength').default_value = r.cards;
  for (const k of ['a', 'b', 'c', 'top', 'wash', 'fir']) { lights[k].energy = r[k]; lights[k].color = r.tint; }
}

const cam = bpy.data.cameras.new('Cam'), view = bpy.data.objects.new('Cam', cam); scene.collection.objects.link(view); scene.camera = view;
cam.lens = 135; cam.sensor_fit = 'VERTICAL'; cam.sensor_height = 36; view.rotation_euler = [Math.PI / 2, 0, 0];
cam.dof.use_dof = true; cam.dof.aperture_fstop = 4; cam.dof.aperture_blades = 0;
await ba.session.save({ path: params.out + '/option.blend' });
const shots = {}, pct = params.percentage || 100;
for (const name of ['dark', 'pale', 'depth']) {
  if (params.only && params.only !== name) continue;
  room(name === 'pale' ? 'pale' : 'dark');
  const close = name !== 'depth';
  scene.render.resolution_x = close ? 1200 : 1800; scene.render.resolution_y = close ? 1500 : 900;
  view.location = close ? [0.03, -1.6, -0.375] : [0.03, -1.6, -0.36]; cam.dof.focus_distance = 1.6 - (option === 4 || option === 6 ? 0 : 0.02);
  shots[name] = (await ba.render.frame({ path: `${params.out}/${name}.png`, percentage: pct })).stats.mean_luma;
}
return { option, shots };
