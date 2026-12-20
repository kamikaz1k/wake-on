/* Fir for the storybook's garland and tree, as Blender meshes (Baku: `ba script`). A spray is a
   twig with side twigs, every needle a small bent blade. Lengths in metres. */
import bpy from 'bpy';
import { Matrix } from 'mathutils';

export function rng(seed) {
  let s = seed >>> 0;
  return () => { s = (s + 0x6D2B79F5) >>> 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
export const add = (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
export const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
export const mul = (a, k) => [a[0] * k, a[1] * k, a[2] * k];
export const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
export const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
export const norm = a => { const l = Math.hypot(a[0], a[1], a[2]) || 1; return [a[0] / l, a[1] / l, a[2] / l]; };
export const mix = (a, b, t) => add(mul(a, 1 - t), mul(b, t));
/* `v` turned by `angle` round the unit vector `k`. */
export const turn = (v, k, angle) => { const c = Math.cos(angle), s = Math.sin(angle); return add(add(mul(v, c), mul(cross(k, v), s)), mul(k, dot(k, v) * (1 - c))); };
/* Two unit vectors square to `d`. */
export const frame = d => { const s = norm(cross(d, Math.abs(d[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0])); return [s, cross(s, d)]; };

export class Shape {
  constructor() { this.p = []; this.fv = []; this.fs = []; this.mat = []; }
  quad(a, b, c, d, mat) { const n = this.p.length / 3; this.p.push(...a, ...b, ...c, ...d); this.fv.push(n, n + 1, n + 2, n + 3); this.fs.push(4); this.mat.push(mat); }
  /* A blade: narrow at the stem, widest in the middle, bent a little. */
  needle(P, d, n, L, w) {
    const s = norm(cross(d, n)), M = add(add(P, mul(d, L * 0.5)), mul(n, L * 0.05)), T = add(P, mul(d, L));
    const k = this.p.length / 3;
    this.p.push(...add(P, mul(s, -0.3 * w)), ...add(P, mul(s, 0.3 * w)), ...add(M, mul(s, -0.5 * w)), ...add(M, mul(s, 0.5 * w)), ...add(T, mul(s, -0.12 * w)), ...add(T, mul(s, 0.12 * w)));
    this.fv.push(k, k + 1, k + 3, k + 2, k + 2, k + 3, k + 5, k + 4); this.fs.push(4, 4); this.mat.push(0, 0);
  }
  tube(A, B, r0, r1, mat = 1, sides = 4) {
    const d = norm(sub(B, A)), [s, u] = frame(d), ring = (P, r) => Array.from({ length: sides }, (_, i) => { const a = i / sides * 2 * Math.PI; return add(P, add(mul(s, r * Math.cos(a)), mul(u, r * Math.sin(a)))); });
    const a = ring(A, r0), b = ring(B, r1);
    for (let i = 0; i < sides; i++) this.quad(a[i], a[(i + 1) % sides], b[(i + 1) % sides], b[i], mat);
  }
  /* Needles all round a stem, leaning forward, a little flattened into the plane square to `up`. */
  twig(R, P, dir, up, len, o) {
    const side = norm(cross(up, dir)), n = Math.max(6, Math.round(len * o.density));
    this.tube(P, add(P, mul(dir, len)), o.stem, o.stem * 0.45);
    for (let i = 0; i < n; i++) {
      const u = (i + R()) / n, a = i * 2.39996 + R() * 0.8, lean = (1.15 - 0.6 * u * u) * (0.85 + 0.3 * R());
      const radial = norm(add(mul(side, Math.cos(a)), mul(up, Math.sin(a) * o.flat)));
      const nd = norm(add(mul(dir, Math.cos(lean)), mul(radial, Math.sin(lean))));
      const flat = norm(sub(up, mul(nd, dot(up, nd))));
      const L = o.needle * (0.7 + 0.5 * R()) * (u > 0.9 ? 0.75 : 1) * (0.75 + 0.25 * Math.min(1, u * 6));
      this.needle(add(P, mul(dir, len * u)), nd, turn(flat, nd, (R() - 0.5) * 0.9), L, o.width);
    }
    for (let i = 0; i < 7; i++) {   // the bud's tuft
      const a = i * 2.4, nd = norm(add(dir, mul(add(mul(side, Math.cos(a)), mul(up, Math.sin(a))), 0.45)));
      this.needle(add(P, mul(dir, len)), nd, norm(sub(up, mul(nd, dot(up, nd)))), o.needle * 0.8, o.width);
    }
  }
  /* A fan of twigs in the plane square to `up`. */
  spray(R, len, o) {
    const dir = [1, 0, 0], up = [0, 0, 1], side = [0, 1, 0];
    this.twig(R, [0, 0, 0], dir, up, len, o);
    const n = Math.round(len / o.every);
    for (let i = 0; i < n; i++) {
      const u = 0.10 + 0.80 * (i + 0.3 * R()) / n, sign = i % 2 ? 1 : -1, a = (0.75 + 0.3 * R()) * sign;
      const d = norm(add(add(mul(dir, Math.cos(a)), mul(side, Math.sin(a))), mul(up, (R() - 0.5) * 0.35)));
      const L = len * (0.62 - 0.42 * u) * (0.8 + 0.4 * R()), P = [len * u, 0, 0];
      this.twig(R, P, d, norm(add(up, mul(side, (R() - 0.5) * 0.5))), L, o);
      if (L < o.every * 2.2) continue;
      for (let j = 0; j < Math.round(L / o.every) ; j++) {
        const v = 0.2 + 0.6 * (j + 0.5) / Math.round(L / o.every), s2 = j % 2 ? 1 : -1;
        const d2 = norm(add(turn(d, up, 0.8 * s2), mul(up, (R() - 0.5) * 0.3)));
        this.twig(R, add(P, mul(d, L * v)), d2, up, L * (0.5 - 0.3 * v), o);
      }
    }
  }
  async upload(name, materials) {
    const mesh = bpy.data.meshes.new(name), ob = bpy.data.objects.new(name, mesh);
    bpy.context.scene.collection.objects.link(ob);
    await ba.bulk.mesh_upload({ object: ob.name, positions: new Float32Array(this.p), face_vertices: new Int32Array(this.fv), face_sizes: new Int32Array(this.fs) });
    for (const m of materials) mesh.materials.append(m);
    mesh.polygons.foreach_set('material_index', new Int32Array(this.mat));
    mesh.update();
    return ob;
  }
}

/* Node trees are built from a list: [name, type, settings, {input: value or 'node.output'}]. */
export function nodes(nt, list) {
  const made = {};
  for (const [name, type, props, inputs] of list) {
    const n = name === 'out' && nt.nodes.get('Material Output') ? nt.nodes.get('Material Output') : nt.nodes.new(type);
    made[name] = n;
    for (const [k, v] of Object.entries(props || {})) n[k] = v;
    for (const [k, v] of Object.entries(inputs || {})) {
      const socket = /^\d+$/.test(k) ? n.inputs[+k] : n.inputs.get(k);
      if (typeof v === 'string') { const [from, output] = v.split('.'); nt.links.new(made[from].outputs.get(output), socket); } else socket.default_value = v;
    }
  }
  return made;
}

export function material(name, list) {
  const m = bpy.data.materials.new(name);
  m.use_nodes = true;
  for (const n of Array.from(m.node_tree.nodes)) if (n.type !== 'OUTPUT_MATERIAL') m.node_tree.nodes.remove(n);
  nodes(m.node_tree, list);
  return m;
}

/* Waxy needles that let some light through, each its own green, frost where they face up.
   `frost`: 0…1, how much of it. `scale`: of the frost's patches. */
export function needles(frost = 0.35, scale = 30) {
  return material('Needles', [
    ['geo', 'ShaderNodeNewGeometry'],
    ['hue', 'ShaderNodeValToRGB', {}, { Fac: 'geo.Random Per Island' }],
    ['n', 'ShaderNodeTexNoise', {}, { Scale: scale, Detail: 3 }],
    ['xyz', 'ShaderNodeSeparateXYZ', {}, { Vector: 'geo.Normal' }],
    ['upw', 'ShaderNodeMapRange', {}, { Value: 'xyz.Z', 'From Min': -0.6, 'From Max': 0.9, 'To Min': 0, 'To Max': 1 }],
    ['patch', 'ShaderNodeMapRange', {}, { Value: 'n.Fac', 'From Min': 0.62 - 0.3 * frost, 'From Max': 0.80 - 0.3 * frost, 'To Min': 0, 'To Max': 1 }],
    ['f', 'ShaderNodeMath', { operation: 'MULTIPLY', use_clamp: true }, { 0: 'upw.Result', 1: 'patch.Result' }],
    ['col', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'f.Value', A: 'hue.Color', B: [0.80, 0.86, 0.92, 1] }],
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'col.Result', Roughness: 0.38, 'Specular IOR Level': 0.55, 'Coat Weight': 0.25, 'Coat Roughness': 0.25 }],
    ['thru', 'ShaderNodeBsdfTranslucent', {}, { Color: [0.16, 0.34, 0.07, 1] }],
    ['m', 'ShaderNodeMixShader', {}, { Fac: 0.22, 1: 'b.BSDF', 2: 'thru.BSDF' }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'm.Shader' }],
  ]);
}
export function ramp(m, stops) {
  const r = m.node_tree.nodes.get('Color Ramp') || Array.from(m.node_tree.nodes).find(n => n.type === 'VALTORGB');
  const e = r.color_ramp.elements;
  while (e.length < stops.length) e.new(0.5);
  stops.forEach(([at, c], i) => { e[i].position = at; e[i].color = [...c, 1]; });
}
export const greens = [[0, [0.006, 0.026, 0.016]], [0.5, [0.012, 0.050, 0.024]], [0.85, [0.024, 0.078, 0.030]], [1, [0.05, 0.11, 0.035]]];

