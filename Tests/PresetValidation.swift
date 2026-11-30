import XCTest
@testable import ParticleVJ

/// PVJ_VALIDATE_PRESET=<preset.json> PVJ_VALIDATE_OUT=<report.txt>: checks a preset file the
/// way the app reads it (ids, ranges, choices, route fields) and loads it through PresetStore
/// over non-default rig settings to show what an import keeps and what it resets.
@MainActor
final class PresetValidation: XCTestCase {
    func testValidate() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["PVJ_VALIDATE_PRESET"], let out = env["PVJ_VALIDATE_OUT"] else { throw XCTSkip("validation only") }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let preset = try decoder.decode(Preset.self, from: data)   // same decoder as PresetStore.read
        var problems: [String] = []
        var notes: [String] = []

        for (key, value) in preset.parameters.sorted(by: { $0.key < $1.key }) {
            guard let id = ParamID(rawValue: key) else { problems.append("unknown id \(key)"); continue }
            let p = ParameterRegistry.definition(id)
            if !Preset.isIncluded(id) { problems.append("\(key): not part of presets (ignored on load)") }
            if !p.range.contains(value) { problems.append("\(key) = \(value) outside \(p.range)") }
            switch p.kind {
            case .toggle where value != 0 && value != 1: problems.append("\(key) = \(value): toggle must be 0 or 1")
            case .integer where value != value.rounded(): problems.append("\(key) = \(value): must be whole")
            case .choice(let cs) where !cs.contains(where: { $0.value == value }):
                problems.append("\(key) = \(value): not one of \(cs.map(\.value))")
            default: break
            }
            if p.sanitize(value) != value { problems.append("\(key) = \(value) is changed to \(p.sanitize(value)) on load") }
        }
        let base = ParamSnapshot.defaults(overriding: preset.resolvedValues)
        for (i, r) in preset.routes.enumerated() {
            let p = ParameterRegistry.definition(r.target)
            let tag = "route \(i + 1) \(r.source.rawValue)→\(r.target.rawValue)"
            if !p.modulatable { problems.append("\(tag): target can't be modulated (dropped on load)") }
            if let top = r.top, !(0...1).contains(top) { problems.append("\(tag): top \(top) outside 0…1") }
            if r.top == nil { notes.append("\(tag): no top, old-style depth \(r.depth)") }
            if !ModRoute.intensityRange.contains(r.intensity) { problems.append("\(tag): intensity \(r.intensity) outside 1…8") }
            if !(0...ModRoute.smoothingRange.upperBound).contains(r.smoothing) { problems.append("\(tag): smoothing \(r.smoothing) outside 0…2") }
            if let e = r.envelope, e.clamped() != e { problems.append("\(tag): envelope values outside their ranges") }
            if r.envelope != nil, r.curve != .linear { notes.append("\(tag): curve \(r.curve.rawValue) is ignored while an envelope is on") }
            let from = base.value(at: ParameterRegistry.index(of: r.target))
            let to = r.toValue(base: from, param: p)
            notes.append(String(format: "%@: From %.4g → To %.4g %@%@", tag, from, to, p.unit.rawValue,
                                r.envelope != nil ? " (ADSR)" : " (\(r.curve.rawValue), smoothing \(r.smoothing) s)"))
        }
        let omitted = Preset.includedIDs.filter { preset.parameters[$0.rawValue] == nil }
        let groups = Dictionary(grouping: omitted, by: \.group).mapValues(\.count).sorted { $0.key < $1.key }
        notes.append("omitted ids load at their defaults: " + groups.map { "\($0.key) \($0.value)" }.joined(separator: ", "))

        // Load it for real over non-default rig settings.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try data.write(to: dir.appendingPathComponent(preset.name + ".json"))
        let defaults = UserDefaults(suiteName: "PresetValidation-\(UUID().uuidString)")!
        let registry = ParameterRegistry()
        let matrix = ModMatrix(defaults: defaults)
        let rig: [ParamID: Float] = [.outputTargetFPS: 30, .outputResolution: 1, .outputAlpha: 1,
                                     .tempoMode: 2, .tempoManualBPM: 172, .tempoMinBPM: 100,
                                     .audioGain: 6, AudioBand.low.id(.threshold): -40]
        registry.set(rig)
        let store = PresetStore(registry: registry, modMatrix: matrix, directory: dir, defaults: defaults)
        store.load(preset.name, morph: false)
        if let e = store.lastError { problems.append("load failed: \(e)") }
        var kept: [String] = [], reset: [String] = []
        for (id, v) in rig.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let now = registry.value(id)
            (now == v ? { kept.append(id.rawValue) } : { reset.append("\(id.rawValue) \(v)→\(now)") })()
        }
        for (key, value) in preset.parameters {
            if let id = ParamID(rawValue: key), Preset.isIncluded(id), registry.value(id) != ParameterRegistry.definition(id).sanitize(value) {
                problems.append("\(key) loaded as \(registry.value(id)), file says \(value)")
            }
        }
        if matrix.routes.count != preset.routes.count { problems.append("\(matrix.routes.count) of \(preset.routes.count) routes loaded") }

        var text = "Preset: \(preset.name), \(preset.parameters.count) values, \(preset.routes.count) routes\n"
        text += problems.isEmpty ? "PROBLEMS: none\n" : "PROBLEMS:\n" + problems.map { "  - \($0)" }.joined(separator: "\n") + "\n"
        text += "NOTES:\n" + notes.map { "  - \($0)" }.joined(separator: "\n") + "\n"
        text += "LOAD over rig settings: kept \(kept.joined(separator: ", "))\n  reset \(reset.joined(separator: ", "))\n"
        text += "routes loaded: \(matrix.routes.count)\n"
        try text.write(toFile: out, atomically: true, encoding: .utf8)
    }
}
