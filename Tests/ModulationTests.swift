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

    func testLFOSwingsBothWaysAroundTheSlider() {
        let m = Modulator()
        m.setRoutes([ModRoute(source: .lfo2, target: .cameraYaw, depth: 0.1, smoothing: 0)])
        let base = ParamSnapshot.defaults(overriding: [.cameraYaw: 10])
        var inputs = ModInputs()
        inputs.lfos = SIMD4(0, 1, 0, 0)
        XCTAssertEqual(m.apply(to: base, inputs: inputs, dt: 1 / 60)[.cameraYaw], 28, accuracy: 1e-3, "+0.1 × 180°")
        inputs.lfos = SIMD4(0, -1, 0, 0)
        XCTAssertEqual(m.apply(to: base, inputs: inputs, dt: 1 / 60)[.cameraYaw], -8, accuracy: 1e-3, "and below")
        // Curves shape the magnitude and keep the sign.
        m.setRoutes([ModRoute(source: .lfo2, target: .cameraYaw, depth: 0.1, curve: .exponential, smoothing: 0)])
        inputs.lfos = SIMD4(0, -0.5, 0, 0)
        let y = m.apply(to: base, inputs: inputs, dt: 1 / 60)[.cameraYaw]
        XCTAssertEqual(y, 10 - ModCurve.exponential.apply(0.5) * 18, accuracy: 1e-3)
    }

    func testLFOBankShapesAndRates() {
        var bank = LFOBank()
        let snap = ParamSnapshot.defaults(overriding: [.lfo1Rate: 1, .lfo1Shape: LFOShape.square.rawValue,
                                                       .lfo2Rate: 0.5, .lfo2Shape: LFOShape.saw.rawValue])
        bank.advance(dt: 0.25, snapshot: snap)
        XCTAssertEqual(bank.values[0], 1, "square, first half")
        XCTAssertEqual(bank.values[1], -0.75, accuracy: 1e-5, "saw at 1/8 cycle")
        XCTAssertEqual(bank.cyclePositions[0], 0.25, accuracy: 1e-5)
        bank.advance(dt: 0.5, snapshot: snap)
        XCTAssertEqual(bank.values[0], -1, "square, second half")
        XCTAssertEqual(ModSource.lfo1.label, "LFO 1")
        XCTAssertNil(ModSource.lfo1.band)
        XCTAssertEqual(ModRoute.defaultDepth(for: .lfo1), 0.05)
        XCTAssertEqual(ModRoute.defaultDepth(for: .lowHit), 0.25)
    }

    func testRollSpinsAroundTheScreenCenter() {
        // A point at the top of the frame, rolled 90°, ends up at the side.
        let camera = ParticleCamera(rollDegrees: 90)
        let p = camera.viewProjection(aspect: 1) * SIMD4<Float>(0, 0.5, 0, 1)
        XCTAssertEqual(p.y / p.w, 0, accuracy: 1e-4)
        XCTAssertEqual(abs(p.x / p.w), 1, accuracy: 1e-4)
    }
}

/// Route reach and × Value (owner request, 2026-11-12).
final class ModRouteReachTests: XCTestCase {
    private let depth = ParameterRegistry.definition(.depthAmount)   // 0…1

    func testFixedReachIsAShareOfTheRange() {
        let up = ModRoute(source: .lowHit, target: .depthAmount, depth: 0.25)
        XCTAssertEqual(up.reach(base: 0.3, param: depth), 0.3...0.55)
        let down = ModRoute(source: .lowHit, target: .depthAmount, depth: -0.2)
        XCTAssertEqual(down.reach(base: 0.3, param: depth).lowerBound, 0.1, accuracy: 1e-6)
        let lfo = ModRoute(source: .lfo1, target: .depthAmount, depth: 0.05)
        XCTAssertEqual(lfo.reach(base: 0.3, param: depth).lowerBound, 0.25, accuracy: 1e-6)
        XCTAssertEqual(lfo.reach(base: 0.3, param: depth).upperBound, 0.35, accuracy: 1e-6)
        // Clamped to the control's own limits.
        XCTAssertEqual(ModRoute(source: .lowHit, target: .depthAmount, depth: 1).reach(base: 0.8, param: depth), 0.8...1)
    }

    func testRelativeReachScalesWithTheSlider() {
        let r = ModRoute(source: .lowHit, target: .depthAmount, depth: 0.5, relative: true)
        XCTAssertEqual(r.reach(base: 0.2, param: depth).upperBound, 0.3, accuracy: 1e-6)
        XCTAssertEqual(r.reach(base: 0.4, param: depth).upperBound, 0.6, accuracy: 1e-6)   // twice the slider, twice the reach
    }

    func testRelativeRouteModulatesByTheValue() {
        let m = Modulator()
        m.setRoutes([ModRoute(source: .lowLevel, target: .depthAmount, depth: 0.5, smoothing: 0, relative: true)])
        var bands = AudioBands()
        bands.level[0] = 1
        let base = ParamSnapshot.defaults(overriding: [.depthAmount: 0.4])
        XCTAssertEqual(m.apply(to: base, bands: bands, dt: 1 / 60)[.depthAmount], 0.6, accuracy: 1e-5)
    }

