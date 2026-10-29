import Foundation

/// Values of `camera.lfoShape`.
enum LFOShape: Float, CaseIterable {
    case sine = 0
    case triangle = 1
    /// Smoothed random (like Ableton's S&H with Smooth turned up): drifts, never repeats.
    case wander = 2

    var label: String {
        switch self {
        case .sine: return "Sine"
        case .triangle: return "Triangle"
        case .wander: return "Wander"
        }
    }
}

/// A slow orbit added to the camera's Angle (yaw) and Tilt (pitch), modeled on Ableton's LFO
/// device: Rate, Depth, Shape, and Phase between the two outputs (90° traces a circle, 0° a
/// diagonal line, in between an ellipse). The phase accumulates, so changing Rate never jumps.
/// Render thread only.
struct CameraLFO {
    private(set) var phase: Double = 0

    /// Advances by `dt` seconds and returns the (yaw, pitch) offset in degrees.
    mutating func advance(dt: Float, rate: Float, depth: Float, shape: LFOShape,
                          phaseOffsetDegrees: Float) -> SIMD2<Float> {
        phase = (phase + Double(rate * dt)).truncatingRemainder(dividingBy: 1_000_000)
        let offset = Double(phaseOffsetDegrees) / 360
        return SIMD2(Self.wave(shape, phase), Self.wave(shape, phase + offset)) * depth
    }

    /// −1…1 at `cycles` (one cycle per period). Yaw uses sin, so at 90° the pair is (sin, cos).
    static func wave(_ shape: LFOShape, _ cycles: Double) -> Float {
        switch shape {
        case .sine:
            return Float(sin(2 * .pi * cycles))
        case .triangle:
            // Same zero crossings as the sine: 0 → 1 → 0 → −1 → 0.
            let t = cycles - floor(cycles)
            return Float(t < 0.25 ? 4 * t : t < 0.75 ? 2 - 4 * t : 4 * t - 4)
        case .wander:
            // A new random target each cycle, cosine-eased between them.
            let i = floor(cycles)
            let f = cycles - i
            let ease = (1 - cos(.pi * f)) / 2
            return Float(random(i) * (1 - ease) + random(i + 1) * ease)
        }
    }

    /// Deterministic −1…1 per integer.
    private static func random(_ n: Double) -> Double {
        var x = UInt64(bitPattern: Int64(n)) &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 31
        x &*= 0xBF58_476D_1CE4_E5B9
        x ^= x >> 29
        return Double(x >> 11) / Double(1 << 52) - 1
    }
}
