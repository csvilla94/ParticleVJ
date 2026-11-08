# Benchmarks

Only numbers from the Max machine (see `HARDWARE.md`) count.

## M1.1 Skeleton + Syphon
2026-10-28, M3 Max (40-core GPU), macOS 26.6.2, Xcode 27.1, Debug build, test signal with
pattern on, 3840×2160 bgra8Unorm output, target 60 fps.

### Syphon delivery (measured by a Syphon Metal client counting frames)
| State | Frames received | Rate |
|---|---|---|
| Window in background, before preview-thread fix | 298 in 10 s | 29.8 fps ✗ |
| Window in background, after fix | 593 in 10 s | 59.3 fps |
| Window minimized, after fix | 3601 in 60 s | 60.0 fps |

The client also read back pixels: top-left white, top-right R255 G0 B0, arrow white,
so orientation and channel order are correct as received over Syphon.

### Status-bar readings (EMA, from screenshots, not a logged run)
| State | FPS | GPU total | Signal pass | Preview pass | CPU encode |
|---|---|---|---|---|---|
| Window frontmost | 59.7–60.0 | 0.34–0.58 ms | 0.27–0.44 ms | 0.09 ms | 0.20–0.23 ms |
| Window in background (after fix) | 60.0 | 1.28 ms | 0.28 ms | 0.85 ms | 0.15 ms |
| Window minimized | 60.0 | 0.20 ms | 0.16 ms | 0 (skipped) | 0.13 ms |

Resolume Arena receives the output correctly (owner check, 2026-10-28). No frame-rate numbers taken inside Resolume.

## M1.2 Video
2026-10-28, M3 Max, macOS 26.6.2, Xcode 27.1. Test clips from `Tools/make-test-video.sh`
(frame number stamped in each frame), 3840×2160 output at 60 fps. Resolume Arena was
running and sharing the GPU during these runs.

### Frame accuracy (in-app counter, `PVJ_VIDEO_DIAG=1`, 5 s windows)
| Clip | New frames/s | Skips | Repeats | Notes |
|---|---|---|---|---|
| HEVC 4K60, 90 s, 4 loops | 60.00 | 0 | 0 mid-clip; 1–2 at each loop seam | gapless loop (AVPlayerLooper) |
| HEVC 4K60, window minimized, 60 s | 60.00 | 0 | 2 per loop seam | Syphon: 3601 frames in 60.0 s |
| H.264 4K30 | 30.0 | 0 | each frame shown twice (expected at 60 Hz) | |
| ProRes Proxy 4K30 | 30.0 | 0 | each frame shown twice (expected at 60 Hz) | |

Before the looper, a seek-based loop held 4–5 frames at every seam.
Toggling Loop mid-playback holds the picture for ~8 frames and steps back 1 frame.

### Cost, Release build, HEVC 4K60 playing (status bar, from a screenshot)
| FPS | GPU total | Source pass | Preview pass | CPU encode | Process CPU | VT decoder |
|---|---|---|---|---|---|---|
| 60.0 | 1.02 ms | 0.19 ms | 0.09 ms | 0.30 ms | 31–38 % of a core | ~6 % |

The Syphon probe without `--counter` measured 57–58 fps with the window visible and 60.0 fps
minimized; the in-app counters showed 60.0 throughout, so the shortfall is likely the probe
missing notifications, but it was not proven.

## M1.3 Particles
2026-10-28, M3 Max, macOS 26.6.2, Xcode 27.1, 3840×2160 output at 60 fps, HEVC 4K60 test
clip. Quality measured on 4K frames captured over Syphon (`Tools/syphon-probe.swift --save`)
against the same paused frame in Video mode.

