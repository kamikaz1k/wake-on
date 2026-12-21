#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Draws the year storybook: every sprite `StoryStage` places, in order, on one quad each.
// Colours are premultiplied, so light is added by leaving alpha at 0.

struct StorySprite { float4 place, look, color, clip, extra; };

struct StoryVertex {
    float4 position [[position]];
    float2 at;      // -1…1 across the sprite
    float2 world;   // screen widths from the middle, y down
    float4 look [[flat]];
    float4 color [[flat]];
    float4 clip [[flat]];
    float4 extra [[flat]];
    float2 size [[flat]];
};

vertex StoryVertex storyVertex(uint v [[vertex_id]], uint i [[instance_id]],
                               const device StorySprite *sprites [[buffer(0)]], constant float &height [[buffer(1)]]) {
    StorySprite s = sprites[i];
    float2 corner = float2(v & 1 ? 1 : -1, v & 2 ? 1 : -1);
    float2 p = corner * s.place.zw;
    float c = cos(s.look.x), n = sin(s.look.x);
    float2 world = s.place.xy + float2(p.x * c - p.y * n, p.x * n + p.y * c);
    StoryVertex out;
    out.position = float4(world.x * 2, -world.y * 2 / height, 0, 1);
    out.at = corner; out.world = world;
    out.look = s.look; out.color = s.color; out.clip = s.clip; out.extra = s.extra; out.size = s.place.zw;
    return out;
}

static float hash1(float n) { return fract(sin(n * 127.1 + 311.7) * 43758.5453); }
static float hash2(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
static float noise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    return mix(mix(hash2(i), hash2(i + float2(1, 0)), f.x), mix(hash2(i + float2(0, 1)), hash2(i + 1), f.x), f.y);
}

static float3 backdrop(float2 w, float4 top, float4 low, float4 extra) {
    float cam = extra.x, t = extra.y, half_ = extra.z, ground = extra.w;
    float v = saturate((w.y + half_) / (ground + half_));
    float3 c = mix(top.rgb, low.rgb, pow(v, 1.7));
    // Stars, fading towards the horizon.
    float2 sp = float2(w.x + cam * 0.05, w.y) * 26, cell = floor(sp);
    float h = hash2(cell);
    if (h > 0.86) {
        float d = length(fract(sp) - 0.3 - 0.4 * float2(hash2(cell + 7), hash2(cell + 13)));
        c += (0.45 + 0.35 * sin(t * (0.6 + h) + h * 90)) * smoothstep(0.07, 0.0, d) * pow(1 - v, 0.8);
    }
    // Northern light, barely there.
    float curtain = noise(float2((w.x + cam * 0.06) * 3 + t * 0.03, w.y * 0.8 - t * 0.02));
    c += low.rgb * 0.22 * smoothstep(0.45, 0.95, curtain) * (1 - v) * smoothstep(0.0, 0.35, v);
    // Pines on the hills, hazier further away.
    for (int layer = 0; layer < 3; layer++) {
        float L = layer, X = w.x + cam * (0.12 + 0.13 * L) + L * 3.7;
        float ridge = 0.335 + 0.055 * L + 0.022 * sin(X * 3.1 + L * 2) + 0.012 * sin(X * 7.3);
        float s = 0.062 + 0.026 * L, id = floor(X / s);
        float cover = smoothstep(-0.004, 0.004, w.y - ridge);
        for (int k = -1; k <= 1; k++) {
            float n = id + k, tall = (0.075 + 0.085 * hash1(n + L * 31)) * (1 + 0.45 * L);
            float x = X - (n + 0.5 + 0.3 * (hash1(n * 2.3 + L) - 0.5)) * s;
            float d = w.y - (ridge - tall);
            float edge = d * 0.24 * (0.72 + 0.42 * fract(d / tall * 4.5));
            cover = max(cover, step(0, d) * smoothstep(0.004, -0.002, abs(x) - edge));
        }
        float3 pine = mix(low.rgb, top.rgb * 0.55, 0.30 + 0.24 * L);
        c = mix(c, pine, cover);
    }
    // Out-of-focus lights.
    for (int i = 0; i < 12; i++) {
        float n = i, depth = 0.25 + 0.4 * hash1(n + 60);
        float x = hash1(n) * 1.6 - cam * depth; x -= 1.6 * floor(x / 1.6); x -= 0.8;
        float2 p = float2(x, mix(-half_ * 0.55, 0.42, hash1(n + 20)) + 0.012 * sin(t * 0.3 + n));
        float r = 0.022 + 0.05 * hash1(n + 40), d = length(w - p);
        float disc = smoothstep(r, r * 0.86, d) * (0.6 + 0.4 * smoothstep(r * 0.5, r, d));
        float3 tint = i % 3 == 0 ? float3(1, 0.55, 0.42) : i % 3 == 1 ? float3(1, 0.8, 0.5) : float3(0.6, 0.76, 1);
        c += tint * disc * (0.09 + 0.04 * sin(t * 0.7 + n * 2));
    }
    // The snow everything stands on.
    float X = w.x + cam;
    float g = ground + 0.013 * sin(X * 2.1) + 0.007 * sin(X * 5.3 + 1);
    float below = w.y - g, snow = smoothstep(-0.002, 0.003, below);
    below = max(below, 0.0); // exp() below overflowed high above the snow
    float3 white = mix(float3(0.93, 0.96, 1.0), low.rgb + 0.35, 0.16);
    float3 bank = mix(white, white * float3(0.80, 0.87, 0.97), saturate(below * 1.5));
    bank += 0.035 * (noise(float2(X, w.y) * float2(9, 26)) - 0.5) + 0.05 * exp(-below * 60);
    float2 gp = float2(X, w.y) * 120; float gh = hash2(floor(gp));
    if (gh > 0.985) bank += 0.5 * smoothstep(0.4, 0.0, length(fract(gp) - 0.5)) * pow(0.5 + 0.5 * sin(t * 2 + gh * 900), 4.0);
    return mix(c, bank, snow);
}

