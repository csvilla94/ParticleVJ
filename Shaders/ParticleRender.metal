#include <metal_stdlib>
#include "ShaderTypes.h"
#include "ParticleMath.h"

using namespace metal;

struct PointOut {
    float4 position [[position]];
    float size [[point_size]];
    half3 color;
    half fade;   // living cloud fade in / out: scales the particle's weight, not just its color
    // Cubes: the box's orientation (columns, view space), and its center's light.
    float3 axisX [[flat]];
    float3 axisY [[flat]];
    float3 axisZ [[flat]];
    float3 toLight [[flat]];    // unit vector from the particle toward the light (view space)
    float3 toEye [[flat]];      // unit vector toward the camera
    half spot [[flat]];         // cone light reaching this particle, 0..1
};

// The cone light at a view-space point: 0 outside the cone, easing to 1 inside the inner cone.
static float coneLight(float3 viewPos, constant ParticleUniforms &u) {
    float3 fromLight = normalize(viewPos - u.lightPosition.xyz);
    return smoothstep(u.lightCosOuter, u.lightCosInner, dot(fromLight, u.lightAxis.xyz));
}

static float3x3 rotationFromAxisAngle(float3 axis, float a) {
    float c = cos(a), s = sin(a), t = 1.0 - c;
    float3 n = axis;
    return float3x3(float3(t * n.x * n.x + c, t * n.x * n.y + s * n.z, t * n.x * n.z - s * n.y),
                    float3(t * n.x * n.y - s * n.z, t * n.y * n.y + c, t * n.y * n.z + s * n.x),
                    float3(t * n.x * n.z + s * n.y, t * n.y * n.z - s * n.x, t * n.z * n.z + c));
}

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

    float3 viewPos = (u.view * float4(world, 1.0)).xyz;
    out.spot = 1.0h;
    if (u.lightOn != 0) {
        out.spot = half(coneLight(viewPos, u));
        out.toLight = normalize(u.lightPosition.xyz - viewPos);
    } else {
        out.toLight = normalize(float3(-0.45, 0.6, 0.65));   // soft key light, upper left front
    }
    out.toEye = normalize(-viewPos);
    // Beyond the cone with no ambient light: nothing to draw.
    if (u.lightOn != 0 && u.lightAmbient + u.lightIntensity * float(out.spot) < 0.004) {
        out.position = float4(-10.0, -10.0, 0.0, 1.0);
    }
    if (u.spriteShape == SpriteShapeCube) {
        // Each cube tumbles about its own random axis, at its own phase and a shared speed.
        float seed = p.velSeed.w;
        float3 axis = normalize(float3(fract(seed * 13.1) - 0.5, fract(seed * 7.7) - 0.5, fract(seed * 3.3) - 0.5) + 1e-3);
        float3x3 r = rotationFromAxisAngle(axis, seed * 6.2831853 + u.time * u.cubeSpin * 6.2831853);
        // The view's rotation, so cubes turn with the world when the camera moves.
        float3x3 v = float3x3(u.view[0].xyz, u.view[1].xyz, u.view[2].xyz);
        float3x3 m = v * r;
        out.axisX = m[0];
        out.axisY = m[1];
        out.axisZ = m[2];
    } else if (u.lightOn != 0 && !culled) {
        // Flat sprites: the cone's falloff only (its edge fades the cloud into darkness).
        out.color *= half(u.lightAmbient + u.lightIntensity * float(out.spot));
    }
    return out;
}

// Round: soft (1 - r²)² falloff. Square: flat, like reference 1's instanced squares.
// Cube: a ray-cast shaded box, drawn solid with a depth test (M3.4).
// Additive blending makes draw order irrelevant, so no sorting. rgb accumulates weighted
// color, alpha accumulates weight; the tonemap combines them.
fragment half4 particleFragment(PointOut in [[stage_in]],
                                float2 pointCoord [[point_coord]],
                                constant ParticleUniforms &u [[buffer(BufferIndexParticleUniforms)]]) {
    half weight;
    half3 color = in.color;
    if (u.spriteShape == SpriteShapeCube) {
        // Ray-cast a box of half-size 0.57 (its widest outline fits the sprite) along the view
        // ray, in the box's own frame; the face hit gives the normal. Orthographic within the
        // sprite, which is a few pixels wide.
        float2 pc = float2(pointCoord.x * 2.0 - 1.0, 1.0 - pointCoord.y * 2.0);
        float3x3 m = float3x3(in.axisX, in.axisY, in.axisZ);
        float3x3 mt = transpose(m);
        float3 o = mt * float3(pc, 2.0);
        float3 d = mt * float3(0.0, 0.0, -1.0);
        float3 inv = 1.0 / (d + float3(1e-6));
        float3 t1 = (-0.57 - o) * inv, t2 = (0.57 - o) * inv;
        float3 tn = min(t1, t2), tf = max(t1, t2);
        float tNear = max(max(tn.x, tn.y), tn.z);
        float tFar = min(min(tf.x, tf.y), tf.z);
        if (tNear > tFar) discard_fragment();
        float3 nLocal = tn.x >= tNear ? float3(-sign(d.x), 0, 0)
                      : tn.y >= tNear ? float3(0, -sign(d.y), 0) : float3(0, 0, -sign(d.z));
        float3 n = m * nLocal;
        float3 l = in.toLight;
        float diffuse = max(dot(n, l), 0.0);
        float spec = pow(max(dot(n, normalize(l + in.toEye)), 0.0), 24.0) * 0.35;
        float key = u.lightOn != 0 ? u.lightIntensity * float(in.spot) : 1.0;
        float ambient = u.lightOn != 0 ? u.lightAmbient : 0.3;
        color = half3(float3(in.color) * (ambient + key * diffuse) + float3(spec * key) * dot(float3(in.color), float3(0.333)));
        // Solid (no blending, depth-tested): weight 1; a fading cloud cube dims instead.
        return half4(color * in.fade, 1.0h);
    } else if (u.spriteShape == SpriteShapeSquare) {
        weight = 1.0h;
    } else {
        float r2 = length_squared(pointCoord * 2.0 - 1.0);
        weight = half(saturate(1.0 - r2));
        weight *= weight;
    }
    // A fading cloud particle counts for less in both color and weight, so the image thins
    // out where particles fade instead of darkening (the threshold mask above darkens).
    weight *= in.fade;
    return half4(color * weight, weight);
}
