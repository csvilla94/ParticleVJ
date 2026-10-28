#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;   // 0,0 = top-left of the image
};

// One oversized triangle covering the viewport; no vertex buffer needed.
vertex FullscreenOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FullscreenOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    return out;
}

static float3 hsv2rgb(float3 c) {
    float3 k = fract(c.x + float3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0;
    return c.z * mix(float3(1.0), saturate(abs(k - 3.0) - 1.0), c.y);
}

static float3 linearToSRGB(float3 c) {
    c = saturate(c);
    return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308);
}

// M1.1 output pass: animated color field, plus an optional overlay to verify
// orientation (marker top-left, arrow pointing up), alpha, and gamma in Resolume.
// Writes sRGB-encoded values into the bgra8Unorm output texture.
fragment float4 testSignalFragment(FullscreenOut in [[stage_in]],
                                   constant FrameUniforms &u [[buffer(BufferIndexFrameUniforms)]]) {
    float2 uv = in.uv;
    float2 px = uv * float2(u.outputSize);
    float t = u.time;

    float hue = fract(t * u.hueSpeed + uv.x * 0.25 + 0.1 * sin(uv.y * 6.2831 + t));
    float3 lin = hsv2rgb(float3(hue, 0.85, 1.0)) * u.brightness;
    float4 out = float4(linearToSRGB(lin), 1.0);

    if (u.testPattern != 0) {
        float s = float(u.outputSize.y) / 1080.0;   // pattern scales with output height

        // Top-left marker: solid white square.
        if (px.x < 160.0 * s && px.y < 160.0 * s) {
            out.rgb = float3(1.0);
        }
        // Top-right marker: red square (checks R/B channel order).
        if (px.x > float(u.outputSize.x) - 160.0 * s && px.y < 160.0 * s) {
            out.rgb = float3(1.0, 0.0, 0.0);
        }
        // Up arrow in the center.
        float2 c = px - float2(u.outputSize) * 0.5;
        bool shaft = abs(c.x) < 20.0 * s && c.y > -80.0 * s && c.y < 160.0 * s;
        bool head = c.y < -80.0 * s && c.y > -200.0 * s && abs(c.x) < (c.y + 200.0 * s);
        if (shaft || head) {
            out.rgb = float3(1.0);
        }
        // Bottom band: 16-step gray ramp in sRGB (top half) and linear (bottom half).
        float bandTop = float(u.outputSize.y) - 120.0 * s;
        if (px.y > bandTop) {
            float level = floor(uv.x * 16.0) / 15.0;
            bool linearHalf = px.y > bandTop + 60.0 * s;
            out.rgb = linearHalf ? linearToSRGB(float3(level)) : float3(level);
        }
        // Alpha check strip on the left edge: alpha ramps 1 → 0 top to bottom.
        if (px.x < 40.0 * s && px.y > 200.0 * s && px.y < bandTop - 40.0 * s) {
            out.a = 1.0 - (px.y - 200.0 * s) / (bandTop - 240.0 * s);
        }
    }
    return out;
}

// Preview consumes the finished output texture. It never re-renders the scene.
struct PreviewOut {
    float4 position [[position]];
    float2 uv;
};

vertex PreviewOut previewVertex(uint vid [[vertex_id]],
                                constant PreviewUniforms &p [[buffer(BufferIndexPreviewUniforms)]]) {
    float2 q = float2((vid << 1) & 2, vid & 2);   // 0..2
    PreviewOut out;
    out.position = float4((q * 2.0 - 1.0) * p.scale, 0.0, 1.0);
    out.uv = float2(q.x, 1.0 - q.y);
    return out;
}

fragment float4 previewFragment(PreviewOut in [[stage_in]],
                                texture2d<float> src [[texture(TextureIndexSource)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_zero);
    if (any(in.uv < 0.0) || any(in.uv > 1.0)) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }
    // Output and drawable are both bgra8Unorm holding sRGB-encoded values: pass through.
    return float4(src.sample(s, in.uv).rgb, 1.0);
}
