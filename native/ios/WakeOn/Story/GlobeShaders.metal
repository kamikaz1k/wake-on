#include <metal_stdlib>
using namespace metal;

// The ornate snow globes, drawn by `GlobeRenderer`. Ported from the WebGL page that designed them
// (scripts/globes/src), which also says where the physics and the curves come from.
//
// Lengths are in ball radii, the table is y = 0, +z is towards the reader. In the ball's own
// frame the origin is its centre. Maps of the room are equirectangular, with the middle straight
// behind the globe. Textures baked from the page have v = 0 at the bottom; the layers inside the
// ball and render targets have it at the top.

// Matches `GlobeUniforms` in GlobeRenderer.swift: rows of float4, in this order.
struct GlobeU {
    float4x4 vp, invVP, lightVP, model;
    float4 rot[3];      // ball to world, by column
    float4 cam;         // w: size of a pixel at the ball, over the focus distance
    float4 ball;        // centre; w: how deep one resting flake lies
    float4 camL;        // the eye in the ball's frame; w: mip of the layers
    float4 keyL;        // key light in the ball's frame; w: gain of what glows inside
    float4 keyIn, amb;  // light inside; keyIn.w: time, amb.w: how much the glass reflects
    float4 tableA, tableB, tableLight;   // w: kind, roughness, shine
    float4 baseCol, glow, rim;           // w: foot radius, collar height, depth of field
    float4 keyW, keyCol;                 // key light outside; w: lift, how far the mist has wound
    float4 res;                          // width, height, focus distance, shutter
    float4 glitter;                      // w: mist, 0…1
    float4 mix;                          // dust, glitter, layers, lights in the background
    float4 post;                         // exposure, bloom, vignette, grain
    float4 bokeh;                        // radius of a light out of focus
    float4 layer[5];                     // z, half thickness, 1: a card that fades in, how far in
    float4 rect[5];
    float4 lampAt[4], lampCol[4];
};

// Matches `GlobeMaterial`.
struct GlobeM {
    float4 alb, patina, wear;    // w: metal, roughness, coat
    float4 a;                    // coat roughness, patina, wear, anisotropy
    float4 b;                    // roughness variation, grain, textured, plate
    float4 c;                    // relief scale, repeats (or the plate's width), length, 0
    float4 plate;                // radius, y0, y1, half angle
    float4 grid;                 // columns, rows, slope, 0
    float4 ink;                  // w: coat
};

// Matches `GlobeFluid`.
struct GlobeF {
    float4 shell[8], hill, quad, blobC[8], blobG[8];
    float4 turb, off1, off2;     // turb.w: time
    float4 grav, spin;           // w: time step, frame
    float4 wall;                 // how the glass turns, seen from the scene inside
};

struct GlobeFlake { float4 p, n, v; };   // w: resting, phase, age

