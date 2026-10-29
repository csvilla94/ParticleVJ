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

