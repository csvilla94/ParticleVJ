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

// The particle light at one HDR sample, in linear light (shared by the tonemap and the bloom
// bright pass, so the glow comes from exactly what's shown).
static float3 particleLight(float4 acc, constant ParticleUniforms &u) {
    float3 additive = rollOff(acc.rgb * u.gain * u.exposure);
    // Mean weight per pixel is 1 / gain; an eighth of that already counts as covered, so
    // only real gaps fade (the normalized color itself is valid wherever any weight landed).
    // Normalized light isn't clamped to 1 (fixed edge colors glow above it, for bloom).
    float coverage = saturate(acc.a * u.gain * 8.0);
    float3 normalized = max(acc.rgb / max(acc.a, 1e-4) * coverage * u.exposure, 0.0);
    return mix(additive, normalized, u.fill) * u.opacity;
}

static float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static float4 hash42(float2 p) {
    float4 p4 = fract(float4(p.xyxy) * float4(0.1031, 0.1030, 0.0973, 0.1099));
    p4 += dot(p4, p4.wzxy + 33.33);
    return fract((p4.xxyz + p4.yzzw) * p4.zywx);
}

// Atmosphere (reference 4): three parallax layers of specks, one per grid cell, drifting
// over everything. Ash falls and sways, pale; embers rise, flicker, and glow orange.
static float3 atmosphere(float2 px, constant ParticleUniforms &u) {
    float scale = u.outputSize.y / 1080.0;
    bool embers = u.atmosStyle == AtmosStyleEmbers;
    float t = u.time * u.atmosSpeed;
    float3 light = float3(0.0);
    for (int layer = 0; layer < 3; layer++) {
        float near = 1.0 + float(layer) * 0.7;          // nearer layers: bigger, faster
        float cell = 46.0 * scale * near;
        float2 drift = float2(0.35 * sin(t * 0.4 + float(layer) * 2.1),
                              (embers ? -1.0 : 1.0) * (0.25 + 0.2 * float(layer))) * t;
        float2 p = px / cell - drift;
        float2 c = floor(p);
        float4 h = hash42(c + float2(17.0 * float(layer), 3.0));
        if (h.z > u.atmosAmount * 0.85) continue;        // density
        float2 at = 0.15 + 0.7 * h.xy;
        float d = length((p - c - at) * cell);
        float radius = (0.8 + 1.6 * h.w) * u.atmosSize * scale * near * 0.7;
        float speck = smoothstep(radius, 0.0, d);
        if (embers) {
            // A hot core with its own soft halo (bloom is computed before this layer).
            float halo = smoothstep(radius * 5.0, 0.0, d);
            float flicker = 0.55 + 0.45 * sin(u.time * (5.0 + 7.0 * h.w) + h.z * 40.0);
            light += (speck * 1.6 + halo * halo * 0.35) * flicker * float3(2.2, 0.75, 0.18);
        } else {
            light += speck * (0.35 + 0.4 * h.w) * float3(0.82, 0.84, 0.88);
        }
    }
    return light;
}

// Film (reference 4): grain in the encoded image, a few thin vertical scratches and dust
// specks that change 24 times a second, like a projected print.
static float3 film(float3 encoded, float2 px, constant ParticleUniforms &u) {
    float scale = u.outputSize.y / 1080.0;
    float frame = floor(u.time * 24.0);
    if (u.grain > 0.0) {
        float2 cell = floor(px / max(u.grainSize * scale, 1.0));
        float n = hash12(cell + frame * 37.0) - 0.5;
        encoded += n * u.grain * 0.22;
    }
    if (u.scratches > 0.0) {
        // Up to 3 scratches per frame, each a thin line at a random x, sometimes not full height.
        for (int i = 0; i < 3; i++) {
            float4 h = hash42(float2(frame, float(i) * 7.0));
            if (h.x > u.scratches * 0.6) continue;
            float x = h.y * u.outputSize.x;
            float width = (1.0 + 2.0 * h.z) * scale;
            float line = smoothstep(width, 0.0, abs(px.x - x));
            float span = step(abs(px.y / u.outputSize.y - h.w), 0.25 + 0.75 * h.z);
            encoded += line * span * (h.z > 0.5 ? 0.45 : -0.45);
        }
    }
    if (u.specks > 0.0) {
        float2 c = floor(px / (90.0 * scale));
        float4 h = hash42(c + frame * 13.0);
        if (h.z < u.specks * 0.12) {
            float d = length(px / (90.0 * scale) - c - (0.2 + 0.6 * h.xy)) * 90.0 * scale;
            float r = (1.0 + 3.0 * h.w) * scale;
            encoded += smoothstep(r, 0.0, d) * (h.w > 0.6 ? 0.5 : -0.6);
        }
    }
    return saturate(encoded);
}