constexpr sampler around(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
constexpr sampler edge(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler flat1(filter::linear, address::clamp_to_edge);
constexpr sampler dots(filter::nearest, address::clamp_to_edge);

// MARK: Noise

static float hash11(float p) { p = fract(p * 0.1031); p *= p + 33.33; p *= p + p; return fract(p); }
static float hash21(float2 p) { float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
static float hash31(float3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
static float3 hash33(float3 p) { p = fract(p * float3(0.1031, 0.1030, 0.0973)); p += dot(p, p.yxz + 33.33); return fract((p.xxy + p.yxx) * p.zyx); }
static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), f.x), mix(hash21(i + float2(0, 1)), hash21(i + 1), f.x), f.y);
}
static float vnoise3(float3 p) {
    float3 i = floor(p), f = fract(p); f = f * f * f * (f * (f * 6 - 15) + 10);
    return mix(mix(mix(hash31(i), hash31(i + float3(1, 0, 0)), f.x), mix(hash31(i + float3(0, 1, 0)), hash31(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(hash31(i + float3(0, 0, 1)), hash31(i + float3(1, 0, 1)), f.x), mix(hash31(i + float3(0, 1, 1)), hash31(i + 1), f.x), f.y), f.z);
}
static float fbm(float2 p) { float a = 0.5, s = 0; for (int i = 0; i < 4; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= 0.5; } return s; }
static float fbm3(float3 p) { float a = 0.5, s = 0; for (int i = 0; i < 4; i++) { s += a * vnoise3(p); p = p * 2.03 + 7.1; a *= 0.5; } return s; }

// MARK: Shared

static float2 dirToEq(float3 d) { return float2(atan2(d.x, -d.z) * 0.15915494 + 0.5, acos(clamp(d.y, -1.0, 1.0)) * 0.31830989); }
static float3 envLod(texture2d<float> env, float3 d, float lod) { return env.sample(around, dirToEq(d), level(lod)).rgb; }
static float3 envRough(texture2d<float> env, float3 d, float rough) { return envLod(env, d, rough * 6); }
static float fresnelDi(float c, float n) {   // unpolarised, air into n
    float g2 = n * n - 1 + c * c; if (g2 < 0) return 1;
    float g = sqrt(g2), a = (g - c) / (g + c), b = (c * (g + c) - 1) / (c * (g - c) + 1);
    return 0.5 * a * a * (1 + b * b);
}
static float3x3 turn(constant GlobeU &u) { return float3x3(u.rot[0].xyz, u.rot[1].xyz, u.rot[2].xyz); }
/// The snow bank everything stands on.
static float groundY(float2 p) {
    return -0.705 + 0.17 * dot(p, p) + 0.026 * sin(3.1 * p.x + 1.3) * cos(2.3 * p.y) + 0.016 * sin(5.7 * p.x - 2.0 * p.y + 0.6);
}

/// Marble, oak, velvet or linen: seen by the table and by rays that leave the glass.
static float3 tableAlbedo(constant GlobeU &u, float2 p, float blur, thread float &rough, thread float &bump) {
    float keep = 1 - saturate(blur); int kind = int(u.tableA.w + 0.5);
    float3 A = u.tableA.rgb, B = u.tableB.rgb;
    rough = u.tableB.w; bump = 0;
    if (kind == 0) {
        float2 q = p * 0.55 + float2(3.1, 1.7);
        float w = fbm(q * 1.3 + 2 * float2(fbm(q * 0.9), fbm(q * 0.9 + 5.2)));
        float vein = smoothstep(0.016, 0.0, abs(w - 0.5) - 0.002) * 0.8 * smoothstep(0.35, 0.6, fbm(q * 0.5 + 4)) + smoothstep(0.03, 0.0, abs(fbm(q * 3.1 + 9) - 0.5)) * 0.12;
        rough += 0.08 * vein * keep;
        return mix(A, B, saturate(vein * keep * 0.9 + (fbm(q * 0.6) - 0.5) * 0.10 + 0.03));
    } else if (kind == 1) {
        // The boards run away from the reader: seen so low, grain that ran across would close up into streaks.
        float2 q = float2(p.y * 0.22 + 1.3, p.x * 0.42 + 0.27);
        float bo = hash11(floor(q.y) * 7.31);
        q.x += bo * 13;
        float ring = fbm(float2(q.x * 1.6 + 0.6 * fbm(q * float2(1.2, 7.0)), q.y * 16 + fbm(q * float2(2, 12)) * 2.2));
        float grain = vnoise(float2(q.x * 8, q.y * 230)) * 0.5 + vnoise(float2(q.x * 26, q.y * 640)) * 0.5;
        float3 c = mix(A, B, saturate(ring * 0.75 + 0.1 + (grain - 0.5) * 0.32 * keep + (bo - 0.5) * 0.25));
        float gap = smoothstep(0.006, 0.0, abs(fract(q.y) - 0.5) - 0.494);
        c *= 1 - 0.6 * gap * keep; bump = (grain - 0.5) * keep;
        rough += 0.18 * (grain - 0.5) * keep + 0.1 * ring;
        return c;
    } else if (kind == 2) {
        rough = 1;
        return mix(A, B, fbm(p * 1.7 + 3) * 0.6 + vnoise(p * 90) * 0.4 * keep);
    }
    float2 q = p * 42;
    float weave = (sin(q.x * 6.2832) * 0.5 + 0.5) * (0.6 + 0.4 * vnoise(float2(q.x * 0.07, q.y * 3))) * (sin(q.y * 6.2832) * 0.5 + 0.5) * (0.6 + 0.4 * vnoise(float2(q.x * 3, q.y * 0.07)));
    bump = weave * keep; rough = 0.95;
    return mix(A, B, saturate(0.35 + 0.5 * weave * keep + (fbm(p * 0.45 + 1.3) - 0.5) * 0.5));
}

struct GlobeQuad { float4 position [[position]]; float2 uv; };   // uv: up is up

vertex GlobeQuad globeQuad(uint v [[vertex_id]]) {
    float2 p = float2(v & 1 ? 3 : -1, v & 2 ? 3 : -1);
    return { float4(p, 0, 1), p * 0.5 + 0.5 };
}

/// One triangle over the screen's target, sampled the right way up.
static float2 screen(float2 uv) { return float2(uv.x, 1 - uv.y); }

fragment float4 globeCopy(GlobeQuad in [[stage_in]], texture2d<float> src [[texture(0)]]) { return src.sample(edge, screen(in.uv), level(0)); }

// MARK: The room, out of focus

struct GlobeLight { float4 dir, col; };   // w: size, size of its disc

fragment float4 globeRoom(GlobeQuad in [[stage_in]], constant GlobeU &u [[buffer(0)]], constant GlobeLight *lights [[buffer(1)]], texture2d<float> room [[texture(0)]]) {
    float4 h = u.invVP * float4(in.uv * 2 - 1, 1, 1);
    float3 d = normalize(h.xyz / h.w - u.cam.xyz), c = room.sample(around, dirToEq(d), level(0)).rgb;
    float fw = length(fwidth(d));
    for (int i = 0; i < int(u.mix.w); i++) {
        float rho = u.bokeh.x * lights[i].col.w, ang = sqrt(max(2 * (1 - dot(d, lights[i].dir.xyz)), 0.0));
        if (ang > rho * 1.1) continue;
        float r = lights[i].dir.w, q = ang / rho, disc = smoothstep(rho, rho - 2 * fw - 0.05 * rho, ang);
        c += lights[i].col.rgb * (r * r) / (rho * rho) * disc * (0.78 + 0.22 * smoothstep(0.5, 1.0, q) + 0.10 * smoothstep(0.86, 0.97, q));
    }
    return float4(c, 1);
}

// The room as a camera sees it (scripts/trim/room.js): two plates, the far wall and what stands in
// the middle of the room, each the square root of its light. A plate is flat, so as the camera
// walks along the garland it only slides, slower the further it is. Matches `GlobeRoom.uniforms`.
struct GlobeRoomU {
    float4 view;    // where the camera stood for the plates (metres along), tangent of their top, of their bottom, its eye's height
    float4 lens;    // how far it's focused, a screen's width there, StoryLens.aperture, how far the camera has walked
    float4 wall;    // how far, tangents of its left and right edge, the light of its white
    float4 mid;
    float4 live;    // the eye's height now
};
/// Tangents of the angle a pixel looks at, sideways and up, from straight down the room.
static float2 tangents(constant GlobeU &u, float2 uv) {
    float4 h = u.invVP * float4(uv * 2 - 1, 1, 1); float3 d = h.xyz / h.w - u.cam.xyz;
    return d.xy / max(-d.z, 1e-4);
}
fragment float4 globePlate(GlobeQuad in [[stage_in]], constant GlobeU &u [[buffer(0)]], constant GlobeRoomU &r [[buffer(1)]], constant float4 &plate [[buffer(2)]], texture2d<float> tex [[texture(0)]]) {
    float2 t = tangents(u, in.uv) + float2(r.lens.w - r.view.x, r.live.x - r.view.w) / plate.x;
    float4 c = tex.sample(flat1, float2((t.x - plate.y) / (plate.z - plate.y), (r.view.y - t.y) / (r.view.y - r.view.z)));
    return float4(c.rgb * c.rgb * c.rgb * plate.w, c.a);   // stored as cube roots (rooms.js)
}

// A small lamp, out of focus: the disc the lens makes of a point, as large as its distance says
// (`StoryLens.spread`), and as much dimmer as it's larger. Even, a little brighter towards its
// edge and a touch green there, as behind the focus; cut to a lemon by the lens's own barrel away
// from the middle of the picture; and with a bite out of it where something stands in front.
struct GlobeLamp { float4 at, col; };   // x, how far, height, how far its plate; colour; w: how much is cut off
struct LampOut { float4 position [[position]]; float2 at; float3 col [[flat]]; float4 cut [[flat]]; float2 barrel [[flat]]; };
vertex LampOut globeLampVertex(uint v [[vertex_id]], uint i [[instance_id]], constant GlobeU &u [[buffer(0)]], constant GlobeRoomU &r [[buffer(1)]], const device GlobeLamp *lamps [[buffer(2)]]) {
    GlobeLamp l = lamps[i];
    float far = l.at.y, rho = r.lens.z * (1 - r.lens.x / far), aspect = u.res.x / u.res.y;
    float2 t = float2(l.at.x - r.view.x, l.at.z - r.view.w) / far - float2(r.lens.w - r.view.x, r.live.x - r.view.w) / l.at.w;
    float4 c = u.vp * float4(u.cam.xyz + float3(t, -1) * 40, 1); float2 mid = c.xy / c.w, corner = float2(v & 1 ? 1 : -1, v & 2 ? 1 : -1) * 1.06;
    // From the middle of the picture, in screen widths.
    float2 field = float2(mid.x, mid.y / aspect) * 0.5; float seed = fract(sin(l.at.x * 12.9898 + l.at.z * 78.233) * 43758.5453) * 6.2832;
    LampOut out;
    out.position = float4(mid + corner * rho * 2 * float2(1, aspect), 0, 1);
    out.at = corner; out.col = l.col.rgb * (0.03 / rho) * (0.03 / rho);
    out.cut = float4(cos(seed), sin(seed), l.col.w, max(1.5 / (rho * u.res.x), 0.05));
    out.barrel = 0.55 * field;
    return out;
}
fragment float4 globeLamp(LampOut in [[stage_in]]) {
    float2 p = in.at; float q = length(p), soft = in.cut.w;
    float a = 1 - smoothstep(1 - soft, 1.0, q);
    a *= 1 - smoothstep(1.22 - soft, 1.22, length(p + in.barrel));
    if (in.cut.z > 0) a *= smoothstep(-0.10, 0.10, dot(p, in.cut.xy) + 1 - 2 * in.cut.z);
    float rim = smoothstep(0.80, 0.97, q), prof = 0.80 + 0.12 * smoothstep(0.3, 1.0, q) + 0.22 * rim;
    // Never quite even: the lens's own glass shows faintly in every disc, each its own way.
    prof *= 1 + 0.05 * sin(p.x * 7 + in.cut.x * 9) * sin(p.y * 9 + in.cut.y * 7) + 0.03 * sin(q * 21 + in.cut.x * 5);
    return float4(in.col * float3(1 - 0.06 * rim, 1 + 0.03 * rim, 1 - 0.04 * rim) * (a * prof), 0);
}

// MARK: The base

struct GlobeBase { float4 position [[position]]; float3 pos, normal, tangent, obj; float2 uv, aux; };
struct GlobePass { float mirror; float lod; };

static GlobeBase globeBaseOut(constant GlobeU &u, constant GlobePass &pass, float3 p, float3 n, float3 t, float2 uv, float2 aux) {
    GlobeBase o; float3x3 m = float3x3(u.model[0].xyz, u.model[1].xyz, u.model[2].xyz);
    float4 w = u.model * float4(p, 1); if (pass.mirror > 0.5) w.y = -w.y;
    o.pos = w.xyz; o.obj = p; o.normal = m * n; o.tangent = m * t;
    if (pass.mirror > 0.5) { o.normal.y = -o.normal.y; o.tangent.y = -o.tangent.y; }
    o.uv = uv; o.aux = aux; o.position = u.vp * w;
    return o;
}

/// The turned body: its profile, pushed out by the relief. The grid is cut from the vertex number.
static void globeBody(uint id, constant GlobeM &m, const device float4 *profile, texture2d<float> relief, thread float3 &p, thread float3 &n, thread float3 &t, thread float2 &uv, thread float2 &aux) {
    uint across = uint(m.grid.x) + 1, i = id % across, j = id / across;
    float a = float(i) / m.grid.x * 6.2831853, v = float(j) / m.grid.y, sn = sin(a), cs = cos(a);
    float4 pr = profile[j]; uv = float2(float(i) / m.grid.x * m.c.y, v);
    float h = relief.sample(around, uv, level(0)).r * m.c.x, r = pr.x + pr.z * h;
    p = float3(r * sn, pr.y + pr.w * h, r * cs); n = float3(pr.z * sn, pr.w, pr.z * cs); t = float3(cs, 0, -sn); aux = float2(pr.x, v);
}
/// The name plate: a patch wrapped round the body.
static void globePlate(uint id, constant GlobeM &m, texture2d<float> relief, thread float3 &p, thread float3 &n, thread float3 &t, thread float2 &uv, thread float2 &aux) {
    uint across = uint(m.grid.x) + 1; uv = float2(float(id % across) / m.grid.x, float(id / across) / m.grid.y);
    float a = (uv.x - 0.5) * 2 * m.plate.w, y = mix(m.plate.y, m.plate.z, uv.y), sn = sin(a), cs = cos(a);
    float r = m.plate.x + m.grid.z * (y - (m.plate.y + m.plate.z) / 2) + 0.0015 + relief.sample(edge, uv, level(0)).r * m.c.x;
    p = float3(r * sn, y, r * cs); n = normalize(float3(sn, -m.grid.z, cs)); t = float3(cs, 0, -sn); aux = float2(m.plate.x, uv.y);
}
static void globeFoot(uint id, const device packed_float3 *at, thread float3 &p, thread float3 &n, thread float3 &t, thread float2 &uv, thread float2 &aux) {
    const device float *f = (const device float *)at + id * 13;
    p = float3(f[0], f[1], f[2]); n = float3(f[3], f[4], f[5]); uv = float2(f[6], f[7]); t = float3(f[8], f[9], f[10]); aux = float2(f[11], f[12]);
}

vertex GlobeBase globeBaseVertex(uint id [[vertex_id]], constant GlobeU &u [[buffer(0)]], constant GlobeM &m [[buffer(1)]], constant GlobePass &pass [[buffer(2)]],
                                 const device float4 *shape [[buffer(3)]], texture2d<float> relief [[texture(0)]]) {
    float3 p, n, t; float2 uv, aux;
    if (m.b.w > 0.5) globePlate(id, m, relief, p, n, t, uv, aux);
    else if (m.b.z > 0.5) globeBody(id, m, shape, relief, p, n, t, uv, aux);
    else globeFoot(id, (const device packed_float3 *)shape, p, n, t, uv, aux);
    return globeBaseOut(u, pass, p, n, t, uv, aux);
}

struct GlobeShadow { float4 position [[position]]; };
vertex GlobeShadow globeShadowVertex(uint id [[vertex_id]], constant GlobeU &u [[buffer(0)]], constant GlobeM &m [[buffer(1)]],
                                     const device float4 *shape [[buffer(3)]], texture2d<float> relief [[texture(0)]]) {
    float3 p, n, t; float2 uv, aux;
    if (m.b.w > 0.5) globePlate(id, m, relief, p, n, t, uv, aux);
    else if (m.b.z > 0.5) globeBody(id, m, shape, relief, p, n, t, uv, aux);
    else globeFoot(id, (const device packed_float3 *)shape, p, n, t, uv, aux);
    return { u.lightVP * u.model * float4(p, 1) };
}

static float3 baseRefl(constant GlobeU &u, texture2d<float> env, float3 P, float3 R, float rough) {
    float3 c = envRough(env, R, rough);
    if (R.y < -0.02) {
        float rr, bb; float2 hp = P.xz - R.xz * (P.y / R.y);
        float3 ta = tableAlbedo(u, hp, 0.7, rr, bb);
        c = mix(c, ta * u.tableLight.rgb * (1 - 0.55 * smoothstep(1.6, 0.5, length(hp))) + c * 0.06, smoothstep(-0.02, -0.2, R.y));
    }
    float3 oc = P - u.ball.xyz; float b = dot(oc, R), d2 = dot(oc, oc) - b * b;
    if (b < 0 && d2 < 1) c = mix(c, u.glow.rgb * (0.55 + 0.45 * rough) + c * 0.12, smoothstep(1.0, 0.7, sqrt(d2)) * 0.92);
    return c;
}

fragment float4 globeBase(GlobeBase in [[stage_in]], constant GlobeU &u [[buffer(0)]], constant GlobeM &m [[buffer(1)]], constant GlobePass &pass [[buffer(2)]],
                          texture2d<float> relief [[texture(0)]], texture2d<float> color [[texture(1)]], texture2d<float> material [[texture(2)]], texture2d<float> env [[texture(3)]],
                          texture2d<float> words [[texture(4)]]) {
    // The mirrored pass draws the reflection in the table: shade the real point as its eye sees it.
    float3 P = in.pos, Nw = in.normal, Tw = in.tangent, cam = u.cam.xyz;
    if (pass.mirror > 0.5) { P.y = -P.y; Nw.y = -Nw.y; Tw.y = -Tw.y; cam.y = -cam.y; }
    float3 Ng = normalize(Nw), T = normalize(Tw - Ng * dot(Ng, Tw)), B = cross(Ng, T), N = Ng;
    float cav = 0, metal = m.alb.w, rough = m.patina.w, coat = m.wear.w;
    float3 alb = m.alb.rgb;
    if (m.b.z > 0.5) {
        float2 texel = 1 / float2(relief.get_width(), relief.get_height()), uv = in.uv;
        float hl = relief.sample(around, uv - float2(texel.x, 0)).r, hr = relief.sample(around, uv + float2(texel.x, 0)).r;
        float hd = relief.sample(around, uv - float2(0, texel.y)).r, hu = relief.sample(around, uv + float2(0, texel.y)).r;
        bool plate = m.b.w > 0.5; float ink = 0;
        if (plate) {   // the month, cut into it
            float2 w = float2(uv.x, 1 - uv.y); float deep = 0.006 / m.c.x; ink = words.sample(edge, w).r;
            hl -= deep * words.sample(edge, w - float2(texel.x, 0)).r; hr -= deep * words.sample(edge, w + float2(texel.x, 0)).r;
            hd -= deep * words.sample(edge, w + float2(0, texel.y)).r; hu -= deep * words.sample(edge, w - float2(0, texel.y)).r;
        }
        float wt = plate ? m.c.y : 6.2831853 * max(in.aux.x, 0.05) / m.c.y;
        N = normalize(Ng - T * (m.c.x * (hr - hl) / (2 * texel.x) / wt) - B * (m.c.x * (hu - hd) / (2 * texel.y) / m.c.z));
        cav = relief.sample(around, uv).g;
        float4 a = color.sample(around, uv); if (m.b.w > 0.5 && a.a < 0.5) discard_fragment();
        alb = pow(a.rgb, 2.2); float3 k = material.sample(around, uv).rgb; metal = k.r; rough = k.g; coat = k.b;
        alb = mix(alb, m.ink.rgb, ink); metal *= 1 - ink; rough = mix(rough, 0.7, ink); coat = mix(coat, m.ink.w, ink);
    }
    // Tarnish, scratches, dirt in the recesses, wear on the high points.
    float n1 = fbm3(in.obj * 7), n2 = fbm3(in.obj * 38 + 3), n3 = vnoise3(in.obj * float3(260, 40, 260));
    float recess = saturate(cav * 1.6), patina = m.a.y;
    float pat = saturate(recess * patina + (n1 - 0.52) * patina * 0.9 + (in.aux.y < 0.02 ? 0.3 : 0.0)) * (1 - coat);
    alb = mix(alb, m.patina.rgb, pat * 0.85); rough = mix(rough, 0.85, pat * 0.7); metal = mix(metal, metal * 0.55, pat);
    float wear = saturate(-cav * 2.2 + (n2 - 0.5) * 1.2 - 0.25) * m.a.z * (1 - coat);
    alb = mix(alb, m.wear.rgb, wear); rough = mix(rough, max(rough - 0.12, 0.08), wear);
    rough = clamp(rough + (n2 - 0.5) * m.b.x + (n3 - 0.5) * m.b.x * 0.6, 0.04, 1.0);
    if (m.b.y > 0) {   // wood: rings wandering over a turned surface, and pores along them
        float ring = sin(in.obj.y * 46 + fbm3(in.obj * float3(2.2, 1.2, 2.2)) * 16 + length(in.obj.xz) * 20), pores = vnoise3(in.obj * float3(40, 330, 40)), wood = (1 - metal) * m.b.y;
        alb *= 1 + wood * (0.30 * ring * (0.4 + 0.6 * n1) + 0.5 * (pores - 0.5)); rough += wood * 0.12 * (pores - 0.5);
    }
    float ao = (1 - 0.7 * recess) * mix(1.0, saturate(0.3 + P.y * 2.6), saturate(0.55 - N.y));
    float3 toC = u.ball.xyz - P; float dC = length(toC);
    ao *= 1 - 0.75 * saturate(dot(Ng, toC / dC)) * saturate(1 / (dC * dC));
    float3 V = normalize(cam - P), R = reflect(-V, N), F0 = mix(float3(0.04), alb, metal), spec; float nv = max(dot(N, V), 0.02);
    float4 r4 = rough * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
    float a004 = min(r4.x * r4.x, exp2(-9.28 * nv)) * r4.x + r4.y; float2 AB = float2(-1.04, 1.04) * a004 + r4.zw;
    if (m.a.w > 0.01) {   // brushed: the highlight smears across the grooves
        spec = 0; for (int i = -2; i <= 2; i++) spec += baseRefl(u, env, P, reflect(-V, normalize(N + B * (float(i) * 0.11 * m.a.w))), rough);
        spec *= 0.2;
    } else spec = baseRefl(u, env, P, R, rough);
    float3 irr = envRough(env, N, 1) * 1.15;
    float3 col = spec * (F0 * AB.x + AB.y) * saturate(pow(nv + ao, exp2(-16 * rough - 1)) - 1 + ao) + alb * (1 - metal) * irr * ao + alb * alb * metal * irr * recess * 0.35;
    if (coat > 0.01) {   // glaze, enamel or lacquer over everything
        float Fc = 0.04 + 0.96 * pow(1 - max(dot(Ng, V), 0.02), 5.0);
        col = col * (1 - Fc * coat) + baseRefl(u, env, P, reflect(-V, Ng), m.a.x) * Fc * coat * mix(1.0, ao, 0.5);
    }
    return float4(col, 1);
}

// MARK: The glass

struct GlassOut { float4 color [[color(0)]]; float depth [[depth(any)]]; };
struct GlassRay { float3 ro, rd, S; float cover, depth; };

/// Where the ray through a pixel enters the ball, in its own frame.
static bool glassRay(constant GlobeU &u, constant GlobePass &pass, float2 uv, thread GlassRay &g) {
    float4 h = u.invVP * float4(uv * 2 - 1, 1, 1); float3 rw = normalize(h.xyz / h.w - u.cam.xyz), cw = u.cam.xyz;
    if (pass.mirror > 0.5) { rw.y = -rw.y; cw.y = -cw.y; }
    float3x3 rot = turn(u);
    g.ro = (cw - u.ball.xyz) * rot; g.rd = rw * rot;
    float b = dot(g.ro, g.rd), disc = b * b - dot(g.ro, g.ro) + 1, imp = sqrt(max(dot(g.ro, g.ro) - b * b, 0.0));
    g.cover = saturate((1 - imp) / (u.cam.w * max(-b, 0.1)) + 0.5);
    if (g.cover <= 0 || b > 0) return false;
    g.S = normalize(g.ro + g.rd * (-b - sqrt(max(disc, 0.0))));
    float3 sw = u.ball.xyz + rot * g.S; if (pass.mirror > 0.5) sw.y = -sw.y;
    float4 clip = u.vp * float4(sw, 1); g.depth = saturate(clip.z / clip.w);
    return true;
}
/// What a ray leaving the ball sees: the room, or the table and the base.
static float3 outside(constant GlobeU &u, texture2d<float> env, float3 ow, float3 dw, float lod) {
    float3 c = envLod(env, dw, lod);
    if (dw.y < -0.01) {
        float2 hp = ow.xz - dw.xz * (ow.y / dw.y); float rr, bb, foot = u.baseCol.w, d = length(hp);
        float3 tc = tableAlbedo(u, hp, 0.4, rr, bb) * u.tableLight.rgb * (1 - 0.6 * smoothstep(foot + 0.9, foot, d)) + c * 0.05;
        c = mix(c, d < foot ? u.baseCol.rgb : tc, smoothstep(-0.01, -0.07, dw.y));
    }
    return c;
}

/// Fine snow whirled up while a page turns, thickest half way, when the photo changes behind it.
/// How thick it hangs at a point: in wisps the turning winds up, more of it at the back, so the
/// trees and the lamp stand in it and the card is lost in it. `fine`: with the small wisps.
static float mistAt(constant GlobeU &u, float3 p, bool fine) {
    float m = u.glitter.w, a = u.keyCol.w * (1.5 - 0.9 * length(p.xz)) + u.keyIn.w * 0.07, s = sin(a), c = cos(a);
    float3 q = float3(c * p.x + s * p.z, p.y * 1.5 - u.keyIn.w * 0.04, c * p.z - s * p.x);
    float n = vnoise3(q * 2.1 + 5) * 0.6 + (fine ? vnoise3(q * 4.7 + 9) : 0.5) * 0.4 - (0.34 - 0.12 * m) * (p.y + 0.15);   // it rises from the drift
    return m * (0.05 + 1.7 * smoothstep(0.62 - 0.32 * m, 0.95 - 0.2 * m, n)) * (0.65 - 0.45 * p.z);
}
/// Someone who is fading comes and goes in patches, as if out of the snow.
static float patchy(float seen, float2 uv) { return seen >= 1 ? 1 : smoothstep(0.0, 0.7, seen * 1.3 - 0.3 * vnoise(uv * 7)); }

/// What stands in the ball: the layers (row 0 at the top), how deep the snow lies and where it
/// lies on someone's shoulders.
struct Inside {
    constant GlobeU &u;
    array<texture2d<float>, 5> layers;
    array<texture2d<float>, 5> glows;
    texture2d<float> snow, top;

    float2 at(int j, float2 q) const { float2 t = (q - u.rect[j].xy) / u.rect[j].zw; return float2(t.x, 1 - t.y); }
    float alpha(int j, float2 q, float lod) const {
        float2 t = at(j, q); if (any(t < 0) || any(t > 1)) return 0;
        return layers[j].sample(edge, t, level(lod)).a * (u.layer[j].z > 0.5 ? 1 : u.layer[j].w);
    }
    float ground(float2 xz) const { float2 t = xz * 0.5 + 0.5; return groundY(xz) + snow.sample(flat1, t, level(0)).r * u.ball.w * (1 - top.sample(dots, t, level(0)).g); }
    float3 lamps(float3 p, float3 n, float wrap) const {
        float3 L = 0;
        for (int k = 0; k < 4; k++) { float3 d = u.lampAt[k].xyz - p; float dd = dot(d, d), r = u.lampAt[k].w; L += u.lampCol[k].rgb * max(dot(n, d) * rsqrt(dd + 1e-4) * (1 - wrap) + wrap, 0.0) / (1 + dd / (r * r)); }
        return L;
    }
    float3 key() const { float3 k = u.keyL.xyz; k.z = max(k.z, 0.25); return normalize(k); }

    float groundHit(float3 S, float3 d, float tExit) const {
        const float top = -0.33; float t0 = 0, t1 = tExit;
        if (S.y > top) { if (d.y >= 0) return 1e9; t0 = (top - S.y) / d.y; if (t0 > tExit) return 1e9; }
        else if (d.y > 0) t1 = min(tExit, (top - S.y) / d.y);
        float3 p = S + d * t0; if (p.y - ground(p.xz) < 0) return t0;
        float tp = t0;
        for (int i = 1; i <= 28; i++) {
            float f = float(i) / 28, t = mix(t0, t1, f * (0.35 + 0.65 * f)); p = S + d * t;
            if (p.y - ground(p.xz) < 0) {
                float a = tp, b = t;
                for (int k = 0; k < 6; k++) { float m = 0.5 * (a + b); float3 q = S + d * m; if (q.y - ground(q.xz) < 0) b = m; else a = m; }
                return b;
            }
            tp = t;
        }
        return 1e9;
    }
    /// The mist at a point, and the light it scatters: xyz, and how thick. It shades itself.
    float4 mist(float3 p) const {
        float thick = mistAt(u, p, true), lit = exp(-0.6 * mistAt(u, p + key() * 0.3, false));
        float3 L = u.amb.rgb * (0.8 + 0.2 * p.y) * mix(float3(0.66, 0.78, 1.0), float3(1), lit) + u.keyIn.rgb * 0.7 * lit + lamps(p, float3(0, 1, 0), 1) * 1.6;
        return float4(float3(0.95, 0.97, 1.0) * L * 0.5, thick);
    }
    float3 shadeGround(float3 p, float3 dIn) const {
        const float e = 0.02; int n5 = int(u.mix.z);
        float hx = ground(p.xz + float2(e, 0)) - ground(p.xz - float2(e, 0)), hz = ground(p.xz + float2(0, e)) - ground(p.xz - float2(0, e));
        float3 n = normalize(float3(-hx, 2 * e, -hz)), KL = key(); float nl = dot(n, KL), sh = 1, ao = 1;
        for (int j = 0; j < n5; j++) {
            float t = (u.layer[j].x - p.z) / KL.z;
            if (t > 0) sh *= 1 - 0.6 * alpha(j, p.xy + KL.xy * t, 2 + 7 * t);
            ao *= 1 - 0.45 * alpha(j, p.xy + float2(0, 0.03), 2.5) * exp(-abs(p.z - u.layer[j].x) * 16);
        }
        float3 L = u.amb.rgb * (0.72 + 0.28 * n.y) * ao + u.keyIn.rgb * sh * (0.3 + 0.7 * saturate(nl * 0.65 + 0.35)) + lamps(p, n, 0.35) * ao;
        float3 c = float3(0.95, 0.97, 1.0) * L * 0.6 * mix(float3(0.60, 0.74, 1.0), float3(1), saturate(sh * ao * (0.5 + 0.5 * nl)));
        float2 cell = floor(p.xz * 300);
        float3 rn = normalize(n + (hash33(float3(cell, 1.7)) - 0.5) * 1.5);
        return c + (u.keyIn.rgb + u.amb.rgb) * 9 * pow(saturate(dot(rn, normalize(KL - dIn))), 220.0) * step(0.55, hash21(cell)) * sh;
    }
};

/// A ray going through the mist from `a` to `b`: its light is added and what's behind is dimmed.
static void through(float4 fog[3], float third, float a, float b, thread float3 &acc, thread float &tr) {
    for (int i = 0; i < 3; i++) {
        float far = max(min(b, third * float(i + 1)) - max(a, third * float(i)), 0.0), keep = exp(-fog[i].w * far);
        acc += tr * (1 - keep) * fog[i].rgb; tr *= keep;
    }
}

fragment GlassOut globeGlassIn(GlobeQuad in [[stage_in]], constant GlobeU &u [[buffer(0)]], constant GlobePass &pass [[buffer(2)]],
                               texture2d<float> env [[texture(0)]], texture2d<float> snow [[texture(1)]], texture2d<float> top [[texture(2)]],
                               array<texture2d<float>, 5> layers [[texture(3)]], array<texture2d<float>, 5> glows [[texture(8)]]) {
    GlassRay g; if (!glassRay(u, pass, in.uv, g)) discard_fragment();
    Inside w { u, layers, glows, snow, top };
    const float ior = 1.34; int count = int(u.mix.z);
    float cosI = saturate(-dot(g.rd, g.S)), F = fresnelDi(cosI, 1.5);
    float3 S = g.S, d = refract(g.rd, S, 1 / ior); float tExit = -2 * dot(S, d); float3 E = S + d * tExit;
    float tG = w.groundHit(S, d, tExit), tEnd = min(tExit, tG), lod = max(u.camL.w + pass.lod + 0.5 * log2(1 / max(cosI, 0.15)), -2.0), tr = 1;
    float3 acc = 0, KL = w.key();
    // The mist lies between the layers: each is seen through what hangs in front of it.
    bool misty = u.glitter.w > 0; float4 fog[3]; float third = tExit / 3, tAt = 0;
    if (misty) for (int i = 0; i < 3; i++) fog[i] = w.mist(S + d * third * (float(i) + 0.5));
    for (int k = 0; k < count; k++) {
        int i = d.z < 0 ? count - 1 - k : k;
        float t = (u.layer[i].x - S.z) / d.z; if (t <= 0 || t >= tEnd) continue;
        float3 p = S + d * t; float2 uv = w.at(i, p.xy); if (any(uv < 0) || any(uv > 1)) continue;
        // `lod` is for a layer 512 across.
        float fine = max(lod + log2(float(layers[i].get_width()) / 512), 0.0);
        float4 tx = layers[i].sample(edge, uv, level(fine));
        // A photo that has just loaded, or come round with the page, fades in: a card from a
        // winter sky, people from nothing.
        float seen = u.layer[i].w; if (u.layer[i].z < 0.5) tx *= patchy(seen, uv);
        if (tx.a < 0.004) continue;
        float3 alb = pow(tx.rgb / tx.a, 2.2); if (u.layer[i].z > 0.5) alb = mix(mix(float3(0.04, 0.07, 0.24), float3(0.30, 0.38, 0.66), uv.y * uv.y), alb, patchy(seen, uv * 0.4));
        if (d.z > 0) alb = float3(0.50, 0.46, 0.40);   // the back of the card
        float sh = 1; for (int j = i + 1; j < count; j++) { float tt = (u.layer[j].x - p.z) / KL.z; sh *= 1 - 0.5 * w.alpha(j, p.xy + KL.xy * tt, 2.2 + 7 * tt); }
        float3 L = u.amb.rgb + u.keyIn.rgb * sh * (0.55 + 0.45 * KL.z) + w.lamps(p, float3(0, 0, 1), 0.5);
        if (misty) { through(fog, third, tAt, t, acc, tr); tAt = t; }
        acc += tr * tx.a * (alb * L + pow(glows[i].sample(edge, uv, level(max(lod, 0.0))).rgb, 2.2) * u.keyL.w); tr *= 1 - tx.a;
        if (tr < 0.01) break;
    }
    if (misty) through(fog, third, tAt, tEnd, acc, tr);
    if (tr > 0.01) {
        if (tG < tExit) acc += tr * w.shadeGround(S + d * tG, d);
        else {
            float3 t2 = refract(d, -E, ior); if (dot(t2, t2) < 0.5) t2 = reflect(d, -E);
            float3x3 rot = turn(u);
            float3 bg = E.y < u.glow.w ? u.baseCol.rgb * 0.6 : outside(u, env, u.ball.xyz + rot * E, rot * t2, pass.mirror > 0.5 ? 2.5 : 1.4);
            float Fe = fresnelDi(cosI, ior);
            acc += tr * (bg * (1 - Fe) + float3(0.5, 0.55, 0.62) * Fe);
        }
    }
    acc *= mix(float3(1), float3(0.97, 0.985, 1.0), saturate(tEnd * 0.5));
    float imp = sqrt(max(1 - cosI * cosI, 0.0));
    acc *= 1 - 0.38 * smoothstep(0.90, 0.965, imp) * (1 - smoothstep(0.965, 0.995, imp)) - 0.12 * smoothstep(0.6, 0.97, imp);
    return { float4(acc * (1 - F), g.cover), g.depth };
}

fragment GlassOut globeGlassOut(GlobeQuad in [[stage_in]], constant GlobeU &u [[buffer(0)]], constant GlobePass &pass [[buffer(2)]], texture2d<float> env [[texture(0)]]) {
    GlassRay g; if (!glassRay(u, pass, in.uv, g)) discard_fragment();
    float3x3 rot = turn(u); float cosI = saturate(-dot(g.rd, g.S)), F = fresnelDi(cosI, 1.5), imp = sqrt(max(1 - cosI * cosI, 0.0));
    float3 dw = rot * reflect(g.rd, g.S), c = outside(u, env, u.ball.xyz + rot * g.S, dw, pass.mirror > 0.5 ? 2 : 0) + envLod(env, dw, 3.5) * 0.05;
    // A faint second image from the inside face of the shell, and light carried round inside it.
    float3 ghost = envLod(env, rot * reflect(g.rd, normalize(g.S - g.rd * 0.06)), 0.6) * 0.006, e = envLod(env, dw, 4.5);
    float3 rim = u.rim.rgb * (0.22 * pow(1 - cosI, 6.0) + 0.75 * smoothstep(0.972, 0.992, imp)) * (0.55 + 0.45 * e / (e + 0.25)) * (0.6 + 0.4 * g.S.y);
    return { float4((c * F * mix(u.amb.w, 1.0, smoothstep(0.75, 0.3, cosI)) + ghost + rim) * g.cover, 0), g.depth };
}

// MARK: Snow

struct FlakeKind { float kind, size, fall, flutter; };   // kind: 0 flake, 1 dust, 2 glitter

static FlakeKind flakeKind(float id, float2 share) {
    float h1 = hash11(id * 0.731 + 0.11), h2 = hash11(id * 1.237 + 7.3); FlakeKind f;
    f.kind = h1 < share.x ? 1 : h1 < share.x + share.y ? 2 : 0;
    f.size = f.kind == 1 ? 0.0024 + 0.0018 * h2 : f.kind == 2 ? 0.0036 + 0.0034 * h2 : 0.0040 + 0.0095 * pow(h2, 2.4);
    f.fall = f.kind == 1 ? 0.035 + 0.05 * h2 : (0.085 + 12 * f.size) * (0.8 + 0.4 * hash11(id * 3.3 + 1.7));
    f.flutter = f.kind == 0 ? 0.9 * smoothstep(0.008, 0.015, f.size) : 0.12;
    return f;
}

/// The liquid: shells that lag the glass, the circulation that drives, a dipole from jolts,
/// shed vortices, and curl noise that dies at the walls.
struct Liquid {
    constant GlobeF &f;
    float3 shell(float r) const {
        float x = clamp(r * 8 - 0.5, 0.0, 7.5); int i = int(x); float k = x - i;
        return i >= 7 ? mix(f.shell[7].xyz, f.wall.xyz, 2 * k) : mix(f.shell[i].xyz, f.shell[i + 1].xyz, k);
    }
    float3 npot(float3 p) const { return float3(vnoise3(p), vnoise3(p + float3(31.4, 17.2, 5.7)), vnoise3(p + float3(-11.3, 47.1, 23.9))) - 0.5; }
    float3 pot(float3 x) const {
        float t = saturate(min(1 - length(x), x.y - groundY(x.xz)) / 0.16), w = t * t * (3 - 2 * t);
        return w * w * (f.turb.x * 0.55 * npot(x / 0.55 + f.off1.xyz) + f.turb.y * 0.26 * npot(x / 0.26 + f.off2.xyz));
    }
    float3 curl(float3 x) const {
        const float e = 0.02; float3 dx = float3(e, 0, 0), dy = float3(0, e, 0), dz = float3(0, 0, e);
        float3 a = pot(x + dx) - pot(x - dx), b = pot(x + dy) - pot(x - dy), c = pot(x + dz) - pot(x - dz);
        return float3(b.z - c.y, c.x - a.z, a.y - b.x) / (2 * e);
    }
    float3 flow(float3 x, thread float3 &vort) const {
        float r = length(x), r2 = r * r; float3 w = shell(r), u = cross(w, x); vort = 2 * w;
        float3 a = f.quad.xyz; float z = dot(x, a); float3 pv = x - z * a; float p2 = dot(pv, pv);
        float3 uh = 1.5 * ((1 - 2 * r2) * f.hill.xyz + dot(x, f.hill.xyz) * x) + f.quad.w * ((-(1 - r2) + 2 * z * z) * pv + (2 * z * (1 - r2) - 2 * z * p2) * a);
        for (int i = 0; i < 8; i++) { float3 d = x - f.blobC[i].xyz; float e = exp(-dot(d, d) / (f.blobC[i].w * f.blobC[i].w)); uh += cross(f.blobG[i].xyz, d) * e; vort += 2 * f.blobG[i].xyz * e; }
        u += uh * smoothstep(0.0, 0.07, 1 - r) + curl(x);
        vort += npot(x / 0.4 + f.off1.zxy) * 6 * (f.turb.x / 0.55 + f.turb.y / 0.26);
        float dg = x.y - groundY(x.xz);
        if (u.y < 0) u.y *= smoothstep(0.0, 0.12, dg);
        u.y += f.turb.z * max(vnoise3(float3(x.xz * 5, f.turb.w * 1.5)) - 0.45, 0.0) * 4 * exp(-max(dg, 0.0) / 0.08);
        return u;
    }
};

struct Bed {
    texture2d<float> snow, top; float depth;
    float at(float2 xz, thread float &person) const {
        float2 t = xz * 0.5 + 0.5; float4 k = top.sample(dots, t, level(0)); person = k.g;
        return (k.g > 0.5 ? k.r - 0.014 : groundY(xz)) + min(snow.sample(flat1, t, level(0)).r * depth, mix(1.0, 0.014, k.g));
    }
    float only(float2 xz) const { float2 t = xz * 0.5 + 0.5; return groundY(xz) + snow.sample(flat1, t, level(0)).r * depth * (1 - top.sample(dots, t, level(0)).g); }
};

kernel void globeSnow(uint gid [[thread_position_in_grid]], constant GlobeU &u [[buffer(0)]], constant GlobeF &f [[buffer(1)]], device GlobeFlake *flakes [[buffer(2)]],
                      texture2d<float> snow [[texture(1)]], texture2d<float> top [[texture(2)]], array<texture2d<float>, 5> layers [[texture(3)]]) {
    Liquid liquid { f }; Bed bed { snow, top, u.ball.w };
    GlobeFlake k = flakes[gid]; float id = float(gid), dt = f.grav.w; FlakeKind kind = flakeKind(id, u.mix.xy);
    float h2 = hash11(id * 1.237 + 7.3), h3 = hash11(id * 2.117 + 3.9), h4 = hash11(id * 4.471 + 9.1);
    float3 x = k.p.xyz, n = normalize(k.n.xyz), v = k.v.xyz, grav = f.grav.xyz; float ph = k.n.w, age = k.v.w + dt, person; bool resting = k.p.w > 0.5;
    float gmag = length(grav); float3 gh = grav / max(gmag, 1e-4); float hs = bed.at(x.xz, person);
    // Whoever it lay on has moved from under it.
    if (resting && hs < x.y - 0.05) { resting = false; age = 0; }
    if (resting) {
        if (person < 0.5) {   // a pile that's too steep slumps
            const float e = 0.02; float2 gr = float2(bed.only(x.xz + float2(e, 0)) - bed.only(x.xz - float2(e, 0)), bed.only(x.xz + float2(0, e)) - bed.only(x.xz - float2(0, e))) / (2 * e);
            float sl = length(gr); if (sl > 0.42) { float p2; x.xz -= gr / sl * min((sl - 0.42) * 1.6, 0.9) * dt; hs = bed.at(x.xz, p2); }
            float rm = sqrt(max(0.93 - hs * hs, 0.01)), rx = length(x.xz); if (rx > rm) x.xz *= rm / rx;
        }
        x.y = hs; v = 0;
        float3 vo, uf = liquid.flow(float3(x.x, x.y + 0.05, x.z), vo);
        float lift = max(length(uf) - 0.32 - 0.5 * h3, 0.0) * 7 + max(grav.y + 0.4, 0.0) * 9;
        if (hash31(float3(id * 0.37, f.spin.w * 0.73, 3.7)) < lift * dt * 3) {
            resting = false; x.y += 0.014; age = 0;
            v = uf * 0.7 + float3(0, 0.25 + 0.5 * h2, 0) * min(length(uf), 2.0) - gh * 0.3 * max(grav.y + 0.4, 0.0);
        } else {
            float3 fl = normalize(float3((h2 - 0.5) * 0.9, 1, (h4 - 0.5) * 0.9));
            n = normalize(mix(n, fl * (dot(n, fl) < 0 ? -1 : 1), min(dt * 6, 1.0)));
        }
    } else {
        float3 vort, uf = liquid.flow(x, vort); float gn = dot(n, gh), vt = kind.fall;
        float3 vs = vt * min(gmag, 4.0) * (1.5 * gh - 0.5 * gn * n), om = liquid.shell(length(x)) + f.spin.xyz; float o2 = dot(om, om);
        float3 oa = om / max(sqrt(o2), 1e-4), pv = x - dot(x, oa) * oa, target = uf + vs + (vt / 196) * o2 * pv, xo = x;
        v = mix(target, v, exp(-dt / 0.05)); x += v * dt;
        // Tumbles with the eddies, rocks if large, eases back to broadside.
        ph += dt * (3.5 + 4 * h3); float aa = h4 * 6.2832 + f.turb.w * 0.2;
        n += dt * cross(0.5 * vort + float3(cos(aa), 0, sin(aa)) * (kind.flutter * cos(ph) * (3.5 + 4 * h3)), n);
        n += 1.4 * dt * min(length(vs) / max(vt, 1e-3), 2.0) * gn * (gh - gn * n); n = normalize(n);
        float r = length(x); if (r > 0.972) { float3 nr = x / r; x = nr * 0.972; float vn = dot(v, nr); if (vn > 0) v -= 1.25 * vn * nr; }
        float hsN = bed.at(x.xz, person);
        for (int i = 0; i < int(u.mix.z); i++) {
            float thick = u.layer[i].y; if (abs(x.z - u.layer[i].x) >= thick) continue;
            float2 t = (x.xy - u.rect[i].xy) / u.rect[i].zw; if (any(t <= 0) || any(t >= 1)) continue;
            if (layers[i].sample(edge, float2(t.x, 1 - t.y), level(1)).a > 0.5 && !(person > 0.5 && x.y > hsN - 0.03)) {
                x.z = u.layer[i].x + (xo.z - u.layer[i].x < 0 ? -1 : 1) * (thick + 0.002); v.z *= -0.2;
            }
        }
        hsN = bed.at(x.xz, person);
        if (x.y < hsN + 0.003) {
            if (length(uf) < 0.28 + 0.3 * h3 && grav.y < -0.5) { resting = true; x.y = hsN; v = 0; age = 0; }
            else { x.y = hsN + 0.003; if (v.y < 0) v.y *= -0.15; }
        }
    }
    flakes[gid] = { float4(x, resting ? 1 : 0), float4(n, ph), float4(v, age) };
}

/// All the snow lying down.
kernel void globeSnowStart(uint gid [[thread_position_in_grid]], device GlobeFlake *flakes [[buffer(2)]]) {
    float id = float(gid); float3 h = hash33(float3(id * 0.317 + 7, id * 0.113 + 2.3, 4.1));
    float r = 0.80 * sqrt(h.x), a = h.y * 6.2832; float3 x = float3(r * cos(a), 0, r * sin(a)); x.y = groundY(x.xz);
    flakes[gid] = { float4(x, 1), float4(normalize(float3(h.z - 0.5, 1, h.x - 0.5)), h.y * 6.28), float4(0) };
}

struct Splat { float4 position [[position]]; float size [[point_size]]; };
vertex Splat globeSplatVertex(uint id [[vertex_id]], const device GlobeFlake *flakes [[buffer(0)]]) {
    float4 p = flakes[id].p;
    return { p.w > 0.5 ? float4(p.x, -p.z, 0, 1) : float4(3, 3, 0, 1), 5 };
}
fragment float4 globeSplat(float2 at [[point_coord]]) { float2 d = (at - 0.5) * 5; return exp(-dot(d, d) / 2.88); }
fragment float4 globeSplatBlur(GlobeQuad in [[stage_in]], constant float &step [[buffer(0)]], texture2d<float> src [[texture(0)]]) {
    float s = 0;
    for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) s += exp(-float(i * i + j * j) / 3) * src.sample(flat1, screen(in.uv) + float2(i, j) * step / 256).r;
    return s / 8.76;
}

struct FlakeOut { float4 position [[position]]; float2 corner; float4 color [[flat]]; float2 shape [[flat]]; };

static float bend(float phi, float2 p, float2 cam, float eta) {
    float2 s = float2(cos(phi), sin(phi)), dI = normalize(s - cam); float ci = -dot(dI, s), k = 1 - eta * eta * (1 - ci * ci);
    float2 tr = eta * dI + (eta * ci - sqrt(max(k, 0.0))) * s, w = p - s;
    return tr.x * w.y - tr.y * w.x;
}
/// Where on the ball must the eye look to see `P` inside the liquid?
static bool lookAt(float3 P, float3 C, thread float3 &S) {
    float c = length(C); float3 ex = C / c, py = P - dot(P, ex) * ex; float pyl = length(py);
    if (pyl < 1e-5) { S = ex; return true; }
    float3 ey = py / pyl; float2 p = float2(dot(P, ex), pyl), cam = float2(c, 0); const float eta = 1 / 1.34;
    float pm = acos(1 / c) - 0.003, a = clamp(asin(saturate(p.y)), 0.0, pm), b = min(a * 1.3 + 0.02, pm), fa = bend(a, p, cam, eta), fb = bend(b, p, cam, eta);
    for (int i = 0; i < 7; i++) { float dn = fb - fa; if (abs(dn) < 1e-9) break; float cn = clamp(b - fb * (b - a) / dn, 0.0, pm); a = b; fa = fb; b = cn; fb = bend(b, p, cam, eta); }
    S = cos(b) * ex + sin(b) * ey;
    return abs(fb) < 4e-3;
}

vertex FlakeOut globeFlakeVertex(uint vid [[vertex_id]], uint id [[instance_id]], constant GlobeU &u [[buffer(0)]], const device GlobeFlake *flakes [[buffer(1)]],
                                 texture2d<float> env [[texture(0)]], texture2d<float> snow [[texture(1)]], texture2d<float> top [[texture(2)]], array<texture2d<float>, 5> layers [[texture(3)]]) {
    FlakeOut o; GlobeFlake k = flakes[id]; float fid = float(id); FlakeKind f = flakeKind(fid, u.mix.xy);
    float2 corner = float2(vid & 1 ? 1 : -1, vid & 2 ? 1 : -1); bool resting = k.p.w > 0.5;
    bool onPerson = resting && top.sample(dots, k.p.xz * 0.5 + 0.5, level(0)).g > 0.5;
    float size = onPerson ? max(f.size, 0.010) * 1.1 : f.size, h5 = hash11(fid * 5.71 + 2.2), h6 = hash11(fid * 0.913 + 4.4);
    float3 n = normalize(k.n.xyz), x = k.p.xyz, camL = u.camL.xyz, dir0 = normalize(x - camL);
    float fc = dot(n, dir0), mn = f.kind == 1 ? 0.6 : 0.22; if (abs(fc) < mn) n = normalize(n + dir0 * ((fc < 0 ? -mn : mn) - fc));
    float rot = h5 * 6.2832; float3 t0 = normalize(cross(n, abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0))), b0 = cross(n, t0), t = cos(rot) * t0 + sin(rot) * b0, b = cross(n, t);
    float3 arm = corner.x * t + corner.y * b, pc = x + size * (corner.x * t + corner.y * b * (0.7 + 0.3 * h6));
    if (!resting) pc += k.v.xyz * min(1.0, 6 / length(k.v.xyz)) * u.res.w * 0.5 * (dot(k.v.xyz, arm) > 0 ? 1 : -1);   // a short streak, however fast
    float r = length(pc); if (r > 0.992) pc *= 0.992 / r;
    float3 S; bool ok = lookAt(pc, camL, S); float vis = ok ? 1 : 0; float3 seg = pc - S;
    for (int i = 0; i < int(u.mix.z); i++) {   // behind a card, or the drift?
        float tt = (u.layer[i].x - S.z) / (abs(seg.z) < 1e-5 ? 1e-5 : seg.z); if (tt <= 0 || tt >= 1) continue;
        float2 q = ((S + seg * tt).xy - u.rect[i].xy) / u.rect[i].zw; if (any(q <= 0) || any(q >= 1)) continue;
        vis *= 1 - layers[i].sample(edge, float2(q.x, 1 - q.y), level(0.5)).a * (u.layer[i].z > 0.5 ? 1 : u.layer[i].w);
    }
    if (u.glitter.w > 0) vis *= exp(-0.5 * mistAt(u, pc, false) * length(seg));
    for (int i = 1; i <= 3; i++) { float3 q = pc - seg * (0.06 * float(i)); float2 tq = q.xz * 0.5 + 0.5; if (q.y < groundY(q.xz) + snow.sample(flat1, tq, level(0)).r * u.ball.w * (1 - top.sample(dots, tq, level(0)).g) - 0.004) vis = 0; }
    float3x3 R3 = turn(u); o.position = u.vp * float4(u.ball.xyz + R3 * S, 1); o.position.z -= 1e-4 * o.position.w;
    // White plastic lit from everywhere, with a glint of the room as it turns.
    float3 vin = normalize(seg), KL = normalize(float3(u.keyL.xy, max(u.keyL.z, 0.25))); float facing = abs(dot(n, KL)), nv = abs(dot(n, vin)); bool glitter = f.kind == 2;
    float3 L = u.amb.rgb * 0.85 + u.keyIn.rgb * (0.2 + 0.8 * facing * facing);
    for (int i = 0; i < 4; i++) { float3 d = u.lampAt[i].xyz - x; L += u.lampCol[i].rgb * 0.8 / (1 + dot(d, d) / (u.lampAt[i].w * u.lampAt[i].w)); }
    float3 glint = envLod(env, R3 * reflect(vin, n), glitter ? 1.2 : 2.6), base = glitter ? u.glitter.rgb * 0.25 : float3(0.82 + 0.18 * h6);
    float3 col = base * L + glint * (glitter ? 0.9 : 0.06 + 0.5 * pow(1 - nv, 4.0)) * (glitter ? u.glitter.rgb * 3 : float3(1.2));
    float alpha = (f.kind == 1 ? 0.75 : 0.95) * vis; if (resting && !onPerson) alpha *= 0.32;   // mostly the drift shows
    // Snow on the shoulders of someone who isn't there yet, or has gone, would hang in the air.
    if (onPerson) for (int i = 0; i < int(u.mix.z); i++) if (u.layer[i].z < 0.5 && abs(x.z - u.layer[i].x) < u.layer[i].y + 0.01) alpha *= u.layer[i].w;
    o.color = float4(col, alpha); o.corner = corner; o.shape = float2(h5, f.kind);
    return o;
}
fragment float4 globeFlake(FlakeOut in [[stage_in]]) {
    float a = atan2(in.corner.y, in.corner.x), sides = in.shape.y == 2 ? 6 : 5 + floor(in.shape.x * 3), seg = 6.2832 / sides, m = a + in.shape.x * 6.28;
    float ca = cos(m - seg * floor(m / seg) - seg * 0.5), rad = length(in.corner) * ca / cos(seg * 0.5);
    float al = (in.shape.y == 1 ? smoothstep(1.0, 0.2, length(in.corner)) : smoothstep(1.0, 0.78, rad)) * in.color.a;
    if (al < 0.004) discard_fragment();
    return float4(in.color.rgb * al, al);
}

