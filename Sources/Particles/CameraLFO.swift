import Foundation

/// Values of `camera.lfoShape`.
enum LFOShape: Float, CaseIterable {
    case sine = 0
    case triangle = 1
    /// Smoothed random (like Ableton's S&H with Smooth turned up): drifts, never repeats.
    case wander = 2
    case saw = 3
    case square = 4

    /// The camera orbit only offers the smooth shapes (saw and square would jump the camera).
    static let orbitShapes: [LFOShape] = [.sine, .triangle, .wander]

    var label: String {
        switch self {
        case .sine: return "Sine"
        case .triangle: return "Triangle"
        case .wander: return "Wander"
        case .saw: return "Saw"
        case .square: return "Square"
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
    /// `syncedPhase`: cycles from the beat clock when the orbit is synced (replaces Rate).
    mutating func advance(dt: Float, rate: Float, depth: Float, shape: LFOShape,
                          phaseOffsetDegrees: Float, syncedPhase: Double? = nil) -> SIMD2<Float> {
        if let syncedPhase {
            phase = syncedPhase
        } else {
            phase = (phase + Double(rate * dt)).truncatingRemainder(dividingBy: 1_000_000)
        }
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
        case .saw:
            // Ramps −1 → 1, then drops.
            let t = cycles - floor(cycles)
            return Float(2 * t - 1)
        case .square:
            let t = cycles - floor(cycles)
            return t < 0.5 ? 1 : -1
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

/// The four general LFOs (modulation sources, owner request 2026-10-29), Ableton-style:
/// Rate and Shape each, output −1…1. Phases accumulate on the render thread, so changing a
/// rate never jumps.
struct LFOBank {
    static let count = 4
    private var phases = [Double](repeating: 0, count: LFOBank.count)
    private(set) var values = SIMD4<Float>(repeating: 0)
    /// Where each LFO is in its cycle, 0…1 (for the scopes).
    private(set) var cyclePositions = SIMD4<Float>(repeating: 0)

    /// `beatPosition`: the tempo tracker's beat clock; synced LFOs lock to it (nil: no tempo).
    mutating func advance(dt: Float, snapshot: ParamSnapshot, beatPosition: Double? = nil) {
        for i in 0..<Self.count {
            if snapshot.bool(Self.syncID(i)), let beats = beatPosition {
                phases[i] = beats / Double(max(snapshot[Self.divisionID(i)], 0.25))
            } else {
                phases[i] = (phases[i] + Double(snapshot[Self.rateID(i)] * dt)).truncatingRemainder(dividingBy: 1_000_000)
            }
            let shape = LFOShape(rawValue: snapshot[Self.shapeID(i)]) ?? .sine
            values[i] = CameraLFO.wave(shape, phases[i])
            cyclePositions[i] = Float(phases[i] - floor(phases[i]))
        }
    }

    static func rateID(_ i: Int) -> ParamID {
        switch i {
        case 0: return .lfo1Rate
        case 1: return .lfo2Rate
        case 2: return .lfo3Rate
        default: return .lfo4Rate
        }
    }

    static func syncID(_ i: Int) -> ParamID {
        switch i {
        case 0: return .lfo1Sync
        case 1: return .lfo2Sync
        case 2: return .lfo3Sync
        default: return .lfo4Sync
        }
    }

    static func divisionID(_ i: Int) -> ParamID {
        switch i {
        case 0: return .lfo1Division
        case 1: return .lfo2Division
        case 2: return .lfo3Division
        default: return .lfo4Division
        }
    }

    static func shapeID(_ i: Int) -> ParamID {
        switch i {
        case 0: return .lfo1Shape
        case 1: return .lfo2Shape
        case 2: return .lfo3Shape
        default: return .lfo4Shape
        }
    }
}
