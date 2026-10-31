import XCTest
@testable import ParticleVJ

/// Lit cubes + cone light (M3.4).
final class CubeLightTests: XCTestCase {
    private var probe: RenderProbe!
    override func setUpWithError() throws { probe = try RenderProbe() }

    func testCubesDrawAndAreShaded() throws {
        let cubes: [ParamID: Float] = [.particleShape: Float(SpriteShapeCube.rawValue), .particleSize: 6,
                                       .particleFill: 0]
        let lit = try probe.frame(cubes).mean
        XCTAssertGreaterThan(lit, 0.05, "cubes are visible")
        // Shading darkens faces turned away, so cubes are dimmer than flat squares of the same size.
        let squares = try probe.frame(cubes.merging([.particleShape: Float(SpriteShapeSquare.rawValue)]) { $1 }).mean
        XCTAssertLessThan(lit, squares)
    }

    func testConeLightFadesTheEdgesIntoDarkness() throws {
        let base: [ParamID: Float] = [.particleFill: 0]
        let open = try probe.frame(base).mean
        // A narrow cone aimed at the middle with no ambient light: most of the frame goes dark.
        let narrow = try probe.frame(base.merging([.lightEnabled: 1, .lightAngle: 8, .lightAmbient: 0,
                                                   .lightIntensity: 1, .lightX: 0, .lightY: 0]) { $1 }).mean
        XCTAssertLessThan(narrow, open * 0.5)
        XCTAssertGreaterThan(narrow, 0.001, "the middle is still lit")
        // A wide cone lights the whole frame.
        let wide = try probe.frame(base.merging([.lightEnabled: 1, .lightAngle: 80, .lightAmbient: 0,
                                                 .lightIntensity: 1, .lightX: 0, .lightY: 0]) { $1 }).mean
        XCTAssertGreaterThan(wide, narrow * 2)
    }

    func testViewProjectionIsProjectionTimesView() {
        let c = ParticleCamera(yawDegrees: 30, pitchDegrees: -10, distance: 1.3, fovDegrees: 40)
        let expected = ParticleCamera.perspective(fovY: 40 * .pi / 180, aspect: 16 / 9, near: 0.01, far: 100) * c.view
        XCTAssertEqual(c.viewProjection(aspect: 16 / 9), expected)
    }
}
