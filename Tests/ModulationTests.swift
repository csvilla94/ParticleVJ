import XCTest
@testable import ParticleVJ

final class ModulationTests: XCTestCase {
    private func bands(low: Float = 0, lowHit: Float = 0) -> AudioBands {
        var b = AudioBands()
        b.level.x = low
        b.transient.x = lowHit
        return b
    }

    func testRouteMovesTargetByDepthTimesRange() {
        let m = Modulator()
        m.setRoutes([ModRoute(source: .lowLevel, target: .cameraYaw, depth: 0.1, smoothing: 0)])
        let base = ParamSnapshot.defaults(overriding: [.cameraYaw: 0])
        let out = m.apply(to: base, bands: bands(low: 0.5), dt: 1 / 60)
        // Angle spans 180°: 0.5 × 0.1 × 180 = 9°.
        XCTAssertEqual(out[.cameraYaw], 9, accuracy: 1e-4)
        XCTAssertEqual(out[.cameraPitch], base[.cameraPitch], "untargeted parameters untouched")
    }

    func testRoutesSumPerTargetAndClampToRange() {
        let m = Modulator()
        m.setRoutes([
            ModRoute(source: .lowLevel, target: .depthAmount, depth: 0.6, smoothing: 0),
            ModRoute(source: .lowHit, target: .depthAmount, depth: 0.6, smoothing: 0),
        ])
        let base = ParamSnapshot.defaults(overriding: [.depthAmount: 0.3])
        XCTAssertEqual(m.apply(to: base, bands: bands(low: 0.25, lowHit: 0), dt: 1 / 60)[.depthAmount], 0.45, accuracy: 1e-5)
        XCTAssertEqual(m.apply(to: base, bands: bands(low: 1, lowHit: 1), dt: 1 / 60)[.depthAmount], 1, "clamped")
        // Negative depth pushes down, also clamped.
        m.setRoutes([ModRoute(source: .lowLevel, target: .depthAmount, depth: -1, smoothing: 0)])
        XCTAssertEqual(m.apply(to: base, bands: bands(low: 1), dt: 1 / 60)[.depthAmount], 0)
    }

    func testDisabledRouteAndNoRoutesLeaveSnapshotAlone() {
        let m = Modulator()
        let base = ParamSnapshot.defaults()
        XCTAssertEqual(m.apply(to: base, bands: bands(low: 1), dt: 1 / 60)[.cameraYaw], base[.cameraYaw])
        XCTAssertTrue(m.offsets.isEmpty)
        m.setRoutes([ModRoute(source: .lowLevel, target: .cameraYaw, depth: 1, smoothing: 0, enabled: false)])
        XCTAssertEqual(m.apply(to: base, bands: bands(low: 1), dt: 1 / 60)[.cameraYaw], base[.cameraYaw])
    }

    func testSmoothingEasesAndSurvivesEditsToOtherRoutes() {
        let m = Modulator()
        let a = ModRoute(source: .lowLevel, target: .cameraYaw, depth: 0.1, smoothing: 0.5)
        m.setRoutes([a])
        let base = ParamSnapshot.defaults(overriding: [.cameraYaw: 0])
        var yaw: Float = 0
        for _ in 0..<30 { yaw = m.apply(to: base, bands: bands(low: 1), dt: 1 / 60)[.cameraYaw] }
        // 0.5 s into a 0.5 s smoothing: 1 − e⁻¹ of the way to 18°.
        XCTAssertEqual(yaw, 18 * (1 - exp(-1)), accuracy: 0.1)
        // Adding another route keeps this one's eased value (no jump back to 0).
        m.setRoutes([a, ModRoute(source: .midLevel, target: .cameraPitch)])
        let next = m.apply(to: base, bands: bands(low: 1), dt: 1 / 60)[.cameraYaw]
        XCTAssertGreaterThan(next, yaw)
    }

    func testCurvesKeepEndsAndOrder() {
        for curve in ModCurve.allCases {
            XCTAssertEqual(curve.apply(0), 0, accuracy: 1e-6, curve.label)
            XCTAssertEqual(curve.apply(1), 1, accuracy: 1e-5, curve.label)
        }
        XCTAssertLessThan(ModCurve.exponential.apply(0.5), 0.5)
        XCTAssertGreaterThan(ModCurve.logarithmic.apply(0.5), 0.5)
        XCTAssertEqual(ModCurve.sCurve.apply(0.5), 0.5, accuracy: 1e-6)
        XCTAssertLessThan(ModCurve.sCurve.apply(0.2), 0.2)
    }

    @MainActor
    func testMatrixPublishesVersionedRoutesAndRemembersThem() throws {
        let suite = "ParticleVJTests.modulation"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let matrix = ModMatrix(defaults: defaults)
        matrix.add(ModRoute(source: .lowHit, target: .depthAmount))
        let id = try XCTUnwrap(matrix.routes.first?.id)
        matrix.update(id) { $0.depth = 5 }
        XCTAssertEqual(matrix.routes.first?.depth, 1, "depth clamped to ±1")
        let published = matrix.box.get()
        XCTAssertEqual(published.version, 2)
        XCTAssertEqual(published.routes, matrix.routes)

        let reloaded = ModMatrix(defaults: defaults)
        XCTAssertEqual(reloaded.routes, matrix.routes)
        reloaded.remove(id)
        XCTAssertTrue(reloaded.routes.isEmpty)
    }

    func testEveryModulatableParameterIsContinuous() {
        for p in ParameterRegistry.definitions where p.modulatable {
            guard case .continuous = p.kind else { return XCTFail("\(p.id.rawValue) is modulatable but not continuous") }
        }
    }
}
