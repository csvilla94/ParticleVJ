import Combine
import Foundation

/// How the randomizer (M4.2) picks one parameter: only within ranges that look good, never
/// the whole slider.
enum RandomRule: Sendable {
    /// Any value in the range (log-spaced for log-scale parameters).
    case range(ClosedRange<Float>)
    /// One of these values.
    case choice([Float])
    /// Any of the parameter's own menu choices.
    case anyChoice
    /// An effect's amount: on (a value in the range) with this probability, else off (the
    /// parameter's default). Randomizing just that box always turns it on.
    case chance(Float, ClosedRange<Float>)
    /// A switch: on with this probability (always on when randomizing just its box).
    case toggle(Float)
}

enum Randomizer {
    /// The parameters that get randomized and how. Everything else (rig settings, Count, audio,
    /// tempo, LFOs, depth source and layers, morph settings, Opacity, Blackout) is left alone.
    static let rules: [ParamID: RandomRule] = [
        // Particles and image
        .particleSize: .range(1.5...5),
        .particleShape: .choice([Float(SpriteShapeRound.rawValue), Float(SpriteShapeSquare.rawValue)]),
        .particleExposure: .range(0.8...1.6),
        .particleFill: .range(0.3...1),
        .particleBrightness: .range(-0.1...0.15),
        .particleContrast: .range(0.9...1.6),
        .particleSaturation: .range(0.4...1.5),
        .particleThreshold: .range(0...0.3),
        .particleSoftness: .range(0.05...0.3),
        .particleEdge: .chance(0.3, 0.1...0.6),
        .particleEdgeStrength: .range(3...8),
        .particleEdgeColor: .anyChoice,
        .particleFidelity: .range(0.4...1),
        .particleDisplacement: .range(0...0.35),
        // Living cloud
        .cloudEnabled: .toggle(0.5),
        .cloudLife: .range(1.5...6),
        .cloudVariance: .range(0.3...0.8),
        .cloudFade: .range(0.1...0.35),
        .cloudTurbulence: .range(0.005...0.05),
        .cloudTurbulenceSize: .range(0.04...0.4),
        .cloudTurbulenceSpeed: .range(0.05...0.5),
        // Depth and camera
        .depthAmount: .range(0.1...0.6),
        .depthNoise: .range(0...0.5),
        .depthNoiseScale: .range(1...8),
        .depthNoiseSpeed: .range(0.1...0.8),
        .cameraYaw: .range(-35...35),
        .cameraPitch: .range(-20...20),
        .cameraRoll: .chance(0.4, -10...10),
        .cameraDistance: .range(0.95...1.25),
        .cameraFOV: .range(30...60),
        .cameraLFODepth: .range(0...4),
        .cameraLFORate: .range(0.02...0.1),
        // Color
        .colorPalette: .anyChoice,
        .colorMapping: .choice([Float(PaletteMappingLuminance.rawValue), Float(PaletteMappingHeight.rawValue),
                                Float(PaletteMappingSpeed.rawValue)]),
        .colorPreservation: .range(0...0.8),
        // Effects
        .flickerEnabled: .toggle(0.25),
        .flickerStyle: .anyChoice,
        .flickerAmount: .range(0.2...0.6),
        .flickerSpeed: .range(0.5...1.5),
        .flickerShadows: .range(0.2...0.7),
        .flickerWarmth: .range(0...0.4),
        .trailsAmount: .chance(0.35, 0.3...0.8),
        .trailsDecay: .range(0.92...0.97),
        .trailsBlur: .range(0...2),
        .trailsMode: .anyChoice,
        .tiltBlur: .chance(0.25, 6...24),
        .tiltPosition: .range(0.35...0.65),
        .tiltWidth: .range(0.15...0.4),
        .maskAmount: .chance(0.2, 0.2...0.5),
        .maskScale: .range(1...4),
        .maskSpeed: .range(0.1...0.5),
        .backgroundBrightness: .chance(0.2, 0.1...0.4),
        .backgroundHue: .range(0...360),
        .backgroundSaturation: .range(0.5...1),
        .bloomAmount: .chance(0.5, 0.2...0.8),
        .bloomThreshold: .range(0.4...0.8),
        .bloomRadius: .range(1...3),
        .filmGrain: .chance(0.5, 0.1...0.4),
        .filmGrainSize: .range(1...2),
        .filmScratches: .chance(0.2, 0.1...0.4),
        .filmSpecks: .chance(0.2, 0.1...0.5),
        .atmosAmount: .chance(0.25, 0.2...0.5),
        .atmosStyle: .anyChoice,
        .atmosSpeed: .range(0.5...1.5),
        .atmosSize: .range(1...2),
        .lightEnabled: .toggle(0.2),
        .lightIntensity: .range(1...2.5),
        .lightAmbient: .range(0.05...0.3),
        .lightAngle: .range(20...45),
        .lightSoftness: .range(0.4...0.8),
        .lightX: .range(-1...1),
        .lightY: .range(0...1.2),
        .lightZ: .range(1...2),
    ]

