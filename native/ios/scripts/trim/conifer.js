/* Conifers for the storybook's garland and tree, as Blender meshes (Baku: `ba script`), modelled
   on the plants: fir shoots with flat needles set the way each species sets them, on woody twigs
   with buds; flat fronds of cedar scales; tassels of long pine needles; small cones; and a tree
   that is a trunk with whorls of boughs, each a flat fan of forking twigs, bare near the trunk.
   Lengths in metres. Every vertex carries `nd`: where it is across its needle (0…1), along it
   (0 at the twig … 1 at the tip), and how dry that needle is (0…1), which the material reads. */
import bpy from 'bpy';
import { add, sub, mul, dot, cross, norm, turn, frame, Shape, material, place } from './fir.js';

const DOWN = [0, 0, -1];

/* What sets one species apart. Lengths of needles in metres; angles in radians.
   perM: needles a metre of shoot. lean: how far a needle at the side stands off the shoot; top:
   those on top. flat: how much those below are parted to the sides (1 all round … 0 in a plane).
   lift: how much every needle is swept up and over the shoot. curl: bend towards its upper face.
   groove: depth of the fold down its middle, in widths. tip: width at the tip. bloom: wax on the
   upper face too. droop: how its side shoots hang. */
export const SPECIES = {
  // Caucasian fir: glossy, dark, soft; needles brushed forward over the shoot, parted below.
  nordmann: { needle: 0.024, width: 0.0021, perM: 1500, lean: 1.05, top: 0.55, flat: 0.22, lift: 0.25, curl: 0.10, groove: 0.16, tip: 0.72, twig: 0.0016, fork: 0.95, droop: 0.05,
              greens: [[0, [0.004, 0.022, 0.010]], [0.45, [0.008, 0.038, 0.014]], [0.85, [0.016, 0.060, 0.018]], [1, [0.040, 0.095, 0.022]]], under: [0.30, 0.44, 0.38], stripes: 0.85, bloom: 0.0,
              rough: 0.26, coat: 0.45, thru: [0.20, 0.42, 0.06], bark: [0.075, 0.048, 0.024], bud: [0.14, 0.06, 0.022] },
  // Noble fir: stiff, blue-grey with wax on both faces; every needle swept up like a hockey stick, the shoot bare below.
  noble: { needle: 0.021, width: 0.0018, perM: 2000, lean: 0.95, top: 0.50, flat: 0.70, lift: 0.55, curl: 0.50, groove: 0.10, tip: 0.60, twig: 0.0015, fork: 0.85, droop: 0.0,
           greens: [[0, [0.010, 0.036, 0.030]], [0.45, [0.018, 0.058, 0.046]], [0.85, [0.034, 0.090, 0.068]], [1, [0.060, 0.130, 0.090]]], under: [0.30, 0.44, 0.42], stripes: 0.7, bloom: 0.30,
           rough: 0.42, coat: 0.15, thru: [0.16, 0.36, 0.14], bark: [0.085, 0.05, 0.028], bud: [0.13, 0.055, 0.025] },
  // Norway spruce: short sharp four-sided needles all round the shoot, side shoots hanging.
  spruce: { needle: 0.016, width: 0.0011, perM: 2100, lean: 0.85, top: 0.70, flat: 0.80, lift: 0.10, curl: 0.12, groove: -0.30, tip: 0.25, twig: 0.0015, fork: 0.80, droop: 0.55,
            greens: [[0, [0.005, 0.024, 0.008]], [0.45, [0.010, 0.042, 0.012]], [0.85, [0.020, 0.064, 0.016]], [1, [0.045, 0.090, 0.020]]], under: [0.10, 0.20, 0.12], stripes: 0.25, bloom: 0.0,
            rough: 0.30, coat: 0.30, thru: [0.18, 0.38, 0.05], bark: [0.13, 0.075, 0.03], bud: [0.20, 0.09, 0.03] },
  // Western red cedar: scales, yellow-green and glossy, pale marks beneath.
  cedar: { greens: [[0, [0.012, 0.045, 0.008]], [0.45, [0.024, 0.075, 0.012]], [0.85, [0.045, 0.110, 0.016]], [1, [0.085, 0.150, 0.022]]], under: [0.16, 0.26, 0.10], stripes: 0.25, bloom: 0.0,
           rough: 0.42, coat: 0.10, thru: [0.30, 0.50, 0.06], bark: [0.20, 0.10, 0.045], bud: [0.2, 0.1, 0.04] },
  // White pine: long soft needles in fives, blue-green, hanging.
  pine: { greens: [[0, [0.008, 0.034, 0.022]], [0.45, [0.016, 0.055, 0.032]], [0.85, [0.030, 0.085, 0.044]], [1, [0.060, 0.120, 0.050]]], under: [0.30, 0.44, 0.40], stripes: 0.6, bloom: 0.15,
          rough: 0.30, coat: 0.3, thru: [0.20, 0.42, 0.10], bark: [0.17, 0.10, 0.05], bud: [0.25, 0.12, 0.04] },
};

