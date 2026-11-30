import XCTest
@testable import ParticleVJ

/// PVJ_PARAM_DUMP=<file>: writes every preset parameter (id, name, range, default, unit,
/// choices, modulatable) as a compact reference, e.g. for briefing an outside assistant.
final class ParamReferenceDump: XCTestCase {
    func testDump() throws {
        guard let path = ProcessInfo.processInfo.environment["PVJ_PARAM_DUMP"] else { throw XCTSkip("dump only") }
        var lines: [String] = []
        var group = ""
        for id in Preset.includedIDs {
            let p = ParameterRegistry.definition(id)
            if id.group != group { group = id.group; lines.append("\n[\(group)]") }
            func f(_ v: Float) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
            var kind = ""
            switch p.kind {
            case .toggle: kind = " toggle(0/1)"
            case .integer: kind = " integer"
            case .choice(let cs): kind = " choice{" + cs.map { "\(f($0.value))=\($0.label)" }.joined(separator: ", ") + "}"
            case .continuous: break
            }
            let unit = p.unit.rawValue.isEmpty ? "" : " \(p.unit.rawValue)"
            lines.append("\(id.rawValue) | \(p.name) | \(f(p.range.lowerBound))…\(f(p.range.upperBound))\(unit) | default \(f(p.defaultValue))\(kind)\(p.modulatable ? " | mod" : "")")
        }
        try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}
