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

