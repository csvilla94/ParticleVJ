import XCTest
import simd
@testable import ParticleVJ

final class CameraTests: XCTestCase {
    private func ndc(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> {
        let c = m * SIMD4(p, 1)
        return SIMD3(c.x, c.y, c.z) / c.w
    }

    func testStraightOnCameraFramesThePlaneExactly() {
        let aspect: Float = 16.0 / 9.0
        let m = ParticleCamera(yawDegrees: 0, pitchDegrees: 0, distance: 1, fovDegrees: 40).viewProjection(aspect: aspect)
        let topRight = ndc(m, SIMD3(aspect / 2, 0.5, 0))
        XCTAssertEqual(topRight.x, 1, accuracy: 1e-4)
        XCTAssertEqual(topRight.y, 1, accuracy: 1e-4)
        let center = ndc(m, .zero)
        XCTAssertEqual(center.x, 0, accuracy: 1e-5)
        XCTAssertTrue((0...1).contains(center.z), "Metal clip depth is 0…1")
    }

    func testNearPointsMoveMoreThanFarWhenTheCameraTurns() {
        // Parallax: turning the camera shifts a point in front of the plane more than one on it.
        let a = ParticleCamera(yawDegrees: -20, pitchDegrees: 0, distance: 1, fovDegrees: 40).viewProjection(aspect: 1)
        let b = ParticleCamera(yawDegrees: 20, pitchDegrees: 0, distance: 1, fovDegrees: 40).viewProjection(aspect: 1)
        let near = SIMD3<Float>(0, 0, 0.3), far = SIMD3<Float>(0, 0, 0)
        let nearShift = abs(ndc(a, near).x - ndc(b, near).x)
        let farShift = abs(ndc(a, far).x - ndc(b, far).x)
        XCTAssertGreaterThan(nearShift, farShift + 0.1)
    }

    func testCloserPointsAreNearerTheCameraInDepth() {
        let m = ParticleCamera().viewProjection(aspect: 1)
        XCTAssertLessThan(ndc(m, SIMD3(0, 0, 0.3)).z, ndc(m, .zero).z)
    }
}

final class CameraLFOTests: XCTestCase {
    func testSineAt90DegreesTracesACircle() {
        var lfo = CameraLFO()
        for _ in 0..<600 {
            let o = lfo.advance(dt: 1 / 60, rate: 0.05, depth: 1.5, shape: .sine, phaseOffsetDegrees: 90)
            XCTAssertEqual((o.x * o.x + o.y * o.y).squareRoot(), 1.5, accuracy: 1e-3, "constant radius")
        }
        XCTAssertEqual(lfo.phase, 0.5, accuracy: 1e-4, "10 s at 0.05 Hz is half a circle")
    }

    func testPhaseZeroIsALineAndDepthZeroIsStill() {
        var lfo = CameraLFO()
        let o = lfo.advance(dt: 1.7, rate: 0.1, depth: 2, shape: .sine, phaseOffsetDegrees: 0)
        XCTAssertEqual(o.x, o.y)
        var still = CameraLFO()
        XCTAssertEqual(still.advance(dt: 1, rate: 1, depth: 0, shape: .wander, phaseOffsetDegrees: 90), .zero)
    }

    func testShapesStayInRangeAndWanderIsSmooth() {
        var previous = CameraLFO.wave(.wander, 0)
        for i in 1...4000 {
            let c = Double(i) / 400
            for shape in LFOShape.allCases {
                XCTAssertLessThanOrEqual(abs(CameraLFO.wave(shape, c)), 1.0001)
            }
            let w = CameraLFO.wave(.wander, c)
            XCTAssertLessThan(abs(w - previous), 0.02, "no jumps at cycle \(c)")
            previous = w
        }
        XCTAssertEqual(CameraLFO.wave(.triangle, 0.25), 1)
        XCTAssertEqual(CameraLFO.wave(.triangle, 0.75), -1)
    }
}

@MainActor
final class CameraNavigatorTests: XCTestCase {
    private func make() -> (ParameterRegistry, CameraNavigator) {
        let registry = ParameterRegistry()
        registry.set([.cameraYaw: 0, .cameraPitch: 0, .cameraDistance: 1])
        return (registry, CameraNavigator(registry: registry) { CGSize(width: 3840, height: 2160) })
    }