export function wood() {
  return material('Wood', [
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.10, 0.055, 0.028, 1], Roughness: 0.7 }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }],
  ]);
}

/* A small warm bulb. `power` 0 leaves the unlit glass. */
export function bulb(name, power) {
  return material(name, [
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [1, 0.86, 0.62, 1], Roughness: 0.25, 'Transmission Weight': 0.6, 'Emission Color': [1, 0.62, 0.28, 1], 'Emission Strength': power }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }],
  ]);
}

/* Another object with the same mesh, placed by a point, the direction of its x, and roughly its z. */
export function place(mesh, name, P, dir, up, scale = 1) {
  const x = norm(dir), y = norm(cross(up, x)), z = cross(x, y), ob = bpy.data.objects.new(name, mesh);
  bpy.context.scene.collection.objects.link(ob);
  ob.matrix_world = Matrix([[x[0] * scale, y[0] * scale, z[0] * scale, P[0]], [x[1] * scale, y[1] * scale, z[1] * scale, P[1]], [x[2] * scale, y[2] * scale, z[2] * scale, P[2]], [0, 0, 0, 1]]);
  return ob;
}

export function cycles(width, height, samples) {
  const s = bpy.context.scene;
  s.render.engine = 'CYCLES'; s.cycles.device = 'GPU'; s.cycles.samples = samples; s.cycles.use_denoising = true;
  s.render.resolution_x = width; s.render.resolution_y = height; s.render.resolution_percentage = 100;
  s.render.film_transparent = true; s.render.image_settings.file_format = 'PNG'; s.render.image_settings.color_mode = 'RGBA';
  return s;
}

