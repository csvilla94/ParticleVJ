import Combine
import Foundation

/// What a route reads each frame: the audio bands and the LFOs.
struct ModInputs: Sendable {
    var bands = AudioBands()
    /// LFO 1…4, −1…1.
    var lfos = SIMD4<Float>(repeating: 0)
    /// The tempo's beat pulse, 0…1.
    var beat: Float = 0
}

/// What drives a route (M2.3): a band's level or its hits, or (owner request) one of the four
/// LFOs. Raw values are stored in presets, so never rename one.
enum ModSource: String, CaseIterable, Codable, Sendable {
    case lowLevel, midLevel, highLevel, lowHit, midHit, highHit
    case lfo1, lfo2, lfo3, lfo4
    /// A pulse on every beat of the detected (or tapped) tempo.
    case beat

    static let audioSources: [ModSource] = [.lowLevel, .midLevel, .highLevel, .lowHit, .midHit, .highHit, .beat]
    static let lfoSources: [ModSource] = [.lfo1, .lfo2, .lfo3, .lfo4]

    /// The band for audio sources; nil for LFOs.
    var band: AudioBand? {
        switch self {
        case .lowLevel, .lowHit: return .low
        case .midLevel, .midHit: return .mid
        case .highLevel, .highHit: return .high
        case .lfo1, .lfo2, .lfo3, .lfo4, .beat: return nil
        }
    }

    /// LFO 0…3, or nil.
    var lfoIndex: Int? { Self.lfoSources.firstIndex(of: self) }

    var isHit: Bool { self == .lowHit || self == .midHit || self == .highHit }

    /// LFOs swing both ways around the slider's value (−1…1, like Ableton's LFO); audio only
    /// pushes one way (0…1).
    var isBipolar: Bool { lfoIndex != nil }

    var label: String {
        if let i = lfoIndex { return "LFO \(i + 1)" }
        if self == .beat { return "Beat" }
        return band!.name + (isHit ? " hits" : " level")
    }

    /// 0…1 for audio, −1…1 for LFOs.
    func value(_ inputs: ModInputs) -> Float {
        if let i = lfoIndex { return min(max(inputs.lfos[i], -1), 1) }
        if self == .beat { return min(max(inputs.beat, 0), 1) }
        let b = band!.rawValue
        let v = isHit ? inputs.bands.transient[b] : inputs.bands.level[b]
        return min(max(v, 0), 1)
    }
}

/// How a source's 0…1 is shaped before depth is applied.
enum ModCurve: String, CaseIterable, Codable, Sendable {
    case linear, exponential, logarithmic, sCurve

    var label: String {
        switch self {
        case .linear: return "Lin"
        case .exponential: return "Exp"
        case .logarithmic: return "Log"
        case .sCurve: return "S"
        }
    }

    /// 0…1 → 0…1. Exp stays low until the source is high (only big hits move it); Log rises
    /// early (small signals already move it); S eases both ends.
    func apply(_ x: Float) -> Float {
        let k: Float = 4
        switch self {
        case .linear: return x
        case .exponential: return (exp(k * x) - 1) / (exp(k) - 1)
        case .logarithmic: return log(1 + (exp(k) - 1) * x) / k
        case .sCurve: return x * x * (3 - 2 * x)
        }
    }
}

/// One modulation route: `source` moves `target` by up to `depth` × the parameter's full
/// range (Fixed) or × its current value (Relative, "× Value"); negative pushes it down.
/// Shaped by `curve` and eased over `smoothing` seconds.
struct ModRoute: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var source: ModSource
    var target: ParamID
    var depth: Float = 0.25
    var curve: ModCurve = .linear
    var smoothing: Float = 0.05
    var enabled = true
    /// × Value (owner request, 2026-11-12): the reach scales with where the slider sits, so
    /// raising the slider widens the range in proportion. Off (Fixed) for routes saved before.
    var relative = false

    init(id: UUID = UUID(), source: ModSource, target: ParamID, depth: Float = 0.25, curve: ModCurve = .linear,
         smoothing: Float = 0.05, enabled: Bool = true, relative: Bool = false) {
        self.id = id
        self.source = source
        self.target = target
        self.depth = depth
        self.curve = curve
        self.smoothing = smoothing
        self.enabled = enabled
        self.relative = relative
    }

    /// Routes and presets saved before `relative` existed still load (as Fixed).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        source = try c.decode(ModSource.self, forKey: .source)
        target = try c.decode(ParamID.self, forKey: .target)
        depth = try c.decodeIfPresent(Float.self, forKey: .depth) ?? 0.25
        curve = try c.decodeIfPresent(ModCurve.self, forKey: .curve) ?? .linear
        smoothing = try c.decodeIfPresent(Float.self, forKey: .smoothing) ?? 0.05
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        relative = try c.decodeIfPresent(Bool.self, forKey: .relative) ?? false
    }

    /// The most this route moves the target from `base`, in the target's units.
    func amount(base: Float, span: Float) -> Float {
        depth * (relative ? abs(base) : span)
    }

    /// Everywhere this route can take the target from `base` (clamped to its range): one way
    /// for audio sources, both ways around `base` for LFOs.
    func reach(base: Float, param: Parameter) -> ClosedRange<Float> {
        let r = param.range
        let a = amount(base: base, span: r.upperBound - r.lowerBound)
        let lo = source.isBipolar ? base - abs(a) : min(base, base + a)
        let hi = source.isBipolar ? base + abs(a) : max(base, base + a)
        return min(max(lo, r.lowerBound), r.upperBound)...min(max(hi, r.lowerBound), r.upperBound)
    }

    static let depthRange: ClosedRange<Float> = -1...1

    /// A new route's starting depth: audio pushes +25 %; an LFO swings ±5 % (it never stops).
    static func defaultDepth(for source: ModSource) -> Float { source.isBipolar ? 0.05 : 0.25 }
    static let smoothingRange: ClosedRange<Float> = 0...2
}