    /// New values for `ids` (nil: the whole look). `forceOn`: effects and switches come on
    /// (randomizing one box should show that box's effect).
    static func values<G: RandomNumberGenerator>(for ids: [ParamID]? = nil, forceOn: Bool = false,
                                                 using rng: inout G) -> [ParamID: Float] {
        var out: [ParamID: Float] = [:]
        for id in ids ?? ParamID.allCases {
            guard let rule = rules[id] else { continue }
            let p = ParameterRegistry.definition(id)
            func pick(_ r: ClosedRange<Float>) -> Float {
                if p.logScale, r.lowerBound > 0 { return exp(Float.random(in: log(r.lowerBound)...log(r.upperBound), using: &rng)) }
                return Float.random(in: r, using: &rng)
            }
            let value: Float
            switch rule {
            case .range(let r): value = pick(r)
            case .choice(let options): value = options.randomElement(using: &rng) ?? p.defaultValue
            case .anyChoice:
                if case .choice(let choices) = p.kind { value = choices.randomElement(using: &rng)?.value ?? p.defaultValue }
                else { value = p.defaultValue }
            case .chance(let probability, let r):
                value = forceOn || Float.random(in: 0..<1, using: &rng) < probability ? pick(r) : p.defaultValue
            case .toggle(let probability):
                value = forceOn || Float.random(in: 0..<1, using: &rng) < probability ? 1 : 0
            }
            out[id] = p.sanitize(value)
        }
        return out
    }

    static func hasRules(_ ids: [ParamID]) -> Bool { ids.contains { rules[$0] != nil } }
}

/// Randomize buttons and their undo history (main thread).
@MainActor
final class LookRandomizer: ObservableObject {
    static let historyLimit = 30
    @Published private(set) var canUndo = false
    private var history: [[ParamID: Float]] = []
    private let registry: ParameterRegistry

    init(registry: ParameterRegistry) { self.registry = registry }

    /// A new look (or new values for one box's parameters). Glides there if Morph time is set.
    func randomize(_ ids: [ParamID]? = nil) {
        var rng = SystemRandomNumberGenerator()
        let next = Randomizer.values(for: ids, forceOn: ids != nil, using: &rng)
        guard !next.isEmpty else { return }
        history.append(Dictionary(uniqueKeysWithValues: next.keys.map { ($0, registry.value($0)) }))
        if history.count > Self.historyLimit { history.removeFirst() }
        canUndo = true
        registry.glide(to: next)
    }

    /// Back to the values before the last randomize (at once).
    func undo() {
        guard let previous = history.popLast() else { return }
        registry.set(previous)
        canUndo = !history.isEmpty
    }
}

extension ParameterRegistry {
    /// Sets values, gliding there over the Morph settings (instant when Morph time is 0).
    func glide(to values: [ParamID: Float]) {
        let beats = value(.morphSync) >= 0.5 ? value(.morphDivision) : 0
        set(values, morphSeconds: value(.morphTime), morphBeats: beats)
    }
}
