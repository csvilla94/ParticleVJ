import XCTest
@testable import ParticleVJ

/// Post FX (M3.3): each effect changes the output and costs nothing when off.
final class PostFXTests: XCTestCase {
    private var probe: RenderProbe!
    override func setUpWithError() throws { probe = try RenderProbe() }

    func testTiltShiftPassOnlyWhenBlurred() throws {
        XCTAssertFalse(try probe.frame([:]).passes.contains(.post))
        let blurred = try probe.frame([.tiltBlur: 20])
        XCTAssertTrue(blurred.passes.contains(.post))
        XCTAssertGreaterThan(blurred.mean, 0.1, "the picture survives the blur")
    }

    func testBackgroundFillsEmptySpace() throws {
        let empty: [ParamID: Float] = [.particleOpacity: 0]
        XCTAssertLessThan(try probe.frame(empty).mean, 0.005)
        let orange = try probe.frame(empty.merging([.backgroundBrightness: 1, .backgroundHue: 25,
                                                    .backgroundSaturation: 0.9]) { $1 }).mean
        XCTAssertGreaterThan(orange, 0.4)
    }

    func testImageMaskShowsTheSourceThroughPatches() throws {
        let empty: [ParamID: Float] = [.particleOpacity: 1, .particleThreshold: 1, .particleSoftness: 0]
        XCTAssertLessThan(try probe.frame(empty).mean, 0.01, "threshold hides every particle")
        let some = try probe.frame(empty.merging([.maskAmount: 0.5]) { $1 }).mean
        let all = try probe.frame(empty.merging([.maskAmount: 1]) { $1 }).mean
        XCTAssertGreaterThan(some, 0.05, "patches of the image")
        XCTAssertGreaterThan(all, some, "more of it at a higher amount")
    }

    func testBackgroundColorIsLinearAndOffAtZero() {
        XCTAssertEqual(ParticleSettings.linearColor(hueDegrees: 25, saturation: 1, brightness: 0), .zero)
        let white = ParticleSettings.linearColor(hueDegrees: 0, saturation: 0, brightness: 1)
        XCTAssertEqual(white.x, 1, accuracy: 1e-5)
        XCTAssertEqual(white.y, 1, accuracy: 1e-5)
        let red = ParticleSettings.linearColor(hueDegrees: 0, saturation: 1, brightness: 1)
        XCTAssertEqual(red, SIMD3(1, 0, 0))
    }
}
