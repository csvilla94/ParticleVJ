import XCTest
@testable import ParticleVJ

/// Right-panel search and edge colors (owner requests, 2026-11-12).
final class SearchAndEdgeColorTests: XCTestCase {
    func testSearchFindsControlsByNameAndBoxByTitle() {
        let edge = ParamPanel.matches("edge")
        XCTAssertEqual(edge.map(\.title), ["Image", "Motion"])
        XCTAssertEqual(Set(edge[0].ids), [.particleEdge, .particleEdgeStrength, .particleEdgeOpacity, .particleEdgeColor,
                                          .particleEdgeHue, .particleEdgeSaturation, .particleEdgeBrightness])
        XCTAssertEqual(edge[1].ids, [.particleEdgeTrails, .particleEdgeTrailLength, .particleEdgeTrailSensitivity])
        // A box title brings the whole box.
        XCTAssertEqual(ParamPanel.matches("bloom").first?.ids, [.bloomAmount, .bloomThreshold, .bloomRadius])
        // Case-insensitive, every word must match, menu choices count.
        XCTAssertTrue(ParamPanel.matches("EDGE color").contains { $0.ids.contains(.particleEdgeColor) })
        XCTAssertTrue(ParamPanel.matches("oxblood").contains { $0.ids == [.particleEdgeColor] })
        XCTAssertTrue(ParamPanel.matches("zzzz").isEmpty)
        XCTAssertEqual(ParamPanel.matches("  ").count, ParamPanel.sections.count)
    }

    func testCustomColorIsLinearRGBFromHueSaturationBrightness() {
        let red = EdgeColor.custom(hue: 0, saturation: 1, brightness: 1)
        XCTAssertEqual(red.x, 1, accuracy: 1e-5); XCTAssertEqual(red.y, 0, accuracy: 1e-5)
        let grey = EdgeColor.custom(hue: 200, saturation: 0, brightness: 0.5)
        XCTAssertEqual(grey.x, 0.214, accuracy: 0.001)   // sRGB 0.5 in linear light
        XCTAssertEqual(grey.x, grey.z, accuracy: 1e-6)
        let s = ParticleSettings(ParamSnapshot.defaults(overriding: [.particleEdgeColor: EdgeColor.custom.rawValue,
                                                                     .particleEdgeHue: 120, .particleEdgeSaturation: 1,
                                                                     .particleEdgeBrightness: 1]))
        XCTAssertEqual(s.edgeColor, .custom)
        XCTAssertEqual(s.edgeCustom.y, 1, accuracy: 1e-5)
    }

    /// The edge palettes stay dark and muted: dark → light, the lightest stop under half
    /// brightness in linear light, and little spread between channels.
    func testEdgePalettesAreDarkAndSubtle() {
        let palettes = EdgeColor.allCases.filter { $0.gradient != nil }
        XCTAssertEqual(palettes.count, 7)
        for p in palettes {
            let stops = p.gradient!
            XCTAssertEqual(stops.count, 3, p.label)
            let luma = stops.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }
            XCTAssertTrue(luma[0] < luma[1] && luma[1] < luma[2], "\(p.label) runs dark → light")
            XCTAssertLessThan(stops[2].max(), 0.45, p.label)
            XCTAssertLessThan(stops[2].max() - stops[2].min(), 0.25, "\(p.label) stays muted")
        }
        XCTAssertNil(EdgeColor.image.gradient)
    }
}

/// Edge trails (owner request, 2026-11-12): off by default, in the Motion box, part of a look.
final class EdgeTrailsTests: XCTestCase {
    func testOffByDefaultAndFollowsTheControls() {
        XCTAssertEqual(ParticleSettings(ParamSnapshot.defaults()).edgeTrailAmount, 0)
        let s = ParticleSettings(ParamSnapshot.defaults(overriding: [.particleEdgeTrails: 0.7,
                                                                     .particleEdgeTrailLength: 0.97,
                                                                     .particleEdgeTrailSensitivity: 8]))
        XCTAssertEqual(s.edgeTrailAmount, 0.7)
        XCTAssertEqual(s.edgeTrailLength, 0.97)
        XCTAssertEqual(s.edgeTrailSensitivity, 8)
        XCTAssertTrue(Preset.isIncluded(.particleEdgeTrails))
        XCTAssertTrue(ParameterRegistry.definition(.particleEdgeTrails).modulatable)
    }
}

/// Edge opacity (owner request, 2026-11-12): outlines over the picture, off by default.
final class EdgeOpacityTests: XCTestCase {
    func testOffByDefaultAndPartOfALook() {
        XCTAssertEqual(ParticleSettings(ParamSnapshot.defaults()).edgeOpacity, 0)
        XCTAssertEqual(ParticleSettings(ParamSnapshot.defaults(overriding: [.particleEdgeOpacity: 0.6])).edgeOpacity, 0.6)
        XCTAssertTrue(Preset.isIncluded(.particleEdgeOpacity))
    }
}

/// Particles dry / wet (owner request, 2026-11-19).
final class ParticleMixTests: XCTestCase {
    func testAllParticlesByDefaultModulatableAndInPresets() {
        XCTAssertEqual(ParticleSettings(ParamSnapshot.defaults()).particleMix, 1)
        XCTAssertEqual(ParticleSettings(ParamSnapshot.defaults(overriding: [.particleMix: 0.2])).particleMix, 0.2)
        XCTAssertTrue(ParameterRegistry.definition(.particleMix).modulatable)
        XCTAssertTrue(Preset.isIncluded(.particleMix))
        XCTAssertTrue(ParamPanel.matches("dry").isEmpty == false || ParamPanel.matches("particles").contains { $0.ids.contains(.particleMix) })
    }
}

/// 16-bar sync (owner request, 2026-11-19).
final class SixteenBarTests: XCTestCase {
    func testLFOOrbitAndMorphOfferSixteenBars() {
        for id in [LFOBank.divisionID(2), ParamID.cameraLFODivision, .morphDivision] {
            let p = ParameterRegistry.definition(id)
            XCTAssertEqual(p.sanitize(64), 64, id.rawValue)
            guard case .choice(let options) = p.kind else { return XCTFail(id.rawValue) }
            XCTAssertTrue(options.contains { $0.value == 64 && $0.label == "16 bars" })
        }
    }
}