/// The routes, edited on the main thread and handed to the render thread as an immutable
/// array (with a version, so the render thread only rebuilds its state on a change).
/// Remembered between launches.
@MainActor
final class ModMatrix: ObservableObject {
    static let defaultsKey = "modulation.routes"

    @Published private(set) var routes: [ModRoute] = []
    nonisolated let box = TryLockBox<(version: Int, routes: [ModRoute])>((0, []))
    private var version = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([ModRoute].self, from: data) {
            // Drop routes whose target was removed or is no longer modulatable.
            set(saved.filter { ParamID.allCases.contains($0.target) && ParameterRegistry.definition($0.target).modulatable })
        }
    }

    func add(_ route: ModRoute) { set(routes + [route]) }
    func remove(_ id: UUID) { set(routes.filter { $0.id != id }) }
    func removeAll() { set([]) }
    func replace(with routes: [ModRoute]) { set(routes) }

    func update(_ id: UUID, _ change: (inout ModRoute) -> Void) {
        guard let i = routes.firstIndex(where: { $0.id == id }) else { return }
        var next = routes
        change(&next[i])
        next[i].depth = min(max(next[i].depth, ModRoute.depthRange.lowerBound), ModRoute.depthRange.upperBound)
        next[i].smoothing = min(max(next[i].smoothing, 0), ModRoute.smoothingRange.upperBound)
        set(next)
    }

    func routes(targeting id: ParamID) -> [ModRoute] { routes.filter { $0.target == id } }

    private func set(_ new: [ModRoute]) {
        guard new != routes else { return }
        routes = new
        version += 1
        box.set((version, new))
        if let data = try? JSONEncoder().encode(new) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// Render thread: evaluates the routes once per frame into the parameter snapshot. Routes are
/// summed per target and the result clamped to the parameter's range. Per-route smoothing
/// state survives edits to other routes.
final class Modulator {
    private var version = -1
    private var routes: [ModRoute] = []
    private var targetIndex: [Int] = []
    private var span: [Float] = []
    private var smoothed: [Float] = []
    /// Offset per parameter index this frame, in the parameter's units (empty: no routes).
    private(set) var offsets: [Float] = []

    /// Picks up a new route list if one was published (non-blocking).
    func refresh(from box: TryLockBox<(version: Int, routes: [ModRoute])>) {
        guard let latest = box.tryGet(), latest.version != version else { return }
        version = latest.version
        setRoutes(latest.routes)
    }

    func setRoutes(_ new: [ModRoute]) {
        var previous: [UUID: Float] = [:]
        for (route, value) in zip(routes, smoothed) { previous[route.id] = value }
        routes = new
        targetIndex = new.map { ParameterRegistry.index(of: $0.target) }
        span = new.map {
            let r = ParameterRegistry.definition($0.target).range
            return r.upperBound - r.lowerBound
        }
        smoothed = new.map { previous[$0.id] ?? 0 }
        offsets = new.isEmpty ? [] : [Float](repeating: 0, count: ParameterRegistry.definitions.count)
    }

    /// Audio-only convenience (tests).
    func apply(to base: ParamSnapshot, bands: AudioBands, dt: Float) -> ParamSnapshot {
        apply(to: base, inputs: ModInputs(bands: bands), dt: dt)
    }

    /// The snapshot with this frame's modulation added (or `base` itself with no routes).
    func apply(to base: ParamSnapshot, inputs: ModInputs, dt: Float) -> ParamSnapshot {
        guard !routes.isEmpty else { return base }
        for i in offsets.indices { offsets[i] = 0 }
        for (i, route) in routes.enumerated() {
            // Curves shape the magnitude; a bipolar (LFO) source keeps its sign.
            let x = route.source.value(inputs)
            let shaped = route.curve.apply(abs(x)) * (x < 0 ? -1 : 1)
            let reach = route.relative ? abs(base.value(at: targetIndex[i])) : span[i]
            let target = route.enabled ? shaped * route.depth * reach : 0
            let tau = route.smoothing
            smoothed[i] += (target - smoothed[i]) * (tau > 0.001 ? 1 - exp(-dt / tau) : 1)
            offsets[targetIndex[i]] += smoothed[i]
        }
        return base.adding(offsets)
    }
}