// Glass over a ball: a bright rim, a window's reflection, and the far side's faint glow.
static float4 glass(float2 p, float r2, float3 tint) {
    float z = sqrt(max(0.0, 1 - r2)), rim = pow(1 - z, 2.6);
    float4 c = float4(mix(tint + 0.25, float3(1), 0.5) * rim * 0.62, rim * 0.22);
    // A window, curved by the ball, top left.
    float2 q = p - float2(-0.46, -0.50); float a = 0.72;
    q = float2(q.x * cos(a) + q.y * sin(a), -q.x * sin(a) + q.y * cos(a));
    q.y += q.x * q.x * 0.9;
    float window = smoothstep(0.27, 0.20, abs(q.x)) * smoothstep(0.085, 0.045, abs(q.y)) * (1 - 0.55 * smoothstep(0.012, 0.004, abs(q.x - 0.02)));
    c.rgb += window * 0.46;
    float2 b = p - float2(0.50, 0.56);
    c.rgb += 0.16 * exp(-dot(b, b) * 26) + 0.55 * exp(-dot(p - float2(-0.62, -0.22), p - float2(-0.62, -0.22)) * 600);
    return c;
}

static float3 photo(texture2d<float> tex, float2 p, float4 extra) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    // Seen through a ball of water: larger in the middle, squeezed at the edge.
    float2 q = p * (0.84 + 0.16 * dot(p, p)) * extra.z + extra.xy;
    return tex.sample(s, q * 0.5 + 0.5).rgb;
}

// MARK: Cut crystal
// scripts/trim/crystal.js traced each crystal once, seen straight on. `cut` holds, side by side for
// each: its facets (normal x and y, how near a facet's edge, cover) and where the light through
// each point comes from (a direction, and how much of it). Directions have y up and z towards the eye.

/// The light of a room from a direction. `rooms` has one room under another: `row` picks.
static float3 roomLight(texture2d<float> rooms, float3 d, float row) {
    constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    d = normalize(d);
    float u = atan2(d.x, -d.z) / 6.28319 + 0.5, v = clamp(acos(clamp(d.y, -1.0, 1.0)) / 3.14159, 0.004, 0.996);
    // Kept as the square root or so of the light, up to eight times white.
    return pow(rooms.sample(s, float2(u, (row + v) / 5), level(0)).rgb, 2.2) * 8;
}

/// A direction the crystal knows, as the room sees it: turned on its thread, then with its swing.
static float3 turned(float3 d, float roll, float turn) {
    float c = cos(turn), s = sin(turn);
    d = float3(d.x * c + d.z * s, d.y, -d.x * s + d.z * c);
    c = cos(roll); s = sin(roll);
    return float3(d.x * c + d.y * s, -d.x * s + d.y * c, d.z);
}

struct Cut { float3 normal; float fresnel, edge, cover; float3 mirrored; float4 from; };

/// `uv`: 0…1 across the crystal. `tile`: its place in `cut` (x, y, size, in pixels). `q`: -1…1,
/// to see a little round it, so a facet isn't one flat colour.
/// How far apart neighbouring pixels are in a picture, as the level of it to read.
static float levelOf(float2 texels) { float2 a = dfdx(texels), b = dfdy(texels); return 0.5 * log2(max(max(dot(a, a), dot(b, b)), 1e-8)); }

