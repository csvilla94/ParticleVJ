#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

struct PointOut {
    float4 position [[position]];
    float size [[point_size]];
    half3 color;
};

vertex PointOut particleVertex(const device Particle *particles [[buffer(BufferIndexParticles)]],
                               constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]],
                               uint vid [[vertex_id]]) {
    Particle p = particles[vid];
    PointOut out;
    float2 ndc = float2(p.posLife.x * 2.0 - 1.0, 1.0 - p.posLife.y * 2.0);
    // Invisible particles are moved off-screen so they're culled before rasterization.
    out.position = p.color.a < 0.004h ? float4(-10.0, -10.0, 0.0, 1.0) : float4(ndc, 0.0, 1.0);
    out.size = u.pointSize;
    // Visibility scales the color but not the weight, so faded particles darken the
    // normalized result instead of being averaged away.
    out.color = p.color.rgb * p.color.a;
    return out;
}

// Soft round sprite, (1 - r²)² falloff. Additive blending makes draw order irrelevant,
// so no sorting. Outside the disc it contributes nothing rather than discarding.
// rgb accumulates weighted color, alpha accumulates weight; the tonemap combines them.
fragment half4 particleFragment(PointOut in [[stage_in]],
                                float2 pointCoord [[point_coord]]) {
    float r2 = length_squared(pointCoord * 2.0 - 1.0);
    half falloff = half(saturate(1.0 - r2));
    falloff *= falloff;
    return half4(in.color * falloff, falloff);
}