// MARK: The table

struct TableOut { float4 position [[position]]; float3 pos; };
constant float4 tableExt = float4(-9, -7.5, 9, 14);
vertex TableOut globeTableVertex(uint v [[vertex_id]], constant GlobeU &u [[buffer(0)]]) {
    float2 p = mix(tableExt.xy, tableExt.zw, float2(v & 1, v >> 1)); float3 w = float3(p.x, 0, p.y);
    return { u.vp * float4(w, 1), w };
}
fragment float4 globeTable(TableOut in [[stage_in]], constant GlobeU &u [[buffer(0)]], texture2d<float> env [[texture(0)]], depth2d<float> shadow [[texture(1)]],
                           texture2d<float> mirror [[texture(2)]], texture2d<float> caustic [[texture(3)]]) {
    float3 P = in.pos, Vv = u.cam.xyz - P; float dist = length(Vv), focus = u.res.z; float3 V = Vv / dist;
    float blur = saturate(abs(dist - focus) / focus * u.rim.w), rough, bump, lift = u.keyW.w;
    float3 alb = tableAlbedo(u, P.xz, blur * 2.5, rough, bump); float dBase = max(length(P.xz) - u.baseCol.w, 0.0);
    // The base's soft shadow, wider the further it falls.
    float4 lp = u.lightVP * float4(P, 1); float3 sc = float3(lp.x * 0.5 + 0.5, 0.5 - lp.y * 0.5, lp.z);
    float lit = 0, rad = 0.006 + 0.03 * dBase + 0.14 * lift, jit = hash21(in.position.xy) * 6.2832;
    for (int i = 0; i < 20; i++) { float rr = sqrt((float(i) + 0.5) / 20) * rad, th = float(i) * 2.39996 + jit; lit += step(sc.z - 0.004, shadow.sample(dots, sc.xy + rr * float2(cos(th), sin(th)))); }
    lit /= 20;
    // The ball's: a dark ring, with the light it gathered thrown into the middle.
    float3 rel = P - u.ball.xyz, K = u.keyW.xyz; float dAx = -dot(rel, K), rho = length(rel + K * dAx);
    float3 key = u.keyCol.rgb * max(K.y, 0.0) * lit * (dAx > 0 ? caustic.sample(flat1, float2(rho / 1.8, dAx / 6)).r : 1.0);
    float3 toC = u.ball.xyz - P; float dC = length(toC);
    float ao = saturate((1 - 0.72 * exp(-dBase * dBase / (0.10 + 0.5 * lift)) * exp(-lift * 3)) * (1 - 0.45 * (toC.y / dC) / (dC * dC) * 1.6));
    float3 irr = envRough(env, float3(0, 1, 0), 1) * 1.1, col = alb * (irr * ao + key) + alb * u.glow.rgb * 0.10 / (1 + dot(P.xz, P.xz) * 0.5) * ao;
    float3 N = normalize(float3(bump * 0.05, 1, bump * 0.03)); float nv = saturate(dot(N, V)), F = 0.04 + 0.96 * pow(1 - nv, 5.0);
    // Blurred mips are coarse: spread the samples or a light shows as a square.
    float lo = rough * 6, wS = 0; float2 tx = 0.8 * exp2(ceil(lo)) / float2(env.get_width(), env.get_height()), eq = dirToEq(reflect(-V, N)); float3 envR = 0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { float w = exp(-0.5 * float(x * x + y * y)); envR += w * env.sample(around, eq + tx * float2(x, y), level(lo)).rgb; wS += w; }
    float4 rf = mirror.sample(edge, in.position.xy / u.res.xy, level(rough * 7 + 0.6 + blur * 3));
    col += (envR / wS * (1 - saturate(rf.a)) + rf.rgb) * F * u.tableLight.w * mix(1.0, ao, 0.5);
    if (int(u.tableA.w + 0.5) == 2) col += u.tableB.rgb * irr * pow(1 - nv, 3.0) * 1.5 * ao;
    float a = smoothstep(0.0, 0.35 + 3 * blur, min(min(P.x - tableExt.x, tableExt.z - P.x), P.z - tableExt.y));   // the far edge melts away
    return float4(col * a, a);
}

