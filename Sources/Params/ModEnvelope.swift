import Foundation

/// An ADSR envelope on a route (owner request, 2026-11-19: "add an ADSR curve and have the
/// ability to edit the curve either by adjusting the ADSR value or by manually adjusting the
/// curve"). The source opens a gate when it rises past `threshold` (a kick, a beat, an LFO's
/// upper half) and closes it when it falls back; the envelope, not the raw signal, then moves
/// the control across its range. Each segment can bend: −1 eases in slowly, +1 jumps early.
struct ModEnvelope: Codable, Hashable, Sendable {
    var attack: Float = 0.01
    var decay: Float = 0.25
    /// 0…1, the level held while the gate stays open.
    var sustain: Float = 0.4
    var release: Float = 0.6
    var attackCurve: Float = 0
    var decayCurve: Float = 0.5
    var releaseCurve: Float = 0.5
    /// The source level that opens the gate (0…1; LFOs measured low = 0, high = 1).
    var threshold: Float = 0.5

    static let attackRange: ClosedRange<Float> = 0...2
    static let decayRange: ClosedRange<Float> = 0...2
    static let releaseRange: ClosedRange<Float> = 0...4
    static let curveRange: ClosedRange<Float> = -1...1

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ModEnvelope()
        attack = try c.decodeIfPresent(Float.self, forKey: .attack) ?? d.attack
        decay = try c.decodeIfPresent(Float.self, forKey: .decay) ?? d.decay
        sustain = try c.decodeIfPresent(Float.self, forKey: .sustain) ?? d.sustain
        release = try c.decodeIfPresent(Float.self, forKey: .release) ?? d.release
        attackCurve = try c.decodeIfPresent(Float.self, forKey: .attackCurve) ?? d.attackCurve
        decayCurve = try c.decodeIfPresent(Float.self, forKey: .decayCurve) ?? d.decayCurve
        releaseCurve = try c.decodeIfPresent(Float.self, forKey: .releaseCurve) ?? d.releaseCurve
        threshold = try c.decodeIfPresent(Float.self, forKey: .threshold) ?? d.threshold
    }

    /// Everything inside its range.
    func clamped() -> ModEnvelope {
        var e = self
        func cl(_ v: Float, _ r: ClosedRange<Float>) -> Float { min(max(v, r.lowerBound), r.upperBound) }
        e.attack = cl(attack, Self.attackRange)
        e.decay = cl(decay, Self.decayRange)
        e.release = cl(release, Self.releaseRange)
        e.sustain = cl(sustain, 0...1)
        e.attackCurve = cl(attackCurve, Self.curveRange)
        e.decayCurve = cl(decayCurve, Self.curveRange)
        e.releaseCurve = cl(releaseCurve, Self.curveRange)
        e.threshold = cl(threshold, 0.01...0.99)
        return e
    }

    /// Progress 0…1 through a segment → 0…1 of the way, bent by `curve` (0 = straight;
    /// positive rises early, negative late).
    static func bend(_ p: Float, _ curve: Float) -> Float {
        let p = min(max(p, 0), 1)
        let k = curve * 6
        guard abs(k) > 0.01 else { return p }
        return (1 - exp(-k * p)) / (1 - exp(-k))
    }

    /// The envelope's shape for drawing: level at `t` seconds after the gate opened, with the
    /// gate held `hold` seconds (a level, for the editor's preview).
    func level(at t: Float, hold: Float) -> Float {
        if t < attack { return Self.bend(t / max(attack, 1e-4), attackCurve) }
        if t < attack + decay { return 1 + (sustain - 1) * Self.bend((t - attack) / max(decay, 1e-4), decayCurve) }
        let off = max(attack + decay, hold)
        if t < off { return sustain }
        if t < off + release { return sustain * (1 - Self.bend((t - off) / max(release, 1e-4), releaseCurve)) }
        return 0
    }
}

/// One route's envelope while running (render thread).
struct EnvelopeState {
    enum Stage { case idle, attack, decay, sustain, release }
    var stage = Stage.idle
    var level: Float = 0
    /// Where the stage started from (a retrigger mid-release attacks from there).
    var from: Float = 0
    var time: Float = 0
    var gate = false

    /// Advances by `dt` with the source at `x` (0…1) and returns the level 0…1.
    mutating func step(_ e: ModEnvelope, x: Float, dt: Float) -> Float {
        // A little hysteresis so a level hovering at the threshold doesn't chatter.
        let open = gate ? x > e.threshold * 0.85 : x > e.threshold
        if open && !gate { start(.attack) }
        if !open && gate && stage != .idle { start(.release) }
        gate = open
        time += dt
        while true {
            switch stage {
            case .idle:
                level = 0
            case .attack:
                if time >= e.attack { time -= e.attack; stage = .decay; continue }
                level = from + (1 - from) * ModEnvelope.bend(time / max(e.attack, 1e-4), e.attackCurve)
            case .decay:
                if time >= e.decay { time -= e.decay; stage = .sustain; continue }
                level = 1 + (e.sustain - 1) * ModEnvelope.bend(time / max(e.decay, 1e-4), e.decayCurve)
            case .sustain:
                level = e.sustain
            case .release:
                if time >= e.release { stage = .idle; level = 0 } else {
                    level = from * (1 - ModEnvelope.bend(time / max(e.release, 1e-4), e.releaseCurve))
                }
            }
            return level
        }
    }

    private mutating func start(_ s: Stage) {
        stage = s
        from = level
        time = 0
    }
}
