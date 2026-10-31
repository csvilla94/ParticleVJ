#include <metal_stdlib>
#include "ShaderTypes.h"
#include "ParticleMath.h"

using namespace metal;

struct PointOut {
    float4 position [[position]];
    float size [[point_size]];
    half3 color;
    half fade;   // living cloud fade in / out: scales the particle's weight, not just its color
};

// Particles live on (and in front of) a plane one unit tall, viewed by a perspective camera.
// At the default camera the plane exactly fills the frame, so with no depth the picture is
// identical to a flat reconstruction; moving the camera reveals the depth (parallax).
vertex PointOut particleVertex(const device Particle *particles [[buffer(BufferIndexParticles)]],
                               constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                               texture2d<float> depthMap [[texture(TextureIndexDepth)]],
                               uint vid [[vertex_id]]) {
    Particle p = particles[vid];
    PointOut out;
    float aspect = u.outputSize.x / u.outputSize.y;
    float3 world = float3((p.posLife.x - 0.5) * aspect, 0.5 - p.posLife.y, p.posLife.z);
    float4 clip = u.viewProjection * float4(world, 1.0);
    float fade = cloudFade(vid, p.posLife.w, u);
    // Invisible, fully faded, or behind-the-camera particles are moved off-screen so they're culled.
    bool culled = p.color.a < 0.004h || fade < 0.004 || clip.w <= 0.01;
    out.position = culled ? float4(-10.0, -10.0, 0.0, 1.0) : clip;
    // Perspective size: nearer particles are bigger. Spacing shrinks with distance at the same
    // rate, so coverage (and the normalization gain) stays valid.
    float size = u.pointSize * u.fitDistance / max(clip.w, 0.01);
    // Depth layers: each layer's Size ×. The weight shrinks by the area change so a layer's
    // light stays the same (like the global Size, whose gain compensates).
    if (u.layersOn && !culled) {
        float scale = max(dot(layerWeights(sampleDepthMap(depthMap, p.home, u), u), u.layerSize.xyz), 0.05);
        size *= scale;
        fade /= scale * scale;
    }
    out.size = clamp(size, 1.0, 64.0);
    // Visibility scales the color but not the weight, so faded particles darken the
    // normalized result instead of being averaged away.
    out.color = p.color.rgb * p.color.a;
    out.fade = half(fade);
    return out;
}

// Round: soft (1 - r²)² falloff. Square: flat, like reference 1's instanced squares.
// Additive blending makes draw order irrelevant, so no sorting. rgb accumulates weighted
// color, alpha accumulates weight; the tonemap combines them.
fragment half4 particleFragment(PointOut in [[stage_in]],
                                float2 pointCoord [[point_coord]],
                                constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]]) {
    half weight;
    if (u.spriteShape == SpriteShapeSquare) {
        weight = 1.0h;
    } else {
        float r2 = length_squared(pointCoord * 2.0 - 1.0);
        weight = half(saturate(1.0 - r2));
        weight *= weight;
    }
    // A fading cloud particle counts for less in both color and weight, so the image thins
    // out where particles fade instead of darkening (the threshold mask above darkens).
    weight *= in.fade;
    return half4(in.color * weight, weight);
}
