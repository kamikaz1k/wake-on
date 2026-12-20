#include <metal_stdlib>
using namespace metal;

// The blizzard the storybook opens in, simulated. The air is a fluid on a grid (StormAir steps it):
// wind drives it, it goes round the globe, sheds eddies there, and carries a fog of fine snow. Some
// fifty thousand flakes hang in the room before and behind the globe, each with its own weight and
// drag, blown by that air and by finer turbulence. Lengths are in screen widths where the globe
// stands (distance 1), from the middle of the screen, y down; a flake's `x`, `y` are in the room,
// so on screen it's at xy / z.

struct StormU {
    float4 step;    // half the screen's height, seconds in this step, time, how long it has been clearing (-1: not)
    float4 globe;   // x, y, radius; how far below the eye the table is
    float4 wind;    // the wind's x and y, how hard it blows (0…1), the burst of air that clears it
    float4 air;     // the storm's colour; how much of everything there is (Reduce Motion fades it)
    float4 view;    // pixels across, light behind the storm, shutter, a number for this step
};
struct StormFlake { float4 p, v; };   // w: seconds lying on the table (-1 gone, 0 in the air); its own number

constexpr sampler field(filter::linear, address::clamp_to_edge);
constant float stormWide = 0.65, stormMore = 0.15;   // the grid reaches a little past the screen
constant float stormNear = 0.32, stormFar = 4.0;

static float h1(float n) { return fract(sin(n * 127.1 + 311.7) * 43758.5453); }
static float h3(float3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
static float n3(float3 p) {
    float3 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    float4 a = float4(h3(i), h3(i + float3(1, 0, 0)), h3(i + float3(0, 1, 0)), h3(i + float3(1, 1, 0)));
    float4 b = float4(h3(i + float3(0, 0, 1)), h3(i + float3(1, 0, 1)), h3(i + float3(0, 1, 1)), h3(i + 1));
    a = mix(a, b, f.z); return mix(mix(a.x, a.y, f.x), mix(a.z, a.w, f.x), f.y);
}
static float2 toGrid(float2 p, constant StormU &u) { return p / float2(2 * stormWide, 2 * (u.step.x + stormMore)) + 0.5; }
static float2 fromGrid(float2 uv, constant StormU &u) { return (uv - 0.5) * float2(2 * stormWide, 2 * (u.step.x + stormMore)); }
/// The wind goes round the globe. The air that clears the storm comes from before it, and is in its way no more.
static bool solid(float2 p, constant StormU &u) { return u.step.w < 0 && distance(p, u.globe.xy) < u.globe.z; }

// MARK: The air

/// Carries the air along with itself, and adds what drives it: the wind, with gusts in it as large
/// as a window, the burst that clears the storm, and the spin of small eddies a grid would lose.
kernel void stormFlow(uint2 gid [[thread_position_in_grid]], constant StormU &u [[buffer(0)]], texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]]) {
    float2 size = float2(to.get_width(), to.get_height()), uv = (float2(gid) + 0.5) / size, p = fromGrid(uv, u); float dt = u.step.y, cell = 2 * stormWide / size.x;
    if (solid(p, u)) { to.write(float4(0), gid); return; }
    float2 v = from.sample(field, uv, level(0)).xy; v = from.sample(field, toGrid(p - v * dt, u), level(0)).xy;
    // Curl here and either side, to wind eddies up again.
    float2 ex = float2(1 / size.x, 0), ey = float2(0, 1 / size.y);
    #define CURL(q) ((from.sample(field, q + ex, level(0)).y - from.sample(field, q - ex, level(0)).y - from.sample(field, q + ey, level(0)).x + from.sample(field, q - ey, level(0)).x) / (2 * cell))
    float w = CURL(uv); float2 slope = float2(abs(CURL(uv + 2 * ex)) - abs(CURL(uv - 2 * ex)), abs(CURL(uv + 2 * ey)) - abs(CURL(uv - 2 * ey)));
    slope /= length(slope) + 1e-3;
    v += dt * 0.35 * cell * 4 * w * float2(slope.y, -slope.x);
    // The wind comes in gusts that travel with it.
    float3 q = float3(p * 2.3 - u.wind.xy * u.step.z * 0.9, u.step.z * 0.35);
    float gust = 0.35 + 1.3 * n3(q), veer = 1.5 * (n3(q + 17.3) - 0.5); float2 blow = u.wind.xy * gust; blow += veer * float2(-blow.y, blow.x);
    v += (blow - v) * (1 - exp(-dt * 2.6 * u.wind.z));
    // The burst turns as it goes out.
    float2 d = p - u.globe.xy; float r = max(length(d), 1e-3), ring = exp(-pow((r - u.globe.z * 0.6) / 0.16, 2.0));
    v += dt * u.wind.w * ring * (3.2 * float2(d.y, -d.x) + 2.0 * d) / r;
    v *= exp(-dt * mix(1.1, 0.15, u.wind.z));
    to.write(float4(v, 0, 0), gid);
}

