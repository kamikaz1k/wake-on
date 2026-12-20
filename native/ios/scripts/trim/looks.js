#!/usr/bin/env node
/* The garland and the tree come in several looks (garland.js and tree.js, `look`). Each is packed
   once into looks/garland-<name>.globe or looks/tree-<name>.globe, outside the app, and the ones
   named in looks/chosen.json are what trim.globe carries.
     node looks.js                                  what there is, and what's chosen
     node looks.js use garland|tree <name>          put that one in the app
     node looks.js pack garland|tree <name> <folder of its renders>
   A tree's file also says where its star and its hooks are (StoryStage reads them from
   trim.globe), and may hold `sceneDetail`, the tree alone and much finer, for zooming in. */
'use strict';
const fs = require('fs'), path = require('path'), zlib = require('zlib'), { execFileSync } = require('child_process');
const ffmpeg = process.env.FFMPEG || '/opt/homebrew/bin/ffmpeg', LOOKS = path.join(__dirname, 'looks');
const trim = path.join(__dirname, '../../Resources/Globes/trim.globe');
const run = args => execFileSync(ffmpeg, ['-v', 'error', '-y', ...args], { maxBuffer: 1 << 30 });

/* A .globe file: its JSON and its parts, still deflated. */
function read(file) {
  const data = fs.readFileSync(file), n = data.readUInt32LE(0), json = JSON.parse(data.subarray(4, 4 + n)), body = data.subarray(4 + n);
  return { json, parts: Object.entries(json.parts).map(([name, p]) => [name, p, body.subarray(p.at, p.at + p.length)]) };
}
function write(file, json, parts) {
  let at = 0; json.parts = {};
  for (const [name, p, z] of parts) { json.parts[name] = Object.assign({}, p, { at, length: z.length }); at += z.length; }
  const text = Buffer.from(JSON.stringify(json)), head = Buffer.alloc(4); head.writeUInt32LE(text.length);
  fs.writeFileSync(file, Buffer.concat([head, text, ...parts.map(p => p[2])]));
}
const chosen = () => JSON.parse(fs.readFileSync(path.join(LOOKS, 'chosen.json'), 'utf8'));
const mine = { garland: n => n.startsWith('garland'), tree: n => n.startsWith('scene') };
/* trim.globe with the chosen garland and tree in it, whatever it had. */
function apply(file = trim) {
  const now = chosen(), t = read(file); let parts = t.parts.filter(([n]) => !mine.garland(n) && !mine.tree(n));
  for (const kind of ['garland', 'tree']) { const l = read(path.join(LOOKS, `${kind}-${now[kind]}.globe`)); parts = parts.concat(l.parts); t.json[kind] = l.json[kind]; }
  t.json.looks = now;
  write(file, t.json, parts);
  console.log(file, (fs.statSync(file).size / 1e6).toFixed(2), 'MB', JSON.stringify(now));
  for (const [k, v] of parts) console.log(' ', k, v.w + 'x' + v.h, (v.length / 1e3).toFixed(0), 'kB');
}