/* Materials a plant's mesh has: 0 needles, 1 bark, 2 buds and cones. */
export class Plant extends Shape {
  constructor() { super(); this.nd = []; }
  /* Whatever was added without `nd` (bark, buds) gets it. */
  pad(a = 0.5, b = 0.5, c = 0) { for (let n = this.p.length - this.nd.length; n > 0; n -= 3) this.nd.push(a, b, c); }
  wood(A, B, r0, r1, sides = 5, mat = 1) { this.tube(A, B, r0, r1, mat, sides); this.pad(); }

  /* A flat needle: three across, so it folds along its middle, and `at.length` stations along.
     P where it leaves the twig, d the way it points, n the way its upper face looks; it curls
     towards n and sags with its weight. */
  blade(P, d, n, L, w, o, dry = 0) {
    const at = o.at || [0, 0.10, 0.45, 0.85, 0.96, 1], wide = o.wide || [0.30, 0.92, 1, 0.94, o.tip ?? 0.7, 0.3 * (o.tip ?? 0.7)];
    const sx = d[1] * n[2] - d[2] * n[1], sy = d[2] * n[0] - d[0] * n[2], sz = d[0] * n[1] - d[1] * n[0], sl = Math.hypot(sx, sy, sz) || 1;
    const s = [sx / sl, sy / sl, sz / sl], k = this.p.length / 3, curl = o.curl || 0, sag = o.sag || 0, g = (o.groove || 0) * w;
    for (let i = 0; i < at.length; i++) {
      const u = at[i], f = L * u * (1 - 0.18 * Math.abs(curl) * u), up = L * 0.5 * curl * u * u, fall = L * sag * u * u, h = 0.5 * w * wide[i];
      const cx = P[0] + d[0] * f + n[0] * up, cy = P[1] + d[1] * f + n[1] * up, cz = P[2] + d[2] * f + n[2] * up - fall;
      this.p.push(cx - s[0] * h, cy - s[1] * h, cz - s[2] * h, cx - n[0] * g * wide[i], cy - n[1] * g * wide[i], cz - n[2] * g * wide[i], cx + s[0] * h, cy + s[1] * h, cz + s[2] * h);
      this.nd.push(0, u, dry, 0.5, u, dry, 1, u, dry);
      if (i === 0) continue;
      const a = k + 3 * (i - 1), b = k + 3 * i;
      this.fv.push(a, a + 1, b + 1, b, a + 1, a + 2, b + 2, b + 1); this.fs.push(4, 4); this.mat.push(0, 0);
    }
  }
  /* A bud: a pointed egg at the end of a shoot. */
  bud(P, d, L, r) { const M = add(P, mul(d, L * 0.45)); this.tube(P, M, r * 0.75, r, 2, 6); this.tube(M, add(P, mul(d, L)), r, r * 0.12, 2, 6); this.pad(); }

  /* One year's shoot of a fir or spruce: the twig, its needles set as the species sets them, a
     bud at the end if `bud`. `up`: the side of the shoot that faces the light. */
  shoot(R, P, dir, up, len, sp, bud = true) {
    const side = norm(cross(up, dir)), n = Math.round(len * sp.perM), end = add(P, mul(dir, len));
    // The twig bends a little; in three pieces.
    const bow = mul(up, len * 0.04 * (R() - 0.3)), at = u => add(add(P, mul(dir, len * u)), mul(bow, 4 * u * (1 - u)));
    for (let i = 0; i < 3; i++) this.wood(at(i / 3), at((i + 1) / 3), sp.twig * (1.15 - 0.12 * i), sp.twig * (1.15 - 0.12 * (i + 1)));
    for (let i = 0; i < n; i++) {
      const u = (i + R()) / n, a = i * 2.39996 + R() * 0.5, ca = Math.cos(a), sa = Math.sin(a);
      if (R() < 0.05) continue;                                   // some have fallen
      // Those below are parted to the sides; all are swept up by `lift`.
      const below = sa < 0 ? sp.flat : 1, upness = sa * below + sp.lift * (1 - 0.5 * sa);
      const radial = norm(add(mul(side, ca * (1 + 0.6 * (1 - below) * Math.sign(ca) * Math.abs(sa))), mul(up, upness)));
      const onTop = Math.max(0, sa), lean = (sp.lean * (1 - onTop) + sp.top * onTop) * (0.85 + 0.3 * R()) * (1 - 0.35 * Math.max(0, u - 0.8) / 0.2);
      const d = norm(add(mul(dir, Math.cos(lean)), mul(radial, Math.sin(lean))));
      // Its upper face looks up, as near as it can.
      let face = sub(up, mul(d, dot(up, d))); face = turn(norm(face), d, (R() - 0.5) * 0.7);
      // Shorter on top, at the foot of the shoot and round the bud.
      const L = sp.needle * (0.78 + 0.34 * R()) * (1 - 0.30 * onTop) * (0.70 + 0.30 * Math.min(1, u * 5)) * (u > 0.92 ? 0.8 : 1);
      const dry = R() < 0.008 ? 1 : R() < 0.05 ? 0.32 + 0.12 * R() : 0.1 * R();
      this.blade(at(u), d, face, L, sp.width * (0.88 + 0.24 * R()), { curl: sp.curl * (0.6 + 0.8 * R()), sag: 0.03, groove: sp.groove, tip: sp.tip }, dry);
    }
    if (bud) { this.bud(end, dir, sp.twig * 3.2, sp.twig * 1.25); for (const w of [-1, 1]) if (R() < 0.6) this.bud(add(end, mul(side, w * sp.twig)), norm(add(dir, mul(side, w * 0.8))), sp.twig * 2.4, sp.twig * 0.95); }
    return end;
  }
  /* A sprig, as cut for a garland or as the end of a bough: shoots forking in one plane, a
     leader and two side shoots where each year began. `hang`: which way is down for it. */
  sprig(R, P, dir, up, len, sp, depth = 2, hang = DOWN) {
    const years = Math.max(1, Math.round(len / 0.085)), each = len / years;
    let at = P, d = dir;
    for (let y = 0; y < years; y++) {
      const side = norm(cross(up, d)), left = len - y * each;
      if (y > 0 && depth > 0) for (const w of [-1, 1]) {
        if (R() < 0.12) continue;
        const a = sp.fork * (0.85 + 0.3 * R()), L = Math.min(left * (0.50 + 0.25 * R()), 0.16);
        let sd = norm(add(add(mul(d, Math.cos(a)), mul(side, w * Math.sin(a))), mul(up, 0.12 * (R() - 0.6))));
        sd = norm(add(sd, mul(hang, sp.droop * (0.6 + 0.8 * R()))));
        this.sprig(R, at, sd, norm(add(up, mul(side, 0.3 * (R() - 0.5)))), L, sp, depth - 1, hang);
      }
      // Older wood is thicker and has lost some of its needles.
      const old = years - 1 - y, aged = old > 0 ? Object.assign({}, sp, { perM: sp.perM * (old > 1 ? 0.55 : 0.85), twig: sp.twig * (1 + 0.25 * old) }) : sp;
      at = this.shoot(R, at, d, up, each * (0.9 + 0.2 * R()), aged, y === years - 1);
      d = norm(add(add(d, mul(up, 0.10 * (R() - 0.45))), mul(hang, 0.5 * sp.droop * 0.3)));
    }
    return at;
  }