/// How much more air leaves a place than comes to it; the burst is new, clear air.
kernel void stormSpread(uint2 gid [[thread_position_in_grid]], constant StormU &u [[buffer(0)]], texture2d<float> flow [[texture(0)]], texture2d<float, access::write> to [[texture(1)]]) {
    float2 size = float2(to.get_width(), to.get_height()), uv = (float2(gid) + 0.5) / size; float cell = 2 * stormWide / size.x;
    float2 ex = float2(1 / size.x, 0), ey = float2(0, 1 / size.y);
    float out = (flow.sample(field, uv + ex, level(0)).x - flow.sample(field, uv - ex, level(0)).x + flow.sample(field, uv + ey, level(0)).y - flow.sample(field, uv - ey, level(0)).y) / (2 * cell);
    float r = distance(fromGrid(uv, u), u.globe.xy), fresh = u.wind.w * 7 * exp(-pow(r / (u.globe.z * 0.62), 2.0));
    to.write(float4(out - fresh, fresh, 0, 0), gid);
}

/// One round of evening the pressure out.
kernel void stormPress(uint2 gid [[thread_position_in_grid]], constant StormU &u [[buffer(0)]], texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], texture2d<float> spread [[texture(2)]]) {
    int2 size = int2(to.get_width(), to.get_height()), at = int2(gid); float cell = 2 * stormWide / size.x, here = from.read(gid).x, sum = 0;
    const int2 ways[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };
    for (int i = 0; i < 4; i++) {
        int2 n = at + ways[i];
        if (any(n < 0) || any(n >= size)) continue;   // open: no pressure out there
        sum += solid(fromGrid((float2(n) + 0.5) / float2(size), u), u) ? here : from.read(uint2(n)).x;
    }
    to.write(float4((sum - cell * cell * spread.read(gid).x) / 4), gid);
}

/// Air only goes where there's room for it: what the pressure pushes back is taken off.
kernel void stormSettle(uint2 gid [[thread_position_in_grid]], constant StormU &u [[buffer(0)]], texture2d<float> flow [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], texture2d<float> press [[texture(2)]]) {
    float2 size = float2(to.get_width(), to.get_height()), uv = (float2(gid) + 0.5) / size, p = fromGrid(uv, u); float cell = 2 * stormWide / size.x;
    if (solid(p, u)) { to.write(float4(0), gid); return; }
    float2 ex = float2(1 / size.x, 0), ey = float2(0, 1 / size.y); float here = press.sample(field, uv, level(0)).x;
    #define PRESS(q) (solid(fromGrid(q, u), u) ? here : press.sample(field, q, level(0)).x)
    float2 v = flow.sample(field, uv, level(0)).xy - float2(PRESS(uv + ex) - PRESS(uv - ex), PRESS(uv + ey) - PRESS(uv - ey)) / (2 * cell);
    // Never into the glass.
    float2 d = p - u.globe.xy; float r = length(d);
    if (u.step.w < 0 && r < u.globe.z + 2 * cell) { float in = dot(v, d) / r; if (in < 0) v -= in * d / r; }
    to.write(float4(clamp(v, -6, 6), 0, 0), gid);
}

