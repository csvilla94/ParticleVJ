# Benchmarks

Only numbers from the Max machine (see `HARDWARE.md`) count.

## M1.1 Skeleton + Syphon
2026-10-28, M3 Max (40-core GPU), macOS 26.6.2, Xcode 27.1, Debug build. Test signal with
pattern on, 3840×2160 bgra8Unorm output, target 60 fps, **no Syphon client attached**
(Resolume not yet tested, so the Syphon blit is not included).

| State | FPS | GPU total | Signal pass | Preview pass | CPU encode |
|---|---|---|---|---|---|
| Window visible (~1180×700 pt preview) | 59.7–60.0 | 0.34–0.58 ms | 0.27–0.44 ms | 0.09 ms | 0.20–0.23 ms |
| Window minimized | 60.0 | 0.20 ms | 0.16 ms | 0 (skipped) | 0.13 ms |

Readings are the status-bar EMA values, read from screenshots, not a logged run.