// Out of focus, a lens spreads every point into an even disc with an edge, in proportion to its
// light. So: samples spread evenly over a disc (a sunflower's spiral), added up as light and not as
// stored colours, with the light a photo clips at white given back, so a bright point opens into a
// bright disc. A bell-shaped or gamma-space blur only looks smeared.
constant int lensPlaces = 64;
/// The most a point spreads, in radii of what is blurred (`clip.x` 1).
constant float lensReach = 0.2;
static float2 lensAt(int i) { float a = i * 2.39996323; return sqrt((i + 0.5) / lensPlaces) * float2(cos(a), sin(a)); }
/// The level of a picture as coarse as the samples are apart, for a disc this many texels in radius.
static float lensLevel(float texels) { return log2(max(texels * 1.77 / sqrt(float(lensPlaces)), 1e-4)); }
/// A stored colour (times its cover) as light. `spark`: how much more the whitest really was.
static float4 asLight(float4 c, float spark) {
    // By what it adds to the page, not by its own colour: a thin pale veil of glass is no lamp.
    float3 l = pow(max(c.rgb / max(c.a, 1e-3), 0.0), 2.2); float top = max(c.r, max(c.g, c.b));
    return float4(l * (1 + spark * smoothstep(0.82, 1.0, top)) * c.a, c.a);
}
static float4 asStored(float4 c) { return float4(min(pow(c.rgb / max(c.a, 1e-3), 1 / 2.2), 1.0) * c.a, c.a); }
/// The same lens for SwiftUI: the home screen's memories (MemoryOrbit.swift). `spread`: the disc's
/// radius, in points. Porcelain clips nothing at white, so there's no `spark` to give back.
[[ stitchable ]] half4 lensBlur(float2 at, SwiftUI::Layer layer, float spread) {
    float4 c = float4(0);
    for (int i = 0; i < lensPlaces; i++) c += asLight(float4(layer.sample(at + lensAt(i) * spread)), 0);
    return half4(asStored(c / float(lensPlaces)));
}

static Cut cutAt(texture2d<float> cut, texture2d<float> rooms, float2 uv, float3 tile, float2 q, float roll, float turn, float row, float lod) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 size = float2(cut.get_width(), cut.get_height()), at = tile.xy + clamp(uv, 0.015, 0.985) * tile.z;
    float4 facet = cut.sample(s, at / size, level(lod));
    Cut k;
    k.from = cut.sample(s, (at + float2(tile.z, 0)) / size, level(lod));
    k.normal = float3(facet.xy * 2 - 1, 0); k.normal.z = sqrt(max(0.0, 1 - dot(k.normal.xy, k.normal.xy)));
    k.fresnel = 0.045 + 0.955 * pow(1 - k.normal.z, 5.0);
    k.edge = facet.z; k.cover = facet.a * step(max(abs(uv.x - 0.5), abs(uv.y - 0.5)), 0.4925);
    k.mirrored = roomLight(rooms, turned(float3(2 * k.normal.z * k.normal.xy + 0.3 * float2(q.x, -q.y), 2 * k.normal.z * k.normal.z - 1), roll, turn), row);
    return k;
}

/// The room through the crystal: red, green and blue each bent a little differently.
static float3 through(texture2d<float> rooms, float4 from, float2 q, float roll, float turn, float row) {
    float3 d = from.xyz * 2 - 1, bend = d + float3(0, 0, 1), c;
    // The more a ray is bent, the more its colours part; only so far, or the rim turns to foil.
    bend *= 0.035 / max(length(bend), 0.7);
    for (int i = 0; i < 3; i++) c[i] = roomLight(rooms, turned(d + (i - 1) * bend + float3(0.3 * float2(q.x, -q.y), 0), roll, turn), row)[i];
    return c * from.a;
}

/// Glass is clear where nothing shines in it: brightness is cover.
static float4 clearGlass(float3 col, float least, float cover) {
    col = min(col, 1.0);
    float a = max(least, max(col.r, max(col.g, col.b)));
    return float4(col * a, a) * cover;
}