  /* A run of cedar scales, each overlapping the next: a flat ribbon `w` wide. */
  scales(R, P, d, n, L, w) {
    const each = w * 1.25, count = Math.max(1, Math.round(L / (each * 0.8)));
    for (let i = 0; i < count; i++) {
      const u = i / count, A = add(add(P, mul(d, L * u)), mul(n, -L * 0.10 * u * u));
      this.blade(A, norm(add(d, mul(n, -0.2 * u))), n, each, w * (1 - 0.3 * u), { at: [0, 0.45, 1], wide: [0.55, 1, 0.35], groove: -0.22, curl: -0.1 }, R() < 0.03 ? 0.8 : 0.08 * R());
    }
  }
  /* A frond of cedar: flat, feathered twice, its tip hanging. `n`: the face it shows. */
  frond(R, P, dir, n, len, sp, hang = DOWN) {
    const steps = Math.round(len / 0.006), side = norm(cross(n, dir));
    let at = P, d = dir;
    for (let i = 0; i < steps; i++) {
      const u = i / steps, next = add(at, mul(d, len / steps));
      if (u < 0.75) this.wood(at, next, 0.0011 * (1 - 0.6 * u), 0.0011 * (1 - 0.6 * (u + 1 / steps)), 4); else this.scales(R, at, d, n, len / steps, 0.0034);
      if (i > 1) {
        const w = i % 2 ? 1 : -1, a = 0.80 + 0.25 * R(), L = len * (0.16 + 0.42 * Math.sin(Math.PI * Math.min(1, u * 1.15))) * (0.75 + 0.5 * R());
        const bd = norm(add(add(mul(d, Math.cos(a)), mul(side, w * Math.sin(a))), mul(hang, 0.25)));
        // Each branchlet feathered again.
        const twigs = Math.max(2, Math.round(L / 0.0030));
        this.scales(R, at, bd, n, L, 0.0034);
        for (let j = 1; j < twigs; j++) {
          const v = j / twigs, w2 = j % 2 ? 1 : -1, a2 = 0.75 + 0.2 * R(), from = add(at, mul(bd, L * v));
          const td = norm(add(mul(bd, Math.cos(a2)), mul(norm(cross(n, bd)), w2 * Math.sin(a2))));
          this.scales(R, from, td, n, L * (0.34 * (1 - v) + 0.05) * (0.7 + 0.6 * R()), 0.0030);
        }
      }
      at = next; d = norm(add(d, mul(hang, 0.05 + 0.10 * u)));
    }
  }
  /* A tassel of pine: a slender twig, needles in fives, long and soft, hanging with their weight. */
  tassel(R, P, dir, up, len, sp) {
    const side = norm(cross(up, dir)), bundles = Math.round(len * 520);
    this.wood(P, add(P, mul(dir, len)), 0.0017, 0.0011, 5);
    for (let i = 0; i < bundles; i++) {
      const u = 0.12 + 0.88 * (i + R()) / bundles, a = i * 2.39996, lean = 0.55 + 0.35 * R() - 0.25 * u;
      const radial = norm(add(mul(side, Math.cos(a)), mul(up, Math.sin(a))));
      const d0 = norm(add(mul(dir, Math.cos(lean)), mul(radial, Math.sin(lean)))), from = add(P, mul(dir, len * u));
      for (let j = 0; j < 5; j++) {
        const [e, f] = frame(d0), spread = 0.10 + 0.08 * R(), b = j * 1.2566 + R();
        const d = norm(add(d0, add(mul(e, spread * Math.cos(b)), mul(f, spread * Math.sin(b)))));
        const face = norm(sub([0, 0, 1], mul(d, d[2])));
        this.blade(from, d, turn(face, d, (R() - 0.5)), 0.085 * (sp.long || 1) * (0.75 + 0.45 * R()), 0.0008, { at: [0, 0.25, 0.5, 0.75, 1], wide: [0.8, 1, 1, 0.9, 0.3], curl: 0.1 * (R() - 0.5), sag: 0.22 + 0.2 * R(), groove: 0.25 }, R() < 0.04 ? 0.9 : 0.15 * R());
      }
    }
    this.bud(add(P, mul(dir, len)), dir, 0.006, 0.0018);
  }
  /* A small cone, scales open, hanging by its stalk from P. */
  cone(R, P, d, L, r) {
    const [e, f] = frame(d), rows = Math.round(L / 0.0038);
    this.wood(P, add(P, mul(d, L)), r * 0.25, r * 0.1, 5, 2);
    for (let i = 0; i < rows * 5; i++) {
      const u = (i + 0.5) / (rows * 5), a = i * 2.39996, body = Math.sin(Math.PI * Math.pow(u, 0.8)) * 0.85 + 0.15;
      const radial = add(mul(e, Math.cos(a)), mul(f, Math.sin(a))), out = norm(add(mul(radial, 1), mul(d, 0.55)));
      const from = add(add(P, mul(d, L * u)), mul(radial, r * 0.2 * body)), k = this.p.length / 3;
      this.blade(from, out, norm(sub(mul(d, -1), mul(out, -dot(d, out)))), r * 1.05 * body, r * 0.95 * body, { at: [0, 0.6, 1], wide: [0.5, 1, 0.75], groove: 0.12, curl: -0.5 });
      for (let q = this.mat.length - 4; q < this.mat.length; q++) this.mat[q] = 2;
      void k;
    }
  }