### Reconstruction quality, 999,750 particles, Size 2.5 px
| Setting | Holes in a solid patch | SSIM vs video | Notes |
|---|---|---|---|
| First version (full-cell jitter, additive only) | 4.09 % | — | worm-shaped black gaps |
| Half-cell jitter + normalized splatting, Fill 1.0 | 0.03 % | 0.906 (PSNR 27.3 dB) | red channel 251.7 vs 251.8 |
| Same, Size 3.25 px | — | 0.953 | larger sprites = more faithful |
| Defaults (Fill 0.75, Fidelity 0.8) | 0.08 % | — | visible particle grain, readable picture |

Every particle control and Output mode changed the captured Syphon frame (PSNR vs baseline:
Count 220k 6.1 dB, Size 3.25 35.2 dB, Exposure 0.4 12.7 dB, Displacement 0.5 10.7 dB,
Fidelity 0.2 9.7 dB, Threshold 0.6 7.2 dB). Count back to 1M re-seeds bit-identically.

### Frame rate, Release build
| Particles | Output fps | Video new frames/s | Syphon |
|---|---|---|---|
| 999,750 | 60.0 | 60.0 | 3600 frames in 60 s, window minimized |
| 2,048,357 | 60.0 | 60.0 | |
| 3,999,000 | 60.1 | **51** | over budget: video frames dropped |

### GPU ms: not reliable yet
Status-bar GPU times for the same 1M scene ranged from 2.85 ms (Sim 0.26, Draw 1.84) to
9.11 ms (Sim 3.01, Draw 4.24) minutes apart, with frame rate steady at 60, and 11.8 ms in the
first seconds after launch. Likely cause: macOS lowers the GPU clock when work fits in the
frame, stretching every pass. Treat these as "time at the current clock", not headroom.
M1.6's benchmark needs a method that measures capacity (e.g. GPU-bound runs).

## M1.4 Controls + palettes
2026-10-28, M3 Max, Release build, 999,750 particles, 4K output, paused test clip.
Change in the captured Syphon frame for each new control (PSNR vs baseline; the paused
baseline itself varies at ~32 dB because Fidelity 0.8 keeps a sub-pixel wander):

| Control | Setting | PSNR vs baseline | Effect seen |
|---|---|---|---|
| Brightness | −0.3 | 14.1 dB | mean gray 73.8 → 52.8 |
| Contrast | 0.4 | 11.1 dB | |
| Sampling | 0.5 | 23.0 dB | edges soften (broader color areas) |
| Opacity | 0.5 | 15.0 dB | mean gray 73.8 → 54.3 |
| Color preservation | 0 | — | bars recolored along the palette (screenshot) |
| Mapping: Height / Speed | — | — | tint by height / by particle speed (screenshots) |
| Palette | each tile | — | after the fix below: Toxic, Jack-o'-Lantern, Ghost and Clip colors each give a distinct look on a dark, desaturated, blue-tinted 1080p clip (screenshots) |

Owner feedback fixed in this milestone: Syphon output was upside down in Resolume (now
published flipped; the probe reads frames as Resolume does), and picking a palette did
nothing because Color preservation defaulted to 1. Now: "Clip colors" is the default,
picking a palette applies it at preservation 0.25, Mapping and Color preservation are
greyed out without a palette, and palettes are a grid of clickable swatches.
| Target FPS 27.5 | — | — | Syphon: 550 frames in 20.0 s = 27.5 fps; GPU ~2.3 ms |

## M1.5 Output + stats
2026-10-28, M3 Max, Release build, 999,750 particles, HEVC 4K60 clip, Resolume connected.

### Live resolution switching (Syphon probe connected throughout, `--sizes`)
| Time | Size seen by the client | Frames before the next switch |
|---|---|---|
| 0.3 s | 3840×2160 | 359 |
| 6.7 s | 1920×1080 | 466 (~56/s) |
| 15.0 s | 2560×1440 | 475 (~56/s) |
| 23.4 s | 3840×2160 | — |

No reconnect, no dropped connection. 1080p with the window minimized: 1800 frames in 30.0 s.

### Alpha ("light as alpha", premultiplied)
Alpha mask of a captured frame: black counter blocks alpha 0, colored bars ~247, white blocks
255; pixels premultiplied (e.g. R228 A228).

