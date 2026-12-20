'use strict';
/* What stands inside the globe: a paper theatre. Flat layers at different depths, drawn here with
   Canvas 2D as stand-ins for the app's cut-out people and softened photo. Units are globe radii,
   origin at the sphere's centre, y up, +z towards the viewer. */

/* The snow bank everything stands on (the same function exists in GLSL as groundY). */
G.groundY = function (x, z) {
  const r2 = x * x + z * z;
  return -0.705 + 0.17 * r2 + 0.026 * Math.sin(3.1 * x + 1.3) * Math.cos(2.3 * z) + 0.016 * Math.sin(5.7 * x - 2.0 * z + 0.6);
};
G.glsl.ground = `
float groundY(vec2 p){ float r2 = dot(p,p);
  return -0.705 + 0.17*r2 + 0.026*sin(3.1*p.x+1.3)*cos(2.3*p.y) + 0.016*sin(5.7*p.x-2.0*p.y+0.6); }
`;

(function () {
  const TAU = Math.PI * 2;
  /* Draw in globe units with y up. */
  function units(ctx, L, W, H) { ctx.setTransform(W / L.w, 0, 0, -H / L.h, -L.x0 * W / L.w, H + L.y0 * H / L.h); }
  function rr(ctx, x, y, w, h, r) { ctx.beginPath(); ctx.moveTo(x + r, y); ctx.arcTo(x + w, y, x + w, y + h, r); ctx.arcTo(x + w, y + h, x, y + h, r); ctx.arcTo(x, y + h, x, y, r); ctx.arcTo(x, y, x + w, y, r); ctx.closePath(); }
  function blob(ctx, pts) { /* closed smooth shape through points */
    ctx.beginPath(); const n = pts.length;
    for (let i = 0; i < n; i++) {
      const p0 = pts[(i + n - 1) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n];
      if (i === 0) ctx.moveTo(p1[0], p1[1]);
      ctx.bezierCurveTo(p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6, p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6, p2[0], p2[1]);
    }
    ctx.closePath();
  }
  function limb(ctx, x0, y0, x1, y1, w, col) { ctx.strokeStyle = col; ctx.lineWidth = w; ctx.lineCap = 'round'; ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x1, y1); ctx.stroke(); }
  function disc(ctx, x, y, r, col) { ctx.fillStyle = col; ctx.beginPath(); ctx.arc(x, y, r, 0, TAU); ctx.fill(); }

  /* A person as coloured paper: coat, scarf, hat, a simple face. h = height, feet at (x, y). */
  function person(ctx, x, y, h, o) {
    const s = h, hd = 0.082 * s, sh = y + 0.80 * s, hem = y + (o.long ? 0.30 : 0.40) * s, hip = y + 0.46 * s;
    const sw = (o.wide || 1) * 0.135 * s, hw = (o.wide || 1) * (o.long ? 0.185 : 0.15) * s;
    /* legs and boots */
    for (const k of [-1, 1]) {
      limb(ctx, x + k * 0.055 * s, hip, x + k * 0.062 * s, y + 0.07 * s, 0.085 * s, o.legs);
      ctx.fillStyle = o.boots; rr(ctx, x + k * 0.062 * s - 0.055 * s + k * 0.012 * s, y, 0.11 * s, 0.085 * s, 0.03 * s); ctx.fill();
    }
    /* far arm */
    if (o.armL) limb(ctx, x - sw * 0.92, sh - 0.03 * s, o.armL[0], o.armL[1], 0.075 * s, o.coatDark);
    if (o.armR) limb(ctx, x + sw * 0.92, sh - 0.03 * s, o.armR[0], o.armR[1], 0.075 * s, o.coatDark);
    /* coat */
    ctx.fillStyle = o.coat;
    blob(ctx, [[x - sw, sh], [x - sw * 0.5, sh + 0.035 * s], [x + sw * 0.5, sh + 0.035 * s], [x + sw, sh], [x + sw * 1.08, (sh + hem) / 2], [x + hw, hem], [x, hem - 0.012 * s], [x - hw, hem], [x - sw * 1.08, (sh + hem) / 2]]);
    ctx.fill();
    /* coat detail: closing line and buttons */
    ctx.strokeStyle = o.coatDark; ctx.lineWidth = 0.008 * s; ctx.beginPath(); ctx.moveTo(x + 0.01 * s, sh); ctx.lineTo(x + 0.01 * s, hem); ctx.stroke();
    for (let i = 0; i < 3; i++) disc(ctx, x + 0.035 * s, sh - (0.09 + i * 0.085) * s, 0.011 * s, o.button || o.coatDark);
    /* mittens */
    if (o.armL) disc(ctx, o.armL[0], o.armL[1], 0.042 * s, o.mitt || o.scarf);
    if (o.armR) disc(ctx, o.armR[0], o.armR[1], 0.042 * s, o.mitt || o.scarf);
    /* hair behind the head */
    const hy = sh + 0.105 * s;
    if (o.hairLong) { ctx.fillStyle = o.hair; blob(ctx, [[x - hd * 1.08, hy + hd * 0.4], [x, hy + hd * 1.1], [x + hd * 1.08, hy + hd * 0.4], [x + hd * 1.25, hy - hd * 1.5], [x + hd * 0.6, hy - hd * 1.9], [x - hd * 0.6, hy - hd * 1.9], [x - hd * 1.25, hy - hd * 1.5]]); ctx.fill(); }
    /* scarf */
    ctx.fillStyle = o.scarf; rr(ctx, x - hd * 1.05, sh - 0.012 * s, hd * 2.1, 0.062 * s, 0.028 * s); ctx.fill();
    rr(ctx, x + (o.scarfSide || 1) * hd * 0.45 - 0.03 * s, sh - 0.17 * s, 0.06 * s, 0.17 * s, 0.012 * s); ctx.fill();
    ctx.strokeStyle = o.scarfDark || o.coatDark; ctx.lineWidth = 0.006 * s;
    for (let i = 0; i < 3; i++) { const yy = sh - (0.05 + i * 0.045) * s; ctx.beginPath(); ctx.moveTo(x + (o.scarfSide || 1) * hd * 0.45 - 0.03 * s, yy); ctx.lineTo(x + (o.scarfSide || 1) * hd * 0.45 + 0.03 * s, yy); ctx.stroke(); }
    /* head */
    disc(ctx, x, hy, hd, o.skin);
    if (!o.hairLong) { ctx.fillStyle = o.hair; ctx.beginPath(); ctx.arc(x, hy, hd * 1.03, Math.PI * 0.05, Math.PI * 0.95); ctx.fill(); }
    /* hat */
    ctx.fillStyle = o.hat;
    if (o.hatKind === 'brim') { rr(ctx, x - hd * 1.5, hy + hd * 0.42, hd * 3.0, hd * 0.3, hd * 0.14); ctx.fill(); rr(ctx, x - hd * 0.95, hy + hd * 0.5, hd * 1.9, hd * 1.05, hd * 0.4); ctx.fill(); ctx.fillStyle = o.scarf; ctx.fillRect(x - hd * 0.95, hy + hd * 0.62, hd * 1.9, hd * 0.2); }
    else { ctx.beginPath(); ctx.arc(x, hy + hd * 0.22, hd * 1.08, 0, Math.PI); ctx.fill(); ctx.fillStyle = o.hatBand || o.scarf; rr(ctx, x - hd * 1.14, hy + hd * 0.1, hd * 2.28, hd * 0.42, hd * 0.2); ctx.fill(); disc(ctx, x, hy + hd * 1.42, hd * 0.36, o.pom || '#f4efe6'); }
    /* face */
    disc(ctx, x - hd * 0.36, hy - hd * 0.12, hd * 0.09, '#3a2a25'); disc(ctx, x + hd * 0.36, hy - hd * 0.12, hd * 0.09, '#3a2a25');
    ctx.globalAlpha = 0.45; disc(ctx, x - hd * 0.58, hy - hd * 0.42, hd * 0.2, '#e8796c'); disc(ctx, x + hd * 0.58, hy - hd * 0.42, hd * 0.2, '#e8796c'); ctx.globalAlpha = 1;
    ctx.strokeStyle = '#7a3b34'; ctx.lineWidth = hd * 0.09; ctx.lineCap = 'round'; ctx.beginPath(); ctx.arc(x, hy - hd * 0.3, hd * 0.34, Math.PI * 1.15, Math.PI * 1.85); ctx.stroke();
  }

  function pine(ctx, x, y, h, w, col, snow, tiers) {
    tiers = tiers || 5;
    ctx.fillStyle = '#4a3327'; ctx.fillRect(x - w * 0.06, y, w * 0.12, h * 0.18);
    for (let i = 0; i < tiers; i++) {
      const t = i / tiers, y0 = y + h * (0.1 + 0.78 * t), y1 = y + h * (0.1 + 0.78 * (t + 1.55) / (tiers + 0.55)), ww = w * (1 - t * 0.78) * 0.5;
      ctx.fillStyle = col;
      blob(ctx, [[x - ww, y0], [x - ww * 0.45, y0 + (y1 - y0) * 0.1], [x, y0 - (y1 - y0) * 0.06], [x + ww * 0.45, y0 + (y1 - y0) * 0.1], [x + ww, y0], [x + ww * 0.3, y0 + (y1 - y0) * 0.6], [x, y1], [x - ww * 0.3, y0 + (y1 - y0) * 0.6]]);
      ctx.fill();
      if (snow) { ctx.fillStyle = snow; blob(ctx, [[x - ww * 0.72, y0 + (y1 - y0) * 0.33], [x - ww * 0.3, y0 + (y1 - y0) * 0.42], [x + ww * 0.25, y0 + (y1 - y0) * 0.36], [x + ww * 0.7, y0 + (y1 - y0) * 0.3], [x + ww * 0.3, y0 + (y1 - y0) * 0.66], [x, y1 - (y1 - y0) * 0.04], [x - ww * 0.3, y0 + (y1 - y0) * 0.66]]); ctx.fill(); }
    }
  }
  function cottage(ctx, em, x, y, w, h, o) {
    const bw = w, bh = h * 0.52, rh = h * 0.48;
    ctx.fillStyle = o.wall; ctx.fillRect(x - bw / 2, y, bw, bh);
    /* gable */
    ctx.beginPath(); ctx.moveTo(x - bw / 2, y + bh); ctx.lineTo(x, y + bh + rh * 0.86); ctx.lineTo(x + bw / 2, y + bh); ctx.closePath(); ctx.fill();
    /* timber */
    ctx.strokeStyle = o.timber; ctx.lineWidth = w * 0.03;
    ctx.strokeRect(x - bw / 2 + w * 0.015, y, bw - w * 0.03, bh);
    /* chimney */
    ctx.fillStyle = o.timber; ctx.fillRect(x + bw * 0.2, y + bh + rh * 0.35, w * 0.12, rh * 0.62);
    ctx.fillStyle = '#f7f9ff'; rr(ctx, x + bw * 0.18, y + bh + rh * 0.93, w * 0.16, rh * 0.11, w * 0.03); ctx.fill();
    /* roof with thick snow */
    ctx.strokeStyle = o.roof; ctx.lineWidth = w * 0.09; ctx.lineJoin = 'round'; ctx.lineCap = 'round';
    ctx.beginPath(); ctx.moveTo(x - bw * 0.6, y + bh - rh * 0.06); ctx.lineTo(x, y + bh + rh * 0.9); ctx.lineTo(x + bw * 0.6, y + bh - rh * 0.06); ctx.stroke();
    ctx.strokeStyle = '#f7f9ff'; ctx.lineWidth = w * 0.085;
    ctx.beginPath(); ctx.moveTo(x - bw * 0.6, y + bh + rh * 0.02); ctx.lineTo(x, y + bh + rh * 0.98); ctx.lineTo(x + bw * 0.6, y + bh + rh * 0.02); ctx.stroke();
    /* door, windows */
    ctx.fillStyle = o.door; rr(ctx, x - w * 0.09, y, w * 0.18, bh * 0.62, w * 0.08); ctx.fill();
    const wins = [[x - bw * 0.31, y + bh * 0.42, w * 0.17, bh * 0.36], [x + bw * 0.31, y + bh * 0.42, w * 0.17, bh * 0.36], [x, y + bh + rh * 0.22, w * 0.13, rh * 0.22]];
    for (const q of wins) {
      ctx.fillStyle = o.timber; ctx.fillRect(q[0] - q[2] / 2 - w * 0.015, q[1] - q[3] / 2 - w * 0.015, q[2] + w * 0.03, q[3] + w * 0.03);
      const g = ctx.createLinearGradient(0, q[1] - q[3] / 2, 0, q[1] + q[3] / 2); g.addColorStop(0, '#ffd27a'); g.addColorStop(1, '#ffb347');
      ctx.fillStyle = g; ctx.fillRect(q[0] - q[2] / 2, q[1] - q[3] / 2, q[2], q[3]);
      ctx.fillStyle = o.timber; ctx.fillRect(q[0] - w * 0.006, q[1] - q[3] / 2, w * 0.012, q[3]); ctx.fillRect(q[0] - q[2] / 2, q[1] - w * 0.006, q[2], w * 0.012);
      if (em) { em.fillStyle = '#ffb65a'; em.fillRect(q[0] - q[2] / 2, q[1] - q[3] / 2, q[2], q[3]); em.fillStyle = '#000'; em.fillRect(q[0] - w * 0.006, q[1] - q[3] / 2, w * 0.012, q[3]); em.fillRect(q[0] - q[2] / 2, q[1] - w * 0.006, q[2], w * 0.012); }
      ctx.fillStyle = '#f7f9ff'; rr(ctx, q[0] - q[2] / 2 - w * 0.03, q[1] - q[3] / 2 - w * 0.035, q[2] + w * 0.06, w * 0.04, w * 0.02); ctx.fill();
    }
    /* wreath */
    ctx.strokeStyle = '#2f6b45'; ctx.lineWidth = w * 0.028; ctx.beginPath(); ctx.arc(x, y + bh * 0.42, w * 0.045, 0, TAU); ctx.stroke(); disc(ctx, x, y + bh * 0.42 - w * 0.045, w * 0.016, '#c8323a');
  }
  function litTree(ctx, em, x, y, h, w, rnd) {
    pine(ctx, x, y, h, w, '#1f5a45', '#f4f8ff', 6);
    const cols = ['#ffd27a', '#ff6b5a', '#7ad0ff', '#ffe9b0', '#ff9a3c', '#9be07a'];
    for (let i = 0; i < 26; i++) {
      const t = rnd(), yy = y + h * (0.16 + 0.72 * t), ww = w * 0.42 * (1 - t * 0.86), xx = x + (rnd() * 2 - 1) * ww, c = cols[i % cols.length];
      disc(ctx, xx, yy, h * 0.014, c);
      if (em) { const g = em.createRadialGradient(xx, yy, 0, xx, yy, h * 0.035); g.addColorStop(0, c); g.addColorStop(0.35, c); g.addColorStop(1, 'rgba(0,0,0,0)'); em.fillStyle = g; em.beginPath(); em.arc(xx, yy, h * 0.035, 0, TAU); em.fill(); }
    }
    /* star */
    const sy = y + h * 1.0, r = h * 0.06; const star = c2 => { c2.beginPath(); for (let i = 0; i < 10; i++) { const a = -Math.PI / 2 + i * Math.PI / 5, rad = i % 2 ? r * 0.45 : r; c2.lineTo(x + Math.cos(a) * rad, sy - Math.sin(a) * rad); } c2.closePath(); c2.fill(); };
    ctx.fillStyle = '#ffd866'; star(ctx); if (em) { em.fillStyle = '#ffcf5a'; star(em); }
  }
  function lampPost(ctx, em, x, y, h) {
    ctx.fillStyle = '#20242c'; rr(ctx, x - h * 0.05, y, h * 0.1, h * 0.06, h * 0.015); ctx.fill();
    ctx.fillRect(x - h * 0.018, y, h * 0.036, h * 0.74);
    rr(ctx, x - h * 0.04, y + h * 0.70, h * 0.08, h * 0.03, h * 0.01); ctx.fill();
    /* lantern */
    const ly = y + h * 0.73, lw = h * 0.11, lh = h * 0.17;
    ctx.fillStyle = '#ffd98a'; ctx.beginPath(); ctx.moveTo(x - lw * 0.36, ly); ctx.lineTo(x + lw * 0.36, ly); ctx.lineTo(x + lw * 0.5, ly + lh); ctx.lineTo(x - lw * 0.5, ly + lh); ctx.closePath(); ctx.fill();
    if (em) { em.fillStyle = '#ffc56b'; em.beginPath(); em.moveTo(x - lw * 0.36, ly); em.lineTo(x + lw * 0.36, ly); em.lineTo(x + lw * 0.5, ly + lh); em.lineTo(x - lw * 0.5, ly + lh); em.closePath(); em.fill(); }
    ctx.strokeStyle = '#20242c'; ctx.lineWidth = h * 0.012; ctx.stroke(); ctx.beginPath(); ctx.moveTo(x, ly); ctx.lineTo(x, ly + lh); ctx.stroke();
    ctx.fillStyle = '#20242c'; ctx.beginPath(); ctx.moveTo(x - lw * 0.66, ly + lh); ctx.lineTo(x + lw * 0.66, ly + lh); ctx.lineTo(x, ly + lh + h * 0.07); ctx.closePath(); ctx.fill();
    ctx.fillStyle = '#f7f9ff'; blob(ctx, [[x - lw * 0.6, ly + lh + h * 0.012], [x, ly + lh + h * 0.085], [x + lw * 0.6, ly + lh + h * 0.012], [x, ly + lh + h * 0.03]]); ctx.fill();
    disc(ctx, x, ly + lh + h * 0.085, h * 0.014, '#20242c');
  }
  function fence(ctx, x0, x1, y, h) {
    const n = Math.round((x1 - x0) / (h * 0.42));
    ctx.fillStyle = '#7b5a43'; ctx.fillRect(x0, y + h * 0.35, x1 - x0, h * 0.1); ctx.fillRect(x0, y + h * 0.68, x1 - x0, h * 0.1);
    for (let i = 0; i <= n; i++) {
      const x = x0 + (x1 - x0) * i / n, hh = h * (0.92 + 0.12 * Math.sin(i * 2.3));
      ctx.fillStyle = i % 2 ? '#8a6649' : '#7b5a43';
      ctx.beginPath(); ctx.moveTo(x - h * 0.085, y); ctx.lineTo(x - h * 0.085, y + hh * 0.86); ctx.lineTo(x, y + hh); ctx.lineTo(x + h * 0.085, y + hh * 0.86); ctx.lineTo(x + h * 0.085, y); ctx.closePath(); ctx.fill();
      ctx.fillStyle = '#f7f9ff'; blob(ctx, [[x - h * 0.1, y + hh * 0.84], [x, y + hh * 1.07], [x + h * 0.1, y + hh * 0.84], [x, y + hh * 0.93]]); ctx.fill();
    }
  }
  function snowman(ctx, x, y, h) {
    disc(ctx, x, y + h * 0.26, h * 0.27, '#f3f6fc'); disc(ctx, x, y + h * 0.62, h * 0.2, '#f6f9ff'); disc(ctx, x, y + h * 0.88, h * 0.14, '#fafcff');
    ctx.fillStyle = '#c8323a'; rr(ctx, x - h * 0.17, y + h * 0.74, h * 0.34, h * 0.07, h * 0.03); ctx.fill(); rr(ctx, x + h * 0.06, y + h * 0.56, h * 0.07, h * 0.2, h * 0.02); ctx.fill();
    disc(ctx, x - h * 0.05, y + h * 0.91, h * 0.015, '#222'); disc(ctx, x + h * 0.05, y + h * 0.91, h * 0.015, '#222');
    ctx.fillStyle = '#ff8a3c'; ctx.beginPath(); ctx.moveTo(x, y + h * 0.88); ctx.lineTo(x + h * 0.12, y + h * 0.86); ctx.lineTo(x, y + h * 0.84); ctx.closePath(); ctx.fill();
    for (let i = 0; i < 3; i++) disc(ctx, x, y + h * (0.52 + i * 0.09), h * 0.016, '#222');
    ctx.fillStyle = '#20242c'; ctx.fillRect(x - h * 0.15, y + h * 0.985, h * 0.3, h * 0.03); ctx.fillRect(x - h * 0.1, y + h * 1.0, h * 0.2, h * 0.16);
    limb(ctx, x - h * 0.18, y + h * 0.64, x - h * 0.38, y + h * 0.78, h * 0.02, '#4a3327'); limb(ctx, x + h * 0.18, y + h * 0.64, x + h * 0.38, y + h * 0.74, h * 0.02, '#4a3327');
  }

  /* White paper edge round a cut-out, a little grain, and a hint of shade from the paper's thickness. */
  function dieCut(dst, src, W, H, border) {
    const sil = G.mkCanvas(W, H), s = sil.getContext('2d');
    s.drawImage(src, 0, 0); s.globalCompositeOperation = 'source-in'; s.fillStyle = '#fbf8f0'; s.fillRect(0, 0, W, H);
    dst.setTransform(1, 0, 0, 1, 0, 0);
    for (let i = 0; i < 24; i++) { const a = i / 24 * TAU; dst.drawImage(sil, Math.cos(a) * border, Math.sin(a) * border); }
    dst.drawImage(sil, 0, 0);
    dst.drawImage(src, 0, 0);
  }
  function grain(ctx, W, H, amt, rnd) {
    const n = G.mkCanvas(128, 128), c = n.getContext('2d'), id = c.createImageData(128, 128);
    for (let i = 0; i < 128 * 128; i++) { const v = 128 + (rnd() - 0.5) * 255 * amt; id.data[i * 4] = id.data[i * 4 + 1] = id.data[i * 4 + 2] = v; id.data[i * 4 + 3] = 255; }
    c.putImageData(id, 0, 0);
    ctx.save(); ctx.setTransform(1, 0, 0, 1, 0, 0); ctx.globalCompositeOperation = 'source-atop'; ctx.globalAlpha = 0.5;
    ctx.fillStyle = ctx.createPattern(n, 'repeat'); ctx.globalCompositeOperation = 'multiply';
    /* multiply ignores alpha masks, so restrict by drawing through a copy */
    const copy = G.mkCanvas(W, H), cc = copy.getContext('2d'); cc.drawImage(ctx.canvas, 0, 0);
    cc.globalCompositeOperation = 'source-atop'; cc.globalAlpha = 0.35; cc.fillStyle = cc.createPattern(n, 'repeat'); cc.globalCompositeOperation = 'source-atop';
    cc.globalCompositeOperation = 'multiply'; cc.fillRect(0, 0, W, H);
    cc.globalCompositeOperation = 'destination-in'; cc.globalAlpha = 1; cc.drawImage(ctx.canvas, 0, 0);
    ctx.globalCompositeOperation = 'source-over'; ctx.globalAlpha = 1; ctx.clearRect(0, 0, W, H); ctx.drawImage(copy, 0, 0);
    ctx.restore();
  }

  const PAL = {
    dad: { coat: '#2f5d50', coatDark: '#234539', scarf: '#d9a441', scarfDark: '#a8792a', hat: '#8c2f39', pom: '#f4efe6', skin: '#e9b796', hair: '#3b2a22', legs: '#2c3345', boots: '#3a2b24', mitt: '#d9a441' },
    mum: { coat: '#a63446', coatDark: '#7c2433', scarf: '#f1e3c8', scarfDark: '#c9b891', hat: '#f1e3c8', hatBand: '#e7d3ae', pom: '#fff', skin: '#f0c4a4', hair: '#5a3424', hairLong: true, legs: '#3a3340', boots: '#4a342a', long: true, mitt: '#f1e3c8', button: '#f1e3c8', scarfSide: -1 },
    kid: { coat: '#f0b429', coatDark: '#c58a12', scarf: '#3d7ea6', scarfDark: '#2a5c7c', hat: '#c8323a', pom: '#fff', skin: '#f2c8aa', hair: '#6b4630', legs: '#35507a', boots: '#7a2f2f', wide: 1.12, mitt: '#3d7ea6' },
  };

  function backdropPhoto(ctx, L, W, H, img, o) {
    /* An arch-topped card carrying a softened photo. */
    units(ctx, L, W, H);
    const hw = L.w / 2 - 0.02, top = L.y0 + L.h - 0.02, yc = top - hw;
    ctx.beginPath(); ctx.moveTo(-hw, L.y0); ctx.lineTo(-hw, yc); ctx.arc(0, yc, hw, Math.PI, 0, true); ctx.lineTo(hw, L.y0); ctx.closePath();
    ctx.fillStyle = '#f6f1e6'; ctx.fill(); ctx.save(); ctx.clip();
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    if (img) {
      const s = Math.max(W / img.width, H / img.height) * (o.zoom || 1.0), dw = img.width * s, dh = img.height * s;
      ctx.filter = 'blur(' + (W * 0.004) + 'px) saturate(1.08) brightness(1.06)';
      ctx.drawImage(img, (W - dw) / 2 + (o.dx || 0) * W, (H - dh) / 2 + (o.dy || 0) * H, dw, dh);
      ctx.filter = 'none';
    } else o.paint(ctx, W, H);
    ctx.restore();
    /* a thin cream border, like a printed card */
    units(ctx, L, W, H);
    ctx.beginPath(); ctx.moveTo(-hw, L.y0); ctx.lineTo(-hw, yc); ctx.arc(0, yc, hw, Math.PI, 0, true); ctx.lineTo(hw, L.y0);
    ctx.strokeStyle = '#f6f1e6'; ctx.lineWidth = 0.022; ctx.stroke();
  }
  function duskSky(ctx, W, H, rnd) {
    const g = ctx.createLinearGradient(0, 0, 0, H);
    g.addColorStop(0, '#16296b'); g.addColorStop(0.42, '#2f62b0'); g.addColorStop(0.66, '#7fb0dc'); g.addColorStop(0.8, '#f3c9a8'); g.addColorStop(1, '#f7dcc0');
    ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    for (let i = 0; i < 90; i++) { ctx.globalAlpha = 0.35 + 0.65 * rnd(); disc(ctx, rnd() * W, rnd() * H * 0.55, W * (0.0012 + 0.002 * rnd()), '#fff'); }
    ctx.globalAlpha = 1;
    const mg = ctx.createRadialGradient(W * 0.68, H * 0.2, 0, W * 0.68, H * 0.2, W * 0.16); mg.addColorStop(0, 'rgba(255,250,230,0.55)'); mg.addColorStop(1, 'rgba(255,250,230,0)');
    ctx.fillStyle = mg; ctx.fillRect(0, 0, W, H); disc(ctx, W * 0.68, H * 0.2, W * 0.045, '#fffbe8');
    /* far mountains */
    ctx.fillStyle = '#a9c6e6'; ctx.beginPath(); ctx.moveTo(0, H * 0.78);
    for (let i = 0; i <= 24; i++) ctx.lineTo(W * i / 24, H * (0.7 - 0.1 * Math.abs(Math.sin(i * 1.7)) - 0.05 * Math.sin(i * 0.6)));
    ctx.lineTo(W, H); ctx.lineTo(0, H); ctx.fill();
    ctx.fillStyle = '#dfeaf7'; ctx.beginPath(); ctx.moveTo(0, H * 0.84);
    for (let i = 0; i <= 24; i++) ctx.lineTo(W * i / 24, H * (0.8 - 0.05 * Math.abs(Math.sin(i * 1.1 + 1))));
    ctx.lineTo(W, H); ctx.lineTo(0, H); ctx.fill();
  }

  /* Layers back to front. Each: depth z, rectangle, and what to draw. */
  function makeScene(kind) {
    const gy = (x, z) => G.groundY(x, z) - 0.03;
    const S = { kind, layers: [], lights: [] };
    const back = { z: -0.50, x0: -0.87, y0: -0.72, w: 1.74, h: 1.60, thick: 0.02, paper: true };
    const wings = { z: -0.30, x0: -0.92, y0: -0.72, w: 1.84, h: 1.40, thick: 0.03 };
    const mid = { z: -0.10, x0: -0.95, y0: -0.72, w: 1.90, h: 1.45, thick: 0.035 };
    const fig = { z: 0.14, x0: -0.80, y0: -0.72, w: 1.60, h: 1.40, thick: 0.04, cut: true };
    const front = { z: 0.42, x0: -0.90, y0: -0.72, w: 1.80, h: 1.10, thick: 0.03 };
    if (kind === 'village') {
      back.draw = (ctx, em, W, H, rnd) => backdropPhoto(ctx, back, W, H, null, { paint: (c, w, h) => duskSky(c, w, h, rnd) });
      wings.draw = (ctx, em, W, H) => { units(ctx, wings, W, H);
        const g = wings.z; pine(ctx, -0.66, gy(-0.66, g), 0.78, 0.36, '#2c5f6e', '#eaf2fb'); pine(ctx, -0.44, gy(-0.44, g), 0.52, 0.26, '#356b78', '#eef5fc');
        pine(ctx, 0.70, gy(0.7, g), 0.70, 0.34, '#2c5f6e', '#eaf2fb'); pine(ctx, 0.5, gy(0.5, g), 0.44, 0.22, '#3a7482', '#eef5fc'); pine(ctx, 0.05, gy(0.05, g), 0.36, 0.18, '#447f8c', '#f2f7fd'); };
      mid.draw = (ctx, em, W, H, rnd) => { units(ctx, mid, W, H); if (em) units(em, mid, W, H);
        cottage(ctx, em, -0.40, gy(-0.4, mid.z), 0.46, 0.52, { wall: '#c96f4a', timber: '#5a3324', roof: '#6b3a2a', door: '#3d6b5a' });
        litTree(ctx, em, 0.46, gy(0.46, mid.z), 0.66, 0.40, rnd); };
      front.draw = (ctx, em, W, H) => { units(ctx, front, W, H); if (em) units(em, front, W, H);
        fence(ctx, -0.86, -0.48, gy(-0.6, front.z), 0.15); lampPost(ctx, em, 0.60, gy(0.6, front.z), 0.62); };
      S.lights = [{ pos: [0.60, gy(0.6, 0.42) + 0.52, 0.44], col: [3.2, 2.1, 0.9], r: 0.26 }, { pos: [-0.40, gy(-0.4, -0.1) + 0.13, 0.0], col: [2.4, 1.4, 0.5], r: 0.22 }, { pos: [0.46, gy(0.46, -0.1) + 0.3, 0.02], col: [1.6, 1.2, 0.8], r: 0.26 }];
    } else {
      const img = G.photoImg[kind === 'falls' ? 'photo4' : 'photo7'];
      back.draw = (ctx, em, W, H) => backdropPhoto(ctx, back, W, H, img, kind === 'falls' ? { zoom: 1.0, dx: 0.02 } : { zoom: 1.05, dx: -0.1 });
      wings.draw = (ctx, em, W, H) => { units(ctx, wings, W, H);
        const g = wings.z; pine(ctx, -0.70, gy(-0.7, g), 0.62, 0.30, '#2b5a4a', '#eef4f8'); pine(ctx, 0.72, gy(0.72, g), 0.52, 0.26, '#2b5a4a', '#eef4f8'); };
      if (kind === 'falls') {
        mid.draw = (ctx, em, W, H, rnd) => { units(ctx, mid, W, H); if (em) units(em, mid, W, H); litTree(ctx, em, 0.60, gy(0.6, mid.z), 0.50, 0.30, rnd); };
        S.lights = [{ pos: [0.60, gy(0.6, -0.1) + 0.25, 0.02], col: [1.5, 1.1, 0.7], r: 0.24 }];
      } else {
        mid.draw = (ctx, em, W, H) => { units(ctx, mid, W, H); snowman(ctx, -0.56, gy(-0.56, mid.z), 0.34); };
        front.draw = (ctx, em, W, H) => { units(ctx, front, W, H); if (em) units(em, front, W, H); lampPost(ctx, em, 0.62, gy(0.62, front.z), 0.60); };
        S.lights = [{ pos: [0.62, gy(0.62, 0.42) + 0.5, 0.44], col: [3.0, 2.0, 0.9], r: 0.26 }];
      }
    }
    fig.draw = (ctx, em, W, H, rnd) => {
      const tmp = G.mkCanvas(W, H), t = tmp.getContext('2d'); units(t, fig, W, H);
      const g = fig.z;
      if (kind === 'beach') {
        const y1 = gy(0.1, g), y2 = gy(-0.16, g);
        person(t, 0.12, y1, 0.86, Object.assign({}, PAL.mum, { armL: [-0.03, y1 + 0.37], armR: [0.27, y1 + 0.40] }));
        person(t, -0.17, y2, 0.50, Object.assign({}, PAL.kid, { armR: [-0.03, y2 + 0.37], armL: [-0.30, y2 + 0.42] }));
      } else {
        const y1 = gy(-0.26, g), y2 = gy(0.27, g), y3 = gy(0.0, g);
        person(t, -0.27, y1, 0.92, Object.assign({}, PAL.dad, { armR: [-0.11, y1 + 0.36], armL: [-0.42, y1 + 0.42] }));
        person(t, 0.27, y2, 0.86, Object.assign({}, PAL.mum, { armL: [0.11, y2 + 0.36], armR: [0.42, y2 + 0.40] }));
        person(t, 0.0, y3, 0.48, Object.assign({}, PAL.kid, { armL: [-0.11, y3 + 0.36], armR: [0.11, y3 + 0.36] }));
      }
      grain(t, W, H, 0.22, rnd);
      dieCut(ctx, tmp, W, H, W * 0.008);
    };
    S.layers = [back, wings, mid, fig, front].filter(l => l.draw);
    return S;
  }

  /* What stands round the user's photo in the app: trees behind, a lit tree and a lamp post. */
  G.theatreLayers = function () {
    const W = 512, H = 512, rnd = G.rng(77), gy = (x, z) => G.groundY(x, z) - 0.03;
    const wings = { name: 'wings', z: -0.30, x0: -0.92, y0: -0.72, w: 1.84, h: 1.40, thick: 0.03 };
    const tree = { name: 'tree', z: -0.10, x0: -0.95, y0: -0.72, w: 1.90, h: 1.45, thick: 0.035 };
    const lamp = { name: 'lamp', z: 0.42, x0: -0.90, y0: -0.72, w: 1.80, h: 1.10, thick: 0.03 };
    const draw = {
      wings(c) { const g = wings.z; pine(c, -0.72, gy(-0.72, g), 0.74, 0.34, '#2c5f56', '#eaf2fb'); pine(c, -0.50, gy(-0.5, g), 0.50, 0.25, '#35705f', '#eef5fc');
        pine(c, 0.74, gy(0.74, g), 0.66, 0.32, '#2c5f56', '#eaf2fb'); pine(c, 0.52, gy(0.52, g), 0.44, 0.22, '#3a7866', '#eef5fc'); },
      tree(c, e) { litTree(c, e, 0.62, gy(0.62, tree.z), 0.56, 0.33, rnd); },
      lamp(c, e) { lampPost(c, e, -0.66, gy(-0.66, lamp.z), 0.56); },
    };
    const layers = [wings, tree, lamp].map(L => {
      const color = G.mkCanvas(W, H), glow = G.mkCanvas(W, H), c = color.getContext('2d'), e = glow.getContext('2d');
      units(c, L, W, H); units(e, L, W, H); draw[L.name](c, e);
      const d = c.getImageData(0, 0, W, H).data, tops = new Array(256).fill(-9);
      for (let k = 0; k < 256; k++) { const u = ((k + 0.5) / 128 - 1 - L.x0) / L.w; if (u < 0 || u >= 1) continue; const px = Math.floor(u * W);
        for (let y = 0; y < H; y++) if (d[(y * W + px) * 4 + 3] > 128) { tops[k] = +(L.y0 + L.h * (1 - y / H)).toFixed(4); break; } }
      return Object.assign({ color, glow, tops }, L);
    });
    return { layers, lights: [{ pos: [-0.66, gy(-0.66, 0.42) + 0.47, 0.44], col: [3.0, 2.0, 0.9], r: 0.26 }, { pos: [0.62, gy(0.62, -0.1) + 0.28, 0.02], col: [1.6, 1.2, 0.8], r: 0.25 }] };
  };

  G.sceneKinds = ['village', 'falls', 'beach'];
  G.sceneNames = { village: 'Village', falls: 'Photo: waterfall', beach: 'Photo: river' };
  G.NLAYER = 5;

  /* Draw a scene's layers and upload them. Also returns each layer's top edge for the snow to rest on. */
  G.buildScene = function (kind) {
    const gl = G.gl, W = G.quality.layerW, H = W, S = makeScene(kind), rnd = G.rng(77);
    if (!G.layerTex) {
      const mk = () => G.tex({ target: gl.TEXTURE_2D_ARRAY, w: W, h: H, layers: G.NLAYER, internal: gl.RGBA8, levels: Math.floor(Math.log2(W)) + 1, min: gl.LINEAR_MIPMAP_LINEAR });
      G.layerTex = mk(); G.emisTex = mk();
    }
    const blank = G.mkCanvas(W, H);
    S.tops = [];
    for (let i = 0; i < G.NLAYER; i++) {
      const L = S.layers[i];
      const cv = G.mkCanvas(W, H), ctx = cv.getContext('2d', { willReadFrequently: true }), ev = G.mkCanvas(W, H), em = ev.getContext('2d');
      if (L) L.draw(ctx, em, W, H, rnd);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 1); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, 1);
      gl.bindTexture(gl.TEXTURE_2D_ARRAY, G.layerTex.tex); gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, i, W, H, 1, gl.RGBA, gl.UNSIGNED_BYTE, L ? cv : blank);
      gl.bindTexture(gl.TEXTURE_2D_ARRAY, G.emisTex.tex); gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, i, W, H, 1, gl.RGBA, gl.UNSIGNED_BYTE, L ? ev : blank);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 0); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, 0);
      if (L) {
        /* top edge of the layer's silhouette, per column across x = -1..1 */
        const d = ctx.getImageData(0, 0, W, H).data, top = new Float32Array(256).fill(-9);
        for (let c = 0; c < 256; c++) {
          const x = (c + 0.5) / 256 * 2 - 1, u = (x - L.x0) / L.w; if (u < 0 || u >= 1) continue;
          const px = Math.floor(u * W);
          for (let py = 0; py < H; py++) if (d[(py * W + px) * 4 + 3] > 128) { top[c] = L.y0 + L.h * (1 - py / H); break; }
        }
        S.tops.push(top);
      }
    }
    gl.bindTexture(gl.TEXTURE_2D_ARRAY, G.layerTex.tex); gl.generateMipmap(gl.TEXTURE_2D_ARRAY);
    gl.bindTexture(gl.TEXTURE_2D_ARRAY, G.emisTex.tex); gl.generateMipmap(gl.TEXTURE_2D_ARRAY);
    /* uniforms */
    const n = S.layers.length, z = new Float32Array(G.NLAYER), rect = new Float32Array(G.NLAYER * 4), th = new Float32Array(G.NLAYER);
    S.layers.forEach((L, i) => { z[i] = L.z; rect.set([L.x0, L.y0, L.w, L.h], i * 4); th[i] = L.thick; });
    const pl = new Float32Array(16), plc = new Float32Array(12);
    S.lights.slice(0, 4).forEach((p, i) => { pl.set([p.pos[0], p.pos[1], p.pos[2], p.r], i * 4); plc.set(p.col, i * 3); });
    S.uniforms = { uNLayer: { int: n }, uLz: { v1: z }, uLr: { v4: rect }, uLth: { v1: th }, uPL: { v4: pl }, uPLc: { v3: plc },
      uLayers: G.layerTex, uEmis: G.emisTex, uLayerTexW: W };
    /* terrain: ground, with each layer's top edge as a thin wall the snow can lie on */
    const N = 256, terr = new Float32Array(N * N * 4);
    for (let j = 0; j < N; j++) for (let i = 0; i < N; i++) {
      const x = (i + 0.5) / N * 2 - 1, zz = (j + 0.5) / N * 2 - 1;
      let h = G.groundY(x, zz), isFig = 0;
      S.layers.forEach((L, k) => {
        if (!L.paper && Math.abs(zz - L.z) < L.thick) {
          const t = S.tops[k], t0 = t[i], tl = t[Math.max(i - 2, 0)], tr = t[Math.min(i + 2, 255)];
          if (t0 > h && tl > -8 && tr > -8 && Math.abs(tr - tl) < 0.05) { h = t0; isFig = 1; }
        }
      });
      terr[(j * N + i) * 4] = h; terr[(j * N + i) * 4 + 1] = isFig;
    }
    if (!G.terrTex) G.terrTex = G.tex({ w: N, h: N, internal: gl.RGBA16F, format: gl.RGBA, type: gl.FLOAT, filter: gl.NEAREST });
    gl.bindTexture(gl.TEXTURE_2D, G.terrTex.tex); gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, N, N, gl.RGBA, gl.FLOAT, terr);
    S.uniforms.uTerr = G.terrTex;
    G.scene = S;
    return S;
  };
})();