// MARK: Light on the lens

fragment float4 globeDown(GlobeQuad in [[stage_in]], constant float &first [[buffer(0)]], texture2d<float> src [[texture(0)]]) {
    float2 t = 1 / float2(src.get_width(), src.get_height()), uv = screen(in.uv); float3 c = src.sample(flat1, uv).rgb * 4;
    for (int i = 0; i < 4; i++) c += src.sample(flat1, uv + t * float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1)).rgb;
    c /= 8; if (first > 0.5) c = min(c / (1 + max3(c.r, c.g, c.b) * 0.02), 40.0);
    return float4(c, 1);
}
fragment float4 globeUp(GlobeQuad in [[stage_in]], texture2d<float> src [[texture(0)]]) {
    float2 t = 0.5 / float2(src.get_width(), src.get_height()), uv = screen(in.uv); float3 c = 0;
    for (int i = 0; i < 4; i++) c += src.sample(flat1, uv + t * float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1)).rgb;
    return float4(c / 4, 1);
}
/// Narkowicz's fit to the ACES curve (CC0), half of it on brightness alone so warm lights roll off
/// to cream and not orange.
static float3 aces(float3 x) { return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)); }
fragment float4 globeFinal(GlobeQuad in [[stage_in]], constant GlobeU &u [[buffer(0)]], texture2d<float> src [[texture(0)]], texture2d<float> bloom [[texture(1)]]) {
    float2 uv = screen(in.uv), q = in.uv - 0.5;
    float3 c = mix(src.sample(flat1, uv).rgb, bloom.sample(flat1, uv).rgb, u.post.y) * u.post.x * (1 - u.post.z * smoothstep(0.08, 0.75, dot(q, q)));
    c = max(c, 0.0); float l = dot(c, float3(0.2126, 0.7152, 0.0722)), la = aces(float3(l)).x; float3 b = c * (la / max(l, 1e-5));
    c = mix(aces(c), saturate(mix(b, float3(la), saturate((la - 0.55) * 1.6))), 0.45);
    c = mix(12.92 * c, 1.055 * pow(max(c, 1e-6), 1 / 2.4) - 0.055, step(0.0031308, c));
    // Only enough to hide the steps of eight bits, and still: the book lays its own grain over everything (StoryStage.grain).
    return float4(c + (hash21(in.position.xy) - 0.5) * u.post.w, 1);
}
