/* The ornament a photo hangs in: a thin ball of blown glass drawn up into a neck with a glass
   eye, a metal ring through it and a small tag, a drift of cut-crystal chips in the bottom and
   a few up the glass. The photo is put inside when the page is drawn (case 19 of
   StoryShaders.metal), so the middle is left clear. Lengths are the ball's radius.
   params: out (folder), samples. Renders ornament-gold.png and ornament-silver.png: the picture
   is 2.2 by 2.8, the ball's middle 1.1 from its foot. Clear glass is clear in the picture too. */
import bpy from 'bpy';
import { Vector } from 'mathutils';
import { rng, norm, Shape, material, place, cycles } from './fir.js';

const W = 880, H = 1120, R = rng(5);
await ba.session.reset({ width: W, height: H, fps: 24 });
const scene = cycles(W, H, params.samples || 256);
scene.cycles.film_transparent_glass = true; scene.cycles.max_bounces = 24; scene.cycles.transmission_bounces = 24; scene.cycles.glossy_bounces = 12;
scene.cycles.caustics_refractive = true; scene.cycles.caustics_reflective = true;
scene.view_settings.view_transform = 'AgX'; scene.view_settings.look = 'AgX - Medium High Contrast';

const solid = (name, c, o) => material(name, [['b', 'ShaderNodeBsdfPrincipled', {}, Object.assign({ 'Base Color': [...c, 1] }, o)], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const glass = material('Blown', [['g', 'ShaderNodeBsdfGlass', {}, { IOR: 1.5, Roughness: 0, Color: [1, 1, 1, 1] }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'g.BSDF' }]]);
// Cut stones of clear crystal, each with a breath of its own colour, as cut glass throws; a very
// little milk and light of their own, so the heap isn't black where this room's lamps don't reach.
const chipGlass = material('Chip', [['o', 'ShaderNodeObjectInfo', {}, {}], ['h', 'ShaderNodeHueSaturation', {}, { Hue: 'o.Random', Saturation: 0.3, Value: 1, Color: [0.84, 0.92, 1, 1] }],
  ['g', 'ShaderNodeBsdfGlass', {}, { IOR: 1.62, Roughness: 0, Color: 'h.Color' }], ['d', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.95, 0.96, 1, 1], Roughness: 0.3, 'Emission Color': [0.93, 0.96, 1, 1], 'Emission Strength': params.glow || 0.3 }],
  ['m', 'ShaderNodeMixShader', {}, { Fac: params.milk || 0.13, 1: 'g.BSDF', 2: 'd.BSDF' }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'm.Shader' }]]);
const metal = solid('Metal', [1, 0.72, 0.30], { Metallic: 1, Roughness: 0.2 });
// The tag is satin, and faces us with nothing bright to mirror: it keeps a little light of its own.
const satin = solid('Satin', [1, 0.72, 0.30], { Metallic: 1, Roughness: 0.36, 'Emission Color': [1, 0.72, 0.30, 1], 'Emission Strength': 0.07 });

/* Turned round the z axis from an outline of [radius, height]. */
function turned(outline, around = 128) {
  const s = new Shape(), n = outline.length;
  for (let j = 0; j < n; j++) for (let i = 0; i < around; i++) { const a = i / around * 2 * Math.PI; s.p.push(outline[j][0] * Math.cos(a), outline[j][0] * Math.sin(a), outline[j][1]); }
  for (let j = 0; j + 1 < n; j++) for (let i = 0; i < around; i++) { const k = (i + 1) % around; s.fv.push(j * around + i, j * around + k, (j + 1) * around + k, (j + 1) * around + i); s.fs.push(4); s.mat.push(0); }
  return s;
}
// The ball, its shoulder drawn up into the neck, a small knob closing it.
const outline = [];
for (let i = 0; i <= 80; i++) { const a = Math.PI - (Math.PI - 0.22) * i / 80; outline.push([Math.max(Math.sin(a), 1e-4), Math.cos(a)]); }
for (let i = 1; i <= 16; i++) { const u = i / 16, k = u * u * (3 - 2 * u); outline.push([0.218 + (0.075 - 0.218) * Math.pow(k, 0.7), 0.976 + 0.20 * u]); }
outline.push([0.075, 1.22], [0.082, 1.245], [0.10, 1.27], [0.10, 1.30], [0.075, 1.33], [0.03, 1.345], [1e-4, 1.348]);
const ball = await turned(outline).upload('Ball', [glass]); ball.data.shade_smooth();
const shell = ball.modifiers.new('Shell', 'SOLIDIFY'); shell.thickness = 0.016; shell.offset = -1;
// The eye the ring goes through, of the same glass.
bpy.ops.mesh.primitive_torus_add({ major_radius: 0.07, minor_radius: 0.026, major_segments: 48, minor_segments: 16, location: [0, 0, 1.40], rotation: [0, Math.PI / 2, 0] });
const eye = bpy.context.active_object; eye.name = 'Eye'; eye.data.shade_smooth(); eye.data.materials.append(glass);
// The ring, hanging a little askew, and the tag on it: a small oval plate with a raised rim.
bpy.ops.mesh.primitive_torus_add({ major_radius: 0.105, minor_radius: 0.0125, major_segments: 64, minor_segments: 12, location: [0.012, 0, 1.445], rotation: [Math.PI / 2 - 0.25, 0.12, 0.5] });
const ring = bpy.context.active_object; ring.name = 'Ring'; ring.data.shade_smooth(); ring.data.materials.append(metal);
const tagAt = [0.20, -0.15, 1.175], lean = -0.32, n = 64, tag = new Shape();
const rims = [[0.001, 0.001, -0.010], [0.092, 0.122, -0.010], [0.098, 0.128, -0.017], [0.107, 0.137, -0.010], [0.107, 0.137, 0.008], [0.001, 0.001, 0.008]];
for (const [rx, rz, y] of rims) for (let i = 0; i < n; i++) { const a = i / n * 2 * Math.PI, x = rx * Math.cos(a), z = rz * Math.sin(a); tag.p.push(tagAt[0] + x * Math.cos(lean) - z * Math.sin(lean), tagAt[1] + y, tagAt[2] + x * Math.sin(lean) + z * Math.cos(lean)); }
for (let j = 0; j + 1 < rims.length; j++) for (let i = 0; i < n; i++) { const k = (i + 1) % n; tag.fv.push(j * n + i, j * n + k, (j + 1) * n + k, (j + 1) * n + i); tag.fs.push(4); tag.mat.push(0); }
const tagOb = await tag.upload('Tag', [satin]); tagOb.data.shade_smooth();
bpy.ops.mesh.primitive_torus_add({ major_radius: 0.036, minor_radius: 0.007, major_segments: 32, minor_segments: 8, location: [0.135, -0.10, 1.335], rotation: [Math.PI / 2, 0.9, 0.3] });
const link = bpy.context.active_object; link.name = 'Link'; link.data.shade_smooth(); link.data.materials.append(metal);

