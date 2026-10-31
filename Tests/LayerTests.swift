import XCTest
@testable import ParticleVJ

final class LayerTests: XCTestCase {
    func testShowMasksPickTheirLayers() {
        XCTAssertEqual(LayerShow.all.mask, SIMD4(1, 1, 1, 0))
        XCTAssertEqual(LayerShow.foreground.mask, SIMD4(0, 0, 1, 0))
        XCTAssertEqual(LayerShow.middleBack.mask, SIMD4(1, 1, 0, 0))
        XCTAssertEqual(Set(LayerShow.allCases.map(\.mask)).count, LayerShow.allCases.count)
    }

    func testLayersOffByDefaultAndNeutral() {
        let s = ParticleSettings(ParamSnapshot.defaults(overriding: [:]))
        XCTAssertFalse(s.layersEnabled)
        XCTAssertEqual(s.layerShow, LayerShow.all.mask)
        XCTAssertEqual(s.layerSize, SIMD4(1, 1, 1, 0))
        XCTAssertEqual(s.layerLight, SIMD4(1, 1, 1, 0))
        XCTAssertEqual(s.layerMotion, SIMD4(1, 1, 1, 0))
        XCTAssertEqual(s.layerPush, .zero)
    }

    /// Layers need the AI map: without one they stay off; with one, Z still follows Depth source.
    func testLayersOnlyWithADepthMapAndZKeepsItsSource() throws {
        let gpu = try GPUContext()
        let system = try ParticleSystem(device: gpu.device, library: gpu.library, hdrFormat: Renderer.hdrPixelFormat,
                                        framesInFlight: 1)
        func uniforms(_ overrides: [ParamID: Float], aiDepth: Bool) -> ParticleUniforms {
            let settings = ParticleSettings(ParamSnapshot.defaults(overriding: overrides.merging([.particleCount: 1000]) { a, _ in a }))
            let (buffer, _) = system.prepare(slot: 0, settings: settings, homeRect: .full, outputSize: SIMD2(128, 72),
                                             time: 0, dt: 1 / 60, aiDepth: aiDepth)
            return buffer.contents().load(as: ParticleUniforms.self)
        }
        let on: [ParamID: Float] = [.layersEnabled: 1, .layersShow: LayerShow.foreground.rawValue, .layersFrontPush: 0.4]
        XCTAssertEqual(uniforms(on, aiDepth: false).layersOn, 0)
        let u = uniforms(on, aiDepth: true)
        XCTAssertEqual(u.layersOn, 1)
        XCTAssertEqual(u.depthSource, DepthSourceBrightness.rawValue, "Z keeps brightness")
        XCTAssertEqual(u.layerShow, LayerShow.foreground.mask)
        XCTAssertEqual(u.layerPush.z, 0.4, accuracy: 1e-6)
        XCTAssertEqual(uniforms(on.merging([.depthSource: 1]) { $1 }, aiDepth: true).depthSource, DepthSourceAI.rawValue)
    }
}
