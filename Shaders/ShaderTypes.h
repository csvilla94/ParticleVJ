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
    PVUInt fillMode;         // 1 = source covers the frame (cropped); 0 = fit (letterboxed)
} FrameUniforms;

/// Maps the output texture into the preview drawable (aspect fit, in NDC).
typedef struct {
    vector_float2 scale;
    vector_float2 _pad;
} PreviewUniforms;

/// One particle, 48 bytes. Lives only in a GPU-private buffer; the CPU never reads it.
typedef struct {
    vector_float4 posLife;   // xy position in output UV (y down), z depth (toward the camera, in
                             // output heights), w = birth time in seconds (living cloud)
    vector_float4 velSeed;   // xyz: velocity per second (spring mode) or drift offset from the
                             // target (living cloud: x, y in output UV, z in heights); w = seed 0..1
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
    float thresholdSoftness;   // width of the threshold fade
    PVUInt spriteShape;        // SpriteShape
    // 3D (M1.7). World space: the output frame is a plane 1 unit tall centered on the origin,
    // x right, y up, z toward the camera; depth pushes particles off the plane.
    matrix_float4x4 viewProjection;
    float depthAmount;         // z = brightness × depthAmount (output heights)
    float depthNoise;          // animated noise added to brightness before depth
    float depthNoiseScale;     // noise frequency across the frame
    float depthNoiseSpeed;     // noise drift through time
    float fitDistance;         // camera distance at which the plane exactly fills the view
    PVUInt depthSource;        // DepthSource; AI only when a depth map is bound
    // Living cloud (M3.1, reference 2): particles are born on their image point, drift with
    // curl-noise turbulence, fade, and are reborn.
    PVUInt cloudEnabled;       // 0 = spring mode (M1.x look)
    float cloudLife;           // mean life, seconds
    float cloudVariance;       // 0..1: life varies by ± this fraction
    float cloudFade;           // fraction of life spent fading in, and again fading out
    float turbulence;          // drift speed, output heights per second
    float turbulenceFrequency; // 1 / turbulence size (output heights)
    float turbulenceSpeed;     // how fast the field itself evolves
    // Edges (owner request, TouchDesigner's Edge TOP): outlines where brightness changes.
    float edge;                // 0 = the picture, 1 = only its edges
    float edgeStrength;        // how bold the edges are
    // Flicker (owner request, horror lighting), applied in the tonemap.
    float flickerLevel;        // light this frame: 1 steady, < 1 dim, > 1 a flash
    vector_float2 shadowCenter;// where the light comes from (output UV)
    float shadowAmount;        // 0..1 how dark the creeping shadows get
    float flickerWarmth;       // 0..1 how orange the light turns as it dims
    // Reference 4 look (owner request, 2026-10-30).
    vector_float4 edgeTint;    // rgb: edge color, a: 0 = the image's own color, 1 = this color
    float saturation;          // 0 = grey, 1 = as is, 2 = doubled
    float bloomAmount;         // glow added from the bloom texture (0 = off, no passes)
    float grain;               // film grain strength 0..1
    float grainSize;           // grain size in output pixels at 1080p
    float scratches;           // film scratches 0..1
    float specks;              // film dust specks 0..1
    float atmosAmount;         // drifting ash / rising embers over the picture 0..1
    PVUInt atmosStyle;         // AtmosStyle
    float atmosSpeed;          // drift speed multiplier
    float atmosSize;           // speck size multiplier
    float blackout;            // 0..1 fades the whole output to black
    // Depth layers (owner request, 2026-10-31): the AI depth map splits the picture into
    // background / middle / foreground, which pick what shows and how each part looks.
    // Vectors are (background, middle, foreground, unused).
    PVUInt layersOn;           // 1 = layers on and an AI depth map is bound
    float layerFar;            // depth (0 far .. 1 near) where background turns into middle
    float layerNear;           // depth where middle turns into foreground
    float layerSoftness;       // width of each boundary
    vector_float4 layerShow;   // 1 = this layer shows, 0 = hidden
    vector_float4 layerSize;   // sprite size ×
    vector_float4 layerLight;  // brightness ×
    vector_float4 layerMotion; // displacement, wander and turbulence ×
    vector_float4 layerPush;   // extra Z (output heights, + toward the camera): pulls the layers
                               // apart so moving the camera shows more parallax between them
    // Feedback trails (M3.2), composited in the tonemap.
    float trailAmount;         // 0 = off (no trail pass), 1 = full trails
    PVUInt trailMode;          // TrailMode
    // Post FX (M3.3), in the tonemap.
    vector_float4 background;  // rgb: linear color screened under the light (black = off)
    float maskAmount;          // 0..1 share of the frame where the solid image shows through (0 = off)
    float maskScale;           // noise patches across the frame height
    float maskSpeed;           // how fast the patches move
    PVUInt tiltOn;             // 1 = tilt-shift: blend toward the blurred copy outside the band
    float tiltPosition;        // band center, 0 top .. 1 bottom
    float tiltWidth;           // sharp band height, fraction of the frame
    // Lit cubes + cone light (M3.4, reference 3). Lighting is done in view space.
    matrix_float4x4 view;      // world → view (camera at the origin, looking down −z)
    vector_float4 lightPosition; // xyz: the cone light in view space
    vector_float4 lightAxis;   // xyz: unit direction the cone points, view space
    PVUInt lightOn;            // 1 = cone light; 0 = cubes get a soft fixed key light, sprites none
    float lightCosOuter;       // cos of the cone's half-angle (edge of the light)
    float lightCosInner;       // cos where the soft roll-off starts (full light inside)
    float lightIntensity;
    float lightAmbient;        // light everywhere, so unlit areas aren't pure black (0 = they vanish)
    float cubeSpin;            // each cube's tumble, turns per second
    float _pad2;
    float _pad3;
    // Set once per frame on the CPU (M4.6) instead of in every pixel. Film scratches:
    // (x px, width px, y center 0..1, reach 0..1); width > 0 light, < 0 dark, 0 = none.
    vector_float4 scratchLine[3];
    vector_float2 atmosDrift[3]; // each atmosphere layer's offset, in cells
    // Palette cycle crossfade: the second palette and how far toward it (0 = not fading).
    float paletteVNext;
    float colorPreservationNext;
    float paletteBlend;
    // Person cut-out (owner request, 2026-11-08): Apple Vision's person mask at the home.
    PVUInt personMode;         // PersonMode; PersonModeOff until a mask is bound
    float personAmount;        // 0..1 how fully the cut applies
    float _pad6;
    // Edge palette (owner request, 2026-11-12): dark → light stops picked by the brightness
    // along the outline, used instead of edgeTint.rgb when edgePaletteOn is 1.
    vector_float4 edgePalette[3];
    PVUInt edgePaletteOn;
    // Edge trails (owner request, 2026-11-12): outlines of the rendered picture leave streaks.
    float edgeTrailAmount;     // 0 = off; how strongly the streaks show in the tonemap
    float edgeTrailGain;       // how readily a brightness difference counts as an outline
    float edgeOpacity;         // 0..1 outlines drawn over the whole picture (owner request, 2026-11-12)
    // Dry / wet (owner request, 2026-11-19): 1 = all particles, 0 = the original video.
    float particleMix;
    float _pad10;
    float _pad11;
    float _pad12;
} ParticleUniforms;


