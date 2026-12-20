/* The room behind the snow globe, as the book's camera sees it: far out of focus. One room, dressed
   four ways (a style each), path-traced through the lens `StoryLens` describes, for trim.sh.
   Metres; x along the garland (the way the pages go), y away from the reader, z up. The camera
   stands at the middle of its walk and looks straight down the room; the plate is wide enough for
   every page. Two plates: the far wall with what stands against it, and what stands in the
   middle of the room (a lit tree, a chair and a lamp, a table), clear where there's nothing.
   Small lamps aren't in the plates: they light the room, and the app draws each as the disc the
   lens makes of it, so the list of them is written beside the plates.
   params: out (folder), style (ormolu, hearth, palace, delft), samples, percentage.
   Renders room-<style>-wall.exr and -mid.exr (linear light), writes room-<style>.json. */
import bpy from 'bpy';
import { rng, add, mul, Shape, material, needles, ramp, greens, wood, cycles, fir } from './fir.js';

/* The camera, as StoryLens and GlobeScene have it: a screen width is 0.36 m where the garland
   hangs, 1.42 m away; a point endlessly far spreads to a disc 0.045 screen widths in radius. */
const LENS = { width: 0.36, focus: 1.42, aperture: 0.045, eye: 1.15 };
/* The plate: tangents of the angles it spans, and where the camera stood. */
const PLATE = { x: 0.72, top: 0.20, bottom: -0.24, at: 2.7, wall: 8.5, mid: 4.8, pixels: 2400 };

const STYLES = {
  // Gilded rococo: umber damask, gilt mouldings, candlelight, the last blue of dusk in the window.
  ormolu: { wall: [0.30, 0.15, 0.07], dado: [0.16, 0.08, 0.04], trim: [0.85, 0.60, 0.25], gilt: 1, floor: [0.05, 0.03, 0.02], cloth: [0.22, 0.035, 0.03],
            sky: [[0.10, 0.18, 0.50], 0.7], daylight: [[0.45, 0.6, 1.0], 18], fire: 1.2, lamp: 55, ceiling: 20, bulbs: [[1, 0.66, 0.30], [1, 0.72, 0.38], [1, 0.58, 0.24]], bulb: 0.9,
            balls: [[0.80, 0.50, 0.12], [0.55, 0.03, 0.03], [0.80, 0.50, 0.12], [0.85, 0.75, 0.55]], world: [[0.5, 0.35, 0.2], 0.012] },
  // Walnut panelling, a fire in the grate, a reading lamp, old coloured bulbs among the warm ones.
  hearth: { wall: [0.13, 0.062, 0.028], dado: [0.09, 0.042, 0.02], trim: [0.11, 0.05, 0.022], gilt: 0, floor: [0.05, 0.028, 0.015], cloth: [0.10, 0.16, 0.08],
            sky: [[0.06, 0.10, 0.30], 0.8], daylight: [[0.4, 0.55, 1.0], 10], fire: 2.5, lamp: 90, ceiling: 14, bulbs: [[1, 0.62, 0.26], [1, 0.70, 0.34], [1, 0.62, 0.26], [1, 0.66, 0.30], [1, 0.70, 0.34], [1, 0.20, 0.10], [0.35, 0.85, 0.35], [1, 0.74, 0.2]], bulb: 1.0,
            balls: [[0.55, 0.03, 0.03], [0.80, 0.50, 0.12], [0.50, 0.25, 0.08], [0.10, 0.30, 0.10]], world: [[0.5, 0.3, 0.15], 0.010] },
  // Midnight blue and silver, moonlight through a tall window, cold white lights with a few warm.
  palace: { wall: [0.035, 0.055, 0.16], dado: [0.02, 0.03, 0.09], trim: [0.75, 0.78, 0.85], gilt: 1, floor: [0.02, 0.025, 0.05], cloth: [0.04, 0.06, 0.22],
            sky: [[0.20, 0.32, 0.75], 0.9], daylight: [[0.5, 0.65, 1.0], 45], fire: 0.25, lamp: 30, ceiling: 10, bulbs: [[0.80, 0.90, 1], [0.86, 0.93, 1], [0.62, 0.78, 1], [0.80, 0.90, 1], [1, 0.78, 0.5]], bulb: 0.9,
            balls: [[0.75, 0.78, 0.85], [0.10, 0.18, 0.55], [0.75, 0.78, 0.85], [0.45, 0.6, 0.85]], world: [[0.3, 0.4, 0.8], 0.012] },
  // Porcelain: a pale room by day, the window blown out white, the lights only just showing.
  delft: { wall: [0.72, 0.69, 0.63], dado: [0.78, 0.76, 0.72], trim: [0.85, 0.84, 0.80], gilt: 0, floor: [0.42, 0.33, 0.24], cloth: [0.80, 0.82, 0.86],
           sky: [[0.9, 0.95, 1.0], 4.5], daylight: [[1.0, 0.98, 0.94], 420], fire: 0, lamp: 25, ceiling: 40, bulbs: [[1, 0.74, 0.42], [1, 0.80, 0.52], [1, 0.70, 0.36]], bulb: 1.0,
           balls: [[0.85, 0.86, 0.88], [0.12, 0.22, 0.55], [0.85, 0.86, 0.88], [0.80, 0.55, 0.20]], world: [[0.9, 0.95, 1.0], 0.10] },
};
const style = STYLES[params.style], id = params.style, R = rng(301);
const pct = params.percentage || 100, W = PLATE.pixels, H = 2 * Math.round(W * (PLATE.top - PLATE.bottom) / (2 * PLATE.x) / 2);
await ba.session.reset({ width: W, height: H, fps: 24 });
const scene = cycles(W, H, params.samples || 256);
scene.render.image_settings.file_format = 'OPEN_EXR'; scene.render.image_settings.color_depth = '32'; scene.render.image_settings.exr_codec = 'ZIP';
scene.cycles.sample_clamp_indirect = 6; scene.cycles.max_bounces = 6;