module.exports = renders => {
  /* A PNG as bytes, `channels` each, scaled to `w` wide. */
  function pixels(file, w, channels = 4) {
    const probe = execFileSync(ffmpeg.replace(/ffmpeg$/, 'ffprobe'), ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file]).toString().trim().split(',').map(Number);
    const h = Math.round(probe[1] * w / probe[0]);
    return { w, h, data: run(['-i', file, '-vf', `scale=${w}:${h}:flags=lanczos`, '-f', 'rawvideo', '-pix_fmt', channels === 4 ? 'rgba' : 'rgb24', '-']) };
  }
  function jpeg(rgb, w, h, q) {
    const tmp = path.join(renders, 'pack.rgb'); fs.writeFileSync(tmp, rgb);
    const data = run(['-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', `${w}x${h}`, '-i', tmp, '-q:v', String(q), '-pix_fmt', 'yuvj444p', '-f', 'mjpeg', '-']); fs.unlinkSync(tmp); return data;
  }
  /* Light spreads a little in a lens: a soft copy added to itself. */
  function bloom(v, w, h, radius, amount, wrap) {
    // `wrap`: the picture repeats sideways, and so must its glow.
    if (wrap) { const wide = new Float32Array((w + 2 * w) * h); for (let y = 0; y < h; y++) for (let x = 0; x < 3 * w; x++) wide[y * 3 * w + x] = v[y * w + x % w];
      const all = bloom(wide, 3 * w, h, radius, amount, false); return v.map((_, i) => all[Math.floor(i / w) * 3 * w + w + i % w]); }
    const a = Float32Array.from(v), b = new Float32Array(a.length);
    for (let pass = 0; pass < 3; pass++) {
      for (let y = 0; y < h; y++) { let s = 0; for (let x = -radius; x < w; x++) { if (x + radius < w) s += a[y * w + x + radius]; if (x - radius - 1 >= 0) s -= a[y * w + x - radius - 1]; if (x >= 0) b[y * w + x] = s / (2 * radius + 1); } }
      for (let x = 0; x < w; x++) { let s = 0; for (let y = -radius; y < h; y++) { if (y + radius < h) s += b[(y + radius) * w + x]; if (y - radius - 1 >= 0) s -= b[(y - radius - 1) * w + x]; if (y >= 0) a[y * w + x] = s / (2 * radius + 1); } }
    }
    return v.map((x, i) => x + amount * a[i]);
  }
  /* Three renders, each of every third bulb alone, as the red, green and blue of one picture. */
  function lights(files, w, gain, glow, wrap, cast = 1) {
    // `cast`: with many bulbs, how much of what they light is kept; the bulbs themselves stay as bright.
    const tone = v => cast * v + (1 - cast) * v ** 5;
    let h = 0; const planes = files.map(f => { const p = pixels(f, w, 3); h = p.h; const v = new Float32Array(w * h); for (let i = 0; i < w * h; i++) v[i] = gain * tone((0.35 * p.data[i * 3] + 0.5 * p.data[i * 3 + 1] + 0.15 * p.data[i * 3 + 2]) / 255); return bloom(v, w, h, glow, 0.75, wrap); });
    const rgb = Buffer.alloc(w * h * 3);
    for (let i = 0; i < w * h; i++) for (let c = 0; c < 3; c++) rgb[i * 3 + c] = Math.round(255 * Math.min(1, planes[c % planes.length][i]));
    return { w, h, data: jpeg(rgb, w, h, 4) };
  }


  /* Out of focus: every point spread evenly over a disc `radius` pixels across its half, as a lens
     does, in light and not in stored colours, so a lamp opens into a disc. `data`: `n` bytes a
     pixel, colours already times their cover; it repeats sideways. */
  function lens(data, w, h, n, radius) {
    const light = new Float32Array(w * h * n), out = new Float32Array(w * h * n), at = [];
    for (let i = 0; i < w * h; i++) for (let c = 0; c < n; c++) light[i * n + c] = n === 4 && c === 3 ? data[i * 4 + 3] / 255 : Math.pow(data[i * n + c] / 255, 2.2);
    for (let dy = -Math.ceil(radius); dy <= Math.ceil(radius); dy++) for (let dx = -Math.ceil(radius); dx <= Math.ceil(radius); dx++) { const k = Math.min(1, Math.max(0, radius + 0.5 - Math.hypot(dx, dy))); if (k > 0) at.push([dx, dy, k]); }
    const sum = at.reduce((s, a) => s + a[2], 0);
    for (const [dx, dy, k] of at) for (let y = Math.max(0, -dy); y < Math.min(h, h - dy); y++) for (let x = 0; x < w; x++) {
      const from = ((y + dy) * w + (x + dx + w) % w) * n, to = (y * w + x) * n; for (let c = 0; c < n; c++) out[to + c] += light[from + c] * k / sum; }
    return Buffer.from(out.map((v, i) => Math.round(255 * (n === 4 && i % 4 === 3 ? v : Math.pow(v, 1 / 2.2)))));
  }

  const r = f => path.join(renders, f);
  function pack(kind, name) {
    const parts = [], put = (n, data, w, h) => parts.push([n, { bytes: data.length, w, h, scale: 1 }, zlib.deflateRawSync(data, { level: 9 })]), json = {};
    if (kind === 'garland') {
      // The garland: colour over black, and how much of it there is; the light that catches its edge
      // from behind; its lamps. And all of it again out of focus, for the strand that hangs further off.
      { const g = pixels(r('garland-base.png'), 2048), rgb = Buffer.alloc(g.w * g.h * 3), alpha = Buffer.alloc(g.w * g.h);
        for (let i = 0; i < g.w * g.h; i++) { const a = g.data[i * 4 + 3]; alpha[i] = a; for (let c = 0; c < 3; c++) rgb[i * 3 + c] = Math.round(g.data[i * 4 + c] * a / 255); }
        put('garland', jpeg(rgb, g.w, g.h, 3), g.w, g.h); put('garlandAlpha', alpha, g.w, g.h);
        const rim = pixels(r('garland-rim.png'), 2048), edge = Buffer.alloc(g.w * g.h * 3);
        for (let i = 0; i < g.w * g.h; i++) for (let c = 0; c < 3; c++) edge[i * 3 + c] = Math.round(rim.data[i * 4 + c] * rim.data[i * 4 + 3] / 255);
        put('garlandRim', jpeg(edge, g.w, g.h, 4), g.w, g.h);
        const l = lights(['a', 'b', 'c'].map(k => r(`garland-light-${k}.png`)), 1024, 1.25, 6, true, g.h / g.w > 0.5 ? 0.36 : 1); put('garlandLights', l.data, l.w, l.h);
        // Deeper than a plain swag: a dressed one (arrange.js). How low it reaches, from the middle of the
        // page out, both halves together, in screen widths: what hangs keeps clear of it.
        if (g.h / g.w > 0.5) { const under = []; for (let k = 0; k <= 50; k++) { let low = 0; for (const side of [-1, 1]) { const x = Math.min(g.w - 1, Math.max(0, Math.round((0.5 + side * k / 100 / 1.15) * g.w))); for (let y = g.h - 1; y > low; y--) if (alpha[y * g.w + x] > 100) { low = y; break; } } under.push(+(low / g.w * 1.15).toFixed(3)); }
          json.garland = { shape: g.h / g.w, under }; }
        // Half the size will do. As far out of focus as StoryStage hangs it (`far`): the disc's radius
        // in screen widths, on a picture that is 1.15 of them wide at the garland and 1 / far of that there.
        const FAR = 1.30, APERTURE = 0.045, W = 1024, radius = APERTURE * (FAR - 1) / FAR * W * FAR / 1.15;
        const small = pixels(r('garland-base.png'), W), both = Buffer.alloc(W * small.h * 4), rimSmall = pixels(r('garland-rim.png'), W);
        // With the light from behind already in it, in a plain warm white: it's nearer the room.
        for (let i = 0; i < W * small.h; i++) { const a = small.data[i * 4 + 3]; both[i * 4 + 3] = a; for (let c = 0; c < 3; c++) both[i * 4 + c] = Math.min(255, Math.round(small.data[i * 4 + c] * a / 255 * 0.8 + 0.5 * rimSmall.data[i * 4 + c] * rimSmall.data[i * 4 + 3] / 255)); }
        const soft = lens(both, W, small.h, 4, radius), farRGB = Buffer.alloc(W * small.h * 3), farAlpha = Buffer.alloc(W * small.h);
        for (let i = 0; i < W * small.h; i++) { farAlpha[i] = soft[i * 4 + 3]; for (let c = 0; c < 3; c++) farRGB[i * 3 + c] = soft[i * 4 + c]; }
        put('garlandFar', jpeg(farRGB, W, small.h, 3), W, small.h); put('garlandFarAlpha', farAlpha, W, small.h);
        const tmp = path.join(renders, 'pack.jpg'); fs.writeFileSync(tmp, l.data);
        const lit = run(['-i', tmp, '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-']), litSoft = lens(lit, l.w, l.h, 3, radius);
        fs.unlinkSync(tmp); put('garlandFarLights', jpeg(litSoft, l.w, l.h, 3), l.w, l.h);
        console.log('StoryStage: the far strand', FAR, 'its discs', radius.toFixed(1), 'px'); }

    } else {
      json.tree = JSON.parse(fs.readFileSync(path.join(LOOKS, `tree-${name}.json`), 'utf8'));
      const t = pixels(r('tree-base.png'), 1440, 3); put('scene', jpeg(t.data, t.w, t.h, 3), t.w, t.h);
      // As fine as the picture: zoomed in, its lamps must still be where the tree's bulbs are.
      const l = lights(['a', 'b', 'c'].map(k => r(`tree-light-${k}.png`)), 1440, 1.3, 10, false, json.tree.bulbs > 150 ? 0.38 : 1); put('sceneLights', l.data, l.w, l.h);
      const s = lights([r('tree-star.png')], 720, 0.55, 9); put('sceneStar', s.data, s.w, s.h);
      if (fs.existsSync(r('tree-detail.png'))) { const d = pixels(r('tree-detail.png'), 3840, 3); put('sceneDetail', jpeg(d.data, d.w, d.h, 4), d.w, d.h); }
    }
    const file = path.join(LOOKS, `${kind}-${name}.globe`);
    write(file, json, parts);
    console.log(file, (fs.statSync(file).size / 1e6).toFixed(2), 'MB');
    for (const [k, v, z] of parts) console.log(' ', k, v.w + 'x' + v.h, (z.length / 1e3).toFixed(0), 'kB');
  }
  return { pixels, jpeg, lights, apply, pack };
};