/* A fir two metres tall at the origin: boughs in whorls up the trunk, shorter and steeper towards
   the top, each a row of sprays. Returns its timber (still to upload), the ends of its boughs,
   where its sprays end, how many there are, and the objects. */
export function fir(R, sprays, height = 2.0, name = 'T') {
  const timber = new Shape(), tips = [], stations = [];
  timber.tube([0, 0, -0.1], [0, 0, height * 0.6], 0.035, 0.018, 0, 8); timber.tube([0, 0, height * 0.6], [0, 0, height], 0.018, 0.005, 0, 8);
  let n = 0; const made = [], put = (...a) => { const ob = place(...a); made.push(ob); return ob; };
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
      put(sprays[Math.floor(R() * 4)], name + n++, P, dir, norm(add(up, mul(side, 0.4 * (R() - 0.5)))), scale);
      // Some stand up from the bough or hang under it, so it isn't a flat plate.
      if (R() < 0.6) put(sprays[Math.floor(R() * 4)], name + n++, P, norm(add(t, mul(up, (R() < 0.7 ? 1 : -1) * (0.5 + 0.5 * R())))), side, scale * 0.8);
      stations.push({ P: add(P, mul(dir, 0.11 * scale)), out });
    }
    const end = at(0.97), t = along(0.97);
    put(sprays[Math.floor(R() * 4)], name + n++, end, t, norm(cross(side, t)), 0.7 * Math.min(1, 0.45 + L * 1.6));
    tips.push({ P: add(end, mul(t, 0.10)), out, L });
  }
  const whorls = 23;
  for (let k = 0; k < whorls; k++) {
    const u = k / (whorls - 1), z = 0.18 + 1.74 * Math.pow(u, 0.95), L = 0.68 * Math.pow(1 - (z - 0.15) / 1.80, 0.9) + 0.03, count = Math.round(7 - 3 * u), turnBy = R() * 6;
    for (let i = 0; i < count; i++) bough(z + 0.03 * (R() - 0.5), turnBy + (i + 0.3 * (R() - 0.5)) / count * 2 * Math.PI, L * (0.85 + 0.3 * R()), -0.20 + 1.0 * Math.pow(u, 1.3) + 0.3 * (R() - 0.5));
    // Shorter ones between, so the trunk doesn't show.
    if (k < whorls - 1) for (let i = 0; i < 7; i++) bough(z + 0.02 + 0.05 * R(), R() * 6.28, L * (0.35 + 0.45 * R()), 0.1 + 1.0 * Math.pow(u, 1.3) + 0.5 * (R() - 0.5));
  }
  put(sprays[0], name === 'T' ? 'Leader' : name + 'Leader', [0, 0, height - 0.15], [0, 0, 1], [1, 0, 0], 0.7);
  timber.tube([0, 0, height - 0.02], [0, 0, height + 0.04], 0.004, 0.004, 0);
  return { timber, tips, stations, count: n, objects: made };
}
