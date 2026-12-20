'use strict';
/* Designs 2 to 4. */
(function () {
  const { hex, dirAE, lightsFrom, WARM, XMAS, plateDraw, RAD, TAU } = G.dz, O = G.orn;
  const bandFill = (T, va, vb, o) => T.op(o, c => c.fillRect(-2, T.y(vb), T.W + 4, T.y(va) - T.y(vb)));
  const lineAt = (T, vv, px, o) => T.op(o, c => c.fillRect(-2, T.y(vv) - px / 2, T.W + 4, px));

  /* ======================= 2. HEARTH: carved walnut and brass, firelight on oak ======================= */
  G.designs.push({
    id: 'hearth', name: 'Hearth', sub: 'Carved walnut and brass \u00b7 lamplight on oak', scene: 'falls',
    build(month) {
      const yc = 1.70, cy = yc - 0.74;
      const p = new G.Profile();
      p.to(0.96, 0.07).to(1.04, 0.07).mark('foot0').bead(1.04, 0.20, 0.055).mark('foot1')
        .to(1.01, 0.215).to(1.0, 0.235).mark('cove0')
        .cubic([0.90, 0.25], [0.87, 0.30], [0.87, 0.36]).mark('band0')
        .to(0.875, 0.70).mark('band1')
        .to(0.895, 0.715).bead(0.895, 0.775, 0.028).mark('ring').to(0.875, 0.79).mark('sh0')
        .cubic([0.86, 0.86], [0.76, 0.88], [0.725, 0.90]).mark('sh1')
        .to(0.715, 0.905).bead(0.70, 0.945, 0.02).mark('rope').to(0.672, cy).to(0.655, cy + 0.006).finish();
      const v = p.v, T = new G.Tile(p, 6, G.quality.tileH), W = T.W;
      const wal = '#553018', walD = '#2c160a', walL = '#7d5230', brass = '#ecc67c';
      T.base({ color: wal, metal: 0, rough: 0.40, coat: 0.5 });
      /* the figure of the wood: long wandering streaks, light and dark */
      T.paint(c => { const r = G.rng(5); for (let i = 0; i < 240; i++) { const y = r() * T.H, a = 3 + r() * 9, ph = r() * 6.28, f = 1 + Math.floor(r() * 3);
        c.strokeStyle = r() < 0.55 ? walD : walL; c.globalAlpha = 0.08 + 0.2 * r(); c.lineWidth = 1 + r() * 4; c.beginPath();
        for (let x = -8; x <= W + 8; x += 8) { const yy = y + a * Math.sin(x / W * TAU * f + ph); if (x === -8) c.moveTo(x, yy); else c.lineTo(x, yy); } c.stroke(); } c.globalAlpha = 1; });
      /* brass: the beaded ring over the carving and the collar */
      bandFill(T, v.band1 + 0.003, v.sh0 - 0.002, { color: brass, metal: 1, rough: 0.2, coat: 0 });
      bandFill(T, v.sh1 + 0.002, 1.01, { color: brass, metal: 1, rough: 0.2, coat: 0 });
      T.op({ amp: 0.015, width: 0.014 }, c => { for (let i = 0; i < 10; i++) T.place(c, (i + 0.5) / 10, (v.band1 + v.ring) / 2 + 0.006, k => O.disc(k, 0, 0, 0.022)); });
      T.op({ amp: 0.011, width: 0.01 }, c => { for (let i = 0; i < 12; i++) T.place(c, (i + 0.5) / 12, v.rope - 0.022 / p.L, k => { k.rotate(0.7); O.ellipse(k, 0, 0, 0.011, 0.03); }); });
      /* the carved band: a darker cut-back ground, and a garland of oak leaves and acorns on a winding stem */
      const vm = (v.band0 + v.band1) / 2, bw = TAU * 0.872 / 6, e0 = v.band0 + 0.03 / p.L, e1 = v.band1 - 0.03 / p.L;
      bandFill(T, e0, e1, { amp: -0.012, width: 0.012, color: walD, metal: 0, rough: 0.6, coat: 0.15 });
      T.op({ amp: -0.003, width: 0.003 }, c => { const r = G.rng(3); for (let i = 0; i < 1100; i++) O.disc(c, r() * W, T.y(G.mix(e0, e1, r())), 1.4); });
      const sy = t => 0.058 * Math.sin(t * TAU), sx = t => (t - 0.5) * bw;
      T.op({ amp: 0.022, width: 0.016, color: wal, metal: 0, rough: 0.36, coat: 0.5 }, c => T.place(c, 0.5, vm, k => { k.lineWidth = 0.024; k.lineCap = 'round'; k.beginPath(); for (let i = -2; i <= 42; i++) { const t = i / 40; if (i === -2) k.moveTo(sx(t), sy(t)); else k.lineTo(sx(t), sy(t)); } k.stroke(); }));
      const leaves = [[0.02, 0.8, 0.21], [0.16, -2.45, 0.20], [0.33, 2.6, 0.20], [0.52, -0.8, 0.21], [0.66, 0.6, 0.20], [0.83, -0.55, 0.20], [0.26, 0.3, 0.15], [0.76, 3.45, 0.15], [0.43, -2.9, 0.14], [0.93, 2.9, 0.14]];
      T.op({ amp: 0.042, width: 0.036, color: walL, alpha: 0.6, metal: 0, rough: 0.34, coat: 0.5 }, c => T.place(c, 0.5, vm, k => { for (const l of leaves) { k.save(); k.translate(sx(l[0]), sy(l[0])); k.rotate(l[1]); O.leaf(k, l[2], l[2] * 0.66, 3, 0.12); k.restore(); } }));
      T.op({ amp: -0.010, width: 0.006, color: walD, alpha: 0.8 }, c => T.place(c, 0.5, vm, k => { for (const l of leaves) { k.save(); k.translate(sx(l[0]), sy(l[0])); k.rotate(l[1]); O.leafVeins(k, l[2], l[2] * 0.66, 3, 0.007, 0.12); k.restore(); } }));
      const acorns = [[0.10, -1.9], [0.125, -2.4], [0.60, 1.2], [0.625, 0.75], [0.43, 2.2], [0.93, -1.0]];
      T.op({ amp: 0.030, width: 0.02, color: walL, alpha: 0.4, metal: 0, rough: 0.3, coat: 0.5 }, c => T.place(c, 0.5, vm, k => { for (const a of acorns) { k.save(); k.translate(sx(a[0]), sy(a[0])); k.rotate(a[1]); O.ellipse(k, 0, 0.062, 0.021, 0.032); k.restore(); } }));
      T.op({ amp: 0.012, width: 0.01, color: walD, alpha: 0.5 }, c => T.place(c, 0.5, vm, k => { for (const a of acorns) { k.save(); k.translate(sx(a[0]), sy(a[0])); k.rotate(a[1]); O.ellipse(k, 0, 0.040, 0.025, 0.016); k.restore(); } }));
      /* borders of the band, a reeded foot, a fine line on the shoulder */
      lineAt(T, v.band0 + 0.012 / p.L, 4, { amp: -0.006, width: 0.004 }); lineAt(T, v.band1 - 0.012 / p.L, 4, { amp: -0.006, width: 0.004 });
      T.op({ amp: 0.014, width: 0.02 }, c => { for (let i = 0; i < 7; i++) T.place(c, (i + 0.5) / 7, (v.foot0 + v.foot1) / 2, k => { k.rotate(-0.5); O.ellipse(k, 0, 0, 0.034, 0.075); }); });
      lineAt(T, (v.sh0 + v.sh1) / 2, 3, { amp: -0.005, width: 0.004 });
      T.finish();
      const m = new G.MeshB(); G.lathe(m, p, T, { nu: G.quality.nu, nv: G.quality.nv });
      const wood = { patina: hex('#1c0e06'), patinaAmt: 0.85, wearCol: hex('#9a6a3a'), wear: 0.25, roughVar: 0.1, grain: 0.8, coatRough: 0.10 };
      const parts = [{ mesh: m.upload(), tile: T, mat: wood }];
      /* four brass bun feet */
      const f = new G.MeshB(); G.ball(f, [0, 0.062, 0.93], 0.105, 0.6, 12); f.spin(0, 4, Math.PI / 4);
      parts.push({ mesh: f.upload(), mat: { alb: hex(brass), metal: 1, rough: 0.22, patina: hex('#2a1808'), patinaAmt: 0.5, wearCol: hex('#f6dca0'), wear: 0.3, roughVar: 0.2, aniso: 0.6 } });
      /* a screwed-on brass plate */
      const pl = new G.Plate({ r: 0.924, y0: 0.43, y1: 0.63, half: 0.40, slope: 0.015, W: G.quality.plateW });
      const style = { shape: 'rect', corner: 0.16, rim: brass, face: '#f7dfa6', ink: '#1a1008', inkMetal: 0, studs: true, rule: true, font: '"Copperplate", "Baskerville", Georgia, serif', weight: 'bold', size: 0.36, upper: true, spacing: 0.10, thick: 0.016, faceRough: 0.42, rimRough: 0.18, ty: 0.53 };
      pl.build(plateDraw(style, month));
      parts.push({ mesh: pl.mesh(), tile: pl, plate: pl, mat: { patina: hex('#2a1808'), patinaAmt: 0.45, wearCol: hex('#f6dca0'), wear: 0.15, roughVar: 0.14, aniso: 0.5 } });
      return { parts, yc, collarY: -0.74, footR: 1.08, height: cy, plate: pl, plateStyle: style };
    },
    env: {
      seed: 5.1, bokehR: 0.016,
      wallLo: [0.03, 0.014, 0.008], wallHi: [0.075, 0.036, 0.018], ceil: [0.05, 0.03, 0.02], floor: [0.02, 0.012, 0.008],
      win: { az: -118 * RAD, el: 24 * RAD, w: 0.2, h: 0.3, lo: [1.6, 2.4, 4.4], hi: [0.7, 1.1, 2.6] },
      soft: { az: 30 * RAD, el: 52 * RAD, r: 0.36, inner: 0.5, col: [7.0, 4.2, 1.9] },
      glows: [{ az: 38 * RAD, el: -9 * RAD, k: 22, col: [2.2, 0.7, 0.14] }, { az: 180 * RAD, el: 10 * RAD, k: 3, col: [1.3, 0.9, 0.55] }, { az: -12 * RAD, el: 30 * RAD, k: 14, col: [0.10, 0.05, 0.02] }],
      lights: lightsFrom(G.rng(23), [
        { n: 30, az: [-34, 34], el: [9, 30], cols: XMAS, b: 1.2, swag: 6, loops: 3 },
        { n: 20, az: [-10, 10], el: [-5.5, 9], cols: WARM, b: 0.42 },
        { n: 12, az: [130, 230], el: [30, 60], cols: WARM, b: 2.0, r: 0.005 }]),
    },
    keyDir: V3.norm(dirAE(30 * RAD, 52 * RAD)), keyCol: [2.3, 1.55, 0.85], lightSize: 0.08,
    table: { kind: 1, a: hex('#6b4324'), b: hex('#3b2212'), rough: 0.26, spec: 0.6, dof: 0.9 },
    rim: [1.0, 0.86, 0.66], baseCol: [0.10, 0.05, 0.025], glow: [1.0, 0.95, 0.9],
    inside: { key: [1.06, 0.97, 0.86], amb: [0.60, 0.62, 0.68], emis: 5 },
    snow: { mix: [0.12, 0.06], glitter: [1.0, 0.85, 0.5] },
    exposure: 1.0, bloom: 0.08,
  });

  /* ======================= 3. WINTER PALACE: silver and guilloche enamel, moonlight on velvet ======================= */
  G.designs.push({
    id: 'palace', name: 'Palace', sub: 'Silver and guilloch\u00e9 enamel \u00b7 moonlight on velvet', scene: 'village',
    build(month) {
      const yc = 2.06, cy = yc - 0.74;
      const p = new G.Profile();
      p.to(0.93, 0.0).to(0.97, 0.012).bead(0.97, 0.075, 0.03).mark('f0').to(0.945, 0.088).to(0.94, 0.10).mark('laurel0')
        .cubic([0.93, 0.19], [0.79, 0.16], [0.715, 0.27]).mark('laurel1')
        .to(0.70, 0.28).bead(0.70, 0.325, 0.022).mark('pearlA').to(0.685, 0.335).mark('en0')
        .cubic([0.615, 0.47], [0.615, 0.68], [0.70, 0.82]).mark('en1')
        .to(0.712, 0.83).bead(0.712, 0.875, 0.022).mark('pearlB').to(0.70, 0.885).mark('cup0')
        .cubic([0.72, 0.99], [0.87, 1.03], [0.875, 1.15]).mark('cup1')
        .to(0.885, 1.16).bead(0.87, 1.205, 0.018).mark('lip')
        .cubic([0.84, 1.24], [0.72, 1.27], [0.672, cy]).to(0.655, cy + 0.006).finish();
      const v = p.v, T = new G.Tile(p, 8, G.quality.tileH), W = T.W;
      const sil = '#eeeef2', silM = '#c9cbd2', en = '#5f97d8', enD = '#2f62ad';
      T.base({ color: sil, metal: 1, rough: 0.16 });
      /* translucent blue enamel over engine-turned silver: waves cut under a glassy coat */
      bandFill(T, v.en0, v.en1, { color: en, metal: 0.92, rough: 0.2, coat: 1 });
      T.paint(c => { const g = c.createLinearGradient(0, T.y(v.en1), 0, T.y(v.en0)); g.addColorStop(0, 'rgba(47,98,173,0.55)'); g.addColorStop(0.5, 'rgba(47,98,173,0)'); g.addColorStop(1, 'rgba(47,98,173,0.6)'); c.fillStyle = g; c.fillRect(-2, T.y(v.en1), W + 4, T.y(v.en0) - T.y(v.en1)); });
      T.proc(v.en0, v.en1, (u, t) => 0.0045 * Math.sin(TAU * (t * 15 + 0.42 * Math.sin(TAU * u * 3))) * Math.min(t * 12, (1 - t) * 12, 1));
      /* silver over the enamel: swags of laurel hung from bows, a husk drop under each */
      const vt = v.en1 - 0.05 / p.L, drop = 0.19;
      const swagPt = t => [(t - 0.5) * (TAU * 0.66 / 8), -drop * Math.sin(Math.PI * t)];
      T.op({ amp: 0.020, width: 0.014, color: sil, metal: 1, rough: 0.2, coat: 0 }, c => T.place(c, 0.5, vt, k => {
        for (let i = 1; i < 16; i++) { const t = i / 16, q = swagPt(t), q2 = swagPt(t + 0.01), a = Math.atan2(q2[1] - q[1], q2[0] - q[0]), s = 0.6 + 0.6 * Math.sin(Math.PI * t);
          for (const sd of [-1, 1]) { k.save(); k.translate(q[0], q[1]); k.rotate(a + sd * 0.75); O.ellipse(k, 0.016 * s, 0, 0.024 * s, 0.0095 * s); k.restore(); } } }));
      T.op({ amp: 0.026, width: 0.014, color: sil, metal: 1, rough: 0.14, coat: 0 }, c => T.place(c, 0.0, vt, k => {
        for (const s of [-1, 1]) { k.save(); k.scale(s, 1); k.rotate(0.35); O.ellipse(k, 0.035, 0.012, 0.034, 0.016); k.restore(); k.save(); k.scale(s, 1); O.band(k, [0.004, 0], [0.02, -0.04], [0.03, -0.07], [0.022, -0.11], 0.016, 0.006); k.restore(); }
        O.disc(k, 0, 0.004, 0.017);
        for (let i = 0; i < 4; i++) O.ellipse(k, 0, -0.15 - i * 0.042, 0.013 - i * 0.002, 0.02 - i * 0.003); }));
      /* pearl beading either side of the enamel */
      T.op({ amp: 0.017, width: 0.015, color: sil, metal: 1, rough: 0.1 }, c => { for (let i = 0; i < 8; i++) { T.place(c, (i + 0.5) / 8, (v.laurel1 + v.pearlA) / 2 + 0.005, k => O.disc(k, 0, 0, 0.019)); T.place(c, (i + 0.5) / 8, (v.en1 + v.pearlB) / 2 + 0.006, k => O.disc(k, 0, 0, 0.019)); } });
      /* laurel round the foot: overlapping pairs of leaves with a berry between, on a matted ground */
      const vl = (v.laurel0 + v.laurel1) / 2;
      bandFill(T, v.laurel0 + 0.01, v.laurel1 - 0.01, { color: silM, metal: 1, rough: 0.42 });
      T.op({ amp: 0.022, width: 0.018, color: sil, metal: 1, rough: 0.18 }, c => { for (let i = 0; i < 4; i++) T.place(c, (i + 0.5) / 4, vl, k => { for (const s of [-1, 1]) { k.save(); k.rotate(-1.57 + s * 0.42); O.ellipse(k, 0, 0.058, 0.022, 0.058); k.restore(); } O.disc(k, -0.062, 0, 0.013); }); });
      T.op({ amp: -0.006, width: 0.004 }, c => { for (let i = 0; i < 4; i++) T.place(c, (i + 0.5) / 4, vl, k => { k.lineWidth = 0.005; for (const s of [-1, 1]) { k.save(); k.rotate(-1.57 + s * 0.42); k.beginPath(); k.moveTo(0, 0.012); k.lineTo(0, 0.105); k.stroke(); k.restore(); } }); });
      /* the cup: tall water leaves, alternately broad and narrow */
      const cl = (v.cup1 - v.cup0) * p.L;
      bandFill(T, v.cup0, v.cup1, { color: silM, metal: 1, rough: 0.34 });
      T.op({ amp: 0.016, width: 0.03, color: silM, metal: 1, rough: 0.26 }, c => { for (const u of [0.0, 0.5]) T.place(c, u, v.cup0 + 0.004, k => { k.beginPath(); k.moveTo(0, 0); k.bezierCurveTo(0.07, cl * 0.3, 0.05, cl * 0.75, 0, cl * 0.9); k.bezierCurveTo(-0.05, cl * 0.75, -0.07, cl * 0.3, 0, 0); k.fill(); }); });
      T.op({ amp: 0.028, width: 0.04, color: sil, metal: 1, rough: 0.15 }, c => { for (const u of [0.25, 0.75]) T.place(c, u, v.cup0 + 0.004, k => { k.beginPath(); k.moveTo(0, 0); k.bezierCurveTo(0.115, cl * 0.3, 0.085, cl * 0.8, 0, cl * 0.99); k.bezierCurveTo(-0.085, cl * 0.8, -0.115, cl * 0.3, 0, 0); k.fill(); }); });
      T.op({ amp: -0.008, width: 0.005 }, c => { for (const u of [0.25, 0.75]) T.place(c, u, v.cup0 + 0.004, k => { k.lineWidth = 0.006; k.beginPath(); k.moveTo(0, cl * 0.06); k.lineTo(0, cl * 0.9); k.stroke(); }); });
      /* reeded foot and lip */
      T.proc(0.014 / p.L, v.f0, (u, t) => 0.006 * Math.abs(Math.sin(Math.PI * u * 9)) * Math.sin(Math.PI * t));
      T.proc(v.cup1 + 0.004, v.lip, (u, t) => 0.005 * Math.abs(Math.sin(Math.PI * u * 9 + t * 2.4)) * Math.sin(Math.PI * t));
      T.finish();
      const m = new G.MeshB(); G.lathe(m, p, T, { nu: G.quality.nu, nv: G.quality.nv });
      const silver = { patina: [0.02, 0.022, 0.03], patinaAmt: 0.8, wearCol: hex('#ffffff'), wear: 0.3, roughVar: 0.12, coatRough: 0.03 };
      const parts = [{ mesh: m.upload(), tile: T, mat: silver }];
      const pl = new G.Plate({ r: 0.66, y0: 0.44, y1: 0.69, half: 0.52, slope: 0.0, W: G.quality.plateW });
      const style = { shape: 'oval', rim: sil, face: '#f4f4f8', faceMetal: 0.15, ink: '#0c1830', inkMetal: 0, rule: true, font: '"Didot", "Bodoni 72", "Baskerville", serif', weight: 'bold', size: 0.34, upper: true, spacing: 0.08, thick: 0.018, faceRough: 0.42, rimRough: 0.12, ty: 0.52 };
      pl.build(plateDraw(style, month));
      parts.push({ mesh: pl.mesh(), tile: pl, plate: pl, mat: Object.assign({}, silver, { patinaAmt: 0.5, wear: 0.1 }) });
      return { parts, yc, collarY: -0.74, footR: 1.0, height: cy, plate: pl, plateStyle: style };
    },
    env: {
      seed: 8.4, bokehR: 0.014,
      wallLo: [0.008, 0.012, 0.028], wallHi: [0.016, 0.026, 0.06], ceil: [0.012, 0.02, 0.04], floor: [0.006, 0.008, 0.016],
      win: { az: -26 * RAD, el: 50 * RAD, w: 0.22, h: 0.30, lo: [5, 7, 11.5], hi: [6.5, 9, 14.5] },
      soft: { az: 150 * RAD, el: 40 * RAD, r: 0.45, inner: 0.5, col: [1.6, 1.9, 2.6] },
      glows: [{ az: -22 * RAD, el: 30 * RAD, k: 9, col: [0.05, 0.085, 0.2] }, { az: 180 * RAD, el: 6 * RAD, k: 3, col: [0.9, 0.95, 1.1] }, { az: 16 * RAD, el: -2 * RAD, k: 50, col: [0.16, 0.09, 0.04] }],
      lights: lightsFrom(G.rng(31), [
        { n: 26, az: [-11, 11], el: [-5, 11], cols: [[0.75, 0.86, 1.0], [0.9, 0.95, 1.0], [0.6, 0.75, 1.0]], b: 0.5 },
        { n: 16, az: [-36, 36], el: [12, 40], cols: [[0.75, 0.86, 1.0], [1.0, 0.9, 0.75]], b: 1.1 },
        { n: 12, az: [-11, 11], el: [-5, 4], cols: WARM, b: 0.55, bk: 0.75 },
        { n: 10, az: [140, 225], el: [34, 60], cols: [[0.85, 0.92, 1.0]], b: 2.2, r: 0.005 }]),
    },
    keyDir: V3.norm(dirAE(-26 * RAD, 55 * RAD)), keyCol: [1.5, 1.75, 2.2], lightSize: 0.05,
    table: { kind: 2, a: hex('#0a0a12'), b: hex('#1f2233'), rough: 1, spec: 0, dof: 0.9 },
    rim: [0.8, 0.9, 1.1], baseCol: [0.14, 0.15, 0.18], glow: [0.9, 0.95, 1.05],
    inside: { key: [0.98, 1.0, 1.08], amb: [0.58, 0.64, 0.80], emis: 6.5 },
    snow: { mix: [0.10, 0.17], glitter: [0.75, 0.88, 1.0] },
    exposure: 1.05, bloom: 0.09,
  });

  /* ======================= 4. DELFT: blue-and-white porcelain with gilding, daylight on linen ======================= */
  G.designs.push({
    id: 'delft', name: 'Delft', sub: 'Blue-and-white porcelain, gilt rims \u00b7 daylight on linen', scene: 'beach',
    build(month) {
      const yc = 1.92, cy = yc - 0.74;
      const p = new G.Profile();
      p.to(0.78, 0.0).to(0.82, 0.01).to(0.835, 0.05).mark('gfoot').to(0.82, 0.066)
        .cubic([0.84, 0.12], [1.05, 0.22], [1.05, 0.47]).mark('belly')
        .cubic([1.05, 0.72], [0.80, 0.80], [0.745, 0.93]).mark('neck0')
        .to(0.745, 0.94).bead(0.745, 1.0, 0.03).mark('ring').to(0.73, 1.01).mark('neck1')
        .cubic([0.70, 1.06], [0.77, 1.09], [0.775, 1.125]).mark('lip0').to(0.77, 1.14).cubic([0.74, 1.16], [0.69, 1.17], [0.672, cy]).to(0.655, cy + 0.006).finish();
      const v = p.v, T = new G.Tile(p, 6, G.quality.tileH), W = T.W;
      const white = '#f6f3ec', co = '#17367f', coL = '#4468b8', gold = '#f3cd7c';
      T.base({ color: white, metal: 0, rough: 0.3, coat: 1 });
      const blue = (a, fn, col) => T.op({ color: col || co, alpha: a }, fn);
      const vb = v.belly, tw = TAU * 1.05 / 6;
      /* borders: bands, a row of dots, lappets under the neck */
      const va = v.gfoot + 0.07 / p.L, vz = v.neck0 - 0.04 / p.L;
      for (const [vv, px] of [[va, 5], [va + 0.022 / p.L, 2], [vz, 5], [vz - 0.022 / p.L, 2]]) lineAt(T, vv, px * T.H / 1536, { color: co, alpha: 0.92 });
      blue(0.9, c => { for (let i = 0; i < 14; i++) T.place(c, (i + 0.5) / 14, va + 0.05 / p.L, k => O.disc(k, 0, 0, 0.011)); });
      blue(0.85, c => { for (let i = 0; i < 6; i++) T.place(c, (i + 0.5) / 6, vz - 0.03 / p.L, k => { k.beginPath(); k.moveTo(-0.07, 0); k.quadraticCurveTo(-0.07, -0.11, 0, -0.135); k.quadraticCurveTo(0.07, -0.11, 0.07, 0); k.closePath(); k.fill(); }); });
      T.op({ color: white }, c => { for (let i = 0; i < 6; i++) T.place(c, (i + 0.5) / 6, vz - 0.03 / p.L, k => { k.beginPath(); k.moveTo(-0.05, -0.012); k.quadraticCurveTo(-0.05, -0.092, 0, -0.112); k.quadraticCurveTo(0.05, -0.092, 0.05, -0.012); k.closePath(); k.fill(); }); });
      blue(0.8, c => { for (let i = 0; i < 6; i++) T.place(c, (i + 0.5) / 6, vz - 0.03 / p.L, k => { O.disc(k, 0, -0.05, 0.016); for (let j = 0; j < 5; j++) { const a = j / 5 * TAU; O.ellipse(k, Math.sin(a) * 0.024, -0.05 + Math.cos(a) * 0.024, 0.011, 0.006, -a); } }); });
      /* the belly: a peony between scrolling stems, painted wet with a loaded brush */
      const flower = (k, r) => { for (let ring = 0; ring < 2; ring++) { const n = ring ? 6 : 9, rr = ring ? r * 0.52 : r; for (let i = 0; i < n; i++) { const a = i / n * TAU + ring * 0.3; k.save(); k.rotate(a); O.ellipse(k, 0, rr * 0.62, rr * 0.30, rr * 0.42); k.restore(); } } };
      blue(0.55, c => T.place(c, 0.5, vb, k => flower(k, 0.15)), coL);
      blue(0.9, c => T.place(c, 0.5, vb, k => { k.lineWidth = 0.007; for (let ring = 0; ring < 2; ring++) { const n = ring ? 6 : 9, rr = ring ? 0.078 : 0.15; for (let i = 0; i < n; i++) { const a = i / n * TAU + ring * 0.3; k.save(); k.rotate(a); k.beginPath(); k.ellipse(0, rr * 0.62, rr * 0.30, rr * 0.42, 0, 0, TAU); k.stroke(); k.restore(); } } O.disc(k, 0, 0, 0.026); }));
      const stems = k => { for (const s of [-1, 1]) { k.save(); k.scale(s, 1);
        O.band(k, [0.12, -0.06], [0.26, -0.20], [0.40, -0.02], [0.33, 0.10], 0.014, 0.008);
        k.save(); k.translate(0.30, 0.085); O.volute(k, 0.05, 1.3, 0.012, 0.006, 0.4, 1); k.restore();
        O.band(k, [0.10, 0.08], [0.20, 0.24], [0.36, 0.22], [0.44, 0.12], 0.012, 0.006);
        O.band(k, [0.02, -0.16], [0.06, -0.26], [0.2, -0.28], [0.27, -0.2], 0.012, 0.005);
        k.restore(); } };
      blue(0.92, c => T.place(c, 0.5, vb, stems));
      const lf = [[0.20, -0.13, -2.2, 0.10], [0.33, -0.09, -0.6, 0.09], [0.22, 0.17, 0.5, 0.10], [0.36, 0.20, -1.1, 0.085], [0.40, 0.02, -1.9, 0.07], [0.12, -0.22, 2.6, 0.08], [0.24, -0.25, -1.3, 0.075]];
      blue(0.6, c => T.place(c, 0.5, vb, k => { for (const s of [-1, 1]) for (const l of lf) { k.save(); k.scale(s, 1); k.translate(l[0], l[1]); k.rotate(l[2]); O.leaf(k, l[3], l[3] * 0.5, 3, 0.2); k.restore(); } }), coL);
      blue(0.95, c => T.place(c, 0.5, vb, k => { for (const s of [-1, 1]) for (const l of lf) { k.save(); k.scale(s, 1); k.translate(l[0], l[1]); k.rotate(l[2]); O.leafVeins(k, l[3], l[3] * 0.5, 3, 0.005, 0.2); k.restore(); } }));
      /* between the peonies (and behind the plaque at the front): a small snow crystal in a ring */
      blue(0.9, c => T.place(c, 0.0, vb, k => { k.lineWidth = 0.007; k.lineCap = 'round'; for (let i = 0; i < 6; i++) { k.save(); k.rotate(i / 6 * TAU); k.beginPath(); k.moveTo(0, 0); k.lineTo(0, 0.085); k.moveTo(0, 0.045); k.lineTo(0.022, 0.066); k.moveTo(0, 0.045); k.lineTo(-0.022, 0.066); k.stroke(); k.restore(); } k.beginPath(); k.arc(0, 0, 0.115, 0, TAU); k.stroke(); }));
      /* brush texture: a wash is never even */
      T.paint(c => { const r = G.rng(8); c.globalCompositeOperation = 'source-atop'; c.globalAlpha = 0.06; for (let i = 0; i < 500; i++) { c.fillStyle = r() < 0.5 ? '#ffffff' : co; O.ellipse(c, r() * W, T.y(G.mix(va, vz, r())), 6 + r() * 26, 3 + r() * 9, r() * 3); } c.globalAlpha = 1; c.globalCompositeOperation = 'source-over'; });
      /* gilding: foot, ring and lip, with a gilt bead line */
      bandFill(T, 0, v.gfoot + 0.016 / p.L, { color: gold, metal: 1, rough: 0.2, coat: 0 });
      bandFill(T, v.neck0 + 0.004, v.neck1 - 0.004, { color: gold, metal: 1, rough: 0.2, coat: 0 });
      bandFill(T, v.lip0, 1.01, { color: gold, metal: 1, rough: 0.2, coat: 0 });
      T.op({ amp: 0.012, width: 0.012 }, c => { for (let i = 0; i < 12; i++) T.place(c, (i + 0.5) / 12, (v.neck0 + v.ring) / 2 + 0.006, k => O.disc(k, 0, 0, 0.018)); });
      /* the potter's hand: faint throwing rings */
      T.proc(v.gfoot + 0.02, v.neck0, (u, t) => 0.0012 * Math.sin(t * 60 + Math.sin(u * TAU) * 0.6));
      T.finish();
      const m = new G.MeshB(); G.lathe(m, p, T, { nu: G.quality.nu, nv: G.quality.nv });
      const glaze = { patina: hex('#6a5a40'), patinaAmt: 0.25, wearCol: hex('#c9a45c'), wear: 0.25, roughVar: 0.05, coatRough: 0.035 };
      const parts = [{ mesh: m.upload(), tile: T, mat: glaze }];
      /* an oval porcelain plaque, painted with the month, in a gilt frame */
      const pl = new G.Plate({ r: 1.062, y0: 0.345, y1: 0.595, half: 0.33, slope: 0.0, W: G.quality.plateW });
      const style = { shape: 'oval', rim: gold, rimMetal: 1, rimCoat: 0, metal: 0, coat: 1, face: white, ink: co, inkMetal: 0, rule: true, font: '"Snell Roundhand", "Apple Chancery", cursive', weight: 'bold', size: 0.44, thick: 0.02, faceRough: 0.3, rimRough: 0.2, ty: 0.52 };
      pl.build(plateDraw(style, month));
      parts.push({ mesh: pl.mesh(), tile: pl, plate: pl, mat: Object.assign({}, glaze, { patinaAmt: 0.1 }) });
      return { parts, yc, collarY: -0.74, footR: 0.86, height: cy, plate: pl, plateStyle: style };
    },
    env: {
      seed: 3.7, bokehR: 0.018,
      wallLo: [0.42, 0.38, 0.33], wallHi: [0.78, 0.74, 0.68], ceil: [0.8, 0.78, 0.74], floor: [0.30, 0.26, 0.21],
      win: { az: -24 * RAD, el: 50 * RAD, w: 0.30, h: 0.34, lo: [9, 9.5, 10], hi: [12, 13, 15] },
      soft: { az: 160 * RAD, el: 35 * RAD, r: 0.7, inner: 0.4, col: [1.6, 1.55, 1.5] },
      glows: [{ az: -40 * RAD, el: 20 * RAD, k: 3.5, col: [0.9, 0.86, 0.8] }, { az: 30 * RAD, el: 2 * RAD, k: 9, col: [0.10, 0.22, 0.10] }, { az: -8 * RAD, el: 4 * RAD, k: 18, col: [0.28, 0.2, 0.12] }],
      lights: lightsFrom(G.rng(41), [
        { n: 18, az: [-11, 11], el: [-4, 10], cols: [[1.0, 0.9, 0.7], [1.0, 0.95, 0.85]], b: 1.0 },
        { n: 12, az: [-36, 36], el: [12, 38], cols: [[1.0, 0.9, 0.7]], b: 1.6 }]),
    },
    keyDir: V3.norm(dirAE(-22 * RAD, 56 * RAD)), keyCol: [2.6, 2.4, 2.1], lightSize: 0.05,
    table: { kind: 3, a: hex('#cfc6b4'), b: hex('#a99e8a'), rough: 0.95, spec: 0, dof: 0.9 },
    rim: [1.0, 1.0, 1.0], baseCol: [0.5, 0.5, 0.5], glow: [1.0, 1.0, 1.0],
    inside: { key: [1.45, 1.38, 1.28], amb: [0.9, 0.92, 0.96], emis: 3 }, glassRefl: 0.5,
    snow: { mix: [0.12, 0.05], glitter: [1.0, 0.97, 0.9] },
    exposure: 0.82, bloom: 0.06,
  });
})();