/* Chips: cut stones large enough to be seen as stones, heaped in the bottom; a few cling higher
   up, round the rim, never over the middle, where a face is. */
bpy.ops.mesh.primitive_ico_sphere_add({ subdivisions: 1, radius: 1, location: [0, 0, -50] });
const stone = bpy.context.active_object; stone.name = 'Stone'; stone.data.materials.append(chipGlass); stone.hide_render = true;
const any = () => norm([R() - 0.5, R() - 0.5, R() - 0.5]);
let chips = 0;
const top = (x, y) => -0.60 + 0.05 * Math.sin(3.1 * x + 1) * Math.cos(2.6 * y) + 0.03 * Math.sin(7 * x - 3 * y) + 0.13 * (x * x + y * y);
for (let tries = 0; tries < 120000 && chips < (params.chips || 1100); tries++) {
  const x = (R() * 2 - 1) * 0.8, y = (R() * 2 - 1) * 0.8, rho2 = x * x + y * y; if (rho2 > 0.93) continue;
  const floor = -Math.sqrt(0.94 - rho2) + 0.02, z = floor + (top(x, y) - floor) * R(); if (z <= floor || z > top(x, y)) continue;
  place(stone.data, 'Chip' + chips++, [x, y, z], any(), any(), 0.030 + 0.034 * R() * R());
}
for (let i = 0, clinging = 0; i < 400 && clinging < 36; i++) {
  const a = R() * 2 * Math.PI, z = -0.55 + 0.85 * R() * R(), r = Math.sqrt(1 - z * z) * 0.955;
  if (Math.hypot(r * Math.cos(a), z + 0.05) < 0.70) continue;
  clinging++;
  place(stone.data, 'Chip' + chips++, [r * Math.cos(a), r * Math.sin(a), z], any(), any(), 0.022 + 0.016 * R());
}

/* A room for the glass to mirror: two tall windows to the left, one to the right, a soft ceiling. */
const lamp = (name, power, w, h, loc) => {
  const l = bpy.data.lights.new(name, 'AREA'); l.shape = 'RECTANGLE'; l.energy = power; l.size = w; l.size_y = h;
  const ob = bpy.data.objects.new(name, l); scene.collection.objects.link(ob); ob.location = loc;
  ob.rotation_euler = Vector([0, 0, 0]).sub(ob.location).to_track_quat('-Z', 'Y').to_euler(); return ob;
};
lamp('WindowA', 700, 1.3, 2.6, [-4.2, -4.6, 3.0]); lamp('WindowB', 700, 1.3, 2.6, [-5.6, -2.6, 3.0]); lamp('WindowC', 320, 1.0, 2.4, [5.2, -2.4, 1.2]); lamp('Ceiling', 500, 4, 4, [0.5, -1, 6]);
const world = bpy.data.worlds.new('Room'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background'); sky.inputs.get('Color').default_value = [0.62, 0.66, 0.72, 1]; sky.inputs.get('Strength').default_value = params.sky || 0.2;
const cam = bpy.data.cameras.new('Cam'), view = bpy.data.objects.new('Cam', cam);
scene.collection.objects.link(view); scene.camera = view; cam.type = 'ORTHO'; cam.sensor_fit = 'HORIZONTAL'; cam.ortho_scale = 2.2; view.location = [0, -6, 0.3]; view.rotation_euler = [Math.PI / 2, 0, 0];
await ba.session.save({ path: params.out + '/ornament.blend' });

const shots = {}, inputs = [metal, satin].map(m => m.node_tree.nodes.get('Principled BSDF').inputs);
for (const [name, colour] of [['gold', [1, 0.72, 0.30, 1]], ['silver', [0.93, 0.94, 0.96, 1]]]) {
  if (params.only && params.only !== name) continue;
  for (const i of inputs) { i.get('Base Color').default_value = colour; i.get('Emission Color').default_value = colour; }
  shots[name] = (await ba.render.frame({ path: `${params.out}/ornament-${name}.png`, percentage: params.percentage || 100 })).stats.mean_luma;
}
return { chips, shots, tag: [tagAt[0], tagAt[2], lean] };
