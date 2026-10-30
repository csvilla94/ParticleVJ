import XCTest
@testable import ParticleVJ

@MainActor
final class ParameterRegistryTests: XCTestCase {
    func testDefaultsAreInRangeAndUnique() {
        let ids = ParameterRegistry.definitions.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(Set(ids), Set(ParamID.allCases))
        for p in ParameterRegistry.definitions {
            XCTAssertTrue(p.range.contains(p.defaultValue), p.id.rawValue)
        }
    }

    func testSetClampsAndPublishesSnapshot() {
        let registry = ParameterRegistry()
        registry.set(.testBrightness, 5)
        XCTAssertEqual(registry.value(.testBrightness), 1)
        let snap = registry.snapshotBox.tryGet()
        XCTAssertEqual(snap?[.testBrightness], 1)
        XCTAssertEqual(snap?.version, 1)
    }

    func testToggleAndChoiceSnap() {
        let registry = ParameterRegistry()
        registry.set(.testPattern, 0.2)
        XCTAssertEqual(registry.value(.testPattern), 0)
        registry.set(.outputTargetFPS, 41)
        XCTAssertEqual(registry.value(.outputTargetFPS), 30)
        registry.set(.outputTargetFPS, 28)
        XCTAssertEqual(registry.value(.outputTargetFPS), 27.5)
        registry.set(.outputTargetFPS, .nan)
        XCTAssertEqual(registry.value(.outputTargetFPS), 60)
    }

    func testResetAllRestoresDefaults() {
        let registry = ParameterRegistry()
        registry.set(.testHueSpeed, 2)
        registry.resetAll()
        XCTAssertEqual(registry.value(.testHueSpeed), ParameterRegistry.definition(.testHueSpeed).defaultValue)
    }

    func testVideoLoopDefaultsOnAndGroupsByPrefix() {
        let registry = ParameterRegistry()
        XCTAssertEqual(registry.value(.videoLoop), 1)
        XCTAssertEqual(ParamID.videoLoop.group, "video")
        XCTAssertEqual(ParamID.testPattern.group, "test")
        XCTAssertEqual(ParamID.outputTargetFPS.group, "output")
    }

    func testCountIsALogSliderSnappedTo10k() {
        let p = ParameterRegistry.definition(.particleCount)
        XCTAssertTrue(p.logScale)
        XCTAssertEqual(p.range, 50_000...2_000_000)
        XCTAssertEqual(p.sanitize(1_234_567), 1_230_000)
        XCTAssertEqual(p.sanitize(9_000_000), 2_000_000)
        XCTAssertEqual(p.sanitize(1), 50_000)
        XCTAssertLessThanOrEqual(Int(p.range.upperBound), ParticleSystem.maxParticles, "the pool holds the maximum")
    }
}