/// The fog of fine snow goes with the air. The storm keeps bringing more, in banks; fresh air thins it.
kernel void stormFog(uint2 gid [[thread_position_in_grid]], constant StormU &u [[buffer(0)]], texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],
                     texture2d<float> flow [[texture(2)]], texture2d<float> spread [[texture(3)]]) {
    float2 size = float2(to.get_width(), to.get_height()), uv = (float2(gid) + 0.5) / size, p = fromGrid(uv, u); float dt = u.step.y;
    // Eddies too small for the grid to keep fray its edges.
    float2 v = flow.sample(field, uv, level(0)).xy; float3 e = float3(p * 5.5, u.step.z * 0.7);
    float a = n3(e + float3(0, 0.08, 0)) - n3(e - float3(0, 0.08, 0)) + 0.5 * (n3(2.3 * e + float3(0, 0.16, 0)) - n3(2.3 * e - float3(0, 0.16, 0)));
    float b = n3(e + float3(0.08, 0, 0)) - n3(e - float3(0.08, 0, 0)) + 0.5 * (n3(2.3 * e + float3(0.16, 0, 0)) - n3(2.3 * e - float3(0.16, 0, 0)));
    v += (0.10 + 0.55 * min(length(v), 1.2)) * float2(a, -b) * 3;
    float c = from.sample(field, toGrid(p - v * dt, u), level(0)).x;
    float3 q = float3(p * 3.1 - u.wind.xy * u.step.z * 1.1, u.step.z * 0.5);
    float bank = 0.30 + 0.95 * n3(q) + 0.45 * n3(q * 2.7 + 9);
    c += (bank - c) * (1 - exp(-dt * 2.2 * u.wind.z));
    c *= exp(-dt * (spread.sample(field, uv, level(0)).y + (u.step.w >= 0 ? 0.2 + 1.1 * smoothstep(0.5, 2.4, u.step.w) : 0)));
    to.write(float4(max(c, 0.0)), gid);
}

// MARK: The flakes

static float flakeSize(float id) { float h = h1(id * 0.731 + 5.0); return 0.0011 + 0.0034 * h * h * h; }
static float3 anywhere(float id, float n, constant StormU &u) {
    float z = pow(mix(pow(stormNear, 3.0), pow(stormFar, 3.0), h1(id * 0.317 + n)), 1 / 3.0);
    return float3((h1(id * 0.113 + n * 1.7) - 0.5) * 2 * stormWide * z, (h1(id * 0.571 + n * 2.3) - 0.5) * 2 * (u.step.x + stormMore) * z, z);
}

kernel void stormScatter(uint gid [[thread_position_in_grid]], constant StormU &u [[buffer(0)]], device StormFlake *flakes [[buffer(1)]]) {
    float id = float(gid % 65536);
    flakes[gid] = { float4(anywhere(id, 3.1, u), 0), float4(u.wind.xy, 0, id) };
}

/// Turbulence finer than the grid, in all three directions, that neither gathers nor thins the snow.
static float3 eddies(float3 p, float t) {
    const float e = 0.06; float3 q = p * 2.6 + float3(0, 0, t * 0.8);
    #define POT(x) float3(n3(x), n3((x) + 31.4), n3((x) - 47.1))
    float3 a = POT(q + float3(e, 0, 0)) - POT(q - float3(e, 0, 0)), b = POT(q + float3(0, e, 0)) - POT(q - float3(0, e, 0)), c = POT(q + float3(0, 0, e)) - POT(q - float3(0, 0, e));
    return float3(b.z - c.y, c.x - a.z, a.y - b.x) / (2 * e);
}