### GPU readout
The output command buffer's start→end span read 11.7–12.8 ms while the timed passes summed to
~2.4 ms, flipped or unflipped Syphon alike (A/B in the same session). The span includes waits
on other GPU work, so the status bar now shows **GPU = sum of timed passes** (avg and worst
frame over 1 s) and the span only for reference. Typical at 4K/1M: GPU 4.4 ms (worst 8.4),
CPU 0.42 ms (worst 0.80), worst frame interval 17.7 ms at 60 fps.

## M1.6 Benchmark + soak
2026-10-28, M3 Max (40-core GPU), macOS 26.6.2, Xcode 27.1, Release build. Ableton,
MiniMeters and Resolume closed.

### Benchmark sweep (`--benchmark`, raw data in `docs/benchmarks/m1.6-sweep.csv`)
Method: each configuration renders **uncapped** (three frames in flight) for 1 s warm-up +
2 s measured. A saturated GPU runs at full clock, so **GPU cost per frame = 1000 / fps** is a
capacity number; paced runs let macOS lower the clock (why M1.3–M1.5 readings varied ~3×).
Source: animated test signal (no video decode), no Syphon client, no preview. Per-pass times
in the CSV overlap across frames in flight, so their sum (`work_ms`) is ~2× the real cost;
use `frame_ms`.

GPU ms per frame (budget 12 ms; ✗ = over):

| Output | Sprite | 100k | 250k | 500k | 1M | 2M | 4M |
|---|---|---|---|---|---|---|---|
| 1920×1080 | 1 px | 0.33 | 0.33 | 0.39 | 0.69 | 1.39 | 3.26 |
| 1920×1080 | 3 px | 0.30 | 0.30 | 0.45 | 1.00 | 1.98 | 3.91 |
| 1920×1080 | 8 px | 0.27 | 0.36 | 0.62 | 1.31 | 2.66 | 5.48 |
| 2560×1440 | 1 px | 0.31 | 0.37 | 0.51 | 0.86 | 1.63 | 3.14 |
| 2560×1440 | 3 px | 0.33 | 0.42 | 0.62 | 1.21 | 2.20 | 4.17 |
| 2560×1440 | 8 px | 0.34 | 0.54 | 0.96 | 1.84 | 3.57 | 7.02 |
| 3840×2160 | 1 px | 0.53 | 0.69 | 0.90 | 1.26 | 2.06 | 3.98 |
| 3840×2160 | 3 px | 0.73 | 0.82 | 1.10 | 1.74 | 3.10 | 5.84 |
| 3840×2160 | 8 px | 0.86 | 1.33 | 2.16 | 3.85 | 7.84 | 14.83 ✗ |

- 53 of 54 configurations fit; only 4M × 4K × 8 px sprites is over (14.8 ms).
- Draw (sprite fill) dominates at large sprites; simulate scales with count.
- Throughput above ~3000 fps at small configs is CPU-encode-bound, not GPU.
- **4M + 4K60 HEVC video, live:** 60.00 new video frames/s, 0 skips (GPU work ~11 ms). The
  51 fps video seen in M1.3 at 4M came from Resolume sharing the GPU, not from ParticleVJ.

### 60-minute soak
4K output, 999,750 particles, HEVC 4K60 test clip looping, window open in the background,
Syphon client connected all hour, one stats line per second (`PVJ_STATS_LOG`). The owner
loaded their own clip (1080p H.264 23.98 fps) and changed settings at ~25 min, so the last
~36 min are real use rather than a controlled run.

| Measure | Result |
|---|---|
| Duration | 60.4 min, no crash |
| Output fps | mean 60.000, range 59.84–60.19, 0 seconds below 59 |
| Dropped render frames | 0 |
| Worst frame interval | 29.1 ms (median per-second worst 18.1 ms; 1 second over 25 ms, none over 33 ms) |
| Syphon client | 212,674 frames received |
| Drift (first vs last 5 min) | fps 60.00 → 60.00; GPU 4.45 → 2.03 ms; CPU 0.63 → 0.45 ms (settings changed) |
| Memory, test-clip phase (0–24 min) | 917–925 MB, flat |
| Memory, last 15 min | mean 988 MB, trending down (−214 MB/h); no leak |

