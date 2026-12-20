'use strict';
/* Snow globes: small WebGL 2 helpers and maths. Everything hangs off one object, G. */
const G = { designs: [], scenes: [] };

G.rng = function (seed) {
  let a = seed >>> 0;
  return function () {
    a |= 0; a = a + 0x6D2B79F5 | 0;
    let t = Math.imul(a ^ a >>> 15, 1 | a);
    t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t;
    return ((t ^ t >>> 14) >>> 0) / 4294967296;
  };
};
G.clamp = (x, a, b) => Math.max(a, Math.min(b, x));
G.mix = (a, b, t) => a + (b - a) * t;
G.smooth = (a, b, x) => { const t = G.clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };

/* ---------- vectors, quaternions, matrices (column-major) ---------- */
const V3 = G.V3 = {
  add: (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]],
  sub: (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]],
  scale: (a, s) => [a[0] * s, a[1] * s, a[2] * s],
  dot: (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2],
  cross: (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]],
  len: a => Math.hypot(a[0], a[1], a[2]),
  norm: a => { const l = Math.hypot(a[0], a[1], a[2]) || 1; return [a[0] / l, a[1] / l, a[2] / l]; },
  lerp: (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t],
};
const Q = G.Q = {
  ident: () => [0, 0, 0, 1],
  axis: (ax, ang) => { const s = Math.sin(ang / 2), n = V3.norm(ax); return [n[0] * s, n[1] * s, n[2] * s, Math.cos(ang / 2)]; },
  mul: (a, b) => [
    a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
    a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
    a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
    a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]],
  conj: q => [-q[0], -q[1], -q[2], q[3]],
  norm: q => { const l = Math.hypot(q[0], q[1], q[2], q[3]) || 1; return [q[0] / l, q[1] / l, q[2] / l, q[3] / l]; },
  rot: (q, v) => {
    const u = [q[0], q[1], q[2]], s = q[3];
    const t = V3.scale(V3.cross(u, v), 2);
    return V3.add(V3.add(v, V3.scale(t, s)), V3.cross(u, t));
  },
  /* 3x3 rotation matrix, column-major Float32Array(9) */
  mat3: q => {
    const [x, y, z, w] = q;
    return new Float32Array([
      1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w),
      2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w),
      2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)]);
  },
};
const M4 = G.M4 = {
  ident: () => new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
  persp: (fovy, aspect, n, f) => {
    const t = 1 / Math.tan(fovy / 2), m = new Float32Array(16);
    m[0] = t / aspect; m[5] = t; m[10] = (f + n) / (n - f); m[11] = -1; m[14] = 2 * f * n / (n - f);
    return m;
  },
  ortho: (l, r, b, t, n, f) => {
    const m = new Float32Array(16);
    m[0] = 2 / (r - l); m[5] = 2 / (t - b); m[10] = -2 / (f - n);
    m[12] = -(r + l) / (r - l); m[13] = -(t + b) / (t - b); m[14] = -(f + n) / (f - n); m[15] = 1;
    return m;
  },
  lookAt: (eye, at, up) => {
    const z = V3.norm(V3.sub(eye, at)), x = V3.norm(V3.cross(up, z)), y = V3.cross(z, x);
    return new Float32Array([x[0], y[0], z[0], 0, x[1], y[1], z[1], 0, x[2], y[2], z[2], 0,
      -V3.dot(x, eye), -V3.dot(y, eye), -V3.dot(z, eye), 1]);
  },
  mul: (a, b) => {
    const m = new Float32Array(16);
    for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) {
      let s = 0; for (let k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k];
      m[c * 4 + r] = s;
    }
    return m;
  },
  /* rotation q then translation t */
  rt: (q, t) => {
    const r = Q.mat3(q);
    return new Float32Array([r[0], r[1], r[2], 0, r[3], r[4], r[5], 0, r[6], r[7], r[8], 0, t[0], t[1], t[2], 1]);
  },
  scaleY: s => new Float32Array([1, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
  invert: a => {
    const m = new Float32Array(16);
    const a00 = a[0], a01 = a[1], a02 = a[2], a03 = a[3], a10 = a[4], a11 = a[5], a12 = a[6], a13 = a[7],
      a20 = a[8], a21 = a[9], a22 = a[10], a23 = a[11], a30 = a[12], a31 = a[13], a32 = a[14], a33 = a[15];
    const b00 = a00 * a11 - a01 * a10, b01 = a00 * a12 - a02 * a10, b02 = a00 * a13 - a03 * a10,
      b03 = a01 * a12 - a02 * a11, b04 = a01 * a13 - a03 * a11, b05 = a02 * a13 - a03 * a12,
      b06 = a20 * a31 - a21 * a30, b07 = a20 * a32 - a22 * a30, b08 = a20 * a33 - a23 * a30,
      b09 = a21 * a32 - a22 * a31, b10 = a21 * a33 - a23 * a31, b11 = a22 * a33 - a23 * a32;
    let det = b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06;
    det = 1 / det;
    m[0] = (a11 * b11 - a12 * b10 + a13 * b09) * det; m[1] = (a02 * b10 - a01 * b11 - a03 * b09) * det;
    m[2] = (a31 * b05 - a32 * b04 + a33 * b03) * det; m[3] = (a22 * b04 - a21 * b05 - a23 * b03) * det;
    m[4] = (a12 * b08 - a10 * b11 - a13 * b07) * det; m[5] = (a00 * b11 - a02 * b08 + a03 * b07) * det;
    m[6] = (a32 * b02 - a30 * b05 - a33 * b01) * det; m[7] = (a20 * b05 - a22 * b02 + a23 * b01) * det;
    m[8] = (a10 * b10 - a11 * b08 + a13 * b06) * det; m[9] = (a01 * b08 - a00 * b10 - a03 * b06) * det;
    m[10] = (a30 * b04 - a31 * b02 + a33 * b00) * det; m[11] = (a21 * b02 - a20 * b04 - a23 * b00) * det;
    m[12] = (a11 * b07 - a10 * b09 - a12 * b06) * det; m[13] = (a00 * b09 - a01 * b07 + a02 * b06) * det;
    m[14] = (a31 * b01 - a30 * b03 - a32 * b00) * det; m[15] = (a20 * b03 - a21 * b01 + a22 * b00) * det;
    return m;
  },
  point: (m, p) => {
    const w = m[3] * p[0] + m[7] * p[1] + m[11] * p[2] + m[15];
    return [(m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12]) / w, (m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13]) / w,
      (m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14]) / w];
  },
};