/// The light a round brilliant sends back, `s` from its middle in its own radii. `n`: which stone.
/// The cut as it is: an eight-sided table, a star of small triangles round it, eight kites, and
/// the girdle's facets between their points; through the table, the arrows of the facets below.
/// Each sends back its own piece of the room, so neighbours are bright and dark, and change as
/// the stone turns. `fine`: how much of a facet can be seen, 0…1; too small to see, they're their mean.
static float3 brilliant(texture2d<float> rooms, float2 s, float n, float roll, float turn, float row, float fine) {
    float r = length(s), eighth = atan2(s.y, s.x) / 6.28319 * 8 + 1.7 * n, sector = floor(eighth), t = fract(eighth) - 0.5, side = step(0.0, t);
    float table = 0.52 * 0.924 / cos(t * 0.7854), star = table + 0.20 * (1 - 2 * abs(t)), girdle = 1.0 - 0.30 * (1 - 2 * abs(t));
    float kind, part, gap;   // which facet, and how far to the nearest edge of one
    if (r < table) {
        float arrow = 0.16 * smoothstep(0.0, 0.5, r / table) + 0.05;
        kind = abs(t) < arrow ? 0 : 1; part = sector + 0.5 * side * kind; gap = min(table - r, abs(abs(t) - arrow) * r * 0.785);
    } else if (r < min(star, girdle)) { kind = 2; part = sector; gap = min(r - table, star - r); }
    else if (r > girdle) { kind = 4; part = sector + 0.5 * side; gap = min(r - girdle, abs(t) * r * 0.785); }
    else { kind = 3; part = sector + side; gap = min(abs(r - star), abs(r - girdle)); }
    part = fmod(part + 64, 8.0);
    float h = hash1(part * 5.3 + kind * 19.3 + n * 7.1), way = (part + 0.5 - 1.7 * n) / 8 * 6.28319, steep = kind < 2 ? 1.0 : kind == 2 ? 0.45 : kind == 3 ? 0.7 : 1.0;
    float2 out = float2(cos(way), sin(way)); float3 d = float3(steep * out + 0.5 * (h - 0.5), 0.6 + 0.5 * h), c;
    for (int k = 0; k < 3; k++) c[k] = min(roomLight(rooms, turned(d + float3((k - 1) * 0.10 * out, 0), roll, 3 * turn + 0.4 * n), row)[k], 1.5);
    c = mix(float3(dot(c, float3(0.3, 0.5, 0.2))), c, 0.7);
    float whole = kind == 0 ? 0.28 : kind == 1 ? 0.95 : kind == 2 ? 0.9 : kind == 3 ? 0.75 : 0.5;
    c = whole * (0.30 + 0.35 * h + 0.65 * c) + 0.05 + 0.22 * smoothstep(0.035, 0.0, gap);
    return mix(float3(0.62, 0.64, 0.67) * (1.12 - 0.4 * smoothstep(0.6, 1.0, r)), c, fine);
}

