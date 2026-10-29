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