**Found in the soak and fixed:**
- About once a second, one video frame was skipped and a neighbour repeated (1,505 skips,
  1,632 repeats in 24.6 min). Cause: the frame due was chosen from the render thread's actual
  wake-up time, which jitters by a few ms. Now chosen from the frame's scheduled time.
- Every loop wrap skipped frames 0–1 (74 of 74). Cause: AVPlayerLooper's item switch reached
  the render thread late. Looping now plays one item built from the clip repeated back to back.

**Verification after the fixes** (10 min, same clip, 30 loop wraps): 60.11 new frames/s,
**0 repeats, 0 skips, 30 of 30 wraps #1199 → #0**, 60.000 fps, worst frame 22.2 ms, memory
928–937 MB.

## M1.7 3D particles + parallax
2026-10-28, M3 Max, Release build, machine quiet.

### Parallax check (still image)
A shaded sphere PNG on a transparent background, depth 0.3, waves off, captured over Syphon
at camera angle −29° and +25° (`docs/screenshots/m1.7-parallax-still.png`). Between the two
views the bright (near) centre moved **56 px** and the far rim **12 px** (at 384 px wide):
near moving more than far, i.e. real depth, not a flat tilt. Transparent areas stay empty.

### Benchmark with 3D on (`docs/benchmarks/m1.7-sweep-3d.csv`)
Same uncapped sweep as M1.6, now with the 3D defaults (angle 25°, tilt 10°, depth 0.3, waves
0.3). GPU ms per frame at 4K, flat (M1.6) → 3D (M1.7):

| Sprite | 1M | 2M | 4M |
|---|---|---|---|
| 1 px | 1.26 → 1.26 | 2.06 → 2.09 | 3.98 → 4.10 |
| 3 px | 1.74 → 1.67 | 3.10 → 3.03 | 5.84 → 5.87 |
| 8 px | 3.85 → 3.50 | 7.84 → 6.73 | 14.83 → 13.67 ✗ |

3D adds no measurable cost (perspective even shrinks far sprites). Only 4M × 8 px × 4K is over
12 ms, as before.


## M1.8 AI depth

Model: Depth Anything V2 Small, Core ML F16 (Apple), on the Neural Engine (`.cpuAndNeuralEngine`). Measured 2026-10-29 on the M3 Max, Release build, 4K output, 1M particles, 1080p30 H.264 clip (a moving pan/zoom over a still), no other apps running.

### Live run, switching Brightness ↔ AI (`docs/benchmarks/m1.8-ai-depth-live.csv`)
| | Brightness | AI |
|---|---|---|
| Render fps | 60.0 | 60.0 |
| Worst frame interval | 18.6 ms | 18.9 ms |
| Render-thread CPU | 0.15 ms | 0.29 ms (max 1.5) |
| GPU work (timed passes) | 2.7 ms | 2.9 ms |
| GPU "Depth" pass (capture + smoothing) | — | 0.06 ms |
| Depth maps per second | — | 29–30 (matches the clip) |
| Model time per map | — | 26.8 ms (first after switching: 28–29 ms) |
| Memory footprint | 956 MB | 916–960 MB |

- Toggling the mode six times in a row: no dropped frame, no change in frame interval.
- Window minimized for 60 s with AI on: Syphon 60.0 fps, 30 depth maps/s.
- Debug build ran the model at 38 ms (24 maps/s on the same clip); use Release numbers.

### Model on its own (outside the app)
| Compute units | Median per map | Load |
|---|---|---|
| Neural Engine + CPU (used) | 23.9 ms back to back, ~28 ms with gaps | 9.5 s first time (cached afterwards) |
| CPU + GPU | 16.0 ms | 0.3 s |
| All | 17.7 ms | 1.2 s |