    func testButtonsMapLikeTouchDesigner() {
        XCTAssertEqual(CameraNavigator.mode(button: 0, modifiers: []), .tumble)
        XCTAssertEqual(CameraNavigator.mode(button: 2, modifiers: []), .dolly, "middle-drag zooms (reference 2)")
        XCTAssertEqual(CameraNavigator.mode(button: 1, modifiers: []), .pan, "right-drag pans (reference 2)")
        XCTAssertEqual(CameraNavigator.mode(button: 0, modifiers: .shift), .pan, "trackpad")
        XCTAssertEqual(CameraNavigator.mode(button: 0, modifiers: .option), .dolly, "trackpad")
    }

    func testTumbleTurnsAndTilts() {
        let (registry, nav) = make()
        nav.drag(.tumble, dx: 100, dy: -50, viewSize: CGSize(width: 1600, height: 900))
        XCTAssertEqual(registry.value(.cameraYaw), 30, accuracy: 1e-4)
        XCTAssertEqual(registry.value(.cameraPitch), 15, accuracy: 1e-4)
        nav.drag(.tumble, dx: 10_000, dy: 0, viewSize: CGSize(width: 1600, height: 900))
        XCTAssertEqual(registry.value(.cameraYaw), 90, "clamped to Angle's range")
    }

    func testPanTracksTheCursor() {
        let (registry, nav) = make()
        // 1600×900 view showing a 16:9 output: dragging the full height moves one frame height
        // at distance 1 (the visible height), so the image stays under the cursor.
        nav.drag(.pan, dx: 0, dy: 900, viewSize: CGSize(width: 1600, height: 900))
        XCTAssertEqual(registry.value(.cameraPanY), 1, accuracy: 1e-4)
        registry.set(.cameraDistance, 2)
        // Letterboxed: a 1600×1800 view shows the 16:9 output 900 pt tall.
        nav.drag(.pan, dx: 450, dy: 0, viewSize: CGSize(width: 1600, height: 1800))
        XCTAssertEqual(registry.value(.cameraPanX), 1, accuracy: 1e-4)
    }

    func testDollyAndScrollMoveInAndClamp() {
        let (registry, nav) = make()
        nav.drag(.dolly, dx: 100, dy: 0, viewSize: CGSize(width: 1600, height: 900))
        XCTAssertLessThan(registry.value(.cameraDistance), 1, "right moves in")
        let d = registry.value(.cameraDistance)
        nav.scroll(dy: -50, precise: true)
        XCTAssertGreaterThan(registry.value(.cameraDistance), d, "scrolling toward you moves out")
        nav.scroll(dy: 100_000, precise: true)
        XCTAssertEqual(registry.value(.cameraDistance), ParameterRegistry.definition(.cameraDistance).range.lowerBound)
    }

    func testHomeIsTheFlatFramedView() {
        let (registry, nav) = make()
        registry.set([.cameraYaw: 40, .cameraPitch: -20, .cameraDistance: 2.5, .cameraPanX: 0.7, .cameraPanY: -0.3])
        nav.home()
        XCTAssertEqual(registry.value(.cameraYaw), 0)
        XCTAssertEqual(registry.value(.cameraPitch), 0)
        XCTAssertEqual(registry.value(.cameraDistance), 1)
        XCTAssertEqual(registry.value(.cameraPanX), 0)
        XCTAssertEqual(registry.value(.cameraPanY), 0)
    }

    func testPanShiftsTheImageByFrameHeights() {
        // At distance 1 the frame is exactly 2 clip units tall, so a pan of 0.5 frame heights
        // moves the center by 1 clip unit.
        let camera = ParticleCamera(panX: 0, panY: 0.5)
        let p = camera.viewProjection(aspect: 16 / 9) * SIMD4<Float>(0, 0, 0, 1)
        XCTAssertEqual(p.y / p.w, 1, accuracy: 1e-4)
        XCTAssertEqual(p.x / p.w, 0, accuracy: 1e-4)
    }
}
