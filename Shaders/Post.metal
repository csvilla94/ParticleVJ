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

// Output pass: the source video (aspect-fit, letterboxed) or, with no video loaded, an
// animated color field. An optional overlay checks orientation (marker top-left, arrow
// pointing up), alpha, and gamma in Resolume.
// Video arrives as BGRA with the source's transfer curve already applied, which is what
// the bgra8Unorm output stores, so it passes through unconverted.
fragment float4 sourceFragment(FullscreenOut in [[stage_in]],
                               constant FrameUniforms &u [[buffer(BufferIndexFrameUniforms)]],
                               texture2d<float> video [[texture(TextureIndexVideo)]]) {
    float2 uv = in.uv;
    float2 px = uv * float2(u.outputSize);
    float t = u.time;
    float4 out;

    if (u.hasVideo != 0) {
        float2 outSize = float2(u.outputSize);
        float2 vidSize = float2(u.videoSize);
        float scale = u.fillMode != 0 ? max(outSize.x / vidSize.x, outSize.y / vidSize.y)
                                      : min(outSize.x / vidSize.x, outSize.y / vidSize.y);
        float2 fitted = vidSize * scale;
        float2 vuv = (px - (outSize - fitted) * 0.5) / fitted;
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        bool inside = all(vuv >= 0.0) && all(vuv <= 1.0);
        float barAlpha = u.alphaOutput != 0 ? 0.0 : 1.0;
        out = inside ? float4(video.sample(s, vuv).rgb, 1.0) : float4(0.0, 0.0, 0.0, barAlpha);
    } else {
        float hue = fract(t * u.hueSpeed + uv.x * 0.25 + 0.1 * sin(uv.y * 6.2831 + t));
        float3 lin = hsv2rgb(float3(hue, 0.85, 1.0)) * u.brightness;
        out = float4(linearToSRGB(lin), 1.0);
    }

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

// Tonemap: particle light in the HDR target → sRGB-encoded bgra8Unorm output.
//
// The HDR target holds Σ(weight·color) in rgb and Σ(weight) in alpha:
// - additive: Σ(weight·color) × gain. Light adds up, so sparse spots go dark and dense
//   spots glow: the "particle" look. It can exceed 1, so it rolls off above 0.8 toward 1
//   instead of clipping where particles pile up.
// - normalized: Σ(weight·color) / Σ(weight), faded where coverage is low. Each pixel gets
//   the local average color, so jitter doesn't leave holes: the faithful reconstruction.
//   It never exceeds the source, so it passes through untouched (a 1:1 match).
// Fill mixes the two.
static float3 rollOff(float3 c) {
    const float knee = 0.8;
    float3 rolled = knee + (1.0 - knee) * (1.0 - exp(-(c - knee) / (1.0 - knee)));
    return select(c, rolled, c > knee);
}

fragment float4 tonemapFragment(FullscreenOut in [[stage_in]],
                                constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                                texture2d<float> hdr [[texture(TextureIndexSource)]]) {
    float4 acc = hdr.read(uint2(in.position.xy));
    float3 additive = rollOff(acc.rgb * u.gain * u.exposure);
    // Mean weight per pixel is 1 / gain; an eighth of that already counts as covered, so
    // only real gaps fade (the normalized color itself is valid wherever any weight landed).
    float coverage = saturate(acc.a * u.gain * 8.0);
    float3 normalized = saturate(acc.rgb / max(acc.a, 1e-4) * coverage * u.exposure);
    float3 lit = mix(additive, normalized, u.fill) * u.opacity;
    // Flicker: the light level, warming toward a dying-flame orange as it dims, and shadows
    // creeping in from the edges around a drifting light. They close in when it dims.
    if (u.flickerLevel != 1.0 || u.shadowAmount > 0.0) {
        float level = max(u.flickerLevel, 0.0);
        float dim = saturate(1.0 - level);
        float3 tint = mix(float3(1.0), float3(1.0, 0.5, 0.18), u.flickerWarmth * dim);
        float2 uv = in.position.xy / u.outputSize;
        float2 offset = (uv - u.shadowCenter) * float2(u.outputSize.x / u.outputSize.y, 1.0);
        float radius = 0.35 + 0.45 * saturate(level);
        float shadow = 1.0 - u.shadowAmount * smoothstep(radius * 0.35, radius, length(offset));
        lit *= level * tint * shadow;
    }
    float3 encoded = linearToSRGB(lit);
    // Alpha output is "light as alpha": the brightest channel of the encoded color. Black
    // and empty areas (including particles faded by Threshold or Opacity) are transparent,
    // and rgb ≤ alpha, so the frame is valid premultiplied alpha as written.
    float alpha = u.alphaOutput != 0 ? max3(encoded.r, encoded.g, encoded.b) : 1.0;
    return float4(encoded, alpha);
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
