#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

// AI depth (M1.8). The model sees the part of the source the particles cover (homeRect),
// scaled to its fixed input size. `source` is the raw bgra8Unorm source texture, so the
// values written are sRGB-encoded bytes, which is what the model was trained on.
kernel void depthInput(texture2d<float> source [[texture(TextureIndexSource)]],
                       texture2d<float, access::write> input [[texture(TextureIndexDepthOut)]],
                       constant DepthUniforms &u [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(input.get_width(), input.get_height());
    if (any(gid >= size)) return;
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 uv = u.homeRect.xy + (float2(gid) + 0.5) / float2(size) * u.homeRect.zw;
    input.write(float4(source.sample(s, uv, level(u.sourceLod)).rgb, 1.0), gid);
}

// Normalizes the newest model output (relative inverse depth: larger = nearer) to 0 far ..
// 1 near and moves the smoothed map toward it. Runs every rendered frame, so the map eases
// between model results instead of stepping at the model's rate.
kernel void depthSmooth(texture2d<float> raw [[texture(TextureIndexDepth)]],
                        texture2d<float> previous [[texture(TextureIndexDepthPrevious)]],
                        texture2d<float, access::write> smoothed [[texture(TextureIndexDepthOut)]],
                        constant DepthUniforms &u [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(smoothed.get_width(), smoothed.get_height());
    if (any(gid >= size)) return;
    float d = saturate((raw.read(gid).r - u.depthLow) / max(u.depthHigh - u.depthLow, 1e-4));
    smoothed.write(float4(mix(previous.read(gid).r, d, u.blend)), gid);
}