/* ---------- WebGL ---------- */
G.initGL = function (canvas) {
  const gl = canvas.getContext('webgl2', { antialias: false, alpha: false, depth: false, stencil: false,
    powerPreference: 'high-performance', preserveDrawingBuffer: true });
  if (!gl) throw new Error('This page needs WebGL 2.');
  G.gl = gl;
  G.caps = {
    floatRT: !!gl.getExtension('EXT_color_buffer_float'),
    halfRT: !!gl.getExtension('EXT_color_buffer_half_float'),
    floatLinear: !!gl.getExtension('OES_texture_float_linear'),
    maxSamples: gl.getParameter(gl.MAX_SAMPLES),
  };
  const dbg = gl.getExtension('WEBGL_debug_renderer_info');
  G.caps.gpu = dbg ? gl.getParameter(dbg.UNMASKED_RENDERER_WEBGL) : 'unknown';
  if (!G.caps.floatRT) throw new Error('This page needs float render targets (EXT_color_buffer_float).');
  const tri = gl.createVertexArray();
  gl.bindVertexArray(tri);
  const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
  gl.bindVertexArray(null);
  G.triVAO = tri;
  return gl;
};
G.FSQ = `#version 300 es
layout(location=0) in vec2 aP; out vec2 vUv;
void main(){ vUv = aP*0.5+0.5; gl_Position = vec4(aP,0.,1.); }`;

