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
    float time;              // seconds since the render loop started
    float hueSpeed;          // test signal: hue cycles per second
    float brightness;        // test signal: 0..1, linear
    PVUInt testPattern;      // 1 = draw orientation / gamma overlay
    PVUInt frameIndex;
    PVUInt _pad;
} FrameUniforms;

/// Maps the output texture into the preview drawable (aspect fit, in NDC).
typedef struct {
    vector_float2 scale;
    vector_float2 _pad;
} PreviewUniforms;

typedef enum {
    BufferIndexFrameUniforms = 0,
    BufferIndexPreviewUniforms = 1,
} BufferIndex;

typedef enum {
    TextureIndexSource = 0,
} TextureIndex;

#endif /* ShaderTypes_h */