    func testOldSavedRoutesLoadAsFixed() throws {
        let json = #"{"id":"F4FEAD4F-5AE2-409B-94DC-7689EC99BDEC","source":"lowHit","target":"particles.edge","depth":0.35,"curve":"linear","smoothing":0.03,"enabled":true}"#
        let route = try JSONDecoder().decode(ModRoute.self, from: Data(json.utf8))
        XCTAssertFalse(route.relative)
        XCTAssertEqual(route.depth, 0.35)
        let back = try JSONDecoder().decode(ModRoute.self, from: JSONEncoder().encode(ModRoute(source: .lfo2, target: .depthAmount, relative: true)))
        XCTAssertTrue(back.relative)
    }
}

/// Ranges (owner request, 2026-11-19): From (the slider) → To, either way, × Intensity.
final class ModRangeTests: XCTestCase {
    private func low(_ v: Float) -> ModInputs {
        var b = AudioBands()
        b.level.x = v
        return ModInputs(bands: b)
    }

    private func run(_ route: ModRoute, base: Float, _ inputs: ModInputs) -> Float {
        let m = Modulator()
        m.setRoutes([route])
        return m.apply(to: ParamSnapshot.defaults(overriding: [.depthAmount: base]), inputs: inputs, dt: 1 / 60)[.depthAmount]
    }

    func testMusicMovesFromTheSliderToTo() {
        // Depth Amount spans 0…1: 0 % → 50 %.
        let r = ModRoute(source: .lowLevel, target: .depthAmount, smoothing: 0, top: 0.5)
        XCTAssertEqual(run(r, base: 0, low(0)), 0, accuracy: 1e-5, "quiet: rests at From")
        XCTAssertEqual(run(r, base: 0, low(0.5)), 0.25, accuracy: 1e-5)
        XCTAssertEqual(run(r, base: 0, low(1)), 0.5, accuracy: 1e-5, "full: reaches To")
    }

    func testToBelowFromRunsTheOtherWay() {
        // 50 % → 0 %.
        let r = ModRoute(source: .lowLevel, target: .depthAmount, smoothing: 0, top: 0)
        XCTAssertEqual(run(r, base: 0.5, low(0)), 0.5, accuracy: 1e-5)
        XCTAssertEqual(run(r, base: 0.5, low(1)), 0, accuracy: 1e-5)
    }

    func testRaisingToRaisesTheMax() {
        var r = ModRoute(source: .lowLevel, target: .depthAmount, smoothing: 0, top: 0.5)
        let before = run(r, base: 0, low(0.5))
        r.top = 0.8
        XCTAssertEqual(run(r, base: 0, low(1)), 0.8, accuracy: 1e-5)
        XCTAssertGreaterThan(run(r, base: 0, low(0.5)), before)
    }

    func testIntensityMultipliesButStopsAtTo() {
        let r = ModRoute(source: .lowLevel, target: .depthAmount, smoothing: 0, top: 0.5, intensity: 2)
        XCTAssertEqual(run(r, base: 0, low(0.25)), 0.25, accuracy: 1e-5, "0.25 × 2 = halfway")
        XCTAssertEqual(run(r, base: 0, low(0.9)), 0.5, accuracy: 1e-5, "never past To")
    }

    func testLFOGoesFromFromAtItsLowToToAtItsHigh() {
        let r = ModRoute(source: .lfo1, target: .depthAmount, smoothing: 0, top: 0.4)
        var lfo = ModInputs()
        lfo.lfos.x = -1
        XCTAssertEqual(run(r, base: 0.1, lfo), 0.1, accuracy: 1e-5)
        lfo.lfos.x = 1
        XCTAssertEqual(run(r, base: 0.1, lfo), 0.4, accuracy: 1e-5)
        lfo.lfos.x = 0
        XCTAssertEqual(run(r, base: 0.1, lfo), 0.25, accuracy: 1e-5)
    }

    func testReachIsFromToTo() {
        let p = ParameterRegistry.definition(.depthAmount)
        let r = ModRoute(source: .lowLevel, target: .depthAmount, top: 0.2)
        XCTAssertEqual(r.reach(base: 0.6, param: p), 0.2...0.6)
        XCTAssertEqual(r.toValue(base: 0.6, param: p), 0.2, accuracy: 1e-6)
    }

    func testNewRoutesAreRangesAQuarterUpOrDownNearTheTop() {
        let up = ModRoute.range(.lowLevel, target: .depthAmount, base: 0.2)
        XCTAssertEqual(up.top ?? -1, 0.45, accuracy: 1e-5)
        let down = ModRoute.range(.lowLevel, target: .depthAmount, base: 0.9)
        XCTAssertEqual(down.top ?? -1, 0.65, accuracy: 1e-5)
    }

    func testRangesSaveAndOldRoutesStayOldStyle() throws {
        let r = ModRoute(source: .lowHit, target: .depthAmount, top: 0.3, intensity: 2.5)
        let back = try JSONDecoder().decode(ModRoute.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
        let old = #"{"source":"lowLevel","target":"depth.amount","depth":0.45}"#
        let legacy = try JSONDecoder().decode(ModRoute.self, from: Data(old.utf8))
        XCTAssertNil(legacy.top)
        XCTAssertEqual(legacy.intensity, 1)
        // Unchanged meaning: +45 % of the range from the slider.
        XCTAssertEqual(run(ModRoute(source: .lowLevel, target: .depthAmount, depth: 0.45, smoothing: 0), base: 0, low(1)),
                       0.45, accuracy: 1e-5)
    }
}
