#include <metal_stdlib>
#include "ShaderTypes.h"
#include "ParticleMath.h"

using namespace metal;

// Smooth 3D value noise in -1..1 (hash corners, quintic fade). Cheap per particle; used for
// the animated depth waves.
static float hash3(int3 c) {
    uint h = pcgHash(uint(c.x) * 73856093u ^ uint(c.y) * 19349663u ^ uint(c.z) * 83492791u);
    return float(h) * (2.0 / 4294967296.0) - 1.0;
}

static float valueNoise(float3 p) {
    int3 i = int3(floor(p));
    float3 f = fract(p);
    float3 w = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float x00 = mix(hash3(i), hash3(i + int3(1, 0, 0)), w.x);
    float x10 = mix(hash3(i + int3(0, 1, 0)), hash3(i + int3(1, 1, 0)), w.x);
    float x01 = mix(hash3(i + int3(0, 0, 1)), hash3(i + int3(1, 0, 1)), w.x);
    float x11 = mix(hash3(i + int3(0, 1, 1)), hash3(i + int3(1, 1, 1)), w.x);
    return mix(mix(x00, x10, w.y), mix(x01, x11, w.y), w.z);
}

// Value noise with its analytic gradient: (value, d/dx, d/dy, d/dz). Same corners and fade as
// valueNoise, so one evaluation gives what curl noise needs.
static float4 valueNoiseD(float3 p) {
    int3 i = int3(floor(p));
    float3 f = fract(p);
    float3 w = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float3 dw = 30.0 * f * f * (f * (f - 2.0) + 1.0);
    float a = hash3(i);
    float b = hash3(i + int3(1, 0, 0));
    float c = hash3(i + int3(0, 1, 0));
    float d = hash3(i + int3(1, 1, 0));
    float e = hash3(i + int3(0, 0, 1));
    float g = hash3(i + int3(1, 0, 1));
    float h = hash3(i + int3(0, 1, 1));
    float k = hash3(i + int3(1, 1, 1));
    float k0 = a, k1 = b - a, k2 = c - a, k3 = e - a;
    float k4 = a - b - c + d, k5 = a - c - e + h, k6 = a - b - e + g, k7 = -a + b + c - d + e - g - h + k;
    float v = k0 + k1 * w.x + k2 * w.y + k3 * w.z + k4 * w.x * w.y + k5 * w.y * w.z + k6 * w.z * w.x
            + k7 * w.x * w.y * w.z;
    float3 grad = dw * float3(k1 + k4 * w.y + k6 * w.z + k7 * w.y * w.z,
                              k2 + k5 * w.z + k4 * w.x + k7 * w.z * w.x,
                              k3 + k6 * w.x + k5 * w.y + k7 * w.x * w.y);
    return float4(v, grad);
}

// Turbulence. Sideways it's the 2D curl of a noise field: divergence-free in the picture
// plane, so particles swirl and stream without bunching up on screen (a full 3D curl pushed
// them toward and away from the camera, which clumped them in screen space and doubled the
// draw cost at 1M). Depth gets its own gentler noise. Roughly unit magnitude.
static float3 curlNoise(float3 p) {
    float4 n = valueNoiseD(p);
    float depth = valueNoiseD(p + float3(31.4, 47.2, 12.9)).x;
    return float3(n.z, -n.y, depth * 0.5) * 0.5;
}