/// Feedback trails update (M3.2): trail = max(light now, blurred previous trail × decay).
typedef struct {
    float decay;               // this frame's fade of the previous trail (Decay per 60 fps frame, scaled by dt)
    float blur;                // blur spread of the previous trail, in trail texels
    PVUInt reset;              // 1 = ignore the previous trail (new clip, resize, just turned on)
    float _pad;
} TrailUniforms;

/// How trails combine with the particles.
/// What the person mask does to the particles.
typedef enum {
    PersonModeOff = 0,
    PersonModeKeep = 1,        // only people show
    PersonModeRemove = 2,      // people are taken out
} PersonMode;

typedef enum {
    TrailModeOver = 0,         // trails over everything (the brighter of the two shows)
    TrailModeUnder = 1,        // trails only where no particle covers the pixel now
} TrailMode;

/// Bloom passes: bright pass from the HDR target, then a separable blur.
typedef struct {
    vector_float2 direction;   // blur step in texels (x or y), scaled by radius
    float threshold;           // bright pass: light below this doesn't glow
    float radius;              // blur spread
} BloomUniforms;

/// What drifts over the picture.
typedef enum {
    AtmosStyleAsh = 0,         // pale specks falling and swaying
    AtmosStyleEmbers = 1,      // orange sparks rising and flickering
} AtmosStyle;

/// Where particle depth comes from (M1.8).
typedef enum {
    DepthSourceBrightness = 0,
    DepthSourceAI = 1,
} DepthSource;

/// AI depth passes (M1.8): copying the source into the model's input, and normalizing and
/// smoothing the model's output into the map the particles sample.
typedef struct {
    vector_float4 homeRect;    // region of the source (output UV) the model sees
    float sourceLod;           // mip level that averages one model-input pixel
    float depthLow;            // raw model value mapped to 0 (far)
    float depthHigh;           // raw model value mapped to 1 (near)
    float blend;               // how far the smoothed map moves toward the newest one (0..1)
} DepthUniforms;

/// Sprite shapes.
typedef enum {
    SpriteShapeRound = 0,
    SpriteShapeSquare = 1,
    SpriteShapeCube = 2,       // a small shaded box (ray-cast impostor in the point sprite)
} SpriteShape;

/// What picks a particle's position along the palette gradient.
typedef enum {
    PaletteMappingLuminance = 0,
    PaletteMappingHeight = 1,
    PaletteMappingSpeed = 2,
    PaletteMappingDepth = 3,   // near → light end, far → dark end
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
    TextureIndexDepth = 3,       // depth map read by the particles / raw model output
    TextureIndexDepthOut = 4,    // depth pass output (model input or smoothed map)
    TextureIndexDepthPrevious = 5,
    TextureIndexBloom = 6,       // blurred glow for the tonemap
    TextureIndexTrail = 7,       // feedback trails (written by the trail pass, read by the tonemap)
    TextureIndexTrailPrevious = 8,
    TextureIndexMaskImage = 9,   // the source image (linear) for the noise mask
    TextureIndexTilt = 10,       // quarter-resolution blurred particle light (tilt-shift)
    TextureIndexMaskNoise = 11,  // eighth-resolution noise mask
    TextureIndexPersonMask = 12, // smoothed person mask (1 = person), covers homeRect
    TextureIndexEdgeTrail = 13,  // edge trails (written by the edge-trail pass, read by the tonemap)
} TextureIndex;

#endif /* ShaderTypes_h */