/// One ornament with a photo (`storyFragment` case 19), lit at `uv` (0…1 across its tile). `uv0`'s
/// `fw`: how far a pixel goes, for its edges. Out of focus every point of it is lit like this and
/// averaged; `storyBaubleSharp` lights them once into a picture, for the lens to average that instead.
struct Bauble { float4 color, extra, look; float blur, row, turn, param; int design; float2 disc; float3 print; float lodTile, lodPhoto, fw; };
static float4 baubleAt(Bauble b, float2 uv, texture2d<float> tex, texture2d<float> ornament, texture2d<float> rooms) {
    constexpr sampler ps(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float blur = b.blur, row = b.row, turn = b.turn, param = b.param, lodTile = b.lodTile, lodPhoto = b.lodPhoto, fw = b.fw; int design = b.design;
    float2 disc = b.disc, tile = float2(528, 672), sheet = float2(ornament.get_width(), ornament.get_height());
    float3 print = b.print, light = b.color.rgb, warm = float3(1.0, 0.60, 0.26) * b.extra.w;
    float2 q = float2((uv.x - 0.5) * 2.2, (uv.y - 0.607) * 2.8), in1 = clamp(uv, 0.004, 0.996);
    float4 g = ornament.sample(ps, (in1 + float2(b.extra.z > 0.5 ? 0.0 : 1.0, design)) * tile / sheet, level(lodTile));
    float4 l = ornament.sample(ps, (in1 + float2(2, design)) * tile / sheet, level(lodTile));
    g.rgb *= light;
    if (design == 0 || design == 2) {
        // Clear glass mirrors the room faintly all over: in a pale room that's pale, not a grey veil.
        float thin = 1 - smoothstep(0.45, 0.9, g.a);
        g.rgb += light * b.extra.x * max(g.a - max(g.r, max(g.g, g.b)), 0.0) * thin;
    } else if (design == 1) {
        // Cut crystal: each facet mirrors its own piece of this room, and lets one through.
        // Out of focus too: the baked facets alone go to flat white patches.
        float on = smoothstep(0.03, 0.10, l.g + l.b), room = 1 - smoothstep(0.25, 0.5, l.r);   // not over the photo, and no glare on its window
        g.rgb *= mix(0.2, mix(1.0, 0.7, on), room);
        float2 n = l.gb * 2 - 1; float nz = sqrt(max(1 - dot(n, n), 0.0)), fresnel = 0.05 + 0.95 * pow(1 - nz, 5.0);
        float3 mirrored = roomLight(rooms, turned(float3(2 * nz * n + 0.3 * float2(q.x, -q.y), 2 * nz * nz - 1), b.look.x, turn), row);
        // What comes through is bent, and its colours part: it's that which makes cut glass flash.
        float3 back = float3(-1.5 * n + 0.5 * float2(q.x, -q.y), -0.55), through;
        for (int k = 0; k < 3; k++) through[k] = roomLight(rooms, turned(back + float3((k - 1) * 0.09 * n, 0), b.look.x, -1.2 * turn), row)[k];
        g.rgb += on * b.color.a * min(fresnel * mirrored + 0.26 * through * through * room, 1.6);
        g.rgb = min(g.rgb, g.a * 1.0);
    } else if (design == 4) {
        // Silvered glass: the ball is drawn here, a mirror of this room, old and a little spotted.
        float r = length(q), ball = smoothstep(1.0, 1.0 - 2.8 * fw - 0.5 * disc.y * 2.8, r), nz = sqrt(max(1 - r * r, 0.0));
        float3 mirrored = roomLight(rooms, turned(float3(2 * nz * float2(q.x, -q.y), 2 * nz * nz - 1), b.look.x, turn), row);
        float spots = 0.3 * smoothstep(0.3, 0.8, noise(q * 2.6 + 11.3));
        float3 silver = (0.16 * light + min(mirrored, 2.0) * float3(0.96, 0.95, 0.91) * (0.75 + 0.25 * nz)) * (1 - 0.55 * spots) * b.color.a;
        silver += light * 0.35 * pow(saturate(1 - nz), 3.0);   // the rim catches the whole room
        g += (1 - g.a) * float4(min(silver, 1.0), 1) * ball;
    }
    if (design == 3 && blur < 0.2) {   // well out of focus the baked ones make the better discs
        // Its thirty-one stones, where scripts/trim/ornaments.js set them.
        float each = 6.28319 / 31, round = atan2(-q.y, q.x) / each, n = rint(round), way = n * each;
        float2 from = (float2(q.x, -q.y) - 0.872 * float2(cos(way), sin(way))) / 0.0875;
        float soft = fw * 2.8 / 0.0875, edge = (1 - smoothstep(0.97 - max(soft, 0.04), 0.97, length(from))) * (1 - smoothstep(0.02, 0.2, blur));
        if (edge > 0) g.rgb = mix(g.rgb, min(brilliant(rooms, from, n, b.look.x, turn, row, smoothstep(0.30, 0.10, soft) * 0.75 + 0.25) * (0.35 + 0.65 * light) * b.color.a, 1.0) * g.a, edge);
    }
    if (design == 3) g.rgb *= 1 - 0.6 * smoothstep(0.25, 0.5, l.r);   // the dome over the photo mirrors little
    // Lit by the tree it hangs in: warm from below and behind.
    g.rgb += warm * g.a * (0.10 + 0.30 * smoothstep(-0.6, 1.0, q.y));
    // The photo, in the light that reaches the print through whatever is before it.
    float3 picture = tex.sample(ps, (q - print.xy) / print.z * 0.5 + 0.5, level(lodPhoto)).rgb;
    g.rgb += mix(float3(0.5), picture, param) * l.r * 1.25 * b.color.a * (1 + 0.2 * b.extra.w) * g.a;
    return g;
}

/// What the lens needs of an ornament (case 19 and 23): `places` 1 for it in focus.
static Bauble bauble(StoryVertex in, texture2d<float> tex, texture2d<float> ornament, float2 uv0, float fw, bool sharp) {
    Bauble b;
    b.color = in.color; b.extra = in.extra; b.look = in.look; b.blur = in.clip.x; b.row = in.clip.w; b.turn = in.extra.y; b.param = in.look.w;
    b.design = int(in.clip.y + 0.5); b.disc = b.blur * lensReach / float2(2.2, 2.8); b.fw = fw;
    int design = b.design;
    b.print = design == 0 ? float3(0, -0.02, 0.66) : design == 1 ? float3(0, 0, 0.70) : design == 2 ? float3(0, 0.04, 0.62) : design == 3 ? float3(0, 0, 0.745) : float3(0, 0, 0.72);
    float2 tile = float2(528, 672), photo = float2(tex.get_width(), tex.get_height()) * float2(1.1, 1.4) / b.print.z;
    b.lodTile = levelOf(uv0 * tile); b.lodPhoto = levelOf(uv0 * photo);
    if (!sharp && b.blur > 0.01) { b.lodTile = max(b.lodTile, lensLevel(b.disc.x * tile.x)); b.lodPhoto = max(b.lodPhoto, lensLevel(b.disc.x * photo.x)); }
    return b;
}

/// An out-of-focus ornament lit sharp into its place in a picture of them (`place`: where, 0…1, y
/// down), as light, for case 23 to blur.
vertex StoryVertex storyAtlasVertex(uint v [[vertex_id]], uint i [[instance_id]], const device StorySprite *sprites [[buffer(0)]]) {
    StorySprite s = sprites[i];
    float2 corner = float2(v & 1 ? 1 : -1, v & 2 ? 1 : -1), at = s.place.xy + (corner * 0.5 + 0.5) * s.place.zw;
    StoryVertex out;
    out.position = float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1);
    out.at = corner; out.world = 0;
    out.look = s.look; out.color = s.color; out.clip = s.clip; out.extra = s.extra; out.size = 0;
    return out;
}

fragment float4 storyBaubleSharp(StoryVertex in [[stage_in]], texture2d<float> tex [[texture(0)]], texture2d<float> ornament [[texture(2)]], texture2d<float> rooms [[texture(3)]]) {
    // As light, for it to be averaged as such; `clip.z`: how far a pixel goes on the screen, for its edges.
    float2 uv = in.at * 0.5 + 0.5;
    Bauble b = bauble(in, tex, ornament, uv, in.clip.z, true);
    return asLight(baubleAt(b, uv, tex, ornament, rooms), b.design == 1 ? 1 : 4);
}