const plain = (name, c, o = {}) => material(name, [['b', 'ShaderNodeBsdfPrincipled', {}, Object.assign({ 'Base Color': [...c, 1], Roughness: 0.6 }, o)], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const glowing = (name, c, power) => material(name, [['e', 'ShaderNodeEmission', {}, { Color: [...c, 1], Strength: power }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'e.Emission' }]]);
/* Paint or panelling that isn't one flat colour: cloudy, and darker by turns. */
const mottled = (name, c, scale, rough = 0.6) => material(name, [
  ['n', 'ShaderNodeTexNoise', {}, { Scale: scale, Detail: 5 }],
  ['k', 'ShaderNodeMapRange', {}, { Value: 'n.Fac', 'From Min': 0.3, 'From Max': 0.7, 'To Min': 0.6, 'To Max': 1.25 }],
  ['c', 'ShaderNodeMix', { data_type: 'RGBA', blend_type: 'MULTIPLY' }, { Factor: 1, A: [...c, 1], B: 'k.Result' }],
  ['b', 'ShaderNodeBsdfPrincipled', {}, { 'Base Color': 'c.Result', Roughness: rough }], ['out', 'ShaderNodeOutputMaterial', {}, { Surface: 'b.BSDF' }]]);
const M = {
  wall: mottled('Wall', style.wall, 1.3), dado: mottled('Dado', style.dado, 2.5, 0.45), floor: plain('Floor', style.floor, { Roughness: 0.35 }),
  trim: plain('Trim', style.trim, style.gilt ? { Metallic: 1, Roughness: 0.32 } : { Roughness: 0.4 }), dark: plain('Dark', [0.012, 0.01, 0.01]),
  cloth: plain('Cloth', style.cloth, { Roughness: 0.9, 'Sheen Weight': 0.5 }), wood: plain('Timber', [0.10, 0.05, 0.025], { Roughness: 0.4 }),
  sky: glowing('Sky', style.sky[0], style.sky[1]), fire: glowing('Fire', [1, 0.30, 0.05], style.fire * 2.5), shade: glowing('Shade', [1, 0.60, 0.28], style.lamp * 0.07),
  sconce: glowing('Sconce', [1, 0.66, 0.34], style.lamp * 0.10), wax: plain('Wax', [0.85, 0.78, 0.62], { 'Subsurface Weight': 0.4 }), mirror: plain('Mirror', [0.9, 0.9, 0.9], { Metallic: 1, Roughness: 0.04 }),
  green: plain('Green', [0.012, 0.045, 0.02], { Roughness: 0.5 }), red: plain('Red', [0.45, 0.03, 0.03], { Roughness: 0.8 }),
};
const layers = { wall: [], mid: [] };
function box(layer, name, lo, hi, mat) {
  bpy.ops.mesh.primitive_cube_add({ size: 1, location: [(lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2] });
  const ob = bpy.context.active_object; ob.scale = [hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]]; ob.name = name; ob.data.materials.append(mat);
  if (layer) layers[layer].push(ob);
  return ob;
}
function ball(layer, name, P, r, mat, scale = [1, 1, 1]) {
  bpy.ops.mesh.primitive_uv_sphere_add({ radius: r, segments: 20, ring_count: 10, location: P });
  const ob = bpy.context.active_object; ob.scale = scale; ob.name = name; ob.data.shade_smooth(); ob.data.materials.append(mat);
  if (layer) layers[layer].push(ob);
  return ob;
}
function post(layer, name, P, r, h, mat, top = r) {
  bpy.ops.mesh.primitive_cone_add({ vertices: 20, radius1: r, radius2: top, depth: h, location: [P[0], P[1], P[2] + h / 2] });
  const ob = bpy.context.active_object; ob.name = name; ob.data.shade_smooth(); ob.data.materials.append(mat);
  if (layer) layers[layer].push(ob);
  return ob;
}
/* A lamp that lights the room without being seen itself. */
function lamp(name, kind, P, power, color, size = 0.05, rot) {
  const l = bpy.data.lights.new(name, kind); l.energy = power; l.color = color;
  if (kind === 'AREA') l.size = size; else l.shadow_soft_size = size;
  const ob = bpy.data.objects.new(name, l); scene.collection.objects.link(ob); ob.location = P; if (rot) ob.rotation_euler = rot;
  ob.visible_camera = false;
  return ob;
}
/* The small lamps the app draws: where, how bright (1: a fairy light), what colour, which plate
   they go by, and how much of the disc something in front cuts off. */
const lights = [];
function light(layer, P, color, power, cut = 0) {
  lights.push({ p: P.map(v => +v.toFixed(3)), c: color.map(v => +v.toFixed(3)), w: +power.toFixed(3), layer: layer === 'mid' ? 1 : 0, cut: +cut.toFixed(2) });
  lamp('L' + lights.length, 'POINT', P, style.bulb * power * 0.5, color, 0.01);
}
const bulbColor = () => style.bulbs[Math.floor(R() * style.bulbs.length)];
const candle = [1, 0.50, 0.16];

// MARK: The shell
const back = PLATE.wall;
box('wall', 'Back', [-4, back, 0], [10, back + 0.1, 3.4], M.wall);
box(null, 'Floor', [-4, -4, -0.1], [10, back, 0], M.floor);
box(null, 'Ceiling', [-4, -4, 3.4], [10, back, 3.5], plain('Ceiling', style.wall.map(v => Math.min(0.8, v * 1.6 + 0.1))));
box(null, 'Left', [-4.1, -4, 0], [-4, back, 3.4], M.wall); box(null, 'Right', [10, -4, 0], [10.1, back, 3.4], M.wall); box(null, 'Behind', [-4, -4.1, 0], [10, -4, 3.4], M.wall);
// Panelling to the height of a chair's back: a rail, raised fields, a skirting.
box('wall', 'DadoField', [-4, back - 0.02, 0], [10, back, 0.95], M.dado);
box('wall', 'Rail', [-4, back - 0.06, 0.95], [10, back, 1.02], M.trim); box('wall', 'Skirting', [-4, back - 0.05, 0], [10, back, 0.16], M.trim);
for (let x = -3.8; x < 9.8; x += 0.8) { box('wall', 'Stile' + x.toFixed(1), [x, back - 0.035, 0.16], [x + 0.09, back, 0.95], M.trim); }
// Tall fields above it.
for (let x = -3.8; x < 9.8; x += 1.6) for (const [a, b] of [[0.0, 0.035], [1.5, 1.535]]) box('wall', 'Field' + x.toFixed(1) + a, [x + a, back - 0.03, 1.12], [x + b, back, 2.9], M.trim);
box('wall', 'Cornice', [-4, back - 0.12, 3.0], [10, back, 3.4], M.trim);

// MARK: Against the far wall
// Shelves of books at the left.
{ const x0 = -1.6, x1 = 0.25, y0 = back - 0.32;
  box('wall', 'CaseBack', [x0, back - 0.03, 0], [x1, back, 2.3], M.dark); box('wall', 'CaseL', [x0 - 0.05, y0, 0], [x0, back, 2.35], M.wood); box('wall', 'CaseR', [x1, y0, 0], [x1 + 0.05, back, 2.35], M.wood);
  const spines = [[0.30, 0.05, 0.04], [0.05, 0.10, 0.20], [0.25, 0.18, 0.08], [0.06, 0.14, 0.08], [0.35, 0.28, 0.18], [0.15, 0.04, 0.08]].map((c, i) => plain('Spine' + i, c, { Roughness: 0.5 }));
  for (let z = 0.1; z < 2.3; z += 0.36) {
    box('wall', 'Shelf' + z.toFixed(1), [x0, y0, z - 0.03], [x1, back, z], M.wood);
    for (let x = x0 + 0.02; x < x1 - 0.05;) { const w = 0.025 + 0.04 * R(), h = 0.2 + 0.1 * R(); if (R() < 0.85) box('wall', 'Book', [x, y0 + 0.04 + 0.05 * R(), z], [x + w, back - 0.03, z + h], spines[Math.floor(R() * spines.length)]); x += w + 0.004; }
  }
  // A string of lights along its top and down one side.
  for (let i = 0; i < 16; i++) { const t = i / 15; light('wall', [x0 + (x1 - x0) * t, y0 - 0.03, 2.3 - 0.10 * Math.sin(Math.PI * ((t * 3) % 1)) + 0.02 * (R() - 0.5)], bulbColor(), 0.8 + 0.5 * R()); }
  for (let i = 0; i < 6; i++) light('wall', [x1 + 0.03 + 0.05 * (R() - 0.5), y0 - 0.03, 2.2 - i * 0.2 - 0.08 * R()], bulbColor(), 0.8 + 0.5 * R()); }
// A picture.
box('wall', 'PictureFrame', [0.62, back - 0.06, 1.33], [1.42, back, 1.97], M.trim); box('wall', 'Picture', [0.68, back - 0.07, 1.39], [1.36, back - 0.05, 1.91], plain('Canvas', [0.10, 0.12, 0.10], { Roughness: 0.3 }));
// The window: sky, glazing bars, curtains, a pelmet; lights hung in it like icicles.
{ const x0 = 1.95, x1 = 3.15, z0 = 0.85, z1 = id === 'palace' ? 2.9 : 2.55;
  box('wall', 'Sky', [x0, back - 0.01, z0], [x1, back + 0.005, z1], M.sky);
  for (const x of [x0 - 0.08, x1]) box('wall', 'Jamb' + x, [x, back - 0.10, z0 - 0.08], [x + 0.08, back, z1 + 0.08], M.trim);
  box('wall', 'Sill', [x0 - 0.12, back - 0.16, z0 - 0.08], [x1 + 0.12, back, z0], M.trim); box('wall', 'Head', [x0 - 0.08, back - 0.10, z1], [x1 + 0.08, back, z1 + 0.08], M.trim);
  box('wall', 'Mullion', [(x0 + x1) / 2 - 0.03, back - 0.06, z0], [(x0 + x1) / 2 + 0.03, back, z1], M.trim);
  for (let z = z0 + 0.55; z < z1 - 0.2; z += 0.55) box('wall', 'Bar' + z.toFixed(1), [x0, back - 0.05, z - 0.02], [x1, back, z + 0.02], M.trim);
  for (const [a, b] of [[x0 - 0.45, x0 + 0.05], [x1 - 0.05, x1 + 0.45]]) for (let x = a; x < b - 0.01; x += 0.1) post('wall', 'Curtain', [x + 0.05, back - 0.22 + 0.04 * Math.sin(x * 40), 0.02], 0.06, z1 + 0.15, M.cloth);
  box('wall', 'Pelmet', [x0 - 0.5, back - 0.32, z1 + 0.05], [x1 + 0.5, back, z1 + 0.33], M.cloth);
  lamp('Daylight', 'AREA', [(x0 + x1) / 2, back - 0.4, (z0 + z1) / 2], style.daylight[1], style.daylight[0], 1.2, [-Math.PI / 2, 0, 0]);
  for (let i = 0; i < 11; i++) { const x = x0 + 0.04 + (x1 - x0 - 0.08) * i / 10, drop = 1 + Math.floor(R() * 3) + (i % 3 === 0 ? 2 : 0);
    for (let k = 0; k < drop; k++) light('wall', [x + 0.012 * (R() - 0.5), back - 0.2, z1 - 0.06 - k * 0.13 - 0.03 * R()], bulbColor(), 0.7 + 0.5 * R()); }
  // Lamps far outside, seen through it.
  for (let i = 0; i < 5; i++) { const y = 22 + 20 * R(), k = y / back, u = 0.1 + 0.8 * R(), v = 0.08 + 0.5 * R();
    light('wall', [PLATE.at + (x0 + (x1 - x0) * u - PLATE.at) * k, y, LENS.eye + (z0 + (z1 - z0) * v - LENS.eye) * k], i % 3 === 0 ? [0.75, 0.85, 1] : [1, 0.66, 0.34], 0.10 * (0.5 + R()) * k * k * (id === 'delft' ? 0 : 1)); } }
// Lamps on the wall.
for (const x of [1.62, 3.62]) { ball('wall', 'SconceShade', [x, back - 0.16, 1.78], 0.07, M.sconce, [1, 1, 1.25]); box('wall', 'SconceArm', [x - 0.015, back - 0.16, 1.62], [x + 0.015, back, 1.66], M.trim); lamp('SconceLight' + x, 'POINT', [x, back - 0.3, 1.8], style.lamp * 0.25, [1, 0.62, 0.3], 0.07); }
// The fireplace: a surround and its shelf, a fire, a mirror over it, fir and lights along the shelf, candles.
{ const x0 = 4.3, x1 = 5.9, y0 = back - 0.34, stone = plain('Stone', style.gilt || id === 'delft' ? [0.62, 0.58, 0.52] : [0.10, 0.05, 0.025], { Roughness: 0.35 });
  box('wall', 'JambL', [x0, y0 + 0.06, 0], [x0 + 0.26, back, 1.12], stone); box('wall', 'JambR', [x1 - 0.26, y0 + 0.06, 0], [x1, back, 1.12], stone);
  box('wall', 'Lintel', [x0, y0 + 0.06, 0.90], [x1, back, 1.12], stone); box('wall', 'Shelf', [x0 - 0.08, y0 - 0.04, 1.12], [x1 + 0.08, back, 1.19], stone);
  box('wall', 'Firebox', [x0 + 0.26, back - 0.03, 0], [x1 - 0.26, back, 0.90], M.dark);
  if (style.fire > 0) { for (let i = 0; i < 6; i++) ball('wall', 'Flame' + i, [x0 + 0.5 + 0.12 * i + 0.04 * R(), back - 0.12, 0.10 + 0.10 * R()], 0.07 + 0.05 * R(), M.fire, [0.8, 0.3, 1.5 + 1.5 * R()]);
    lamp('Firelight', 'AREA', [(x0 + x1) / 2, back - 0.5, 0.3], style.fire * 14, [1, 0.36, 0.08], 0.7, [-Math.PI / 2, 0, 0]); }
  box('wall', 'MirrorFrame', [x0 + 0.22, back - 0.07, 1.40], [x1 - 0.22, back, 2.42], M.trim); box('wall', 'Mirror', [x0 + 0.30, back - 0.08, 1.48], [x1 - 0.30, back - 0.06, 2.34], M.mirror);
  for (let x = x0 - 0.05; x < x1 + 0.05; x += 0.07) ball('wall', 'Fir', [x, y0 - 0.02 + 0.03 * R(), 1.20 + 0.03 * R() - 0.10 * Math.pow(Math.abs((x - (x0 + x1) / 2) / 0.85), 6)], 0.06 + 0.03 * R(), M.green, [1.2, 0.8, 0.7]);
  for (let i = 0; i < 30; i++) { const x = x0 - 0.1 + (x1 - x0 + 0.2) * (i + 0.6 * R()) / 30, end = Math.pow(Math.abs((x - (x0 + x1) / 2) / 0.9), 6);
    light('wall', [x, y0 - 0.09, 1.22 + 0.09 * (R() - 0.3) - 0.5 * Math.min(end, 1)], bulbColor(), 0.75 + 0.5 * R(), R() < 0.15 ? 0.1 + 0.25 * R() : 0); }
  [[x0 + 0.20, 0.30], [x0 + 0.36, 0.22], [x1 - 0.42, 0.20], [x1 - 0.24, 0.33], [x1 - 0.10, 0.24]].forEach(([x, h], i) => { post('wall', 'Candle' + i, [x, y0 + 0.08, 1.19], 0.016, h, M.wax); light('wall', [x, y0 + 0.08, 1.19 + h + 0.025], candle, 5 + 2 * R()); });
  if (id === 'hearth') for (let i = 0; i < 3; i++) box('wall', 'Stocking' + i, [x0 + 0.35 + i * 0.36, y0 - 0.05, 0.72], [x0 + 0.49 + i * 0.36, y0 - 0.02, 1.12], i === 1 ? M.cloth : M.red); }
// A door at the far end, ajar on a lit hall.
box('wall', 'DoorFrame', [6.55, back - 0.08, 0], [7.65, back, 2.25], M.trim); box('wall', 'Hall', [6.63, back - 0.09, 0], [7.57, back - 0.07, 2.17], glowing('Hall', [1, 0.72, 0.42], style.lamp * 0.012 + (id === 'delft' ? 2 : 0)));
box('wall', 'Door', [6.63, back - 0.75, 0], [6.68, back - 0.07, 2.17], M.wood);

// MARK: In the middle of the room
const mid = PLATE.mid;
// The tree, taller than the room shows, with lights on the side we see, glass balls, parcels under it.
{ const bark = wood(), green = needles(0.12, 9), o = { density: 520, flat: 0.55, needle: 0.024, width: 0.0026, stem: 0.002, every: 0.024 };
  ramp(green, greens.map(([at, c]) => [at, mul(c, 1.3)]));
  const sprays = [];
  for (let i = 0; i < 4; i++) { const s = new Shape(); s.spray(rng(70 + i), 0.19 + 0.02 * i, o); const ob = await s.upload('Spray' + i, [green, bark]); ob.hide_render = true; sprays.push(ob.data); }
  const tree = fir(rng(31), sprays, 2.0, 'T'), timber = await tree.timber.upload('Timber', [bark]);
  const stand = bpy.data.objects.new('TreeStand', null); scene.collection.objects.link(stand);
  const k = 1.3, at = [0.9, mid + 0.25, 0.12]; stand.location = at; stand.scale = [k, k, k];
  for (const ob of [...tree.objects, timber]) { ob.parent = stand; layers.mid.push(ob); }
  const put = P => [at[0] + k * P[0], at[1] + k * P[1], at[2] + k * P[2]];
  const strung = [];
  for (const s of tree.stations) {
    if (s.out[1] > 0.35 || R() > 0.4) continue;
    const P = put(add(s.P, add(mul(s.out, 0.02), [0, 0, 0.012])));
    if (P[2] > 2.2 || strung.some(b => Math.hypot(b[0] - P[0], b[1] - P[1], b[2] - P[2]) < 0.14)) continue;
    strung.push(P);
    // Deeper in the tree, more of a lamp is behind a bough.
    light('mid', P, bulbColor(), 0.75 + 0.6 * R(), R() < (s.out[1] > -0.2 ? 0.5 : 0.12) ? 0.12 + 0.3 * R() : 0);
  }
  const shiny = style.balls.map((c, i) => plain('Ball' + i, c, { Metallic: 0.9, Roughness: 0.14, 'Coat Weight': 0.5 }));
  tree.tips.forEach((t, i) => { if (t.out[1] < 0.3 && R() < 0.45) { const P = put(add(t.P, [0, 0, -0.07])); if (P[2] < 2.2) ball('mid', 'Glass' + i, P, 0.036 + 0.014 * R(), shiny[i % shiny.length]); } });
  post('mid', 'Tub', [at[0], at[1], 0], 0.26, 0.34, M.cloth, 0.30);
  const paper = [[0.5, 0.04, 0.04], [0.7, 0.6, 0.4], [0.05, 0.15, 0.3], [0.08, 0.25, 0.1]].map((c, i) => plain('Paper' + i, c, { Roughness: 0.3 }));
  for (let i = 0; i < 9; i++) { const x = at[0] - 0.8 + 1.6 * R(), y = at[1] - 0.5 - 0.3 * R(), s = 0.14 + 0.2 * R(); box('mid', 'Parcel' + i, [x, y, 0], [x + s, y + s * 0.8, 0.12 + 0.3 * R()], paper[i % 4]); } }
// A chair, and a lamp on the table beside it.
{ const x = 3.15, y = mid + 0.1;
  box('mid', 'Seat', [x - 0.34, y - 0.3, 0.14], [x + 0.34, y + 0.35, 0.46], M.cloth); box('mid', 'ChairBack', [x - 0.34, y + 0.22, 0.40], [x + 0.34, y + 0.40, 1.04], M.cloth);
  ball('mid', 'ChairTop', [x, y + 0.31, 1.02], 0.09, M.cloth, [3.8, 1, 1]);
  for (const s of [-1, 1]) { box('mid', 'Arm' + s, [x + s * 0.34 - 0.08, y - 0.3, 0.14], [x + s * 0.34 + 0.08, y + 0.35, 0.62], M.cloth); ball('mid', 'ArmTop' + s, [x + s * 0.34, y + 0.02, 0.62], 0.085, M.cloth, [1, 3.8, 0.8]); }
  ball('mid', 'Cushion', [x + 0.05, y + 0.12, 0.60], 0.17, M.red, [1, 0.55, 1]);
  const tx = x + 0.82;
  post('mid', 'TableTop', [tx, y, 0.60], 0.27, 0.03, M.wood); post('mid', 'TableLeg', [tx, y, 0], 0.04, 0.6, M.wood, 0.03);
  post('mid', 'LampFoot', [tx, y, 0.63], 0.07, 0.36, M.trim, 0.02); post('mid', 'LampShade', [tx, y, 0.98], 0.19, 0.26, M.shade, 0.12);
  lamp('LampLight', 'POINT', [tx, y, 1.02], style.lamp, [1, 0.58, 0.26], 0.08); lamp('LampDown', 'POINT', [tx, y, 0.9], style.lamp * 0.5, [1, 0.62, 0.3], 0.05); }
// A side table with candles, a bowl of glass balls and a small lit tree.
{ const x0 = 4.75, x1 = 5.75, y = mid;
  box('mid', 'Side', [x0, y - 0.22, 0.70], [x1, y + 0.22, 0.75], M.wood); for (const x of [x0 + 0.04, x1 - 0.08]) box('mid', 'SideLeg' + x, [x, y - 0.2, 0], [x + 0.04, y + 0.2, 0.7], M.wood);
  [[x0 + 0.16, 0.26], [x0 + 0.27, 0.34], [x0 + 0.38, 0.24]].forEach(([x, h], i) => { post('mid', 'Taper' + i, [x, y, 0.75], 0.013, h, M.wax); post('mid', 'Stick' + i, [x, y, 0.75], 0.035, 0.03, M.trim, 0.02); light('mid', [x, y, 0.75 + h + 0.025], candle, 5 + 2 * R()); });
  post('mid', 'Bowl', [x0 + 0.62, y, 0.75], 0.07, 0.07, M.trim, 0.13);
  const shiny = style.balls.map((c, i) => plain('Bowl' + i, c, { Metallic: 0.9, Roughness: 0.14 }));
  for (let i = 0; i < 7; i++) ball('mid', 'BowlBall' + i, [x0 + 0.62 + 0.07 * Math.cos(i * 2.4), y + 0.07 * Math.sin(i * 2.4), 0.84 + 0.02 * (i % 3)], 0.04, shiny[i % shiny.length]);
  post('mid', 'SmallTree', [x1 - 0.14, y, 0.75], 0.17, 0.50, M.green, 0.01);
  for (let i = 0; i < 26; i++) { const u = R(), a = Math.PI + (R() - 0.5) * 2.6, r = 0.18 * (1 - u) + 0.01; light('mid', [x1 - 0.14 + r * Math.sin(a) * -1, y + r * Math.cos(a), 0.77 + 0.48 * u], bulbColor(), 0.6 + 0.4 * R(), R() < 0.2 ? 0.25 : 0); } }

// MARK: Light, and the camera
lamp('CeilingLight', 'AREA', [3, 3, 3.35], style.ceiling, style.gilt === 0 && id !== 'delft' ? [1, 0.7, 0.42] : id === 'palace' ? [0.6, 0.72, 1] : [1, 0.86, 0.68], 3, [0, 0, 0]);
const world = bpy.data.worlds.new('Room'); scene.world = world; world.use_nodes = true;
const sky = world.node_tree.nodes.get('Background'); sky.inputs.get('Color').default_value = [...style.world[0], 1]; sky.inputs.get('Strength').default_value = style.world[1];

const cam = bpy.data.cameras.new('Cam'), eye = bpy.data.objects.new('Cam', cam);
scene.collection.objects.link(eye); scene.camera = eye;
eye.location = [PLATE.at, 0, LENS.eye]; eye.rotation_euler = [Math.PI / 2, 0, 0];
cam.sensor_fit = 'HORIZONTAL'; cam.sensor_width = 36; cam.lens = 36 / (2 * PLATE.x); cam.shift_y = (PLATE.top + PLATE.bottom) / 2 * cam.lens / 36; cam.clip_end = 100;
// The lens: its opening is as wide across as StoryLens says, whatever this plate's angle of view.
cam.dof.use_dof = true; cam.dof.focus_distance = LENS.focus; cam.dof.aperture_fstop = cam.lens / 1000 / (2 * LENS.aperture * LENS.width);

fs.write('room-' + id + '.json', JSON.stringify({ lens: LENS, plate: PLATE, lights }));
await ba.session.save({ path: params.out + '/room-' + id + '.blend' });
const shots = {};
for (const name of params.layers || ['wall', 'mid']) {
  for (const [key, obs] of Object.entries(layers)) for (const ob of obs) ob.visible_camera = key === name;
  shots[name] = (await ba.render.frame({ path: params.out + '/room-' + id + '-' + name + '.exr', percentage: pct })).stats;
}
return { lights: lights.length, shots };