if (require.main === module) {
  const [verb, kind, name, folder] = process.argv.slice(2);
  if (verb === 'tops') {
    // What can stand at the top of the tree (toppers.js): `node looks.js tops <folder>`.
    const { pixels, jpeg } = module.exports(kind), t = read(trim), parts = t.parts.filter(([n]) => !n.startsWith('top-'));
    for (const n of ['gold', 'starlight', 'bow']) {
      const p = pixels(path.join(kind, `topper-${n}.png`), 512), rgb = Buffer.alloc(p.w * p.h * 3), a = Buffer.alloc(p.w * p.h);
      for (let i = 0; i < p.w * p.h; i++) { a[i] = p.data[i * 4 + 3]; for (let c = 0; c < 3; c++) rgb[i * 3 + c] = Math.round(p.data[i * 4 + c] * a[i] / 255); }
      for (const [name, data] of [['top-' + n, jpeg(rgb, p.w, p.h, 2)], ['top-' + n + '-alpha', a]]) parts.push([name, { bytes: data.length, w: p.w, h: p.h, scale: 1 }, zlib.deflateRawSync(data, { level: 9 })]);
    }
    write(trim, t.json, parts); console.log(trim, (fs.statSync(trim).size / 1e6).toFixed(2), 'MB');
  } else if (verb === 'pack') module.exports(folder).pack(kind, name);
  else if (verb === 'use') {
    if (!fs.existsSync(path.join(LOOKS, `${kind}-${name}.globe`))) { console.error('no such look:', kind, name); process.exit(1); }
    fs.writeFileSync(path.join(LOOKS, 'chosen.json'), JSON.stringify(Object.assign(chosen(), { [kind]: name })) + '\n');
    apply();
  } else {
    const now = chosen();
    for (const f of fs.readdirSync(LOOKS).filter(f => f.endsWith('.globe')).sort()) { const [k, n] = f.replace('.globe', '').split('-'); console.log(now[k] === n ? '*' : ' ', k, n, (fs.statSync(path.join(LOOKS, f)).size / 1e6).toFixed(2), 'MB', read(path.join(LOOKS, f)).json.parts.sceneDetail ? '(with detail for zooming)' : ''); }
  }
}
