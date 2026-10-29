import XCTest
@testable import ParticleVJ

final class ParticleGridTests: XCTestCase {
    func testGridNeverExceedsRequestAndHasNoPartialRow() {
        for (count, aspect) in [(1_000_000, 16.0 / 9.0), (100_000, 1.0), (4_000_000, 2.39), (123_457, 0.5625)] {
            let grid = ParticleGrid(maxCount: count, aspect: aspect)
            XCTAssertLessThanOrEqual(grid.count, count)
            XCTAssertEqual(grid.count, grid.columns * grid.rows)
            // Close to the request: within one row's worth.
            XCTAssertGreaterThan(grid.count, count - grid.columns - 1)
            // Cells are roughly square in pixels.
            let cellAspect = (aspect / Double(grid.columns)) / (1.0 / Double(grid.rows))
            XCTAssertEqual(cellAspect, 1, accuracy: 0.05, "count \(count) aspect \(aspect)")
        }
    }

    func testGridHandlesDegenerateInput() {
        let grid = ParticleGrid(maxCount: 0, aspect: .nan)
        XCTAssertEqual(grid.count, 1)
    }

    func testHomeRectAspectFit() {
        let output = SIMD2<Float>(3840, 2160)
        XCTAssertEqual(HomeRect.aspectFit(source: SIMD2(1920, 1080), output: output), .full)
        // 4:3 source in 16:9 output: pillarboxed, centered.
        let r = HomeRect.aspectFit(source: SIMD2(1440, 1080), output: output)
        XCTAssertEqual(r.height, 1, accuracy: 1e-6)
        XCTAssertEqual(r.width, 0.75, accuracy: 1e-6)
        XCTAssertEqual(r.x, 0.125, accuracy: 1e-6)
        XCTAssertEqual(HomeRect.aspectFit(source: SIMD2(0, 0), output: output), .full)
    }

    func testParticleStructMatchesShaderLayout() {
        XCTAssertEqual(MemoryLayout<Particle>.stride, 48)
        XCTAssertEqual(MemoryLayout<ParticleUniforms>.stride % 16, 0)
    }
}

final class PaletteTests: XCTestCase {
    func testHexParsing() {
        XCTAssertEqual(Palette.rgb(hex: "#FF7518"), SIMD3(255, 117, 24))
        XCTAssertEqual(Palette.rgb(hex: "3B0A57"), SIMD3(59, 10, 87))
    }

    func testGradientHitsStopsAndClamps() {
        let p = Palette("Test", [(0, "#000000"), (0.5, "#FF0000"), (1, "#FFFFFF")])
        XCTAssertEqual(p.color(at: 0), SIMD3(0, 0, 0))
        XCTAssertEqual(p.color(at: 0.5), SIMD3(1, 0, 0))
        XCTAssertEqual(p.color(at: 0.25).x, 0.5, accuracy: 1e-5)
        XCTAssertEqual(p.color(at: 2), SIMD3(1, 1, 1))
        XCTAssertEqual(p.color(at: -1), SIMD3(0, 0, 0))
    }

    @MainActor
    func testPaletteParameterCoversEveryPalette() {
        let param = ParameterRegistry.definition(.colorPalette)
        guard case .choice(let options) = param.kind else { return XCTFail("palette should be a choice") }
        XCTAssertEqual(options.map(\.label), [HalloweenPalettes.clipColorsLabel] + HalloweenPalettes.all.map(\.name))
        XCTAssertEqual(param.defaultValue, 0, "default must be the clip's own colors")
        XCTAssertLessThan(ParameterRegistry.definition(.colorPreservation).defaultValue, 0.5,
                          "picking a palette should show it without touching other controls")
    }
}

final class LivingCloudSettingsTests: XCTestCase {
    func testCloudIsOffByDefaultAndSettingsReadTheSnapshot() {
        XCTAssertFalse(ParticleSettings(ParamSnapshot.defaults()).cloudEnabled, "default look unchanged")
        let s = ParticleSettings(ParamSnapshot.defaults(overriding: [
            .cloudEnabled: 1, .cloudLife: 2, .cloudVariance: 0.5, .cloudFade: 0.1,
            .cloudTurbulence: 0.05, .cloudTurbulenceSize: 0.25, .cloudTurbulenceSpeed: 1,
        ]))
        XCTAssertTrue(s.cloudEnabled)
        XCTAssertEqual(s.cloudLife, 2)
        XCTAssertEqual(s.cloudVariance, 0.5)
        XCTAssertEqual(s.cloudFade, 0.1)
        XCTAssertEqual(s.turbulence, 0.05)
        XCTAssertEqual(s.turbulenceSize, 0.25)
        XCTAssertEqual(s.turbulenceSpeed, 1)
    }

    func testCloudControlsAreAudioTargets() {
        for id in [ParamID.cloudLife, .cloudTurbulence, .cloudTurbulenceSize, .cloudTurbulenceSpeed] {
            XCTAssertTrue(ParameterRegistry.definition(id).modulatable, id.rawValue)
        }
        XCTAssertFalse(ParameterRegistry.definition(.cloudEnabled).modulatable)
    }

    func testUniformLayoutStaysAligned() {
        // ParticleUniforms is shared with Metal; its size must stay a multiple of 16 (float4x4).
        XCTAssertEqual(MemoryLayout<ParticleUniforms>.stride % 16, 0)
        XCTAssertEqual(MemoryLayout<Particle>.stride, 48)
    }
}

final class EdgeSettingsTests: XCTestCase {
    func testEdgesAreOffByDefaultAndModulatable() {
        let s = ParticleSettings(ParamSnapshot.defaults())
        XCTAssertEqual(s.edge, 0, "the picture is unchanged until Edges is raised")
        XCTAssertTrue(ParameterRegistry.definition(.particleEdge).modulatable)
        XCTAssertTrue(ParameterRegistry.definition(.particleEdgeStrength).modulatable)
        let on = ParticleSettings(ParamSnapshot.defaults(overriding: [.particleEdge: 0.6, .particleEdgeStrength: 8]))
        XCTAssertEqual(on.edge, 0.6)
        XCTAssertEqual(on.edgeStrength, 8)
    }
}