GPU would be faster, but takes GPU time from Resolume; the Neural Engine keeps the depth model off the GPU entirely.

### Visual check
`docs/screenshots/m1.8-owl-brightness-vs-ai.png`: the same photo, camera at 50°, Depth 0.5, no waves. Brightness (left) scatters the owl into a cloud; AI (right) holds it as a solid head with the beak forward and the background behind. `m1.8-owl-depth-map.png` is the model's map for that photo (white = near).

## M3.1 Living cloud

Quick 4K sweep (`--benchmark-quick`, 3 px sprites, uncapped) with the cloud off and on at its defaults. Measured on 2026-10-29 **while the owner's own ParticleVJ was running at 4K 60 on the same GPU**, so absolute times read higher than in M1.6 to M1.8. Compare off with on: the two runs were back to back. Files: `docs/benchmarks/m3.1-quick-cloud-off.csv`, `m3.1-quick-cloud-on.csv`.

| Particles | work off (ms) | work on (ms) | sim off → on | draw off → on |
|---|---|---|---|---|
| 250k | 2.11 | 2.73 | 0.08 → 0.16 | 0.63 → 1.23 |
| 500k | 2.98 | 4.23 | 0.17 → 0.31 | 1.20 → 2.16 |
| 1M | 5.30 | 6.58 | 0.56 → 0.69 | 2.74 → 3.67 |
| 2M | 8.91 | 12.30 | 1.30 → 1.48 | 4.88 → 7.33 |

- The simulation itself adds little (+0.13 ms at 1M). The cost is in drawing: drifting particles lose some screen-space order, so blending is less cache-friendly.
- A first version used a full 3D curl field. Its depth component pushed particles toward and away from the camera, clumping them on screen, and drawing cost about 2.5× (1.5 → 3.8 ms at 1M). The shipped field is a 2D curl in the picture plane (divergence-free on screen, so no clumping) plus gentle depth noise: about 1.4×.
- With the cloud on but Turbulence 0, cost matches the cloud off.
- **1M at 4K stays within the 12 ms budget with the cloud on**, even sharing the GPU. 2M with the cloud on is at the limit.

## Optimization pass (2026-10-29, owner request)

All measured with the owner's own ParticleVJ running at 4K 60 on the same GPU, so drawing time varies ±0.5 ms between runs. Changes are judged by what they skip, or by alternating old and new builds.

- **Source copy + mipmaps skipped when the picture is unchanged** (`Renderer.sourceState`): a repeated video frame, a still image, same fit / test pattern / output size. A 30 fps clip at 60 fps output now runs them 30×/s instead of 60×. A still runs them once. Measured, alternating builds, 4K, 1M particles:
  - still image: source + mips **≈0.4 ms → 0** per frame;
  - 30 fps clip: about half the source + mips work.

  `RendererTests` checks which frames skip. The test signal still redraws every frame (it animates).
- **GPU work accounting:** total work is now the average per output frame (Σ pass time ÷ frames). It used to sum per-pass averages, which counted a pass that ran on half the frames (source, mips, AI depth captures) in full. Status bar "GPU" and the CSV's `gpu_work_ms` use the new figure.
- **Modulation Graph window:** it no longer rebuilds 30× a second. Only its cable layer, band meters, LFO scopes and parameter values follow the live stats (the same fix as the laggy sliders).
- **Tried and rejected:** discarding the transparent corners of round sprites. Alternating benchmark runs were no faster and slightly slower (1M: 1.52 / 1.73 ms without vs 1.65 / 1.97 ms with). On Apple GPUs a discard costs about as much as the blend it saves.
- **Stats log** gained per-pass columns (`source_ms … preview_ms`).
- Remaining cost is dominated by **drawing** (~3 ms at 4K / 1M / 2.5 px): fragment blending into the HDR target, which scales with particle count × sprite area. Lower Count or Size, or 1440p output, are the levers; that's by design.

