# Particle VJ Engine: Architecture & Plan

**Target machine:** Apple Silicon Max chip, 64 GB+ unified memory
**Frame rate:** 60 FPS preferred, adaptive fallback to 30; a 27.5 FPS "cinematic" option on the owner's request (it doesn't divide evenly into a 60 FPS Resolume composition)
**Output:** Syphon → Resolume, up to 3840×2160
**Status:** Planning complete. Phase 1 is next and gets built in Claude Code (see `CLAUDE.md`).

> **Reference videos:** these have **not** been analyzed. Claude can't watch YouTube. Before Phase 3 visual tuning, add 6–10 screenshots or short clips per reference video to `docs/references/`, with a note on what you like in each (density, motion, color, transitions). Until then, look decisions come from the written spec only.

---

## 1. Recommended architecture

**Native Swift + Metal, with one GPU simulation feeding both the preview and Syphon.**

| Layer | Choice | Why |
|---|---|---|
| Language | Swift (app), Metal Shading Language (GPU), a small Objective-C bridging header (Syphon) | Native, no runtime overhead, first-class Apple tooling |
| UI | SwiftUI panels in an AppKit window | Fast to build; the UI never touches the render path directly |
| Preview | `NSView` backed by `CAMetalLayer`, presented only when visible, from its own thread | Preview is a *consumer* of the output texture, not a second render. `nextDrawable()` blocks when the window server throttles a background window, so it must never run on the render thread (found in M1.1: it held Syphon to 30 fps) |
| Render loop | Dedicated high-priority render thread with its own frame clock | Keeps rendering and publishing Syphon when the window is hidden or minimized. A window-driven `MTKView` loop pauses when occluded |
| Frames in flight | 3, gated by a semaphore; triple-buffered uniforms | CPU encodes frame N+1 while the GPU runs frame N |
| Power | `ProcessInfo.beginActivity(.userInitiated, .latencyCritical, .idleSystemSleepDisabled)` | Stops App Nap and timer throttling mid-set |
| Color | Accumulate in linear `rgba16Float` HDR → post → tonemap to `bgra8Unorm` output | Additive particles need headroom; bloom needs HDR; Syphon gets a standard 8-bit texture |
| Video | `AVPlayer` + `AVPlayerItemVideoOutput` (IOSurface/Metal-compatible buffers) + `CVMetalTextureCache` | Hardware decode (VideoToolbox media engines, ProRes included on Max chips) with zero-copy textures |
| A/V sync | Pull the video frame for the host time of the frame being rendered (`itemTime(forHostTime:)`), computed from the frame clock's **scheduled** time, not "now" | Particles and source video stay locked; wake-up jitter caused ~1 skip/repeat per second (found in the M1.6 soak) |
| Looping | One `AVPlayerItem` of an `AVMutableComposition` with the clip repeated back to back (~2 h, ≤2,000 repeats) | Seek-based looping held 4–5 frames per seam (M1.2); AVPlayerLooper skipped frames 0–1 at every wrap because the item switch reached the render thread late (M1.6). One item = one output, no switch |
| Audio (Phase 2) | `AVAudioEngine` input tap → lock-free ring buffer → vDSP FFT on its own thread → atomic band snapshot | Render thread reads one small struct per frame and never waits |
| Parameters | Central **Parameter Registry** from day one (id, range, default, unit, modulatable flag) | One source of truth for UI, presets, randomizer, mod matrix, MIDI/OSC |
| Output | `SyphonMetalServer`, publishing on the same command buffer | One GPU blit into an IOSurface; no CPU readback. As built: published `flipped: true` (Syphon's surface is bottom-row-first, as Resolume reads it), so it's a quad draw rather than a blit |

### Is Metal compute + Metal render the optimal approach? Yes.

- **Unified memory:** particle buffers stay in GPU-private memory permanently. Nothing round-trips to the CPU.
- **Zero-copy video:** decoded frames arrive as IOSurfaces that become Metal textures without a copy.
- **One command buffer per frame:** analysis → simulation → render → post → Syphon blit, with no cross-API synchronization.
- **Native Syphon:** `SyphonMetalServer` exists, so there's no OpenGL interop layer.
- **Profiling:** Xcode GPU Frame Capture and Instruments' Metal System Trace show per-pass cost.
- **CPU per frame:** encode ~10–20 commands and write one uniform struct. That's all.

---

## 2. Comparison: Metal vs. OpenGL/GLSL vs. openFrameworks

| | **Metal (chosen)** | **OpenGL / GLSL** | **openFrameworks** |
|---|---|---|---|
| Compute shaders on macOS | Yes | **No.** macOS OpenGL stops at 4.1, which has no compute | **No.** Uses macOS OpenGL 4.1 |
| Platform status | Apple's current GPU API | Deprecated since macOS 10.14, translated onto Metal | Active community, but GL backend on Mac |
| GPU particle simulation | Compute kernels on structured buffers | Workarounds (transform feedback, float-texture ping-pong) | Same workarounds as GL |
| Zero-copy video | `CVMetalTextureCache` | `CVOpenGLTextureCache` (deprecated) | `ofVideoPlayer`, usually copies |
| Syphon | `SyphonMetalServer` | `SyphonOpenGLServer` | `ofxSyphon` (easiest of the three) |
| Profiling | Excellent (Xcode, Instruments) | Limited | Limited |
| Prototyping speed | Slower start | Medium | Fastest, huge addon library |
| Verdict | Best ceiling for 2M+ particles at 4K | Ruled out | Great for sketching, wrong ceiling here |

Also considered and excluded: Unity/Unreal particle systems (capable, but heavy runtimes and less control over latency and Syphon), Vulkan via MoltenVK (adds a translation layer with no benefit on Mac-only), TouchDesigner (excluded by spec).

---

## 3. Project structure

The Xcode project is **generated from `project.yml` by XcodeGen**, so Claude Code edits a readable text file instead of the fragile `.xcodeproj`.

```
ParticleVJ/
├── project.yml                 XcodeGen spec (targets, settings, shader build)
├── CLAUDE.md                   Rules and context for Claude Code
├── docs/
│   ├── SPEC.md                 Your original project prompt
│   ├── ARCHITECTURE.md         This file
│   ├── HARDWARE.md             Exact chip/macOS, recorded on first run
│   ├── BENCHMARKS.md           Results per milestone
│   └── references/             Screenshots/clips from reference videos
├── Vendor/
│   └── Syphon-Framework/       git submodule
├── Sources/
│   ├── App/        ParticleVJApp.swift, AppState.swift, BridgingHeader.h
│   ├── Engine/     GPUContext, RenderLoop, FrameClock, Renderer, PerfMonitor
│   ├── Params/     Parameter, ParameterRegistry, ParamSnapshot
│   ├── Video/      VideoSource (protocol), FileVideoSource, CameraVideoSource
│   ├── Particles/  ParticleSystem, ParticleModes
│   ├── PostFX/     TonemapPass (P1), TrailsPass, BloomPass (P3)
│   ├── Color/      Palette (gradient LUT), HalloweenPalettes
│   ├── Output/     SyphonOutput
│   ├── Audio/      (P2) AudioInput, FFTAnalyzer, BandFollower, ModMatrix
│   ├── Presets/    (P4) Preset, PresetStore, PresetMorph
│   └── UI/         MainView, SourcePanel, ParamPanel, StatusBar, PreviewView
├── Shaders/
│   ├── ShaderTypes.h           Structs shared by Swift and Metal
│   ├── Particles.metal         init + simulate kernels
│   ├── ParticleRender.metal    point / quad vertex + fragment
│   ├── Post.metal              tonemap, trails, bloom
│   └── Noise.metal             (P3) simplex / curl noise
└── Tests/
    ├── ParameterRegistryTests.swift
    ├── BandFollowerTests.swift (P2)
    └── BenchmarkRunner         headless sweep → CSV
```

---

## 4. Pipeline diagram

```mermaid
flowchart LR
  subgraph CPU["CPU (threads never block the render thread)"]
    VF[Video file / camera] --> DEC[AVFoundation + VideoToolbox<br/>hardware decode]
    AU[Audio device / system tap] --> RING[Lock-free ring buffer]
    RING --> FFT[vDSP FFT → 3 bands<br/>→ envelopes]
    UI[SwiftUI controls] --> REG[Parameter registry]
    FFT --> MOD[Mod matrix]
    REG --> MOD
    MOD --> SNAP[Per-frame param snapshot<br/>→ uniform buffer]
  end
  DEC -->|IOSurface, zero copy| VT[Video texture]
  subgraph GPU["GPU (one command buffer per frame)"]
    VT --> ANA[Analysis: downsample,<br/>luminance, optional flow]
    ANA --> SIM[Compute: simulate particles]
    SNAP --> SIM
    SIM <--> BUF[(Particle buffer<br/>GPU-private)]
    BUF --> DRAW[Render points / quads<br/>additive → HDR rgba16F]
    DRAW --> TR[Trails feedback]
    TR --> BL[Bloom]
    BL --> TM[Palette + tonemap<br/>→ output texture]
  end
  TM -->|GPU blit to IOSurface| SY[SyphonMetalServer → Resolume]
  TM -->|only when visible| PV[Preview layer]
```

---

## 5. GPU particle system design

**Memory layout (48 bytes per particle):**

```
float4 posLife   // xyz position, w = life / bind factor
float4 velSeed   // xyz velocity, w = random seed (as float bits)
float2 home      // target UV in the source frame
half4  color     // current RGBA
```

- Allocate the maximum pool once (e.g. 4M particles = 192 MB). The **count slider just changes how many are simulated and drawn**, so changes are instant with no reallocation.
- Update **in place**: each thread owns one particle and reads no neighbors, so particle ping-pong buffers aren't needed. Ping-pong is used only for feedback textures (trails).
- **Particle count is independent of output resolution.** Sprite size is stored in normalized units and scaled by `outputHeight / 1080`, so a preset looks the same at 1080p and 4K.

**Video → particles (Phase 1):**
- Home positions: a jittered stratified grid over the aspect-fit video rect (avoids visible grid lines).
- Each frame: sample the video at `home` from a mip level chosen by *sampling resolution* → color and luminance.
- *Brightness/contrast threshold* controls visibility (fade, don't kill). *Fidelity* = spring stiffness toward home. *Displacement* = luminance-driven offset plus noise. *Color preservation* = mix between video color and palette LUT. *Opacity* is global alpha.

**3D (M1.7, reference 1):** world space is a plane one unit tall centred on the origin (x right, y up, z toward the camera). Each particle's spring target gains a Z of (perceptual brightness + Wave amount × 3D value noise(x, y, time × speed)) × Depth. The vertex shader projects with a perspective camera orbiting the plane (Angle/yaw, Tilt/pitch, Distance as a multiple of the fit distance, Field of view); at angle 0, tilt 0, distance 1 the plane exactly fills the frame. Point size scales with fit distance / view depth; spacing scales the same way, so the coverage normalization still holds. Blending stays additive and order-independent (no depth test), so overlapping layers show through each other; opaque squares with occlusion are a possible later option. Still images are decoded once into an IOSurface BGRA buffer and fed through the video path as a source that never advances.

**Better reconstruction (recommended, Phase 3): density follows light.** Particles that stay below threshold for several frames respawn at a brighter location, chosen on the GPU by testing a few random candidate UVs. The same particle budget then lands where the image actually is, which sharpens reconstruction far more than raw count.

**Rendering:**
- Phase 1: point primitives with `[[point_size]]`, soft round falloff in the fragment shader, additive blending into `rgba16Float`.
  - As built (M1.3): rgb accumulates Σ(weight·color) and alpha Σ(weight). The tonemap mixes additive light (× gain, rolled off above 0.8) with a normalized reconstruction (Σ(weight·color) / Σ(weight), faded where coverage is low) by a **Fill** parameter. Additive alone left ~4 % holes at 1M particles; normalized at Fill 1 reaches SSIM 0.91 against the source.
  - Homes are jittered within the middle half of each grid cell (full-cell jitter caused the holes), and the source is sampled through a `bgra8Unorm_srgb` view of a mipmapped output-size copy, so samples and mips are linear.
  - **Fidelity** sets spring stiffness and, below 0.85, a slow per-particle wander around home, so it visibly loosens the image even when nothing is moving.
- Phase 3: instanced velocity-stretched quads for streaks and motion blur.
- **No sorting:** additive blending is order-independent. A "solid" look uses premultiplied soft alpha without sorting; weighted blended OIT is the fallback if artifacts show.

**Later modes:**
- **Disintegration (P3):** per-particle bind factor 0–1. A sweeping noise mask releases particles into turbulence or explosion; a spring lerp brings them back smoothly.
- **Optical flow (P3):** pyramidal Lucas-Kanade in compute at ¼–⅛ resolution (~480×270), output to an `rg16Float` flow texture that particles sample. Expected cost is low single-digit ms, to be benchmarked. Apple Vision's optical-flow request is an alternative with higher quality but more latency; worth comparing.
- **Curl noise (P3):** analytic curl of 3D simplex noise per particle is the main cost at 2M. Faster option: bake an animated low-res 3D vector field (e.g. 64³) per frame and sample it.
- **Trails (P3):** feedback texture, optionally half-res: `out = prev × decay (+ slight zoom/rotate/displace) + current`.
- **Bloom (P3):** dual-Kawase down/up chain starting at half res.
- **Emitters (P3):** embers and bursts use a dead-list with atomic counters and indirect draw calls.

**Where the cost goes:**

| Cost driver | Scales with | Lever |
|---|---|---|
| Simulation | particle count × kernel complexity | Bake noise fields, simplify physics |
| Rasterization | particle count × average sprite area (overdraw) | **Dominant at 4K.** Cap sprite size, adaptive count |
| Post-processing | output resolution | Half-res trails and bloom, render scale |

**Expectation, to be verified:** 1–2M small particles at 4K60 with simple physics is realistic on a Max chip. Large sprites and full-res post are what break the budget. **Resolume shares the same GPU**, so the target is ≤12 ms GPU per frame, not 16.7.

**Benchmark mode:** a headless sweep over N ∈ {100k, 250k, 500k, 1M, 2M, 4M} × {1080p, 1440p, 4K} × sprite size {1, 3, 8 px}, logging per-pass GPU time to CSV. Results go in `docs/BENCHMARKS.md`.

---

## 6. Audio engine (Phase 2)

- Input: any Core Audio device (your interface, or a loopback). System audio via Core Audio process taps (macOS 14.2+) removes the need for BlackHole.
- FFT: 2048-point Hann window at 48 kHz, hop 512, vDSP.
- Three bands with adjustable edges (defaults: 20–150 Hz, 150 Hz–2 kHz, 2–16 kHz).
- Per band: gain, sensitivity, threshold, attack, release, smoothing, envelope follower, transient detection (spectral flux).
- **Mod matrix:** a list of routes `{source band, target parameter, depth ±, curve (linear / exp / log / S), smoothing}`. Routes are summed per target, clamped to the parameter's range, and evaluated once per frame into the uniforms. Unlimited routes per band and per parameter.
- Optional: onset/beat detection, and Ableton Link tempo sync (see §10).

---

## 7. Halloween presets

Palettes are 256×1 gradient LUT textures, mapped by luminance, speed, life, or height, with an option to keep source colors. As built (M1.4): one `rgba8Unorm_srgb` texture, a 256-texel row per palette, uploaded once at startup; mapping by brightness, height or speed (life comes with emitters). For height and speed the palette sets the tint and the source keeps the brightness, otherwise the picture turns into a plain gradient.

| Color | Hex |
|---|---|
| Pumpkin orange | `#FF7518` |
| Deep purple | `#3B0A57` |
| Toxic green | `#39FF14` |
| Blood red | `#8A0303` |
| Black | `#000000` |
| Ghostly white | `#E8F1F2` |

Preset set: **Embers** (rising, flickering orange), **Ghost Flow** (slow pale curl-noise drift), **Smoke Trails** (long decay feedback), **Pumpkin–Purple Pulse** (bass-driven palette swing), **Eerie Silhouette** (high threshold + edges, optional person-segmentation mask), **Beat Burst** (transient-triggered disintegration).

---

## 8. Interface

Layout per spec: left (source, playback, mode, presets) · center (preview) · right (particles, physics, color, mod matrix, post) · bottom (meters, FPS, GPU ms, CPU ms, particle count, Syphon status such as "Publishing 3840×2160 @ 60 · 1 client").

- Meters and stats refresh at ~30 Hz so SwiftUI never competes with rendering.
- Every control binds to the Parameter Registry. No control talks to the renderer directly.

---

## 9. Syphon output

- `SyphonMetalServer(name:device:)`, then `publishFrameTexture(_:on:imageRegion:flipped:)` on the frame's command buffer. A 4K BGRA frame is ~33 MB per blit, negligible on a Max chip's memory bandwidth.
- Output size: 1920×1080, 2560×1440, 3840×2160, or custom. Target 30 or 60. Optional alpha. Configurable server name.
  - As built (M1.5): resizing reallocates the output, source and HDR textures on the render thread between frames (frames in flight keep the old ones alive), and the preview is handed the exact texture each frame used. Alpha is "light as alpha" (max of the encoded color), premultiplied. Renaming swaps in a new server at the next frame and stops the old one on the main thread.
- Keeps publishing with the preview hidden or minimized (render thread is independent of the window).
- **Test in Resolume during Milestone 1.1:** image orientation, alpha behavior, and gamma, before any particle work.

---

## 10. Implementation plan

Each milestone is roughly 1–2 Claude Code sessions. Each must build and pass its checks before the next starts.

### Phase 1: Functional GPU MVP
| Milestone | Deliverable | Done when |
|---|---|---|
| **1.1 Skeleton + Syphon** | XcodeGen project, Syphon submodule builds, window, render thread clears the output texture to an animated color, Syphon publishes | Resolume shows the moving color at 4K; still works with the window minimized |
| **1.2 Video** | Open MP4/MOV, AVPlayer, zero-copy textures, video drawn to output, play/pause/seek/loop | 4K file plays smoothly in preview and Resolume |
| **1.3 Particles** | 4M pool, init + simulate kernels, point rendering, HDR + tonemap | Video reconstructed from 1M particles |
| **1.4 Controls + palettes** | Parameter Registry, right-panel sliders for all video-to-particle controls, basic Halloween palettes | Every slider visibly changes output in real time |
| **1.5 Output + stats** | Resolution/FPS/name/alpha settings, FPS + GPU/CPU ms + count readouts | Switching to 1080p/1440p/4K works live |
| **1.6 Benchmark + soak** | Benchmark sweep → CSV, 60-minute stability run | Results in `BENCHMARKS.md`, no drift or leaks |
| **1.7 3D particles + parallax** | Following reference 1 (`docs/references/README.md`): depth = brightness × depth amount + animated noise waves (amount / scale / speed); perspective camera with angle / distance / field-of-view parameters (all modulatable, for Phase 2 audio); perspective point sizes; sprite shape square or soft round; threshold softness; Fit / Fill; still images (PNG/JPG/HEIC) as a source | A clip and a still image both show clear parallax when the camera parameters move, and the depth waves animate; 4K60 with 1M particles within budget |
| **1.8 AI depth** | Second depth mode from a monocular depth model (Core ML, Neural Engine), run asynchronously at a lower rate than video; depth map reaches the GPU zero-copy. Beyond the reference, which uses brightness only | Faces/objects/background separate into layers on real footage; render thread never waits on the model |

**Owner direction (2026-10-28):** the visual target is a **3D** particle system, videos/images → particles in space, using parallax, not a flat 2D reconstruction. Reference 1 (a TouchDesigner image/video → 3D point cloud tutorial, transcript in `docs/references/README.md`) uses brightness + animated noise as depth, flat square points, a 3D camera, bloom. Decisions: depth from both brightness and an AI model, switchable (brightness first; AI depth is optional since the reference doesn't use it; **owner: match the tutorial in M1.7 first, decide on AI depth after seeing it**); camera motion to be driven by audio in Phase 2, so camera controls are registry parameters (sliders until then). The AI model is a new dependency: confirm the specific model and size with the owner before adding it. **Owner approved (2026-10-29):** Apple's Core ML Depth Anything V2 Small F16 (49.8 MB, Apache-2.0), fetched by `Tools/fetch-depth-model.sh` (pinned revision and SHA-256), not committed.

**AI depth (M1.8):** `Depth source` = Brightness | AI. The render thread never waits on the model:
1. When the model is idle (`DepthEstimator.tryClaimInput()`, a try-lock) and the source has changed since the last capture (new video frame, new clip/image, fit or size change), the frame's command buffer also runs `depthInput`: the source's homeRect, sampled from the mipmapped source, into a 518×392 BGRA IOSurface the model reads directly.
2. The command buffer's completion handler wakes the depth thread, which runs the model on the Neural Engine into a pooled 518×392 half-float IOSurface (`outputBackings`, so no copy), measures its 1st/99th percentiles on the CPU (every 4th pixel; eased per source), and publishes it.
3. Every frame, `depthSmooth` normalizes the newest map (larger = nearer → 0 far .. 1 near) and eases a ping-pong smoothed map toward it (AI smoothing, seconds). The simulate kernel samples that map at the particle's position within homeRect in place of brightness; the wave noise still adds on top.
Results are only used for the source they were captured from; until the first result for a new source the previous map stays, then the smoothed map jumps to the new one. With no model in the bundle, AI reports "not installed" and particles use brightness. The model loads on first use (a few seconds the first time on a machine).

### Phase 2: Audio engine
Device selection → FFT + 3 bands + band controls → meters → Parameter Registry routes → mod matrix UI.

| Milestone | Deliverable | Done when |
|---|---|---|
| **2.1 Audio input** | Input picker: None / System audio (Core Audio process tap, macOS 14.2+) / any input device (interface, BlackHole, …); HAL IOProc downmixes to mono into a lock-free ring (C, real-time safe) that the render thread drains each frame; input gain; RMS + peak meter (dBFS); unplug → "waiting", replug → resumes; choice remembered | The meter follows the owner's music from their interface or system audio; unplugging the device doesn't crash or stall rendering; render timing unchanged |
| **2.2 Bands** | 2048-pt Hann FFT (vDSP, hop 512), 3 bands with adjustable edges, per band gain / sensitivity / threshold / attack / release / smoothing, envelope + spectral-flux transients; three band meters | Kick, mids and hats move their own meters on real music |
| **2.3 Modulation** | Routes {band, target, depth ±, curve, smoothing} evaluated once per frame into the snapshot (modulatable parameters only); mod matrix UI; sliders show the modulated value | Audio visibly drives camera, depth and particle parameters in Resolume |

**Audio input (M2.1):** the IOProc (Core Audio's real-time thread) only calls `PVAudioRingWriteDownmix` (C, no locks or allocation): all channels averaged to mono, appended to a 65,536-sample ring with an atomic write counter. The render thread reads whatever arrived since its last frame (at most the newest half of the ring) and updates the meter: RMS (10 ms attack, 300 ms release) and peak (0.8 s hold, then 24 dB/s). Device start/stop runs on a serial queue, never the main or render thread. System audio is a private aggregate device containing one global stereo process tap; it's rebuilt when the default output device changes. Input devices need the Microphone permission; system audio needs Screen & System Audio Recording. With an ad-hoc signed build, macOS may ask again after a rebuild.

**Bands (M2.2):** the render thread passes each frame's new samples (after Input gain) to `BandAnalyzer`: a Hann FFT (vDSP) every quarter window, about 43 ms whatever the input (2048 points at ≥ 32 kHz, 1024 below, e.g. a 16 kHz webcam mic), calibrated so a full-scale sine reads 0 dBFS. Bands: Low 20 Hz–*Low/Mid* (150), Mid to *Mid/High* (2 kHz), High to 16 kHz or the input's Nyquist. Per band:
- **level** = (band dB + band Gain − Threshold) / range, clamped 0…1, where range = 60 − 54 × Sensitivity dB (33 dB at the default). Then an attack/release envelope per FFT hop, then Smoothing per frame.
- **transient (hit)**, revised after the owner saw misses and misfires through a webcam mic. Flux is the dB the band's energy grew, counting only bins that rose (energy-weighted, so flickering noise bins barely count). A hit needs all of these:
  - flux ≥ max(1 dB, its 1 s mean + (3 − 2.25 × Sensitivity) × its standard deviation);
  - the band louder than its last 0.25 s average by 7 − 4 × Sensitivity + 6/√bins dB (narrow bands wobble more);
  - the band above its own noise floor + 3 dB and above −90 dBFS;
  - the band within 40 dB of the loudest band (masking: a kick's faint click doesn't count as a hat);
  - re-armed (flux fell back since the last hit), and at least 80 ms since it.

  The hit value falls with a 120 ms time constant. Threshold affects level only, not hits.
- Tests: kicks in noise 30 dB down are caught 20/20 at 48 and 16 kHz; loud/quiet kicks 18 dB apart, 20/20; 20 s of pure noise gives ≤ 4 false hits.
These `AudioBands` (level, transient, dB for each band) are what M2.3 routes into parameters. Cost: ~0.2 ms per frame in a Debug build, including the test signal.

**Modulation (M2.3):** a route is {source: Low/Mid/High level or hits, target: any modulatable parameter, depth −1…+1 × the target's full range, curve Lin/Exp/Log/S, smoothing 0–2 s, on/off}. `ModMatrix` (main thread) owns the list, remembers it between launches, and publishes it versioned through a TryLockBox. On the render thread, each frame `Modulator` drains the audio, eases each route, sums them per target, clamps to the range, and produces the frame's snapshot (`base` = the controls, `snapshot` = base + modulation), so every consumer sees the modulated values with no other changes. A route's smoothing state survives edits to other routes. UI: the Modulation section in the left panel (route cards), right-click → Modulate with on any modulatable slider, and modulated sliders show "set → live" plus a live bar.

**LFOs and Roll (owner request, 2026-10-29):** four general LFOs (`LFOBank`, render thread) with Rate (0.01–10 Hz, modulatable) and Shape (Sine, Triangle, Saw, Square, Wander), output −1…1. They are route sources next to the bands (`ModSource.lfo1…4`, raw values stored in presets). LFO sources are **bipolar**: they swing the target both ways around the slider's value, like Ableton's LFO (curves shape the magnitude and keep the sign). Audio sources stay one-way (0…1). New LFO routes start at ±5 % depth, audio at +25 %. UI: the Modulation list has one card per source (owner request): an LFO card shows its scope, Shape, Sync to beat and Rate / division once, an audio card shows its live signal, and each card lists every parameter that source drives (on/off, target, depth, curve, smoothing, + Target), and LFO nodes in the graph, each with a live scope (the waveform drawn from its shape, with a dot at the current cycle position from `FrameStats.lfoCyclePositions`; Wander shows only the dot). Only the scope views follow `LiveStats` (measured: about 37 % app CPU with a clip, 60 fps). Parameter nodes in the graph fed by LFOs grow a scope showing every incoming LFO in its color (flipped for a negative depth, faint when the route is off), and LFO route cards in the Modulation list show the same scope. **Roll** (`camera.roll`, ±180°, modulatable) spins the image around the screen center (view-space Z rotation). For audio-driven circular motion, route a band into Orbit depth / Orbit rate, since an Angle route only pushes one way.

**Tempo (owner request, 2026-10-29):** `TempoTracker` (render thread, no dependency) takes one onset value per FFT hop from the band analyzer (energy-weighted flux; 0.5 low + 0.3 mid + 0.2 high). Every 0.5 s it:
- autocorrelates the last 6 s of onsets over 50–220 BPM, with a log-Gaussian preference around 120 BPM and a boost when the double period also repeats;
- refines with a parabolic fit, then folds the result into [Range from, 2 × Range from) (default 80–160);
- confirms a tempo change over three estimates, and refines small changes;
- scores confidence by how far the winner stands out from all candidates (measured: music 3.7–6.3 σ, noise ~2.6 σ; below 3 means no rhythm);
- finds the beat grid with a comb over the onsets and eases a continuous beat clock toward it.

Modes: Detect (with ½× / 1× / 2× for octave errors) or Manual / tap (taps set the BPM from the average interval, and every tap lines the grid up). Uses:
- LFO **Sync** and orbit **Orbit sync**: one cycle per division, 1/16 to 8 bars, from the beat clock;
- a **Beat** modulation source: a pulse on every beat (120 ms decay);
- BPM and a four-light bar readout in the Audio panel, BPM in the status bar, and a Beat node in the graph.

Tests on synthetic tracks (kick, off-beat hats, bass, noise): 90 / 120 / 124 / 128 / 140 BPM within ±1; 174 folds to 87 (or 174 with Range from 120); 126 at 16 kHz; beat phase within 12 % of a beat; noise reads as no tempo. Ableton Link (exact tempo from Ableton / rekordbox) would be a new GPL dependency: only with owner approval.

**Edges (owner request, 2026-10-29):** TouchDesigner Edge TOP-style. Per particle, four extra source samples two cells away, one mip level softer, give a brightness gradient; outline = saturate((|∇| − 0.04) × Edge strength). Color keeps its hue at full brightness along outlines, and flat areas go dark. Edges (0–1) blends picture → outlines (it also drives depth, so outlines pop forward). Both are modulatable, and there are no extra samples at 0. Capture: `docs/screenshots/edges-parrot.png`.

**Depth layers (owner request, 2026-10-31):** particles chosen by distance, not brightness. Needs the AI depth map: on = the depth model runs even if Z uses brightness, and layers stay inactive until the first map arrives. Per particle, the map at its home gives soft memberships (background, middle, foreground) from two split points (Background up to, Foreground from) and Layer softness; they sum to 1. Show multiplies visibility by the chosen layers' memberships (hidden particles are culled in the vertex stage, so hiding layers saves draw time). Brightness × scales color, Motion × scales displacement, wander and cloud turbulence, Push adds Z (output heights) so layers separate and parallax grows when the camera moves. Size × is applied in the vertex shader, which samples the map again; the weight is divided by size² so a layer's total light stays the same. Palette Mapping → Depth indexes the palette by the map (near = light end). All but Show are modulatable, so audio can drive one layer only. Captures: `docs/screenshots/layers-parrot.png` (all / foreground / background / push, camera 35°), `layers-depth-palette.png`.

**Flicker (owner request, 2026-10-30: "shadow / light flickering, very Halloween horror"):** a "Flicker" box: on/off (off by default), Style, Amount, Speed, Shadows, Warmth (all but the switch and Style are modulatable). `FlickerGenerator` (render thread, seeded xorshift, no allocation) makes one light level per frame:
- **Candle:** a three-octave smooth wobble plus random gutters (dips to ~0.3).
- **Failing bulb:** a steady hum, then stutters (random on / dim / off holds of 30–110 ms) and blackouts (0.5–1.8 s dead, sputtering back).
- **Lightning:** dim (~0.25), with strikes of 1–2 follow-up flashes up to ~2.6× that decay in ~90 ms.

Amount blends steady → full effect; Speed scales time. The tonemap multiplies the light by the level, warms it toward orange as it dims (Warmth), and darkens toward the edges around a slowly drifting light center (Shadows). The shadow radius shrinks as the light dims, so the dark closes in on every dip. Particles mode only. Tests check each style's character over a simulated minute. Captures: `docs/screenshots/flicker-candle-dim.png` / `-bright.png`.

**Count slider (owner, 2026-10-30):** was linear 100k–4M, so the usable part was a sliver. Now logarithmic, 50k–2M, snapping to 10k (`Parameter.logScale`, `Parameter.step`). The particle pool shrank to 2M (frees 96 MB), and the benchmark sweep now runs to 2M.

**Mouse camera (owner request, 2026-10-29):** TouchDesigner viewer navigation on the preview (`CameraNavigator`), mapped as reference 2 describes it (owner's choice, after a first version had middle and right swapped): left-drag rotates (Angle / Tilt, 0.3°/pt); right-drag pans (`camera.panX` / `camera.panY`, in frame heights, applied as a view-plane translation; scaled by Distance over the letterboxed output height so the image tracks the cursor); middle-drag left/right and the scroll wheel zoom (Distance × e^−k·pts); H homes (front view, distance 1, no pan). Trackpad: Shift-drag pans, Option-drag zooms, pinch zooms. All of it writes the registry, so the sliders follow, presets save it, and modulation / orbit LFO still add on top. Values clamp to each parameter's range (Angle ±90°, Tilt ±60°).

**Modulation graph (owner request, 2026-10-29):** a node view of the same routes, in its own window (Window → Modulation Graph, ⇧⌘G, or "Open node view" in the Modulation section), e.g. for a second screen. Left: Low / Mid / High follower nodes (live level bar, hit light, dB) with **level** (envelope) and **hits** output ports. Right: parameter nodes for every route target plus any added with "Add parameter" (live value bar with a marker at the set value). Drag from an output port onto a parameter to add a route. Cables are Bézier curves in the band's color, thicker and brighter with the live signal, dashed when off. Each cable has a depth pill near its parameter end (staggered when several cables share a parameter): drag it up or down to change depth, click it to open an inspector bar (on/off, depth, curve, smoothing, delete). Nodes sit in fixed columns (not free-floating). `ModGraphRenderTests` renders the graph offscreen as a layout check (`docs/screenshots/m2.3-mod-graph-render.png`; offscreen rendering can't draw menus or buttons).

**Presets (owner request, 2026-10-29; pulled forward from Phase 4):** one JSON file per preset in `~/Library/Application Support/ParticleVJ/Presets/`, holding every parameter by id plus the modulation routes. The files can be copied between the owner's two Macs; the folder is re-read when the panel appears or the folder button is clicked. Rig settings (target FPS, resolution, custom size, alpha) and the test signal are left out, so recalling a look never changes what Resolume receives; the Syphon name isn't a parameter. Loading publishes all values as **one** snapshot (the render thread never sees half a preset) and replaces the routes. A parameter missing from an older preset loads at its default; unknown ids are ignored. UI: preset grid at the top of the right panel (click to load; right-click to update, rename or delete, which moves the file to the Trash), "modified" with Update / Revert, ⌘S updates the current preset, ⌘[ / ⌘] step through presets. The last preset is remembered but not applied at launch. Morphing between presets is still Phase 4.

**Camera orbit (owner request, 2026-10-29):** an Ableton-style LFO added to Angle and Tilt each frame (`CameraLFO`): Orbit depth (default ±1.5°), Orbit rate (0.05 Hz, a circle every 20 s), Orbit shape (Sine / Triangle / Wander, smoothed random), Orbit phase between the two (90° circle, 0° line). The phase accumulates, so changing the rate never jumps; depth and rate are modulatable for M2.3. No tempo sync yet (needs a tempo source, e.g. Ableton Link).

### Phase 3: Advanced visuals
Original list: curl-noise turbulence → disintegration → trails → bloom → optical flow → density-follows-light → emitters → Halloween preset pack.

**Owner direction (2026-10-29), from references 2 and 3 (`docs/references/README.md`):** bring in the living particle cloud, feedback trails, lit 3D cubes with a cone light, and post FX (tilt-shift, grain, bloom, background color, image through a noise mask). Milestones, cheapest first; every new control is modulatable where it makes sense, so audio can drive it:

| Milestone | Deliverable | Done when |
|---|---|---|
| **3.1 Living cloud** | Particles get a life (Life s ± Variance): born on their image point, drift with **curl-noise turbulence** (Amount, Scale = TD's period: small = fine shimmer, large = broad swirls; Speed), fade in and out over their life, and are reborn on the image. All on the GPU in the simulate kernel (no CPU sim). Off = today's look | The image stays recognizable while it shimmers and breathes; audio → Turbulence works; 4K60 at 1M within budget |
| **3.2 Feedback trails** | Float (rgba16Float) feedback buffer: the previous output, blurred slightly and faded (Decay 0.9–0.999, Blur), composited under or over the particles; resets on clip change; optional half resolution | Camera moves and turbulence leave long soft trails that fade; within budget at 4K |
| **3.3 Post FX** | Bloom (threshold, intensity, radius; half-res mip chain), tilt-shift (band position, width, blur), film grain (amount, size), background color, and the source image through an animated noise mask (amount, scale, speed) | Each effect visibly changes the output and can be switched off at no cost; total post ≤ 2 ms at 4K |
| **3.4 Lit cubes + cone light** | Sprite shape "Cube": each particle drawn as a small shaded box (impostor quad with box normals, so 1M stays affordable), Phong shading from a spot / cone light (position, angle, soft roll-off into darkness so the cloud's edges vanish), plus an auto-rotate (turntable) speed | Cubes read as 3D with light falloff at the edges; the turntable works; measure the cost at 1M / 4K and lower the default count if needed |

**Living cloud (M3.1), as built:** "Living cloud" toggle with Life (0.3–10 s), Life variance, Fade in / out (fraction of life), Turbulence (drift speed, frame heights per second), Turbulence size (TD's period: 1 / frequency), and Turbulence speed (how fast the field evolves). Everything except the toggle is modulatable.
- **Simulate:** each particle keeps its birth time in `posLife.w`. At the end of its life (length varies by seed and birth) it's reborn at a fresh random point inside its own grid cell, so coverage stays stratified and no fixed pattern forms. When the cloud is switched on (or after any long gap), births are spread over one life so particles don't all appear at once.
- **Drift:** an offset from the live target (`velSeed.xyz`; the spring is off), so depth waves, AI depth and video motion still show under it. The offset follows a 2D curl-noise field (analytic-derivative value noise) plus a gentle depth noise.
- **Fade:** the renderer computes it (`Shaders/ParticleMath.h`) and scales the particle's weight as well as its color, so fading particles thin the image instead of darkening it (the threshold mask still darkens).
- Off, the spring path is untouched (today's look). Captures: `docs/screenshots/m3.1-cloud-front.png` (defaults, straight on) and `m3.1-cloud-angle-turbulence008.png` (default angle, Turbulence 0.08: the image dissolves into swirling smoke). Cost: `docs/BENCHMARKS.md` § M3.1.

**Feedback trails (M3.2), as built (2026-10-31):** a Trails box: Trails (0–1; 0 = off and no pass), Decay (0.9–0.999, the share left after each 60 fps frame, raised to dt × 60 so trails last as long at any frame rate), Blur (0–4 px, a 5-tap spread of the previous trail each frame, so trails soften as they fade), Mode, Half resolution.
- **Pass** (`TrailsPass`, timed as "Trails"): compute kernel `trailsUpdate` writes trail = max(particle light now, blurred previous trail × decay) into one of two rgba16Float ping-pong textures (full or half output size, allocated on first use). A max, not a sum, so long trails never pile up past the brightest light that left them. The light is the same `particleLight` the tonemap uses (at half resolution one bilinear sample averages 2×2 pixels).
- **Composite** (tonemap, before flicker, atmosphere and film): Over = mix(light, max(light, trail), Trails); Under = the trail only where no particle covers the pixel now (coverage from the HDR weight), so the particles stay crisp in front of their trails. Bloom still glows from the particles only.
- **History** starts over on a new clip (render loop → `Renderer.resetTrails`), a resize or Half resolution change (new textures), Video mode, or after any frame with Trails at 0.
- Cost at 4K, live, sharing the GPU with the owner's app (`docs/benchmarks/m3.2-*.csv`): trail pass ≈ 0.6–1.0 ms at full resolution, ≈ 0.34 ms at half. Capture: `docs/screenshots/m3.2-trails.png` (off / Over / Under / Over at half resolution; living cloud with turbulence 0.2, orbit 20°, Decay 0.985).

**Post FX (M3.3), as built (2026-10-31).** Bloom and film grain already existed (reference 4); added:
- **Tilt-shift** box (Blur px at 1080p, Band position, Band width): the particle light at quarter resolution (the bloom bright kernel with no threshold), blurred horizontally and vertically (the bloom blur kernel); the tonemap blends from sharp to that copy over a quarter of the frame height beyond the band. A first version blurred the full-resolution HDR target in two 13-tap passes and cost 1.9–4.4 ms at 4K, so it was replaced.
- **Image mask** box (Amount ≈ share of the frame, Scale = patches per frame height, Speed): two octaves of 3D value noise (x, y, time) with a soft edge, computed at eighth resolution into an r16Float texture (computing it per pixel in the tonemap nearly doubled the tonemap's cost); the tonemap shows the solid source image (× Exposure × Opacity, × source alpha) through it, over particles, trails and background.
- **Background** box (Brightness 0 = off, Hue, Saturation): a linear color screened under the light (`lit + bg × (1 − lit)`), so it fills empty, dark and thresholded areas and gives way where the picture is bright. (Coverage by particle weight was tried first: particles faded by Opacity or Threshold still hid it.)
- Order in the tonemap: particle light → background → tilt-shift → trails → bloom → image mask → flicker → atmosphere → film → blackout. The "Post" pass (`PostPrepPass`, timed as "Post") runs only when tilt-shift or the mask is on; textures are allocated on first use.
- Cost at 4K, live, sharing the GPU (`docs/benchmarks/m3.3-*.csv`): Post pass 0.25 ms (tilt) / 0.11 ms (mask); with tilt + mask + background + bloom + grain, post total (Post + Bloom + Tonemap) ≈ 1.6 ms, within the ≤ 2 ms target. With trails, scratches, specks and ash on as well, ≈ 4.4 ms. Capture: `docs/screenshots/m3.3-post-fx.png` (off / tilt-shift / image mask / orange background).

**Lit cubes + cone light (M3.4), as built (2026-10-31).**
- **Shape → Cube:** still one point sprite per particle (no extra geometry). The fragment shader ray-casts a box of half-size 0.57 sprite radii (its widest outline fits the sprite) along the view ray in the box's own frame (orthographic within the sprite); the face hit gives the normal. Each cube tumbles about its own random axis (seed), at Cube spin turns per second; its orientation includes the view rotation so cubes turn with the world. Cubes draw solid: blending off, a memoryless depth32Float attachment (tile memory only, no RAM), weight 1, so the tonemap reads them as the normalized image (Fill is forced to 1). A fading cloud cube dims instead of thinning.
- **Cone light:** a spot at Light X / Y / Z (world, frame heights) aimed at the frame's center; Cone angle is the half-angle, Softness where the roll-off starts (cos inner = cos(angle × (1 − softness))). Lighting is in view space (the light position and axis are transformed on the CPU each frame; `ParticleUniforms.view` is new). Cubes: ambient + intensity × spot × diffuse, plus a small specular. Round / square sprites: ambient + intensity × spot (falloff only). Particles the light doesn't reach (and with Ambient 0) are culled in the vertex stage. With the light off, cubes use a fixed soft key light.
- **Turntable** (Camera box): degrees per second added to the camera angle on the render thread.
- Cost at 4K, live, sharing the GPU (`docs/benchmarks/m3.4-*.csv`): draw 1M squares ≈ 4.8 ms, 1M cubes ≈ 8.5 ms (frame work ≈ 10 ms: inside the 12 ms budget but little left for Resolume), 250k cubes at size 5 ≈ 3.1 ms, 60k at size 14 ≈ 1.8 ms. The default shape stays Round (so the default count is unchanged); with Cube chosen, the panel suggests ~250k. Captures: `docs/screenshots/m3.4-cubes-closeup.png` (60k at size 14, 4K crop ×4), `m3.4-cubes-cone-light.png`, `m3.4-turntable.png` (two moments 2 s apart at 45°/s).

**Reference 4 ("SHADES – Digital Mirage", owner 2026-10-30) mapped onto ParticleVJ.** Built now:
- the **Ashen** palette;
- the **"Shades (ref 4)"** preset (`docs/presets/`, copy it into the Presets folder on another Mac): Ashen at 0 % preservation, Contrast 1.7, Brightness −0.15, Threshold 0.1, Edges 0.35 / strength 6, a fine slow living cloud, gentle depth, Candle flicker at 0.35 with Shadows 0.85 and Warmth 0.1;
- routes: Low hits → Edges +35 %, Low level → Shadows −25 %, High hits → Turbulence +10 %;
- capture: `docs/screenshots/preset-shades-ref4.png`.

Built on 2026-10-30 at the owner's request (everything off by default; all but the choices modulatable):
1. **Film** box: Grain (per-pixel hash in the encoded image, changes 24×/s; Grain size), Scratches (up to 3 thin vertical lines per film frame, light or dark, random length), Specks (sparse dust blobs per film frame).
2. **Bloom** box (Amount, Threshold, Radius): quarter-resolution bright pass from the HDR particle light (the same `particleLight` the tonemap uses), then a 9-tap horizontal and a vertical Gaussian, in one compute encoder timed as "Bloom". No passes at 0. Normalized light is no longer clamped at 1, so fixed edge colors above 1 glow.
3. **Edge color** (Image box): Image / White / Ember / Blood. A fixed color is layered over palettes (`edgeTint`), so ember outlines survive a grey palette.
4. **Atmosphere** box (Amount, Style Ash / Embers, Speed, Size): three parallax layers of procedural specks in the tonemap. Ash falls and sways, pale; embers rise and flicker, with their own halo (bloom runs before this layer).
5. **Saturation** (Image box): toward grey (0) or richer (2), in the simulate kernel before palettes and edges.
6. **Blackout** (Flicker box, works with Flicker off) and **Show → Blackout (⌘B)** as a panic toggle; route hits to it for cuts to black.

Cost with everything on at 4K / 1M (live, sharing the GPU): about +0.35 ms per frame. The tonemap goes 0.25 → 1.36 ms (atmosphere + film per pixel). The "Shades (ref 4)" preset now uses Saturation 0, grain, scratches, specks, light ash and bloom. Captures: `docs/screenshots/fx-ember-edges.png`, `fx-film-ash.png`, `fx-embers.png`.

Still later or on request: disintegration, optical flow, density-follows-light, emitters, the Halloween preset pack.

### Phase 4: Performance and workflow
Preset save/load and morphing → randomizer → MIDI learn → adaptive quality governor → YouTube import → GPU profiling pass.

Milestones (written 2026-10-31 when Phase 4 started; save / load already shipped in Phase 2):

| Milestone | Deliverable | Done when |
|---|---|---|
| **4.1 Preset morphing** | Loading a preset glides from the current look over Morph time (s) or a number of beats at the detected tempo; menus / toggles / Count switch halfway; routes switch halfway; instant with Morph time 0, Shift-click or Revert | A morph is smooth on the output, can be interrupted by another, and costs nothing measurable |
| **4.2 Randomizer** | "Randomize" (look only, or one box): new values within musical ranges, never touching rig settings; undo | Ten presses give ten usable, different looks; one undo restores the previous |
| **4.3 MIDI learn** | CoreMIDI input; right-click a control → Learn, move a knob / fader / pad; CC → continuous, notes → toggles / preset recall; mappings saved, shown in a list | Owner's controller drives sliders and presets with no perceptible lag |
| **4.4 Adaptive quality governor** | Watches GPU frame time; above budget, steps Count (then Size, trails resolution) down, and back up after headroom returns; logs each change | A deliberately heavy look holds 60 fps at 4K with Resolume running, and the log shows the steps |
| **4.5 Video import** | Import a local file into a managed folder (and, only with the owner's approval of a downloader dependency, a URL for content they have rights to) | Imported clips appear in Open and play like any other |
| **4.6 GPU profiling pass** | Profile every pass at 4K with typical looks; fix the top costs; refresh `docs/BENCHMARKS.md` | Typical looks leave ≥ 40 % of the 12 ms budget |

**Preset morphing (M4.1), as built:** `ParameterRegistry.set(_:morphSeconds:morphBeats:)` publishes the preset's values with a `MorphSpec` (id, seconds, beats) that every later snapshot keeps carrying, so a slider moved right after a load can't hide it from the render thread. The render loop keeps `target` (latest snapshot) and `base` (what it renders from); a new spec id starts a morph from the current `base` (so morphs chain smoothly), and `Morph.blend` eases continuous values (log for log-scale parameters, the short way round for hue), switches discrete ones and Count at the halfway point, and leaves rig settings at the target. Audio modulation applies on top as usual. Routes switch halfway (main thread, cancelled if another load comes first). Beat length uses the detected tempo; without one it falls back to Morph time.

**Randomizer (M4.2), as built:** `Randomizer.rules` maps each randomizable parameter to a rule: a range (log-spaced for log-scale parameters), a set of choices, any of its menu choices, an effect amount that comes on with a probability (else its default, i.e. off), or a switch with a probability. Parameters without a rule are never touched: Count, Opacity, Blackout, rig settings, audio, tempo, LFOs, depth source and layers, morph settings, turntable. `LookRandomizer` (main thread) applies new values through `ParameterRegistry.glide(to:)`, so a Morph time makes randomizing glide too, and keeps the previous values of what it changed (30 steps) for Undo (instant). Per box: the right panel's box titles have a context menu "Randomize <box>" that randomizes only that box's parameters with effects forced on. Six random looks: `docs/screenshots/m4.2-random-looks.png` (rendered before the trails / displacement / turbulence / distance ranges were narrowed).

**MIDI learn (M4.3), as built:** `MIDIInput` (Sources/MIDI) creates a CoreMIDI client and a MIDI 1.0 input port, connects every source and reconnects on setup changes; UMP channel-voice words become `MIDIMessage`s (CC, note on / off; note-on velocity 0 = off). The CoreMIDI thread appends to a locked queue and schedules one main-thread flush if none is pending, so a fast knob costs one registry update per main-loop turn, not one per message. `MIDIController` (main thread) holds `MIDIMapping`s {control (CC / note, channel, number) → target (parameter, preset, next / previous preset, randomize, undo randomize)}, saved as JSON in UserDefaults (rig, not presets). Learn: the next CC move or pad press is assigned (replacing other uses of that control) and doesn't itself change the value. Values: CC spreads over the range (log-spaced for log-scale parameters, one step per menu choice, switches on at ≥ 64); a pad flips switches, sets continuous values by velocity, fires actions (CC actions fire at ≥ 64), recalls presets through the normal load (so Morph applies). UI: "MIDI Learn" / "Remove MIDI Mapping" in every right-panel control's and preset's context menu, and a MIDI box in the left panel. Not supported yet: 14-bit / relative (endless) encoders, pitch bend, soft takeover.

**Adaptive quality governor (M4.4), as built:** `QualityGovernor` (pure logic, fed once per ~1 s stats window on the render thread) moves along `QualityLevel.ladder`: Count × 0.8, 0.64, 0.5, 0.4, 0.32, 0.25 (never under the slider's 50k minimum), then Size × 0.8, then trails at half resolution; the level is applied to that frame's `ParticleSettings` (particles mode only). It steps down when a window drops frames (fps < 95 % of the target) or two windows stutter (a gap > two frame lengths), waits two windows after any change, and steps up by probing: after 10 calm windows it raises one step; a step down within 10 windows of a step up doubles the calm needed (≤ 120). **GPU time is deliberately not used:** the first version stepped down when average pass time exceeded a 12 ms budget, and in a live test the GPU's clock fell with the load, so measured time stayed at 12–14 ms while Count went 2M → 500k and the governor hit the bottom of a look that held 60 fps on its own (`docs/benchmarks/m4.4-first-try-gpu-ms-signal.csv`). Changes show in the status bar and the Quality box and are appended to `~/Library/Logs/ParticleVJ/quality.log`. Heavy 4K look, sharing the GPU with the owner's copy (no Resolume): off 54.3 fps average with 56 % of seconds under 57 fps; on 58.8 fps and 15 %, mostly start-up and short dips while probing (`docs/benchmarks/m4.4-heavy-governor-*.csv`).

**Video import (M4.5), as built:** `ClipLibrary` (main thread) owns `~/Movies/ParticleVJ`: lists movies and images newest first, copies imported files in (" 2", " 3" for name clashes), and downloads links by running yt-dlp as a background `Process` with `--no-playlist`, a format chain for one hardware-decodable video-only stream (`bv*[vcodec^=avc1][height<=2160]` → `hvc1` → any MP4 video → best MP4; the app ignores a clip's sound), and `--progress-template` / `--print` lines prefixed `PVJ`, `PVJTITLE`, `PVJFILE` that it parses for progress, title and the final path; Cancel terminates the process. yt-dlp is an owner-approved external tool installed with Homebrew, not bundled; without it the box says how to install it. Verified end to end with Blender's CC-BY open movie "Spring" (a 15 s section): H.264 1920×804 downloaded and played at 24 fps in a steady 60 fps output.

**GPU profiling (M4.6), as built:** measured with `--benchmark-quick` (uncapped, so the GPU runs at full clock; capped 60 fps runs let it clock down and inflate every pass 2–3×). Frame-constant film work (which scratches show, where each atmosphere layer has drifted) moved from per-pixel hashing in the tonemap to `FilmFrame` on the CPU, passed as `scratchLine[3]` / `atmosDrift[3]` in `ParticleUniforms`. The benchmark CSV records every pass. Drawing stays the largest cost (fragment blending, scales with Count × Size², by design); the post passes (tilt prep, bloom, trails) are fixed full-resolution costs of ~0.7 ms each summed per pass, but they overlap on the GPU. Considered and left: sharing one quarter-resolution downsample between bloom and tilt-shift (saves one HDR read only when both are on, under the measurement noise).

**Window capture (owner request, 2026-10-31):** for YouTube playlists the owner chose capturing a browser window over pulling streams with yt-dlp (which would bypass YouTube's player, can't use Premium, and isn't allowed by YouTube's terms). `WindowCapture` (main thread) lists on-screen, normal-layer windows of other apps via `SCShareableContent` and runs one `SCStream` with a desktop-independent window filter (BGRA, sRGB, ≤ 3840 px on the long side, 60 fps, no cursor, no audio). `WindowCaptureSource` keeps the newest complete frame (idle frames skipped) in a TryLockBox; the render thread takes it if unseen, like any `VideoSource`, so frames are zero-copy IOSurfaces. `VideoPlayer.showLive` swaps it in (no playback controls) and stops it on Close or when a file opens. Requires Screen & System Audio Recording permission.

---

## 11. Biggest risks and mitigations

| Risk | Mitigation |
|---|---|
| **Resolume shares the GPU**, so a 16 ms particle frame drops both apps | Budget ≤12 ms GPU; adaptive governor lowers count before frame rate |
| **Overdraw at 4K** from large sprites | Cap sprite size, half-res trails/bloom, render scale, count governor |
| Render loop stalls when the window is hidden, or App Nap throttles timers | Dedicated render thread + activity assertion; minimize test in M1.1 |
| UI and render threads racing on parameters | Immutable per-frame snapshot; render thread never locks against main |
| Syphon orientation, alpha, or gamma wrong in Resolume | Verified in M1.1, before anything else is built on it |
| Video decode stalls or A/V drift | Hardware codecs (ProRes/HEVC), host-time frame pulling, re-use last frame if none ready |
| Thermal throttling on a laptop over a long set | Headroom target, governor, soak test in M1.6 |
| Audio device unplugged or changed mid-set | Handle engine configuration-change notifications; fall back to silence, never crash |
| AI edits corrupting the Xcode project | XcodeGen: the `.xcodeproj` is generated, never hand-edited |
| YouTube import breaks or raises rights issues | Download to a local file ahead of time, only for content you have rights to use; never stream from YouTube during a show |

---

## 12. Suggested extras for a live instrument

- **Ableton Link tempo sync:** rekordbox and Ableton both support Link, so presets can morph on the bar and LFOs can lock to BPM. (Link SDK is GPLv2 or commercially licensed; fine for personal use.)
- **Analyze the video's own soundtrack** when no live input is selected.
- **A/B scene fader:** crossfade between two complete parameter states with one slider or MIDI fader.
- **Panic keys:** blackout, freeze frame, and jump-to-safe-preset.
- **Person segmentation mask** (Apple Vision) for clean silhouettes in Eerie Silhouette.
- **Luminance as depth:** extrude particles in Z by brightness, with a slow camera orbit. (Promoted to M1.7 at the owner's request.)
- **Text/logo emitter** for a DJ name or event logo built from particles.
- **OSC control** alongside MIDI.
- **Quality governor log:** records every automatic quality drop with timestamps, so you can tune after a show.
