'use strict';
/* App: quality tier, camera, how the globe moves (drag, shake, phone and window motion), the
   controls, the frame loop, and a small API the capture tools drive. */
(function () {
  const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  const qs = new URLSearchParams(location.search);
  G.month = qs.get('month') || 'December';
  G.time = 0; G.shutter = 0.012;

  function pickQuality() {
    const coarse = matchMedia('(pointer: coarse)').matches, small = Math.min(screen.width, screen.height) < 700;
    const phone = qs.get('q') === 'phone' || (qs.get('q') !== 'high' && coarse && small);
    return phone
      ? { name: 'phone', envW: 1024, layerW: 512, tileH: 1024, plateW: 448, nu: 420, nv: 180, msaa: 2, reflect: true, count: 16384, maxDpr: 2, scale: 0.8 }
      : { name: 'high', envW: 2048, layerW: 1024, tileH: 1536, plateW: 640, nu: 720, nv: 300, msaa: 4, reflect: true, count: 50176, maxDpr: 2, scale: 1 };
  }

  G.updateView = function () {
    const rt = G.rt, B = G.built, aspect = rt.w / rt.h, Ht = B.yc + 1;
    const frameH = Math.max(2.62 / aspect, Ht / 0.62), D = 11, el = 7.5 * Math.PI / 180;
    const target = [0, Ht / 2 - 0.012 * frameH, 0], cam = [0, target[1] + D * Math.sin(el), D * Math.cos(el)];
    const fovy = 2 * Math.atan(frameH / 2 / D);
    const VP = M4.mul(M4.persp(fovy, aspect, 1, 80), M4.lookAt(cam, target, [0, 1, 0]));
    G.view = { cam, VP, invVP: M4.invert(VP), frameH, aspect, focus: D, pix: frameH / rt.h, lod0: Math.log2(frameH / rt.h * (G.quality.layerW / 1.6) / 1.3) };
    G.plateDirty = true;
  };

  /* ---------- how the globe moves ---------- */
  function kinReset() {
    const yc = G.built.yc;
    G.kin = { yaw: 0, yawV: 0, tx: 0, tz: 0, tvx: 0, tvz: 0, pos: [0, 0, 0], vel: [0, 0, 0], q: Q.ident(), center: [0, yc, 0], om: [0, 0, 0], acc: [0, 0, 0],
      pq: Q.ident(), pc: [0, yc, 0], pv: [0, 0, 0], script: null, st: 0, drag: null, hold: 0, ext: { acc: [0, 0, 0], om: [0, 0, 0] }, win: { acc: [0, 0, 0] } };
  }
  const sm = G.smooth;
  /* A hand picking the globe up, swirling and rocking it, and putting it down. */
  function shakeScript(t, K) {
    const dur = 1.55, env = sm(0, 0.14, t) * (1 - sm(1.12, 1.42, t)), lift = sm(0, 0.2, t) * (1 - sm(1.2, dur, t));
    const w = 2 * Math.PI * 2.7, a = w * t;
    return { done: t >= dur + 0.25,
      pos: [0.30 * env * Math.cos(a), 0.46 * lift + 0.06 * env * Math.sin(2 * a + 0.5), 0.20 * env * Math.sin(a)],
      tz: 0.30 * env * Math.sin(a + 0.9), tx: 0.20 * env * Math.sin(a * 0.83 + 0.2), yaw: K.yaw0 + 0.38 * env * Math.sin(a * 0.5) };
  }
  G.shake = function () { const K = G.kin; if (K.script) return; K.script = shakeScript; K.st = 0; K.yaw0 = K.yaw; K.yawV = 0; };
  G.kinStep = function (dt) {
    const K = G.kin, yc = G.built.yc;
    let tgtPos = [0, 0, 0], tgtX = 0, tgtZ = 0;
    if (K.script) {
      K.st += dt; const s = K.script(K.st, K);
      tgtPos = s.pos; tgtX = s.tx; tgtZ = s.tz; K.yawV = (s.yaw - K.yaw) / dt * 0.35;
      if (s.done) { K.script = null; K.yawV = 0; }
    } else if (K.drag) {
      tgtX = K.drag.tx; tgtZ = K.drag.tz * K.hold; tgtPos = [K.drag.px * K.hold, K.drag.py * K.hold, 0];
    }
    if (!K.drag) K.hold = Math.max(0, K.hold - dt * 2.5);
    /* critically damped springs towards the target pose */
    const spring = (x, v, tg, w) => { const a = -2 * w * v - w * w * (x - tg); v += a * dt; return [x + v * dt, v]; };
    const w = K.script ? 34 : 16;
    for (let i = 0; i < 3; i++) { const r = spring(K.pos[i], K.vel[i], tgtPos[i], w); K.pos[i] = r[0]; K.vel[i] = r[1]; }
    let r = spring(K.tx, K.tvx, tgtX, w); K.tx = r[0]; K.tvx = r[1];
    r = spring(K.tz, K.tvz, tgtZ, w); K.tz = r[0]; K.tvz = r[1];
    if (K.pos[1] < 0) { K.pos[1] = 0; if (K.vel[1] < 0) K.vel[1] *= -0.25; }
    K.yaw += K.yawV * dt; if (!K.drag && !K.script) { /* let go, it spins down and comes back to face you: the cards have no back */
      const off = K.yaw - 2 * Math.PI * Math.round(K.yaw / (2 * Math.PI));
      K.yawV += (-2.6 * off - 2.4 * K.yawV) * dt;
    }
    const tilt = Q.mul(Q.axis([0, 0, 1], K.tz), Q.axis([1, 0, 0], K.tx));
    K.q = Q.norm(Q.mul(tilt, Q.axis([0, 1, 0], K.yaw)));
    K.center = V3.add(K.pos, Q.rot(tilt, [0, yc, 0]));
    /* angular velocity and acceleration by differences */
    const dq = Q.mul(K.q, Q.conj(K.pq)); const s = dq[3] < 0 ? -1 : 1;
    K.om = V3.add(V3.scale([dq[0] * s, dq[1] * s, dq[2] * s], 2 / dt), K.ext.om);
    const vc = V3.scale(V3.sub(K.center, K.pc), 1 / dt);
    const a = V3.scale(V3.sub(vc, K.pv), 1 / dt);
    K.acc = V3.add(V3.add(V3.lerp(K.acc0 || [0, 0, 0], a, 0.5), K.ext.acc), K.win.acc); K.acc0 = V3.lerp(K.acc0 || [0, 0, 0], a, 0.5);
    const am = V3.len(K.acc); if (am > 900) K.acc = V3.scale(K.acc, 900 / am);
    K.pq = K.q; K.pc = K.center; K.pv = vc;
  };

  /* ---------- design / scene / month ---------- */
  const builtCache = {};
  G.setDesign = function (i) {
    i = ((i % G.designs.length) + G.designs.length) % G.designs.length;
    G.designIndex = i; G.design = G.designs[i];
    const key = G.design.id;
    if (!builtCache[key]) { builtCache[key] = G.design.build(G.month); builtCache[key].month = G.month; }
    G.built = builtCache[key];
    if (G.built.month !== G.month) { G.built.plate.build(G.plateDraw(G.built.plateStyle, G.month)); G.built.month = G.month; }
    G.buildEnv(G.design); G.setCaustic(G.design.lightSize || 0.11);
    kinReset(); if (G.rt) G.updateView();
    G.fluidReset();
    if (G.scene && !G.sceneChosen && G.design.scene && G.design.scene !== G.sceneKind) G.setScene(G.design.scene);
    document.querySelectorAll('#designs button').forEach((b, k) => b.classList.toggle('on', k === i));
    const s = document.getElementById('sub'); if (s) s.textContent = G.design.sub;
  };
  G.setScene = function (kind) {
    G.sceneKind = kind; G.buildScene(kind); G.simReset(7, 0);
    document.querySelectorAll('#scenes button').forEach(b => b.classList.toggle('on', b.dataset.k === kind));
  };
  G.setMonth = function (m) { G.month = m; G.built.plate.build(G.plateDraw(G.built.plateStyle, m)); G.built.month = m; };

  /* ---------- frame ---------- */
  G.advance = function (dt) { /* fixed-step: used by the loop and by the capture tools */
    const n = Math.max(1, Math.round(dt * 120)), h = dt / n;
    for (let i = 0; i < n; i++) { G.kinStep(h); G.simStep(h, G.kin); }
    G.time += dt;
  };
  function fit() {
    const c = G.canvas;
    if (G.fixedSize) { c.width = G.fixedSize[0]; c.height = G.fixedSize[1]; }
    else { const d = Math.min(devicePixelRatio || 1, G.quality.maxDpr) * G.quality.scale; c.width = Math.max(2, Math.round(c.clientWidth * d)); c.height = Math.max(2, Math.round(c.clientHeight * d)); }
    if (!G.rt || G.rt.w !== c.width || G.rt.h !== c.height) { G.resize(c.width, c.height); G.updateView(); }
  }
  let last = 0, fpsT = 0, fpsN = 0;
  function loop(t) {
    requestAnimationFrame(loop);
    if (G.paused) return;
    fit();
    const dt = Math.min((t - last) / 1000 || 1 / 60, 1 / 20); last = t;
    windowMotion(dt);
    G.advance(dt); G.render();
    fpsN++; if (t - fpsT > 1000) { G.fps = fpsN * 1000 / (t - fpsT); fpsT = t; fpsN = 0; const e = document.getElementById('fps'); if (e) e.textContent = G.fps.toFixed(0) + ' fps'; }
  }

  /* ---------- input ---------- */
  function bindInput() {
    const c = G.canvas; let px = 0, py = 0, pt = 0, vx = 0, vy = 0;
    const wpp = () => G.view.frameH / c.clientHeight;
    c.addEventListener('pointerdown', e => { c.setPointerCapture(e.pointerId); px = e.clientX; py = e.clientY; pt = performance.now(); vx = vy = 0;
      G.kin.drag = { x0: px, y0: py, yaw0: G.kin.yaw, tx: 0, tz: 0, px: 0, py: 0 }; });
    c.addEventListener('pointermove', e => {
      const K = G.kin, d = K.drag; if (!d) return;
      const now = performance.now(), dt = Math.max((now - pt) / 1000, 1 / 240), k = wpp();
      const ivx = (e.clientX - px) * k / dt, ivy = -(e.clientY - py) * k / dt; vx = G.mix(vx, ivx, 0.5); vy = G.mix(vy, ivy, 0.5);
      px = e.clientX; py = e.clientY; pt = now;
      const ox = (e.clientX - d.x0) * k, oy = -(e.clientY - d.y0) * k;
      /* a drag turns and tips it; a fast drag also carries it about, which is a shake */
      const yaw = d.yaw0 + ox * 0.9; K.yawV = G.clamp((yaw - K.yaw) * 30, -14, 14);
      d.tx = G.clamp(-oy * 0.22, -0.3, 0.3);
      const sp = Math.hypot(vx, vy); K.hold = Math.max(K.hold, sm(5, 14, sp));
      d.px = G.clamp(ox * 0.35, -0.5, 0.5); d.py = G.clamp(Math.abs(oy) * 0.25, 0, 0.5); d.tz = G.clamp(-vx * 0.025, -0.35, 0.35);
    });
    const up = () => { G.kin.drag = null; };
    c.addEventListener('pointerup', up); c.addEventListener('pointercancel', up);
    addEventListener('keydown', e => { if (e.key === ' ') { G.shake(); e.preventDefault(); } const n = +e.key; if (n >= 1 && n <= G.designs.length) G.setDesign(n - 1); });
  }
  /* shaking the browser window shakes the snow */
  let wx = null, wy = 0, wvx = 0, wvy = 0;
  function windowMotion(dt) {
    const x = window.screenX, y = window.screenY;
    if (wx === null) { wx = x; wy = y; return; }
    const k = G.view.frameH / Math.max(G.canvas.clientHeight, 1);
    const nvx = (x - wx) * k / dt, nvy = -(y - wy) * k / dt;
    const ax = (nvx - wvx) / dt, ay = (nvy - wvy) / dt;
    G.kin.win.acc = V3.lerp(G.kin.win.acc, [G.clamp(ax, -600, 600), G.clamp(ay, -600, 600), 0], 0.5);
    wvx = nvx; wvy = nvy; wx = x; wy = y;
  }
  /* shaking the phone shakes the snow (iOS asks first) */
  function enableMotion() {
    const on = () => {
      addEventListener('devicemotion', e => {
        const a = e.acceleration, r = e.rotationRate, K = G.kin; if (!K) return;
        if (a && a.x !== null) K.ext.acc = [G.clamp(a.x * 20, -700, 700), G.clamp(a.y * 20, -700, 700), G.clamp(a.z * 20, -700, 700)];
        if (r && r.alpha !== null) { const d = Math.PI / 180; K.ext.om = [(r.beta || 0) * d * 0, 0, 0]; K.ext.om = [(r.alpha || 0) * d, (r.beta || 0) * d, (r.gamma || 0) * d]; }
      });
      const b = document.getElementById('motion'); if (b) { b.textContent = 'Motion on'; b.classList.add('on'); }
    };
    if (typeof DeviceMotionEvent !== 'undefined' && typeof DeviceMotionEvent.requestPermission === 'function') DeviceMotionEvent.requestPermission().then(s => { if (s === 'granted') on(); }).catch(() => {});
    else on();
  }

  function buildUI() {
    const ds = document.getElementById('designs');
    G.designs.forEach((d, i) => { const b = document.createElement('button'); b.textContent = d.name; b.onclick = () => G.setDesign(i); ds.appendChild(b); });
    const sc = document.getElementById('scenes');
    G.sceneKinds.forEach(k => { const b = document.createElement('button'); b.textContent = G.sceneNames[k]; b.dataset.k = k; b.onclick = () => { G.sceneChosen = true; G.setScene(k); }; sc.appendChild(b); });
    document.getElementById('shake').onclick = () => G.shake();
    const mo = document.getElementById('month');
    MONTHS.forEach(m => { const o = document.createElement('option'); o.textContent = m; if (m === G.month) o.selected = true; mo.appendChild(o); });
    mo.onchange = () => G.setMonth(mo.value);
    const mb = document.getElementById('motion');
    let framed = true; try { framed = window.self !== window.top; } catch (e) {} /* a framed page gets no motion */
    if (framed || typeof DeviceMotionEvent === 'undefined' || !matchMedia('(pointer: coarse)').matches) mb.style.display = 'none'; else mb.onclick = enableMotion;
  }

  function loadImg(src) { return new Promise((res, rej) => { const im = new Image(); im.onload = () => res(im); im.onerror = rej; im.src = src; }); }

  G.boot = async function () {
    const c = G.canvas = document.getElementById('c');
    try {
      G.quality = pickQuality();
      if (qs.get('n')) G.quality.count = Math.min(+qs.get('n'), G.SIMW ? 65536 : 65536);
      G.initGL(c);
      G.count = G.quality.count;
      G.photoImg = {};
      for (const k in G.PHOTOS) G.photoImg[k] = await loadImg(G.PHOTOS[k]);
      G.initEnv(); G.initBase(); G.initSim(); G.initRender();
      buildUI(); bindInput();
      const want = qs.get('design'); let di = 0; if (want) { const k = G.designs.findIndex(d => d.id === want); di = k >= 0 ? k : (+want || 0); }
      G.setDesign(di);
      if (qs.get('size')) { const s = qs.get('size').split('x'); G.fixedSize = [+s[0], +s[1]]; }
      fit(); G.updateView();
      if (qs.get('scene')) G.sceneChosen = true;
      G.setScene(qs.get('scene') || G.design.scene || 'village');
      if (qs.get('ui') === '0') document.body.classList.add('bare');
      G.paused = qs.get('paused') === '1';
      G.ready = true;
      requestAnimationFrame(loop);
    } catch (e) {
      console.error(e); const m = document.getElementById('err'); m.style.display = 'block'; m.textContent = String(e && e.message || e); G.failed = String(e && e.stack || e);
    }
  };

  /* For the capture tools. */
  window.__globe = {
    G,
    setSize(w, h) { G.fixedSize = [w, h]; fit(); },
    frame(dt) { fit(); if (dt > 0) G.advance(dt); G.render(); },
    png() { return G.canvas.toDataURL('image/png'); },
    jpg(q) { return G.canvas.toDataURL('image/jpeg', q || 0.92); },
  };
  addEventListener('DOMContentLoaded', G.boot);
})();
