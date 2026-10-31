import Foundation

/// A request to glide from the current look to newly loaded values (M4.1).
struct MorphSpec: Sendable, Equatable {
    /// Increments per request; the render thread starts a morph when it changes.
    let id: UInt64
    let seconds: Float
    /// When > 0 and a tempo is known, the morph lasts this many beats instead.
    let beats: Float

    /// The length in seconds at this tempo (0 = instant).
    func duration(bpm: Double) -> Double {
        beats > 0 && bpm > 0 ? Double(beats) * 60 / bpm : Double(seconds)
    }
}

/// Blending two parameter sets for preset morphs.
enum Morph {
    /// Eased progress 0…1 → 0…1 (starts and ends gently).
    static func ease(_ t: Double) -> Float {
        let x = Float(min(max(t, 0), 1))
        return x * x * (3 - 2 * x)
    }

    /// Switched halfway instead of blended: menus, toggles, and Count (each new count re-seeds
    /// the particles, so it mustn't change every frame).
    static func isDiscrete(_ p: Parameter) -> Bool {
        if case .continuous = p.kind { return p.id == .particleCount }
        return true
    }

    /// `from` → `to` at progress `t` (0…1). Rig settings and the morph settings themselves
    /// aren't part of a look and follow `to`.
    static func blend(from: ParamSnapshot, to: ParamSnapshot, t: Float) -> ParamSnapshot {
        to.mapping { i, b in
            let p = ParameterRegistry.definitions[i]
            let a = from.value(at: i)
            guard a != b, Preset.isIncluded(p.id) else { return b }
            if isDiscrete(p) { return t < 0.5 ? a : b }
            if p.logScale, a > 0, b > 0 { return exp(log(a) + (log(b) - log(a)) * t) }
            if p.unit == .degrees, p.range.lowerBound == 0, p.range.upperBound == 360 {
                // Hue: the short way round the circle.
                var d = (b - a).truncatingRemainder(dividingBy: 360)
                if d > 180 { d -= 360 } else if d < -180 { d += 360 }
                let v = (a + d * t).truncatingRemainder(dividingBy: 360)
                return v < 0 ? v + 360 : v
            }
            return a + (b - a) * t
        }
    }
}