kernel void stormSnow(uint gid [[thread_position_in_grid]], constant StormU &u [[buffer(0)]], device StormFlake *flakes [[buffer(1)]], texture2d<float> flow [[texture(0)]]) {
    StormFlake k = flakes[gid]; float id = k.v.w, dt = u.step.y, t = u.step.z; float3 x = k.p.xyz, v = k.v.xyz; bool clearing = u.step.w >= 0;
    if (k.p.w < 0) return;
    if (k.p.w > 0) { k.p.w += dt; flakes[gid] = k; return; }   // lying on the table, melting
    float size = flakeSize(id), h = h1(id * 1.9 + 2), tall = u.step.x + stormMore;
    // The air where it is, and how fast it falls in it: large ones faster.
    float2 blow = flow.sample(field, toGrid(x.xy / x.z, u), level(0)).xy;
    float lively = 0.10 * u.wind.z + 0.13 * length(blow);
    float3 air = float3(blow, -0.22 * u.wind.z) + lively * eddies(x, t);
    float fall = (0.10 + 62 * size) * (0.75 + 0.5 * h), heavy = 0.05 + 34 * size;
    // A flake is a plate: it slides from side to side as it falls.
    float way = t * (2.2 + 3 * h) + id; float3 slide = 0.35 * fall * float3(sin(way), 0.25 * sin(2 * way), cos(way * 0.83));
    float3 target = air + slide + float3(0, fall, 0);
    v = mix(target, v, exp(-dt / heavy)); x += v * dt;
    // Off the glass.
    float3 d = x - float3(u.globe.xy, 1); float r = length(d), most = u.globe.z + 0.004;
    if (r < most) { d /= max(r, 1e-4); x = float3(u.globe.xy, 1) + d * most; float into = dot(v, d); if (into < 0) v -= 1.1 * into * d; }
    float gone = 0;
    if (clearing && x.y > u.globe.w && v.y > 0 && x.z < 3) { x.y = u.globe.w; v = 0; gone = 1e-3; }
    else if (x.z < stormNear || x.z > stormFar || abs(x.x) > stormWide * x.z * 1.02 || abs(x.y) > tall * x.z * 1.02) {
        if (clearing) gone = -1;
        else if (x.z < stormNear || x.z > stormFar) x = anywhere(id, u.view.w, u);
        else {   // out of one side, in at the other
            float2 edge = float2(stormWide, tall) * x.z; x.xy -= 2 * edge * float2(abs(x.x) > edge.x ? sign(x.x) : 0, abs(x.y) > edge.y ? sign(x.y) : 0);
            x.y = clamp(x.y, -edge.y, edge.y); x.x = clamp(x.x, -edge.x, edge.x);
        }
    }
    flakes[gid] = { float4(x, gone), float4(v, id) };
}

// MARK: Drawing

struct StormOut { float4 position [[position]]; float2 at; };
vertex StormOut stormFogVertex(uint v [[vertex_id]]) { float2 c = float2(v & 1 ? 1 : -1, v & 2 ? 1 : -1); return { float4(c, 0, 1), c }; }

static float fogCover(float c, constant StormU &u) { return u.step.w < 0 ? 1 : min(1.02 * (1 - exp(-4.5 * c)), 1.0); }
static float3 stormAir(float2 p, float c, constant StormU &u) {
    float2 d = p - u.globe.xy; float r2 = dot(d, d);
    float3 col = u.air.rgb * (0.80 + 0.26 * min(c, 1.6)) * (1.02 + 0.10 * p.y / u.step.x);
    return col + float3(1.0, 0.70, 0.38) * u.view.y * (0.24 * exp(-r2 * 7) * (1.3 - 0.5 * min(c, 1.6)) + 0.06 * exp(-r2 * 1.5));
}

