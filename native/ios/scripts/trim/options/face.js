/* A portrait to try the ornaments with, so nobody's photo is needed: a doll's head and shoulders
   before a soft wall. params: out (file). */
import bpy from 'bpy';
import { material, cycles } from '../fir.js';

await ba.session.reset({ width: 768, height: 768, fps: 24 });
const scene = cycles(768, 768, params.samples || 96);
scene.render.film_transparent = false; scene.view_settings.view_transform = 'AgX';
const solid = (name, c, o) => material(name, [['b', 'ShaderNodeBsdfPrincipled', {}, Object.assign({ 'Base Color': [...c, 1], Roughness: 0.5 }, o)], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const ball = (name, loc, scale, mat) => { bpy.ops.mesh.primitive_uv_sphere_add({ radius: 1, segments: 64, ring_count: 32, location: loc }); const o = bpy.context.active_object; o.name = name; o.scale = scale; o.data.shade_smooth(); o.data.materials.append(mat); return o; };
const skin = solid('Skin', [0.80, 0.52, 0.40], { 'Subsurface Weight': 0.3, 'Subsurface Radius': [0.1, 0.05, 0.03], Roughness: 0.45 });
ball('Head', [0, 0, 0.30], [0.30, 0.30, 0.34], skin);
ball('Neck', [0, 0.02, -0.08], [0.11, 0.11, 0.14], skin);
ball('Hair', [0, 0.05, 0.40], [0.325, 0.33, 0.31], solid('Hair', [0.10, 0.055, 0.03], { Roughness: 0.35 }));
ball('Bun', [0, 0.12, 0.72], [0.13, 0.13, 0.12], solid('Hair2', [0.10, 0.055, 0.03], { Roughness: 0.35 }));
const dark = solid('Eye', [0.02, 0.015, 0.01], { Roughness: 0.05 });
for (const s of [-1, 1]) { ball('Eye' + s, [0.105 * s, -0.265, 0.33], [0.034, 0.02, 0.042], dark); ball('Cheek' + s, [0.17 * s, -0.235, 0.21], [0.06, 0.02, 0.045], solid('Cheek' + s, [0.85, 0.40, 0.36])); ball('Ear' + s, [0.30 * s, 0, 0.28], [0.04, 0.05, 0.07], skin); }
ball('Nose', [0, -0.30, 0.25], [0.035, 0.03, 0.04], skin);
bpy.ops.mesh.primitive_torus_add({ major_radius: 0.085, minor_radius: 0.013, major_segments: 48, minor_segments: 12, location: [0, -0.262, 0.185], rotation: [Math.PI / 2 - 0.25, 0, 0] });
const mouth = bpy.context.active_object; mouth.data.shade_smooth(); mouth.data.materials.append(solid('Mouth', [0.45, 0.10, 0.10]));
ball('Chin', [0, -0.23, 0.235], [0.13, 0.08, 0.075], skin);   // hides the upper half of the ring: a smile is left
ball('Body', [0, 0.05, -0.62], [0.50, 0.30, 0.46], solid('Jumper', [0.55, 0.08, 0.10], { Roughness: 0.8 }));
bpy.ops.mesh.primitive_plane_add({ size: 12, location: [0, 2.2, 0], rotation: [Math.PI / 2, 0, 0] });
bpy.context.active_object.data.materials.append(solid('Wall', [0.30, 0.42, 0.46], { Roughness: 0.9 }));
const lamp = (name, power, size, loc, rot) => { const l = bpy.data.lights.new(name, 'AREA'); l.energy = power; l.size = size; const o = bpy.data.objects.new(name, l); scene.collection.objects.link(o); o.location = loc; o.rotation_euler = rot; };
lamp('Key', 260, 2.0, [-1.6, -2.4, 1.6], [1.0, 0, -0.6]); lamp('Fill', 60, 2.5, [2.2, -2.0, 0.2], [1.5, 0, 0.8]); lamp('Rim', 150, 1.0, [1.0, 1.6, 1.6], [-0.9, 0, 0.5]);
const world = bpy.data.worlds.new('Room'); scene.world = world; world.use_nodes = true;
world.node_tree.nodes.get('Background').inputs.get('Strength').default_value = 0.25;
const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam); scene.collection.objects.link(eye); scene.camera = eye;
cam.lens = 85; eye.location = [0, -4.2, 0.12]; eye.rotation_euler = [Math.PI / 2, 0, 0];
cam.dof.use_dof = true; cam.dof.focus_distance = 3.95; cam.dof.aperture_fstop = 2.8;
return (await ba.render.frame({ path: params.out })).stats;
