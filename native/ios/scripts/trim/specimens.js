/* A sheet of specimens, to judge the plants by: a sprig of each fir, a cedar frond, a pine tassel
   and a cone, laid on grey card under a window. params: out (folder), samples, percentage, only. */
import bpy from 'bpy';
import { Vector } from 'mathutils';
import { rng, cycles, material } from './fir.js';
import { Plant, SPECIES, foliage, twigs, buds } from './conifer.js';

await ba.session.reset({ width: 2400, height: 1500, fps: 24 });
const scene = cycles(2400, 1500, params.samples || 96);
scene.render.film_transparent = false; scene.view_settings.view_transform = 'AgX'; scene.view_settings.look = 'AgX - Medium High Contrast';
const R = rng(5), names = params.only || ['nordmann', 'noble', 'spruce', 'cedar', 'pine'];
let count = 0;
for (const [i, name] of names.entries()) {
  const sp = SPECIES[name], p = new Plant(), x = (i - (names.length - 1) / 2) * 0.21;
  if (name === 'cedar') p.frond(R, [x, -0.10, 0.012], [0, 1, 0.02], [0, 0, 1], 0.22, sp, [0, 0, -0.0001]);
  else if (name === 'pine') { p.tassel(R, [x, -0.09, 0.03], [0, 1, 0.05], [0, 0, 1], 0.10, sp); p.cone(R, [x + 0.05, -0.02, 0.012], [0.3, -1, 0], 0.035, 0.011); }
  else p.sprig(R, [x, -0.11, 0.012], [0, 1, 0.03], [0, 0, 1], 0.24, sp, 2);
  count += p.fs.length;
  await p.upload('Specimen' + i, [foliage(sp, 'Needles' + i), twigs(sp, 'Bark' + i), buds(sp, 'Bud' + i)]);
}
bpy.ops.mesh.primitive_plane_add({ size: 3, location: [0, 0, 0] });
bpy.context.active_object.data.materials.append(material('Card', [['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.36, 0.36, 0.36, 1], Roughness: 0.9 }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]));
const lamp = (name, power, size, loc) => { const l = bpy.data.lights.new(name, 'AREA'); l.energy = power; l.size = size; const ob = bpy.data.objects.new(name, l); scene.collection.objects.link(ob); ob.location = loc; ob.rotation_euler = Vector([0, 0, 0]).sub(Vector(loc)).to_track_quat('-Z', 'Y').to_euler(); };
lamp('Window', 28, 0.8, [-0.9, 0.7, 1.0]); lamp('Fill', 3, 2, [1.0, -0.6, 0.8]);
const world = bpy.data.worlds.new('W'); scene.world = world; world.use_nodes = true; world.node_tree.nodes.get('Background').inputs.get('Strength').default_value = 0.05;
const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam); scene.collection.objects.link(eye); scene.camera = eye;
cam.type = 'ORTHO'; cam.ortho_scale = 0.21 * names.length + 0.04; eye.location = [0, 0.02, 2]; eye.rotation_euler = [0, 0, 0];
const shot = await ba.render.frame({ path: params.out + '/specimens.png', percentage: params.percentage || 100 });
return { faces: count, luma: shot.stats.mean_luma };