## M4.6 GPU profiling pass (2026-10-31)

Release build, 4K output (3840×2160), the owner's own ParticleVJ running at the same time. Raw data in `docs/benchmarks/m4.6-*.csv`.

### Looks

- **Default:** a 1080p clip, defaults.
- **Shades:** the owner's "Shades (ref 4)" preset values: cloud, bloom, film grain / scratches / specks, ash, flicker, edges.
- **Heavy post:** depth layers with AI depth, trails 0.6, tilt-shift 12 px, image mask 0.5, bloom, cloud, background.
- **Cubes:** lit cubes, turntable.

### Uncapped (`--benchmark-quick`, test signal, GPU at full clock), 1M particles

| Look | fps | Frame ms | % of 12 ms used |
|---|---|---|---|
| Default | 485 | 2.06 | 17 % |
| Shades | 345 | 2.90 | 24 % |
| Cubes (lit) | 271 | 3.70 | 31 % |
| Heavy post | 242 | 4.14 | 35 % |

All four leave at least 65 % of the budget, against a target of 40 %. Heavy post at 2M particles: 7.2 ms of summed pass time, 12.5 ms worst frame.

Heavy post per pass at 1M (ms; the passes overlap, so they add up to more than the frame time): source 0.12, mips 0.16, simulate 0.29, draw 1.98, post prep 0.73, bloom 0.80, trails 0.78, tonemap 0.49.

### Live, capped at 60 fps (`PVJ_STATS_LOG`, 1080p clip)

All looks held 60 fps. GPU work read 5.6 / 6.2 / 6.9 / 3.1 ms (Default / Shades / Heavy / Cubes, 1M; Cubes 250k), with the Shades tonemap between 1.5 and 2.2 ms across runs of the same build. At 60 fps the GPU is mostly idle and clocks down, so every pass reads 2–3× its full-clock cost, and the readings jump by ±0.5 ms between runs. Use these to check that a look holds 60 fps; use uncapped runs to compare costs.

### Change: film and atmosphere work per frame, not per pixel

The tonemap hashed the three film scratches and computed each atmosphere layer's drift in every pixel, although they're the same for the whole frame. `FilmFrame` now computes them once on the CPU. Shades look, alternating old / new builds, 4K, tonemap ms:

| Particles | old 1 | new 1 | old 2 | new 2 |
|---|---|---|---|---|
| 250k | 0.484 | 0.461 | 0.516 | 0.457 |
| 1M | 0.513 | 0.443 | 0.510 | 0.456 |
| 2M | 0.538 | 0.441 | 0.489 | 0.448 |

About 10 % less tonemap time (≈ 0.05 ms). Same look: scratches, specks, grain and embers checked in a captured frame.

### Not changed

- **Drawing** remains the biggest cost (≈ 2 ms at 1M): fragment blending, which scales with Count × sprite area. Lower Count or Size, or 1440p output, are the levers, and the governor (M4.4) pulls them when frames drop.
- **Shared bloom / tilt-shift downsample:** would save one full HDR read only when both are on, smaller than the run-to-run noise.
- **Trails** at full resolution cost ≈ 0.8 ms; Trails → Half resolution already exists for heavier scenes.

## Person cut-out (2026-11-08)

Apple Vision person segmentation, Cut-out → Only people, 1080p 30 fps clip, 4K output, 1M particles, live (`PVJ_STATS_LOG`, `docs/benchmarks/person-cutout-q*.csv`).

| Quality | fps | Masks/s | Vision ms per mask | Person GPU pass (ms) | Dropped |
|---|---|---|---|---|---|
| Fast | 60.0 | 30.0 | 6.0 | 0.04 | 0 |
| Balanced | 60.0 | 30.0 | 20.1 | 0.06 | 0 |
| Accurate | 60.0 | 16.6 | 41.4 | 0.21 | 0 |

Fast and Balanced keep up with every frame of a 30 fps clip; Accurate updates about every other frame, and Smoothing eases between masks.

