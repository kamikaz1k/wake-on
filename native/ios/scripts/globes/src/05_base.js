'use strict';
/* Bases: lathe-turned bodies carrying relief ornament, plus swept scrolls, pearls, feet and an
   engraved plate. Ornament is drawn with Canvas 2D into one repeating tile; a distance transform
   turns each drawn shape into rounded relief (a float height map), which both displaces the mesh
   and lights it per pixel. */
(function () {
  const TAU = Math.PI * 2;

  /* ---- exact Euclidean distance transform (Felzenszwalb & Huttenlocher 2012) ---- */
  function edt(inside, w, h) { /* inside: Uint8Array, returns distance (px) to the nearest outside pixel */
    const INF = 1e20, n = Math.max(w, h), f = new Float64Array(n), d = new Float64Array(n), v = new Int32Array(n), z = new Float64Array(n + 1);
    const out = new Float64Array(w * h);
    for (let i = 0; i < w * h; i++) out[i] = inside[i] ? INF : 0;
    const pass = (len) => {
      let k = 0; v[0] = 0; z[0] = -INF; z[1] = INF;
      for (let q = 1; q < len; q++) {
        let s = ((f[q] + q * q) - (f[v[k]] + v[k] * v[k])) / (2 * q - 2 * v[k]);
        while (s <= z[k]) { k--; s = ((f[q] + q * q) - (f[v[k]] + v[k] * v[k])) / (2 * q - 2 * v[k]); }
        k++; v[k] = q; z[k] = s; z[k + 1] = INF;
      }
      k = 0;
      for (let q = 0; q < len; q++) { while (z[k + 1] < q) k++; d[q] = (q - v[k]) * (q - v[k]) + f[v[k]]; }
    };
    for (let x = 0; x < w; x++) { for (let y = 0; y < h; y++) f[y] = out[y * w + x]; pass(h); for (let y = 0; y < h; y++) out[y * w + x] = d[y]; }
    for (let y = 0; y < h; y++) { for (let x = 0; x < w; x++) f[x] = out[y * w + x]; pass(w); for (let x = 0; x < w; x++) out[y * w + x] = d[x]; }
    const r = new Float32Array(w * h);
    for (let i = 0; i < w * h; i++) r[i] = Math.sqrt(out[i]);
    return r;
  }
  function boxBlur(a, w, h, r, wrapX) {
    const t = new Float32Array(w * h), o = new Float32Array(w * h), k = 1 / (2 * r + 1);
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      let s = 0; for (let i = -r; i <= r; i++) { let xx = x + i; if (wrapX) xx = (xx % w + w) % w; else xx = Math.max(0, Math.min(w - 1, xx)); s += a[y * w + xx]; }
      t[y * w + x] = s * k;
    }
    for (let x = 0; x < w; x++) for (let y = 0; y < h; y++) {
      let s = 0; for (let i = -r; i <= r; i++) { const yy = Math.max(0, Math.min(h - 1, y + i)); s += t[yy * w + x]; }
      o[y * w + x] = s * k;
    }
    return o;
  }
  /* faster separable box blur with running sums */
  function blur(a, w, h, r, wrapX, passes) {
    let cur = a;
    for (let p = 0; p < (passes || 2); p++) {
      const t = new Float32Array(w * h), o = new Float32Array(w * h), k = 1 / (2 * r + 1);
      for (let y = 0; y < h; y++) {
        let s = 0; const row = y * w;
        const at = x => cur[row + (wrapX ? (x % w + w) % w : Math.max(0, Math.min(w - 1, x)))];
        for (let i = -r; i <= r; i++) s += at(i);
        for (let x = 0; x < w; x++) { t[row + x] = s * k; s += at(x + r + 1) - at(x - r); }
      }
      for (let x = 0; x < w; x++) {
        let s = 0; const at = y => t[Math.max(0, Math.min(h - 1, y)) * w + x];
        for (let i = -r; i <= r; i++) s += at(i);
        for (let y = 0; y < h; y++) { o[y * w + x] = s * k; s += at(y + r + 1) - at(y - r); }
      }
      cur = o;
    }
    return cur;
  }
  G._edt = edt; G._blur = blur;

  /* ---- profile: a polyline in (r, y), bottom to top, built from lines and arcs ---- */
  G.Profile = class {
    constructor() { this.p = []; this.marks = {}; }
    to(r, y) { this.p.push([r, y]); return this; }
    /* quarter/half round etc.: arc around (cr, cy) radius rad from angle a0 to a1 (radians, 0 = +r, 90deg = +y) */
    arc(cr, cy, rad, a0, a1, n) { n = n || 14; for (let i = (this.p.length ? 1 : 0); i <= n; i++) { const a = a0 + (a1 - a0) * i / n; this.p.push([cr + Math.cos(a) * rad, cy + Math.sin(a) * rad]); } return this; }
    /* torus moulding bulging out between the current point and (r1, y1) */
    bead(r1, y1, bulge) { const [r0, y0] = this.p[this.p.length - 1]; const n = 12; for (let i = 1; i <= n; i++) { const t = i / n; this.p.push([r0 + (r1 - r0) * t + Math.sin(t * Math.PI) * bulge, y0 + (y1 - y0) * t]); } return this; }
    /* smooth S or cove between current point and (r1,y1): ease in r */
    ease(r1, y1, pw, n) { const [r0, y0] = this.p[this.p.length - 1]; n = n || 16; for (let i = 1; i <= n; i++) { const t = i / n; const e = pw > 0 ? Math.pow(t, pw) : 1 - Math.pow(1 - t, -pw); this.p.push([r0 + (r1 - r0) * e, y0 + (y1 - y0) * t]); } return this; }
    cubic(c0, c1, p1, n) { const p0 = this.p[this.p.length - 1]; n = n || 20; for (let i = 1; i <= n; i++) { const t = i / n, u = 1 - t; this.p.push([u * u * u * p0[0] + 3 * u * u * t * c0[0] + 3 * u * t * t * c1[0] + t * t * t * p1[0], u * u * u * p0[1] + 3 * u * u * t * c0[1] + 3 * u * t * t * c1[1] + t * t * t * p1[1]]); } return this; }
    mark(name) { this.marks[name] = this.p.length - 1; return this; }
    /* arclength table; marks become v in 0..1 */
    finish() {
      const p = this.p, s = [0];
      for (let i = 1; i < p.length; i++) s.push(s[i - 1] + Math.hypot(p[i][0] - p[i - 1][0], p[i][1] - p[i - 1][1]));
      this.s = s; this.L = s[s.length - 1]; this.v = {};
      for (const k in this.marks) this.v[k] = s[this.marks[k]] / this.L;
      return this;
    }
    at(v) { /* -> [r, y] */
      const s = this.s, p = this.p, t = G.clamp(v, 0, 1) * this.L; let lo = 0, hi = s.length - 1;
      while (hi - lo > 1) { const m = (lo + hi) >> 1; if (s[m] <= t) lo = m; else hi = m; }
      const f = (t - s[lo]) / Math.max(s[hi] - s[lo], 1e-9);
      return [p[lo][0] + (p[hi][0] - p[lo][0]) * f, p[lo][1] + (p[hi][1] - p[lo][1]) * f];
    }
    normal(v) { const e = 0.006, a = this.at(v - e), b = this.at(v + e), tx = b[0] - a[0], ty = b[1] - a[1], l = Math.hypot(tx, ty) || 1; return [ty / l, -tx / l]; }
  };

  /* ---- the ornament tile ---- */
  G.Tile = class {
    constructor(prof, rep, TH) {
      this.prof = prof; this.rep = rep;
      let rm = 0; for (let i = 0; i <= 40; i++) rm += prof.at(i / 40)[0]; rm /= 41;
      this.H = TH; this.W = Math.max(64, Math.round(TH * (TAU * rm / rep) / prof.L / 16) * 16);
      this.pad = 64;
      this.h = new Float32Array(this.W * this.H);
      this.alb = G.mkCanvas(this.W, this.H); this.mr = G.mkCanvas(this.W, this.H);
      this.ca = this.alb.getContext('2d'); this.cm = this.mr.getContext('2d');
      this.mask = G.mkCanvas(this.W + 2 * this.pad, this.H); this.cx = this.mask.getContext('2d', { willReadFrequently: true });
    }
    /* canvas y of profile position v (v = 0 is the bottom of the base) */
    y(v) { return (1 - v) * this.H; }
    /* pixels per world unit: vertical is constant, horizontal depends on the radius at v */
    get py() { return this.H / this.prof.L; }
    px(v) { return this.W * this.rep / (TAU * Math.max(this.prof.at(v)[0], 0.05)); }
    base(o) { this.ca.fillStyle = o.color; this.ca.fillRect(0, 0, this.W, this.H); this.cm.fillStyle = mrStyle(o); this.cm.fillRect(0, 0, this.W, this.H); }
    /* Run fn(ctx) three times shifted by a tile so shapes wrap around the seam. ctx is in tile pixels. */
    _wrapped(ctx, off, fn) { for (const k of [-1, 0, 1]) { ctx.save(); ctx.translate(off + k * this.W, 0); fn(ctx); ctx.restore(); } }
    /* Place a drawing at tile position (u 0..1, v 0..1) in world units (y up), undistorted there. */
    place(ctx, u, v, fn, sc) { ctx.save(); ctx.translate(u * this.W, this.y(v)); ctx.scale(this.px(v) * (sc || 1), -this.py * (sc || 1)); fn(ctx); ctx.restore(); }
    /* o: amp (world units; negative engraves), width (world units over which the relief rises),
       profile, color, metal, rough, coat. fn draws with ctx.fill()/ctx.stroke() only. */
    op(o, fn) {
      if (o.amp) {
        const c = this.cx, MW = this.W + 2 * this.pad;
        c.setTransform(1, 0, 0, 1, 0, 0); c.clearRect(0, 0, MW, this.H); c.fillStyle = '#fff'; c.strokeStyle = '#fff';
        this._wrapped(c, this.pad, fn);
        const d = c.getImageData(0, 0, MW, this.H).data, ins = new Uint8Array(MW * this.H);
        for (let i = 0; i < MW * this.H; i++) ins[i] = d[i * 4 + 3] > 127 ? 1 : 0;
        const dist = edt(ins, MW, this.H), wpx = Math.max(o.width * this.py, 1), prof = o.profile || 'round';
        for (let y = 0; y < this.H; y++) for (let x = 0; x < this.W; x++) {
          const dd = dist[y * MW + x + this.pad]; if (dd <= 0) continue;
          const t = Math.min((dd - 0.5) / wpx, 1);
          let e;
          if (prof === 'round') e = Math.sqrt(Math.max(1 - (1 - t) * (1 - t), 0));
          else if (prof === 'smooth') e = t * t * (3 - 2 * t);
          else if (prof === 'bevel') e = t;
          else if (prof === 'ogee') e = 0.5 - 0.5 * Math.cos(Math.PI * t);
          else e = Math.min((dd - 0.5) / 1.5, 1);
          this.h[y * this.W + x] += o.amp * e;
        }
      }
      if (o.color) { this.ca.fillStyle = this.ca.strokeStyle = o.color; this.ca.globalAlpha = o.alpha === undefined ? 1 : o.alpha; this._wrapped(this.ca, 0, fn); this.ca.globalAlpha = 1; }
      if (o.metal !== undefined || o.rough !== undefined) { this.cm.fillStyle = this.cm.strokeStyle = mrStyle(o); this._wrapped(this.cm, 0, fn); }
    }
    /* procedural relief between v0 and v1: fn(u 0..1 across the tile, t 0..1 up the band) -> height in world units */
    proc(v0, v1, fn) {
      const ya = Math.round(this.y(v1)), yb = Math.round(this.y(v0));
      for (let y = Math.max(ya, 0); y < Math.min(yb, this.H); y++) { const t = 1 - (y - ya) / Math.max(yb - ya, 1); for (let x = 0; x < this.W; x++) this.h[y * this.W + x] += fn((x + 0.5) / this.W, t); }
    }
    /* free painting on the colour map (ctx in tile pixels), wrapped */
    paint(fn) { this._wrapped(this.ca, 0, fn); }
    /* Finish: smooth, find cavities, upload. */
    finish() {
      const gl = G.gl, W = this.W, H = this.H;
      this.h = blur(this.h, W, H, 1, true, 1);
      const wide = blur(this.h, W, H, Math.max(3, Math.round(H / 150)), true, 2), fine = blur(this.h, W, H, 2, true, 1);
      let mx = 1e-6; for (let i = 0; i < W * H; i++) mx = Math.max(mx, Math.abs(this.h[i]));
      this.hmax = mx;
      const data = new Float32Array(W * H * 2);
      for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
        const i = y * W + x, o = ((H - 1 - y) * W + x) * 2; /* row 0 = v 0 */
        data[o] = this.h[i];
        data[o + 1] = G.clamp(((wide[i] - this.h[i]) * 0.7 + (fine[i] - this.h[i]) * 1.6) / mx * 2.2, -1, 1);
      }
      this.ht = G.tex({ w: W, h: H, internal: gl.RG16F, format: gl.RG, type: gl.FLOAT, data, wrapS: gl.REPEAT, min: gl.LINEAR_MIPMAP_LINEAR });
      gl.bindTexture(gl.TEXTURE_2D, this.ht.tex); gl.generateMipmap(gl.TEXTURE_2D);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 1);
      this.albT = G.canvasTex(this.alb, { wrapS: gl.REPEAT }); this.mrT = G.canvasTex(this.mr, { wrapS: gl.REPEAT });
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 0);
      return this;
    }
    /* height (world units) at tile u (any real), v 0..1 */
    sample(u, v) {
      const W = this.W, H = this.H; let fx = (u - Math.floor(u)) * W - 0.5, fy = (1 - v) * H - 0.5;
      const x0 = Math.floor(fx), y0 = G.clamp(Math.floor(fy), 0, H - 1), tx = fx - x0, ty = G.clamp(fy - y0, 0, 1);
      const xa = (x0 % W + W) % W, xb = (xa + 1) % W, yb = Math.min(y0 + 1, H - 1);
      const h = this.h; return (h[y0 * W + xa] * (1 - tx) + h[y0 * W + xb] * tx) * (1 - ty) + (h[yb * W + xa] * (1 - tx) + h[yb * W + xb] * tx) * ty;
    }
  };
  function mrStyle(o) { const b = v => Math.round(G.clamp(v === undefined ? 0 : v, 0, 1) * 255); return 'rgb(' + b(o.metal) + ',' + b(o.rough === undefined ? 0.5 : o.rough) + ',' + b(o.coat) + ')'; }

  /* ---- meshes: 13 floats per vertex: pos3 nrm3 uv2 tan3 aux2 ---- */
  G.MeshB = class {
    constructor() { this.v = []; this.i = []; }
    get count() { return this.v.length / 13; }
    vert(p, n, uv, t, aux) { this.v.push(p[0], p[1], p[2], n[0], n[1], n[2], uv[0], uv[1], t[0], t[1], t[2], aux[0], aux[1]); }
    grid(nu, nv, fn, flip) {
      const base = this.count;
      for (let j = 0; j <= nv; j++) for (let i = 0; i <= nu; i++) { const q = fn(i / nu, j / nv, i, j); this.vert(q.p, q.n, q.uv, q.t, q.aux || [0, 0]); }
      for (let j = 0; j < nv; j++) for (let i = 0; i < nu; i++) {
        const a = base + j * (nu + 1) + i, b = a + 1, c = a + nu + 1, d = c + 1;
        if (flip) this.i.push(a, c, b, b, c, d); else this.i.push(a, b, c, b, d, c);
      }
    }
    /* copies of everything added since vertex index `from`, turned about the y axis */
    spin(from, n, phase) {
      const v0 = from * 13, src = this.v.slice(v0), si = this.i.filter(k => k >= from), cnt = src.length / 13;
      const keepI = this.i.filter(k => k < from); this.v.length = v0; this.i = keepI;
      for (let k = 0; k < n; k++) {
        const a = (phase || 0) + k * TAU / n, c = Math.cos(a), s = Math.sin(a), b = this.count;
        for (let q = 0; q < cnt; q++) {
          const o = q * 13, r = (x, z) => [x * c + z * s, -x * s + z * c];
          const p = r(src[o], src[o + 2]), nn = r(src[o + 3], src[o + 5]), tt = r(src[o + 8], src[o + 10]);
          this.v.push(p[0], src[o + 1], p[1], nn[0], src[o + 4], nn[1], src[o + 6], src[o + 7], tt[0], src[o + 9], tt[1], src[o + 11], src[o + 12]);
        }
        for (const id of si) this.i.push(id - from + b);
      }
    }
    upload() {
      const gl = G.gl, vao = gl.createVertexArray(); gl.bindVertexArray(vao);
      const vb = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, vb); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(this.v), gl.STATIC_DRAW);
      const st = 13 * 4; [[0, 3, 0], [1, 3, 12], [2, 2, 24], [3, 3, 32], [4, 2, 44]].forEach(a => { gl.enableVertexAttribArray(a[0]); gl.vertexAttribPointer(a[0], a[1], gl.FLOAT, false, st, a[2]); });
      const ib = gl.createBuffer(); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint32Array(this.i), gl.STATIC_DRAW);
      gl.bindVertexArray(null);
      return { vao, n: this.i.length, tris: this.i.length / 3 };
    }
  };

  /* Lathe body, displaced by a tile. Front (+z) is u = 0. */
  G.lathe = function (m, prof, tile, o) {
    const nu = o.nu, nv = o.nv, rep = tile ? tile.rep : 1;
    m.grid(nu, nv, (u, v) => {
      const pr = prof.at(v), n2 = prof.normal(v), a = u * TAU, sn = Math.sin(a), cs = Math.cos(a);
      const h = tile ? tile.sample(u * rep, v) : 0;
      const r = pr[0] + n2[0] * h, y = pr[1] + n2[1] * h;
      return { p: [r * sn, y, r * cs], n: [n2[0] * sn, n2[1], n2[0] * cs], uv: [u * rep, v], t: [cs, 0, -sn], aux: [pr[0], v] };
    });
  };
  /* A tube along path(t) -> [x,y,z]; rad(t) -> [a, b] half-widths (b along `side`, a perpendicular). */
  G.sweep = function (m, path, rad, side, nt, nc, o) {
    o = o || {};
    m.grid(nc, nt, (u, t) => {
      const e = 1e-3, p = path(t), q0 = path(Math.max(t - e, 0)), q1 = path(Math.min(t + e, 1));
      const tg = V3.norm(V3.sub(q1, q0)), sd = V3.norm(V3.sub(side, V3.scale(tg, V3.dot(side, tg)))), up = V3.cross(tg, sd);
      const rr = rad(t), a = u * TAU, ca = Math.cos(a), sa = Math.sin(a);
      /* a ridged section reads as carved, not as a pipe */
      const k = o.ridge ? 1 + o.ridge * Math.pow(Math.abs(ca), 6) : 1;
      const off = V3.add(V3.scale(up, ca * rr[0] * k), V3.scale(sd, sa * rr[1]));
      const n = V3.norm(V3.add(V3.scale(up, ca / Math.max(rr[0], 1e-4)), V3.scale(sd, sa / Math.max(rr[1], 1e-4))));
      return { p: V3.add(p, off), n, uv: [u, t], t: tg, aux: [0, t] };
    }, true);
  };
  G.ball = function (m, c, r, sy, n) {
    n = n || 10; sy = sy || 1;
    m.grid(n * 2, n, (u, v) => {
      const a = u * TAU, b = (v - 0.5) * Math.PI, cb = Math.cos(b), d = [cb * Math.sin(a), Math.sin(b), cb * Math.cos(a)];
      return { p: [c[0] + d[0] * r, c[1] + d[1] * r * sy, c[2] + d[2] * r], n: V3.norm([d[0], d[1] / sy, d[2]]), uv: [u, v], t: [Math.cos(a), 0, -Math.sin(a)], aux: [0, v] };
    });
  };

  /* ---- the engraved plate: a patch on the body's plate band, with its own maps ---- */
  G.Plate = class {
    constructor(o) { /* o: r (radius of the band), y0, y1, half (half-angle), slope (dr/dy of the band), W */
      Object.assign(this, o);
      const arc = 2 * o.half * o.r, hh = o.y1 - o.y0; this.W = o.W || 640; this.H = Math.round(this.W * hh / arc);
      this.tile = { W: this.W, H: this.H, h: null };
      this.pxu = this.W / arc; /* pixels per world unit */
    }
    /* draw(ctxHelper) builds maps; called again when the month changes */
    build(drawFn) {
      const gl = G.gl, W = this.W, H = this.H, self = this;
      const alb = G.mkCanvas(W, H), mr = G.mkCanvas(W, H), mask = G.mkCanvas(W, H), al = G.mkCanvas(W, H);
      const ca = alb.getContext('2d'), cm = mr.getContext('2d'), cx = mask.getContext('2d', { willReadFrequently: true }), cal = al.getContext('2d', { willReadFrequently: true });
      const h = new Float32Array(W * H);
      const T = {
        W, H, pxu: this.pxu, ca,
        op(o, fn) {
          if (o.amp) {
            cx.setTransform(1, 0, 0, 1, 0, 0); cx.clearRect(0, 0, W, H); cx.fillStyle = cx.strokeStyle = '#fff'; fn(cx);
            const d = cx.getImageData(0, 0, W, H).data, ins = new Uint8Array(W * H);
            for (let i = 0; i < W * H; i++) ins[i] = d[i * 4 + 3] > 127 ? 1 : 0;
            /* a 1px outside border so shapes touching the edge still get distance */
            const dist = edt(ins, W, H), wpx = Math.max(o.width * self.pxu, 1);
            for (let i = 0; i < W * H; i++) { const dd = dist[i]; if (dd <= 0) continue; const t = Math.min((dd - 0.5) / wpx, 1);
              const e = o.profile === 'bevel' ? t : o.profile === 'flat' ? Math.min((dd - 0.5) / 1.5, 1) : Math.sqrt(Math.max(1 - (1 - t) * (1 - t), 0)); h[i] += o.amp * e; }
          }
          if (o.color) { ca.fillStyle = ca.strokeStyle = o.color; fn(ca); }
          if (o.metal !== undefined || o.rough !== undefined) { cm.fillStyle = cm.strokeStyle = mrStyle(o); fn(cm); }
          if (o.outline) { cal.fillStyle = '#fff'; fn(cal); }
        },
      };
      drawFn(T);
      const hb = blur(h, W, H, 1, false, 1), wide = blur(hb, W, H, 4, false, 2);
      let mx = 1e-6; for (let i = 0; i < W * H; i++) mx = Math.max(mx, Math.abs(hb[i]));
      const data = new Float32Array(W * H * 2);
      for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) { const i = y * W + x, o = ((H - 1 - y) * W + x) * 2; data[o] = hb[i]; data[o + 1] = G.clamp((wide[i] - hb[i]) / mx * 2.5, -1, 1); }
      /* alpha of the outline goes into the albedo's alpha */
      const ad = cal.getImageData(0, 0, W, H).data, id = ca.getImageData(0, 0, W, H);
      for (let i = 0; i < W * H; i++) id.data[i * 4 + 3] = ad[i * 4 + 3];
      ca.putImageData(id, 0, 0);
      this.h = hb;
      if (this.ht) { gl.deleteTexture(this.ht.tex); gl.deleteTexture(this.albT.tex); gl.deleteTexture(this.mrT.tex); }
      this.ht = G.tex({ w: W, h: H, internal: gl.RG16F, format: gl.RG, type: gl.FLOAT, data, min: gl.LINEAR_MIPMAP_LINEAR });
      gl.bindTexture(gl.TEXTURE_2D, this.ht.tex); gl.generateMipmap(gl.TEXTURE_2D);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 1);
      this.albT = G.canvasTex(alb); this.mrT = G.canvasTex(mr);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 0);
    }
    mesh() {
      const m = new G.MeshB(), o = this, W = this.W, H = this.H, h = this.h;
      const samp = (u, v) => { const x = G.clamp(Math.round(u * W - 0.5), 0, W - 1), y = G.clamp(Math.round((1 - v) * H - 0.5), 0, H - 1); return h[y * W + x]; };
      m.grid(160, 64, (u, v) => {
        const a = (u - 0.5) * 2 * o.half, y = o.y0 + (o.y1 - o.y0) * v, r0 = o.r + (o.slope || 0) * (y - (o.y0 + o.y1) / 2);
        const r = r0 + 0.0015 + samp(u, v), sn = Math.sin(a), cs = Math.cos(a);
        return { p: [r * sn, y, r * cs], n: V3.norm([sn, -(o.slope || 0), cs]), uv: [u, v], t: [cs, 0, -sn], aux: [o.r, v] };
      });
      return m.upload();
    }
  };

  /* ---- shaders ---- */
  G.initBase = function () {
    const H = G.glsl;
    const vs = H.head + `
      layout(location=0) in vec3 aPos; layout(location=1) in vec3 aNrm; layout(location=2) in vec2 aUv; layout(location=3) in vec3 aTan; layout(location=4) in vec2 aAux;
      uniform mat4 uVP, uM; uniform float uMirror;
      out vec3 vPos, vNrm, vTan, vObj; out vec2 vUv, vAux;
      void main(){ vec4 w = uM*vec4(aPos,1.); if(uMirror > 0.5) w.y = -w.y; vPos = w.xyz; vObj = aPos;
        vNrm = mat3(uM)*aNrm; vTan = mat3(uM)*aTan; if(uMirror > 0.5){ vNrm.y = -vNrm.y; vTan.y = -vTan.y; }
        vUv = aUv; vAux = aAux; gl_Position = uVP*w; }`;
    const fs = H.head + H.noise + H.env + H.table + `
      in vec3 vPos, vNrm, vTan, vObj; in vec2 vUv, vAux; out vec4 o;
      uniform sampler2D uHt, uAlbT, uMrT;
      uniform float uUseTex, uHScale, uRep, uLp, uIsPlate, uMirror;
      uniform vec2 uTexel;
      uniform vec3 uAlb, uPatina, uWearCol, uCamW, uGlobeC, uGlowCol, uTableLight;
      uniform float uMetal, uRough, uCoat, uCoatRough, uPatinaAmt, uWear, uAniso, uRoughVar, uGrain;
      vec3 reflEnv(vec3 P, vec3 R, float rough){
        vec3 c = envRough(R, rough);
        if(R.y < -0.02){ float t = -P.y/R.y; vec2 hp = P.xz + R.xz*t; float rr, bb; vec3 ta = tableAlbedo(hp, 0.7, rr, bb);
          float sh = 1. - 0.55*smoothstep(1.6, 0.5, length(hp));
          c = mix(c, ta*uTableLight*sh + c*0.06, smoothstep(-0.02, -0.2, R.y)); }
        vec3 oc = P - uGlobeC; float b = dot(oc,R), d2 = dot(oc,oc) - b*b;
        if(b < 0. && d2 < 1.){ float k = smoothstep(1., 0.7, sqrt(d2)); c = mix(c, uGlowCol*(0.55+0.45*rough) + c*0.12, k*0.92); }
        return c;
      }
      void main(){
        /* the mirrored pass draws the reflection in the table: shade the real point as the mirrored eye sees it */
        vec3 P = vPos, Nw = vNrm, Tw = vTan, cam = uCamW;
        if(uMirror > 0.5){ P.y = -P.y; Nw.y = -Nw.y; Tw.y = -Tw.y; cam.y = -cam.y; }
        vec3 Ng = normalize(Nw); vec3 T = normalize(Tw - Ng*dot(Ng,Tw)); vec3 B = cross(Ng,T);
        vec3 N = Ng; float cav = 0., hgt = 0.;
        vec3 alb = uAlb; float metal = uMetal, rough = uRough, coat = uCoat;
        if(uUseTex > 0.5){
          vec4 h0 = texture(uHt, vUv);
          float hl = texture(uHt, vUv-vec2(uTexel.x,0.)).r, hr = texture(uHt, vUv+vec2(uTexel.x,0.)).r;
          float hd = texture(uHt, vUv-vec2(0.,uTexel.y)).r, hu = texture(uHt, vUv+vec2(0.,uTexel.y)).r;
          float wt = uIsPlate > 0.5 ? uRep : 6.2831853*max(vAux.x,0.05)/uRep;
          float su = uHScale*(hr-hl)/(2.*uTexel.x)/wt, sv = uHScale*(hu-hd)/(2.*uTexel.y)/uLp;
          N = normalize(Ng - T*su - B*sv);
          cav = h0.g; hgt = h0.r;
          vec4 a = texture(uAlbT, vUv); if(uIsPlate > 0.5 && a.a < 0.5) discard;
          alb = pow(a.rgb, vec3(2.2)); vec3 m = texture(uMrT, vUv).rgb; metal = m.r; rough = m.g; coat = m.b;
        }
        /* material variation: blotchy tarnish, fine scratches, dirt in the recesses, wear on the high points */
        float n1 = fbm3(vObj*7.), n2 = fbm3(vObj*38.+3.), n3 = vnoise3(vObj*vec3(260.,40.,260.));
        float recess = sat(cav*1.6);
        float pat = sat(recess*uPatinaAmt + (n1-0.52)*uPatinaAmt*0.9 + (vAux.y < 0.02 ? 0.3 : 0.));
        pat *= (1.-coat);
        alb = mix(alb, uPatina, pat*0.85); rough = mix(rough, 0.85, pat*0.7); metal = mix(metal, metal*0.55, pat);
        float wear = sat((-cav)*2.2 + (n2-0.5)*1.2 - 0.25)*uWear*(1.-coat);
        alb = mix(alb, uWearCol, wear); rough = mix(rough, max(rough-0.12, 0.08), wear);
        rough = clamp(rough + (n2-0.5)*uRoughVar + (n3-0.5)*uRoughVar*0.6, 0.04, 1.);
        if(uGrain > 0.){ /* wood: growth rings wandering over a turned surface, and fine pores along them */
          float ring = sin(vObj.y*46. + fbm3(vObj*vec3(2.2,1.2,2.2))*16. + length(vObj.xz)*20.);
          float pores = vnoise3(vObj*vec3(40.,330.,40.));
          float wood = (1.-metal)*uGrain;
          alb *= 1. + wood*(0.30*ring*(0.4+0.6*n1) + 0.5*(pores-0.5)); rough += wood*0.12*(pores-0.5); }
        /* occlusion: recesses, the table below, the glass ball above */
        float py = P.y, ny = N.y;
        float ao = 1. - 0.7*recess;
        ao *= mix(1., sat(0.3 + py*2.6), sat(0.55 - ny));
        vec3 toC = uGlobeC - P; float dC = length(toC); ao *= 1. - 0.75*sat(dot(Ng, toC/dC))*sat(1.0/(dC*dC))*step(0., dot(Ng,toC));
        vec3 V = normalize(cam - P); float nv = max(dot(N,V), 0.02);
        vec3 R = reflect(-V, N);
        vec3 F0 = mix(vec3(0.04), alb, metal);
        vec4 r4 = rough*vec4(-1.,-0.0275,-0.572,0.022) + vec4(1.,0.0425,1.04,-0.04);
        float a004 = min(r4.x*r4.x, exp2(-9.28*nv))*r4.x + r4.y; vec2 AB = vec2(-1.04,1.04)*a004 + r4.zw;
        vec3 spec;
        if(uAniso > 0.01){ /* turned or brushed metal: the highlight smears across the grooves */
          spec = vec3(0.); for(int i=-2;i<=2;i++){ vec3 Ni = normalize(N + B*(float(i)*0.11*uAniso)); spec += reflEnv(P, reflect(-V,Ni), rough); } spec *= 0.2;
        } else spec = reflEnv(P, R, rough);
        float so = sat(pow(nv + ao, exp2(-16.*rough - 1.)) - 1. + ao);
        vec3 col = spec*(F0*AB.x + AB.y)*so;
        vec3 irr = envRough(N, 1.0)*1.15;
        col += alb*(1.-metal)*irr*ao;
        /* multiple bounces inside gilded recesses look warmer and richer than one */
        col += alb*alb*metal*irr*recess*0.35;
        if(coat > 0.01){ /* glaze, enamel or lacquer: a smooth clear layer over everything, lit by the true surface */
          vec3 Rc = reflect(-V, Ng); float nvc = max(dot(Ng,V), 0.02); float Fc = 0.04 + 0.96*pow(1.-nvc, 5.);
          col = col*(1.-Fc*coat) + reflEnv(P, Rc, uCoatRough)*Fc*coat*mix(1., ao, 0.5);
        }
        o = vec4(col, 1.);
      }`;
    G.baseP = G.program(vs, fs, 'base');
    G.depthP = G.program(H.head + `layout(location=0) in vec3 aPos; uniform mat4 uVP, uM; void main(){ gl_Position = uVP*uM*vec4(aPos,1.); }`,
      H.head + `out vec4 o; void main(){ o = vec4(gl_FragCoord.z, 0., 0., 1.); }`, 'depth');
  };

  /* Draw every part of the current design's base. extra: uniforms shared by the pass. */
  G.drawBase = function (pr, shared, depthOnly) {
    const gl = G.gl, D = G.built;
    for (const part of D.parts) {
      const u = Object.assign({}, shared);
      if (!depthOnly) {
        const mt = part.mat;
        Object.assign(u, { uUseTex: part.tile ? 1 : 0, uIsPlate: part.plate ? 1 : 0, uAlb: mt.alb || [0.5, 0.5, 0.5], uMetal: mt.metal || 0, uRough: mt.rough === undefined ? 0.4 : mt.rough,
          uCoat: mt.coat || 0, uCoatRough: mt.coatRough || 0.06, uPatina: mt.patina || [0.1, 0.08, 0.05], uPatinaAmt: mt.patinaAmt || 0, uWearCol: mt.wearCol || [1, 1, 1], uWear: mt.wear || 0,
          uAniso: mt.aniso || 0, uRoughVar: mt.roughVar === undefined ? 0.12 : mt.roughVar, uGrain: mt.grain || 0 });
        if (part.tile) Object.assign(u, { uHt: part.tile.ht, uAlbT: part.tile.albT, uMrT: part.tile.mrT, uHScale: 1, uRep: part.plate ? part.plate.W / part.plate.pxu : part.tile.rep,
          uLp: part.plate ? part.plate.H / part.plate.pxu : part.tile.prof.L, uTexel: [1 / part.tile.ht.w, 1 / part.tile.ht.h] });
        else Object.assign(u, { uHt: G.white, uAlbT: G.white, uMrT: G.white });
      }
      G.use(pr, u);
      gl.bindVertexArray(part.mesh.vao); gl.drawElements(gl.TRIANGLES, part.mesh.n, gl.UNSIGNED_INT, 0);
    }
    gl.bindVertexArray(null);
  };
})();
