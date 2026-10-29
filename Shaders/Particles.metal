#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

// PCG hash: cheap, well-distributed per-particle randomness.
static uint pcgHash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

static float rand01(uint v) { return float(pcgHash(v)) * (1.0 / 4294967296.0); }

// Places particles on a jittered stratified grid over homeRect (no visible grid lines),
// at rest at home. Run when the count or the video area changes.
kernel void initParticles(device Particle *particles [[buffer(BufferIndexParticles)]],
                          constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                          uint id [[thread_position_in_grid]]) {
    if (id >= u.count) return;
    uint col = id % u.columns;
    uint row = id / u.columns;
    // Jitter within the middle half of the cell: enough randomness to hide grid lines,
    // even enough spacing that sprites don't leave holes (full-cell jitter left ~4%).
    float2 jitter = 0.25 + 0.5 * float2(rand01(id * 2u + 1u), rand01(id * 2u + 2u));
    float2 cell = (float2(col, row) + jitter) / float2(u.columns, u.rows);
    float2 home = u.homeRect.xy + cell * u.homeRect.zw;

    Particle p;
    p.posLife = float4(home, 0.0, 1.0);
    p.velSeed = float4(0.0, 0.0, 0.0, rand01(id ^ 0x9E3779B9u));
    p.home = home;
    p.color = half4(0.0h);
    particles[id] = p;
}

// Each thread owns one particle and reads no neighbors, so the update is in place.
// The source is sampled through an sRGB view, so `lin` is linear light; the mip level
// averages roughly one particle cell, which avoids aliasing at low counts.
kernel void simulateParticles(device Particle *particles [[buffer(BufferIndexParticles)]],
                              constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                              texture2d<float> source [[texture(TextureIndexSource)]],
                              texture2d<float> palettes [[texture(TextureIndexPalette)]],
                              uint id [[thread_position_in_grid]]) {
    if (id >= u.count) return;
    Particle p = particles[id];

    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float3 lin = source.sample(s, p.home, level(u.sampleLod)).rgb;

    // Brightness / contrast on the image as particles see it, in perceptual (gamma) space
    // so the sliders feel even. Everything below (color, threshold, displacement) uses it.
    float3 perceptualRGB = pow(lin, 1.0 / 2.2);
    perceptualRGB = saturate((perceptualRGB - 0.5) * u.contrast + 0.5 + u.brightness);
    lin = pow(perceptualRGB, 2.2);

    float lum = dot(lin, float3(0.2126, 0.7152, 0.0722));
    float perceptual = pow(lum, 1.0 / 2.2);
    // Fade (don't kill) below the threshold.
    float visible = u.threshold <= 0.0 ? 1.0 : smoothstep(u.threshold, u.threshold + 0.08, perceptual);

    // Displacement: each particle orbits its home in its own direction, further when brighter.
    float seed = p.velSeed.w;
    float angle = seed * 6.2831853 + u.time * (0.5 + seed);
    float aspect = u.outputSize.x / u.outputSize.y;
    float2 dir = float2(cos(angle) / aspect, sin(angle));
    float2 target = p.home + dir * (u.displacement * 0.05 * (0.25 + lum));
    // Low fidelity: each particle drifts slowly around home on its own path (up to ~3% of
    // the frame), so the picture loosens into a cloud; at full fidelity it holds crisp.
    float2 wander = float2(sin(u.time * (0.3 + seed * 0.7) + seed * 40.0) / aspect,
                           cos(u.time * (0.4 + fract(seed * 7.3) * 0.6) + seed * 17.0));
    target += wander * (u.looseness * 0.03);

    // Damped spring toward the target (semi-implicit Euler).
    float2 pos = p.posLife.xy;
    float2 vel = p.velSeed.xy;
    vel += (u.stiffness * (target - pos) - u.damping * vel) * u.dt;
    pos += vel * u.dt;

    // Palette: a 256-wide gradient row, indexed by luminance, height or speed, blended
    // with the source color by Color preservation.
    float t;
    switch (u.paletteMapping) {
        case PaletteMappingHeight: t = 1.0 - saturate((pos.y - u.homeRect.y) / u.homeRect.w); break;
        case PaletteMappingSpeed:  t = saturate(length(vel * float2(aspect, 1.0)) * 8.0); break;
        default:                   t = perceptual; break;
    }
    constexpr sampler paletteSampler(filter::linear, address::clamp_to_edge);
    float3 paletteColor = palettes.sample(paletteSampler, float2(t, u.paletteV), level(0)).rgb;
    // Brightness mapping already carries the picture (palettes run dark → light). For
    // height and speed the palette only picks the tint, so keep the source's brightness
    // or the image would vanish into a plain gradient.
    if (u.paletteMapping != PaletteMappingLuminance) {
        paletteColor *= saturate(perceptual * 1.25);
    }
    float3 color = mix(paletteColor, lin, u.colorPreservation);

    p.posLife.xy = pos;
    p.velSeed.xy = vel;
    p.color = half4(half3(color), half(visible));
    particles[id] = p;
}