fragment float4 storyFragment(StoryVertex in [[stage_in]], texture2d<float> tex [[texture(0)]], texture2d<float> cut [[texture(1)]],
                              texture2d<float> ornament [[texture(2)]], texture2d<float> rooms [[texture(3)]], texture2d<float> rim [[texture(4)]]) {
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_zero);
    float2 p = in.at; int kind = int(in.look.y + 0.5); float alpha = in.look.z, param = in.look.w;
    float4 c = float4(0); float r2 = dot(p, p), d = sqrt(r2), aa = max(fwidth(d), 1e-4);
    if (in.clip.z > 0 && kind != 0) alpha *= smoothstep(0.0, 0.006, in.clip.z - length(in.world - in.clip.xy));

    switch (kind) {
    case 0: return float4(backdrop(in.world, in.color, in.clip, in.extra), 1);
    case 1: { // inside a globe
        float inside = smoothstep(1.0, 1.0 - aa * 1.5, d);
        float3 empty = mix(in.color.rgb * 0.55, in.color.rgb * 1.15, saturate(0.5 + p.y * 0.6));
        float3 col = param > 0 ? mix(empty, photo(tex, p, in.extra), param) : empty;
        col *= 1 - 0.50 * smoothstep(0.62, 1.0, d);
        c = float4(col, 1) * inside; break;
    }
    case 2: { // people, cut out of paper
        float2 q = p * (0.84 + 0.16 * r2) * in.extra.z + in.extra.xy;
        float2 uv = q * 0.5 + 0.5;
        float shade = tex.sample(smooth, uv - float2(0.010, 0.013), level(2)).a * 0.38;
        float4 person = tex.sample(smooth, uv);
        c = person + float4(0, 0, 0, shade) * (1 - person.a);
        c *= smoothstep(1.0, 1.0 - aa * 1.5, d);
        c.rgb *= 1 - 0.4 * smoothstep(0.7, 1.0, d); break;
    }
    case 3: { // snow lying in the globe
        float top = 0.70 + 0.045 * sin(p.x * 3.1 + param) + 0.02 * sin(p.x * 8 + param * 2) + 0.10 * p.x * p.x;
        float a = smoothstep(0.0, 0.016, p.y - top) * smoothstep(1.0, 1.0 - aa * 1.5, d);
        float3 col = in.color.rgb * mix(1.0, 0.74, saturate((p.y - top) * 2.4)) * (0.97 + 0.06 * noise(p * 40));
        col *= 1 - 0.30 * smoothstep(0.75, 1.0, d);
        c = float4(col, 1) * a; break;
    }
    case 4: { // the glass
        float2 q = p * 1.06; float q2 = dot(q, q), e = sqrt(q2);
        float w = fwidth(e);
        if (e < 1) c = glass(q, q2, in.color.rgb) * smoothstep(1.0, 1.0 - w * 2, e);
        // The garland's lights in the top of the glass.
        for (int i = 0; i < 7; i++) {
            float a = -2.45 + 0.29 * i; float2 b = q - 0.90 * float2(cos(a), sin(a));
            c.rgb += float3(1, 0.74, 0.42) * 0.42 * exp(-dot(b, b) * 900) * (0.7 + 0.3 * sin(param * 1.3 + i * 2.0)) * step(e, 1.0);
        }
        c.rgb += (in.color.rgb + 0.3) * 0.22 * smoothstep(0.06, 0.0, abs(e - 1.0)) * step(1.0, e); break;
    }
    case 5: { // turned wood with brass rings
        float y = p.y, w = mix(0.80, 1.0, smoothstep(-1.0, 1.0, y)) - 0.06 * smoothstep(0.16, 0.0, abs(y + 0.55));
        float x = p.x / w, bow = 0.10 * (1 - x * x);
        float a = smoothstep(1.0, 1.0 - fwidth(x) * 2, abs(x)) * smoothstep(0.90 + bow, 0.86 + bow, y) * smoothstep(-1.0, -0.96, y);
        float round = sqrt(max(0.0, 1 - x * x));
        float grain = noise(float2(x * 5, y * 26)) * 0.5 + noise(float2(x * 14, y * 70)) * 0.25;
        float3 wood = in.color.rgb * (0.55 + 0.85 * round) * (0.78 + 0.5 * grain);
        wood += float3(1, 0.8, 0.6) * 0.20 * exp(-pow((x + 0.42) * 5, 2.0));
        float yb = y - bow;
        float ring = max(smoothstep(0.09, 0.07, abs(yb + 0.72)), smoothstep(0.075, 0.055, abs(yb - 0.70)));
        float3 brass = mix(float3(0.42, 0.26, 0.09), float3(1.0, 0.86, 0.52), pow(round, 1.5) * 0.65 + 0.5 * exp(-pow((x + 0.42) * 6, 2.0)));
        c = float4(mix(wood, brass, ring), 1) * a; break;
    }
    case 7: c = tex.sample(smooth, p * 0.5 + 0.5);
        if (param > 0) {   // only its shape counts, in another colour, with a soft shade round it
            float shade = tex.sample(smooth, p * 0.5 + 0.5, level(3.5)).a * in.extra.x;
            c = float4(in.color.rgb, 1) * c.a + float4(0, 0, 0, 1) * (1 - c.a) * shade;
        }
        break;
    case 8: { // a light
        float g = exp(-r2 * 7) * 0.42 + exp(-r2 * 60) * 0.75, edge = saturate(1 - r2);
        c = float4(in.color.rgb * g * edge + float3(1) * exp(-r2 * 190) * 0.8, 0); break;
    }
    case 9: c = float4(in.color.rgb, 1) * (1 - smoothstep(mix(0.25, 0.88, param), 1.0, d)) * 0.95; break;   // `param`: how much of it is the lens's disc
    case 10: { // a heart
        float2 q = float2(abs(p.x), -p.y * 1.05 + 0.10) * 1.15;
        float e = q.x * q.x + pow(q.y - 0.62 * sqrt(q.x), 2.0) - 0.62;
        c = float4(in.color.rgb * (1.05 - 0.25 * p.y), 1) * smoothstep(0.06, -0.06, e); break;
    }
    case 11: { // a petal
        float2 q = float2(p.x / 0.55, p.y); float e = length(float2(q.x * (1.1 + 0.5 * p.y), q.y));
        c = float4(in.color.rgb * (0.86 + 0.2 * smoothstep(0.4, 0.0, abs(p.x))), 1) * smoothstep(0.95, 0.80, e); break;
    }
    case 12: { // a leaf
        float w = 0.52 * (1 - p.y * p.y) * (0.86 + 0.14 * cos(p.y * 22)), e = abs(p.x) - w;
        float vein = smoothstep(0.05, 0.015, min(abs(p.x), abs(abs(p.x) - 0.35 * fract(p.y * 3)) + 0.02));
        float stem = smoothstep(0.05, 0.03, abs(p.x)) * step(0.7, p.y);
        c = float4(in.color.rgb * (1.05 - 0.28 * vein - 0.12 * step(0, p.x)), 1) * max(smoothstep(0.04, -0.04, e), stem); break;
    }
    case 13: // a thread; `param`: how much of it its ends fade over, out of focus
        c = float4(in.color.rgb, 1) * smoothstep(1.0, 0.2, abs(p.x)) * 0.8 * (param > 0 ? smoothstep(1.0, 1 - param, abs(p.y)) : 1); break;
    case 15: c = float4(in.color.rgb, 1) * 0.6 * pow(saturate(1 - d), 1.4); break;
    case 17: { // a baked picture in the room's light; it may repeat sideways (the garland)
        constexpr sampler edge(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 uv = p * 0.5 + 0.5;
        c = tex.sample(edge, uv);
        c.rgb *= in.color.rgb;
        // The garland: the room's light from behind, baked apart, in the room's colour
        // (`clip` x, y, w). It's what the needles round its edge catch, so it adds where there's
        // hardly any cover too, and the outline melts into the light behind it.
        if (param > 0) c.rgb += rim.sample(edge, uv).rgb * float3(in.clip.x, in.clip.y, in.clip.w);
        c *= 1 - smoothstep(1 - in.extra.x, 1.0, abs(p.x)); break;
    }
    case 18: { // its lamps: three lots of them, lit below a line, and what they light
        constexpr sampler edge(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float on = dot(tex.sample(edge, p * 0.5 + 0.5).rgb, in.extra.xyz);
        // Above the foot of the tree only below the line; the snow under it with as many as are on.
        on *= mix(smoothstep(param - 0.05, param + 0.05, p.y), in.color.a, smoothstep(in.clip.x - 0.03, in.clip.x + 0.03, p.y) * step(-1.0, param));
        c = float4(in.color.rgb * on + pow(min(on, 1.0), 4.0) * 0.4, 0) * (1 - smoothstep(1 - in.extra.w, 1.0, abs(p.x))); break;
    }
    case 19: { // a photo in an ornament: one of five, baked with a plain print where the photo goes
        // `ornament` holds them one under another: with gold, with silver, and the light on the
        // print (red; for cut crystal the facets' normals in green and blue). A tile is 2.2 by 2.8
        // of the ball's radius, and the sprite 1.2 of that, with room to spread out of focus
        // (`clip.x`: 0 sharp … 1). `clip.y`: which design. `clip.w`: the room, as a row of `rooms`.
        // It turns a little on its thread: a hair narrower, and what it mirrors goes round.
        float2 uv0 = float2(p.x * 0.6 / cos(in.extra.y) + 0.5, p.y * 0.6 + 0.5);
        Bauble b = bauble(in, tex, ornament, uv0, fwidth(uv0.y), false);
        int places = b.blur > 0.01 ? lensPlaces : 1;
        c = float4(0);
        for (int i = 0; i < places; i++) {
            float2 uv = places > 1 ? uv0 + lensAt(i) * b.disc : uv0;
            if (any(uv < 0) || any(uv > 1)) continue;
            float4 g = baubleAt(b, uv, tex, ornament, rooms);
            c += places > 1 ? asLight(g, b.design == 1 ? 1 : 4) : g;
        }
        c /= float(places);
        if (places > 1) c = asStored(c);
        break;
    }
    case 23: { // case 19 out of focus, from its light (`tex`) at `color` (x, y, width, height)
        float turn = in.extra.y, blur = in.clip.x;
        constexpr sampler flat(filter::linear, address::clamp_to_edge);
        float2 uv0 = float2(p.x * 0.6 / cos(turn) + 0.5, p.y * 0.6 + 0.5), disc = blur * lensReach / float2(2.2, 2.8);
        float2 size = float2(tex.get_width(), tex.get_height()), lo = in.color.xy + 0.5 / size, hi = in.color.xy + in.color.zw - 0.5 / size;
        c = float4(0);
        for (int i = 0; i < lensPlaces; i++) {
            float2 uv = uv0 + lensAt(i) * disc;
            if (any(uv < 0) || any(uv > 1)) continue;
            c += tex.sample(flat, clamp(in.color.xy + uv * in.color.zw, lo, hi), level(0));
        }
        c = asStored(c / float(lensPlaces));
        break;
    }
    case 20: { // a snowflake of cut crystal, turning on its thread; `clip.x`: out of focus, as the ball
        float turn = in.extra.x, design = in.extra.z, blur = in.clip.x, across = max(cos(turn), 0.25); int places = blur > 0.01 ? lensPlaces : 1;
        float3 tile = float3(512 * fmod(design, 2.0), 256 * floor(design / 2), 256);
        float2 q0 = float2(p.x / across, p.y) * 1.2, disc = blur * lensReach * float2(1 / across, 1);
        float lod = max(levelOf(q0 * 128), places > 1 ? lensLevel(disc.y * 128) + 1.5 : -20.0); // coarser: cut facets jump from dark to bright, and would leave a grain
        c = float4(0);
        for (int i = 0; i < places; i++) {
            float2 q = places > 1 ? q0 + lensAt(i) * disc : q0;
            Cut g = cutAt(cut, rooms, q * 0.5 + 0.5, tile, q, in.look.x, turn, in.extra.y, lod);
            float3 col = 0.08 + 1.25 * through(rooms, g.from, q, in.look.x, turn, in.extra.y) + g.fresnel * g.mirrored
                + g.edge * (0.35 + 0.65 * saturate(0.3 - g.normal.x * 0.6 + g.normal.y * 0.7));
            float4 one = clearGlass(col, 0.42, g.cover);
            c += places > 1 ? asLight(one, 1) : one;
        }
        c /= float(places);
        if (places > 1) c = asStored(c);
        c.rgb *= in.color.rgb; break;
    }
    case 21: { // light caught by a facet: a small star; out of focus (`param`, 0…1) a soft disc
        float2 a = abs(p);
        float rays = exp(-a.x * 5) * exp(-a.y * 60) + exp(-a.y * 5) * exp(-a.x * 60);
        float star = (rays * 0.9 + exp(-r2 * 40) * 0.8) * saturate(1.2 - 1.2 * d);
        float wide = max(0.476 * param, 0.02), round = smoothstep(wide, wide * 0.8, sqrt(r2)) * 0.012 / (wide * wide);
        c = float4(in.color.rgb * mix(star, min(round, 1.0), saturate(param * 4)), 0); break;
    }
    case 22: { // the lens and the film, over everything: darker corners (`param`), a still grain (`extra.x`)
        float2 q = p * 0.5; float dark = param * smoothstep(0.08, 0.75, dot(q, q));
        // Two sizes of it. It lightens by adding and darkens by covering, as that's all a sprite can do.
        float2 at = floor(in.position.xy); float n = hash2(at) + hash2(floor(at * 0.5) + 37.0) - 1;
        c = float4(float3(max(n, 0.0) * in.extra.x * (1 - dark)), dark + max(-n, 0.0) * in.extra.x * 1.6 * (1 - dark)); break;
    }
    case 16: { // snow heaped against something
        float top = -0.55 + 0.9 * p.x * p.x + 0.12 * sin(p.x * 7);
        float a = smoothstep(0.0, 0.35, p.y - top) * smoothstep(1.0, 0.55, abs(p.x)) * smoothstep(1.0, 0.1, p.y);
        c = float4(in.color.rgb * (1.03 - 0.05 * p.y), 1) * a; break;
    }
    }
    return c * alpha;
}