  async upload(name, materials) {
    this.pad();
    const ob = await super.upload(name, materials), a = ob.data.attributes.new('nd', 'FLOAT_VECTOR', 'POINT');
    a.data.foreach_set('vector', new Float32Array(this.nd));
    ob.data.update();
    return ob;
  }
}

/* Needles of a species: each its own green, paler and striped beneath, waxy, the highlight broken
   by an uneven surface, light coming through, some yellowed or brown at the tip, a few dead.
   `frost` 0…1: how much snow lies on what faces up; `scale`: of its patches. */
export function foliage(sp, name = 'Needles', frost = 0, scale = 30) {
  const m = material(name, [
    ['geo', 'ShaderNodeNewGeometry'],
    ['nd', 'ShaderNodeAttribute', { attribute_name: 'nd' }],
    ['at', 'ShaderNodeSeparateXYZ', {}, { Vector: 'nd.Vector' }],
    ['hue', 'ShaderNodeValToRGB', {}, { Fac: 'geo.Random Per Island' }],
    // Beneath: two pale bands either side of the midrib.
    ['off', 'ShaderNodeMath', { operation: 'SUBTRACT' }, { 0: 'at.X', 1: 0.5 }],
    ['abs', 'ShaderNodeMath', { operation: 'ABSOLUTE' }, { 0: 'off.Value' }],
    ['band', 'ShaderNodeMapRange', {}, { Value: 'abs.Value', 'From Min': 0.08, 'From Max': 0.20, 'To Min': 0, 'To Max': 1 }],
    ['rimless', 'ShaderNodeMapRange', {}, { Value: 'abs.Value', 'From Min': 0.46, 'From Max': 0.36, 'To Min': 0, 'To Max': 1 }],
    ['stripe', 'ShaderNodeMath', { operation: 'MULTIPLY' }, { 0: 'band.Result', 1: 'rimless.Result' }],
    ['back', 'ShaderNodeMath', { operation: 'MULTIPLY' }, { 0: 'stripe.Value', 1: 'geo.Backfacing' }],
    ['wax', 'ShaderNodeMath', { operation: 'MAXIMUM' }, { 0: 'back.Value', 1: sp.bloom }],
    ['waxed', 'ShaderNodeMath', { operation: 'MULTIPLY' }, { 0: 'wax.Value', 1: sp.stripes }],
    ['green', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'waxed.Value', A: 'hue.Color', B: [...sp.under, 1] }],
    // Paler where it joins the twig.
    ['foot', 'ShaderNodeMapRange', {}, { Value: 'at.Y', 'From Min': 0.0, 'From Max': 0.14, 'To Min': 0.55, 'To Max': 0 }],
    ['footed', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'foot.Result', A: 'green.Result', B: [0.10, 0.13, 0.03, 1] }],
    // Dry: the whole needle when `dry` is near 1, otherwise only from the tip back.
    ['reach', 'ShaderNodeMapRange', {}, { Value: 'at.Z', 'From Min': 0.3, 'From Max': 1, 'To Min': 0.90, 'To Max': -0.2 }],
    ['edge', 'ShaderNodeMath', { operation: 'ADD' }, { 0: 'reach.Result', 1: 0.10 }],
    ['dryness', 'ShaderNodeMapRange', { interpolation_type: 'SMOOTHSTEP' }, { Value: 'at.Y', 'From Min': 'reach.Result', 'From Max': 'edge.Value', 'To Min': 0, 'To Max': 1 }],
    ['some', 'ShaderNodeMath', { operation: 'GREATER_THAN' }, { 0: 'at.Z', 1: 0.3 }],
    ['dried', 'ShaderNodeMath', { operation: 'MULTIPLY' }, { 0: 'dryness.Result', 1: 'some.Value' }],
    ['col0', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'dried.Value', A: 'footed.Result', B: [0.12, 0.065, 0.022, 1] }],
    // Snow on what faces up, in patches.
    ['n', 'ShaderNodeTexNoise', {}, { Scale: scale, Detail: 3 }],
    ['xyz', 'ShaderNodeSeparateXYZ', {}, { Vector: 'geo.True Normal' }],
    ['flip', 'ShaderNodeMath', { operation: 'ABSOLUTE' }, { 0: 'xyz.Z' }],
    ['upw', 'ShaderNodeMapRange', {}, { Value: 'flip.Value', 'From Min': 0.25, 'From Max': 0.85, 'To Min': 0, 'To Max': 1 }],
    ['patch', 'ShaderNodeMapRange', {}, { Value: 'n.Fac', 'From Min': 0.66 - 0.36 * frost, 'From Max': 0.84 - 0.36 * frost, 'To Min': 0, 'To Max': 1 }],
    ['f', 'ShaderNodeMath', { operation: 'MULTIPLY', use_clamp: true }, { 0: 'upw.Result', 1: 'patch.Result' }],
    ['snowed', 'ShaderNodeMath', { operation: 'MULTIPLY' }, { 0: 'f.Value', 1: frost > 0 ? 1 : 0 }],
    ['col', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'snowed.Value', A: 'col0.Result', B: [0.82, 0.87, 0.93, 1] }],
    // The gloss is never even: finer and coarser unevenness in how rough it is.
    ['fine', 'ShaderNodeTexNoise', {}, { Scale: 900, Detail: 2 }],
    ['rough', 'ShaderNodeMapRange', {}, { Value: 'fine.Fac', 'From Min': 0.3, 'From Max': 0.7, 'To Min': sp.rough * 0.7, 'To Max': sp.rough * 1.6 }],
    ['matte', 'ShaderNodeMath', { operation: 'MAXIMUM' }, { 0: 'waxed.Value', 1: 'snowed.Value' }],
    ['rougher', 'ShaderNodeMapRange', {}, { Value: 'matte.Value', 'From Min': 0, 'From Max': 1, 'To Min': 'rough.Result', 'To Max': 0.65 }],
    ['shine', 'ShaderNodeMapRange', {}, { Value: 'matte.Value', 'From Min': 0, 'From Max': 1, 'To Min': sp.coat, 'To Max': 0 }],
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'col.Result', Roughness: 'rougher.Result', 'Specular IOR Level': 0.5, 'Coat Weight': 'shine.Result', 'Coat Roughness': 0.18 }],
    ['thru', 'ShaderNodeBsdfTranslucent', {}, { Color: [...sp.thru, 1] }],
    ['live', 'ShaderNodeMath', { operation: 'SUBTRACT', use_clamp: true }, { 0: 0.34, 1: 'dried.Value' }],
    ['m', 'ShaderNodeMixShader', {}, { Fac: 'live.Value', 1: 'b.BSDF', 2: 'thru.BSDF' }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'm.Shader' }],
  ]);
  const e = m.node_tree.nodes.get('Color Ramp').color_ramp.elements;
  while (e.length < sp.greens.length) e.new(0.5);
  sp.greens.forEach(([at, c], i) => { e[i].position = at; e[i].color = [...c, 1]; });
  return m;
}
/* Twigs: brown, a little rough to the eye and to the light. */
export function twigs(sp, name = 'Bark') {
  return material(name, [
    ['n', 'ShaderNodeTexNoise', {}, { Scale: 600, Detail: 4 }],
    ['c', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'n.Fac', A: [...mul(sp.bark, 0.55), 1], B: [...mul(sp.bark, 1.35), 1] }],
    ['bump', 'ShaderNodeBump', {}, { Strength: 0.5, Distance: 0.0004, Height: 'n.Fac' }],
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'c.Result', Roughness: 0.72, 'Sheen Weight': 0.3, Normal: 'bump.Normal' }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }],
  ]);
}
/* Buds and cones: red-brown, a little resin on them. */
export function buds(sp, name = 'Bud') {
  return material(name, [
    ['geo', 'ShaderNodeNewGeometry'],
    ['c', 'ShaderNodeMix', { data_type: 'RGBA' }, { Factor: 'geo.Random Per Island', A: [...mul(sp.bud, 0.6), 1], B: [...mul(sp.bud, 1.5), 1] }],
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'c.Result', Roughness: 0.45, 'Coat Weight': 0.25 }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }],
  ]);
}
export function snow(name = 'Snow') {
  return material(name, [
    ['n', 'ShaderNodeTexNoise', {}, { Scale: 260, Detail: 3 }],
    ['bump', 'ShaderNodeBump', {}, { Strength: 0.25, Distance: 0.001, Height: 'n.Fac' }],
    ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': [0.86, 0.90, 0.95, 1], Roughness: 0.6, 'Subsurface Weight': 1, 'Subsurface Radius': [0.02, 0.03, 0.05], 'Subsurface Scale': 0.5, Normal: 'bump.Normal' }],
    ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }],
  ]);
}