G.program = function (vs, fs, name) {
  const gl = G.gl;
  const mk = (type, src) => {
    const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) {
      const log = gl.getShaderInfoLog(s);
      const lines = src.split('\n').map((l, i) => (i + 1) + ': ' + l);
      const m = /ERROR: \d+:(\d+)/.exec(log); const at = m ? +m[1] : 0;
      console.error('shader ' + name + ': ' + log + '\n' + lines.slice(Math.max(0, at - 4), at + 3).join('\n'));
      throw new Error('shader compile failed: ' + name + ' ' + log);
    }
    return s;
  };
  const p = gl.createProgram();
  gl.attachShader(p, mk(gl.VERTEX_SHADER, vs)); gl.attachShader(p, mk(gl.FRAGMENT_SHADER, fs));
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error('link failed: ' + name + ' ' + gl.getProgramInfoLog(p));
  const u = {}; const n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
  for (let i = 0; i < n; i++) {
    const info = gl.getActiveUniform(p, i); const nm = info.name.replace(/\[0\]$/, '');
    u[nm] = gl.getUniformLocation(p, info.name);
  }
  return { p, u, name, units: {} };
};
/* Set uniforms from an object: numbers, arrays (by length), Float32Array(9/16) matrices, textures {tex,target}. */
G.use = function (pr, vals) {
  const gl = G.gl; gl.useProgram(pr.p);
  let unit = 0;
  for (const k in vals) {
    const loc = pr.u[k], v = vals[k]; if (loc === undefined || loc === null || v === undefined) continue;
    if (typeof v === 'number') gl.uniform1f(loc, v);
    else if (typeof v === 'boolean') gl.uniform1i(loc, v ? 1 : 0);
    else if (v && v.tex) { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(v.target || gl.TEXTURE_2D, v.tex); gl.uniform1i(loc, unit++); }
    else if (v && v.int !== undefined) gl.uniform1i(loc, v.int);
    else if (v && v.v4) gl.uniform4fv(loc, v.v4);
    else if (v && v.v3) gl.uniform3fv(loc, v.v3);
    else if (v && v.v2) gl.uniform2fv(loc, v.v2);
    else if (v && v.v1) gl.uniform1fv(loc, v.v1);
    else if (v.length === 16) gl.uniformMatrix4fv(loc, false, v);
    else if (v.length === 9) gl.uniformMatrix3fv(loc, false, v);
    else if (v.length === 2) gl.uniform2fv(loc, v);
    else if (v.length === 3) gl.uniform3fv(loc, v);
    else if (v.length === 4) gl.uniform4fv(loc, v);
  }
};
G.tex = function (o) {
  const gl = G.gl, t = gl.createTexture(), target = o.target || gl.TEXTURE_2D;
  gl.bindTexture(target, t);
  const internal = o.internal || gl.RGBA8, format = o.format || gl.RGBA, type = o.type || gl.UNSIGNED_BYTE;
  if (target === gl.TEXTURE_2D_ARRAY) gl.texStorage3D(target, o.levels || 1, internal, o.w, o.h, o.layers);
  else if (o.levels) gl.texStorage2D(target, o.levels, internal, o.w, o.h);
  else gl.texImage2D(target, 0, internal, o.w, o.h, 0, format, type, o.data || null);
  const f = o.filter || gl.LINEAR;
  gl.texParameteri(target, gl.TEXTURE_MIN_FILTER, o.min || f); gl.texParameteri(target, gl.TEXTURE_MAG_FILTER, f);
  gl.texParameteri(target, gl.TEXTURE_WRAP_S, o.wrapS || o.wrap || gl.CLAMP_TO_EDGE);
  gl.texParameteri(target, gl.TEXTURE_WRAP_T, o.wrapT || o.wrap || gl.CLAMP_TO_EDGE);
  return { tex: t, target, w: o.w, h: o.h, internal, format, type };
};
G.fbo = function (texs, opt) {
  const gl = G.gl, f = gl.createFramebuffer(); opt = opt || {};
  gl.bindFramebuffer(gl.FRAMEBUFFER, f);
  const list = Array.isArray(texs) ? texs : [texs];
  list.forEach((t, i) => gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0 + i, gl.TEXTURE_2D, t.tex, opt.level || 0));
  gl.drawBuffers(list.map((_, i) => gl.COLOR_ATTACHMENT0 + i));
  let depth = null;
  if (opt.depth) {
    depth = gl.createRenderbuffer(); gl.bindRenderbuffer(gl.RENDERBUFFER, depth);
    gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, list[0].w, list[0].h);
    gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, depth);
  }
  const st = gl.checkFramebufferStatus(gl.FRAMEBUFFER);
  if (st !== gl.FRAMEBUFFER_COMPLETE) throw new Error('framebuffer incomplete 0x' + st.toString(16));
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  return { f, w: list[0].w >> (opt.level || 0), h: list[0].h >> (opt.level || 0), texs: list, depth };
};
G.bind = function (fb, w, h) {
  const gl = G.gl;
  gl.bindFramebuffer(gl.FRAMEBUFFER, fb ? fb.f : null);
  gl.viewport(0, 0, fb ? fb.w : w, fb ? fb.h : h);
};
G.quad = function () { const gl = G.gl; gl.bindVertexArray(G.triVAO); gl.drawArrays(gl.TRIANGLES, 0, 3); };
/* Upload a canvas (or image) as an sRGB or linear texture with mipmaps. */
G.canvasTex = function (cv, o) {
  const gl = G.gl, t = gl.createTexture(); o = o || {};
  gl.bindTexture(gl.TEXTURE_2D, t);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, o.premult ? 1 : 0);
  gl.texImage2D(gl.TEXTURE_2D, 0, o.srgb ? gl.SRGB8_ALPHA8 : gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, cv);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, 0);
  gl.generateMipmap(gl.TEXTURE_2D);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, o.wrapS || gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, o.wrapT || gl.CLAMP_TO_EDGE);
  return { tex: t, target: gl.TEXTURE_2D, w: cv.width, h: cv.height };
};
G.mkCanvas = function (w, h) { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };
