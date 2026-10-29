import Foundation

/// Stable identifiers for every user-facing parameter. Raw values are used in
/// presets and (later) MIDI/OSC mappings, so never rename an existing one.
enum ParamID: String, CaseIterable, Codable, Sendable {
    case testHueSpeed = "test.hueSpeed"
    case testBrightness = "test.brightness"
    case testPattern = "test.pattern"
    case outputTargetFPS = "output.targetFPS"
    case videoLoop = "video.loop"
}

extension ParamID {
    /// Section a parameter is shown under, from its id prefix.
    var group: String { String(rawValue.prefix(while: { $0 != "." })) }
}

enum ParamUnit: String, Sendable {
    case none = ""
    case hertz = "Hz"
    case fps = "fps"
    case percent = "%"
}

enum ParamKind: Sendable {
    case continuous
    case toggle
    case choice([Float])
}

struct Parameter: Identifiable, Sendable {
    let id: ParamID
    let name: String
    let range: ClosedRange<Float>
    let defaultValue: Float
    let unit: ParamUnit
    let modulatable: Bool
    let kind: ParamKind

    init(_ id: ParamID, name: String, range: ClosedRange<Float>, default defaultValue: Float,
         unit: ParamUnit = .none, modulatable: Bool, kind: ParamKind = .continuous) {
        precondition(range.contains(defaultValue), "default out of range for \(id)")
        self.id = id
        self.name = name
        self.range = range
        self.defaultValue = defaultValue
        self.unit = unit
        self.modulatable = modulatable
        self.kind = kind
    }

    /// Clamps to the range and snaps toggles and choices to a legal value.
    func sanitize(_ value: Float) -> Float {
        let v = value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : defaultValue
        switch kind {
        case .continuous:
            return v
        case .toggle:
            return v >= 0.5 ? 1 : 0
        case .choice(let options):
            return options.min(by: { abs($0 - v) < abs($1 - v) }) ?? defaultValue
        }
    }
}

extension Parameter {
    /// The full parameter set. Add new parameters here only.
    static let definitions: [Parameter] = [
        Parameter(.testHueSpeed, name: "Hue speed", range: 0...2, default: 0.1,
                  unit: .hertz, modulatable: true),
        Parameter(.testBrightness, name: "Brightness", range: 0...1, default: 0.8,
                  modulatable: true),
        Parameter(.testPattern, name: "Test pattern", range: 0...1, default: 0,
                  modulatable: false, kind: .toggle),
        Parameter(.outputTargetFPS, name: "Target FPS", range: 30...60, default: 60,
                  unit: .fps, modulatable: false, kind: .choice([30, 60])),
        Parameter(.videoLoop, name: "Loop", range: 0...1, default: 1,
                  modulatable: false, kind: .toggle),
    ]
}
