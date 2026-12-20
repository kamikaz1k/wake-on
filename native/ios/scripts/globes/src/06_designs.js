'use strict';
/* The four globes. Each: a base (profile, relief ornament, applied parts, plate), a room, a table,
   the light inside, and its snow. */
(function () {
  const TAU = Math.PI * 2, RAD = Math.PI / 180;
  const hex = c => { const n = parseInt(c.slice(1), 16); return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255].map(v => Math.pow(v, 2.2)); };
  const dirAE = (az, el) => [Math.sin(az) * Math.cos(el), Math.sin(el), -Math.cos(az) * Math.cos(el)];

  /* ---------- ornament vocabulary (drawn in world units, y up, origin at the anchor) ---------- */
  const O = G.orn = {};
  /* an acanthus-like leaf pointing +y: serrated lobes either side of a midrib */
  O.leaf = function (c, len, wid, lobes, curl) {
    lobes = lobes || 4; curl = curl || 0;
    c.beginPath(); c.moveTo(0, 0);
    const side = s => {
      for (let i = 0; i < lobes; i++) {
        const t0 = i / lobes, t1 = (i + 1) / lobes, tm = (t0 + t1) / 2;
        const w = k => wid * 0.5 * Math.sin(Math.PI * Math.pow(k, 0.75)) * (1 - 0.25 * k);
        const x0 = s * w(t0) * 0.55, x1 = s * (w(tm) * 1.25 + wid * 0.04), y1 = len * (tm + 0.06);
        c.quadraticCurveTo(s * w(tm) * 0.9 + curl * tm * len, len * (t0 + 0.02), x1 + curl * tm * len, y1);
        c.quadraticCurveTo(s * w(t1) * 0.75 + curl * t1 * len, len * (t1 + 0.02), (i === lobes - 1 ? 0 : s * w(t1) * 0.5) + curl * t1 * len, len * t1);
      }
    };
    side(1);
    /* back down the other side */
    c.lineTo(curl * len, len);
    for (let i = lobes - 1; i >= 0; i--) {
      const t0 = i / lobes, t1 = (i + 1) / lobes, tm = (t0 + t1) / 2;
      const w = k => wid * 0.5 * Math.sin(Math.PI * Math.pow(k, 0.75)) * (1 - 0.25 * k);
      c.quadraticCurveTo(-w(t1) * 0.75 + curl * t1 * len, len * (t1 + 0.02), -(w(tm) * 1.25 + wid * 0.04) + curl * tm * len, len * (tm + 0.06));
      c.quadraticCurveTo(-w(tm) * 0.9 + curl * tm * len, len * (t0 + 0.02), (i === 0 ? 0 : -w(t0) * 0.5) + curl * t0 * len, len * t0);
    }
    c.closePath(); c.fill();
  };
  O.leafVeins = function (c, len, wid, lobes, lw, curl) {
    lobes = lobes || 4; curl = curl || 0; c.lineWidth = lw; c.lineCap = 'round';
    c.beginPath(); c.moveTo(0, len * 0.04); c.quadraticCurveTo(curl * len * 0.3, len * 0.5, curl * len * 0.9, len * 0.92); c.stroke();
    for (let i = 0; i < lobes; i++) for (const s of [-1, 1]) {
      const t = (i + 0.25) / lobes, tm = (i + 0.5) / lobes, w = wid * 0.5 * Math.sin(Math.PI * Math.pow(tm, 0.75)) * (1 - 0.25 * tm);
      c.beginPath(); c.moveTo(curl * t * len, len * t); c.quadraticCurveTo(s * w * 0.4 + curl * tm * len, len * (t + 0.02), s * w * 0.9 + curl * tm * len, len * (tm + 0.08)); c.stroke();
    }
  };
  /* a volute: a band that spirals in, tapering. Starts at angle a0 with radius r0. dir = +1 anticlockwise. */
  O.volute = function (c, r0, turns, w0, w1, a0, dir) {
    const n = 60, pts = [];
    for (let i = 0; i <= n; i++) { const t = i / n, a = a0 + dir * t * turns * TAU, r = r0 * Math.pow(1 - t, 1.25) + 0.0001; pts.push([Math.cos(a) * r, Math.sin(a) * r, w0 + (w1 - w0) * t]); }
    c.beginPath();
    for (let i = 0; i <= n; i++) { const p = pts[i], q = pts[Math.min(i + 1, n)], pp = pts[Math.max(i - 1, 0)]; const tx = q[0] - pp[0], ty = q[1] - pp[1], l = Math.hypot(tx, ty) || 1; const x = p[0] - ty / l * p[2] / 2, y = p[1] + tx / l * p[2] / 2; if (i === 0) c.moveTo(x, y); else c.lineTo(x, y); }
    for (let i = n; i >= 0; i--) { const p = pts[i], q = pts[Math.min(i + 1, n)], pp = pts[Math.max(i - 1, 0)]; const tx = q[0] - pp[0], ty = q[1] - pp[1], l = Math.hypot(tx, ty) || 1; c.lineTo(p[0] + ty / l * p[2] / 2, p[1] - tx / l * p[2] / 2); }
    c.closePath(); c.fill();
    c.beginPath(); c.arc(0, 0, w1 * 0.9, 0, TAU); c.fill();
  };
  /* a tapered band along a cubic */
  O.band = function (c, p0, c0, c1, p1, w0, w1) {
    const n = 40, pts = [];
    for (let i = 0; i <= n; i++) { const t = i / n, u = 1 - t; pts.push([u * u * u * p0[0] + 3 * u * u * t * c0[0] + 3 * u * t * t * c1[0] + t * t * t * p1[0], u * u * u * p0[1] + 3 * u * u * t * c0[1] + 3 * u * t * t * c1[1] + t * t * t * p1[1], w0 + (w1 - w0) * t]); }
    c.beginPath();
    for (let i = 0; i <= n; i++) { const p = pts[i], q = pts[Math.min(i + 1, n)], pp = pts[Math.max(i - 1, 0)]; const tx = q[0] - pp[0], ty = q[1] - pp[1], l = Math.hypot(tx, ty) || 1; const x = p[0] - ty / l * p[2] / 2, y = p[1] + tx / l * p[2] / 2; if (i === 0) c.moveTo(x, y); else c.lineTo(x, y); }
    for (let i = n; i >= 0; i--) { const p = pts[i], q = pts[Math.min(i + 1, n)], pp = pts[Math.max(i - 1, 0)]; const tx = q[0] - pp[0], ty = q[1] - pp[1], l = Math.hypot(tx, ty) || 1; c.lineTo(p[0] + ty / l * p[2] / 2, p[1] - tx / l * p[2] / 2); }
    c.closePath(); c.fill();
  };
  O.disc = (c, x, y, r) => { c.beginPath(); c.arc(x, y, r, 0, TAU); c.fill(); };
  O.ellipse = (c, x, y, rx, ry, rot) => { c.beginPath(); c.ellipse(x, y, rx, ry, rot || 0, 0, TAU); c.fill(); };
  O.rosette = function (c, r, n, inner) { for (let i = 0; i < n; i++) { const a = i / n * TAU; O.ellipse(c, Math.cos(a) * r * 0.55, Math.sin(a) * r * 0.55, r * 0.48, r * 0.26, a); } if (inner) O.disc(c, 0, 0, r * 0.26); };
  O.shell = function (c, r, n) { for (let i = 0; i < n; i++) { const a = Math.PI * (0.12 + 0.76 * i / (n - 1)); O.ellipse(c, Math.cos(a) * r * 0.5, Math.sin(a) * r * 0.5, r * 0.52, r * 0.13, a); } O.disc(c, 0, 0, r * 0.2); };
  O.rrect = function (c, x, y, w, h, r) { c.beginPath(); c.moveTo(x + r, y); c.arcTo(x + w, y, x + w, y + h, r); c.arcTo(x + w, y + h, x, y + h, r); c.arcTo(x, y + h, x, y, r); c.arcTo(x, y, x + w, y, r); c.closePath(); };

  /* lights for a room */
  function lightsFrom(rnd, groups) {
    const L = [];
    for (const g of groups) for (let i = 0; i < g.n; i++) {
      let az, el;
      if (g.swag) { const t = (i + 0.5) / g.n; az = G.mix(g.az[0], g.az[1], t); el = G.mix(g.el[0], g.el[1], t) - g.swag * Math.sin(Math.PI * ((t * g.loops) % 1)) + (rnd() - 0.5) * 0.02; }
      else { az = G.mix(g.az[0], g.az[1], rnd()); el = G.mix(g.el[0], g.el[1], rnd()); }
      const c = g.cols[Math.floor(rnd() * g.cols.length)], b = g.b * (0.6 + 0.8 * rnd());
      L.push({ az: az * RAD, el: el * RAD, r: g.r || 0.007, col: [c[0] * b, c[1] * b, c[2] * b], bokeh: (g.bk || 1) * (0.75 + 0.5 * rnd()) });
    }
    return L;
  }
  const WARM = [[1.0, 0.72, 0.36], [1.0, 0.62, 0.26], [1.0, 0.82, 0.52]];
  const XMAS = [[1.0, 0.72, 0.36], [1.0, 0.3, 0.22], [0.3, 0.75, 1.0], [0.45, 1.0, 0.5], [1.0, 0.85, 0.5]];

  /* The engraved plate, shared: a shaped plaque with a raised border and the month cut into it. */
  function plateDraw(style, month) {
    return function (T) {
      const W = T.W, H = T.H, u = T.pxu;
      const shape = c => {
        if (style.shape === 'cartouche') {
          c.beginPath(); const m = H * 0.06;
          c.moveTo(W * 0.10, m); c.quadraticCurveTo(W * 0.5, -m * 0.6 + m, W * 0.90, m);
          c.bezierCurveTo(W * 0.97, m, W * 1.0, H * 0.3, W * 0.95, H * 0.5); c.bezierCurveTo(W * 1.0, H * 0.7, W * 0.97, H - m, W * 0.90, H - m);
          c.quadraticCurveTo(W * 0.5, H + m * 0.6 - m, W * 0.10, H - m);
          c.bezierCurveTo(W * 0.03, H - m, 0, H * 0.7, W * 0.05, H * 0.5); c.bezierCurveTo(0, H * 0.3, W * 0.03, m, W * 0.10, m); c.closePath(); c.fill();
        } else if (style.shape === 'oval') { c.beginPath(); c.ellipse(W / 2, H / 2, W * 0.48, H * 0.46, 0, 0, TAU); c.fill(); }
        else { O.rrect(c, W * 0.02, H * 0.06, W * 0.96, H * 0.88, H * (style.corner || 0.12)); c.fill(); }
      };
      const inner = (c, k) => { c.save(); c.translate(W / 2, H / 2); c.scale(k, k * (style.innerY || 1)); c.translate(-W / 2, -H / 2); shape(c); c.restore(); };
      T.op({ amp: style.thick || 0.022, width: 0.016, color: style.rim, metal: style.rimMetal !== undefined ? style.rimMetal : style.metal === undefined ? 1 : style.metal, rough: style.rimRough || 0.25, coat: style.rimCoat !== undefined ? style.rimCoat : style.coat || 0, outline: true }, shape);
      T.op({ amp: -0.008, width: 0.008, color: style.face, metal: style.faceMetal !== undefined ? style.faceMetal : style.metal === undefined ? 1 : style.metal, rough: style.faceRough || 0.32, coat: style.coat || 0 }, c => inner(c, 0.86));
      if (style.studs) T.op({ amp: 0.012, width: 0.01, color: style.rim, metal: 1, rough: 0.2 }, c => { for (const x of [0.075, 0.925]) O.disc(c, W * x, H * 0.5, H * 0.045); });
      /* the month, engraved and darkened */
      const text = c => {
        c.textAlign = 'center'; c.textBaseline = 'middle';
        let size = H * (style.size || 0.5); c.font = (style.weight || '') + ' ' + size + 'px ' + style.font;
        if (style.spacing && c.letterSpacing !== undefined) c.letterSpacing = (size * style.spacing) + 'px';
        const mw = c.measureText(style.upper ? month.toUpperCase() : month).width, lim = W * (style.shape === 'oval' ? (style.upper ? 0.56 : 0.62) : 0.7); if (mw > lim) { size *= lim / mw; c.font = (style.weight || '') + ' ' + size + 'px ' + style.font; }
        if (style.spacing && c.letterSpacing !== undefined) c.letterSpacing = (size * style.spacing) + 'px';
        c.fillText(style.upper ? month.toUpperCase() : month, W / 2 + (style.spacing ? size * style.spacing / 2 : 0), H * (style.ty || 0.52));
      };
      T.op({ amp: -0.006, width: 0.004, profile: 'bevel', color: style.ink, metal: style.inkMetal === undefined ? 0.2 : style.inkMetal, rough: 0.7, coat: style.coat || 0 }, text);
      if (style.rule) T.op({ amp: -0.003, width: 0.003, color: style.ink, metal: 0.3, rough: 0.6 }, c => { c.lineWidth = Math.max(H * 0.012, 1.5); c.save(); c.translate(W / 2, H / 2); c.scale(0.76, 0.76 * (style.innerY || 1)); c.translate(-W / 2, -H / 2);
        if (style.shape === 'oval') { c.beginPath(); c.ellipse(W / 2, H / 2, W * 0.48, H * 0.46, 0, 0, TAU); c.stroke(); } else { O.rrect(c, W * 0.02, H * 0.06, W * 0.96, H * 0.88, H * 0.1); c.stroke(); } c.restore(); });
    };
  }
  G.plateDraw = plateDraw;
  G.dz = { hex, dirAE, lightsFrom, WARM, XMAS, plateDraw, RAD, TAU };

  /* Assemble parts into what the renderer needs. */
  function finish(d, parts, info) {
    return Object.assign({ parts }, info);
  }

  /* ======================= 1. ORMOLU: gilded rococo, candlelight on marble ======================= */
  G.designs.push({
    id: 'ormolu', name: 'Ormolu', sub: 'Gilded rococo \u00b7 candlelight on marble', scene: 'village',
    build(month) {
      const yc = 1.80, cy = yc - 0.74; /* collar grips the ball here */
      const p = new G.Profile();
      p.to(0.98, 0.0).to(1.02, 0.012).bead(1.02, 0.10, 0.04).to(0.985, 0.115).to(0.985, 0.135).mark('ogee0')
        .cubic([1.0, 0.26], [0.80, 0.22], [0.775, 0.40]).mark('ogee1')
        .to(0.775, 0.415).bead(0.775, 0.465, 0.026).mark('pearl').to(0.775, 0.48).mark('frieze0')
        .cubic([0.765, 0.56], [0.765, 0.66], [0.78, 0.76]).mark('frieze1')
        .to(0.80, 0.775).mark('gad0').cubic([0.93, 0.80], [0.90, 0.93], [0.745, 0.965]).mark('gad1')
        .to(0.725, 0.975).to(0.715, 0.995).bead(0.705, 1.045, 0.024).mark('rope').to(0.682, cy).to(0.672, cy + 0.006).to(0.655, cy + 0.006).finish();
      const v = p.v, T = new G.Tile(p, 8, G.quality.tileH), W = T.W;
      const gold = '#ffd98e', matte = '#e9c078', deep = '#d9a85e';
      T.base({ color: gold, metal: 1, rough: 0.2 });
      /* matte punched ground on the ogee and the frieze */
      T.op({ color: deep, metal: 1, rough: 0.52 }, c => { c.fillRect(-2, T.y(v.ogee1), W + 4, T.y(v.ogee0) - T.y(v.ogee1)); c.fillRect(-2, T.y(v.frieze1), W + 4, T.y(v.frieze0) - T.y(v.frieze1)); });
      T.op({ amp: -0.004, width: 0.004 }, c => { const r = G.rng(9); for (let i = 0; i < 900; i++) { const vv = r() < 0.5 ? G.mix(v.ogee0, v.ogee1, r()) : G.mix(v.frieze0, v.frieze1, r()); O.disc(c, r() * W, T.y(vv), 1.6); } });
      /* acanthus leaves climbing the ogee: one large, two half-hidden smaller */
      const vl = v.ogee0 + 0.004, ogL = (v.ogee1 - v.ogee0) * p.L;
      T.op({ amp: 0.020, width: 0.03, color: matte, metal: 1, rough: 0.34 }, c => { for (const u of [0.0, 0.5]) T.place(c, u, vl, k => O.leaf(k, ogL * 0.80, 0.26, 4)); });
      T.op({ amp: 0.036, width: 0.034, color: gold, metal: 1, rough: 0.24 }, c => { for (const u of [0.25, 0.75]) T.place(c, u, vl, k => O.leaf(k, ogL * 0.98, 0.30, 5)); });
      T.op({ amp: -0.011, width: 0.006, color: deep, metal: 1, rough: 0.45 }, c => { for (const u of [0.25, 0.75]) T.place(c, u, vl, k => O.leafVeins(k, ogL * 0.98, 0.30, 5, 0.007)); for (const u of [0.0, 0.5]) T.place(c, u, vl, k => O.leafVeins(k, ogL * 0.80, 0.26, 4, 0.006)); });
      /* tips curl forward */
      T.op({ amp: 0.016, width: 0.016 }, c => { for (const u of [0.25, 0.75]) T.place(c, u, vl, k => O.ellipse(k, 0, ogL * 0.93, 0.032, 0.022)); });
      /* pearls */
      T.op({ amp: 0.020, width: 0.018, color: gold, metal: 1, rough: 0.14 }, c => { for (let i = 0; i < 6; i++) T.place(c, (i + 0.5) / 6, (v.ogee1 + v.frieze0) / 2 + 0.002, k => O.disc(k, 0, 0, 0.021)); });
      /* frieze: paired C-scrolls round a shell, with sprays of leaves */
      const vf = (v.frieze0 + v.frieze1) / 2, fh = (v.frieze1 - v.frieze0) * p.L;
      T.op({ amp: 0.026, width: 0.016, color: gold, metal: 1, rough: 0.18 }, c => {
        T.place(c, 0.5, vf, k => { for (const s of [-1, 1]) { k.save(); k.scale(s, 1);
          O.band(k, [0.035, -fh * 0.30], [0.16, -fh * 0.42], [0.25, -fh * 0.1], [0.20, fh * 0.16], 0.02, 0.034);
          k.save(); k.translate(0.155, fh * 0.17); O.volute(k, 0.062, 1.35, 0.034, 0.014, 0, 1); k.restore();
          k.save(); k.translate(0.048, -fh * 0.25); O.volute(k, 0.045, 1.2, 0.022, 0.011, Math.PI * 1.1, -1); k.restore();
          k.restore(); } });
      });
      T.op({ amp: 0.030, width: 0.014, color: gold, metal: 1, rough: 0.2 }, c => T.place(c, 0.5, vf - fh * 0.02 / p.L, k => { k.translate(0, -fh * 0.06); O.shell(k, 0.10, 7); }));
      T.op({ amp: 0.018, width: 0.014, color: matte, metal: 1, rough: 0.3 }, c => { T.place(c, 0.0, vf, k => { for (const s of [-1, 1]) { k.save(); k.scale(s, 1); k.rotate(-0.9 * 1); k.translate(0, 0.01); O.leaf(k, 0.15, 0.085, 3, 0.25); k.restore(); k.save(); k.scale(s, 1); k.rotate(-2.2); O.leaf(k, 0.11, 0.07, 3, -0.2); k.restore(); } }); });
      T.op({ amp: 0.022, width: 0.014, color: gold, metal: 1, rough: 0.16 }, c => T.place(c, 0.0, vf, k => O.rosette(k, 0.045, 6, true)));
      /* gadrooned shoulder */
      const vg = (v.gad0 + v.gad1) / 2, gl = (v.gad1 - v.gad0) * p.L;
      T.op({ amp: 0.026, width: 0.03, color: gold, metal: 1, rough: 0.15 }, c => { for (let i = 0; i < 4; i++) T.place(c, (i + 0.5) / 4, vg, k => { k.rotate(-0.38); O.ellipse(k, 0, 0, 0.058, gl * 0.50); }); });
      /* rope at the collar */
      T.op({ amp: 0.012, width: 0.01 }, c => { for (let i = 0; i < 10; i++) T.place(c, (i + 0.5) / 10, v.rope - 0.026 / p.L, k => { k.rotate(0.7); O.ellipse(k, 0, 0, 0.012, 0.032); }); });
      /* a fine engraved line on the foot */
      T.op({ amp: -0.005, width: 0.004 }, c => c.fillRect(-2, T.y(0.062 / p.L) - 1.5, W + 4, 3));
      T.finish();
      const m = new G.MeshB(); G.lathe(m, p, T, { nu: G.quality.nu, nv: G.quality.nv });
      const gilt = { patina: [0.085, 0.045, 0.02], patinaAmt: 0.75, wearCol: hex('#b98a4e'), wear: 0.35, roughVar: 0.16 };
      const parts = [{ mesh: m.upload(), tile: T, mat: gilt }];
      /* four scrolled feet */
      const f = new G.MeshB(), from = f.count;
      const A = [0.90, 0.25], B = [1.17, 0.17], C = [1.115, 0.085];
      const path = t => { let r, y;
        if (t < 0.5) { const s = t / 0.5, u = 1 - s; r = u * u * A[0] + 2 * u * s * 1.10 + s * s * B[0]; y = u * u * A[1] + 2 * u * s * 0.30 + s * s * B[1]; }
        else { const s = (t - 0.5) / 0.5, a = 0.15 - s * TAU * 1.2, rad = 0.085 * Math.pow(1 - s, 0.9) + 0.012; r = C[0] + Math.cos(a) * rad * 0.9; y = C[1] + Math.sin(a) * rad; }
        return [0, y, r]; };
      G.sweep(f, path, t => { const k = t < 0.5 ? G.mix(0.048, 0.04, t * 2) : G.mix(0.04, 0.02, (t - 0.5) * 2); const e = Math.min(t / 0.04, (1 - t) / 0.03, 1); return [k * e * 0.62 + 0.002, k * e * 1.5 + 0.002]; }, [1, 0, 0], 70, 14, { ridge: 0.25 });
      G.ball(f, [0, C[1], C[0]], 0.034, 1, 8);
      /* a leaf wrapped over the knee of each scroll */
      G.sweep(f, t => { const u = 1 - t; return [0, u * u * 0.30 + 2 * u * t * 0.34 + t * t * 0.22, u * u * 0.90 + 2 * u * t * 1.06 + t * t * 1.14]; }, t => { const w = Math.sin(Math.PI * Math.pow(t, 0.7)); return [0.014 * w + 0.002, 0.085 * w + 0.002]; }, [1, 0, 0], 24, 12, { ridge: 0.5 });
      f.spin(from, 4, Math.PI / 4);
      parts.push({ mesh: f.upload(), mat: Object.assign({ alb: hex(gold), metal: 1, rough: 0.2 }, gilt, { patinaAmt: 0.5 }) });
      /* plate */
      const pl = new G.Plate({ r: 0.80, y0: 0.485, y1: 0.76, half: 0.45, slope: 0.03, W: G.quality.plateW });
      const style = { shape: 'cartouche', rim: gold, face: '#fbe7b8', ink: '#1c0f06', inkMetal: 0, metal: 0.5, rimMetal: 1, font: '"Snell Roundhand", "Apple Chancery", "Zapfino", cursive', weight: 'bold', size: 0.6, thick: 0.03, faceRough: 0.55, rimRough: 0.16 };
      pl.build(plateDraw(style, month));
      parts.push({ mesh: pl.mesh(), tile: pl, plate: pl, mat: Object.assign({}, gilt, { patinaAmt: 0.55, wear: 0.15 }) });
      return { parts, yc, collarY: -0.74, footR: 1.06, height: cy, plate: pl, plateStyle: style };
    },
    env: {
      seed: 2.3, bokehR: 0.015,
      wallLo: [0.040, 0.018, 0.012], wallHi: [0.10, 0.05, 0.028], ceil: [0.07, 0.05, 0.04], floor: [0.022, 0.018, 0.014],
      win: { az: -88 * RAD, el: 26 * RAD, w: 0.17, h: 0.36, lo: [11, 13, 17], hi: [5, 7, 12] },
      soft: { az: 118 * RAD, el: 34 * RAD, r: 0.55, inner: 0.55, col: [3.4, 2.3, 1.2] },
      glows: [{ az: 14 * RAD, el: 44 * RAD, k: 14, col: [0.5, 0.27, 0.10] }, { az: 66 * RAD, el: -4 * RAD, k: 22, col: [0.9, 0.36, 0.09] }, { az: -4 * RAD, el: 2 * RAD, k: 60, col: [0.10, 0.045, 0.02] }, { az: 178 * RAD, el: 8 * RAD, k: 3.2, col: [1.5, 1.0, 0.55] }],
      lights: lightsFrom(G.rng(11), [
        { n: 26, az: [-9.5, 9.5], el: [-6.0, 9.5], cols: WARM, b: 0.42, bk: 1.0 },
        { n: 16, az: [-34, 40], el: [14, 40], cols: WARM, b: 1.35, bk: 1.0 },
        { n: 14, az: [-30, 34], el: [3, 14], cols: WARM, b: 0.9, bk: 0.7 },
        { n: 9, az: [100, 165], el: [8, 42], cols: WARM, b: 1.0 }, { n: 7, az: [-170, -120], el: [8, 40], cols: WARM, b: 0.9 }, { n: 10, az: [150, 215], el: [38, 62], cols: WARM, b: 2.2, r: 0.005 }]),
    },
    keyDir: V3.norm(dirAE(-84 * RAD, 40 * RAD)), keyCol: [1.05, 1.2, 1.5],
    table: { kind: 0, a: hex('#141c19'), b: hex('#8f7c52'), rough: 0.06, spec: 1.0, dof: 0.9 },
    rim: [0.9, 0.85, 0.8], baseCol: [0.30, 0.19, 0.07], glow: [0.95, 0.95, 1.0],
    inside: { key: [1.02, 0.98, 0.92], amb: [0.62, 0.68, 0.80], emis: 5 },
    snow: { mix: [0.14, 0.10], glitter: [1.0, 0.80, 0.42] },
    exposure: 1.0, bloom: 0.08,
  });
})();
