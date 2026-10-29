// Structs shared by Swift and Metal. This is the only place they are defined.
#ifndef ShaderTypes_h
#define ShaderTypes_h

#include <simd/simd.h>

#ifdef __METAL_VERSION__
typedef uint32_t PVUInt;
#else
#include <stdint.h>
typedef uint32_t PVUInt;
#endif

/// Per-frame snapshot written once by the render thread into a triple-buffered uniform buffer.
typedef struct {
    vector_uint2 outputSize;   // output texture size in pixels
    vector_uint2 videoSize;    // source video size in pixels (0 when no video)
    float time;              // seconds since the render loop started
    float hueSpeed;          // test signal: hue cycles per second
    float brightness;        // test signal: 0..1, linear
    PVUInt testPattern;      // 1 = draw orientation / gamma overlay
    PVUInt hasVideo;         // 1 = draw the video texture instead of the test signal
    PVUInt frameIndex;
    PVUInt alphaOutput;      // 1 = write real alpha (letterbox transparent); 0 = opaque
} FrameUniforms;

/// Maps the output texture into the preview drawable (aspect fit, in NDC).
typedef struct {
    vector_float2 scale;
    vector_float2 _pad;
} PreviewUniforms;

/// One particle, 48 bytes. Lives only in a GPU-private buffer; the CPU never reads it.
typedef struct {
    vector_float4 posLife;   // xy position in output UV (y down), z unused, w = life / bind factor
    vector_float4 velSeed;   // xy velocity in UV per second, w = random seed 0..1
    vector_float2 home;      // home position in output UV, on the stratified grid
#ifdef __METAL_VERSION__
    half4 color;             // linear RGB from the source, a = visibility
#else
    uint16_t color[4];       // half4 on the GPU
#endif
} Particle;

/// Per-frame particle settings, written once by the render thread.
typedef struct {
    vector_float4 homeRect;    // x, y, w, h of the area homes cover, in output UV
    vector_float2 outputSize;  // pixels
    PVUInt count;              // particles simulated and drawn (columns × rows)
    PVUInt columns;
    PVUInt rows;
    PVUInt _pad0;
    float time;                // seconds
    float dt;                  // seconds since the previous frame, clamped
    float stiffness;           // spring constant toward the target (1/s²), from Fidelity
    float damping;             // velocity damping (1/s)
    float displacement;        // 0..1, luminance-driven offset from home
    float threshold;           // 0..1 perceptual luminance below which particles fade out
    float sampleLod;           // source mip level, about one particle cell
    float pointSize;           // sprite diameter in output pixels
    float gain;                // additive brightness per particle so total light matches the source
    float exposure;            // tonemap input scale
    float fill;                // 0 = additive glow, 1 = normalized (solid) reconstruction
    float looseness;           // 0..1 from Fidelity: how far particles wander from home
    float brightness;          // -1..1, added to the source in perceptual space
    float contrast;            // 0..3, around mid-gray in perceptual space
    float colorPreservation;   // 0 = palette color, 1 = source color
    float paletteV;            // row of the palette texture to use (texture v coordinate)
    PVUInt paletteMapping;     // PaletteMapping
    float opacity;             // 0..1 global fade of the particle image
    PVUInt alphaOutput;        // 1 = "light as alpha" (premultiplied); 0 = opaque
    float _pad1[2];
} ParticleUniforms;

/// What picks a particle's position along the palette gradient.
typedef enum {
    PaletteMappingLuminance = 0,
    PaletteMappingHeight = 1,
    PaletteMappingSpeed = 2,
} PaletteMapping;

typedef enum {
    BufferIndexFrameUniforms = 0,
    BufferIndexPreviewUniforms = 1,
    BufferIndexParticles = 2,
    BufferIndexParticleUniforms = 3,
} BufferIndex;

typedef enum {
    TextureIndexSource = 0,
    TextureIndexVideo = 1,
    TextureIndexPalette = 2,
} TextureIndex;

#endif /* ShaderTypes_h */
