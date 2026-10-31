import Metal
import XCTest
@testable import ParticleVJ

/// Feedback trails (M3.2): light lingers after the particles that left it are gone, fades
/// with Decay, and starts over on a reset.
final class TrailsTests: XCTestCase {
    private var probe: RenderProbe!
    private var renderer: Renderer { probe.renderer }

    override func setUpWithError() throws { probe = try RenderProbe() }

    private func frame(_ overrides: [ParamID: Float]) throws -> (passes: Set<GPUPass>, mean: Double) {
        try probe.frame(overrides)
    }

    func testTrailPassRunsOnlyWhenTurnedUp() throws {
        XCTAssertFalse(try frame([:]).passes.contains(.trails))
        XCTAssertTrue(try frame([.trailsAmount: 1]).passes.contains(.trails))
        XCTAssertTrue(try frame([.trailsAmount: 1, .trailsHalfRes: 1]).passes.contains(.trails))
    }

    func testLightLingersFadesAndResets() throws {
        let trails: [ParamID: Float] = [.trailsAmount: 1, .trailsDecay: 0.99, .trailsBlur: 0]
        let lit = try frame(trails).mean
        XCTAssertGreaterThan(lit, 0.1, "the test signal is visible")

        // The particles vanish (Opacity 0): without trails the frame goes black...
        XCTAssertLessThan(try frame([.particleOpacity: 0]).mean, 0.005)
        // ...with trails, after a frame with light, it lingers and fades.
        _ = try frame(trails)
        let gone = trails.merging([.particleOpacity: 0]) { $1 }
        let first = try frame(gone).mean
        XCTAssertGreaterThan(first, lit * 0.8, "trail holds the last light")
        var later = first
        for _ in 0..<60 { later = try frame(gone).mean }
        XCTAssertLessThan(later, first * 0.9, "and fades")
        XCTAssertGreaterThan(later, 0.01, "slowly at Decay 0.99")

        // A new clip starts over.
        renderer.resetTrails()
        XCTAssertLessThan(try frame(gone).mean, 0.005)
    }
}