// A fresh home inside particle `id`'s grid cell (living cloud rebirths), so births don't land
// on the same points every life.
static float2 cellHome(uint id, uint generation, constant ParticleUniforms &u) {
    uint col = id % u.columns;
    uint row = id / u.columns;
    uint h = pcgHash(id ^ (generation * 0x9E3779B9u));
    float2 jitter = 0.25 + 0.5 * float2(rand01(h), rand01(h ^ 0x68E31DA4u));
    float2 cell = (float2(col, row) + jitter) / float2(u.columns, u.rows);
    return u.homeRect.xy + cell * u.homeRect.zw;
}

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
    // Birth time far in the past: the living cloud staggers it on its first frame.
    p.posLife = float4(home, 0.0, -1.0e6);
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
                              texture2d<float> depthMap [[texture(TextureIndexDepth)]],
                              texture2d<float> personMask [[texture(TextureIndexPersonMask)]],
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
    // Saturation (reference 4): toward grey (0) or richer (2), keeping brightness.
    float grey = dot(lin, float3(0.2126, 0.7152, 0.0722));
    lin = max(mix(float3(grey), lin, u.saturation), 0.0);

    // Edges (TouchDesigner's Edge TOP): brightness differences two particle cells to each side,
    // read one mip level softer so fine texture averages out, minus a small floor so only real
    // contours count, give an outline strength. The picture blends toward its colors along the
    // outlines only, flat areas going dark. No extra samples when Edges is 0.
    float outline = 0.0;
    float3 edgeTint = u.edgeTint.rgb;
    if (u.edge > 0.0 || u.edgeOpacity > 0.0) {
        float2 d = 2.0 * u.homeRect.zw / float2(u.columns, u.rows);
        float lod = u.sampleLod + 1.0;
        float3 lw = float3(0.2126, 0.7152, 0.0722);
        float l = pow(dot(source.sample(s, p.home - float2(d.x, 0), level(lod)).rgb, lw), 1.0 / 2.2);
        float r = pow(dot(source.sample(s, p.home + float2(d.x, 0), level(lod)).rgb, lw), 1.0 / 2.2);
        float t = pow(dot(source.sample(s, p.home - float2(0, d.y), level(lod)).rgb, lw), 1.0 / 2.2);
        float b = pow(dot(source.sample(s, p.home + float2(0, d.y), level(lod)).rgb, lw), 1.0 / 2.2);
        outline = saturate((length(float2(r - l, b - t)) - 0.04) * u.edgeStrength);
        // Edge palette: dark → light stops by the brightness around the outline.
        if (u.edgePaletteOn != 0) {
            float k = saturate((l + r + t + b) * 0.25) * 2.0;
            edgeTint = k < 1.0 ? mix(u.edgePalette[0].rgb, u.edgePalette[1].rgb, k)
                               : mix(u.edgePalette[1].rgb, u.edgePalette[2].rgb, k - 1.0);
        }
        // The color's hue along the outline, brightened so thin edges still read, or a fixed
        // glow color (Edge color: White / Ember / Blood) that can exceed 1 and bloom.
        float3 ownHue = lin / max(max(lin.r, max(lin.g, lin.b)), 0.02);
        float3 lineColor = mix(ownHue, edgeTint, u.edgeTint.a);
        lin = mix(lin, lineColor * outline, u.edge);
        // Edge opacity: the outlines drawn over the picture, which keeps its flat areas.
        lin = mix(lin, lineColor, outline * u.edgeOpacity);
    }

    float lum = dot(lin, float3(0.2126, 0.7152, 0.0722));
    float perceptual = pow(lum, 1.0 / 2.2);
    // Fade (don't kill) below the threshold; softness widens the fade (a soft mask).
    float visible = u.threshold <= 0.0 ? 1.0
        : smoothstep(u.threshold, u.threshold + max(u.thresholdSoftness, 0.001), perceptual);

    // AI depth at the home (0 far .. 1 near), read when it sets Z or the layers use it.
    bool haveMap = u.depthSource == DepthSourceAI || u.layersOn;
    float mapDepth = haveMap ? sampleDepthMap(depthMap, p.home, u) : 0.0;
    // Depth layers: which of background / middle / foreground this particle is in picks
    // whether it shows and scales its light and motion (its size is scaled when drawn).
    float layerLight = 1.0;
    float motion = 1.0;
    float push = 0.0;
    if (u.layersOn) {
        float3 w = layerWeights(mapDepth, u);
        visible *= dot(w, u.layerShow.xyz);
        layerLight = dot(w, u.layerLight.xyz);
        motion = dot(w, u.layerMotion.xyz);
        push = dot(w, u.layerPush.xyz);
    }
    // Person cut-out: keep only people, or take them out, by Apple Vision's mask.
    if (u.personMode != PersonModeOff) {
        float person = sampleDepthMap(personMask, p.home, u);
        float keep = u.personMode == PersonModeKeep ? person : 1.0 - person;
        visible *= mix(1.0, keep, u.personAmount);
    }

    // Displacement: each particle orbits its home in its own direction, further when brighter.
    float seed = p.velSeed.w;
    float angle = seed * 6.2831853 + u.time * (0.5 + seed);
    float aspect = u.outputSize.x / u.outputSize.y;
    float2 dir = float2(cos(angle) / aspect, sin(angle));
    float2 target = p.home + dir * (u.displacement * motion * 0.05 * (0.25 + lum));
    // Low fidelity: each particle drifts slowly around home on its own path (up to ~3% of
    // the frame), so the picture loosens into a cloud; at full fidelity it holds crisp.
    float2 wander = float2(sin(u.time * (0.3 + seed * 0.7) + seed * 40.0) / aspect,
                           cos(u.time * (0.4 + fract(seed * 7.3) * 0.6) + seed * 17.0));
    target += wander * (u.looseness * motion * 0.03);

    // Depth (reference 1): brightness plus animated noise, scaled into Z. The noise drifts
    // through its third dimension over time, so depth pulses in waves across the picture.
    // AI depth (M1.8) replaces brightness with the model's map (0 far .. 1 near), which
    // covers homeRect.
    float aspectX = u.outputSize.x / u.outputSize.y;
    float n = valueNoise(float3(p.home.x * aspectX * u.depthNoiseScale, p.home.y * u.depthNoiseScale,
                                u.time * u.depthNoiseSpeed));
    float baseDepth = u.depthSource == DepthSourceAI ? mapDepth : perceptual;
    float targetZ = (baseDepth + u.depthNoise * n) * u.depthAmount + push;

    float3 pos = p.posLife.xyz;
    float3 vel = p.velSeed.xyz;
    float3 target3 = float3(target, targetZ);
    if (u.cloudEnabled) {
        // Living cloud. Each life has its own length (seed + birth time pick the variance).
        float birth = p.posLife.w;
        float life = cloudLifeLength(id, birth, u);
        float age = u.time - birth;
        if (age >= life || age < 0.0) {
            // Reborn on the image. After a long gap (first frame, cloud just switched on, or the
            // clock reset) births are spread over a life so they don't all happen at once.
            bool stale = age > life * 2.0 || age < 0.0;
            birth = stale ? u.time - rand01(pcgHash(id * 3u + 7u) ^ as_type<uint>(u.time)) * life : u.time;
            p.home = cellHome(id, as_type<uint>(birth), u);
            p.posLife.w = birth;
            vel = float3(0.0);   // drift offset restarts at the image
            // The new home's color is sampled from the next frame (this one is invisible anyway).
        }
        // Drift: an offset from the live target (so depth waves, AI depth and video motion
        // still show through), carried along the curl-noise field.
        float3 at = float3((target.x + vel.x) * aspect, target.y + vel.y, targetZ + vel.z);
        float3 flow = curlNoise(at * u.turbulenceFrequency + float3(0.0, 0.0, u.time * u.turbulenceSpeed));
        // Field is y-up in output heights; offsets are output UV (x across, y down) and heights.
        vel += float3(flow.x / aspect, -flow.y, flow.z) * (u.turbulence * motion * u.dt);
        pos = target3 + vel;
        // The fade in / out is applied when drawing (ParticleMath.h cloudFade).
    } else {
        // Damped spring toward the target (semi-implicit Euler), in 3D.
        vel += (u.stiffness * (target3 - pos) - u.damping * vel) * u.dt;
        pos += vel * u.dt;
    }

    // Palette: a 256-wide gradient row, indexed by luminance, height or speed, blended
    // with the source color by Color preservation.
    float t;
    switch (u.paletteMapping) {
        case PaletteMappingHeight: t = 1.0 - saturate((pos.y - u.homeRect.y) / u.homeRect.w); break;
        case PaletteMappingSpeed:  t = saturate(length(vel.xy * float2(aspect, 1.0)) * 8.0); break;
        case PaletteMappingDepth:  t = haveMap ? mapDepth : perceptual; break;
        default:                   t = perceptual; break;
    }
    constexpr sampler paletteSampler(filter::linear, address::clamp_to_edge);
    // Brightness mapping already carries the picture (palettes run dark → light). For
    // height and speed the palette only picks the tint, so keep the source's brightness
    // or the image would vanish into a plain gradient.
    float tintScale = u.paletteMapping != PaletteMappingLuminance ? saturate(perceptual * 1.25) : 1.0;
    float3 paletteColor = palettes.sample(paletteSampler, float2(t, u.paletteV), level(0)).rgb * tintScale;
    float3 color = mix(paletteColor, lin, u.colorPreservation);
    // Palette cycle: crossfade toward the next palette (or the clip's own colors).
    if (u.paletteBlend > 0.0) {
        float3 nextPalette = palettes.sample(paletteSampler, float2(t, u.paletteVNext), level(0)).rgb * tintScale;
        color = mix(color, mix(nextPalette, lin, u.colorPreservationNext), u.paletteBlend);
    }
    // A fixed edge color glows through any palette (reference 4: ember edges on a grey picture).
    if (u.edgeTint.a > 0.0 && (u.edge > 0.0 || u.edgeOpacity > 0.0)) {
        color = mix(color, edgeTint * outline, u.edge * u.edgeTint.a);
        color = mix(color, edgeTint, outline * u.edgeOpacity * u.edgeTint.a);
    }

    color *= layerLight;

    p.posLife.xyz = pos;
    p.velSeed.xyz = vel;
    p.color = half4(half3(color), half(visible));
    particles[id] = p;
}