fragment float4 stormFogFragment(StormOut in [[stage_in]], constant StormU &u [[buffer(0)]], texture2d<float> fog [[texture(0)]]) {
    float2 p = float2(in.at.x * 0.5, -in.at.y * u.step.x); float c = fog.sample(field, toGrid(p, u), level(0)).x;
    float3 col = stormAir(p, c, u) + (h3(float3(in.position.xy, 1)) - 0.5) / 255;
    return float4(min(col, 1.0), 1) * fogCover(c, u) * u.air.w;
}

struct FlakeOut { float4 position [[position]]; float2 at; float4 color [[flat]]; float2 look [[flat]]; };

vertex FlakeOut stormFlakeVertex(uint vid [[vertex_id]], uint id [[instance_id]], constant StormU &u [[buffer(0)]], const device StormFlake *flakes [[buffer(1)]],
                                 constant float2 &lens [[buffer(2)]], texture2d<float> fog [[texture(0)]]) {
    StormFlake k = flakes[id]; FlakeOut o; o.position = float4(3, 3, 0, 1); o.at = 0; o.color = 0; o.look = 0;
    float3 x = k.p.xyz; float2 s = x.xy / x.z; float melted = 1 - smoothstep(0.4, 1.4, k.p.w);
    if (k.p.w < 0 || melted <= 0 || abs(s.x) > 0.6 || abs(s.y) > u.step.x + 0.1) return o;
    float c = fog.sample(field, toGrid(s, u), level(0)).x, hidden = fogCover(c, u);
    // Further than the globe, there's the globe in the way, and then the room's far wall.
    float seen = x.z < 1 ? 1 : mix((1 - smoothstep(0.96, 1.02, (u.globe.z + 0.01) / max(distance(s, u.globe.xy), 1e-4))) * (1 - smoothstep(1.6, 2.6, x.z)), 1.0, hidden);
    // As a lens sees it: its size, the disc it opens into out of focus, and the way it goes while the shutter is open.
    float real = flakeSize(k.v.w) / x.z, open = max(lens.x * abs(x.z - 1) / x.z - lens.y, 0.0), least = 0.8 / u.view.x, r = max(sqrt(real * real + open * open), least);
    float2 v = (k.v.xyz.xy - s * k.v.z) / x.z * u.view.z * 0.5; float run = length(v); float2 along = run > 1e-5 ? v / run : float2(0, 1);
    float2 corner = float2(vid & 1 ? 1 : -1, vid & 2 ? 1 : -1), p = s + along * corner.y * (r + run) + float2(-along.y, along.x) * corner.x * r;
    // Spread wider, it covers less.
    float cover = 1.7 * real * real / (r * r) * r / (r + 0.64 * run);
    float3 white = float3(0.96, 0.98, 1.0) + float3(0.10, 0.0, -0.12) * u.view.y * exp(-6 * distance_squared(s, u.globe.xy));
    float3 col = mix(white, stormAir(s, c, u) * 1.12, (1 - exp(-0.38 * x.z)) * hidden);
    o.position = float4(p.x * 2, -p.y / u.step.x, 0, 1);
    o.at = corner; o.color = float4(col, saturate(cover) * seen * melted * u.air.w); o.look = float2(saturate(open / max(real, 1e-5) * 0.5), k.v.w);
    return o;
}

fragment float4 stormFlakeFragment(FlakeOut in [[stage_in]]) {
    // A clump of crystals, no two alike; out of focus an even disc.
    float a = atan2(in.at.y, in.at.x), d = length(in.at) * (1 + (1 - in.look.x) * (0.16 * sin(3 * a + in.look.y) + 0.10 * sin(5 * a + 2.3 * in.look.y)));
    float shape = mix(1 - smoothstep(0.25, 0.95, d), (1 - smoothstep(0.86, 1.0, d)) * (0.85 + 0.15 * d), in.look.x);
    return float4(in.color.rgb, 1) * in.color.a * shape;
}