/* A tree `H` tall at the origin, built as it grows: a trunk; a whorl of boughs where each year
   began, longer and lower the older; a few weaker ones between; each bough a flat fan that forks
   where its own years began, bare near the trunk, its foliage copies of `shoots` (meshes of one
   shoot each, pointing along x, up along z). `look`:
     whorls: how many. wide: the lowest bough, of the height. per: boughs a whorl. between: weak
     ones between two whorls. rise: how the boughs stand, [lowest, highest], radians above level.
     year: a year's growth along a bough, metres: it forks that often. tip: how the ends turn up. hang: how the side twigs hang. bare: the share of a bough next to
     the trunk without needles. pads: a mesh of snow to lay on some shoots, and how many (0…1).
   Returns the timber (still to upload), the ends of its boughs, where its shoots are, and what it made. */
export function conifer(R, shoots, look, H = 2.0, name = 'T') {
  const timber = new Shape(), tips = [], stations = [], made = [];
  let n = 0;
  const put = (mesh, P, d, up, scale) => { const ob = place(mesh, name + n++, P, d, up, scale); made.push(ob); return ob; };
  const pick = () => shoots[Math.floor(R() * shoots.length)];
  /* Foliage from A to B, a shoot's length at a time. */
  function clothe(A, B, up, out, thin = 1) {
    const L = Math.hypot(...sub(B, A)), d = norm(sub(B, A)), count = Math.max(1, Math.round(L / 0.085));
    for (let i = 0; i < count; i++) {
      if (R() > thin) continue;
      const P = add(A, mul(d, L * i / count)), u2 = norm(add(up, mul(cross(d, up), 0.5 * (R() - 0.5))));
      put(pick(), P, norm(add(d, mul(up, 0.12 * (R() - 0.5)))), u2, (L / count) / 0.085 * (0.92 + 0.2 * R()));
      stations.push({ P: add(P, mul(d, 0.04)), out });
      if (look.pads && u2[2] > 0.55 && R() < look.pads.share) put(look.pads.meshes[Math.floor(R() * look.pads.meshes.length)], add(P, mul(up, 0.004)), d, [0, 0, 1], (L / count) / 0.085 * (1.3 + 0.9 * R()));
    }
  }
  /* A woody axis from A: it forks every year's growth into a leader and two side twigs in its own plane. */
  function limb(A, dir, up, L, level, out, bare) {
    const steps = Math.max(2, Math.round(L / 0.05)), side0 = norm(cross(up, dir)), year = (look.year ?? 0.11) * (1 + 0.45 * R());
    let P = A, d = dir, since = year * (0.5 + 0.5 * R()), sign = R() < 0.5 ? 1 : -1;
    for (let i = 0; i < steps; i++) {
      const u = i / steps, s = L / steps, r0 = (0.0022 + 0.016 * L * (1 - u)) * (level ? 0.6 : 1), r1 = (0.0022 + 0.016 * L * (1 - u - 1 / steps)) * (level ? 0.6 : 1);
      // The end turns up to the light; a long bough sags in the middle.
      d = norm(add(d, add(mul([0, 0, 1], look.tip * s * (u > 0.5 ? 2.2 : -0.6 * L)), mul(side0, 0.08 * (R() - 0.5)))));
      const Q = add(P, mul(d, s)), up2 = norm(cross(cross(d, up), d));
      timber.tube(P, Q, r0, Math.max(r1, 0.0015), 0, level ? 4 : 6);
      if (u >= bare) clothe(P, Q, up2, out, level === 0 ? 1 : 0.92);
      since += s;
      if (since > year && u > 0.12 && u < 0.93) {
        since = 0;
        for (const w of [sign, -sign]) {
          const a = 0.95 + 0.25 * R(), left = L * (1 - u), side = norm(cross(up2, d));
          let sd = norm(add(add(mul(d, Math.cos(a)), mul(side, w * Math.sin(a))), mul([0, 0, -1], look.hang * (0.5 + R()))));
          const SL = Math.min(left * (0.55 + 0.3 * R()), 0.42) * (level === 0 ? 1 : 0.8);
          if (SL < 0.05) continue;
          if (level < 2) limb(Q, sd, up2, SL, level + 1, out, Math.max(0, bare - u) * 0.5);
          else clothe(Q, add(Q, mul(sd, SL)), up2, out);
        }
        sign = -sign;
      }
      P = Q;
    }
    put(pick(), P, d, norm(cross(cross(d, up), d)), 0.9);
    return { P, d };
  }
  function bough(z, azimuth, L, rise, weak) {
    const out = [Math.cos(azimuth), Math.sin(azimuth), 0], dir = norm([out[0] * Math.cos(rise), out[1] * Math.cos(rise), Math.sin(rise)]);
    const up = norm(cross(cross(dir, [0, 0, 1]), dir)), end = limb([0, 0, z], dir, up, L, 0, out, weak ? look.bare * 0.5 : look.bare);
    if (!weak) tips.push({ P: add(end.P, mul(end.d, 0.07)), out, L });
  }
  // The trunk, a little out of true.
  const lean = [0.012 * (R() - 0.5), 0.012 * (R() - 0.5)];
  for (let i = 0; i < 16; i++) { const a = i / 16, b = (i + 1) / 16; timber.tube([lean[0] * a * H, lean[1] * a * H, -0.1 + (H + 0.08) * a], [lean[0] * b * H, lean[1] * b * H, -0.1 + (H + 0.08) * b], 0.040 * (1 - a) + 0.005, 0.040 * (1 - b) + 0.005, 0, 10); }
  // Each year's leader is a little longer than the last, until the top.
  const zs = []; { let z = look.foot ?? 0.20, step = (H - 0.42 - z) / (look.whorls - 1); for (let k = 0; k < look.whorls; k++) { zs.push(z); z += step * (0.9 + 0.2 * R()) * (0.88 + 0.24 * k / look.whorls); } }
  zs.forEach((z, k) => {
    const u = k / (look.whorls - 1), L = look.wide * H * Math.pow(1 - (z - 0.1) / (H - 0.02), look.taper ?? 0.85) + 0.05, rise = look.rise[0] + (look.rise[1] - look.rise[0]) * Math.pow(u, 1.2);
    const count = Math.max(3, Math.round(look.per - 1.5 * u + R())), turnBy = R() * 6.28;
    for (let i = 0; i < count; i++) bough(z + 0.025 * (R() - 0.5), turnBy + (i + 0.35 * (R() - 0.5)) / count * 2 * Math.PI, L * (0.86 + 0.26 * R()), rise + 0.16 * (R() - 0.5), false);
    const next = zs[k + 1] ?? H - 0.3;
    for (let i = 0; i < look.between; i++) bough(z + (next - z) * (0.25 + 0.6 * R()), R() * 6.28, L * (0.35 + 0.3 * R()), rise + 0.15 + 0.3 * (R() - 0.5), true);
  });
  // The leader, and last year's whorl of buds grown out under it.
  const top = zs[zs.length - 1] + 0.14;
  for (let i = 0; i < 5; i++) bough(top, i * 1.2566 + R(), 0.16 + 0.05 * R(), 0.75, true);
  clothe([lean[0] * H, lean[1] * H, top - 0.05], [lean[0] * H, lean[1] * H, H - 0.03], [1, 0, 0], [0, -1, 0]);
  return { timber, tips, stations, count: n, objects: made };
}

