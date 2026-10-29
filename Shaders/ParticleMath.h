// Metal-only helpers shared by the particle kernels and the particle renderer.
#ifndef ParticleMath_h
#define ParticleMath_h

#include <metal_stdlib>
#include "ShaderTypes.h"

// PCG hash: cheap, well-distributed per-particle randomness.
static inline uint pcgHash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

static inline float rand01(uint v) { return float(pcgHash(v)) * (1.0 / 4294967296.0); }

// Living cloud: this life's length, from the particle and its birth time (the variance draw).
static inline float cloudLifeLength(uint id, float birth, constant ParticleUniforms &u) {
    float r = rand01(pcgHash(id) ^ as_type<uint>(birth));
    return metal::max(u.cloudLife * (1.0 + u.cloudVariance * (r * 2.0 - 1.0)), 0.1);
}

// Living cloud: 0 → 1 → 0 over a life (smooth fade in and out). 1 when the cloud is off.
static inline float cloudFade(uint id, float birth, constant ParticleUniforms &u) {
    if (!u.cloudEnabled) return 1.0;
    float life = cloudLifeLength(id, birth, u);
    float age = u.time - birth;
    float fadeTime = metal::max(life * u.cloudFade, 0.001);
    float f = metal::saturate(age / fadeTime) * metal::saturate((life - age) / fadeTime);
    return f * f * (3.0 - 2.0 * f);
}

#endif
