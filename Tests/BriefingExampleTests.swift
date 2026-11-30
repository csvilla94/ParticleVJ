import XCTest
@testable import ParticleVJ

/// The example preset in docs/chatgpt-briefing.md must load as written.
final class BriefingExampleTests: XCTestCase {
    func testExampleLoads() throws {
        let doc = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/chatgpt-briefing.md"), encoding: .utf8)
        let start = try XCTUnwrap(doc.range(of: "EXAMPLE (valid)\n"))
        let end = try XCTUnwrap(doc.range(of: "\n\nEVERY CONTROL", range: start.upperBound..<doc.endIndex))
        let json = String(doc[start.upperBound..<end.lowerBound])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let preset = try decoder.decode(Preset.self, from: Data(json.utf8))
        XCTAssertEqual(preset.routes.count, 3)
        XCTAssertEqual(preset.routes[1].envelope?.decay, 0.3)
        XCTAssertEqual(preset.routes[0].top, 0.45)
        for key in preset.parameters.keys {
            let id = try XCTUnwrap(ParamID(rawValue: key), key)
            XCTAssertTrue(ParameterRegistry.definition(id).range.contains(preset.parameters[key]!), key)
        }
        for r in preset.routes { XCTAssertTrue(ParameterRegistry.definition(r.target).modulatable) }
    }
}