/* A tree as one draws it from memory: no gaps. A cone `H` tall clothed all over in shoots, in deep
   skirts that overlap like a fir's tiers, each skirt's edge a fringe of tips, and more green behind
   it so no trunk shows. `look`: wide: its half-width at the foot, of the height. tiers: how many
   skirts. step: how far each stands out over the next. thick: shoots a square metre. droop: how the
   shoots hang, radians below level at the foot. pads as for `conifer`. Returns what `conifer` does. */
export function lush(R, shoots, look, H = 2.0, name = 'T') {
  const timber = new Shape(), tips = [], stations = [], made = [], foot = look.foot ?? 0.13;
  let n = 0;
  const put = (mesh, P, d, up, k) => { const ob = place(mesh, name + n++, P, d, up, k); made.push(ob); return ob; };
  for (let i = 0; i < 12; i++) timber.tube([0, 0, -0.1 + (H + 0.06) * i / 12], [0, 0, -0.1 + (H + 0.06) * (i + 1) / 12], 0.045 * (1 - i / 12) + 0.005, 0.045 * (1 - (i + 1) / 12) + 0.005, 0, 10);
  // Skirts get closer together towards the top, and stand at no exact height round the tree.
  const at = u => Math.pow(u, 0.88) * look.tiers;
  const wave = Array.from({ length: 5 }, () => [R() * 6.28, 0.5 + R()]);
  // Round a skirt it's boughs, not a hem: each stands out by itself, fewer towards the top, those of one skirt between those of the next.
  const reach = (u, a) => { const t = at(u) + 0.14 * Math.sin(2 * a + wave[0][0]) + 0.10 * Math.sin(5 * a + wave[1][0]), tier = Math.floor(t), f = t - tier;
    const boughs = Math.max(5, Math.round((look.boughs ?? 17) * (1 - 0.75 * u))), b = Math.pow(0.5 + 0.5 * Math.cos(boughs * a + tier * 2.4 + 0.9 * Math.sin(2 * a + tier)), 0.8), own = Math.sin(Math.floor((boughs * a + tier * 2.4) / 6.283 + 0.5) * 12.9 + tier * 7.7);
    return { r: look.wide * H * Math.pow(1 - u, look.taper ?? 0.95) * (1 + look.step * (0.45 - f) + (0.17 * b - 0.10 + 0.07 * own) * (1 - 0.5 * f)) + 0.015 + 0.06 * u * u * u, f, b }; };
  for (const [share, inset, size] of [[0.30, 0.66, 1.15], [0.30, 0.84, 1.05], [0.40, 1.0, 0.92]]) {
    const area = Math.PI * look.wide * H * H, count = Math.round(area * look.thick * share);
    for (let i = 0; i < count; i++) {
      const u = 1 - Math.sqrt(1 - 0.985 * (i + R()) / count), a = i * 2.39996 + 0.5 * R(), z = foot + (H - foot - 0.04) * u, { r, f, b } = reach(u, a);
      const out = [Math.cos(a), Math.sin(a), 0], k = size * (look.size ?? 1) * (0.80 + 0.40 * R()) * (1 - 0.42 * u), long = 0.15 * k;
      // A skirt's lower edge hangs and reaches out; above it they lie closer along the slope. Near the top they rise.
      const pitch = -look.droop * (1 - u) * (1.0 - 0.9 * f) - 0.25 * (1 - b) * (1 - u) + 1.05 * Math.pow(u, 3) + 0.45 * (R() - 0.5), yaw = 1.5 * (R() - 0.5);
      const flat = norm([out[0] * Math.cos(yaw) - out[1] * Math.sin(yaw), out[1] * Math.cos(yaw) + out[0] * Math.sin(yaw), 0]), d = norm([flat[0] * Math.cos(pitch), flat[1] * Math.cos(pitch), Math.sin(pitch)]);
      const P = add([0, 0, z], mul(out, Math.max(0, r * inset - long * 0.75))), up = norm(add([0, 0, 1], mul(cross(d, [0, 0, 1]), 0.9 * (R() - 0.5))));
      put(shoots[Math.floor(R() * shoots.length)], P, d, up, k);
      if (inset < 1) { if (look.deep && R() < 0.5) stations.push({ P: add(P, mul(d, long)), out, f, deep: true }); continue; }
      const end = add(P, mul(d, long));
      stations.push({ P: end, out, f });
      if (f < 0.35 && R() < 0.25) tips.push({ P: add(end, mul(d, 0.02)), out, L: r });
      if (look.pads) for (let j = 0; j < 4; j++) if (R() < look.pads.share * (1 - 0.4 * f)) put(look.pads.meshes[Math.floor(R() * look.pads.meshes.length)], add(P, add(mul(d, long * (0.15 + 0.2 * j)), [0.02 * (R() - 0.5), 0.02 * (R() - 0.5), 0.003])), d, [0, 0, 1], 0.55 + 0.55 * R());
    }
  }
  // A full tree runs right up to a point under the star, no bare leader.
  if (look.point) for (let i = 0; i < 90; i++) { const u = i / 90, a = i * 2.39996, z = H * (0.80 + 0.17 * u), r = look.wide * H * Math.pow(1 - z / H, look.taper ?? 0.95) * 0.75, rise = -0.1 + 0.6 * u, d = norm([Math.cos(a) * Math.cos(rise), Math.sin(a) * Math.cos(rise), Math.sin(rise)]);
    const P = [r * Math.cos(a) * 0.5, r * Math.sin(a) * 0.5, z]; put(shoots[i % shoots.length], P, d, norm(cross(cross(d, [0, 0, 1]), d)), 0.95 - 0.45 * u); stations.push({ P: add(P, mul(d, 0.1)), out: [Math.cos(a), Math.sin(a), 0], f: 0 }); }
  for (let i = 0; i < 26; i++) { const a = i * 2.4, rise = 0.5 + 0.9 * i / 26, d = norm([Math.cos(a) * Math.cos(rise), Math.sin(a) * Math.cos(rise), Math.sin(rise)]); put(shoots[i % shoots.length], [0, 0, H - 0.20 + 0.11 * i / 26], d, norm(cross(cross(d, [0, 0, 1]), d)), 0.60); }
  return { timber, tips, stations, count: n, objects: made };
}