// Bloom bright pass (quarter resolution): the light above Threshold, averaged over the
// 4×4 full-resolution pixels this texel covers (four bilinear samples).
kernel void bloomBright(texture2d<float> hdr [[texture(TextureIndexSource)]],
                        texture2d<float, access::write> out [[texture(TextureIndexBloom)]],
                        constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                        constant BloomUniforms &b [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(out.get_width(), out.get_height());
    if (any(gid >= size)) return;
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(size);
    float2 q = 0.25 / float2(size);
    float4 acc = 0.25 * (hdr.sample(s, uv + float2(-q.x, -q.y)) + hdr.sample(s, uv + float2(q.x, -q.y))
                       + hdr.sample(s, uv + float2(-q.x, q.y)) + hdr.sample(s, uv + float2(q.x, q.y)));
    float3 light = particleLight(acc, u);
    float luma = dot(light, float3(0.2126, 0.7152, 0.0722));
    float3 bright = light * (max(luma - b.threshold, 0.0) / max(luma, 1e-4));
    out.write(float4(bright, 1.0), gid);
}

// Bloom blur: 9-tap Gaussian along `direction`, taps spread by Radius.
kernel void bloomBlur(texture2d<float> src [[texture(TextureIndexSource)]],
                      texture2d<float, access::write> out [[texture(TextureIndexBloom)]],
                      constant BloomUniforms &b [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(out.get_width(), out.get_height());
    if (any(gid >= size)) return;
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(size);
    float2 step = b.direction * b.radius / float2(size);
    const float w[5] = {0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216};
    float3 sum = src.sample(s, uv).rgb * w[0];
    for (int i = 1; i < 5; i++) {
        sum += (src.sample(s, uv + step * float(i)).rgb + src.sample(s, uv - step * float(i)).rgb) * w[i];
    }
    out.write(float4(sum, 1.0), gid);
}

// Feedback trails (M3.2): the light now, or the previous trail blurred and faded, whichever is
// brighter (a max, so long trails never pile up past the brightest thing that left them). The
// trail can be half resolution; one bilinear sample at a texel's center then averages the
// 2×2 full-resolution pixels it covers.
kernel void trailsUpdate(texture2d<float> hdr [[texture(TextureIndexSource)]],
                         texture2d<float> previous [[texture(TextureIndexTrailPrevious)]],
                         texture2d<float, access::write> out [[texture(TextureIndexTrail)]],
                         constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                         constant TrailUniforms &t [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(out.get_width(), out.get_height());
    if (any(gid >= size)) return;
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(size);
    float3 light = particleLight(hdr.sample(s, uv), u);
    float3 trail = light;
    if (t.reset == 0) {
        float2 o = t.blur / float2(size);
        float3 prev = previous.sample(s, uv).rgb * 0.4
            + (previous.sample(s, uv + float2(o.x, 0)).rgb + previous.sample(s, uv - float2(o.x, 0)).rgb
             + previous.sample(s, uv + float2(0, o.y)).rgb + previous.sample(s, uv - float2(0, o.y)).rgb) * 0.15;
        trail = max(light, prev * t.decay);
    }
    out.write(float4(trail, 1.0), gid);
}

fragment float4 tonemapFragment(FullscreenOut in [[stage_in]],
                                constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                                texture2d<float> hdr [[texture(TextureIndexSource)]],
                                texture2d<float> bloom [[texture(TextureIndexBloom)]],
                                texture2d<float> trails [[texture(TextureIndexTrail)]]) {
    float4 acc = hdr.read(uint2(in.position.xy));
    float3 lit = particleLight(acc, u);
    float2 px = in.position.xy;
    if (u.trailAmount > 0.0) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 trail = trails.sample(s, px / u.outputSize).rgb;
        if (u.trailMode == TrailModeUnder) {
            float covered = saturate(acc.a * u.gain * 8.0);
            lit += max(trail - lit, 0.0) * (1.0 - covered) * u.trailAmount;
        } else {
            lit = mix(lit, max(lit, trail), u.trailAmount);
        }
    }
    if (u.bloomAmount > 0.0) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        lit += bloom.sample(s, px / u.outputSize).rgb * u.bloomAmount;
    }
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
    if (u.atmosAmount > 0.0) {
        lit += atmosphere(px, u);
    }
    float3 encoded = linearToSRGB(lit);
    if (u.grain > 0.0 || u.scratches > 0.0 || u.specks > 0.0) {
        encoded = film(encoded, px, u);
    }
    encoded *= 1.0 - saturate(u.blackout);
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
