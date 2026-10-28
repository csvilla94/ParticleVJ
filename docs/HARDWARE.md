# Hardware

Recorded 2026-10-28 on the primary (Max) machine. Benchmarks only count on this machine.

| | |
|---|---|
| Model | MacBook Pro (Mac15,9) |
| Chip | Apple M3 Max |
| CPU cores | 16 (12 performance + 4 efficiency) |
| GPU cores | 40 |
| Metal support | Metal 4 |
| Memory | 64 GB unified |
| Display | Built-in Liquid Retina XDR, 3456 × 2234 Retina |
| macOS | 26.6.2 (build 25G83) |

Source: `sw_vers` and `system_profiler SPHardwareDataType SPDisplaysDataType`.

## Toolchain
- Xcode: **not installed** as of 2026-10-28 (only Command Line Tools at `/Library/Developer/CommandLineTools`). Full Xcode is required for `xcodebuild` and the Metal shader compiler.
- Swift 6.2.4 (Command Line Tools)