/* Lumps of snow to lie along a shoot: flattened, uneven. Meshes, hidden. */
export async function pads(R, material_, count = 4, round = false) {
  const meshes = [];
  for (let k = 0; k < count; k++) {
    const s = new Shape(), nu = round ? 16 : 10, nv = round ? 12 : 6, len = (round ? 0.055 : 0.085) * (0.8 + 0.4 * R()), wide = round ? 0.013 + 0.007 * R() : 0.020 + 0.012 * R(), tall = round ? 0.010 + 0.005 * R() : 0.007 + 0.006 * R(), ph = R() * 6;
    const at = (i, j) => { const u = round ? 0.5 - 0.5 * Math.cos(Math.PI * i / nu) : i / nu, a = j / nv * 2 * Math.PI, bulge = Math.sin(Math.PI * u) ** 0.6 * (0.8 + 0.25 * Math.sin(u * 9 + ph)); return [len * u, wide * bulge * Math.cos(a) * (1 + (round ? 0.08 : 0.2) * Math.sin(3 * a + ph)), Math.max(-0.002, tall * bulge * Math.sin(a) * (a < Math.PI ? 1.6 : 0.3))]; };
    for (let i = 0; i < nu; i++) for (let j = 0; j < nv; j++) s.quad(at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1), 0);
    const ob = await s.upload('Pad' + k, [material_]); ob.hide_render = true; ob.data.shade_smooth(); meshes.push(ob.data);
  }
  return meshes;
}
