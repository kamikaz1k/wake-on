/* What can stand at the top of the tree, each alone and lit, seen from the front. params: out, samples, only. */
import bpy from 'bpy';
import { rng, add, mul, norm, cross, frame, Shape, material, cycles } from './fir.js';
import { clothOf, giltOf, bowOf } from './dress.js';
const done = [];
for (const name of params.only || ['gold', 'starlight', 'bow']) {
  await ba.session.reset({ width: 700, height: 700, fps: 24 });
  const scene = cycles(700, 700, params.samples || 96); scene.view_settings.view_transform = 'AgX'; scene.view_settings.look = 'AgX - Medium High Contrast';
  const s = new Shape(), tri = (a, b, c, m = 0) => { const k = s.p.length / 3; s.p.push(...a, ...b, ...c); s.fv.push(k, k + 1, k + 2); s.fs.push(3); s.mat.push(m); };
  let mats, smooth = false;
  if (name === 'gold') {
    // Five points, each folded along its middle, hammered: a little uneven, so it catches light in places.
    const pts = Array.from({ length: 10 }, (_, i) => { const a = Math.PI / 2 + i * Math.PI / 5, r = i % 2 ? 0.047 : 0.115; return [r * Math.cos(a), 0, r * Math.sin(a)]; });
    for (let i = 0; i < 10; i++) for (const y of [-0.026, 0.026]) { const a = pts[i], b = pts[(i + 1) % 10], c = [0, y, 0]; y < 0 ? tri(a, c, b) : tri(a, b, c); }
    mats = [material('Gold', [['n', 'ShaderNodeTexNoise', {}, { Scale: 75, Detail: 3 }], ['bump', 'ShaderNodeBump', {}, { Strength: 0.22, Distance: 0.0016, Height: 'n.Fac' }], ['g', 'ShaderNodeTexNoise', {}, { Scale: 1500, Detail: 1 }], ['bump2', 'ShaderNodeBump', {}, { Strength: 0.35, Distance: 0.0006, Height: 'g.Fac', Normal: 'bump.Normal' }],
      ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.93, 0.47, 0.10, 1], Metallic: 1, Roughness: 0.20, Normal: 'bump2.Normal' }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]])];
  } else if (name === 'starlight') {
    // Points every way out of one heart, of frosted glass with a lamp inside it; the long ones between short.
    const n = 34, gold = Math.PI * (3 - Math.sqrt(5));
    for (let i = 0; i < n; i++) { const z = 1 - 2 * (i + 0.5) / n, r = Math.sqrt(1 - z * z), d = [r * Math.cos(i * gold), r * Math.sin(i * gold), z], [e, f] = frame(d), L = i % 2 ? 0.115 : 0.078;
      const at = k => add(mul(d, 0.026), mul(add(mul(e, Math.cos(k * Math.PI / 2)), mul(f, Math.sin(k * Math.PI / 2))), 0.0145)); for (let k = 0; k < 4; k++) tri(at(k), at(k + 1), mul(d, L)); }
    mats = [material('Frost', [['geo', 'ShaderNodeNewGeometry'], ['len', 'ShaderNodeVectorMath', { operation: 'LENGTH' }, { 0: 'geo.Position' }], ['near', 'ShaderNodeMapRange', {}, { Value: 'len.Value', 'From Min': 0.02, 'From Max': 0.11, 'To Min': 2.2, 'To Max': 0.05 }],
      ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.80, 0.56, 0.30, 1], Roughness: 0.18, 'Coat Weight': 0.6, 'Emission Color': [1, 0.50, 0.15, 1], 'Emission Strength': 'near.Result' }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]])];
  } else { bowOf(s, rng(3)); mats = [clothOf([0.19, 0.003, 0.008]), giltOf()]; smooth = true; }
  const ob = await s.upload(name, mats); if (smooth) { ob.data.shade_smooth(); ob.location = [0, 0, 0.035]; } else ob.rotation_euler = [0, 0, 0.22];
  // The evening and the tree's own lamps, from below.
  const k = name === 'bow' ? 3.2 : name === 'gold' ? 1.3 : 0.6, lamp = (power, size, loc, color) => { const l = bpy.data.lights.new('L', 'AREA'); l.energy = power * k; l.size = size; l.color = color; const o = bpy.data.objects.new('L', l); scene.collection.objects.link(o); o.location = loc; const z = norm(loc); o.rotation_euler = [Math.acos(z[2]), 0, Math.atan2(z[0], -z[1])]; };
  lamp(9, 0.35, [-0.7, -0.9, 0.8], [0.85, 0.92, 1]); lamp(5, 0.5, [0.8, -0.8, -0.5], [1, 0.70, 0.40]); lamp(6, 0.3, [0.5, 0.9, 0.7], [0.6, 0.75, 1]); lamp(2.5, 0.12, [0.25, -1.1, 0.2], [1, 0.85, 0.65]);
  const w = bpy.data.worlds.new('W'); scene.world = w; w.use_nodes = true; const bg = w.node_tree.nodes.get('Background'); bg.inputs.get('Color').default_value = [0.10, 0.17, 0.36, 1]; bg.inputs.get('Strength').default_value = 0.8;
  const cam = bpy.data.cameras.new('C'), eye = bpy.data.objects.new('C', cam); scene.collection.objects.link(eye); scene.camera = eye; cam.type = 'ORTHO'; cam.ortho_scale = 0.30; eye.location = [0, -3, 0]; eye.rotation_euler = [Math.PI / 2, 0, 0];
  await ba.render.frame({ path: params.out + '/topper-' + name + '.png', percentage: 100 }); done.push(name);
}
return done;
