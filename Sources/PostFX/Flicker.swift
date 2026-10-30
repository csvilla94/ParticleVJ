import Foundation

/// Values of `flicker.style`.
enum FlickerStyle: Float, CaseIterable {
    /// An irregular warm wobble with sudden gutters, as if the flame almost goes out.
    case candle = 0
    /// Mostly on, then it stutters, buzzes, and cuts to black before sputtering back.
    case bulb = 1
    /// Dark, with sudden double-flash strikes that fade.
    case lightning = 2

    var label: String {
        switch self {
        case .candle: return "Candle"
        case .bulb: return "Failing bulb"
        case .lightning: return "Lightning"
        }
    }
}

/// The light this frame (owner request, 2026-10-30: horror flicker).
struct FlickerOutput: Equatable {
    /// Multiplies the image: 1 = steady, < 1 dim, > 1 a flash.
    var level: Float = 1
    /// Where the light comes from (output UV); shadows close in around it.
    var center = SIMD2<Float>(0.5, 0.5)
}

/// Makes the flicker on the render thread: a few events and smooth noise per style, from its
/// own seeded random numbers (no allocation). Speed scales time.
struct FlickerGenerator {
    private var time: Double = 0
    private var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
    /// Seconds until the next event (gutter, stutter, blackout, strike).
    private var untilEvent: Float = 1
    /// Seconds left in the current event.
    private var eventLeft: Float = 0
    private var eventKind = 0
    /// Bulb stutter: the current on/off level and how long it holds.
    private var stutterLevel: Float = 1
    private var stutterHold: Float = 0
    /// Lightning: the flash brightness (decays) and up to two follow-up flashes.
    private var flash: Float = 0
    private var followUps = SIMD2<Float>(-1, -1)
    private(set) var output = FlickerOutput()

    private mutating func random() -> Float {
        rng ^= rng << 13
        rng ^= rng >> 7
        rng ^= rng << 17
        return Float(rng >> 40) / Float(1 << 24)
    }

    private mutating func between(_ a: Float, _ b: Float) -> Float { a + (b - a) * random() }

    /// Smooth random −1…1 (the LFOs' Wander), offset so different uses don't move together.
    private func wander(_ rate: Double, offset: Double) -> Float {
        CameraLFO.wave(.wander, time * rate + offset)
    }

    mutating func advance(dt: Float, style: FlickerStyle, speed: Float, amount: Float) -> FlickerOutput {
        let step = dt * max(speed, 0.01)
        time += Double(step)
        var raw: Float = 1   // the light before Amount: 1 = steady

        switch style {
        case .candle:
            raw = 0.78 + 0.22 * (0.55 * wander(4, offset: 0) + 0.3 * wander(11, offset: 37) + 0.15 * wander(23, offset: 91))
            untilEvent -= step
            if untilEvent <= 0, eventLeft <= 0 {
                eventLeft = between(0.15, 0.6)   // the flame gutters
                untilEvent = between(2, 7)
            }
            if eventLeft > 0 {
                eventLeft -= step
                raw *= 0.3 + 0.7 * (1 - sin(.pi * max(eventLeft, 0) / 0.6))
            }

        case .bulb:
            untilEvent -= step
            if untilEvent <= 0, eventLeft <= 0 {
                eventKind = random() < 0.6 ? 0 : 1   // 0 = stutter, 1 = blackout
                eventLeft = eventKind == 0 ? between(0.3, 1.1) : between(0.5, 1.8)
                untilEvent = between(1.5, 6)
                stutterHold = 0
            }
            if eventLeft > 0 {
                eventLeft -= step
                if eventKind == 1, eventLeft > 0.25 {
                    raw = 0.02   // dead, then the tail sputters back
                } else {
                    stutterHold -= step
                    if stutterHold <= 0 {
                        let r = random()
                        stutterLevel = r < 0.45 ? 1 : r < 0.75 ? 0.08 : between(0.3, 0.7)
                        stutterHold = between(0.03, 0.11)
                    }
                    raw = stutterLevel
                }
            } else {
                raw = 0.96 + 0.04 * wander(30, offset: 13)   // the steady hum
            }

        case .lightning:
            untilEvent -= step
            if untilEvent <= 0 {
                flash = between(1.6, 2.4)
                followUps = SIMD2(between(0.08, 0.2), random() < 0.5 ? between(0.3, 0.5) : -1)
                untilEvent = between(3, 9)
            }
            for i in 0..<2 where followUps[i] > 0 {
                followUps[i] -= step
                if followUps[i] <= 0 { flash = max(flash, between(1.2, 2.6)) }
            }
            flash *= exp(-step / 0.09)
            raw = 0.22 + 0.06 * wander(0.7, offset: 5) + flash
        }

        // Amount blends from steady light (0) to the full effect (1).
        output.level = max(0, 1 + (raw - 1) * min(max(amount, 0), 1))
        // The light swings slowly, so the shadows drift.
        output.center = SIMD2(0.5 + 0.2 * wander(0.13, offset: 211), 0.45 + 0.15 * wander(0.11, offset: 307))
        return output
    }
}
