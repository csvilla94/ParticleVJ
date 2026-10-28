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
