#include <metal_stdlib>
using namespace metal;

/// One frame of a clip (StoryClip.swift), put where its photo was: printed on the arched card
/// (as `StoryArt.card` draws it), or as the people who stand in front.
/// `set`: how much of it there is, whether it's the card, and how many squares lie side by side.
kernel void clipFrame(uint2 gid [[thread_position_in_grid]], constant float4 &set [[buffer(0)]], texture2d<float> clip [[texture(0)]], texture2d<float> still [[texture(1)]], texture2d<float, access::write> to [[texture(2)]]) {
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 size = float2(to.get_width(), to.get_height());
    if (any(float2(gid) >= size)) return;
    float2 uv = (float2(gid) + 0.5) / size; float4 was = still.sample(smooth, uv, level(max(log2(float(still.get_width()) / size.x), 0.0)));
    // Never into the square next to it.
    float n = set.z, edge = 1 / float(clip.get_height());
    #define SQUARE(i, p) clip.sample(smooth, float2((i + clamp((p).x, edge, 1 - edge)) / n, (p).y), level(0))
    if (set.y > 0.5) {
        float h = size.y / size.x; float2 p = (uv - 0.5) * float2(1, h) / max(1.0, h) + 0.5, q = float2(uv.x, uv.y * h) - 0.5;
        float out = q.y < 0 ? length(q) : abs(q.x), inside = 1 - smoothstep(-0.7, 0.7, (out - (0.5 - 13.0 / 1024)) * size.x);
        to.write(mix(was, float4(SQUARE(0, p).rgb, 1), inside * set.x), gid);
    } else {
        float a = SQUARE(2, uv).g; a = saturate((a - 0.02) / 0.96);
        to.write(mix(was, float4(min(SQUARE(1, uv).rgb, a), a), set.x), gid);
    }
}
